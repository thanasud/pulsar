import XCTest
@testable import StrandPush

/// Every example in `docs/AGENT_BRIDGE.md` is what the code produces or accepts: a change to either side
/// without the other fails here.
final class AgentBridgeDocTests: XCTestCase {
    static func examples() throws -> [String: String] {
        let doc = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/AGENT_BRIDGE.md")
        let lines = try String(contentsOf: doc, encoding: .utf8).components(separatedBy: "\n")
        var out: [String: String] = [:]
        var index = 0
        while index < lines.count {
            let line = lines[index]
            if line.hasPrefix("<!-- example: "), line.hasSuffix(" -->") {
                let name = String(line.dropFirst("<!-- example: ".count).dropLast(" -->".count))
                index += 2 // the fence
                var body: [String] = []
                while index < lines.count, !lines[index].hasPrefix("```") { body.append(lines[index]); index += 1 }
                out[name] = body.joined(separator: "\n")
            }
            index += 1
        }
        return out
    }

    func testEveryExampleIsPresent() throws {
        XCTAssertEqual(Set(try Self.examples().keys), ["food-batch", "food-ack", "food-score-batch", "capabilities", "inbox", "inbox-ack", "error"])
    }

    func testTheFoodBatchIsExactlyWhatNoopSends() throws {
        let example = try XCTUnwrap(Self.examples()["food-batch"])
        XCTAssertEqual(example + "\n", text(try AgentBridgeExample.batch().body))
    }

    func testTheFoodScoreBatchIsExactlyWhatNoopSends() throws {
        let example = try XCTUnwrap(Self.examples()["food-score-batch"])
        XCTAssertEqual(example + "\n", text(try AgentBridgeExample.scoreBatch().body))
    }

    func testTheFoodAcknowledgementIsAccepted() throws {
        let ack = try PushAck.parse(Data(XCTUnwrap(Self.examples()["food-ack"]).utf8))
        XCTAssertTrue(ack.exactlyMatches(try AgentBridgeExample.batch()))
    }

    func testTheCapabilityDocumentParses() throws {
        let caps = try PushCapabilities.parse(Data(XCTUnwrap(Self.examples()["capabilities"]).utf8))
        XCTAssertEqual(caps.version, .v1_1)
        XCTAssertEqual(caps.wireNames, ["dailyMetric", "food", "foodScore"])
    }

    func testTheInboxExampleYieldsTheDocumentedAcknowledgement() throws {
        let examples = try Self.examples()
        let inbox = PushFoodInbox(store: MemoryPushStore())
        let endpoint = PushEndpointPolicy.validate("https://receiver.example/push").endpoint!
        let report = PushInbox.process(.response(status: 200, body: Data(try XCTUnwrap(examples["inbox"]).utf8)),
                                       endpoint: endpoint, inbox: inbox, store: MemoryPushStore())
        XCTAssertEqual(report.handedOver, 1)
        XCTAssertEqual(report.discarded, 1)
        XCTAssertEqual(inbox.takeQueued().first?.hasPrefix("NOOP-ESSEN v1\n"), true)
        XCTAssertEqual(text(try XCTUnwrap(report.ack)), try XCTUnwrap(examples["inbox-ack"]))
    }

    func testTheErrorExampleKeepsItsCode() throws {
        let body = Data(try XCTUnwrap(Self.examples()["error"]).utf8)
        XCTAssertEqual(PushError.parseCode(body, expectedVersion: .v1_1), "registry_mismatch")
    }

    /// The tailnet rule the document states.
    func testTheDocumentedCleartextRuleHolds() {
        XCTAssertNotNil(PushEndpointPolicy.validate("http://100.100.1.2/push").endpoint)
        XCTAssertNil(PushEndpointPolicy.validate("http://agent.tailnet-1234.ts.net/push").endpoint)
        XCTAssertNotNil(PushEndpointPolicy.validate("https://agent.tailnet-1234.ts.net/push").endpoint)
        XCTAssertNil(PushEndpointPolicy.validate("http://receiver.local/push").endpoint)
        XCTAssertNil(PushEndpointPolicy.validate("http://203.0.113.9/push").endpoint)
    }
}
