import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum ModelDiscoveryClient {
    /// Caller has obtained explicit confirmation for this exact URL/key selection.
    /// URLProtocol override is for isolated tests only; production always uses nil.
    static func fetch(url: URL, apiKey: String, protocolClasses: [AnyClass]? = nil) async throws -> [String] {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              url.lastPathComponent == "models" else { throw ModelDiscoveryError.invalidEndpoint }
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw ModelDiscoveryError.missingKey }
        guard key.utf8.count <= 8192,
              !key.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw ModelDiscoveryError.invalidKey
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil; config.urlCache = nil
        config.timeoutIntervalForRequest = 20; config.timeoutIntervalForResource = 25
        if let protocolClasses { config.protocolClasses = protocolClasses }
        let exchange = BoundedCatalogRequest()
        let data: Data = try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                exchange.start(request: request, configuration: config, continuation: continuation)
            }
        }, onCancel: { exchange.cancel() })
        try Task.checkCancellation()
        return try ModelCatalog.parse(data)
    }
}

/// Private exchange state is locked. Never logs response bodies, request headers or URLs.
private final class BoundedCatalogRequest: NSObject, URLSessionDataDelegate {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Data, Error>?
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var buffer = Data()
    private var finished = false
    private var terminalError: Error = ModelDiscoveryError.cancelled
    private var acceptedResponse = false

    func start(request: URLRequest, configuration: URLSessionConfiguration,
               continuation: CheckedContinuation<Data, Error>) {
        lock.lock()
        guard !finished else {
            let error = terminalError; lock.unlock(); continuation.resume(throwing: error); return
        }
        self.continuation = continuation
        let queue = OperationQueue(); queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        self.session = session
        let task = session.dataTask(with: request); self.task = task
        lock.unlock()
        task.resume()
        // An absolute deadline also bounds trickled responses. No retry or TLS downgrade.
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 25) { [weak self] in
            self?.finish(.failure(ModelDiscoveryError.transport))
        }
    }
    func cancel() { finish(.failure(ModelDiscoveryError.cancelled)) }
    private func finish(_ result: Result<Data, Error>) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        if case .failure(let error) = result { terminalError = error }
        let pending = continuation; continuation = nil
        let task = task; self.task = nil
        let session = session; self.session = nil
        buffer.removeAll(keepingCapacity: false)
        lock.unlock()
        task?.cancel(); session?.invalidateAndCancel()
        pending?.resume(with: result)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
        finish(.failure(ModelDiscoveryError.http(response.statusCode)))
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            completionHandler(.cancel)
            finish(.failure(ModelDiscoveryError.http((response as? HTTPURLResponse)?.statusCode ?? 0)))
            return
        }
        guard response.expectedContentLength <= Int64(ModelCatalog.maximumBytes) else {
            completionHandler(.cancel); finish(.failure(ModelDiscoveryError.tooLarge)); return
        }
        if let mime = http.mimeType?.lowercased(), mime != "application/json", mime != "text/json", !mime.hasSuffix("+json") {
            completionHandler(.cancel); finish(.failure(ModelDiscoveryError.invalidList)); return
        }
        lock.lock(); let valid = !finished; acceptedResponse = valid; lock.unlock()
        completionHandler(valid ? .allow : .cancel)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard !finished, acceptedResponse else { lock.unlock(); return }
        guard data.count <= ModelCatalog.maximumBytes - buffer.count else {
            lock.unlock(); finish(.failure(ModelDiscoveryError.tooLarge)); return
        }
        buffer.append(data); lock.unlock()
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let accepted = acceptedResponse, data = buffer, alreadyFinished = finished
        lock.unlock()
        guard !alreadyFinished else { return }
        if error != nil { finish(.failure(ModelDiscoveryError.transport)) }
        else if !accepted { finish(.failure(ModelDiscoveryError.invalidList)) }
        else { finish(.success(data)) }
    }
}
