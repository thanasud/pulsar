import Foundation

/// A stable cause category. Raw values are the names protocol 1.0's Android client persisted and showed, so a
/// stored failure and the hosts' message tables keep working.
public enum PushFailureCode: String, Sendable, CaseIterable {
    case dnsLookup = "DNS_LOOKUP"
    case tlsCertificate = "TLS_CERTIFICATE"
    case tlsHandshake = "TLS_HANDSHAKE"
    case networkTimeout = "NETWORK_TIMEOUT"
    case connectionRefused = "CONNECTION_REFUSED"
    case networkUnreachable = "NETWORK_UNREACHABLE"
    case connectionReset = "CONNECTION_RESET"
    case networkIO = "NETWORK_IO"
    case httpAuth = "HTTP_AUTH"
    case httpNotFound = "HTTP_NOT_FOUND"
    case httpTimeout = "HTTP_TIMEOUT"
    case httpTooLarge = "HTTP_TOO_LARGE"
    case httpMediaType = "HTTP_MEDIA_TYPE"
    case httpProtocolRejected = "HTTP_PROTOCOL_REJECTED"
    case httpRateLimit = "HTTP_RATE_LIMIT"
    case httpServer = "HTTP_SERVER"
    case httpClient = "HTTP_CLIENT"
    case capabilitiesInvalid = "CAPABILITIES_INVALID"
    case ackInvalid = "ACK_INVALID"
    /// An inbox answer that is not the documented document (protocol 1.1).
    case inboxInvalid = "INBOX_INVALID"
    case localData = "LOCAL_DATA"
    case localDatabase = "LOCAL_DATABASE"
    /// One day of a stream holds more records than a push may carry (`PushSnapshotLimits.recordsPerDay`).
    case localDayTooLarge = "LOCAL_DAY_TOO_LARGE"
}

/// Carries only a category, an HTTP status and a validated receiver code: never an exception message or a
/// response body, which can hold endpoint details, credentials or health data.
public struct PushFailure: Equatable, Sendable, Error {
    public let code: PushFailureCode
    public let httpStatus: Int?
    public let receiverCode: String?

    public init(_ code: PushFailureCode, httpStatus: Int? = nil, receiverCode: String? = nil) {
        self.code = code; self.httpStatus = httpStatus; self.receiverCode = receiverCode
    }

    public var safeCode: String {
        var s = code.rawValue.lowercased()
        if let httpStatus { s += ":http_\(httpStatus)" }
        if let receiverCode { s += ":receiver_\(receiverCode)" }
        return s
    }

    public var retryable: Bool {
        switch code {
        case .dnsLookup, .tlsHandshake, .networkTimeout, .connectionRefused, .networkUnreachable, .connectionReset,
             .networkIO, .httpTimeout, .httpRateLimit, .httpServer, .localDatabase:
            return true
        default:
            return false
        }
    }

    public static func http(_ status: Int, receiverCode: String? = nil) -> PushFailure {
        let code: PushFailureCode
        switch status {
        case 401, 403: code = .httpAuth
        case 404: code = .httpNotFound
        case 408: code = .httpTimeout
        case 413: code = .httpTooLarge
        case 415: code = .httpMediaType
        case 400, 409, 422: code = .httpProtocolRejected
        case 429: code = .httpRateLimit
        case 500...599: code = .httpServer
        default: code = .httpClient
        }
        return PushFailure(code, httpStatus: status, receiverCode: receiverCode)
    }

    /// A failure a host stored by `safeCode`-free parts; nil for anything not exactly valid.
    public static func restore(code: String?, httpStatus: Int?, receiverCode: String?) -> PushFailure? {
        guard let code, let parsed = PushFailureCode(rawValue: code) else { return nil }
        return PushFailure(parsed, httpStatus: httpStatus.flatMap { (100...599).contains($0) ? $0 : nil },
                           receiverCode: receiverCode.flatMap { PushError.isSafeCode($0) ? $0 : nil })
    }
}

/// A receiver's bounded, machine-readable error body: only a validated code survives.
public enum PushError {
    public static func isSafeCode(_ code: String) -> Bool {
        guard (1...64).contains(code.utf8.count), let first = code.utf8.first, (0x61...0x7A).contains(first) else { return false }
        return code.utf8.allSatisfy { (0x61...0x7A).contains($0) || (0x30...0x39).contains($0) || $0 == 0x5F }
    }

    public static func parseCode(_ body: Data, expectedVersion: PushVersion) -> String? {
        guard !body.isEmpty, body.count <= PushProtocol.maxAckBytes,
              case .object(let obj)? = try? PushJSON.parse(body),
              obj["type"] == .string("error"), obj["protocolVersion"] == .string(expectedVersion.rawValue),
              let code = obj["code"]?.stringValue, isSafeCode(code) else { return nil }
        return code
    }
}
