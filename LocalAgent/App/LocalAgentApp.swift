import SwiftUI
import UniformTypeIdentifiers
import UIKit

@main
@MainActor
struct LocalAgentApp: App {
    @StateObject private var store = AgentStore()

    var body: some Scene {
        WindowGroup {
            LocalAgentRootView()
                .environmentObject(store)
        }
    }
}

@MainActor
struct LocalAgentRootView: View {
    @EnvironmentObject private var store: AgentStore
    @State private var didLoadSettings = false

    // Dismissing an approval is a denial, never an implicit commit.
    private var approvalBinding: Binding<MutationApproval?> {
        Binding(
            get: { store.pending },
            set: { value in
                if value == nil, store.pending != nil {
                    store.denyPending()
                }
            }
        )
    }

    var body: some View {
        TabView {
            ChatScreen()
                .tabItem { Label("聊天", systemImage: "bubble.left.and.bubble.right") }
            FilesScreen()
                .tabItem { Label("文件", systemImage: "folder") }
            ActivityScreen()
                .tabItem { Label("活动", systemImage: "clock.arrow.circlepath") }
            SettingsScreen()
                .tabItem { Label("设置", systemImage: "gearshape") }
        }
        .tint(.indigo)
        .sheet(item: approvalBinding) { approval in
            MutationApprovalScreen(approval: approval)
                .environmentObject(store)
                .interactiveDismissDisabled()
        }
        .task {
            guard !didLoadSettings else { return }
            didLoadSettings = true
            store.loadSettings()
        }
    }
}

struct CapabilityNotice: View {
    var compact = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "terminal")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text("Shell · NOT READY")
                    .font(.caption.weight(.semibold))
                if !compact {
                    Text("此版本没有可用的 Shell 执行能力，不会运行终端命令，也不会生成虚构的命令输出。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}

struct StoreStatusView: View {
    @EnvironmentObject private var store: AgentStore

    var body: some View {
        if store.isBusy || !store.status.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                if store.isBusy { ProgressView().controlSize(.small) }
                Text(store.status.isEmpty ? "正在处理…" : store.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Spacer(minLength: 0)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(store.status.isEmpty ? "正在处理" : store.status)
        }
    }
}

struct MonospacePreview: View {
    let text: String
    var emptyLabel = "（空内容）"

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            Text(text.isEmpty ? emptyLabel : text)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(text.isEmpty ? Color.secondary : Color.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(12)
        }
        .frame(minHeight: 110, maxHeight: 240)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
        }
    }
}
