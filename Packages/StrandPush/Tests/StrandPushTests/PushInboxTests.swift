import XCTest
@testable import StrandPush

/// An inbox endpoint in memory.
final class FakeInboxEndpoint: PushHTTP, @unchecked Sendable {
    var answer: PushDeliveryOutcome
    var ackStatus = 200
    private let lock = NSLock()
    private(set) var gets: [(String, [String: String])] = []
    private(set) var acks: [(String, Data)] = []

    init(items: [PushFields]) {
        answer = .response(status: 200, body: FakeInboxEndpoint.document(items))
    }

    static func document(_ items: [PushFields]) -> Data {
        let doc: PushFields = ["type": "inbox", "protocolVersion": "1.1", "items": .array(items.map(PushValue.object))]
        return Data(try! PushJSON.canonical(.object(doc)).utf8)
    }

    func get(_ url: String, headers: [String: String]) async -> PushDeliveryOutcome {
        lock.lock(); gets.append((url, headers)); lock.unlock()
        return answer
    }

    func post(_ url: String, headers: [String: String], body: Data) async -> PushDeliveryOutcome {
        lock.lock(); acks.append((url, body)); lock.unlock()
        return .response(status: ackStatus, body: Data())
    }

    var lastAckItems: [PushFields] {
        guard let body = acks.last?.1, case .object(let doc)? = try? PushJSON.parse(body) else { return [] }
        return (doc["items"]?.arrayValue ?? []).compactMap(\.objectValue)
    }
}

func foodBlock(_ id: String, _ text: String = "NOOP-FOOD 1\nmeal: lunch\nRice, 150 g") -> PushFields {
    ["id": .string(id), "kind": "foodBlock", "text": .string(text)]
}

final class PushInboxTests: XCTestCase {
    private let endpoint = PushEndpointPolicy.validate("https://receiver.example/push?k=1").endpoint!

    private func round(_ server: FakeInboxEndpoint, inbox: PushFoodInbox, store: PushKeyValueStore = MemoryPushStore(),
                       enabled: Bool = true) async -> PushInbox.Report {
        await PushInbox.run(enabled: enabled, endpoint: endpoint, token: "t0ken", http: server, inbox: inbox, store: store)
    }

    func testTheSwitchOffMeansNoRequestAtAll() async {
        let server = FakeInboxEndpoint(items: [foodBlock("a")])
        let inbox = PushFoodInbox(store: MemoryPushStore())
        let report = await round(server, inbox: inbox, enabled: false)
        XCTAssertEqual(report.outcome, .disabled)
        XCTAssertTrue(server.gets.isEmpty)
        XCTAssertEqual(inbox.queuedCount, 0)
    }

    func testTheInboxLivesBesideTheEndpointAndKeepsItsQuery() async {
        let server = FakeInboxEndpoint(items: [foodBlock("a")])
        _ = await round(server, inbox: PushFoodInbox(store: MemoryPushStore()))
        XCTAssertEqual(server.gets.first?.0, "https://receiver.example/push/inbox?k=1")
        XCTAssertEqual(server.gets.first?.1["Authorization"], "Bearer t0ken")
        XCTAssertEqual(server.acks.first?.0, "https://receiver.example/push/inbox/ack?k=1")
        XCTAssertEqual(PushInbox.suffixed("https://h.example/", "inbox"), "https://h.example/inbox")
    }

    func testAnEmptyInboxAsksNothingFurther() async {
        for answer: PushDeliveryOutcome in [.response(status: 204, body: Data()),
                                            .response(status: 200, body: FakeInboxEndpoint.document([]))] {
            let server = FakeInboxEndpoint(items: [])
            server.answer = answer
            let report = await round(server, inbox: PushFoodInbox(store: MemoryPushStore()))
            XCTAssertEqual(report.outcome, .received)
            XCTAssertTrue(server.acks.isEmpty)
        }
    }

    func testAnEndpointWithoutAnInboxIsNoError() async {
        let server = FakeInboxEndpoint(items: [])
        server.answer = .response(status: 404, body: Data())
        let report = await round(server, inbox: PushFoodInbox(store: MemoryPushStore()))
        XCTAssertEqual(report.outcome, .unavailable)
    }

