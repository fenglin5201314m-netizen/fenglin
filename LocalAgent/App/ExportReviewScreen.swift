import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct ExportReview: Identifiable {
    let id = UUID()
    let workspaceID: UUID
    let relativePath: String
    let before: String
    let after: String
    let document: ExportDocument
    let filename: String
    let deadline = DispatchTime.now().uptimeNanoseconds + 120_000_000_000
}

/// Export is a separate user-driven Save As flow, not automatic original replacement.
@MainActor
struct ExportReviewScreen: View {
    @EnvironmentObject private var store: AgentStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let review: ExportReview
    @State private var acknowledged = false
    @State private var showsExporter = false
    @State private var status = ""

    private var current: Bool {
        store.selectedWorkspaceID == review.workspaceID && !store.isBusy &&
        UIApplication.shared.applicationState == .active &&
        DispatchTime.now().uptimeNanoseconds < review.deadline
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label("手动导出修改副本", systemImage: "square.and.arrow.up")
                        .font(.title2.bold())
                    Text("本操作不会自动改写所读取的原件。核对内容后，你还需要在 iOS 文件面板选择目标位置并点保存。若选择覆盖，请再次核对系统的替换提示。")
                    Text(verbatim: review.relativePath)
                        .font(.system(.subheadline, design: .monospaced))
                        .textSelection(.enabled)
                    Text("修改前").font(.headline)
                    MonospacePreview(text: review.before)
                    Text("待导出内容 · 已冻结").font(.headline)
                    MonospacePreview(text: review.after)
                    Text("SHA-256：" + SafeFileIO.digest(review.document.data))
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                    Toggle("我已核对内容，并将自行选择保存位置", isOn: $acknowledged)
                    Text("取消或未选择目标不会由 App 写入原文件。系统文件提供者的保存/覆盖行为仍需实机验收；本流程不是已验收的自动文件事务。")
                        .font(.caption).foregroundStyle(.secondary)
                    if !status.isEmpty { Text(status).font(.footnote).foregroundStyle(.orange) }
                }.padding()
            }
            .navigationTitle("导出确认")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(showsExporter)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("选择保存位置") {
                        guard acknowledged, current else {
                            acknowledged = false; status = "请求已过期或当前项目已变化，请关闭后重新导出。"; return
                        }
                        showsExporter = true
                    }.disabled(!acknowledged || !current || showsExporter)
                }
            }
            .fileExporter(isPresented: $showsExporter, document: review.document,
                          contentType: .data, defaultFilename: review.filename) { result in
                switch result {
                case .success:
                    status = "系统报告所选目标已保存；如果你选择了覆盖，该目标已被替换。"
                    store.recordExportResult(success: true)
                case .failure:
                    status = "系统未报告保存成功，可能已取消或提供者失败；不会自动重试。"
                    store.recordExportResult(success: false)
                }
                acknowledged = false
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { acknowledged = false }
            }
        }
        .interactiveDismissDisabled(showsExporter)
    }
}
