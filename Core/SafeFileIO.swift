import Foundation
import CryptoKit
import Darwin

struct FileRevision: Equatable, Sendable {
    let device: UInt64
    let inode: UInt64
    let count: Int
    let modifiedSeconds: Int64
    let modifiedNanos: Int64
    let hash: String
}
struct ReadVersion: Sendable {
    let data: Data
    let revision: FileRevision
}

/// Every component is opened relative to an already-open directory descriptor.
/// No shell, FileManager write, symlink following, or host absolute path input.
enum SafeFileIO {
    static let maxBytes = 2 * 1024 * 1024
    static func components(_ path: String) throws -> [String] {
        let values = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let bytes = Array(path.utf8)
        let valid = bytes.withUnsafeBufferPointer { la_path_valid($0.baseAddress, $0.count) == 1 }
        guard valid, !path.isEmpty, path.utf8.count <= 2048, !path.contains("\0"),
              values.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.count <= 255 }),
              !values.contains(where: { $0.hasPrefix(".la-transaction-") }) else {
            throw AgentFailure.message("不允许绝对路径、空路径、上级路径或内部事务路径。")
        }
        return values
    }
    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    private static func failure(_ operation: String) -> AgentFailure {
        .message("\(operation)失败（系统错误 \(errno)），未继续写入。")
    }
    static func withParent<T>(root: URL, relativePath: String,
                              _ body: (Int32, String) throws -> T) throws -> T {
        let names = try components(relativePath)
        var current = root.withUnsafeFileSystemRepresentation { pointer in
            Darwin.open(pointer!, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard current >= 0 else { throw failure("打开授权目录") }
        defer { Darwin.close(current) }
        for name in names.dropLast() {
            let next = name.withCString { Darwin.openat(current, $0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) }
            guard next >= 0 else { throw failure("打开子目录") }
            Darwin.close(current); current = next
        }
        return try body(current, names.last!)
    }
    private static func readAt(parent: Int32, name: String) throws -> ReadVersion {
        let fd = name.withCString { Darwin.openat(parent, $0, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK) }
        guard fd >= 0 else { throw failure("读取文件") }
        defer { Darwin.close(fd) }
        var first = stat()
        guard fstat(fd, &first) == 0, (first.st_mode & S_IFMT) == S_IFREG,
              first.st_nlink == 1, first.st_size >= 0, first.st_size <= Int64(maxBytes) else {
            throw AgentFailure.message("只支持不含硬链接的普通文件，单文件上限 2 MiB。")
        }
        var data = Data(); var chunk = [UInt8](repeating: 0, count: 16384)
        while true {
            let count = chunk.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress!, $0.count) }
            if count < 0 { if errno == EINTR { continue }; throw failure("读取内容") }
            if count == 0 { break }
            guard data.count + count <= maxBytes else { throw AgentFailure.message("文件在读取时超出上限。") }
            data.append(contentsOf: chunk.prefix(count))
        }
        var last = stat()
        guard fstat(fd, &last) == 0, first.st_dev == last.st_dev, first.st_ino == last.st_ino,
              first.st_size == last.st_size, first.st_mtimespec.tv_sec == last.st_mtimespec.tv_sec,
              first.st_mtimespec.tv_nsec == last.st_mtimespec.tv_nsec,
              first.st_ctimespec.tv_sec == last.st_ctimespec.tv_sec,
              first.st_ctimespec.tv_nsec == last.st_ctimespec.tv_nsec,
              last.st_nlink == 1, data.count == Int(last.st_size) else {
            throw AgentFailure.message("文件读取期间发生变化，请重新打开。")
        }
        return ReadVersion(data: data, revision: FileRevision(device: UInt64(last.st_dev),
            inode: UInt64(last.st_ino), count: data.count,
            modifiedSeconds: Int64(last.st_mtimespec.tv_sec), modifiedNanos: Int64(last.st_mtimespec.tv_nsec),
            hash: digest(data)))
    }
    static func read(root: URL, path: String) throws -> ReadVersion {
        try withParent(root: root, relativePath: path) { try readAt(parent: $0, name: $1) }
    }
    /// Intentionally unimplemented: original-file commits require a qualified,
    /// recoverable provider-specific transaction. A constant change cannot enable it.
    static func commit(root: URL, path: String, expected: FileRevision, replacement: Data?) throws {
        guard ReleaseSafety.originalCommitsQualified else {
            throw AgentFailure.message("原文件提交尚未完成真机安全验收，本构建只预览提案，不执行修改或删除。")
        }
        throw AgentFailure.message("原文件事务后端尚未实现，已拒绝操作。")
    }
}