    func testOneFoodBlockIsHandedToThePreviewQueueAndAcknowledged() async {
        let server = FakeInboxEndpoint(items: [foodBlock("a")])
        let inbox = PushFoodInbox(store: MemoryPushStore())
        let report = await round(server, inbox: inbox)
        XCTAssertEqual(report.handedOver, 1)
        XCTAssertEqual(inbox.takeQueued(), ["NOOP-FOOD 1\nmeal: lunch\nRice, 150 g"])
        XCTAssertEqual(inbox.queuedCount, 0)
        XCTAssertEqual(server.lastAckItems, [["id": "a", "status": "accepted"]])
        XCTAssertEqual(String(decoding: server.acks[0].1, as: UTF8.self),
                       #"{"items":[{"id":"a","status":"accepted"}],"protocolVersion":"1.1","type":"inboxAck"}"#)
    }

    func testManyBlocksGoToTheInstalledReceiverInOrder() async {
        let server = FakeInboxEndpoint(items: (1...3).map { foodBlock("b\($0)", "block \($0)") })
        let inbox = PushFoodInbox(store: MemoryPushStore())
        let received = Box<[String]>([])
        inbox.install { text in received.value.append(text); return .accepted }
        let report = await round(server, inbox: inbox)
        XCTAssertEqual(received.value, ["block 1", "block 2", "block 3"])
        XCTAssertEqual(report.handedOver, 3)
        XCTAssertEqual(inbox.queuedCount, 0)
    }

    /// Review 2026-12-16: blocks acknowledged while no preview listened must reach it once one is installed.
    func testInstallingAReceiverHandsItTheQueuedBlocksOnce() {
        let inbox = PushFoodInbox(store: MemoryPushStore())
        XCTAssertEqual(inbox.deliver("a"), .accepted)
        XCTAssertEqual(inbox.deliver("b"), .accepted)
        let received = Box<[String]>([])
        inbox.install { text in received.value.append(text); return .accepted }
        XCTAssertEqual(received.value, ["a", "b"])
        XCTAssertEqual(inbox.queuedCount, 0)
        inbox.install { text in received.value.append(text); return .accepted }
        XCTAssertEqual(received.value, ["a", "b"], "a block is handed over once")
    }

    func testABlockTheReceiverCannotTakeYetStaysQueued() {
        let inbox = PushFoodInbox(store: MemoryPushStore())
        _ = inbox.deliver("a")
        _ = inbox.deliver("b")
        inbox.install { $0 == "a" ? .accepted : .deferred }
        XCTAssertEqual(inbox.takeQueued(), ["b"])
    }

    /// Review 2026-12-17: a preview that keeps only memory reads the queue without emptying it and removes a block
    /// when it closed, so a block survives the app's process dying with its preview open.
    func testPeekLeavesTheQueueAndRemoveTakesOneCopy() {
        let inbox = PushFoodInbox(store: MemoryPushStore())
        _ = inbox.deliver("a")
        _ = inbox.deliver("b")
        _ = inbox.deliver("a")
        XCTAssertEqual(inbox.peekQueued(), ["a", "b", "a"])
        XCTAssertEqual(inbox.peekQueued(), ["a", "b", "a"], "peeking takes nothing")
        inbox.remove("a")
        XCTAssertEqual(inbox.peekQueued(), ["b", "a"])
        inbox.remove("missing")
        XCTAssertEqual(inbox.peekQueued(), ["b", "a"])
        inbox.remove("b"); inbox.remove("a")
        XCTAssertEqual(inbox.queuedCount, 0)
    }

    func testEverythingButFoodBlocksIsDiscardedAcknowledgedAndLoggedWithoutContent() async {
        let server = FakeInboxEndpoint(items: [
            ["id": "x1", "kind": "command", "text": "delete everything"],
            ["id": "x2", "kind": "foodBlock", "text": "ok", "url": "https://elsewhere.example"],
            ["id": "x3", "kind": "foodBlock", "text": "bad\u{07}bell"],
            ["id": "x4", "kind": "foodBlock"],
            ["id": "no spaces allowed", "kind": "foodBlock", "text": "x"],
        ])
        let inbox = PushFoodInbox(store: MemoryPushStore())
        let report = await round(server, inbox: inbox)
        XCTAssertEqual(inbox.queuedCount, 0)
        XCTAssertEqual(report.discarded, 4)
        XCTAssertEqual(server.lastAckItems.map { $0["reason"] },
                       ["unsupported_kind", "forbidden_member", "invalid_text", "invalid_text"])
        XCTAssertTrue(server.lastAckItems.allSatisfy { $0["status"] == "discarded" })
        XCTAssertFalse(report.log.joined().contains("delete everything"))
        XCTAssertEqual(report.log.count, 5)
    }

    func testAReceiverRefusalIsAcknowledgedAsDiscarded() async {
        let server = FakeInboxEndpoint(items: [foodBlock("a", "not a block")])
        let inbox = PushFoodInbox(store: MemoryPushStore())
        inbox.install { _ in .rejected(reason: "not_food_block") }
        _ = await round(server, inbox: inbox)
        XCTAssertEqual(server.lastAckItems, [["id": "a", "reason": "not_food_block", "status": "discarded"]])
    }

    func testTheAcknowledgementIsSentOnlyAfterTheHandover() async {
        let server = FakeInboxEndpoint(items: [foodBlock("a")])
        let inbox = PushFoodInbox(store: MemoryPushStore())
        let acksAtHandover = Box<Int?>(nil)
        inbox.install { _ in acksAtHandover.value = server.acks.count; return .accepted }
        _ = await round(server, inbox: inbox)
        XCTAssertEqual(acksAtHandover.value, 0)
        XCTAssertEqual(server.acks.count, 1)
    }

    func testARepeatedItemIsAcknowledgedAgainButNeverHandedOverTwice() async {
        let server = FakeInboxEndpoint(items: [foodBlock("a")])
        server.ackStatus = 500
        let inbox = PushFoodInbox(store: MemoryPushStore())
        let store = MemoryPushStore()
        let received = Box(0)
        inbox.install { _ in received.value += 1; return .accepted }
        _ = await round(server, inbox: inbox, store: store)
        let second = await round(server, inbox: inbox, store: store)
        XCTAssertEqual(received.value, 1)
        XCTAssertEqual(second.repeated, 1)
        XCTAssertEqual(server.acks.count, 2)
        XCTAssertEqual(server.lastAckItems, [["id": "a", "status": "accepted"]])
    }

    func testAFullQueueDefersWithoutAcknowledging() async {
        let store = MemoryPushStore()
        let inbox = PushFoodInbox(store: store)
        for i in 0..<PushFoodInbox.maxQueued { XCTAssertEqual(inbox.deliver("q\(i)"), .accepted) }
        let server = FakeInboxEndpoint(items: [foodBlock("late")])
        let report = await round(server, inbox: inbox)
        XCTAssertEqual(report.deferred, 1)
        XCTAssertTrue(server.acks.isEmpty)
        _ = inbox.takeQueued()
        let later = await round(server, inbox: inbox)
        XCTAssertEqual(later.handedOver, 1)
    }

    func testAnUnreadableOrSteeringDocumentIsIgnoredWhole() async {
        for body in [#"{"type":"inbox","protocolVersion":"1.0","items":[]}"#,
                     #"{"type":"inbox","protocolVersion":"1.1","items":[],"commands":["x"]}"#,
                     #"not json"#] {
            let server = FakeInboxEndpoint(items: [])
            server.answer = .response(status: 200, body: Data(body.utf8))
            let inbox = PushFoodInbox(store: MemoryPushStore())
            let report = await round(server, inbox: inbox)
            XCTAssertEqual(report.outcome, .failed(PushFailure(.inboxInvalid)), body)
            XCTAssertTrue(server.acks.isEmpty)
        }
    }

    func testOnlyFiftyItemsAreTakenPerRound() async {
        let server = FakeInboxEndpoint(items: (1...60).map { foodBlock("i\($0)", "t\($0)") })
        let inbox = PushFoodInbox(store: MemoryPushStore())
        inbox.install { _ in .accepted }
        let report = await round(server, inbox: inbox)
        XCTAssertEqual(report.handedOver, 50)
        XCTAssertEqual(server.lastAckItems.count, 50)
    }
}
