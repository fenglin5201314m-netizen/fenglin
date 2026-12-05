import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct SkillsScreen: View {
    @ObservedObject var library: SkillsLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var showingImporter = false
    @State private var reading = false
    @State private var review: SkillReviewSnapshot?
    @State private var pendingEnable: SkillSummary?
    @State private var showingEnableConfirmation = false
    @State private var errorMessage = ""
    @State private var showingError = false
    @State private var previewTask: Task<Void, Never>?

    var body: some View {
        List {
            Section("Skills / 插件说明") {
                Label("本版支持技能指令，不支持可执行插件", systemImage: "doc.text")
                    .font(.headline)
                Text("技能是你明确选择并审阅的文本。导入默认关闭；启用后，其全文会加入后续模型请求，并在发送前审阅中显示。请勿导入密码、密钥或其他不愿发送给模型的内容。")
                    .font(.footnote).foregroundStyle(.secondary)
                Text("不加载脚本、assets、依赖或同目录文件；不执行下载代码，不接入 MCP，不自动访问网络。技能声明的文件系统、网络或工具权限不会生效。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                Button {
                    showingImporter = true
                } label: {
                    Label("选择技能文件并审阅", systemImage: "doc.badge.plus")
                }
                .disabled(!library.canUse || reading || library.summaries.count >= 20)
                .accessibilityHint("只读取你选择的单个文件，不会自动导入或启用")
                if reading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在读取审阅副本…").foregroundStyle(.secondary)
                    }
                    Button("取消读取") { previewTask?.cancel() }
                }
                Text("仅 SKILL.md、.md 或 .txt UTF-8 普通文件，单个不超过 64 KiB。最多 20 项；启用内容合计不超过 256 KiB。目录和 ZIP 不支持。")
                    .font(.footnote).foregroundStyle(.secondary)
            } header: {
                Text("先审阅，后明确导入")
            }
            Section("本地技能（\(library.summaries.count) / 20）") {
                if library.summaries.isEmpty {
                    Text(library.canUse ? "尚无已导入技能" : "技能已进入保护状态")
                        .foregroundStyle(.secondary)
                }
                ForEach(library.summaries) { summary in
                    skillRow(summary)
                }
            }
            Section("存储状态") {
                Text(verbatim: library.status).font(.footnote)
                if !library.canUse {
                    Label("已停止读用及写入；不会重置或覆盖原目录。", systemImage: "lock.shield")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Text("技能副本只保存在本应用私有目录，以原始全文的 SHA-256 校验；原文件不会被修改。本页不提供删除或覆盖操作。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Skills 技能")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("返回设置") { dismiss() }.accessibilityIdentifier("skills.back")
            }
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.plainText, .item],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard urls.count == 1, let url = urls.first else {
                    presentError("请只选择一个技能文本文件。")
                    return
                }
                readPreview(url)
            case .failure:
                // Provider errors can contain private paths; never display them verbatim.
                presentError("没有读取技能文件。你可以重新选择；未导入任何内容。")
            }
        }
        .sheet(item: $review) { snapshot in
            SkillImportReview(document: snapshot.document) {
                try library.install(snapshot.document)
            }
        }
        .alert("明确启用技能？", isPresented: $showingEnableConfirmation, presenting: pendingEnable) { summary in
            Button("取消", role: .cancel) { pendingEnable = nil }
            Button("明确启用") {
                changeEnabled(summary.id, enabled: true)
                pendingEnable = nil
            }
        } message: { summary in
            Text("启用“\(summary.name)”后，其内容会在后续发送前审阅中显示，并发送给模型；不赋予文件系统、网络或其他权限。技能文本是不可信输入，请自行检查。")
        }
        .alert("技能操作未完成", isPresented: $showingError) {
            Button("好", role: .cancel) {}
        } message: {
            Text(verbatim: errorMessage)
        }
        .onDisappear { previewTask?.cancel() }
    }

    private func skillRow(_ summary: SkillSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: {
                library.summaries.first(where: { $0.id == summary.id })?.enabled ?? false
            }, set: { requested in
                if requested {
                    pendingEnable = summary
                    showingEnableConfirmation = true
                } else {
                    changeEnabled(summary.id, enabled: false)
                }
            })) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: summary.name).font(.headline)
                    Text(summary.enabled ? "已启用 · 后续请求会包含全文" : "已关闭 · 不加入模型请求")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .disabled(!library.canUse || reading)
            if !summary.description.isEmpty {
                Text(verbatim: summary.description).font(.footnote).foregroundStyle(.secondary)
            }
            Text("SHA-256").font(.caption2).foregroundStyle(.secondary)
            Text(verbatim: summary.sha256)
                .font(.caption2.monospaced()).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 5)
    }

    private func readPreview(_ url: URL) {
        guard !reading else { return }
        reading = true
        previewTask = Task { @MainActor in
            defer { reading = false; previewTask = nil }
            do {
                let document = try await library.preview(url: url)
                try Task.checkCancellation()
                review = SkillReviewSnapshot(document: document)
            } catch is CancellationError {
                // Cancel is not import consent. The review snapshot is simply discarded.
            } catch {
                presentError(error.localizedDescription)
            }
        }
    }

    private func changeEnabled(_ id: UUID, enabled: Bool) {
        do { try library.setEnabled(id, enabled: enabled) }
        catch { presentError(error.localizedDescription) }
    }

    private func presentError(_ message: String) {
        errorMessage = message
        showingError = true
    }
}

private struct SkillReviewSnapshot: Identifiable {
    let id = UUID()
    let document: SkillDocument
}

@MainActor
private struct SkillImportReview: View {
    let document: SkillDocument
    let onInstall: () throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var accepted = false
    @State private var errorMessage = ""
    @State private var showingError = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("不可信文本 · 尚未导入", systemImage: "exclamationmark.shield")
                        .font(.headline)
                    Text("请检查下面的完整原文。导入仅保存本机副本，默认关闭；不会运行脚本、加载 assets、扫描目录或触发网络请求。文本中的任何权限声明均不生效。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text("启用后的技能全文会随你确认的模型请求发送；请勿导入秘密或不愿发送的个人资料。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("名称与说明") {
                    Text(verbatim: document.summary.name).font(.headline).textSelection(.enabled)
                    if !document.summary.description.isEmpty {
                        Text(verbatim: document.summary.description).textSelection(.enabled)
                    }
                    Text("\(document.body.utf8.count) 字节 · UTF-8")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("SHA-256（完整原文）").font(.caption).foregroundStyle(.secondary)
                    Text(verbatim: document.summary.sha256)
                        .font(.caption.monospaced()).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Section("完整原文（包括 frontmatter）") {
                    // Literal text only: no Markdown link/image loading or HTML rendering.
                    Text(verbatim: document.body)
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Section {
                    Toggle("我已审阅全文，知悉这是不可信的模型指令文本", isOn: $accepted)
                    Button("明确导入（默认关闭）") {
                        do {
                            try onInstall()
                            dismiss()
                        } catch {
                            errorMessage = error.localizedDescription
                            showingError = true
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(!accepted)
                    .accessibilityHint("保存已审阅副本到本应用，保持关闭，不会发送或执行")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("导入前审阅")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .alert("未导入技能", isPresented: $showingError) {
                Button("好", role: .cancel) {}
            } message: {
                Text(verbatim: errorMessage)
            }
        }
    }
}
