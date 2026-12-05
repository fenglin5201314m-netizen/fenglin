import Foundation

final class CatalogFixtureProtocol: URLProtocol {
    static let lock = NSLock()
    static var mode = "normal"
    static var requests: [URLRequest] = []
    static func reset(_ mode: String) { lock.lock(); self.mode = mode; requests = []; lock.unlock() }
    static var captured: [URLRequest] { lock.lock(); defer { lock.unlock() }; return requests }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock(); let mode = Self.mode; Self.requests.append(request); Self.lock.unlock()
        if mode == "hang" { return }
        let url = request.url!
        if mode == "network" { client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost)); return }
        if mode == "redirect" {
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil,
                headerFields: ["Location":"https://other.invalid/models", "Content-Type":"application/json"])!
            // Exercise redirect status rejection; URLProtocol redirect callbacks are unsupported in some test runtimes.
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self); return
        }
        let code = mode == "denied" ? 403 : mode == "missing" ? 404 : 200
        var headers = ["Content-Type": mode == "html" ? "text/html" : "application/json"]
        if mode == "advertised-large" { headers["Content-Length"] = String(ModelCatalog.maximumBytes + 1) }
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if mode == "chunked-large" {
            let bytes = Data(repeating: 32, count: 64 * 1024)
            for _ in 0..<17 { client?.urlProtocol(self, didLoad: bytes) }
        } else {
            let data = Data("{\"data\":[{\"id\":\"fixture-alpha\"},{\"id\":\"fixture-beta\"},{\"id\":\"fixture-alpha\"}],\"next\":\"https://other.invalid/never-fetch\"}".utf8)
            client?.urlProtocol(self, didLoad: data)
        }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main
