import Foundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
import Darwin

/// Only reads a selected resource. Never changes its path, metadata or bytes.
enum SelectedResourceReader {
    static let maximumBytes = 16 * 1024 * 1024
    static func data(at url: URL) throws -> Data {
        guard url.isFileURL else { throw AgentFailure.message("仅支持系统选择器返回的本地文件。") }
        let fd = url.withUnsafeFileSystemRepresentation { path in
            path.map { Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC) } ?? -1
        }
        guard fd >= 0 else { throw AgentFailure.message("无法读取所选文件，请通过文件选择器重新选择。") }
        defer { Darwin.close(fd) }
        var before = stat()
        guard fstat(fd, &before) == 0, (before.st_mode & S_IFMT) == S_IFREG,
              before.st_size >= 0, before.st_size <= Int64(maximumBytes) else {
            throw AgentFailure.message("请选择不超过 16 MiB 的普通文件；不支持目录或特殊文件。")
        }
        var result = Data(); var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = chunk.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress!, $0.count) }
            if count < 0 { if errno == EINTR { continue }; throw AgentFailure.message("文件读取未完成，未导入附件。") }
            if count == 0 { break }
            guard count <= maximumBytes - result.count else { throw AgentFailure.message("文件超出导入上限。") }
            result.append(contentsOf: chunk.prefix(count))
        }
        var after = stat()
        guard fstat(fd, &after) == 0, before.st_dev == after.st_dev, before.st_ino == after.st_ino,
              before.st_size == after.st_size, result.count == Int(after.st_size),
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec,
              before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec,
              before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec else {
            throw AgentFailure.message("所选文件读取期间发生变化，请重新选择。")
        }
        return result
    }
}

actor AttachmentImport {
    private let root: URL
    init() {
        root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LocalAgent/Attachments", isDirectory: true)
    }
    func importURL(_ url: URL) throws -> ChatAttachment {
        try Task.checkCancellation()
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var result: Result<Data, Error>?
        var failure: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &failure) { selected in
            result = Result { try SelectedResourceReader.data(at: selected) }
        }
        guard failure == nil, let result else { throw AgentFailure.message("文件提供程序未允许读取，请手动重新选择。") }
        return try importData(result.get(), filename: url.lastPathComponent)
    }
    func importData(_ data: Data, filename: String, kindHint: AttachmentKind? = nil) throws -> ChatAttachment {
        try Task.checkCancellation()
        guard data.count <= SelectedResourceReader.maximumBytes else { throw AgentFailure.message("单个附件上限 16 MiB。") }
        let safeName = Self.safeName(filename)
        let type = UTType(filenameExtension: URL(fileURLWithPath: safeName).pathExtension)
        let isImage = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) != nil
        let kind: AttachmentKind
        if isImage { kind = .image }
        else if kindHint == .video || type?.conforms(to: .movie) == true { kind = .video }
        else if !data.contains(0), String(data: data, encoding: .utf8) != nil { kind = .text }
        else { kind = .binary }
        let id = UUID(); let hash = Self.digest(data)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete, .posixPermissions: 0o700])
        let entries = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        var total = 0
        for url in entries {
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values.isRegularFile == true else { continue }
            total += values.fileSize ?? 0
        }
        guard entries.count < 128, data.count <= 256 * 1024 * 1024 - total else {
            throw AgentFailure.message("本地附件副本已达 128 项或 256 MiB 上限；不会自动删除内容。请先导出需要保留的文件并管理本应用存储。")
        }
        // App-owned imported copy only. Never use user-provided filename as a path.
        try data.write(to: root.appendingPathComponent(id.uuidString), options: [.atomic, .completeFileProtection])
        return ChatAttachment(id: id, filename: safeName, kind: kind, byteCount: data.count, sha256: hash)
    }
    func prepare(_ item: ChatAttachment) throws -> PreparedAttachment {
        try Task.checkCancellation()
        let data = try SelectedResourceReader.data(at: root.appendingPathComponent(item.id.uuidString))
        guard data.count == item.byteCount, Self.digest(data) == item.sha256 else {
            throw AgentFailure.message("导入副本已变化，请重新选择附件。")
        }
        switch item.kind {
        case .text:
            guard data.count <= AttachmentMessageBody.maximumTextBytes,
                  let text = String(data: data, encoding: .utf8) else {
                throw AgentFailure.message("文本附件发送上限 256 KiB；原文件未修改。")
            }
            return PreparedAttachment(item: item, text: text, imageDataURL: nil)
        case .image:
            let thumbnail = try Self.thumbnailJPEG(data)
            return PreparedAttachment(item: item, text: nil,
                imageDataURL: "data:image/jpeg;base64," + thumbnail.base64EncodedString())
        case .video, .binary:
            throw AgentFailure.message("已导入本机，但当前模型接口尚不支持直接理解视频或二进制附件。请先移除这些附件，或改选文本/图片。")
        }
    }
    static func safeName(_ input: String) -> String {
        let plain = input.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) &&
            $0.value != 0x202E && $0.value != 0x202D && !(0x2066...0x2069).contains($0.value) }
        let clean = String(String.UnicodeScalarView(plain)).replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "\\", with: "_")
        return clean.isEmpty ? "attachment" : String(clean.prefix(120))
    }
    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    private static func thumbnailJPEG(_ data: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = properties[kCGImagePropertyPixelWidth as String] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight as String] as? NSNumber,
              width.intValue > 0, height.intValue > 0,
              width.intValue <= 20000, height.intValue <= 20000,
              Int64(width.intValue) * Int64(height.intValue) <= 80_000_000 else {
            throw AgentFailure.message("图片尺寸无效或过大，未解码或发送。")
        }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048, kCGImageSourceShouldCacheImmediately: false] as CFDictionary) else {
            throw AgentFailure.message("无法安全解码所选图片。")
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw AgentFailure.message("无法准备图片副本。")
        }
        // Re-encode thumbnail without original EXIF/GPS metadata.
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(destination), output.length <= AttachmentMessageBody.maximumImageBytes else {
            throw AgentFailure.message("图片处理后超过 4 MiB，未发送。")
        }
        return output as Data
    }
}
