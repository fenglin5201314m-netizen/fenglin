import SwiftUI
import UIKit

/// Attempts a single user-entered path with existing OS permissions only.
/// No sandbox exception, container enumeration, token acquisition, or original writes.
@MainActor
struct ManualFileAccessScreen: View {
    @EnvironmentObject private var store: AgentStore
    @State private var path = ""
    @State private var showsPicker = false
    @State private var queuedURLs: [URL] = []
    var body: some View {
        List {
            Section("文件访问") {
                Text("可以读取本应用可访问的文件，或由你通过系统文件面板授权其他位置。不会自动扫描其他 App、取得 root 或取消文件保护。")
                    .font(.footnote).foregroundStyle(.secondary)
                Button { showsPicker = true } label: {
                    Label("手动选择文件", systemImage: "doc.badge.plus")
                }.disabled(store.isBusy)
            }
            Section("尝试已有可读路径") {
                TextField("绝对文件路径", text: $path)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .font(.footnote.monospaced())
                    .accessibilityIdentifier("files.manualPath")
                Button("读取并导入本机草稿") {
                    let candidate = path.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard candidate.hasPrefix("/"), !candidate.contains("\0"), candidate.utf8.count <= 2048 else {
                        store.status = "请输入有效绝对路径；也可以直接点手动选择文件。"; return
                    }
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    Task { await store.importAttachmentURLs([URL(fileURLWithPath: candidate)]) }
                }.disabled(store.isBusy || path.isEmpty)
                Text("这不是全盘访问开关。若 iOS 拒绝读取，不尝试绕过，改用上方“手动选择文件”。导入只复制到草稿，不会发送或执行。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("访问状态") { Text(store.status).font(.footnote).textSelection(.enabled) }
            Section("修改与删除") {
                Text("路径输入只提供只读导入。原件修改、覆盖、移动、删除需要单独明确授权；当前自动提交后端仍禁用。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("文件访问")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showsPicker, onDismiss: {
            let urls = queuedURLs; queuedURLs = []
            if !urls.isEmpty { Task { await store.importAttachmentURLs(urls) } }
        }) {
            ChatDocumentPicker { urls in queuedURLs = urls; showsPicker = false }
                onCancel: { showsPicker = false }
        }
    }
}
