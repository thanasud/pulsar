import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StrandImport

/// The transport both phones use: URLSession on Apple, and inside the core on Android through FoundationNetworking,
/// as `CoreHevyClient` does for Hevy. It adds the wearer's basic-auth header and nothing else, sends only to
/// intervals.icu, follows no redirect (the key must never reach another host), keeps no cookies or cache and sends
/// each request once: a 429 goes back to the caller, which waits for the next run.
public final class IntervalsICUURLSessionTransport: IntervalsICUTransport, @unchecked Sendable {
    private let credentials: IntervalsICUCredentials
    private let session: URLSession
    /// The largest body accepted; an activity file is the largest thing the lane fetches.
    public static let maximumResponseBytes = 64 * 1024 * 1024

    public init(credentials: IntervalsICUCredentials, configuration: URLSessionConfiguration = .ephemeral) {
        self.credentials = IntervalsICUCredentials(
            athleteID: credentials.athleteID.trimmingCharacters(in: .whitespacesAndNewlines),
            apiKey: credentials.apiKey.trimmingCharacters(in: .whitespacesAndNewlines))
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        session = URLSession(configuration: configuration, delegate: IntervalsICUNoRedirects(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    /// The URL a request goes to: always below `IntervalsICU.baseURL`, nil for a path outside `/api/v1/`.
    public static func url(for request: IntervalsICURequest) -> URL? {
        // Only characters a percent-encoded path may hold: the setter below refuses anything else.
        let allowed = CharacterSet.urlPathAllowed.union(CharacterSet(charactersIn: "%"))
        guard request.path.hasPrefix("/api/v1/"), !request.path.contains(".."),
              request.path.unicodeScalars.allSatisfy(allowed.contains),
              var components = URLComponents(url: IntervalsICU.baseURL, resolvingAgainstBaseURL: false)
        else { return nil }
        components.percentEncodedPath = request.path
        if !request.query.isEmpty {
            components.queryItems = request.query.sorted { $0.key < $1.key }
                .map { URLQueryItem(name: $0.key, value: $0.value) }
            // URLComponents leaves "+" as it is, and a server reads a "+" in a query as a space.
            components.percentEncodedQuery = components.percentEncodedQuery?
                .replacingOccurrences(of: "+", with: "%2B")
        }
        return components.url
    }

    public func send(_ request: IntervalsICURequest) async throws -> IntervalsICUResponse {
        guard !credentials.apiKey.isEmpty, !credentials.athleteID.isEmpty else { throw IntervalsICUError.notConnected }
        guard let url = Self.url(for: request) else { throw IntervalsICUError.decode }
        try Task.checkCancellation()
        var urlRequest = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        urlRequest.httpMethod = request.method.rawValue
        urlRequest.setValue(credentials.authorization, forHTTPHeaderField: "Authorization")
        urlRequest.setValue(request.accept, forHTTPHeaderField: "Accept")
        if let contentType = request.contentType { urlRequest.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        urlRequest.httpBody = request.body
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: urlRequest) }
        catch {
            try Task.checkCancellation()
            throw IntervalsICUError.network
        }
        guard let http = response as? HTTPURLResponse else { throw IntervalsICUError.network }
        guard data.count <= Self.maximumResponseBytes else { throw IntervalsICUError.decode }
        return IntervalsICUResponse(status: http.statusCode, body: data)
    }
}

private final class IntervalsICUNoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
