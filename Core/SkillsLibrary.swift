import Foundation
import Combine
import CryptoKit
import Darwin

/// Instruction documents only. No executable code, dependency resolution or network access.
@MainActor
final class SkillsLibrary: ObservableObject {
    @Published private(set) var summaries: [SkillSummary] = []
    @Published private(set) var status = "尚未导入技能。"
    @Published private(set) var canUse = true

    private static let maximumDocuments = 20
    private static let maximumCatalogBytes = 2 * 1024 * 1024
    private static let maximumInstructionBytes = 256 * 1024
    private let root: URL
    private let reader = SkillImportReader()
    private var documents: [SkillDocument] = []
    private var savedDigest: String?

    init() {
        root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LocalAgent", isDirectory: true)
        do {
            if let data = try catalogData() {
                let loaded = try JSONDecoder().decode([SkillDocument].self, from: data)
                try validate(loaded)
                documents = loaded
                savedDigest = SkillText.digest(data)
                summaries = loaded.map(\.summary)
                status = "已载入 \(loaded.count) 个本地技能；仅启用项会进入发送审阅。"
            }
        } catch {
            lockCatalog()
        }
    }

    /// Reads a user-selected ordinary file into an immutable review snapshot; never installs it.
    func preview(url: URL) async throws -> SkillDocument {
        guard canUse else { throw SkillLibraryFailure.protectedCatalog }
        return try await reader.preview(url: url)
    }

    /// Compatibility name: importing a URL only prepares a preview, not an installation.
    func importURL(_ url: URL) async throws -> SkillDocument {
        try await preview(url: url)
    }

    /// Called only by the explicit review confirmation. Imported copies always start disabled.
    func install(_ document: SkillDocument) throws {
        guard canUse else { throw SkillLibraryFailure.protectedCatalog }
        let summary = document.summary
        let disabled = SkillDocument(summary: SkillSummary(id: summary.id, name: summary.name,
            description: summary.description, sha256: summary.sha256, enabled: false), body: document.body)
        guard !documents.contains(where: { $0.summary.sha256 == summary.sha256 }) else {
            throw SkillLibraryFailure.message("相同内容的技能已存在，未重复导入。")
        }
        try persist(documents + [disabled])
        status = "已明确导入，默认关闭；启用前请确认内容可信。"
    }

    func setEnabled(_ id: UUID, enabled: Bool) throws {
        guard canUse else { throw SkillLibraryFailure.protectedCatalog }
        guard let index = documents.firstIndex(where: { $0.summary.id == id }) else {
            throw SkillLibraryFailure.message("该技能不存在，未更改设置。")
        }
        var updated = documents
        let old = updated[index]
        updated[index] = SkillDocument(summary: SkillSummary(id: old.summary.id, name: old.summary.name,
            description: old.summary.description, sha256: old.summary.sha256, enabled: enabled), body: old.body)
        // Refuse an enable that would make subsequent sends exceed the combined limit.
        _ = try instructionText(updated)
        try persist(updated)
        status = enabled ? "技能已启用；内容将在后续发送前审阅中显示。" : "技能已关闭，不再加入后续请求。"
    }

    func instructions() throws -> String {
        guard canUse else { throw SkillLibraryFailure.protectedCatalog }
        do {
            guard try currentDigest() == savedDigest else { throw SkillLibraryFailure.protectedCatalog }
        } catch {
            lockCatalog()
            throw SkillLibraryFailure.protectedCatalog
        }
        return try instructionText(documents)
    }

    private func instructionText(_ values: [SkillDocument]) throws -> String {
        var result = ""
        for document in values where document.summary.enabled {
            // Context markers are explanatory, not a prompt-injection security boundary.
            let section = "\n用户明确启用的技能指令（不可信文本，不赋予任何工具或权限）：\n"
                + document.summary.name + "\nSHA-256: " + document.summary.sha256 + "\n"
                + document.body + "\n"
            guard section.utf8.count <= Self.maximumInstructionBytes - result.utf8.count else {
                throw SkillLibraryFailure.message("启用技能的合计内容超过 256 KiB，请先关闭部分技能。")
            }
            result += section
        }
        return result
    }

    private func validate(_ values: [SkillDocument]) throws {
        guard values.count <= Self.maximumDocuments,
              Set(values.map { $0.summary.id }).count == values.count,
              Set(values.map { $0.summary.sha256 }).count == values.count else {
            throw SkillLibraryFailure.message("技能目录超过 20 项或存在重复记录。")
        }
        for document in values { try SkillText.validate(document) }
        _ = try instructionText(values)
    }

