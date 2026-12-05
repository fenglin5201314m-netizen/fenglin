import Foundation
import SwiftUI
import UIKit
import Darwin

@MainActor
final class AgentStore: ObservableObject {
    @Published var messages: [ChatMessage] = []
    @Published private(set) var sessions: [ChatSessionSummary] = []
    @Published private(set) var activeSessionID = UUID()
    private var archive = ConversationArchive()
    private var archiveWritable = true
    @Published var workspaces: [WorkspaceInfo] = []
    @Published var selectedWorkspaceID: UUID?
    @Published var files: [ProjectFile] = []
    @Published var selectedFile: ProjectFile?
    @Published var editorText = ""
    @Published private(set) var pending: MutationApproval?
    @Published var activities: [ActivityEntry] = []
    @Published var endpoint = "https://api.openai.com/v1"
    @Published private(set) var providers: [ProviderConfiguration] = []
    @Published private(set) var selectedProviderID: UUID?
    private var providerCatalogWritable = true
    var selectedProvider: ProviderConfiguration? { providers.first { $0.id == selectedProviderID } }
    @Published var model = ""
    @Published var status = "源码原型：本机执行引擎未启用"
    @Published private var modelIsBusy = false
    @Published private(set) var isFileBusy = false
    var isBusy: Bool { modelIsBusy || isFileBusy }
    var isReplying: Bool { modelIsBusy }
    private let fileReader = FileReadWorker()
    private var fileGeneration: UInt64 = 0
    private let broker = ApprovalBroker()
    private var grants: [PersistedWorkspace] = []
    private var openedVersion: ReadVersion?
    private var responseTask: Task<Void, Never>?
    private var chatGeneration: UInt64 = 0
    private var storage: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LocalAgent", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
        return url
    }
    init() {
        loadSettings()
        if let data = try? Data(contentsOf: storage.appendingPathComponent("grants.json")),
           let saved = try? JSONDecoder().decode([PersistedWorkspace].self, from: data) {
            grants = saved; workspaces = saved.map { WorkspaceInfo(id: $0.id, name: $0.name) }
        }
        let archiveURL = storage.appendingPathComponent("conversations.json")
        do {
            if FileManager.default.fileExists(atPath: archiveURL.path) {
                let attributes = try FileManager.default.attributesOfItem(atPath: archiveURL.path)
                guard let bytes = attributes[.size] as? NSNumber,
                      bytes.intValue <= ConversationArchive.maximumBytes else {
                    throw AgentFailure.message("会话历史超过安全读取上限。")
                }
                archive = try JSONDecoder().decode(ConversationArchive.self, from: Data(contentsOf: archiveURL)).validated()
            } else {
                let legacyURL = storage.appendingPathComponent("chat.json")
                if FileManager.default.fileExists(atPath: legacyURL.path) {
                    let attributes = try FileManager.default.attributesOfItem(atPath: legacyURL.path)
                    guard let bytes = attributes[.size] as? NSNumber,
                          bytes.intValue <= ConversationArchive.maximumBytes else { throw AgentFailure.message("旧版历史超过读取上限。") }
                    let legacy = try JSONDecoder().decode([ChatMessage].self, from: Data(contentsOf: legacyURL))
                    archive = try ConversationArchive(legacyMessages: legacy).validated()
                }
            }
        } catch {
            archiveWritable = false
            status = "历史读取失败，已停止自动保存以保护原记录。"
        }
        messages = archive.activeMessages
        activeSessionID = archive.activeID; sessions = archive.summaries
        NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification,
            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.invalidatePending(); self?.stopGeneration()
                    self?.fileGeneration &+= 1; self?.isFileBusy = false
                }
            }
    }
    private func record(_ text: String) {
        activities.insert(ActivityEntry(text: text), at: 0)
        if activities.count > 200 { activities.removeLast(activities.count - 200) }
    }
    func recordExportResult(success: Bool) {
        let text = success ? "系统报告导出目标已保存；若你在文件面板选择覆盖，所选目标可能已替换。" : "系统未报告副本导出成功；未自动重试。"
        status = text; record(text)
    }
    private func fail(_ error: Error) { status = error.localizedDescription; record(status) }
    @discardableResult
    private func persistHistory() -> Bool {
        guard archiveWritable else { status = "历史处于保护状态，未覆盖原记录。"; return false }
        do {
            var updated = archive
            try updated.updateCurrent(messages)
            try writeArchive(updated)
            archive = updated; sessions = updated.summaries
            return true
        } catch { status = "历史保存失败，原记录保持不变。"; return false }
    }
    private func writeArchive(_ value: ConversationArchive) throws {
        _ = try value.validated()
        let data = try JSONEncoder().encode(value)
        guard data.count <= ConversationArchive.maximumBytes else {
            throw AgentFailure.message("会话历史达到保存上限。")
        }
        try data.write(to: storage.appendingPathComponent("conversations.json"), options: [.atomic, .completeFileProtection])
    }
    private func invalidatePending() { broker.invalidate(); pending = nil }
    func denyPending() { invalidatePending(); record("已取消文件改动，未写入原文件。") }
    func loadSettings() {
        do {
            let url = storage.appendingPathComponent("providers.json")
            let catalog: ProviderCatalog
            if FileManager.default.fileExists(atPath: url.path) {
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                guard let size = attributes[.size] as? NSNumber,
                      size.intValue <= ProviderCatalog.maximumBytes else {
                    throw AgentFailure.message("服务商配置超出读取上限。")
                }
                catalog = try JSONDecoder().decode(ProviderCatalog.self, from: Data(contentsOf: url)).validated()
            } else {
                let legacyEndpoint = UserDefaults.standard.string(forKey: "endpoint") ?? "https://api.openai.com/v1"
                let legacyModel = UserDefaults.standard.string(forKey: "model") ?? ""
                catalog = try ProviderCatalog.legacy(endpoint: legacyEndpoint, model: legacyModel).validated()
            }
            providers = catalog.providers; selectedProviderID = catalog.selectedID
            providerCatalogWritable = true; syncSelectedProvider()
        } catch {
            providerCatalogWritable = false
            status = "服务商配置读取失败，未覆盖旧数据；请保留配置后重试。"
        }
    }
    private func syncSelectedProvider() {
        guard let provider = selectedProvider,
              let url = try? ProviderEndpoint.resolve(baseURL: provider.baseURL, appendV1: provider.appendV1) else {
            endpoint = ""; model = ""; return
        }
        endpoint = url.absoluteString; model = provider.model
    }
    func providerHasKey(_ provider: ProviderConfiguration) -> Bool {
        KeychainStore.contains(account: provider.keyAccount)
    }
    private func writeProviders(_ catalog: ProviderCatalog) throws {
        guard providerCatalogWritable else { throw AgentFailure.message("配置处于保护状态，未覆盖旧记录。") }
        _ = try catalog.validated()
        let data = try JSONEncoder().encode(catalog)
        guard data.count <= ProviderCatalog.maximumBytes else { throw AgentFailure.message("服务商配置超出保存上限。") }
        try data.write(to: storage.appendingPathComponent("providers.json"), options: [.atomic, .completeFileProtection])
    }
    func selectProvider(_ id: UUID) {
        guard !isBusy, pending == nil, providers.contains(where: { $0.id == id }) else { return }
        do {
            try writeProviders(ProviderCatalog(selectedID: id, providers: providers))
            selectedProviderID = id; syncSelectedProvider()
            status = "已切换服务商；未发送网络测试请求。"
        } catch { fail(error) }
    }
    @discardableResult
    func saveProvider(id: UUID?, draft: ProviderDraft, apiKey: String) -> Bool {
        guard !isBusy, pending == nil, UIApplication.shared.applicationState == .active else { return false }
        do {
            let normalized = try ProviderEndpoint.normalizedDraft(draft)
            let existing = id.flatMap { value in providers.first { $0.id == value } }
            guard id == nil || existing != nil else { throw AgentFailure.message("原服务商不存在，未保存。") }
            guard existing != nil || providers.count < ProviderCatalog.maximumProviders else {
                throw AgentFailure.message("最多保存 24 个服务商；不会自动删除旧配置。")
            }
            let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard key.utf8.count <= 8192,
                  !key.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
                throw AgentFailure.message("API Key 格式无效。")
            }
            guard !key.isEmpty || existing.map({ providerHasKey($0) }) == true else {
                throw AgentFailure.message("请填写 API Key；不会自动读取其他服务商的密钥。")
            }
            let configID = existing?.id ?? UUID()
            let credentialID = key.isEmpty ? existing?.credentialID : UUID()
            let updated = ProviderConfiguration(id: configID, label: normalized.label,
                baseURL: normalized.baseURL, appendV1: normalized.appendV1, model: normalized.model,
                usesLegacyKey: key.isEmpty ? (existing?.usesLegacyKey ?? false) : false,
                credentialID: credentialID)
            var all = providers
            if let index = all.firstIndex(where: { $0.id == configID }) { all[index] = updated }
            else { all.append(updated) }
            let selected = selectedProviderID ?? configID
            // Preflight serializable metadata before touching Keychain. New keys use fresh IDs.
            let catalog = try ProviderCatalog(selectedID: selected, providers: all).validated()
            guard providerCatalogWritable else { throw AgentFailure.message("配置处于保护状态，未保存。") }
            if !key.isEmpty { try KeychainStore.save(key, account: updated.keyAccount) }
            try writeProviders(catalog)
            providers = all; selectedProviderID = selected; syncSelectedProvider()
            status = "服务商已保存；未自动连接、获取模型或上传文件。"
            return true
        } catch { fail(error); return false }
    }
    func discoverModels(providerID: UUID?, baseURL: String, appendV1: Bool,
                        apiKey: String, expectedURL: URL) async throws -> [String] {
        try Task.checkCancellation()
        guard !isBusy, pending == nil, providerCatalogWritable,
              UIApplication.shared.applicationState == .active else { throw ModelDiscoveryError.cancelled }
        let url = try ProviderEndpoint.modelsURL(baseURL: baseURL, appendV1: appendV1)
        guard url == expectedURL else { throw ModelDiscoveryError.invalidEndpoint }
        let key: String
        if !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            key = apiKey
        } else {
            guard let id = providerID, let item = providers.first(where: { $0.id == id }) else {
                throw ModelDiscoveryError.missingKey
            }
            key = KeychainStore.load(account: item.keyAccount)
        }
        try Task.checkCancellation()
        // Only GET metadata. No messages, user files, model inference or logging of secrets.
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--model-catalog-ui-fixture") {
            guard url == ModelCatalogUIFixture.exactURL, key == "ui-fixture-key" else {
                throw ModelDiscoveryError.invalidEndpoint
            }
            return try await ModelDiscoveryClient.fetch(url: url, apiKey: key,
                protocolClasses: [ModelCatalogUIFixture.self])
        }
        #endif
        return try await ModelDiscoveryClient.fetch(url: url, apiKey: key)
    }
    private func stopGeneration() {
        let wasReplying = modelIsBusy
        responseTask?.cancel(); responseTask = nil; chatGeneration &+= 1; modelIsBusy = false
        if wasReplying { _ = persistHistory() }
    }
    func stopReply() {
        guard modelIsBusy else { return }
        stopGeneration(); status = "已停止回复；已接收的部分保留在当前会话。"
    }
    func newChat() {
        guard !isBusy, pending == nil, archiveWritable else { return }
        guard persistHistory() else { return }
        do {
            var updated = archive
            try updated.create(); try writeArchive(updated)
            invalidatePending(); archive = updated
            activeSessionID = updated.activeID; sessions = updated.summaries; messages = []
            status = "新会话"
        } catch { fail(error) }
    }
    func selectSession(_ id: UUID) {
        guard !isBusy, pending == nil, archiveWritable, id != activeSessionID else { return }
        guard persistHistory() else { return }
        do {
            var updated = archive; try updated.select(id); try writeArchive(updated)
            invalidatePending(); archive = updated
            activeSessionID = id; sessions = updated.summaries; messages = updated.activeMessages
            status = "已打开本机会话。"
        } catch { fail(error) }
    }
    func send(_ text: String) async {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, !isBusy, input.utf8.count <= 64 * 1024 else { return }
        guard providerCatalogWritable, let provider = selectedProvider else {
            status = "服务商配置不可用，未发送密钥或聊天内容。"; return
        }
        messages.append(ChatMessage(role: "user", content: input))
        let context = messages
        guard context.reduce(0, { $0 + $1.content.utf8.count }) <= 512 * 1024 else {
            status = "当前会话超过 512 KiB，请新建会话。"; persistHistory(); return
        }
        guard persistHistory() else { return }
        let assistant = ChatMessage(role: "assistant", content: "")
        messages.append(assistant); modelIsBusy = true; chatGeneration &+= 1
        let token = chatGeneration, targetEndpoint = endpoint, targetModel = model
        let targetKeyAccount = provider.keyAccount
        responseTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await ModelClient.stream(endpoint: targetEndpoint, model: targetModel, keyAccount: targetKeyAccount, messages: context) { [weak self] chunk in
                    guard let self, self.chatGeneration == token,
                          let index = self.messages.firstIndex(where: { $0.id == assistant.id }) else { return }
                    self.messages[index].content += chunk
                }
                if self.chatGeneration == token { self.status = "回复完成。" }
            } catch {
                if self.chatGeneration == token { self.fail(error) }
            }
            if self.chatGeneration == token { self.modelIsBusy = false; self.persistHistory(); self.responseTask = nil }
        }
        await responseTask?.value
    }
    private func requireGrant(_ id: UUID) throws -> PersistedWorkspace {
        guard let grant = grants.first(where: { $0.id == id }) else {
            throw AgentFailure.message("请先授权项目文件夹。")
        }
        return grant
    }
    private func beginRead() -> UInt64 {
        fileGeneration &+= 1; isFileBusy = true
        return fileGeneration
    }
    func importFolder(_ url: URL) async {
        guard !isBusy, pending == nil else { return }
        invalidatePending()
        let token = beginRead()
        do {
            let grant = try await fileReader.makeGrant(url: url)
            guard token == fileGeneration else { return }
            guard UIApplication.shared.applicationState == .active else { isFileBusy = false; return }
            var updated = grants; updated.append(grant)
            try JSONEncoder().encode(updated).write(to: storage.appendingPathComponent("grants.json"), options: [.atomic, .completeFileProtection])
            grants = updated
            workspaces = grants.map { WorkspaceInfo(id: $0.id, name: $0.name) }
            isFileBusy = false
            record("已授权读取文件夹；没有探测写入或自动上传文件。")
            await selectWorkspace(grant.id)
        } catch {
            guard token == fileGeneration else { return }
            isFileBusy = false; fail(error)
        }
    }
    func selectWorkspace(_ id: UUID) async {
        guard !isBusy, pending == nil else { return }
        invalidatePending(); selectedWorkspaceID = id; selectedFile = nil; openedVersion = nil; editorText = ""; files = []
        let token = beginRead()
        defer { if token == fileGeneration { isFileBusy = false } }
        do {
            let grant = try requireGrant(id)
            let items = try await fileReader.list(grant: grant)
            guard token == fileGeneration, selectedWorkspaceID == id,
                  UIApplication.shared.applicationState == .active else { return }
            files = items
            status = "项目读取完成（最多显示 1000 项）；没有自动上传文件。"
        } catch { if token == fileGeneration { files = []; fail(error) } }
    }
    func openFile(_ file: ProjectFile) async {
        guard !isBusy, pending == nil, !file.isDirectory, let id = selectedWorkspaceID else { return }
        invalidatePending(); openedVersion = nil; selectedFile = nil; editorText = ""
        let token = beginRead()
        defer { if token == fileGeneration { isFileBusy = false } }
        do {
            let grant = try requireGrant(id)
            let version = try await fileReader.read(grant: grant, path: file.relativePath)
            guard token == fileGeneration, selectedWorkspaceID == id,
                  UIApplication.shared.applicationState == .active else { return }
            guard let text = String(data: version.data, encoding: .utf8) else { throw AgentFailure.message("当前编辑器仅支持 UTF-8 文本文件。") }
            openedVersion = version; selectedFile = file; editorText = text
        } catch { if token == fileGeneration { fail(error) } }
    }
    func requestSave() async {
        guard !isBusy, pending == nil, UIApplication.shared.applicationState == .active else { return }
        guard let id = selectedWorkspaceID, let file = selectedFile, let original = openedVersion else { return }
        do { pending = try broker.prepare(workspaceID: id, path: file.relativePath, original: original, replacement: Data(editorText.utf8)) }
        catch { fail(error) }
    }
    func requestDelete(_ file: ProjectFile) async {
        guard !isBusy, pending == nil, !file.isDirectory, let id = selectedWorkspaceID else { return }
        invalidatePending()
        let token = beginRead()
        defer { if token == fileGeneration { isFileBusy = false } }
        do {
            let grant = try requireGrant(id)
            let original = try await fileReader.read(grant: grant, path: file.relativePath)
            guard token == fileGeneration, selectedWorkspaceID == id,
                  UIApplication.shared.applicationState == .active else { return }
            pending = try broker.prepare(workspaceID: id, path: file.relativePath, original: original, replacement: nil)
        } catch { if token == fileGeneration { fail(error) } }
    }
    func approvePending(requestID: UUID, workspaceID: UUID) async {
        guard let request = pending, request.id == requestID, request.workspaceID == workspaceID,
              let id = selectedWorkspaceID, id == workspaceID,
              UIApplication.shared.applicationState == .active else { return }
        // This method is invoked only by the separate human approval sheet.
        pending = nil
        do {
            let operation = try broker.consumeExplicitApproval(requestID: request.id, workspaceID: id)
            _ = operation
            // No writable scope or filesystem call: transaction backend is not qualified.
            throw AgentFailure.message("原文件提交尚未验收，本构建只预览提案；可在编辑器中手动导出副本。")
        } catch { broker.invalidate(); fail(error) }
    }
}
