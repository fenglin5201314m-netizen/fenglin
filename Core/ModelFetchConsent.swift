import Foundation
import CryptoKit

/// A local UI consent snapshot, never an API credential or server-controlled value.
struct ModelFetchConsent: Sendable {
    let url: URL
    let baseURL: String
    let appendV1: Bool
    let providerID: UUID?
    let keyAccount: String?
    private let keyDigest: Data
    private let expiresAt: UInt64
    init(baseURL: String, appendV1: Bool, providerID: UUID?, keyAccount: String?, draftKey: String,
         now: UInt64 = DispatchTime.now().uptimeNanoseconds) throws {
        url = try ProviderEndpoint.modelsURL(baseURL: baseURL, appendV1: appendV1)
        self.baseURL = baseURL; self.appendV1 = appendV1
        self.providerID = providerID; self.keyAccount = keyAccount
        keyDigest = Data(SHA256.hash(data: Data(draftKey.utf8)))
        expiresAt = now + 120_000_000_000
    }
    func matches(baseURL: String, appendV1: Bool, providerID: UUID?, keyAccount: String?, draftKey: String,
                 now: UInt64 = DispatchTime.now().uptimeNanoseconds) -> Bool {
        now < expiresAt && self.baseURL == baseURL && self.appendV1 == appendV1 &&
        self.providerID == providerID && self.keyAccount == keyAccount &&
        keyDigest == Data(SHA256.hash(data: Data(draftKey.utf8))) &&
        (try? ProviderEndpoint.modelsURL(baseURL: baseURL, appendV1: appendV1)) == url
    }
}