struct ModelDiscoveryTests {
    static var checks = 0
    static func check(_ yes: Bool, _ message: String) { precondition(yes, message); checks += 1 }
    static func rejects(_ message: String, _ work: () throws -> Void) {
        do { try work(); preconditionFailure("accepted: " + message) } catch { checks += 1 }
    }
    static func payload(_ ids: [String]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["data": ids.map { ["id": $0] }])
    }
    static func main() async throws {
        let urls: [(String,Bool,String)] = [
            ("",true,"https://api.openai.com/v1/models"),
            ("https://example.invalid/v1",false,"https://example.invalid/v1/models"),
            ("https://example.invalid:8443/gateway",true,"https://example.invalid:8443/gateway/v1/models"),
            ("https://example.invalid/gateway",false,"https://example.invalid/gateway/models"),
            ("https://example.invalid/gateway/v1/chat/completions",true,"https://example.invalid/gateway/v1/models")]
        for (base,flag,expected) in urls {
            check(try ProviderEndpoint.modelsURL(baseURL: base, appendV1: flag).absoluteString == expected,"models same-origin URL")
        }
        check(try ModelCatalog.parse(payload(["a","b","a"])) == ["a","b"],"actual ordered unique ids")
        check(try ModelCatalog.parse(payload([])).isEmpty,"empty valid list")
        check(try ModelCatalog.parse(payload([String(repeating:"a",count:256)])).count == 1,"256-byte ID")
        rejects("257-byte ID") { _ = try ModelCatalog.parse(payload([String(repeating:"a",count:257)])) }
        rejects("multibyte limit") { _ = try ModelCatalog.parse(payload([String(repeating:"中",count:86)])) }
        for bad in ["", " a", "a ", "a\nb", "a\0b", "x\u{202E}txt", "x\u{2066}txt"] {
            rejects("bad id") { _ = try ModelCatalog.parse(payload([bad])) }
        }
        let exact = (0..<2048).map { "model-\($0)" }
        check(try ModelCatalog.parse(payload(exact)).count == 2048,"2048 ids")
        rejects("2049 rows") { _ = try ModelCatalog.parse(payload(exact + ["overflow"])) }
        for text in ["{}","[]","{\"data\":null}","{\"data\":[null]}","{\"data\":[{\"id\":3}]}","{\"models\":[\"fake\"]}","html"] {
            rejects("invalid shape") { _ = try ModelCatalog.parse(Data(text.utf8)) }
        }
        rejects("bad utf8") { _ = try ModelCatalog.parse(Data([0xff,0xfe])) }
        rejects("size cap") { _ = try ModelCatalog.parse(Data(repeating:32,count:ModelCatalog.maximumBytes+1)) }

        let providerID = UUID()
        let consent = try ModelFetchConsent(baseURL: "https://fixture.invalid/v1", appendV1: true,
            providerID: providerID, keyAccount: "provider-test", draftKey: "unit-test-key", now: 100)
        check(consent.matches(baseURL: "https://fixture.invalid/v1", appendV1: true,
            providerID: providerID, keyAccount: "provider-test", draftKey: "unit-test-key", now: 101), "exact consent snapshot")
        check(!consent.matches(baseURL: "https://other.invalid/v1", appendV1: true,
            providerID: providerID, keyAccount: "provider-test", draftKey: "unit-test-key", now: 101), "changed URL invalidates consent")
        check(!consent.matches(baseURL: "https://fixture.invalid/v1", appendV1: true,
            providerID: providerID, keyAccount: "provider-test", draftKey: "different", now: 101), "changed key invalidates consent")
        check(!consent.matches(baseURL: "https://fixture.invalid/v1", appendV1: true,
            providerID: providerID, keyAccount: "different", draftKey: "unit-test-key", now: 101), "changed account invalidates consent")
        check(!consent.matches(baseURL: "https://fixture.invalid/v1", appendV1: true,
            providerID: providerID, keyAccount: "provider-test", draftKey: "unit-test-key", now: 120_000_000_100), "expired consent")
        let url = URL(string:"https://fixture.invalid/v1/models")!
        CatalogFixtureProtocol.reset("normal")
        let ids = try await ModelDiscoveryClient.fetch(url:url,apiKey:"unit-test-key",protocolClasses:[CatalogFixtureProtocol.self])
        check(ids == ["fixture-alpha","fixture-beta"],"transport decodes actual mock response")
        let requests = CatalogFixtureProtocol.captured
        check(requests.count == 1,"no next URL pagination")
        check(requests.first?.url == url && requests.first?.httpMethod == "GET","exact GET URL")
        check(requests.first?.httpBody == nil,"no user content/body")
        check(requests.first?.value(forHTTPHeaderField:"Authorization") == "Bearer unit-test-key","uses supplied test key")
        for mode in ["denied","missing","redirect","html","advertised-large","chunked-large","network"] {
            CatalogFixtureProtocol.reset(mode)
            do { _ = try await ModelDiscoveryClient.fetch(url:url,apiKey:"unit-test-key",protocolClasses:[CatalogFixtureProtocol.self]);preconditionFailure("accepted mode "+mode) }
            catch { checks += 1 }
            check(CatalogFixtureProtocol.captured.count == 1,"no retry or cross-host request: "+mode)
        }
        CatalogFixtureProtocol.reset("normal")
        do { _ = try await ModelDiscoveryClient.fetch(url:url,apiKey:"",protocolClasses:[CatalogFixtureProtocol.self]);preconditionFailure("empty key") }
        catch { checks += 1 }
        check(CatalogFixtureProtocol.captured.isEmpty,"missing key makes zero requests")
        do { _ = try await ModelDiscoveryClient.fetch(url:URL(string:"http://fixture.invalid/models")!,apiKey:"test",protocolClasses:[CatalogFixtureProtocol.self]);preconditionFailure("http") }
        catch { checks += 1 }
        check(CatalogFixtureProtocol.captured.isEmpty,"invalid endpoint makes zero requests")
        CatalogFixtureProtocol.reset("hang")
        let task = Task { try await ModelDiscoveryClient.fetch(url:url,apiKey:"unit-test-key",protocolClasses:[CatalogFixtureProtocol.self]) }
        try await Task.sleep(nanoseconds: 50_000_000)
        task.cancel()
        do { _ = try await task.value; preconditionFailure("cancel accepted") } catch { checks += 1 }
        print("model-discovery: \(checks) assertions PASS (URLProtocol fixtures only, no real provider traffic)")
    }
}
