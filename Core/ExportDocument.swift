import SwiftUI
import UniformTypeIdentifiers

/// Memory-only frozen bytes. FileExporter owns the destination picker and writes.
/// No user-selected original URL is retained or opened for writing by the app.
struct ExportDocument: FileDocument, Sendable {
    static var readableContentTypes: [UTType] { [.data] }
    let data: Data

    init(data: Data) throws {
        guard data.count <= SafeFileIO.maxBytes else {
            throw AgentFailure.message("导出内容超出 2 MiB 上限。")
        }
        self.data = data
    }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              data.count <= SafeFileIO.maxBytes else {
            throw AgentFailure.message("仅支持不超过 2 MiB 的普通文件。")
        }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
