import SwiftUI
import UIKit

// Shared native, adaptive surfaces; no iOS 26 glass APIs are required.
struct ProviderSettingsSection<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
            content
        }
    }
}

extension View {
    func providerSettingsCard() -> some View {
        background(Color(uiColor: .secondarySystemGroupedBackground),
                   in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}

struct ProviderRoundButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ProviderRoundIcon(symbol: symbol)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

private struct ProviderRoundIcon: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(.primary)
            .frame(width: 44, height: 44)
            .background(Color(uiColor: .tertiarySystemGroupedBackground), in: Circle())
            .overlay(Circle().strokeBorder(Color.primary.opacity(0.06), lineWidth: 1))
            .contentShape(Circle())
    }
}

@MainActor
struct ProviderListScreen: View {
    @EnvironmentObject private var store: AgentStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                ProviderSettingsSection("OpenAI 兼容服务") {
                    if store.providers.isEmpty {
                        emptyCard
                    } else {
                        VStack(spacing: 0) {
                            ForEach(store.providers) { provider in
                                providerRow(provider)
                                if provider.id != store.providers.last?.id {
                                    Divider().padding(.leading, 38).padding(.trailing, 20)
                                }
                            }
                        }
                        .providerSettingsCard()
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("独立配置，按需切换")
                        .font(.subheadline.weight(.medium))
                    Text("每个服务商分别保存地址、模型与密钥。绿色圆点仅表示密钥已保存，不代表连接已验证。点击服务商编辑；点击“使用”切换聊天使用的服务。")
                    Text("仅在点击获取并确认后才查询模型；不会自动测试连接或上传内容。当前仅支持 Chat Completions，不提供语音服务。")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                if !store.status.isEmpty {
                    Text(store.status)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(.horizontal, 16)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 24)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("AI 服务商")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                ProviderRoundButton(symbol: "chevron.left", label: "返回设置") { dismiss() }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                NavigationLink {
                    ProviderEditorScreen(provider: nil)
                } label: {
                    ProviderRoundIcon(symbol: "plus")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("添加 AI 服务商")
                .accessibilityIdentifier("providers.add")
                .disabled(store.isBusy || store.pending != nil)
            }
        }
    }

