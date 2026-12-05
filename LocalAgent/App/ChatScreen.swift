import SwiftUI
import UIKit

@MainActor
struct ChatScreen: View {
    @EnvironmentObject private var store: AgentStore
    var onOpenSidebar: () -> Void = {}
    var onOpenProjects: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    var onOpenActivity: () -> Void = {}
    @State private var draft = ""
    @State private var confirmNewChat = false
    @State private var modal: ChatModal?
    @State private var queuedImport: ChatImportSelection?
    @State private var importingSelection = false
    @State private var attachmentImportStatus = ""
    @State private var showsReviewError = false
    @State private var reviewErrorMessage = ""
    @State private var preparingReview = false
    @State private var sendingReviewed = false
    @FocusState private var composerFocused: Bool

    private var canSwitch: Bool {
        !store.isBusy && !store.attachmentImportBusy && !importingSelection
            && !preparingReview && !sendingReviewed && store.pending == nil
    }
    private var canSend: Bool {
        (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !store.draftAttachments.isEmpty)
            && canSwitch
    }
    private var projectName: String {
        store.workspaces.first { $0.id == store.selectedWorkspaceID }?.name ?? "选择项目"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                contextBar
                if store.messages.isEmpty { emptyState } else { conversation }
            }
            .background(Color(uiColor: .systemBackground))
            .safeAreaInset(edge: .bottom, spacing: 0) { composer }
            .navigationTitle("LocalAgent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        composerFocused = false
                        onOpenSidebar()
                    } label: {
                        Image(systemName: "sidebar.left")
                            .frame(width: 32, height: 32)
                    }
                    .accessibilityLabel("打开对话与项目")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        if draft.isEmpty && store.draftAttachments.isEmpty {
                            startNewChat()
                        } else {
                            confirmNewChat = true
                        }
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .frame(width: 32, height: 32)
                    }
                    .disabled(!canSwitch)
                    .accessibilityLabel("新对话")
                }
            }
            .confirmationDialog("开始新对话？", isPresented: $confirmNewChat, titleVisibility: .visible) {
                Button("新建并清空草稿", action: startNewChat)
                Button("取消", role: .cancel) {}
            } message: {
                Text("已有对话会保留在侧栏，未发送的草稿会被清空。")
            }
            .sheet(item: $modal, onDismiss: importQueuedSelection) { destination in
                switch destination {
                case .documents:
                    ChatDocumentPicker { urls in
                        queuedImport = urls.isEmpty ? nil : .documents(urls)
                        importingSelection = !urls.isEmpty
                        modal = nil
                    } onCancel: {
                        modal = nil
                    }
                    .ignoresSafeArea()
                case .photos:
                    ChatPhotoPicker { providers in
                        queuedImport = providers.isEmpty ? nil : .photos(providers)
                        importingSelection = !providers.isEmpty
                        modal = nil
                    }
                    .ignoresSafeArea()
                case .review(let review):
                    SendReviewView(review: review) {
                        modal = nil
                    } onConfirm: {
                        confirmSend(review)
                    }
                }
            }
            .alert("未发送", isPresented: $showsReviewError) {
                Button("好", role: .cancel) {}
            } message: {
                Text(verbatim: reviewErrorMessage)
            }
            .onChange(of: store.activeSessionID) { _ in
                draft = ""
                modal = nil
                queuedImport = nil
                importingSelection = false
                attachmentImportStatus = ""
                composerFocused = false
            }
            .onChange(of: store.selectedProviderID) { _ in dismissReview() }
            .onChange(of: store.endpoint) { _ in dismissReview() }
            .onChange(of: store.model) { _ in dismissReview() }
        }
    }

    private var contextBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                Menu {
                    Text(store.model.isEmpty ? "尚未配置模型" : "当前模型：\(store.model)")
                    ForEach(store.providers) { provider in
                        Button {
                            guard canSwitch else { return }
                            store.selectProvider(provider.id)
                        } label: {
                            if provider.id == store.selectedProviderID {
                                Label(provider.label, systemImage: "checkmark")
                            } else { Text(verbatim: provider.label) }
                        }.disabled(!canSwitch)
                    }
                    Divider()
                    Button(action: onOpenSettings) {
                        Label("模型与连接设置", systemImage: "slider.horizontal.3")
                    }
                    Button(action: onOpenActivity) {
                        Label("查看能力与状态", systemImage: "info.circle")
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(verbatim: store.model.isEmpty ? "配置模型" : store.model)
                            .lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.vertical, 8)
                }
                .accessibilityLabel("模型菜单")
                Spacer(minLength: 8)
                Menu {
                    ForEach(store.workspaces) { workspace in
                        Button {
                            guard canSwitch else { return }
                            Task { await store.selectWorkspace(workspace.id) }
                        } label: {
                            if workspace.id == store.selectedWorkspaceID {
                                Label(workspace.name, systemImage: "checkmark")
                            } else {
                                Text(verbatim: workspace.name)
                            }
                        }
                        .disabled(!canSwitch)
                    }
                    Button(action: onOpenProjects) {
                        Label("项目与文件…", systemImage: "folder")
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "folder")
                        Text(verbatim: projectName).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
                }
                .accessibilityLabel("项目菜单：\(projectName)")
            }
            Button(action: onOpenActivity) {
                Text("API 对话 · Codex 引擎待接入")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .accessibilityHint("查看实际能力与活动")
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 12)
    }

    private var emptyState: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    Spacer(minLength: 20)
                    Text("今天想构建什么？")
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                        .tracking(-0.7)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 10) {
                        suggestion("梳理一个功能的实现思路", symbol: "lightbulb")
                        suggestion("帮我审查一段代码", symbol: "chevron.left.forwardslash.chevron.right")
                        suggestion("解释这个错误", symbol: "text.magnifyingglass")
                    }
                    Text("从想法开始，或粘贴你希望讨论的代码。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 32)
                }
                .frame(maxWidth: 640, minHeight: max(0, geometry.size.height), alignment: .leading)
                .padding(.horizontal, 28)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private func suggestion(_ title: String, symbol: String) -> some View {
        Button {
            draft = title
            composerFocused = true
        } label: {
            Label(title, systemImage: symbol)
                .font(.subheadline)
                .padding(.horizontal, 15)
                .padding(.vertical, 12)
                .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityHint("仅填入草稿，不会发送")
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    ForEach(store.messages) { message in
                        ChatMessageRow(message: message)
                            .id(message.id)
                    }
                    if store.isReplying {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在回复…").font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Color.clear.frame(height: 1).id("chat-bottom")
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 22)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: store.messages.count) { _ in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("chat-bottom", anchor: .bottom)
                }
            }
            .onChange(of: store.isReplying) { replying in
                if replying { proxy.scrollTo("chat-bottom", anchor: .bottom) }
            }
            .onChange(of: store.activeSessionID) { _ in
                proxy.scrollTo("chat-bottom", anchor: .bottom)
            }
            .onAppear { proxy.scrollTo("chat-bottom", anchor: .bottom) }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 9) {
            if store.pending != nil {
                Label("请先确认或取消文件操作", systemImage: "hand.raised")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if store.isBusy && !store.isReplying {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在处理项目…").font(.caption).foregroundStyle(.secondary)
                }
            }
            if store.attachmentImportBusy || importingSelection {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在导入到本地，尚未发送…")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            if !attachmentImportStatus.isEmpty && !store.attachmentImportBusy && !importingSelection {
                Text(verbatim: attachmentImportStatus)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if preparingReview || sendingReviewed {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(preparingReview ? "正在准备发送审阅…" : "正在确认发送…")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            if !store.draftAttachments.isEmpty {
                ChatAttachmentStrip(attachments: store.draftAttachments, disabled: !canSwitch) { id in
                    store.removeDraftAttachment(id)
                }
            }
            HStack(alignment: .bottom, spacing: 6) {
                Menu {
                    Button {
                        openPicker(.documents)
                    } label: {
                        Label("添加文件", systemImage: "doc.badge.plus")
                    }
                    Button {
                        openPicker(.photos)
                    } label: {
                        Label("选择照片和视频", systemImage: "photo.on.rectangle")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .medium))
                        .frame(width: 36, height: 36)
                        .overlay(Circle().stroke(Color.primary.opacity(0.12), lineWidth: 1))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .disabled(!canSwitch)
                .accessibilityLabel("添加附件")
                .accessibilityHint("先导入到本地，审阅确认后才发送")
                TextField("描述想法，或输入问题", text: $draft, axis: .vertical)
                    .lineLimit(1...6)
                    .focused($composerFocused)
                    .padding(.vertical, 10)
                    .accessibilityLabel("消息草稿")
                if store.isReplying {
                    Button { store.stopReply() } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color(uiColor: .systemBackground))
                            .frame(width: 36, height: 36)
                            .background(Color.primary, in: Circle())
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("停止回复")
                } else {
                    Button(action: sendMessage) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color(uiColor: .systemBackground))
                            .frame(width: 36, height: 36)
                            .background(canSend ? Color.primary : Color.secondary.opacity(0.35), in: Circle())
                            .frame(width: 44, height: 44)
                    }
                    .disabled(!canSend)
                    .accessibilityLabel("发送消息")
                }
            }
            .padding(.leading, 6)
            .padding(.trailing, 6)
            .padding(.vertical, 6)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 26))
            .overlay {
                RoundedRectangle(cornerRadius: 26)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
            }
            HStack(spacing: 8) {
                Text(store.draftAttachments.isEmpty && store.enabledSkillCount == 0
                     ? "仅发送消息，不自动上传项目文件"
                     : "附件先存本地 · 发送前须审阅接收方与上下文")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button(action: onOpenActivity) {
                    Image(systemName: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
                .accessibilityLabel("隐私与能力状态")
            }
            if !store.status.isEmpty && !store.isBusy {
                Button(action: onOpenActivity) {
                    HStack(spacing: 6) {
                        Text("查看最新状态")
                        Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold))
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: 760)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func startNewChat() {
        guard canSwitch else { return }
        store.newChat()
        draft = ""
        composerFocused = false
    }

    private func openPicker(_ destination: ChatModal) {
        guard canSwitch else { return }
        attachmentImportStatus = ""
        composerFocused = false
        modal = destination
    }

    private func importQueuedSelection() {
        guard let selection = queuedImport else { return }
        queuedImport = nil
        let sessionID = store.activeSessionID
        Task { @MainActor in
            defer {
                importingSelection = false
                if store.activeSessionID == sessionID { attachmentImportStatus = store.status }
            }
            guard store.activeSessionID == sessionID, !store.isBusy, store.pending == nil else { return }
            switch selection {
            case .documents(let urls):
                await store.importAttachmentURLs(urls)
            case .photos(let providers):
                for provider in providers {
                    guard store.activeSessionID == sessionID, !Task.isCancelled else { break }
                    await store.importPhotoItem(provider)
                }
            }
        }
    }

    private func dismissReview() {
        if case .review? = modal { modal = nil }
    }

    private func confirmSend(_ review: ChatSendReview) {
        guard canSwitch, case .review(let presentedReview)? = modal,
              presentedReview.id == review.id else { return }
        // Pass the reviewed snapshot, never rebuild a request from the mutable composer.
        // AgentStore validates its session, provider and frozen payload before sending.
        let sessionID = store.activeSessionID
        let reviewedDraft = draft
        sendingReviewed = true
        modal = nil
        composerFocused = false
        Task { @MainActor in
            let sent = await store.sendReviewed(review)
            sendingReviewed = false
            if sent {
                // Preserve any new typing or a different session's composer.
                if store.activeSessionID == sessionID && draft == reviewedDraft { draft = "" }
            } else if store.activeSessionID == sessionID {
                reviewErrorMessage = store.status
                showsReviewError = true
            }
        }
    }

    private func sendMessage() {
        guard canSend else { return }
        let message = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        composerFocused = false
        if !store.draftAttachments.isEmpty || store.enabledSkillCount > 0 {
            let sessionID = store.activeSessionID
            let providerID = store.selectedProviderID
            let endpoint = store.endpoint
            let model = store.model
            let reviewedDraft = draft
            preparingReview = true
            Task { @MainActor in
                defer { preparingReview = false }
                do {
                    let review = try await store.prepareSendReview(message)
                    guard store.activeSessionID == sessionID,
                          store.selectedProviderID == providerID,
                          store.endpoint == endpoint, store.model == model,
                          draft == reviewedDraft else { return }
                    modal = .review(review)
                } catch {
                    guard store.activeSessionID == sessionID else { return }
                    // Store errors are user-facing; it never exposes raw local paths.
                    reviewErrorMessage = error.localizedDescription
                    showsReviewError = true
                }
            }
        } else {
            draft = ""
            Task { await store.send(message) }
        }
    }
}

private enum ChatModal: Identifiable {
    case documents
    case photos
    case review(ChatSendReview)

    var id: String {
        switch self {
        case .documents: return "documents"
        case .photos: return "photos"
        case .review(let review): return review.id.uuidString
        }
    }
}

private enum ChatImportSelection {
    case documents([URL])
    case photos([NSItemProvider])
}

private struct ChatMessageRow: View {
    let message: ChatMessage
    private var isUser: Bool { message.role.lowercased() == "user" }
    private var roleLabel: String {
        switch message.role.lowercased() {
        case "user": return "你"
        case "assistant": return "LocalAgent"
        case "system": return "系统消息"
        case "tool": return "工具消息"
        default: return "消息"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            if isUser { Spacer(minLength: 36) }
            VStack(alignment: .leading, spacing: 10) {
                Text(roleLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                if !message.content.isEmpty {
                    FencedMessageText(text: message.content)
                    Button {
                        UIPasteboard.general.string = message.content
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("复制这条消息")
                }
            }
            .padding(isUser ? 16 : 0)
            .background(isUser ? Color(uiColor: .secondarySystemBackground) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 22))
            if !isUser { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
    }
}

// Deliberately not Markdown/HTML: remote text cannot create executable links.
private struct FencedMessageText: View {
    let text: String
    private struct Block: Identifiable {
        let id: Int
        let text: String
        let isCode: Bool
    }
    private var blocks: [Block] {
        var result: [Block] = []
        var lines: [String] = []
        var inCode = false
        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                if !lines.isEmpty {
                    result.append(Block(id: result.count, text: lines.joined(separator: "\n"), isCode: inCode))
                    lines = []
                }
                inCode.toggle()
            } else {
                lines.append(line)
            }
        }
        if !lines.isEmpty {
            result.append(Block(id: result.count, text: lines.joined(separator: "\n"), isCode: inCode))
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(blocks) { block in
                if block.isCode {
                    ScrollView(.horizontal) {
                        Text(verbatim: block.text)
                            .font(.system(.subheadline, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(14)
                    }
                    .background(Color(uiColor: .tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                } else {
                    Text(verbatim: block.text)
                        .font(.body)
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}
