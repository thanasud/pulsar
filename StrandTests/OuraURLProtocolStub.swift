import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Test-only URLProtocol that serves canned responses by request order, so the paging loop and
/// status-code handling are driven deterministically without a live socket.
final class OuraURLProtocolStub: URLProtocol {
    struct Stubbed { let status: Int; let body: Data }
    /// FIFO queue of responses; each request pops the next. Set before the test acts.
    nonisolated(unsafe) static var queue: [Stubbed] = []
    /// Captured request URLs, in order, for assertions.
    nonisolated(unsafe) static var requestedURLs: [URL] = []

    nonisolated(unsafe) static var requestBodies: [Data] = []

    static func reset() { queue = []; requestedURLs = []; requestBodies = [] }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if let u = request.url { Self.requestedURLs.append(u) }
        if let body = request.httpBody {
            Self.requestBodies.append(body)
        } else if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var data = Data()
            var bytes = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&bytes, maxLength: 4096), count > 0 {
                data.append(bytes, count: count)
            }
            Self.requestBodies.append(data)
        }
        let s = Self.queue.isEmpty ? Stubbed(status: 500, body: Data()) : Self.queue.removeFirst()
        let resp = HTTPURLResponse(url: request.url!, statusCode: s.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: s.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}

    /// A URLSession wired to this stub.
    static func session() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [OuraURLProtocolStub.self]
        return URLSession(configuration: cfg)
    }
}
