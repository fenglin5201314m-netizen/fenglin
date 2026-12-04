import Foundation
import SwiftUI
import UIKit
import Darwin

@MainActor
final class AgentStore: ObservableObject {
    @Published var messages: [ChatMessage] = []
    @Published var workspaces: [WorkspaceInfo] = []
    @Published var selectedWorkspaceID: UUID?
    @Published var files: [ProjectFile] = []
    @Published var selectedFile: ProjectFile?
    @Published var editorText = ""
    @Published private(set) var pending: MutationApproval?
    @Published var activities: [ActivityEntry] = []
    @Published var endpoint = "https://api.openai.com/v1"
    @Published var model = ""
    @Published var status = "源码原型：本机执行引擎未启用"
    @Published var isBusy = false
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
        if let data = try? Data(contentsOf: storage.appendingPathComponent("chat.json")),
           let history = try? JSONDecoder().decode([ChatMessage].self, from: data) { messages = history }
        NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification,
            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.invalidatePending(); self?.stopGeneration() }
            }
    }
    private func record(_ text: String) {
        activities.insert(ActivityEntry(text: text), at: 0)
        if activities.count > 200 { activities.removeLast(activities.count - 200) }
    }
    private func fail(_ error: Error) { status = error.localizedDescription; record(status) }
    private func persistHistory() {
        do {
            let data = try JSONEncoder().encode(messages)
            try data.write(to: storage.appendingPathComponent("chat.json"), options: [.atomic, .completeFileProtection])
        } catch { status = "历史保存失败，未记录响应正文或凭据。" }
    }
    private func invalidatePending() { broker.invalidate(); pending = nil }
    func denyPending() { invalidatePending(); record("已取消文件改动，未写入原文件。") }
    func loadSettings() {
        endpoint = UserDefaults.standard.string(forKey: "endpoint") ?? "https://api.openai.com/v1"
        model = UserDefaults.standard.string(forKey: "model") ?? ""
    }
    func saveSettings(apiKey: String) {
        do {
            if !apiKey.isEmpty { try KeychainStore.save(apiKey) }
            UserDefaults.standard.set(endpoint, forKey: "endpoint")
            UserDefaults.standard.set(model, forKey: "model")
            status = "设置已保存；API Key 仅存储于本机 Keychain。"
        } catch { fail(error) }
    }
    private func stopGeneration() {
        responseTask?.cancel(); responseTask = nil; chatGeneration &+= 1; isBusy = false
    }
    func newChat() {
        stopGeneration(); invalidatePending(); messages.removeAll(); persistHistory()
    }
    func send(_ text: String) async {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, !isBusy, input.utf8.count <= 64 * 1024 else { return }
        messages.append(ChatMessage(role: "user", content: input))
        let context = messages
        guard context.reduce(0, { $0 + $1.content.utf8.count }) <= 512 * 1024 else {
            status = "当前会话超过 512 KiB，请新建会话。"; persistHistory(); return
        }
        let assistant = ChatMessage(role: "assistant", content: "")
        messages.append(assistant); isBusy = true; chatGeneration &+= 1
        let token = chatGeneration, targetEndpoint = endpoint, targetModel = model
        responseTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await ModelClient.stream(endpoint: targetEndpoint, model: targetModel, messages: context) { [weak self] chunk in
                    guard let self, self.chatGeneration == token,
                          let index = self.messages.firstIndex(where: { $0.id == assistant.id }) else { return }
                    self.messages[index].content += chunk
                }
                if self.chatGeneration == token { self.status = "回复完成。" }
            } catch {
                if self.chatGeneration == token { self.fail(error) }
            }
            if self.chatGeneration == token { self.isBusy = false; self.persistHistory(); self.responseTask = nil }
        }
        await responseTask?.value
    }
    private func withGrant<T>(_ id: UUID, _ operation: (URL) throws -> T) throws -> T {
        guard let grant = grants.first(where: { $0.id == id }) else { throw AgentFailure.message("请先授权项目文件夹。") }
        var stale = false
        let url = try URL(resolvingBookmarkData: grant.bookmark, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale else { throw AgentFailure.message("文件夹授权已失效，请重新选择；未尝试扩大权限。") }
        guard url.startAccessingSecurityScopedResource() else { throw AgentFailure.message("无法取得文件夹访问权限，请重新授权。") }
        defer { url.stopAccessingSecurityScopedResource() }
        return try operation(url)
    }
    private func coordinated<T>(root: URL, write: Bool, _ operation: (URL) throws -> T) throws -> T {
        var coordinationError: NSError?
        var result: Result<T, Error>?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        if write {
            coordinator.coordinate(writingItemAt: root, options: [], error: &coordinationError) { result = Result { try operation($0) } }
        } else {
            coordinator.coordinate(readingItemAt: root, options: [], error: &coordinationError) { result = Result { try operation($0) } }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw AgentFailure.message("文件提供程序没有授予协调访问。") }
        return try result.get()
    }
    func importFolder(_ url: URL) async {
        invalidatePending()
        guard url.startAccessingSecurityScopedResource() else { status = "无法访问所选文件夹。"; return }
        defer { url.stopAccessingSecurityScopedResource() }
        do {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else { throw AgentFailure.message("请选择真实文件夹，不支持符号链接。") }
            let bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            let grant = PersistedWorkspace(id: UUID(), name: url.lastPathComponent, bookmark: bookmark)
            grants.append(grant)
            try JSONEncoder().encode(grants).write(to: storage.appendingPathComponent("grants.json"), options: [.atomic, .completeFileProtection])
            workspaces = grants.map { WorkspaceInfo(id: $0.id, name: $0.name) }
            record("已授权读取文件夹；写入仍必须逐次确认。")
            await selectWorkspace(grant.id)
        } catch { fail(error) }
    }
    func selectWorkspace(_ id: UUID) async {
        invalidatePending(); selectedWorkspaceID = id; selectedFile = nil; openedVersion = nil; editorText = ""
        do {
            files = try withGrant(id) { root in try coordinated(root: root, write: false) { root in
                let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey]
                guard let list = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: [.skipsPackageDescendants, .skipsHiddenFiles]) else { throw AgentFailure.message("无法枚举文件夹。") }
                var output: [ProjectFile] = []
                while let url = list.nextObject() as? URL {
                    let info = try url.resourceValues(forKeys: keys)
                    if info.isSymbolicLink == true { list.skipDescendants(); continue }
                    let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
                    guard url.path.hasPrefix(prefix) else { list.skipDescendants(); continue }
                    let path = String(url.path.dropFirst(prefix.count))
                    _ = try SafeFileIO.components(path)
                    output.append(ProjectFile(relativePath: path, isDirectory: info.isDirectory == true))
                    if output.count >= 1000 { break }
                }
                return output.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
            }}
            status = "项目读取完成（最多显示 1000 项）；没有自动上传文件。"
        } catch { files = []; fail(error) }
    }
    func openFile(_ file: ProjectFile) async {
        invalidatePending(); openedVersion = nil; selectedFile = nil; editorText = ""
        guard !file.isDirectory, let id = selectedWorkspaceID else { return }
        do {
            let version = try withGrant(id) { root in try coordinated(root: root, write: false) { try SafeFileIO.read(root: $0, path: file.relativePath) } }
            guard let text = String(data: version.data, encoding: .utf8) else { throw AgentFailure.message("当前编辑器仅支持 UTF-8 文本文件。") }
            openedVersion = version; selectedFile = file; editorText = text
        } catch { fail(error) }
    }
    func requestSave() async {
        guard let id = selectedWorkspaceID, let file = selectedFile, let original = openedVersion else { return }
        do { pending = try broker.prepare(workspaceID: id, path: file.relativePath, original: original, replacement: Data(editorText.utf8)) }
        catch { fail(error) }
    }
    func requestDelete(_ file: ProjectFile) async {
        invalidatePending()
        guard !file.isDirectory, let id = selectedWorkspaceID else { status = "首版不支持目录删除。"; return }
        do {
            let original = try withGrant(id) { root in try coordinated(root: root, write: false) { try SafeFileIO.read(root: $0, path: file.relativePath) } }
            pending = try broker.prepare(workspaceID: id, path: file.relativePath, original: original, replacement: nil)
        } catch { fail(error) }
    }
    func approvePending(requestID: UUID, workspaceID: UUID) async {
        guard let request = pending, request.id == requestID, request.workspaceID == workspaceID,
              let id = selectedWorkspaceID, id == workspaceID,
              UIApplication.shared.applicationState == .active else { return }
        // This method is invoked only by the separate human approval sheet.
        pending = nil
        do {
            let operation = try broker.consumeExplicitApproval(requestID: request.id, workspaceID: id)
            try withGrant(id) { root in try coordinated(root: root, write: true) {
                try SafeFileIO.commit(root: $0, path: operation.path, expected: operation.expected, replacement: operation.replacement)
            }}
            record("已执行一次明确批准的\(request.kind)：\(request.relativePath)")
            await selectWorkspace(id)
        } catch { broker.invalidate(); fail(error) }
    }
}
