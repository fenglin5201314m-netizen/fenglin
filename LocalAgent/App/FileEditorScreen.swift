import SwiftUI
import UniformTypeIdentifiers
import UIKit

@MainActor
struct FileEditorScreen: View {
    @EnvironmentObject private var store: AgentStore
    @Environment(\.dismiss) private var dismiss
    @State private var initialText = ""
    @State private var capturedInitialText = false
    @State private var confirmLeave = false
    @FocusState private var editorFocused: Bool

    private var hasEdits: Bool { capturedInitialText && store.editorText != initialText }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let file = store.selectedFile {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: file.relativePath)
                        .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                        .textSelection(.enabled)
                    Label("暂存编辑 · 尚不代表磁盘文件已更新", systemImage: "doc.badge.clock")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("保存只会创建审批。请在独立确认页核对目标、修改前和修改后内容；拒绝不会写回文件。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: .secondarySystemBackground))
                TextEditor(text: $store.editorText)
                    .font(.system(.body, design: .monospaced))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($editorFocused)
                    .disabled(store.isBusy || store.pending != nil)
                    .accessibilityLabel("文件暂存副本文本")
                    .padding(.horizontal, 8)
                StoreStatusView()
                Divider()
                HStack {
                    Button(role: .destructive) {
                        editorFocused = false
                        Task { await store.requestDelete(file) }
                    } label: {
                        Label("请求删除", systemImage: "trash")
                    }
                    Spacer()
                    Button {
                        editorFocused = false
                        Task { await store.requestSave() }
                    } label: {
                        Label("审阅并保存", systemImage: "checkmark.shield")
                    }
                    .buttonStyle(.borderedProminent)
                }
                .disabled(store.isBusy || store.pending != nil)
                .padding()
                .background(.bar)
            } else {
                ContentUnavailableView("没有打开的文件", systemImage: "doc", description: Text("返回列表，选择一个可读取的文本文件。"))
            }
        }
        .navigationTitle("暂存编辑")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    if hasEdits { confirmLeave = true } else { dismiss() }
                } label: {
                    Label("文件", systemImage: "chevron.left")
                }
                .disabled(store.isBusy || store.pending != nil)
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { editorFocused = false }
            }
        }
        .confirmationDialog("离开暂存编辑器？", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("离开编辑器") { dismiss() }
            Button("继续编辑", role: .cancel) {}
        } message: {
            Text("离开不会保存或批准任何操作。重新打开文件可能替换当前暂存内容；如需保留修改，请先审阅并保存。")
        }
        .onAppear {
            guard !capturedInitialText else { return }
            initialText = store.editorText
            capturedInitialText = true
        }
    }
}
