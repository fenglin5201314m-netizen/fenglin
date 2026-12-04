import SwiftUI
import UniformTypeIdentifiers
import UIKit

@MainActor
struct SettingsScreen: View {
    @EnvironmentObject private var store: AgentStore
    @Environment(\.dismiss) private var dismiss
    @State private var showsConnectionEditor = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("接口") {
                        Text(store.endpoint.isEmpty ? "未配置" : store.endpoint)
                            .multilineTextAlignment(.trailing)
                            .textSelection(.enabled)
                    }
                    LabeledContent("模型", value: store.model.isEmpty ? "未配置" : store.model)
                    Label("API Key 由系统 Keychain 保管，不在界面回读", systemImage: "key")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button { showsConnectionEditor = true } label: {
                        Label("编辑模型连接…", systemImage: "lock.shield")
                    }
                    .disabled(store.isBusy || store.pending != nil)
                } header: {
                    Text("模型连接")
                } footer: {
                    Text("支持 HTTPS OpenAI 兼容聊天接口。仅填写服务地址与模型 ID；不要把 API Key 放进 URL、模型名或聊天内容。")
                }
                Section("文件与授权") {
                    Label("系统目录选择器授权", systemImage: "folder.badge.person.crop")
                    Label("先读取快照，再编辑暂存副本", systemImage: "doc.on.doc")
                    Label("保存和删除都需要独立批准", systemImage: "checkmark.shield")
                    Text("模型没有批准权限。仅宿主文件代理可访问用户授权的原始文件；确认页展示目标路径与修改前后预览。拒绝不会提交文件变更。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("本机数据与隐私") {
                    Text("聊天记录和工作目录授权由本地服务保存。LocalAgent 这个名称不表示模型一定在设备上运行；实际推理由你配置的服务完成。")
                    Text("发送消息将把会话上下文交给该服务。敏感文件内容请谨慎粘贴；API Key 仅通过受保护的连接设置输入。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("执行引擎") {
                    CapabilityNotice()
                    Text("官方 Codex app-server 协议适配开发中；本包仍使用 API 文本对话，尚不能在手机执行 Codex 命令。不会切到远程服务器代跑，也不会关闭文件确认。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("Codex 开源来源") {
                    Link("OpenAI / codex · Apache-2.0", destination: URL(string: "https://github.com/openai/codex")!)
                    Text("以官方 app-server 为协议来源。界面重新实现为原生 iOS，非安卓项目移植；协议适配不等于本机引擎已接通。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("关于") {
                    LabeledContent("应用", value: "LocalAgent")
                    Text("iOS 16+ 原生界面 · 非 OpenAI 官方 App")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if !store.status.isEmpty {
                    Section("服务状态") { Text(store.status).textSelection(.enabled) }
                }
            }
            .navigationTitle("设置")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("完成") { dismiss() } }
            }
            .sheet(isPresented: $showsConnectionEditor) {
                APIConnectionEditor()
                    .environmentObject(store)
            }
        }
    }
}

@MainActor
private struct APIConnectionEditor: View {
    @EnvironmentObject private var store: AgentStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var endpointDraft = ""
    @State private var modelDraft = ""
    @State private var keyDraft = ""
    @State private var confirmSave = false
    @State private var initialized = false

    private var endpointValue: String { endpointDraft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var modelValue: String { modelDraft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var keyValue: String { keyDraft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var endpointParts: URLComponents? { URLComponents(string: endpointValue) }
    private var validEndpoint: Bool {
        guard let url = endpointParts, url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty, url.url != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return false }
        return !endpointValue.contains(where: { $0.isWhitespace || $0.isNewline })
    }
    private var canSave: Bool {
        validEndpoint && !modelValue.isEmpty && !store.isBusy && store.pending == nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://api.example.com/v1", text: $endpointDraft)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityLabel("模型接口地址")
                    TextField("服务支持的模型 ID", text: $modelDraft)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityLabel("模型 ID")
                    if !endpointDraft.isEmpty && !validEndpoint {
                        Text("必须使用不含账号、密码、查询参数和片段的 HTTPS 地址。")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("HTTPS OpenAI 兼容接口")
                } footer: {
                    Text("可填 API 基础路径（例如 /v1）或完整 /chat/completions 路径。请确认该主机值得信任。")
                }
                Section {
                    SecureField("留空保留已有密钥", text: $keyDraft)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .privacySensitive()
                        .accessibilityLabel("替换 API Key，留空保留已有值")
                } header: {
                    Text("API Key")
                } footer: {
                    Text("不读取、不显示已有密钥。填写新值会交给服务写入 Keychain；留空不删除旧值。切到后台或关闭此页会清空未保存的密钥输入。")
                }
                Section("保存前核对") {
                    Label("更改接口会改变密钥与聊天内容的接收方", systemImage: "exclamationmark.shield")
                        .foregroundStyle(.orange)
                    Text("若保留已有密钥，后续请求会把该密钥发送至新接口。保存设置不会发送测试请求，也不会自动运行任何命令。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("编辑模型连接")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { keyDraft = ""; dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("核对并保存") { confirmSave = true }
                        .disabled(!canSave)
                }
            }
            .confirmationDialog("确认模型连接的接收方", isPresented: $confirmSave, titleVisibility: .visible) {
                Button("确认保存设置") {
                    guard canSave else { return }
                    store.endpoint = endpointValue
                    store.model = modelValue
                    store.saveSettings(apiKey: keyValue)
                    keyDraft = ""
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("接口：\(endpointValue)\n模型：\(modelValue)\n\(keyValue.isEmpty ? "保留已有 Keychain 密钥。" : "使用本次输入替换 Keychain 密钥。")\n后续请求的密钥和会话上下文将交给该接口。")
            }
            .onAppear {
                guard !initialized else { return }
                endpointDraft = store.endpoint
                modelDraft = store.model
                initialized = true
            }
            .onDisappear { keyDraft = "" }
            .onChange(of: scenePhase) { phase in
                if phase != .active { keyDraft = ""; confirmSave = false }
            }
        }
    }
}
