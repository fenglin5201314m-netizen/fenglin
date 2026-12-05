import Foundation

struct ProviderDraft: Sendable {
    var label: String
    var baseURL: String
    var appendV1: Bool
    var model: String
    init(label: String = "OpenAI", baseURL: String = "", appendV1: Bool = true, model: String = "") {
        self.label = label; self.baseURL = baseURL; self.appendV1 = appendV1; self.model = model
    }
}
struct ProviderConfiguration: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var label: String
    var baseURL: String
    var appendV1: Bool
    var model: String
    var usesLegacyKey: Bool
    // New keys use a fresh account, so a failed metadata save never overwrites an old key.
    var credentialID: UUID?
    var keyAccount: String { usesLegacyKey ? "api-key" : "provider-" + (credentialID ?? id).uuidString }
    var draft: ProviderDraft { ProviderDraft(label: label, baseURL: baseURL, appendV1: appendV1, model: model) }
}
enum ProviderEndpoint {
    static let defaultBaseURL = "https://api.openai.com"
    static func resolve(baseURL: String, appendV1: Bool) throws -> URL {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = trimmed.isEmpty ? defaultBaseURL : trimmed
        guard raw.utf8.count <= 2048, !raw.contains(where: { $0.isWhitespace || $0.isNewline }),
              !raw.contains("\\"),
              !raw.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              var parts = URLComponents(string: raw), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.port == nil || (1...65535).contains(parts.port!) else {
            throw AgentFailure.message("请输入不含账号、参数或片段的 HTTPS API 地址。")
        }
        parts.scheme = "https"
        let path = parts.percentEncodedPath
        guard !path.contains("%"), !path.contains("//") else {
            throw AgentFailure.message("API 路径不支持转义字符或连续斜杠，请填写明确的基础路径。")
        }
        var segments = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !segments.contains("."), !segments.contains("..") else {
            throw AgentFailure.message("API 路径不能包含上级或当前目录组件。")
        }
        if Array(segments.suffix(2)) != ["chat", "completions"] {
            // Do not silently turn a Responses endpoint into a chat endpoint.
            guard segments.last != "responses", segments.last != "completions" else {
                throw AgentFailure.message("当前仅支持 Chat Completions，请填写基础地址或 /chat/completions。")
            }
            if appendV1 && segments.last != "v1" { segments.append("v1") }
            segments += ["chat", "completions"]
        }
        parts.path = "/" + segments.joined(separator: "/")
        guard let result = parts.url, result.scheme == "https", result.host != nil else {
            throw AgentFailure.message("API 地址无效。")
        }
        return result
    }
    static func modelsURL(baseURL: String, appendV1: Bool) throws -> URL {
        let chat = try resolve(baseURL: baseURL, appendV1: appendV1)
        // Derive only from the already validated service; never use response URLs.
        return chat.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("models")
    }
    static func normalizedDraft(_ draft: ProviderDraft) throws -> ProviderDraft {
        let label = draft.label.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = draft.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, label.utf8.count <= 128, !model.isEmpty, model.utf8.count <= 256,
              !label.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              !model.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw AgentFailure.message("请填写有效标签和模型 ID。")
        }
        _ = try resolve(baseURL: draft.baseURL, appendV1: draft.appendV1)
        return ProviderDraft(label: label, baseURL: draft.baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                             appendV1: draft.appendV1, model: model)
    }
}
struct ProviderCatalog: Codable, Sendable {
    static let maximumProviders = 24
    static let maximumBytes = 256 * 1024
    var version = 1
    var selectedID: UUID?
    var providers: [ProviderConfiguration]
    func validated() throws -> Self {
        guard version == 1, providers.count <= Self.maximumProviders,
              Set(providers.map(\.id)).count == providers.count,
              selectedID == nil || providers.contains(where: { $0.id == selectedID }) else {
            throw AgentFailure.message("服务商配置格式无效，已停止覆盖保存。")
        }
        for provider in providers {
            // Legacy settings may have no model; preserve them without inventing a model.
            guard !provider.label.isEmpty, provider.label.utf8.count <= 128,
                  provider.model.utf8.count <= 256,
                  !provider.label.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
                  !provider.model.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
                throw AgentFailure.message("服务商配置超出上限或包含控制字符。")
            }
            _ = try ProviderEndpoint.resolve(baseURL: provider.baseURL, appendV1: provider.appendV1)
            guard provider.usesLegacyKey || provider.credentialID != nil else {
                throw AgentFailure.message("服务商密钥引用无效。")
            }
        }
        return self
    }
    static func legacy(endpoint: String, model: String) -> Self {
        // Keep original endpoint semantics; a blank root previously implied /v1.
        let id = UUID(uuidString: "B98D30C7-1550-4F5E-9E3F-DF60B15AFB01")!
        let path = URLComponents(string: endpoint)?.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""
        let old = ProviderConfiguration(id: id, label: "OpenAI", baseURL: endpoint, appendV1: path.isEmpty,
                                        model: model, usesLegacyKey: true, credentialID: nil)
        return Self(selectedID: id, providers: [old])
    }
}
