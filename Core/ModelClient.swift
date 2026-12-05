import Foundation
import Security

enum KeychainStore {
    private static let service = "app.localagent.model-key"
    static func load(account: String = "api-key") -> String {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: account,
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
    static func contains(account: String = "api-key") -> Bool {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: account,
            kSecMatchLimit as String: kSecMatchLimitOne]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }
    static func save(_ value: String, account: String = "api-key") throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: account]
        if value.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw AgentFailure.message("无法移除 Keychain 密钥。") }
            return
        }
        let data = Data(value.utf8)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(insert as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw AgentFailure.message("无法保存模型密钥到 Keychain。") }
    }
}
private final class NoRedirectSession: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
struct ModelClient {
    /// Only reviewed attachment bytes/instructions are added; no tool has write authority.
    static func stream(endpoint: String, model: String, keyAccount: String = "api-key", messages: [ChatMessage], attachments: [PreparedAttachment] = [],
                       attachmentText: String? = nil, skillInstructions: String = "",
                       onChunk: @escaping @MainActor @Sendable (String) -> Void) async throws {
        try Task.checkCancellation()
        // A complete immutable URL was explicitly reviewed in the provider editor.
        // Resolve without automatic v1 changes; old migrated profiles retain old semantics.
        let url = try ProviderEndpoint.resolve(baseURL: endpoint, appendV1: false)
        guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AgentFailure.message("请先填写服务支持的模型 ID。")
        }
        let key = KeychainStore.load(account: keyAccount)
        guard !key.isEmpty else { throw AgentFailure.message("请先在设置中保存 API Key。") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"; request.timeoutInterval = 90
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let system = "你是名为 codex 的第三方本机开发助手，非 OpenAI 官方应用。当前版本没有可用的 Shell 或自动文件工具，不能谎称执行过命令或改过文件。用户文件修改由独立人工确认界面执行，你不能批准自己的操作。不要要求用户粘贴 API Key。"
        guard skillInstructions.utf8.count <= 256 * 1024 else {
            throw AgentFailure.message("启用技能内容超过限制。")
        }
        var outgoing: [[String: Any]] = [["role": "system", "content": system]]
        if !skillInstructions.isEmpty {
            outgoing.append(["role": "user", "content": skillInstructions])
        }
        outgoing += messages.map { ["role": $0.role, "content": $0.content] }
        if !attachments.isEmpty {
            guard let last = outgoing.indices.last, outgoing[last]["role"] as? String == "user" else {
                throw AgentFailure.message("附件未绑定到用户消息，已拒绝发送。")
            }
            outgoing[last]["content"] = try AttachmentMessageBody.content(
                text: attachmentText ?? messages.last?.content ?? "", attachments: attachments)
        }
        let body: [String: Any] = ["model": model, "stream": true, "messages": outgoing]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        guard (request.httpBody?.count ?? 0) <= 24 * 1024 * 1024 else {
            throw AgentFailure.message("发送内容超过总大小限制。")
        }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let delegate = NoRedirectSession()
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        try Task.checkCancellation()
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.value(forHTTPHeaderField: "Content-Type")?.lowercased().hasPrefix("text/event-stream") == true else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw AgentFailure.message("模型接口未返回 SSE 流（HTTP \(status)）；未记录响应正文或密钥。")
        }
        var total = 0
        var networkBytes = 0
        var lineBuffer = Data()
        let deadline = DispatchTime.now().uptimeNanoseconds + 90_000_000_000
        for try await byte in bytes {
            try Task.checkCancellation()
            networkBytes += 1
            guard networkBytes <= 4 * 1024 * 1024,
                  DispatchTime.now().uptimeNanoseconds < deadline else {
                throw AgentFailure.message("模型流超过总输入或时间限制。")
            }
            if byte != 10 {
                guard lineBuffer.count < 256 * 1024 else { throw AgentFailure.message("模型事件超过大小限制。") }
                lineBuffer.append(byte)
                continue
            }
            guard let line = String(data: lineBuffer, encoding: .utf8) else { throw AgentFailure.message("模型流不是有效 UTF-8。") }
            lineBuffer.removeAll(keepingCapacity: true)
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { return }
            guard let data = payload.data(using: .utf8),
                  let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choice = (root["choices"] as? [[String: Any]])?.first,
                  let delta = choice["delta"] as? [String: Any] else { continue }
            if delta["tool_calls"] != nil { throw AgentFailure.message("本构建未启用模型工具，已拒绝工具调用。") }
            if let content = delta["content"] as? String {
                total += content.utf8.count
                guard total <= 1024 * 1024 else { throw AgentFailure.message("回复超过 1 MiB，已停止接收。") }
                await onChunk(content)
            }
        }
        throw AgentFailure.message("模型流未正常结束；显示的可能是部分回复。")
    }
}
