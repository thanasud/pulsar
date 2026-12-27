import XCTest
@testable import StrandPush

/// Ported from Android's `PushEndpointPolicyTest`, plus the tailnet rule of 2026-12-16.
final class PushEndpointPolicyTests: XCTestCase {
    private func valid(_ raw: String) -> Bool { PushEndpointPolicy.validate(raw).endpoint != nil }

    func testHttpsPublicEndpointIsAllowedAndNormalized() {
        XCTAssertEqual(PushEndpointPolicy.validate(" HTTPS://Example.COM:443/push ").endpoint?.url, "https://example.com/push")
        XCTAssertEqual(PushEndpointPolicy.validate("https://example.com:8443").endpoint?.url, "https://example.com:8443/")
        XCTAssertEqual(PushEndpointPolicy.validate("https://example.com/p?x=1").endpoint?.url, "https://example.com/p?x=1")
    }

    func testPublicHttpIsRejectedBeforeAnyResolution() {
        XCTAssertEqual(PushEndpointPolicy.validate("http://example.com/push").problem, .httpRequiresLocalAddress)
    }

    func testPrivateAndLoopbackIpv4HttpAreAllowed() {
        for host in ["10.1.2.3", "172.16.1.2", "172.31.255.2", "192.168.4.2", "127.0.0.1", "169.254.1.2"] {
            XCTAssertTrue(valid("http://\(host):8080/push"), host)
        }
    }

    func testPublicAndNearBoundaryIpv4HttpAreRejected() {
        for host in ["8.8.8.8", "172.15.255.255", "172.32.0.1", "192.169.1.1"] {
            XCTAssertFalse(valid("http://\(host)/push"), host)
        }
    }

    func testIpv6UlaLinkLocalAndLoopbackHttpAreAllowed() {
        for host in ["[fc00::1]", "[fd12::1]", "[fe80::1]", "[::1]"] {
            XCTAssertTrue(valid("http://\(host)/push"), host)
        }
        XCTAssertEqual(PushEndpointPolicy.validate("http://[FD12::1]:8080/p").endpoint?.url, "http://[fd12::1]:8080/p")
    }

    func testPublicIpv6HttpIsRejected() {
        for host in ["[2001:4860:4860::8888]", "[fec0::1]", "[::]"] {
            XCTAssertFalse(valid("http://\(host)/"), host)
        }
    }

    func testCleartextHostnamesAreRejected() {
        for host in ["localhost", "receiver.local", "private.example", "ts.net", "evil.ts.net.example.com"] {
            XCTAssertFalse(valid("http://\(host)/push"), host)
        }
    }

    /// 2026-12-16 (owner, D5): WireGuard encrypts tailnet traffic, so cleartext HTTP to a Tailscale ADDRESS is
    /// allowed. A host NAME, MagicDNS under `.ts.net` included, needs HTTPS: Funnel can publish such a name to the
    /// internet, and a name says nothing about where it resolves. The rest of CGNAT and the internet stay refused.
    func testHttpIntoTheTailnetIsAllowedAndHttpToTheInternetIsNot() {
        for raw in ["http://100.64.0.1/push", "http://100.101.102.103:8080/push", "http://100.127.255.254/",
                    "http://[fd7a:115c:a1e0::1]/push"] {
            XCTAssertTrue(valid(raw), raw)
        }
        for raw in ["http://100.63.255.255/", "http://100.128.0.1/", "http://1.1.1.1/", "http://example.com/",
                    "http://agent.tail1234.ts.net/push", "http://Agent.Tail1234.TS.NET:8080/"] {
            XCTAssertEqual(PushEndpointPolicy.validate(raw).problem, .httpRequiresLocalAddress, raw)
        }
        XCTAssertEqual(PushEndpointPolicy.validate("https://agent.tail1234.ts.net/push").endpoint?.isCleartext, false)
    }

    func testEachRejectedShapeReportsItsOwnProblem() {
        let cases: [(String, PushEndpointPolicy.Problem?)] = [
            ("http://192.168.1.2/push", nil),
            ("", .missingScheme),
            ("ftp://192.168.1.2/push", .unsupportedScheme),
            ("http://user:pass@192.168.1.2/push", .userInfoNotAllowed),
            ("http://192.168.1.2/push#secret", .fragmentNotAllowed),
            ("https:///push", .missingHost),
            ("http://example.com/push", .httpRequiresLocalAddress),
            ("not a url", .malformedURL),
            ("https://example.com:70000/", .invalidPort),
            ("https://exämple.com/", .invalidHost),
        ]
        for (raw, expected) in cases {
            XCTAssertEqual(PushEndpointPolicy.validate(raw).problem, expected, raw)
        }
    }
}