    private var emptyCard: some View {
        VStack(spacing: 16) {
            Image(systemName: "server.rack")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.secondary)
            Text("尚未添加服务商").font(.title3.weight(.semibold))
            Text("点击右上角 +，安全地配置你的 API 服务。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 40)
        .providerSettingsCard()
    }

    private func providerRow(_ provider: ProviderConfiguration) -> some View {
        let hasKey = store.providerHasKey(provider)
        let isSelected = store.selectedProviderID == provider.id
        return HStack(spacing: 8) {
            NavigationLink {
                ProviderEditorScreen(provider: provider)
            } label: {
                HStack(spacing: 12) {
                    Circle()
                        .fill(hasKey ? Color.green : Color.secondary.opacity(0.4))
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(provider.label)
                            .font(.title3.weight(.medium))
                            .foregroundStyle(.primary)
                        Text(hasKey ? "密钥已保存" : "未保存密钥")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text(provider.model)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("编辑 \(provider.label)，\(hasKey ? "密钥已保存" : "未保存密钥")，模型 \(provider.model)")
            Button {
                store.selectProvider(provider.id)
            } label: {
                Text(isSelected ? "当前" : "使用")
                    .font(.caption.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .padding(.horizontal, 2)
                    .background(Color.primary.opacity(isSelected ? 0.10 : 0.04), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isSelected || store.isBusy || store.pending != nil)
            .accessibilityLabel(isSelected ? "\(provider.label)，当前服务商" : "使用 \(provider.label)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
    }
}

@MainActor
struct ProviderEditorScreen: View {
    @EnvironmentObject private var store: AgentStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let provider: ProviderConfiguration?
    @State private var draft: ProviderDraft
    @State private var keyDraft = ""
    @State private var revealsKey = false
    @State private var confirmsSave = false
    @State private var saveFailed = false
    @StateObject private var discovery = ModelDiscoveryController()
    @State private var confirmFetch = false
    @State private var fetchConsent: ModelFetchConsent?
    @State private var showModelPicker = false
    private enum InputField: Hashable { case label, key, address, model }
    @FocusState private var focusedField: InputField?

    init(provider: ProviderConfiguration?) {
        self.provider = provider
        _draft = State(initialValue: ProviderDraft(
            label: provider?.label ?? "",
            baseURL: provider?.baseURL ?? "",
            appendV1: provider?.appendV1 ?? true,
            model: provider?.model ?? ""
        ))
    }

    private var labelValue: String { draft.label.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var baseValue: String { draft.baseURL.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var modelValue: String { draft.model.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var keyValue: String { keyDraft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hasExistingKey: Bool { provider.map { store.providerHasKey($0) } ?? false }

    private var resolvedURL: URL? {
        guard !baseValue.contains(where: { $0.isWhitespace || $0.isNewline }),
              let url = try? ProviderEndpoint.resolve(baseURL: baseValue, appendV1: draft.appendV1),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil else { return nil }
        return url
    }

    private var modelsURL: URL? {
        guard resolvedURL != nil else { return nil }
        return try? ProviderEndpoint.modelsURL(baseURL: baseValue, appendV1: draft.appendV1)
    }

    private var canFetch: Bool {
        !store.isBusy && store.pending == nil && !discovery.isLoading &&
        scenePhase == .active && modelsURL != nil && (!keyValue.isEmpty || hasExistingKey)
    }

    private var canSave: Bool {
        !labelValue.isEmpty && !modelValue.isEmpty && resolvedURL != nil &&
        (!keyValue.isEmpty || hasExistingKey) && !store.isBusy && store.pending == nil
    }

    private var retainsKeyAtChangedEndpoint: Bool {
        guard keyValue.isEmpty, hasExistingKey, let provider = provider else { return false }
        let previous = try? ProviderEndpoint.resolve(baseURL: provider.baseURL, appendV1: provider.appendV1)
        return previous?.absoluteString != resolvedURL?.absoluteString
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                labelSection
                keySection
                addressSection
                formatSection
                modelSection
                saveSection
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 24)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(provider == nil ? "添加 AI 服务商" : "配置服务商")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                ProviderRoundButton(symbol: "chevron.left", label: "取消") { cancel() }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                ProviderRoundButton(symbol: "xmark", label: "关闭配置") { cancel() }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("收起键盘") { focusedField = nil }
                    .accessibilityIdentifier("provider.dismissKeyboard")
            }
        }
        .confirmationDialog("确认模型连接的接收方", isPresented: $confirmsSave, titleVisibility: .visible) {
            Button("确认保存设置") { save() }
            Button("取消", role: .cancel) {}
        } message: {
            Text(confirmationMessage)
        }
        .alert("确认获取服务商模型", isPresented: $confirmFetch) {
            Button("确认获取") {
                guard canFetch, let consent = fetchConsent,
                      consent.matches(baseURL: baseValue, appendV1: draft.appendV1,
                          providerID: provider?.id, keyAccount: provider?.keyAccount, draftKey: keyValue) else {
                    invalidateDiscovery(); return
                }
                let requestURL = consent.url
                let requestProviderID = consent.providerID
                let requestBaseURL = consent.baseURL
                let requestAppendV1 = consent.appendV1
                let requestKey = keyValue
                fetchConsent = nil
                discovery.fetch(sourceURL: requestURL) { [store] in
                    try await store.discoverModels(
                        providerID: requestProviderID,
                        baseURL: requestBaseURL,
                        appendV1: requestAppendV1,
                        apiKey: requestKey,
                        expectedURL: requestURL
                    )
                }
            }
            Button("取消", role: .cancel) { invalidateDiscovery() }
        } message: {
            Text(fetchConfirmationMessage)
        }
        .sheet(isPresented: $showModelPicker) {
            NavigationStack {
                ModelPickerScreen(modelIDs: discovery.modelIDs, selectedID: draft.model) { modelID in
                    guard scenePhase == .active, discovery.sourceURL == modelsURL,
                          discovery.modelIDs.contains(modelID), !store.isBusy, store.pending == nil else { return }
                    draft.model = modelID
                    showModelPicker = false
                }
            }
        }
        .onChange(of: draft.baseURL) { _ in invalidateDiscovery() }
        .onChange(of: draft.appendV1) { _ in invalidateDiscovery() }
        .onChange(of: keyDraft) { _ in invalidateDiscovery() }
        .onDisappear {
            invalidateDiscovery()
            clearKeyDraft()
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active {
                invalidateDiscovery()
                clearKeyDraft()
            }
        }
    }

    private var labelSection: some View {
        ProviderSettingsSection("标签") {
            TextField("例如：OpenAI", text: $draft.label)
                .font(.body)
                .padding(.horizontal, 20)
                .frame(minHeight: 58)
                .providerSettingsCard()
                .accessibilityLabel("服务商标签")
                .accessibilityIdentifier("provider.label")
                .focused($focusedField, equals: .label)
        }
    }

    private var keySection: some View {
        ProviderSettingsSection("API Key") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Group {
                        if revealsKey {
                            TextField(keyPlaceholder, text: $keyDraft)
                        } else {
                            SecureField(keyPlaceholder, text: $keyDraft)
                        }
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .privacySensitive()
                    .accessibilityLabel("API Key，\(keyPlaceholder)")
                    .accessibilityIdentifier("provider.key")
                    .focused($focusedField, equals: .key)
                    Button {
                        revealsKey.toggle()
                    } label: {
                        Image(systemName: revealsKey ? "eye.slash" : "eye")
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(revealsKey ? "隐藏本次输入的密钥" : "显示本次输入的密钥")
                }
                .padding(.leading, 20)
                .padding(.trailing, 8)
                .frame(minHeight: 58)
                .providerSettingsCard()
                Text("只显示本次输入，不读取已有密钥。密钥保存于系统 Keychain；请求时会发送给下方指定的服务。保存本身不会获取模型；需另行点击获取并确认。切到后台或离开此页会清空未保存的密钥输入。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            }
        }
    }

    private var keyPlaceholder: String {
        provider == nil ? "输入 API Key（必填）" : "留空保留已有密钥"
    }

    private var addressSection: some View {
        ProviderSettingsSection("自定义 API 地址（可选）") {
            VStack(alignment: .leading, spacing: 10) {
                VStack(spacing: 0) {
                    TextField("https://api.openai.com", text: $draft.baseURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.body, design: .monospaced))
                        .padding(.horizontal, 20)
                        .frame(minHeight: 62)
                        .accessibilityLabel("自定义 API 基础地址")
                        .accessibilityIdentifier("provider.baseURL")
                        .focused($focusedField, equals: .address)
                    Divider().padding(.horizontal, 20)
                    Toggle("自动附加 \"/v1\"", isOn: $draft.appendV1)
                        .tint(.green)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 14)
                        .accessibilityIdentifier("provider.appendV1")
                }
                .providerSettingsCard()
                Text("留空使用 OpenAI 官方基础地址。开启时为基础路径附加 /v1；关闭则不自动添加。已含 /v1 或完整 /chat/completions 的地址不会重复附加或改写，以实际请求地址为准。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                if resolvedURL == nil {
                    Text("请输入有效的 HTTPS 地址，不得含账号、密码、空白、查询参数或片段。")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 16)
                }
            }
        }
    }

    private var formatSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("API 格式")
                Spacer(minLength: 8)
                Text("Chat Completions")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }
            .padding(20)
            .frame(maxWidth: .infinity, minHeight: 58)
            .providerSettingsCard()
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("provider.format")
            Text("当前仅支持 Chat Completions，兼容支持该格式的 OpenAI 兼容服务。不会切换到 Responses API。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
        }
    }

    private var modelSection: some View {
        ProviderSettingsSection("模型 ID") {
            VStack(alignment: .leading, spacing: 10) {
                TextField("填写服务商支持的模型 ID", text: $draft.model)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 20)
                    .frame(minHeight: 58)
                    .providerSettingsCard()
                    .accessibilityLabel("模型 ID")
                    .accessibilityIdentifier("provider.model")
                    .focused($focusedField, equals: .model)
                Text("可按服务商文档手动填写。仅在点击获取并确认后，才会请求服务商模型列表；列表不代表当前密钥有调用权限、模型当前可用或支持 Chat Completions。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                Button {
                    guard canFetch else { return }
                    focusedField = nil
                    fetchConsent = try? ModelFetchConsent(baseURL: baseValue, appendV1: draft.appendV1,
                        providerID: provider?.id, keyAccount: provider?.keyAccount, draftKey: keyValue)
                    confirmFetch = fetchConsent != nil
                } label: {
                    Label("获取服务商模型", systemImage: "arrow.down.circle")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.bordered)
                .disabled(!canFetch)
                .accessibilityIdentifier("provider.fetchModels")
                if discovery.isLoading {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("正在获取模型列表…")
                            .font(.subheadline)
                        Spacer()
                        Button("取消") { invalidateDiscovery() }
                            .accessibilityLabel("取消获取模型")
                    }
                    .padding(.horizontal, 16)
                }
                if let sourceURL = discovery.sourceURL {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("模型列表请求地址")
                        Text(sourceURL.absoluteString)
                            .font(.system(.footnote, design: .monospaced))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                }
                if let errorMessage = discovery.errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                        .padding(.horizontal, 16)
                    Text("获取失败不会更改模型 ID；仍可按服务商文档手动填写。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                } else if !discovery.isLoading, discovery.sourceURL != nil {
                    Text("服务商实际返回 \(discovery.modelIDs.count) 个模型。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                    if discovery.modelIDs.isEmpty {
                        Text("服务商返回了空模型列表，请手动填写模型 ID，或向服务商确认模型列表接口是否受支持。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                    } else {
                        Button {
                            focusedField = nil
                            showModelPicker = true
                        } label: {
                            Label("选择模型（\(discovery.modelIDs.count)）", systemImage: "list.bullet")
                                .frame(maxWidth: .infinity, minHeight: 48)
                        }
                        .buttonStyle(.bordered)
                        .disabled(store.isBusy || store.pending != nil)
                        .accessibilityIdentifier("provider.chooseModel")
                    }
                }
            }
        }
    }

    private var saveSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let url = resolvedURL {
                VStack(alignment: .leading, spacing: 7) {
                    Label("实际请求地址", systemImage: "lock.shield")
                        .font(.subheadline.weight(.medium))
                    Text(url.absoluteString)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("保存只写入本机配置，不发送测试请求。")
                        .font(.footnote)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
            }
            if retainsKeyAtChangedEndpoint {
                Label("你正在更改服务地址并保留已有密钥。后续请求会将已有密钥发送至这个新地址，请确认它值得信任。", systemImage: "exclamationmark.shield")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 16)
            }
            if provider != nil && !hasExistingKey && keyValue.isEmpty {
                Text("此服务商没有已保存的密钥，请输入 API Key 后保存。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            }
            Button {
                saveFailed = false
                confirmsSave = true
            } label: {
                Text(provider == nil ? "添加 AI 服务商" : "核对并保存")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(canSave ? Color(uiColor: .systemBackground) : Color.secondary)
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .background(canSave ? Color.primary : Color(uiColor: .secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!canSave)
            .accessibilityIdentifier("provider.save")
            if saveFailed {
                Text(store.status.isEmpty ? "保存失败，配置未更新。请检查后重试。" : store.status)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 16)
                    .accessibilityLabel("保存失败，\(store.status)")
            }
        }
        .padding(.bottom, 24)
    }

    private var fetchConfirmationMessage: String {
        let keyNotice = keyValue.isEmpty
            ? "将使用此服务商已保存在 Keychain 的密钥，界面不会读取或显示该密钥。"
            : "将使用本次输入的密钥；获取模型不会保存它。"
        let endpointWarning = retainsKeyAtChangedEndpoint
            ? "\n\n警告：服务地址已改变！本次获取会将保留的已有密钥发送至上述新地址。请确认你信任该接收方。"
            : ""
        return "实际模型请求地址：\n\(fetchConsent?.url.absoluteString ?? "无效地址")\n\n\(keyNotice)\n本次 API Key 仅发送到上述确切 URL，以 GET 请求获取模型元数据，不发送提示词、聊天内容或测试推理。不会保存配置或更改当前模型。\(endpointWarning)"
    }

    private func invalidateDiscovery() {
        discovery.invalidate()
        showModelPicker = false
        confirmFetch = false
        fetchConsent = nil
    }

    private var confirmationMessage: String {
        let keyNotice: String
        if retainsKeyAtChangedEndpoint {
            keyNotice = "警告：服务地址已改变！保留的已有密钥将在后续请求中发送至上述新地址。请确认你信任该接收方。"
        } else if keyValue.isEmpty {
            keyNotice = "保留已有 Keychain 密钥，不在界面读取。"
        } else {
            keyNotice = "将本次输入的密钥保存至系统 Keychain。"
        }
        return "标签：\(labelValue)\n实际请求地址：\(resolvedURL?.absoluteString ?? "无效地址")\n模型：\(modelValue)\n\n\(keyNotice)\n后续聊天会将密钥与会话上下文发送给此接口。保存本身不进行任何网络请求。"
    }

    private func save() {
        guard canSave else { return }
        let cleaned = ProviderDraft(label: labelValue, baseURL: baseValue,
                                    appendV1: draft.appendV1, model: modelValue)
        if store.saveProvider(id: provider?.id, draft: cleaned, apiKey: keyValue) {
            clearKeyDraft()
            dismiss()
        } else {
            saveFailed = true
        }
    }

    private func clearKeyDraft() {
        keyDraft = ""
        revealsKey = false
        confirmsSave = false
    }

    private func cancel() {
        invalidateDiscovery()
        clearKeyDraft()
        dismiss()
    }
}
