import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

// The picker grants access only to the items explicitly chosen by the user.
// All reading, security-scoped access, validation and local copies belong to AgentStore.
@MainActor
struct ChatDocumentPicker: UIViewControllerRepresentable {
    let onSelection: ([URL]) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: false)
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: ChatDocumentPicker
        init(parent: ChatDocumentPicker) { self.parent = parent }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            parent.onSelection(urls)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}

@MainActor
struct ChatPhotoPicker: UIViewControllerRepresentable {
    let onSelection: ([NSItemProvider]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.filter = .any(of: [.images, .videos])
        configuration.selectionLimit = 4
        configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: ChatPhotoPicker
        init(parent: ChatPhotoPicker) { self.parent = parent }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            // No PHAsset enumeration or Photos authorization request. The store consumes
            // only these providers and copies their file representation in its callback.
            parent.onSelection(results.map(\.itemProvider))
        }
    }
}

private func attachmentSymbol(_ attachment: ChatAttachment) -> String {
    switch attachment.kind {
    case .text: return "doc.text"
    case .image: return "photo"
    case .video: return "video"
    case .binary: return "doc"
    }
}

private func attachmentKindLabel(_ attachment: ChatAttachment) -> String {
    switch attachment.kind {
    case .text: return "文本"
    case .image: return "图片"
    case .video: return "视频"
    case .binary: return "文件"
    }
}

private func attachmentTransmissionLabel(_ attachment: ChatAttachment) -> String {
    switch attachment.kind {
    case .text: return "文本内容以明文发送"
    case .image: return "图片字节将发送给模型"
    case .video, .binary: return "仅本地保留 · 暂不支持发送"
    }
}

private func attachmentSize(_ attachment: ChatAttachment) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(attachment.byteCount), countStyle: .file)
}

struct ChatAttachmentStrip: View {
    let attachments: [ChatAttachment]
    let disabled: Bool
    let onRemove: (UUID) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(attachments) { attachment in
                    HStack(spacing: 8) {
                        Image(systemName: attachmentSymbol(attachment))
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: attachment.filename)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Text("\(attachmentKindLabel(attachment)) · \(attachmentSize(attachment)) · 仅本地")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: 190, alignment: .leading)
                        Button { onRemove(attachment.id) } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .semibold))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(disabled)
                        .accessibilityLabel("移除草稿附件：\(attachment.filename)")
                        .accessibilityHint("仅移除本次草稿引用，不删除原文件")
                    }
                    .padding(.leading, 12)
                    .padding(.vertical, 3)
                    .background(Color(uiColor: .secondarySystemBackground),
                                in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
        .accessibilityLabel("尚未发送的本地附件")
    }
}

@MainActor
struct SendReviewView: View {
    let review: ChatSendReview
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("尚未发送任何内容", systemImage: "lock.shield")
                        .font(.subheadline.weight(.medium))
                    Text("确认后，以下内容将发送到所列服务商。取消会保留消息草稿和本地附件。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                receiverSection
                Section("本次消息") {
                    if review.text.isEmpty {
                        Text("无文字消息").foregroundStyle(.secondary)
                    } else {
                        Text(verbatim: review.text).textSelection(.enabled)
                    }
                }
                attachmentSection
                Section("上下文与技能（\(review.skillNames.count)）") {
                    Text("请求还会包含当前对话历史。项目文件不会自动上传。")
                        .font(.footnote).foregroundStyle(.secondary)
                    if review.skillNames.isEmpty {
                        Text("未启用技能").foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(review.skillNames.enumerated()), id: \.offset) { item in
                            Text(verbatim: item.element)
                        }
                        Text("上述技能内容会作为本次请求的上下文发送。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if !review.warnings.isEmpty {
                    Section("发送提示") {
                        ForEach(Array(review.warnings.enumerated()), id: \.offset) { item in
                            Label { Text(verbatim: item.element) } icon: {
                                Image(systemName: "exclamationmark.triangle")
                            }
                            .font(.footnote)
                        }
                    }
                }
                Section {
                    Text("附件及其文件名均是不可信数据，不会因导入或审阅而执行。移除草稿附件不会删除原文件。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("发送前审阅")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认发送", action: onConfirm).fontWeight(.semibold)
                        .accessibilityHint("向审阅中显示的接收地址发送已确认的内容")
                }
            }
        }
    }

    private var receiverSection: some View {
        Section("接收方") {
            VStack(alignment: .leading, spacing: 5) {
                Text("实际请求地址").font(.caption).foregroundStyle(.secondary)
                // Deliberately plain, selectable text, not a link or a truncated hostname.
                Text(verbatim: review.endpoint.absoluteString)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("服务商").font(.caption).foregroundStyle(.secondary)
                Text(verbatim: review.providerLabel)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("模型").font(.caption).foregroundStyle(.secondary)
                Text(verbatim: review.model)
            }
        }
    }

    private var attachmentSection: some View {
        Section("本次附件（\(review.attachments.count)）") {
            if review.attachments.isEmpty {
                Text("没有附件").foregroundStyle(.secondary)
            }
            ForEach(review.attachments) { attachment in
                VStack(alignment: .leading, spacing: 7) {
                    Label {
                        Text(verbatim: attachment.filename)
                            .font(.subheadline.weight(.medium))
                    } icon: {
                        Image(systemName: attachmentSymbol(attachment))
                    }
                    Text("\(attachmentKindLabel(attachment)) · \(attachmentSize(attachment))（\(attachment.byteCount) 字节）")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(attachmentTransmissionLabel(attachment))
                        .font(.caption.weight(.medium))
                    Text("本地导入副本 SHA-256").font(.caption2).foregroundStyle(.secondary)
                    Text(verbatim: attachment.sha256)
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 5)
            }
        }
    }
}
