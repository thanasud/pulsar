import Foundation

/// One HTTP request to intervals.icu. Pure core code builds it, so both phones send the same bytes; the host only
/// carries it (`IntervalsICUTransport`). Plan: `docs/fork/intervals-icu/PLAN.md`.
public struct IntervalsICURequest: Equatable, Sendable {
    public enum Method: String, Sendable { case get = "GET", put = "PUT", post = "POST" }

    public var method: Method
    /// Path below `IntervalsICU.baseURL`, starting with `/api/v1/`.
    public var path: String
    public var query: [String: String]
    public var body: Data?
    public var contentType: String?
    /// The `Accept` header: JSON unless the request fetches a file (`IntervalsICUActivities.fileRequest`).
    public var accept: String

    public init(method: Method, path: String, query: [String: String] = [:], body: Data? = nil,
                contentType: String? = nil, accept: String = "application/json") {
        self.method = method; self.path = path; self.query = query; self.body = body; self.contentType = contentType
        self.accept = accept
    }
}

/// What came back: the HTTP status and the raw body.
public struct IntervalsICUResponse: Equatable, Sendable {
    public var status: Int
    public var body: Data

    public init(status: Int, body: Data) {
        self.status = status; self.body = body
    }
}

/// The seam a host implements (URLSession on Apple, the Android host through JNI) and tests fake. The host adds
/// `IntervalsICUCredentials.authorization` and nothing else.
public protocol IntervalsICUTransport: Sendable {
    func send(_ request: IntervalsICURequest) async throws -> IntervalsICUResponse
}

public enum IntervalsICUError: String, Error, Sendable {
    case notConnected, unauthorized, rateLimited, network, decode, server
}

/// The wearer's own athlete id and personal API key (intervals.icu Settings, Developer Settings).
/// Printing, interpolating or dumping one never shows the key, so it cannot reach a log by accident.
public struct IntervalsICUCredentials: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible,
                                       CustomReflectable {
    public var athleteID: String
    public var apiKey: String

    public init(athleteID: String, apiKey: String) {
        self.athleteID = athleteID; self.apiKey = apiKey
    }

    /// HTTP basic auth with the fixed user name `API_KEY`, as the official API spec documents it.
    public var authorization: String {
        "Basic " + Data("API_KEY:\(apiKey)".utf8).base64EncodedString()
    }

    public var description: String { "IntervalsICUCredentials(key \(apiKey.isEmpty ? "missing" : "hidden"))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["key": apiKey.isEmpty ? "missing" : "hidden"]) }
}

public enum IntervalsICU {
    public static let baseURL = URL(string: "https://intervals.icu")!

    /// Maps a status to the error the settings page words; returns the body for a 2xx.
    public static func checked(_ response: IntervalsICUResponse) throws -> Data {
        switch response.status {
        case 200..<300: return response.body
        case 401, 403: throw IntervalsICUError.unauthorized
        case 429: throw IntervalsICUError.rateLimited
        default: throw IntervalsICUError.server
        }
    }
}