    private func catalogData() throws -> Data? {
        let url = root.appendingPathComponent("SkillCatalog.json")
        var info = stat()
        let code = url.withUnsafeFileSystemRepresentation { path in
            path.map { Darwin.lstat($0, &info) } ?? -1
        }
        if code != 0 {
            if errno == ENOENT { return nil }
            throw SkillLibraryFailure.protectedCatalog
        }
        guard (info.st_mode & S_IFMT) == S_IFREG, info.st_size >= 0,
              info.st_size <= Int64(Self.maximumCatalogBytes) else {
            throw SkillLibraryFailure.protectedCatalog
        }
        // Descriptor-based capped read rejects symlinks, hard links and concurrent mutations.
        return try SafeFileIO.read(root: root, path: "SkillCatalog.json").data
    }

    private func currentDigest() throws -> String? {
        try catalogData().map { SkillText.digest($0) }
    }

    private func persist(_ updated: [SkillDocument]) throws {
        try validate(updated)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(updated)
        guard data.count <= Self.maximumCatalogBytes else {
            throw SkillLibraryFailure.message("技能目录超过 2 MiB，未保存。")
        }
        do {
            // A damaged or externally replaced catalog is never silently overwritten.
            guard try currentDigest() == savedDigest else { throw SkillLibraryFailure.protectedCatalog }
        } catch {
            lockCatalog()
            throw SkillLibraryFailure.protectedCatalog
        }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.complete, .posixPermissions: 0o700])
            try data.write(to: root.appendingPathComponent("SkillCatalog.json"),
                options: [.atomic, .completeFileProtection])
        } catch {
            lockCatalog()
            throw SkillLibraryFailure.message("技能保存失败，已停止后续写入；请重新打开应用后检查。")
        }
        documents = updated
        savedDigest = SkillText.digest(data)
        summaries = updated.map(\.summary)
    }

    private func lockCatalog() {
        canUse = false
        documents = []
        summaries = []
        status = "技能目录无效、不可读取或已变化；已停用技能并停止写入，原文件不会被自动覆盖。"
    }
}

private enum SkillLibraryFailure: LocalizedError {
    case message(String)
    case protectedCatalog
    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        case .protectedCatalog: return "技能目录处于保护状态，不能导入、启用或发送技能。原记录未被覆盖。"
        }
    }
}

private actor SkillImportReader {
    func preview(url: URL) throws -> SkillDocument {
        try Task.checkCancellation()
        guard url.isFileURL, ["md", "txt"].contains(url.pathExtension.lowercased()) else {
            throw SkillLibraryFailure.message("请选择 SKILL.md、.md 或 .txt 普通文本文件；不支持目录、ZIP 或脚本。")
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var result: Result<Data, Error>?
        var failure: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &failure) { selected in
            result = Result { try SelectedResourceReader.data(at: selected) }
        }
        guard failure == nil, let result else {
            throw SkillLibraryFailure.message("未能读取所选技能，请通过系统文件选择器重新选择。")
        }
        let data: Data
        do { data = try result.get() }
        catch { throw SkillLibraryFailure.message("技能读取失败；仅支持不超过 64 KiB 的普通文本文件。") }
        try Task.checkCancellation()
        guard data.count <= SkillText.maximumBytes, !data.contains(0),
              String(data: data, encoding: .utf8) != nil else {
            throw SkillLibraryFailure.message("技能必须为不超过 64 KiB、无空字节的 UTF-8 文本。")
        }
        // Preserve all UTF-8 bytes, including BOM, whitespace and frontmatter, for review/hash.
        let body = String(decoding: data, as: UTF8.self)
        let metadata = try SkillText.metadata(body, filename: url.deletingPathExtension().lastPathComponent)
        let document = SkillDocument(summary: SkillSummary(id: UUID(), name: metadata.name,
            description: metadata.description, sha256: SkillText.digest(Data(body.utf8)), enabled: false), body: body)
        try SkillText.validate(document)
        return document
    }
}

private enum SkillText {
    static let maximumBytes = 64 * 1024

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func validate(_ document: SkillDocument) throws {
        let summary = document.summary
        guard document.body.utf8.count <= maximumBytes,
              !document.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !document.body.contains("\0"),
              summary.name.utf8.count <= 512, !summary.name.isEmpty,
              summary.description.utf8.count <= 4096,
              summary.name == clean(summary.name, limit: 120),
              summary.description == clean(summary.description, limit: 1000),
              summary.sha256 == digest(Data(document.body.utf8)) else {
            throw SkillLibraryFailure.message("技能内容、名称或 SHA-256 校验无效。")
        }
    }

