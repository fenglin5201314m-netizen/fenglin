import Foundation

struct ChatMessage: Identifiable, Codable, Sendable {
    var id = UUID()
    var role: String
    var content: String
}
struct WorkspaceInfo: Identifiable, Codable {
    var id: UUID
    var name: String
}
struct ProjectFile: Identifiable, Sendable {
    var id: String { relativePath }
    var relativePath: String
    var isDirectory: Bool
}
struct ActivityEntry: Identifiable {
    var id = UUID()
    var text: String
}
struct MutationApproval: Identifiable {
    let id: UUID
    let workspaceID: UUID
    let kind: String
    let relativePath: String
    let beforePreview: String
    let afterPreview: String
}
struct PersistedWorkspace: Codable, Sendable {
    var id: UUID
    var name: String
    var bookmark: Data
}
enum AgentFailure: LocalizedError, Sendable {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let value): return value }
    }
}

/// The guest runtime must never receive a security-scoped URL or original path.
/// This protocol deliberately has no default live-shell implementation.
protocol IsolatedRuntime {
    var isVerifiedIsolated: Bool { get }
    func execute(command: String, snapshotRoot: URL) async throws -> String
}
struct UnavailableRuntime: IsolatedRuntime {
    var isVerifiedIsolated: Bool { false }
    func execute(command: String, snapshotRoot: URL) async throws -> String {
        throw AgentFailure.message("本机执行引擎尚未完成隔离验收，已拒绝执行；不会回退到宿主 Shell。")
    }
}
