import Foundation

/// The security boundary for the destination the wearer types. Validation never resolves a name and never
/// opens a connection: it reads the text alone.
///
/// - HTTPS may go anywhere.
/// - Plain HTTP only to an address that cannot be reached across the public internet: a numeric loopback,
///   RFC 1918 private, link-local or IPv6 ULA address (protocol 1.0), and since 2026-12-16 a Tailscale address
///   (the CGNAT range 100.64.0.0/10, which Tailscale assigns, and IPv6 `fd7a:115c:a1e0::/48`, already inside
///   the ULA range), because WireGuard encrypts tailnet traffic end to end. Every cleartext host NAME is
///   refused, `.ts.net` and `.local` included (owner, D5 2026-12-16), so DNS cannot move a cleartext request;
///   a MagicDNS name takes HTTPS (`tailscale serve` issues the certificate).
public enum PushEndpointPolicy {
    public struct ValidEndpoint: Equatable, Sendable {
        /// The normalized URL every request goes to.
        public let url: String
        public let host: String
        public let isCleartext: Bool
    }

    /// Why a destination was refused. Raw values are the codes the hosts turn into wording.
    public enum Problem: String, Sendable, CaseIterable {
        case malformedURL = "MALFORMED_URL"
        case missingScheme = "MISSING_SCHEME"
        case unsupportedScheme = "UNSUPPORTED_SCHEME"
        case userInfoNotAllowed = "USER_INFO_NOT_ALLOWED"
        case fragmentNotAllowed = "FRAGMENT_NOT_ALLOWED"
        case missingHost = "MISSING_HOST"
        case invalidHost = "INVALID_HOST"
        case invalidPort = "INVALID_PORT"
        case httpRequiresLocalAddress = "HTTP_REQUIRES_LOCAL_ADDRESS"
    }

    public enum Result: Equatable, Sendable {
        case valid(ValidEndpoint)
        case invalid(Problem)

        public var endpoint: ValidEndpoint? { if case .valid(let e) = self { return e }; return nil }
        public var problem: Problem? { if case .invalid(let p) = self { return p }; return nil }
    }

    public static func validate(_ raw: String) -> Result {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Characters a URI cannot hold unescaped make the whole text malformed, as java.net.URI judged it.
        let illegal = Set(" \"<>\\^`{|}".unicodeScalars)
        if text.unicodeScalars.contains(where: { $0.value < 0x21 || $0.value == 0x7F || illegal.contains($0) }) {
            return .invalid(.malformedURL)
        }
        guard let colon = text.firstIndex(of: ":"),
              !text[..<colon].contains(where: { "/?#".contains($0) }), colon != text.startIndex else {
            return .invalid(.missingScheme)
        }
        let schemeText = text[..<colon]
        let schemeChars = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789+.-")
        let letters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
        guard let first = schemeText.unicodeScalars.first, letters.contains(first),
              schemeText.unicodeScalars.allSatisfy({ schemeChars.contains($0) }) else {
            return .invalid(.malformedURL)
        }
        let scheme = schemeText.lowercased()
        guard scheme == "http" || scheme == "https" else { return .invalid(.unsupportedScheme) }
        var rest = text[text.index(after: colon)...]
        guard rest.hasPrefix("//") else { return .invalid(.missingHost) }
        rest = rest.dropFirst(2)
        let authorityEnd = rest.firstIndex(where: { "/?#".contains($0) }) ?? rest.endIndex
        let authority = rest[..<authorityEnd]
        let tail = rest[authorityEnd...]
        if authority.contains("@") { return .invalid(.userInfoNotAllowed) }
        if tail.contains("#") { return .invalid(.fragmentNotAllowed) }

        // Host and port.
        var host: Substring
        var portText: Substring?
        if authority.hasPrefix("[") {
            guard let close = authority.firstIndex(of: "]") else { return .invalid(.malformedURL) }
            host = authority[authority.index(after: authority.startIndex)..<close]
            let after = authority[authority.index(after: close)...]
            if !after.isEmpty {
                guard after.hasPrefix(":") else { return .invalid(.malformedURL) }
                portText = after.dropFirst()
            }
            guard parseIPv6(String(host)) != nil else { return .invalid(.invalidHost) }
        } else {
            if let c = authority.lastIndex(of: ":") {
                host = authority[..<c]
                portText = authority[authority.index(after: c)...]
            } else {
                host = authority
            }
        }
        guard !host.isEmpty else { return .invalid(.missingHost) }
        let lowerHost = host.lowercased()
        if !authority.hasPrefix("[") {
            guard lowerHost.unicodeScalars.allSatisfy({ $0.isASCII }) else { return .invalid(.invalidHost) }
            let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-_~")
            guard lowerHost.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return .invalid(.invalidHost) }
        }
        var port: Int?
        if let portText, !portText.isEmpty {
            guard portText.allSatisfy({ $0.isASCII && $0.isNumber }) else { return .invalid(.malformedURL) }
            guard portText.count <= 6, let p = Int(portText), (0...65535).contains(p) else { return .invalid(.invalidPort) }
            port = p
        }

