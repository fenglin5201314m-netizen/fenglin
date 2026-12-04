import SwiftUI
import UniformTypeIdentifiers
import UIKit

@MainActor
struct FilesScreen: View {
    @EnvironmentObject private var store: AgentStore
    @Environment(\.dismiss) private var dismiss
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
                    VStack {
                        NativeEmptyState(title: "选择项目文件夹", systemImage: "folder.badge.plus",
                            detail: "只读取你授权的文件夹，不会自动上传。")
                        Button("选择文件夹") { showsFolderPicker = true }
                            .buttonStyle(.borderedProminent)
                            .disabled(store.isBusy || store.pending != nil)
                            .padding(.bottom, 28)
                    }
                } else if store.files.isEmpty {
                    NativeEmptyState(title: "这里还没有文件", systemImage: "folder", detail: "选择其他文件夹，或点刷新重新读取。")
                } else {
                    fileList
                }
            }
            .navigationTitle("文件")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("完成") { dismiss() }
                        .disabled(store.pending != nil)
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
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
                Button { showsFolderPicker = true } label: {
                    Label("添加文件夹…", systemImage: "folder.badge.plus")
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
