import Foundation
import Combine

@MainActor
final class ModelDiscoveryController: ObservableObject {
    @Published private(set) var modelIDs: [String] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var sourceURL: URL?
    private var generation: UInt64 = 0
    private var task: Task<Void, Never>?
    func fetch(sourceURL: URL, operation: @escaping @MainActor @Sendable () async throws -> [String]) {
        invalidate()
        generation &+= 1
        let token = generation
        self.sourceURL = sourceURL; isLoading = true
        task = Task { [weak self] in
            do {
                try Task.checkCancellation()
                let ids = try await operation()
                try Task.checkCancellation()
                guard let self, self.generation == token else { return }
                self.modelIDs = ids; self.isLoading = false; self.task = nil
                if ids.isEmpty { self.errorMessage = "服务商返回空模型列表；可继续手动填写模型 ID。" }
            } catch {
                guard let self, self.generation == token else { return }
                self.isLoading = false; self.task = nil; self.modelIDs = []
                self.errorMessage = (error as? ModelDiscoveryError)?.errorDescription ?? "模型目录读取未完成，请重试或手动填写模型 ID。"
            }
        }
    }
    func invalidate() {
        generation &+= 1; task?.cancel(); task = nil
        modelIDs = []; isLoading = false; errorMessage = nil; sourceURL = nil
    }
    deinit { task?.cancel() }
}
