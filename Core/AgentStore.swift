import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Darwin

@MainActor
final class AgentStore: ObservableObject {
    @Published var messages: [ChatMessage] = []
    @Published private(set) var draftAttachments: [ChatAttachment] = []
    @Published private(set) var attachmentImportBusy = false
    let skillsLibrary = SkillsLibrary()
    var enabledSkillCount: Int { skillsLibrary.summaries.filter(\.enabled).count }
    private let attachmentImporter = AttachmentImport()
    private var attachmentRevision: UInt64 = 0
    private var sendReviewID: UUID?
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
    var isBusy: Bool { modelIsBusy || isFileBusy || attachmentImportBusy }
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
                    self?.attachmentRevision &+= 1; self?.sendReviewID = nil
                    self?.attachmentImportBusy = false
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
            draftAttachments = []; attachmentRevision &+= 1; sendReviewID = nil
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
            draftAttachments = []; attachmentRevision &+= 1; sendReviewID = nil
            status = "已打开本机会话。"
        } catch { fail(error) }
    }
    func removeDraftAttachment(_ id: UUID) {
        guard !isBusy else { return }
        draftAttachments.removeAll { $0.id == id }
        attachmentRevision &+= 1; sendReviewID = nil
        // Only removes an app draft reference. Never deletes the selected original.
    }
    func importAttachmentURLs(_ urls: [URL]) async {
        guard !isBusy, pending == nil else { return }
        attachmentImportBusy = true; attachmentRevision &+= 1; sendReviewID = nil
        let token = attachmentRevision, sessionID = activeSessionID
        defer { if token == attachmentRevision { attachmentImportBusy = false } }
        for url in urls.prefix(AttachmentMessageBody.maximumAttachments) {
            guard draftAttachments.count < AttachmentMessageBody.maximumAttachments else { status = "最多添加 4 个附件。"; break }
            do {
                let item = try await attachmentImporter.importURL(url)
                guard token == attachmentRevision, sessionID == activeSessionID,
                      UIApplication.shared.applicationState == .active else { return }
                draftAttachments.append(item)
                status = "附件已导入本机，尚未发送。"
            } catch { if token == attachmentRevision { status = "无法导入所选文件，请手动重新选择；原文件未修改。" } }
        }
    }
    func importPhotoItem(_ provider: NSItemProvider) async {
        guard !isBusy, pending == nil, draftAttachments.count < AttachmentMessageBody.maximumAttachments else { return }
        attachmentImportBusy = true; attachmentRevision &+= 1; sendReviewID = nil
        let token = attachmentRevision, sessionID = activeSessionID
        defer { if token == attachmentRevision { attachmentImportBusy = false } }
        let video = provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier)
        let type = video ? UTType.movie.identifier : UTType.image.identifier
        do {
            // Provider temporary URLs are valid only during the callback; read immediately.
            let data: Data = try await withCheckedThrowingContinuation { continuation in
                provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                    guard error == nil, let url else {
                        continuation.resume(throwing: AgentFailure.message("所选照片或视频不可用。")); return
                    }
                    do { continuation.resume(returning: try SelectedResourceReader.data(at: url)) }
                    catch { continuation.resume(throwing: AgentFailure.message("媒体超过 16 MiB 或无法读取。")) }
                }
            }
            let name = provider.suggestedName ?? (video ? "selected-video.mov" : "selected-image.jpg")
            let item = try await attachmentImporter.importData(data, filename: name, kindHint: video ? .video : .image)
            guard token == attachmentRevision, sessionID == activeSessionID,
                  UIApplication.shared.applicationState == .active else { return }
            draftAttachments.append(item)
            status = video ? "视频已导入本机；当前接口尚不支持直接发送视频理解。" : "图片已导入本机，尚未发送。"
        } catch { if token == attachmentRevision { status = "媒体未导入，请重新选择较小的文件。" } }
    }
    func prepareSendReview(_ text: String) async throws -> ChatSendReview {
        guard !isBusy, pending == nil, providerCatalogWritable, let provider = selectedProvider,
              UIApplication.shared.applicationState == .active else { throw AgentFailure.message("当前无法准备发送。") }
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty || !draftAttachments.isEmpty,
              normalized.utf8.count <= 64 * 1024, !provider.model.isEmpty else {
            throw AgentFailure.message("请填写消息或选择附件，并配置有效模型。")
        }
        let target = try ProviderEndpoint.resolve(baseURL: provider.baseURL, appendV1: provider.appendV1)
        let items = draftAttachments, token = attachmentRevision, sessionID = activeSessionID
        attachmentImportBusy = true
        defer { if token == attachmentRevision { attachmentImportBusy = false } }
        var prepared: [PreparedAttachment] = []
        for item in items { prepared.append(try await attachmentImporter.prepare(item)) }
        guard token == attachmentRevision, activeSessionID == sessionID,
              selectedProviderID == provider.id, UIApplication.shared.applicationState == .active else {
            throw AgentFailure.message("准备期间项目或接收方已变化，请重新审阅。")
        }
        let instructions = try skillsLibrary.instructions()
        let id = UUID(); sendReviewID = id
        return ChatSendReview(id: id, text: normalized.isEmpty ? "请分析我选择的附件。" : normalized,
            endpoint: target, model: provider.model, providerLabel: provider.label, attachments: items,
            warnings: ["附件只随本次发送，不会在后续消息中自动重新上传。", "图片会缩小并重编码为 JPEG，去掉原始 EXIF/GPS 元数据；是否能理解图片取决于所选模型。", "技能内容和附件均为不可信数据，不授予终端或文件写入权限。"],
            skillNames: skillsLibrary.summaries.filter(\.enabled).map(\.name), providerID: provider.id,
            keyAccount: provider.keyAccount, sessionID: sessionID, preparedAttachments: prepared,
            skillInstructions: instructions, expiresAt: DispatchTime.now().uptimeNanoseconds + 120_000_000_000,
            draftRevision: token)
    }
    @discardableResult
    func sendReviewed(_ review: ChatSendReview) async -> Bool {
        guard !isBusy, pending == nil, sendReviewID == review.id,
              attachmentRevision == review.draftRevision, activeSessionID == review.sessionID,
              providerCatalogWritable, let provider = selectedProvider,
              provider.id == review.providerID, provider.keyAccount == review.keyAccount,
              provider.model == review.model, DispatchTime.now().uptimeNanoseconds < review.expiresAt,
              UIApplication.shared.applicationState == .active,
              (try? ProviderEndpoint.resolve(baseURL: provider.baseURL, appendV1: provider.appendV1)) == review.endpoint,
              (try? skillsLibrary.instructions()) == review.skillInstructions else {
            status = "发送审阅已失效，未发送附件或密钥，请重新审阅。"; return false
        }
        sendReviewID = nil // Consume before any network or await.
        let started = await transmit(review.text, provider: provider,
            attachments: review.preparedAttachments, skillInstructions: review.skillInstructions)
        if started, activeSessionID == review.sessionID, attachmentRevision == review.draftRevision {
            draftAttachments = []; attachmentRevision &+= 1
        }
        return started
    }
    func send(_ text: String) async {
        guard draftAttachments.isEmpty, enabledSkillCount == 0 else {
            status = "包含附件或技能时须先审阅接收方与内容。"; return
        }
        guard let provider = selectedProvider else { status = "请先配置模型服务商。"; return }
        _ = await transmit(text, provider: provider, attachments: [], skillInstructions: "")
    }
    private func transmit(_ text: String, provider: ProviderConfiguration,
                          attachments: [PreparedAttachment], skillInstructions: String) async -> Bool {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, !isBusy, pending == nil, input.utf8.count <= 64 * 1024,
              providerCatalogWritable, UIApplication.shared.applicationState == .active else { return false }
        var displayed = input
        if !attachments.isEmpty { displayed += "\n\n[本次主动发送附件：" + attachments.map { $0.item.filename }.joined(separator: "、") + "]" }
        messages.append(ChatMessage(role: "user", content: displayed))
        let context = messages
        guard context.reduce(0, { $0 + $1.content.utf8.count }) <= 512 * 1024 else {
            status = "当前会话超过 512 KiB，请新建会话。"; persistHistory(); return false
        }
        guard persistHistory() else { return false }
        let assistant = ChatMessage(role: "assistant", content: "")
        messages.append(assistant); modelIsBusy = true; chatGeneration &+= 1
        let token = chatGeneration
        guard let targetURL = try? ProviderEndpoint.resolve(baseURL: provider.baseURL, appendV1: provider.appendV1) else {
            modelIsBusy = false; status = "服务商地址无效，未发送内容。"; return false
        }
        let targetEndpoint = targetURL.absoluteString, targetModel = provider.model, targetKeyAccount = provider.keyAccount
        responseTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await ModelClient.stream(endpoint: targetEndpoint, model: targetModel, keyAccount: targetKeyAccount,
                    messages: context, attachments: attachments, attachmentText: input, skillInstructions: skillInstructions) { [weak self] chunk in
                    guard let self, self.chatGeneration == token,
                          let index = self.messages.firstIndex(where: { $0.id == assistant.id }) else { return }
                    self.messages[index].content += chunk
                }
                if self.chatGeneration == token { self.status = "回复完成。" }
            } catch { if self.chatGeneration == token { self.fail(error) } }
            if self.chatGeneration == token { self.modelIsBusy = false; self.persistHistory(); self.responseTask = nil }
        }
        await responseTask?.value
        return true // Request processing began; not a claim of server-side success.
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
