import SwiftUI
import UniformTypeIdentifiers
import UIKit

@MainActor
struct ChatScreen: View {
    @EnvironmentObject private var store: AgentStore
    @State private var draft = ""
    @State private var confirmNewChat = false
    @FocusState private var composerFocused: Bool

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !store.isBusy && store.pending == nil
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if store.messages.isEmpty {
                    emptyState
                } else {
                    conversation
                }
                StoreStatusView()
                Divider()
                composer
            }
            .navigationTitle("LocalAgent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        confirmNewChat = true
                    } label: {
                        Label("新建聊天", systemImage: "square.and.pencil")
                    }
                    .disabled(store.isBusy || store.pending != nil)
                }
            }
            .confirmationDialog("新建聊天？", isPresented: $confirmNewChat, titleVisibility: .visible) {
                Button("新建聊天") {
                    store.newChat()
                    draft = ""
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将开始新的会话。当前未发送的草稿会被清空。")
            }
        }
    }

    private var emptyState: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Image(systemName: "bubble.left.and.text.bubble.right")
                    .font(.system(size: 42))
                    .foregroundStyle(.indigo)
                    .accessibilityHidden(true)
                Text("从一个问题开始")
                    .font(.title2.bold())
                Text("与你选择的 OpenAI 兼容模型对话。聊天记录保存在本机；发送的消息会交给设置中的模型服务，而不是默认在本机推理。")
                    .foregroundStyle(.secondary)
                Label("文件修改先暂存，确认后才会写回", systemImage: "checkmark.shield")
                    .font(.subheadline)
                Text("模型回复不是操作授权。文件保存和删除都需要你在独立确认页明确批准。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                CapabilityNotice()
            }
            .frame(maxWidth: 620, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    CapabilityNotice(compact: true)
                    ForEach(store.messages) { message in
                        ChatMessageRow(message: message)
                            .id(message.id)
                    }
                    Color.clear.frame(height: 1).id("chat-bottom")
                }
                .padding()
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: store.messages.count) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("chat-bottom", anchor: .bottom)
                }
            }
            .onAppear { proxy.scrollTo("chat-bottom", anchor: .bottom) }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.pending != nil {
                Label("请先处理文件操作确认，再继续发送。", systemImage: "hand.raised")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .bottom, spacing: 12) {
                TextField("输入消息…", text: $draft, axis: .vertical)
                    .lineLimit(1...6)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
                    .focused($composerFocused)
                    .accessibilityLabel("消息内容")
                Button(action: sendMessage) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 34))
                }
                .disabled(!canSend)
                .accessibilityLabel("发送消息")
                .padding(.bottom, 2)
            }
            Text("仅发送你愿意交给模型服务处理的信息。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func sendMessage() {
        guard canSend else { return }
        let message = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = ""
        composerFocused = false
        Task { await store.send(message) }
    }
}

private struct ChatMessageRow: View {
    let message: ChatMessage

    private var isUser: Bool { message.role.lowercased() == "user" }
    private var roleLabel: String {
        switch message.role.lowercased() {
        case "user": return "你"
        case "assistant": return "LocalAgent"
        case "system": return "系统"
        case "tool": return "工具"
        default: return message.role
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            if isUser { Spacer(minLength: 24) }
            VStack(alignment: .leading, spacing: 6) {
                Text(roleLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                // Plain selectable text: model-provided links are not executed by this view.
                Text(message.content)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .background(
                isUser ? Color.indigo.opacity(0.10) : Color(uiColor: .secondarySystemBackground),
                in: RoundedRectangle(cornerRadius: 16)
            )
            if !isUser { Spacer(minLength: 24) }
        }
    }
}