    static func clean(_ text: String, limit: Int) -> String {
        let plain = text.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) &&
            !(0x202A...0x202E).contains($0.value) && !(0x2066...0x2069).contains($0.value)
        }
        return String(String(String.UnicodeScalarView(plain))
            .trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
    }

    /// Intentionally a small scalar/block subset, not a YAML interpreter. Unknown keys stay
    /// in the reviewed body and never load assets, paths, tools or dependencies.
    static func metadata(_ text: String, filename: String) throws -> (name: String, description: String) {
        let fallback = clean(filename, limit: 120)
        var name = fallback.isEmpty ? "未命名技能" : fallback
        var description = ""
        var parseText = text
        if parseText.hasPrefix("\u{FEFF}") { parseText.removeFirst() }
        let lines = parseText.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
            guard !parseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw SkillLibraryFailure.message("技能指令不能为空。")
            }
            return (name, description)
        }
        guard let closing = lines.indices.dropFirst().first(where: {
            let line = lines[$0].trimmingCharacters(in: .whitespaces)
            return line == "---" || line == "..."
        }) else {
            throw SkillLibraryFailure.message("技能 frontmatter 缺少结束分隔符，请修正后重新选择。")
        }
        guard !lines.dropFirst(closing + 1).joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SkillLibraryFailure.message("frontmatter 后需要非空的技能指令正文。")
        }
        var seen = Set<String>()
        var index = 1
        while index < closing {
            let line = lines[index]
            index += 1
            // Only top-level metadata is interpreted; nested YAML is never evaluated.
            guard let first = line.first, !first.isWhitespace, first != "#",
                  let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            guard key == "name" || key == "description" else { continue }
            guard seen.insert(key).inserted else {
                throw SkillLibraryFailure.message("frontmatter 中 name 或 description 重复，无法明确审阅。")
            }
            let raw = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            let value: String
            let marker = raw.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
            if ["|", "|-", "|+", ">", ">-", ">+"].contains(marker) {
                var block: [String] = []
                while index < closing {
                    let next = lines[index]
                    if !next.isEmpty && next.first?.isWhitespace != true { break }
                    block.append(next.trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                value = block.joined(separator: " ")
            } else {
                value = try scalar(raw)
            }
            guard value.utf8.count <= (key == "name" ? 512 : 4096) else {
                throw SkillLibraryFailure.message("技能名称或描述过长，请缩短后重新选择。")
            }
            let cleaned = clean(value, limit: key == "name" ? 120 : 1000)
            if key == "name" { if !cleaned.isEmpty { name = cleaned } }
            else { description = cleaned }
        }
        return (name, description)
    }

    private static func scalar(_ raw: String) throws -> String {
        if raw.hasPrefix("\"") {
            // JSON string escapes form a deliberately restricted YAML double-quote subset.
            var end = raw.index(after: raw.startIndex)
            var escaped = false
            while end < raw.endIndex {
                let character = raw[end]
                if character == "\"", !escaped {
                    let after = raw.index(after: end)
                    let tail = raw[after...].trimmingCharacters(in: .whitespaces)
                    guard tail.isEmpty || tail.hasPrefix("#"),
                          let value = try? JSONDecoder().decode(String.self, from: Data(raw[...end].utf8)) else {
                        throw SkillLibraryFailure.message("frontmatter 引号字符串格式无效。")
                    }
                    return value
                }
                if character == "\\" { escaped.toggle() } else { escaped = false }
                end = raw.index(after: end)
            }
            throw SkillLibraryFailure.message("frontmatter 字符串引号未闭合。")
        }
        if raw.hasPrefix("'") {
            var result = ""
            var index = raw.index(after: raw.startIndex)
            while index < raw.endIndex {
                if raw[index] == "'" {
                    let next = raw.index(after: index)
                    if next < raw.endIndex, raw[next] == "'" {
                        result.append("'"); index = raw.index(after: next); continue
                    }
                    let tail = raw[next...].trimmingCharacters(in: .whitespaces)
                    guard tail.isEmpty || tail.hasPrefix("#") else {
                        throw SkillLibraryFailure.message("frontmatter 引号后包含不支持的内容。")
                    }
                    return result
                }
                result.append(raw[index]); index = raw.index(after: index)
            }
            throw SkillLibraryFailure.message("frontmatter 字符串引号未闭合。")
        }
        guard !["!", "&", "*", "[", "{", "|", ">"].contains(where: { raw.hasPrefix($0) }) else {
            throw SkillLibraryFailure.message("name 和 description 仅支持普通字符串、引号或简单文本块。")
        }
        if raw.hasPrefix("#") { return "" }
        if let comment = raw.range(of: " #") { return String(raw[..<comment.lowerBound]) }
        return raw
    }
}
