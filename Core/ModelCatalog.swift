import Foundation

/// Only IDs actually present in a provider's standard GET /models response.
/// No static fallback, pagination, inference, or capability probing.
enum ModelCatalog {
    static let maximumBytes = 1024 * 1024
    static let maximumModels = 2048
    static let maximumIDBytes = 256

    static func parse(_ data: Data) throws -> [String] {
        guard data.count <= maximumBytes else { throw ModelDiscoveryError.tooLarge }
        guard String(data: data, encoding: .utf8) != nil,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = root["data"] as? [Any], rows.count <= maximumModels else {
            throw ModelDiscoveryError.invalidList
        }
        var ids: [String] = []
        var seen = Set<String>()
        for row in rows {
            guard let item = row as? [String: Any], let id = item["id"] as? String,
                  validID(id) else { throw ModelDiscoveryError.invalidList }
            if seen.insert(id).inserted { ids.append(id) }
        }
        // Preserve service ordering; do not infer model family or compatibility.
        return ids
    }
    static func validID(_ id: String) -> Bool {
        guard !id.isEmpty, id.utf8.count <= maximumIDBytes,
              id == id.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        return !id.unicodeScalars.contains { scalar in
            let v = scalar.value
            return CharacterSet.controlCharacters.contains(scalar) ||
                CharacterSet.newlines.contains(scalar) || v == 0x2028 || v == 0x2029 ||
                (0x202A...0x202E).contains(v) || (0x2066...0x2069).contains(v)
        }
    }
}
enum ModelDiscoveryError: Error, LocalizedError, Equatable, Sendable {
    case invalidEndpoint, missingKey, invalidKey, tooLarge, invalidList, cancelled, transport, http(Int)
    var errorDescription: String? {
        switch self {
        case .invalidEndpoint: return "模型目录地址已变化或无效，请重新核对接收方。"
        case .missingKey: return "请填写当前服务商的 API Key，或先保存其密钥。"
        case .invalidKey: return "API Key 格式无效，未发送请求。"
        case .tooLarge: return "模型目录超过 1 MiB 或条目上限，已停止读取。"
        case .invalidList: return "服务商没有返回受支持的模型目录格式；可以继续手动填写模型 ID。"
        case .cancelled: return "已取消获取模型。"
        case .transport: return "无法读取模型目录，请检查网络、HTTPS 证书和服务商地址。未降低 TLS 验证。"
        case .http(let status):
            if status == 404 || status == 405 { return "服务商未提供该模型目录接口（HTTP \(status)），请手动填写模型 ID。" }
            if status == 401 || status == 403 { return "服务商拒绝读取模型目录（HTTP \(status)），请检查当前密钥的权限。" }
            if (300...399).contains(status) { return "模型目录返回重定向（HTTP \(status)）；为保护密钥，未跟随跳转。" }
            return "模型目录请求失败（HTTP \(status)）。可以手动填写模型 ID。"
        }
    }
}
