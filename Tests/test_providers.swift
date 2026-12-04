import Foundation

@main
struct ProviderTests {
    static func main() throws {
        var checks = 0
        func expect(_ condition: Bool) { precondition(condition); checks += 1 }
        func reject(_ operation: () throws -> Void) {
            do { try operation(); preconditionFailure("invalid configuration accepted") }
            catch { checks += 1 }
        }
        let cases: [(String, Bool, String)] = [
            ("", true, "https://api.openai.com/v1/chat/completions"),
            ("", false, "https://api.openai.com/chat/completions"),
            ("https://example.com", true, "https://example.com/v1/chat/completions"),
            ("https://example.com/", true, "https://example.com/v1/chat/completions"),
            ("https://example.com/v1", true, "https://example.com/v1/chat/completions"),
            ("https://example.com/v1/", false, "https://example.com/v1/chat/completions"),
            ("https://example.com/proxy", true, "https://example.com/proxy/v1/chat/completions"),
            ("https://example.com/proxy", false, "https://example.com/proxy/chat/completions"),
            ("https://example.com/chat/completions", true, "https://example.com/chat/completions"),
            ("https://example.com/v1/chat/completions", true, "https://example.com/v1/chat/completions"),
            ("https://example.com:8443/tenant/api", false, "https://example.com:8443/tenant/api/chat/completions")
        ]
        for (base, flag, expected) in cases {
            expect(try ProviderEndpoint.resolve(baseURL: base, appendV1: flag).absoluteString == expected)
        }
        for bad in ["http://example.com", "file:///tmp/x", "https://name:secret@example.com",
                    "https://example.com?api_key=secret", "https://example.com/#secret",
                    "https://example.com/a/../b", "https://example.com/a//b", "https://example.com/%2e%2e",
                    "https://example.com/v1/responses", "https://example.com:0", "https://example.com:99999",
                    "https://example.com/a\nb", "https://example.com/\\abc"] {
            reject { _ = try ProviderEndpoint.resolve(baseURL: bad, appendV1: true) }
        }
        let draft = try ProviderEndpoint.normalizedDraft(ProviderDraft(label: "  服务A  ", baseURL: "", appendV1: true, model: "  model-id  "))
        expect(draft.label == "服务A" && draft.model == "model-id")
        reject { _ = try ProviderEndpoint.normalizedDraft(ProviderDraft(label: "", model: "m")) }
        reject { _ = try ProviderEndpoint.normalizedDraft(ProviderDraft(label: "A", model: "")) }
        reject { _ = try ProviderEndpoint.normalizedDraft(ProviderDraft(label: "A\nB", model: "m")) }
        reject { _ = try ProviderEndpoint.normalizedDraft(ProviderDraft(label: "A", model: "m\nsecret")) }
        var legacy = ProviderCatalog.legacy(endpoint: "https://example.com/proxy", model: "old-model")
        _ = try legacy.validated()
        expect(legacy.providers[0].usesLegacyKey)
        expect(legacy.providers[0].keyAccount == "api-key")
        expect(!legacy.providers[0].appendV1)
        expect(try ProviderEndpoint.resolve(baseURL: legacy.providers[0].baseURL, appendV1: legacy.providers[0].appendV1).path == "/proxy/chat/completions")
        let rootLegacy = ProviderCatalog.legacy(endpoint: "https://example.com", model: "")
        expect(rootLegacy.providers[0].appendV1)
        let credentialID = UUID()
        let item = ProviderConfiguration(id: UUID(), label: "服务B", baseURL: "https://example.org",
            appendV1: true, model: "m", usesLegacyKey: false, credentialID: credentialID)
        expect(item.keyAccount == "provider-" + credentialID.uuidString)
        legacy.providers.append(item)
        let data = try JSONEncoder().encode(legacy)
        let encoded = String(decoding: data, as: UTF8.self)
        expect(!encoded.contains("apiKey") && !encoded.contains("api-key") && !encoded.contains("Bearer"))
        let restored = try JSONDecoder().decode(ProviderCatalog.self, from: data).validated()
        expect(restored.providers == legacy.providers)
        var duplicate = legacy
        duplicate.providers.append(item)
        reject { _ = try duplicate.validated() }
        var unknown = legacy
        unknown.selectedID = UUID()
        reject { _ = try unknown.validated() }
        var badKey = legacy
        badKey.providers[1].credentialID = nil
        reject { _ = try badKey.validated() }
        var future = legacy; future.version = 2
        reject { _ = try future.validated() }
        print("providers: \(checks) assertions PASS (URL rules, migration, key references only; no network/Keychain tests)")
    }
}
