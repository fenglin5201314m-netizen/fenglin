import SwiftUI
import UniformTypeIdentifiers
import UIKit

@MainActor
struct FilesScreen: View {
    @EnvironmentObject private var store: AgentStore
    @State private var showsFolderPicker = false
    @State private var showsEditor = false

    private var activeWorkspaceName: String {
        store.workspaces.first(where: { $0.id == store.selectedWorkspaceID })?.name ?? "选择工作目录"
    }

    private var sortedFiles: [ProjectFile] {
        store.files.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                workspaceHeader
                StoreStatusView()
                if store.selectedWorkspaceID == nil {
                    ContentUnavailableView {
                        Label("尚未选择工作目录", systemImage: "folder.badge.plus")
                    } description: {
                        Text("仅访问你在系统文件选择器中明确授予的目录。选择目录不会自动上传文件。")
                    } actions: {
                        Button("选择文件夹") { showsFolderPicker = true }
                            .buttonStyle(.borderedProminent)
                            .disabled(store.isBusy || store.pending != nil)
                    }
                } else if store.files.isEmpty {
                    ContentUnavailableView("目录中没有可显示的文件", systemImage: "folder", description: Text("可重新选择工作目录以刷新快照。文件访问错误会显示在状态和活动中。"))
                } else {
                    fileList
                }
            }
            .navigationTitle("文件")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        guard let id = store.selectedWorkspaceID else { return }
                        Task { await store.selectWorkspace(id) }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .disabled(store.selectedWorkspaceID == nil || store.isBusy || store.pending != nil)
                    Button {
                        showsFolderPicker = true
                    } label: {
                        Label("添加工作目录", systemImage: "folder.badge.plus")
                    }
                    .disabled(store.isBusy || store.pending != nil)
                }
            }
            .sheet(isPresented: $showsFolderPicker) {
                FolderDocumentPicker { url in
                    showsFolderPicker = false
                    // The service, not the picker, owns security-scoped access.
                    if let url { Task { await store.importFolder(url) } }
                }
            }
            .navigationDestination(isPresented: $showsEditor) {
                FileEditorScreen()
            }
        }
    }

    private var workspaceHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            Menu {
                ForEach(store.workspaces) { workspace in
                    Button {
                        Task { await store.selectWorkspace(workspace.id) }
                    } label: {
                        if workspace.id == store.selectedWorkspaceID {
                            Label(workspace.name, systemImage: "checkmark")
                        } else {
                            Text(workspace.name)
                        }
                    }
                }
                Button("添加文件夹…", systemImage: "folder.badge.plus") {
                    showsFolderPicker = true
                }
            } label: {
                HStack {
                    Image(systemName: "folder.fill")
                    Text(activeWorkspaceName).lineLimit(2)
                    Spacer()
                    Image(systemName: "chevron.down").font(.caption)
                }
                .font(.subheadline.weight(.semibold))
            }
            .disabled(store.isBusy || store.pending != nil)
            Text("工作区内的相对路径 · 读取快照 · 修改和删除逐次审批")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .background(Color(uiColor: .secondarySystemBackground))
    }

    private var fileList: some View {
        List(sortedFiles) { file in
            if file.isDirectory {
                fileLabel(file)
            } else {
                Button {
                    Task {
                        await store.openFile(file)
                        if store.selectedFile?.id == file.id { showsEditor = true }
                    }
                } label: {
                    fileLabel(file)
                        .foregroundStyle(.primary)
                }
                .disabled(store.isBusy || store.pending != nil)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        Task { await store.requestDelete(file) }
                    } label: {
                        Label("请求删除", systemImage: "trash")
                    }
                    .disabled(store.isBusy || store.pending != nil)
                }
                .contextMenu {
                    Button(role: .destructive) {
                        Task { await store.requestDelete(file) }
                    } label: {
                        Label("请求删除…", systemImage: "trash")
                    }
                    .disabled(store.isBusy || store.pending != nil)
                }
            }
        }
        .listStyle(.plain)
    }

    private func fileLabel(_ file: ProjectFile) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: file.isDirectory ? "folder" : "doc.text")
                .foregroundStyle(file.isDirectory ? Color.indigo : Color.secondary)
                .frame(width: 22)
            Text(verbatim: file.relativePath)
                .font(.system(.subheadline, design: .monospaced))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !file.isDirectory {
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 5)
    }
}

// Returns only the selected URL. It never reads, writes, or starts a security scope.
struct FolderDocumentPicker: UIViewControllerRepresentable {
    let completion: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let completion: (URL?) -> Void
        init(completion: @escaping (URL?) -> Void) { self.completion = completion }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            completion(urls.first)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            completion(nil)
        }
    }
}
