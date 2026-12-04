import SwiftUI
import UniformTypeIdentifiers
import UIKit

@MainActor
struct MutationApprovalScreen: View {
    @EnvironmentObject private var store: AgentStore
    let approval: MutationApproval
    @State private var acknowledged = false
    @State private var isSubmitting = false
    @State private var workspaceName = ""
    @State private var workspaceID = ""

    private var isDeletion: Bool {
        let kind = approval.kind.lowercased()
        return kind.contains("delete") || kind.contains("remove") || kind.contains("删除")
    }
    private var isCurrent: Bool { store.pending?.id == approval.id }
    private var canApprove: Bool {
        acknowledged && isCurrent && !isSubmitting && !store.isBusy
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Label("需要你的独立授权", systemImage: "hand.raised.fill")
                        .font(.title2.bold())
                    Text("默认拒绝。模型回复、聊天中的“同意”以及关闭此页面都不是文件操作批准。每次只批准下面这一个待执行操作。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    targetDetails
                    if !ReleaseSafety.originalCommitsQualified {
                        Label("源码预览版：原文件提交未完成真机验收。即使确认，本构建也只校验请求，不会修改或删除原文件。", systemImage: "lock.shield")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                    if isDeletion {
                        Label("删除可能无法撤销。确认前请自行保留需要的副本。", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.red)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("修改前 · 快照预览").font(.headline)
                        MonospacePreview(text: approval.beforePreview, emptyLabel: "（修改前预览为空）")
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(isDeletion ? "修改后 · 删除结果预览" : "修改后 · 暂存内容预览")
                            .font(.headline)
                        MonospacePreview(text: approval.afterPreview, emptyLabel: isDeletion ? "（删除后文件不存在）" : "（修改后预览为空）")
                    }
                    Text("以上是审批服务提供的预览，可能不是完整文件。请核对完整相对路径和操作类型；不确定时选择拒绝。批准不会授予其他文件或未来操作权限。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle("我已核对目标路径、操作类型与前后预览", isOn: $acknowledged)
                        .font(.subheadline.weight(.semibold))
                        .disabled(isSubmitting || !isCurrent)
                    StoreStatusView()
                }
                .padding()
            }
            .navigationTitle("文件操作确认")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 12) {
                    Divider()
                    Button(role: .cancel) {
                        guard !isSubmitting, isCurrent else { return }
                        store.denyPending()
                    } label: {
                        Text("拒绝此操作（默认）")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSubmitting || !isCurrent)
                    Button(role: isDeletion ? .destructive : nil) {
                        guard canApprove else { return }
                        isSubmitting = true
                        Task {
                            guard store.pending?.id == approval.id else {
                                isSubmitting = false
                                acknowledged = false
                                return
                            }
                            await store.approvePending(requestID: approval.id, workspaceID: approval.workspaceID)
                            isSubmitting = false
                            acknowledged = false
                        }
                    } label: {
                        HStack {
                            if isSubmitting { ProgressView().tint(.white) }
                            Text(isDeletion ? "明确批准删除此文件" : "明确批准此文件操作")
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(isDeletion ? .red : .indigo)
                    .disabled(!canApprove)
                }
                .padding(.horizontal)
                .padding(.bottom, 12)
                .background(.bar)
            }
            .onAppear {
                workspaceID = approval.workspaceID.uuidString
                workspaceName = store.workspaces.first(where: { $0.id == approval.workspaceID })?.name ?? "（无工作区名称）"
            }
        }
        .interactiveDismissDisabled()
    }

    private var targetDetails: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("本次操作的确切目标").font(.headline)
            detail("工作目录", workspaceName)
            detail("工作区 ID", workspaceID)
            detail("相对路径", approval.relativePath)
            detail("操作类型（原始值）", approval.kind)
            detail("审批 ID", approval.id.uuidString)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private func detail(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: value)
                .font(.system(.subheadline, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }
}
