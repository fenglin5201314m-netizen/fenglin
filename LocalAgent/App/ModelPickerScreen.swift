import SwiftUI

@MainActor
struct ModelPickerScreen: View {
    let modelIDs: [String]
    let selectedID: String
    let onSelect: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var filteredModelIDs: [String] {
        guard !search.isEmpty else { return modelIDs }
        return modelIDs.filter { $0.range(of: search, options: .caseInsensitive) != nil }
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    TextField("搜索模型 ID", text: $search)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityLabel("搜索模型 ID")
                        .accessibilityIdentifier("models.search")
                    if !search.isEmpty {
                        Button {
                            search = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清除模型搜索")
                    }
                }
            } footer: {
                Text("此列表来自服务商的模型元数据。出现在列表中不代表当前密钥有调用权限、模型当前可用或支持 Chat Completions；选择仅填写模型 ID，不保存设置、不发送测试推理。")
            }

            Section {
                if filteredModelIDs.isEmpty {
                    Text(modelIDs.isEmpty ? "服务商返回了空模型列表，可返回手动填写模型 ID。" : "没有匹配的模型，可修改搜索词或返回手动填写模型 ID。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                } else {
                    ForEach(filteredModelIDs, id: \.self) { modelID in
                        Button {
                            onSelect(modelID)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Text(verbatim: modelID)
                                    .font(.system(.body, design: .monospaced))
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 8)
                                if selectedID == modelID {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                        .accessibilityHidden(true)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: modelID))
                        .accessibilityValue(selectedID == modelID ? "当前模型" : "")
                        .accessibilityIdentifier("models.row.\(modelID)")
                    }
                }
            } header: {
                Text("匹配 \(filteredModelIDs.count) / \(modelIDs.count)")
            }
        }
        .listStyle(.insetGrouped)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("选择模型")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                ProviderRoundButton(symbol: "xmark", label: "关闭模型列表") { dismiss() }
            }
        }
    }
}
