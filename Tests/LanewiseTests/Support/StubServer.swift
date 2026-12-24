import Foundation

/// Answers every web request the app makes during the tests, so that none of them leaves this Mac.
final class StubServer: URLProtocol {
    struct Reply {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data()
        /// Set to fail the request instead, as a dropped connection does.
        var error: URLError.Code?
        var delay: TimeInterval = 0

        static func text(_ body: String, status: Int = 200, headers: [String: String] = [:]) -> Reply {
            Reply(status: status, headers: headers, body: Data(body.utf8))
        }

        static func failure(_ code: URLError.Code) -> Reply { Reply(error: code) }
    }

    private static let lock = NSLock()
    private static var _handler: (URL) -> Reply = { _ in .failure(.notConnectedToInternet) }
    private static var _requests: [URL] = []

    /// The addresses asked for since `reset`.
    static var requests: [URL] { lock.withLock { _requests } }

    /// What answers now, for a test that changes only part of it.
    static var current: (URL) -> Reply { lock.withLock { _handler } }

    static func answer(_ handler: @escaping (URL) -> Reply) { lock.withLock { _handler = handler } }

    /// One reply per request, in order; the last one is repeated.
    static func answer(inOrder replies: [Reply]) {
        var left = replies
        answer { _ in left.count > 1 ? left.removeFirst() : left[0] }
    }

    static func reset() {
        lock.withLock {
            _requests = []
            _handler = { _ in .failure(.notConnectedToInternet) }
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { ["http", "https"].contains(request.url?.scheme ?? "") }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let reply = Self.lock.withLock {
            Self._requests.append(url)
            return Self._handler(url)
        }
        if reply.delay > 0 { Thread.sleep(forTimeInterval: reply.delay) }
        if let error = reply.error {
            client?.urlProtocol(self, didFailWithError: URLError(error))
            return
        }
        guard let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}
