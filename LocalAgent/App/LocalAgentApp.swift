import SwiftUI
import UniformTypeIdentifiers
import UIKit

@main
@MainActor
struct LocalAgentApp: App {
    var body: some Scene {
        WindowGroup { LocalAgentRootView() }
    }
}

@MainActor
struct LocalAgentRootView: View {
    @StateObject private var store = AgentStore()
    @State private var didLoadSettings = false
    @State private var sheet: RootSheet?
    @State private var nextSheet: RootSheet?
    @State private var isDismissingSheet = false

    private enum RootSheet: Identifiable {
        case sidebar, projects, settings, activity
        case approval(MutationApproval)

        var id: String {
            switch self {
            case .sidebar: return "sidebar"
            case .projects: return "projects"
            case .settings: return "settings"
            case .activity: return "activity"
            case .approval(let approval): return "approval-\(approval.id)"
            }
        }
    }

    // Any dismissal of a live approval is a denial, never an implicit commit.
    private var approvalBinding: Binding<MutationApproval?> {
        Binding(get: { store.pending }, set: { value in
            if value == nil, store.pending != nil { store.denyPending() }
        })
    }

    private var sheetBinding: Binding<RootSheet?> {
        Binding(get: { sheet }, set: { value in
            if value == nil {
                if case .approval(let approval) = sheet,
                   store.pending?.id == approval.id {
                    approvalBinding.wrappedValue = nil
                }
                isDismissingSheet = true
            }
            sheet = value
        })
    }

    var body: some View {
        ChatScreen(
            onOpenSidebar: { present(.sidebar) },
            onOpenProjects: { present(.projects) },
            onOpenSettings: { present(.settings) },
            onOpenActivity: { present(.activity) }
        )
        .environmentObject(store)
        .tint(Color.primary)
        .sheet(item: sheetBinding, onDismiss: didDismissSheet) { destination in
            sheetContent(destination)
                .environmentObject(store)
                .tint(Color.primary)
                .presentationDragIndicator(.visible)
        }
        .onChange(of: store.pending?.id) { _ in routePendingApproval() }
        .task {
            guard !didLoadSettings else { return }
            didLoadSettings = true
            store.loadSettings()
            routePendingApproval()
        }
    }

    @ViewBuilder
    private func sheetContent(_ destination: RootSheet) -> some View {
        switch destination {
        case .sidebar:
            NativeSidebar(
                onClose: closeSheet,
                onOpenProjects: { present(.projects) },
                onOpenSettings: { present(.settings) },
                onOpenActivity: { present(.activity) }
            )
        case .projects: FilesScreen()
        case .settings: SettingsScreen()
        case .activity: ActivityScreen()
        case .approval(let approval):
            MutationApprovalScreen(approval: approval)
                .interactiveDismissDisabled()
        }
    }

    private func present(_ destination: RootSheet) {
        guard store.pending == nil else {
            routePendingApproval()
            return
        }
        guard sheet != nil || isDismissingSheet else {
            sheet = destination
            return
        }
        // Wait for the current presentation to finish closing before opening another.
        nextSheet = destination
        if sheet != nil { closeSheet() }
    }

    private func closeSheet() {
        guard sheet != nil else { return }
        if case .approval(let approval) = sheet, store.pending?.id == approval.id {
            approvalBinding.wrappedValue = nil
        }
        isDismissingSheet = true
        sheet = nil
    }

    private func didDismissSheet() {
        isDismissingSheet = false
        if let approval = store.pending {
            nextSheet = nil
            sheet = .approval(approval)
        } else if let destination = nextSheet {
            nextSheet = nil
            sheet = destination
        }
    }

    private func routePendingApproval() {
        if let approval = store.pending {
            nextSheet = nil
            if case .approval(let shown) = sheet, shown.id == approval.id { return }
            if sheet != nil {
                // In particular, close the files sheet before presenting trusted approval.
                isDismissingSheet = true
                sheet = nil
            } else if !isDismissingSheet {
                sheet = .approval(approval)
            }
        } else if case .approval = sheet {
            closeSheet()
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
                Text("Codex 引擎待接入")
                    .font(.caption.weight(.semibold))
                if !compact {
                    Text("当前可使用你配置的 API 服务对话，尚未接入 Codex 引擎或本机命令执行能力。不会运行终端命令，也不会生成虚构的执行结果。LocalAgent 不是 OpenAI 官方应用。")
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
