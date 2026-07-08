import Foundation

/// `URLProtocol` stub used to intercept `URLSession` traffic in tests
/// without hitting the network. Install via a `URLSessionConfiguration`
/// with `protocolClasses = [MockURLProtocol]` and inject that session into
/// `EmailZenoClient`.
final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    /// Per-request response builder. Throw to simulate a transport failure.
    static var requestHandler: (@Sendable (URLRequest) throws -> (Int, [String: String], Data))?
    private static let lock = NSLock()
    private static var _requestCount = 0

    /// Number of requests observed since the last `reset()`.
    static var requestCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _requestCount
    }

    static func reset() {
        lock.lock()
        _requestCount = 0
        lock.unlock()
        requestHandler = nil
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        MockURLProtocol.lock.lock()
        MockURLProtocol._requestCount += 1
        MockURLProtocol.lock.unlock()

        guard let handler = MockURLProtocol.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (status, headers, data) = try handler(request)
            let response = HTTPURLResponse(
                url: request.url ?? URL(string: "https://app.emailzeno.com/api")!,
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    /// Builds a `URLSession` that routes all traffic through `MockURLProtocol`.
    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: config)
    }
}

/// JSON response helper shared by test files.
func jsonResponse(_ status: Int, _ body: [String: Any], headers: [String: String] = [:]) throws -> (Int, [String: String], Data) {
    let data = try JSONSerialization.data(withJSONObject: body)
    var allHeaders = headers
    allHeaders["Content-Type"] = "application/json"
    return (status, allHeaders, data)
}

/// JSON-array response helper (for `getUsageSeries`, which returns a bare array).
func jsonArrayResponse(_ status: Int, _ body: [[String: Any]], headers: [String: String] = [:]) throws -> (Int, [String: String], Data) {
    let data = try JSONSerialization.data(withJSONObject: body)
    var allHeaders = headers
    allHeaders["Content-Type"] = "application/json"
    return (status, allHeaders, data)
}
