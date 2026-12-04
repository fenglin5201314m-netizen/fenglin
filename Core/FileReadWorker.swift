import Foundation

/// Serial, non-MainActor I/O; no suspension inside scopes or coordination.
actor FileReadWorker {
    func makeGrant(url: URL) async throws -> PersistedWorkspace {
        try safely("无法创建文件夹授权，请重新选择文件夹。") {
            try self.withScope(url) { scopedURL in
                try self.coordinated(root: scopedURL) { coordinatedURL in
                    try self.validateRoot(coordinatedURL)
                    try Task.checkCancellation()
                    let bookmark = try scopedURL.bookmarkData(options: [],
                        includingResourceValuesForKeys: nil, relativeTo: nil)
                    try Task.checkCancellation()
                    return PersistedWorkspace(id: UUID(),
                        name: scopedURL.lastPathComponent, bookmark: bookmark)
                }
            }
        }
    }

    func list(grant: PersistedWorkspace) async throws -> [ProjectFile] {
        try safely("无法读取文件夹列表，请检查授权后重试。") {
            let url = try self.resolve(grant)
            return try self.withScope(url) { scopedURL in
                try self.coordinated(root: scopedURL) { root in
                    try self.validateRoot(root)
                    let keys: Set<URLResourceKey> = [
                        .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey
                    ]
                    var enumerationFailed = false
                    guard let enumerator = FileManager.default.enumerator(at: root,
                        includingPropertiesForKeys: Array(keys),
                        options: [.skipsHiddenFiles, .skipsPackageDescendants],
                        errorHandler: { _, _ in
                            enumerationFailed = true
                            return false
                        }) else {
                        throw AgentFailure.message("无法枚举授权文件夹。")
                    }
                    let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
                    var output: [ProjectFile] = []
                    var scanned = 0
                    while scanned < 5000 && output.count < 1000 {
                        try Task.checkCancellation()
                        guard let item = enumerator.nextObject() else { break }
                        scanned += 1
                        try Task.checkCancellation()
                        guard let child = item as? URL else {
                            enumerator.skipDescendants()
                            continue
                        }
                        let info = try child.resourceValues(forKeys: keys)
                        guard info.isSymbolicLink == false,
                              info.isDirectory == true || info.isRegularFile == true,
                              child.path.hasPrefix(prefix) else {
                            enumerator.skipDescendants()
                            continue
                        }
                        let path = String(child.path.dropFirst(prefix.count))
                        do { _ = try SafeFileIO.components(path) }
                        catch {
                            enumerator.skipDescendants()
                            continue
                        }
                        output.append(ProjectFile(relativePath: path,
                            isDirectory: info.isDirectory == true))
                    }
                    try Task.checkCancellation()
                    guard !enumerationFailed else {
                        throw AgentFailure.message("文件夹枚举未完成，请检查访问权限。")
                    }
                    let sorted = output.sorted {
                        $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
                    }
                    try Task.checkCancellation()
                    return sorted
                }
            }
        }
    }

    func read(grant: PersistedWorkspace, path: String) async throws -> ReadVersion {
        try safely("无法读取文件，请检查授权与文件状态后重试。") {
            _ = try SafeFileIO.components(path)
            let url = try self.resolve(grant)
            return try self.withScope(url) { scopedURL in
                try self.coordinated(root: scopedURL) { root in
                    try self.validateRoot(root)
                    try Task.checkCancellation()
                    let version = try SafeFileIO.read(root: root, path: path)
                    try Task.checkCancellation()
                    return version
                }
            }
        }
    }

    private func resolve(_ grant: PersistedWorkspace) throws -> URL {
        try Task.checkCancellation()
        var stale = false
        let url = try URL(resolvingBookmarkData: grant.bookmark,
            options: [.withoutUI, .withoutMounting], relativeTo: nil,
            bookmarkDataIsStale: &stale)
        guard !stale else {
            throw AgentFailure.message("文件夹授权已失效，请重新选择；未尝试扩大权限。")
        }
        try Task.checkCancellation()
        return url
    }

    private func withScope<T>(_ url: URL, _ operation: (URL) throws -> T) throws -> T {
        try Task.checkCancellation()
        guard url.isFileURL, url.startAccessingSecurityScopedResource() else {
            throw AgentFailure.message("无法取得文件夹访问权限，请重新授权。")
        }
        defer { url.stopAccessingSecurityScopedResource() }
        try Task.checkCancellation()
        let value = try operation(url)
        try Task.checkCancellation()
        return value
    }

    private func validateRoot(_ url: URL) throws {
        try Task.checkCancellation()
        guard url.isFileURL else {
            throw AgentFailure.message("仅支持授权的本地文件夹。")
        }
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink == false else {
            throw AgentFailure.message("请选择真实文件夹，不支持符号链接。")
        }
    }

    // Foundation requires an escaping accessor for synchronous coordination.
    private func coordinated<T>(root: URL,
        _ operation: @escaping (URL) throws -> T) throws -> T {
        try Task.checkCancellation()
        var coordinationError: NSError?
        var result: Result<T, Error>?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: root, options: [],
            error: &coordinationError) { coordinatedURL in
                result = Result {
                    try Task.checkCancellation()
                    let value = try operation(coordinatedURL)
                    try Task.checkCancellation()
                    return value
                }
            }
        try Task.checkCancellation()
        guard coordinationError == nil else {
            throw AgentFailure.message("文件提供程序未授予协调读取权限。")
        }
        guard let result else {
            throw AgentFailure.message("文件提供程序未完成协调读取。")
        }
        return try result.get()
    }

    private func safely<T>(_ message: String, _ operation: () throws -> T) throws -> T {
        do {
            try Task.checkCancellation()
            let value = try operation()
            try Task.checkCancellation()
            return value
        } catch {
            try Task.checkCancellation()
            if error is CancellationError { throw CancellationError() }
            if let failure = error as? AgentFailure { throw failure }
            // Never surface provider NSError URLs, paths, or credential-bearing text.
            throw AgentFailure.message(message)
        }
    }
}
