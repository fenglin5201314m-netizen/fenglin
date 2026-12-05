import SwiftUI
import UIKit

@MainActor
struct SettingsScreen: View {
    @EnvironmentObject private var store: AgentStore
    @Environment(\.dismiss) private var dismiss
    @State private var showsDetails = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    ProviderSettingsSection("模型连接") {
                        NavigationLink {
                            ProviderListScreen()
                        } label: {
                            HStack(spacing: 16) {
                                Image(systemName: "server.rack")
                                    .font(.title2)
                                    .frame(width: 36)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("AI 服务商").font(.title3.weight(.semibold))
                                    Text(store.selectedProvider?.label ?? "添加你的模型服务")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(22)
                            .frame(maxWidth: .infinity, minHeight: 94, alignment: .leading)
                            .providerSettingsCard()
                            .contentShape(RoundedRectangle(cornerRadius: 28))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("settings.providers")
                    }
                    ProviderSettingsSection("插件与文件") {
                        VStack(spacing: 0) {
                            NavigationLink {
                                SkillsScreen(library: store.skillsLibrary)
                            } label: {
                                Label("Skills 技能", systemImage: "puzzlepiece.extension")
                                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading).padding(.horizontal, 20)
                            }.accessibilityIdentifier("settings.skills")
                            Divider().padding(.horizontal, 20)
                            NavigationLink { ManualFileAccessScreen() } label: {
                                Label("文件访问与手动选择", systemImage: "folder.badge.person.crop")
                                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading).padding(.horizontal, 20)
                            }.accessibilityIdentifier("settings.fileAccess")
                        }.providerSettingsCard()
                    }
                    Text("密钥由系统 Keychain 保管。只有你主动发送消息时，配置的服务才会收到密钥和会话上下文；保存设置不会发起连接测试。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                    VStack(alignment: .leading, spacing: 16) {
                        DisclosureGroup(isExpanded: $showsDetails) {
                            safetyDetails.padding(.top, 18)
                        } label: {
                            Label("安全、隐私与执行引擎", systemImage: "lock.shield")
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .padding(.vertical, 8)
                        }
                        .tint(.secondary)
                    }
                    .padding(22)
                    .providerSettingsCard()
                    if !store.status.isEmpty {
                        ProviderSettingsSection("服务状态") {
                            HStack(alignment: .top, spacing: 10) {
                                if store.isBusy { ProgressView().controlSize(.small) }
                                Text(store.status)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                Spacer(minLength: 0)
                            }
                            .padding(20)
                            .providerSettingsCard()
                        }
                    }
                    Text("LocalAgent · iOS 16+ 原生界面\n非 OpenAI 官方 App")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                        .padding(.top, 8)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 24)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    ProviderRoundButton(symbol: "xmark", label: "完成") { dismiss() }
                }
            }
        }
    }

    private var safetyDetails: some View {
        VStack(alignment: .leading, spacing: 22) {
            detail("文件与授权") {
                Label("系统目录选择器授权", systemImage: "folder.badge.person.crop")
                Label("先读取快照，再编辑暂存副本", systemImage: "doc.on.doc")
                Label("保存和删除都需要独立批准", systemImage: "checkmark.shield")
                Text("模型没有批准权限。仅宿主文件代理可访问用户授权的原始文件；确认页展示目标路径与修改前后预览。拒绝不会提交文件变更。")
                    .foregroundStyle(.secondary)
            }
            Divider()
            detail("本机数据与隐私") {
                Text("聊天记录和工作目录授权由本地服务保存。LocalAgent 这个名称不表示模型一定在设备上运行；实际推理由你配置的服务完成。")
                Text("发送消息将把会话上下文交给该服务。敏感文件内容请谨慎粘贴；不要把 API Key 放进 URL、模型名或聊天内容。")
                    .foregroundStyle(.secondary)
            }
            Divider()
            detail("执行引擎") {
                CapabilityNotice()
                Text("官方 Codex app-server 协议适配开发中；本包仍使用 API 文本对话，尚不能在手机执行 Codex 命令。不会切到远程服务器代跑，也不会关闭文件确认。")
                    .foregroundStyle(.secondary)
            }
            Divider()
            detail("Codex 开源来源") {
                Link("OpenAI / codex · Apache-2.0", destination: URL(string: "https://github.com/openai/codex")!)
                Text("以官方 app-server 为协议来源。界面重新实现为原生 iOS，非安卓项目移植；协议适配不等于本机引擎已接通。")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.footnote)
    }

    private func detail<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.semibold))
            content()
        }
    }
}