        let cleartext = scheme == "http"
        if cleartext && !allowsCleartext(host: lowerHost) { return .invalid(.httpRequiresLocalAddress) }

        let defaultPort = (scheme == "https" && port == 443) || (scheme == "http" && port == 80)
        let authorityHost = lowerHost.contains(":") ? "[\(lowerHost)]" : lowerHost
        let normalizedAuthority = authorityHost + ((port != nil && !defaultPort) ? ":\(port!)" : "")
        var path = ""
        var query: Substring?
        if let q = tail.firstIndex(of: "?") {
            path = String(tail[..<q])
            query = tail[tail.index(after: q)...]
        } else {
            path = String(tail)
        }
        if path.isEmpty { path = "/" }
        var url = scheme + "://" + normalizedAuthority + path
        if let query { url += "?" + query }
        return .valid(ValidEndpoint(url: url, host: lowerHost, isCleartext: cleartext))
    }

    /// Whether plain HTTP may go to this (lowercased) host: a numeric address that stays off the public
    /// internet or inside the tailnet. A host name never qualifies, `.ts.net` included (owner, D5 2026-12-16):
    /// Funnel can publish such a name, and a name says nothing about where it resolves.
    static func allowsCleartext(host: String) -> Bool {
        if let v4 = parseIPv4(host) { return isLocal(v4: v4) || isTailnet(v4: v4) }
        if let v6 = parseIPv6(host) { return isLocal(v6: v6) }
        return false
    }

    static func isLocal(v4 b: [UInt8]) -> Bool {
        b[0] == 127 || b[0] == 10 || (b[0] == 172 && (16...31).contains(b[1])) || (b[0] == 192 && b[1] == 168)
            || (b[0] == 169 && b[1] == 254)
    }

    /// 100.64.0.0/10, the shared address space Tailscale hands out.
    static func isTailnet(v4 b: [UInt8]) -> Bool { b[0] == 100 && (b[1] & 0xC0) == 64 }

    static func isLocal(v6 b: [UInt8]) -> Bool {
        let loopback = b[0..<15].allSatisfy { $0 == 0 } && b[15] == 1
        let linkLocal = b[0] == 0xFE && (b[1] & 0xC0) == 0x80
        let ula = (b[0] & 0xFE) == 0xFC   // fc00::/7, which holds Tailscale's fd7a:115c:a1e0::/48
        return loopback || linkLocal || ula
    }

    /// Strict dotted quad: four decimal parts, no leading zeros beyond a lone zero.
    static func parseIPv4(_ s: String) -> [UInt8]? {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var out: [UInt8] = []
        for p in parts {
            guard !p.isEmpty, p.count <= 3, p.allSatisfy({ $0.isASCII && $0.isNumber }),
                  !(p.count > 1 && p.first == "0"), let v = Int(p), v <= 255 else { return nil }
            out.append(UInt8(v))
        }
        return out
    }

    /// RFC 4291 text form, with `::` and an embedded dotted quad; no zone index.
    static func parseIPv6(_ s: String) -> [UInt8]? {
        guard !s.isEmpty, !s.contains("%") else { return nil }
        func groups(_ part: Substring) -> [UInt16]? {
            if part.isEmpty { return [] }
            var out: [UInt16] = []
            let items = part.split(separator: ":", omittingEmptySubsequences: false)
            for (i, item) in items.enumerated() {
                if i == items.count - 1, item.contains("."), let v4 = parseIPv4(String(item)) {
                    out.append(UInt16(v4[0]) << 8 | UInt16(v4[1]))
                    out.append(UInt16(v4[2]) << 8 | UInt16(v4[3]))
                    continue
                }
                guard (1...4).contains(item.count), let v = UInt16(item, radix: 16) else { return nil }
                out.append(v)
            }
            return out
        }
        let halves = s.components(separatedBy: "::")
        var words: [UInt16]
        switch halves.count {
        case 1:
            guard let all = groups(Substring(s)), all.count == 8 else { return nil }
            words = all
        case 2:
            guard let head = groups(Substring(halves[0])), let tail = groups(Substring(halves[1])),
                  head.count + tail.count <= 7 else { return nil }
            words = head + Array(repeating: 0, count: 8 - head.count - tail.count) + tail
        default:
            return nil
        }
        return words.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
    }
}
