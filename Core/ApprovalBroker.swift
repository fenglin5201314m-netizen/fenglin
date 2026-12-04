import Foundation

@MainActor
final class ApprovalBroker {
    private var gate = la_approval_gate()
    private var operation: PreparedMutation?
    private var generation: UInt64 = 0

    struct PreparedMutation {
        let id: UUID
        let workspaceID: UUID
        let path: String
        let expected: FileRevision
        let replacement: Data?
        let binding: [UInt8]
        let generation: UInt64
    }
    private func uuidBytes(_ value: UUID) -> [UInt8] {
        var uuid = value.uuid
        return withUnsafeBytes(of: &uuid) { Array($0) }
    }
    private func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds / 1_000_000 }
    func invalidate() {
        la_gate_invalidate(&gate); operation = nil; generation &+= 1
    }
    func prepare(workspaceID: UUID, path: String, original: ReadVersion,
                 replacement: Data?) throws -> MutationApproval {
        _ = try SafeFileIO.components(path)
        if let replacement, replacement.count > SafeFileIO.maxBytes { throw AgentFailure.message("新内容超出上限。") }
        guard original.data != replacement else { throw AgentFailure.message("文件内容没有变化。") }
        invalidate()
        let requestID = UUID()
        // Length-prefixed JSON avoids ambiguous path/hash concatenation.
        let fields = [workspaceID.uuidString, path, original.revision.hash,
                      replacement.map(SafeFileIO.digest) ?? "DELETE", String(generation)]
        let encoded = try JSONEncoder().encode(fields)
        let binding = Array(SHA256Bytes(encoded))
        let r = uuidBytes(requestID), w = uuidBytes(workspaceID)
        r.withUnsafeBufferPointer { rp in w.withUnsafeBufferPointer { wp in binding.withUnsafeBufferPointer { bp in
            la_gate_init(&gate, rp.baseAddress!, wp.baseAddress!, bp.baseAddress!, generation, now() + 120_000)
        }}}
        operation = PreparedMutation(id: requestID, workspaceID: workspaceID, path: path,
            expected: original.revision, replacement: replacement, binding: binding, generation: generation)
        return MutationApproval(id: requestID, workspaceID: workspaceID, kind: replacement == nil ? "删除" : "修改",
            relativePath: path, beforePreview: String(data: original.data, encoding: .utf8) ?? "[二进制文件]",
            afterPreview: replacement.flatMap { String(data: $0, encoding: .utf8) } ?? "[删除文件]")
    }
    func consumeExplicitApproval(requestID: UUID, workspaceID: UUID) throws -> PreparedMutation {
        guard let op = operation, op.id == requestID, op.workspaceID == workspaceID else {
            invalidate(); throw AgentFailure.message("确认与当前项目不匹配，已拒绝。")
        }
        defer { operation = nil }
        guard la_gate_decide(&gate, 1, now()) == LA_OK else {
            invalidate(); throw AgentFailure.message("确认已过期或已经处理，请重新发起。")
        }
        let r = uuidBytes(op.id), w = uuidBytes(op.workspaceID)
        let result = r.withUnsafeBufferPointer { rp in w.withUnsafeBufferPointer { wp in op.binding.withUnsafeBufferPointer { bp in
            la_gate_consume(&gate, rp.baseAddress!, wp.baseAddress!, bp.baseAddress!, op.generation, now())
        }}}
        guard result == LA_OK else { throw AgentFailure.message("确认校验未通过，已拒绝操作。") }
        return op
    }
}

import CryptoKit
private func SHA256Bytes(_ data: Data) -> [UInt8] { Array(SHA256.hash(data: data)) }
