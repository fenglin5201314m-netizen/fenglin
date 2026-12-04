import SwiftUI

@MainActor
struct NativeSidebar: View {
    @EnvironmentObject private var store: AgentStore
    var onClose: () -> Void = {}
    var onOpenProjects: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    var onOpenActivity: () -> Void = {}

    private var canSwitch: Bool { !store.isBusy && store.pending == nil }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        guard canSwitch else { return }
                        store.newChat()
                        onClose()
                    } label: {
                        Label("新对话", systemImage: "square.and.pencil")
                            .font(.body.weight(.medium))
                    }
                    .disabled(!canSwitch)
                }

                Section("最近对话") {
                    if store.sessions.isEmpty {
                        Text("对话会保存在这里")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.sessions.sorted { $0.updatedAt > $1.updatedAt }) { session in
                            Button {
                                guard canSwitch else { return }
                                store.selectSession(session.id)
                                onClose()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "bubble.left")
                                        .foregroundStyle(.secondary)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(verbatim: session.title.isEmpty ? "新对话" : session.title)
                                            .lineLimit(2)
                                            .foregroundStyle(.primary)
                                        Text(session.updatedAt, style: .relative)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 4)
                                    if session.id == store.activeSessionID {
                                        Image(systemName: "checkmark")
                                            .font(.caption.weight(.semibold))
                                            .accessibilityLabel("当前对话")
                                    }
                                }
                                .padding(.vertical, 3)
                                .contentShape(Rectangle())
                            }
                            .disabled(!canSwitch)
                        }
                    }
                }

                Section {
                    ForEach(store.workspaces) { workspace in
                        Button {
                            guard canSwitch else { return }
                            Task { await store.selectWorkspace(workspace.id) }
                            onClose()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "folder")
                                    .foregroundStyle(.secondary)
                                Text(verbatim: workspace.name)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if workspace.id == store.selectedWorkspaceID {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.semibold))
                                }
                            }
                        }
                        .disabled(!canSwitch)
                    }
                    Button(action: onOpenProjects) {
                        Label("项目与文件", systemImage: "folder.badge.plus")
                    }
                } header: {
                    Text("项目")
                } footer: {
                    Text("选择项目不会自动把文件发送给模型。")
                }

                Section {
                    Button(action: onOpenActivity) {
                        Label("活动与状态", systemImage: "clock.arrow.circlepath")
                    }
                    Button(action: onOpenSettings) {
                        Label("设置", systemImage: "gearshape")
                    }
                } footer: {
                    Text("LocalAgent · API 对话\nCodex 引擎待接入")
                        .font(.caption)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("LocalAgent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成", action: onClose)
                }
            }
        }
    }
}
