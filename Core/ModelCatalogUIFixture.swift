#if DEBUG
import Foundation

/// UI automation only. Excluded from Release; never contacts a real provider.
final class ModelCatalogUIFixture: URLProtocol {
    static let exactURL = URL(string: "https://catalog-fixture.invalid/v1/models")!
    override class func canInit(with request: URLRequest) -> Bool { request.url == exactURL }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard request.url == Self.exactURL, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "Authorization") == "Bearer ui-fixture-key" else {
            client?.urlProtocol(self, didFailWithError: URLError(.userAuthenticationRequired)); return
        }
        let response = HTTPURLResponse(url: Self.exactURL, statusCode: 200, httpVersion: nil,
            headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{\"data\":[{\"id\":\"uitest-model-alpha\"},{\"id\":\"uitest-model-beta\"}]}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
#endif
