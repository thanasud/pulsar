import XCTest
@testable import StrandPush

/// A receiver in memory: answers capabilities with `capabilities` and acknowledges every batch exactly.
final class FakeReceiver: PushHTTP, @unchecked Sendable {
    var capabilities: PushDeliveryOutcome
    var answerBatch: (PushFields, Data) -> PushDeliveryOutcome
    private let lock = NSLock()
    private(set) var gets: [(String, [String: String])] = []
    private(set) var posts: [(String, [String: String], Data)] = []

    init(version: String = "1.1", streams: [String]? = nil,
         state: String = "00000000-0000-4000-8000-000000000099") {
        let names = streams ?? (PushVersion(rawValue: version) ?? .v1_1).streams.map(\.wireName)
        let doc: PushFields = ["type": "capabilities", "protocolVersion": .string(version),
                               "receiverStateId": .string(state), "streams": .array(names.map(PushValue.string))]
        capabilities = .response(status: 200, body: Data(try! PushJSON.canonical(.object(doc)).utf8))
        answerBatch = { header, _ in
            let end = header["endCursor"]!
            let ack: PushFields = [
                "acceptedRows": header["recordCount"]!, "batchId": header["batchId"]!, "deviceId": header["deviceId"]!,
                "endCursor": end, "protocolVersion": header["protocolVersion"]!, "status": "accepted",
                "stream": header["stream"]!,
            ]
            return .response(status: 200, body: Data(try! PushJSON.canonical(.object(ack)).utf8))
        }
    }

    func get(_ url: String, headers: [String: String]) async -> PushDeliveryOutcome {
        lock.lock(); gets.append((url, headers)); lock.unlock()
        return capabilities
    }

    func post(_ url: String, headers: [String: String], body: Data) async -> PushDeliveryOutcome {
        lock.lock(); posts.append((url, headers, body)); lock.unlock()
        return answerBatch(lines(body)[0], body)
    }

    var streamsPosted: [String] { posts.map { lines($0.2)[0]["stream"]!.stringValue! } }
    var versionsPosted: Set<String> { Set(posts.map { lines($0.2)[0]["protocolVersion"]!.stringValue! }) }
}

final class PushSessionTests: XCTestCase {
    private let endpoint = PushEndpointPolicy.validate("https://receiver.example/push").endpoint!

    private func push(_ receiver: FakeReceiver, _ source: FakePushSource, store: PushKeyValueStore = MemoryPushStore(),
                      maxRuns: Int = 32) async throws -> PushReport {
        try await PushClient.push(endpoint: endpoint, token: "t0ken", sourceId: sourceA, store: store, source: source,
                                  http: receiver, today: "2026-08-18", timeZone: utc, maxRuns: maxRuns)
    }

    func testCapabilityRequestOffersBothVersionsAndCarriesTheToken() async throws {
        let receiver = FakeReceiver()
        _ = try await push(receiver, FakePushSource())
        XCTAssertEqual(receiver.gets.first?.0, "https://receiver.example/push")
        XCTAssertEqual(receiver.gets.first?.1["NOOP-Push-Accept-Version"], "1.1,1.0")
        XCTAssertEqual(receiver.gets.first?.1["Authorization"], "Bearer t0ken")
    }

    /// Protocol 1.1 is additive: a receiver that answers 1.0 gets exactly the 1.0 registry, in 1.0 batches,
    /// and never the food stream.
    func testAOneZeroReceiverNeverSeesFoodOrTheNewVersion() async throws {
        let source = FakePushSource()
        source.setAppend(PushStreams.hrSample, "strap", [hrRow(1)])
        source.setMutable(PushStreams.food, PushStreams.foodDeviceId, [foodRecord("2026-08-18", "e1")])
        let receiver = FakeReceiver(version: "1.0")
        let report = try await push(receiver, source)
        XCTAssertEqual(report.outcome, .complete)
        XCTAssertEqual(report.protocolVersion, "1.0")
        XCTAssertFalse(receiver.streamsPosted.contains("food"))
        XCTAssertEqual(receiver.versionsPosted, ["1.0"])
        XCTAssertEqual(source.discoveryStreams.map { $0.contains(PushStreams.food) }, false)
    }

    func testAOneOneReceiverGetsFoodInOneOneBatches() async throws {
        let source = FakePushSource()
        source.setMutable(PushStreams.food, PushStreams.foodDeviceId, [foodRecord("2026-08-18", "e1")])
        let receiver = FakeReceiver(version: "1.1", streams: ["food"])
        let report = try await push(receiver, source)
        XCTAssertEqual(report.outcome, .complete)
        XCTAssertEqual(receiver.streamsPosted, ["food"])
        XCTAssertEqual(receiver.versionsPosted, ["1.1"])
        XCTAssertEqual(lines(receiver.posts[0].2)[0]["deviceId"], "food-log")
        XCTAssertNil(receiver.posts[0].1["Content-Encoding"])
        XCTAssertEqual(receiver.posts[0].1["Content-Type"], "application/x-ndjson; charset=utf-8")
    }

    func testCapabilityFailuresSettleBeforeAnyDatabaseRead() async throws {
        let cases: [(PushDeliveryOutcome, PushCycleOutcome)] = [
            (.response(status: 401, body: Data()), .terminal(.http(401))),
            (.response(status: 503, body: Data()), .retry(.http(503))),
            (.response(status: 200, body: Data("{}".utf8)), .terminal(PushFailure(.capabilitiesInvalid))),
            (.failed(PushFailure(.dnsLookup)), .retry(PushFailure(.dnsLookup))),
        ]
        for (answer, expected) in cases {
            let source = FakePushSource()
            let receiver = FakeReceiver()
            receiver.capabilities = answer
            let report = try await push(receiver, source)
            XCTAssertEqual(report.outcome, expected)
            XCTAssertNil(source.discoveryStreams)
            XCTAssertTrue(receiver.posts.isEmpty)
        }
    }

    func testEmptyCapabilitiesCompleteWithoutDiscovery() async throws {
        let source = FakePushSource()
        source.setAppend(PushStreams.hrSample, "a", [hrRow(1)])
        let report = try await push(FakeReceiver(streams: []), source)
        XCTAssertEqual(report.outcome, .complete)
        XCTAssertNil(source.discoveryStreams)
    }

    func testRunsRotateThroughEveryDeviceThenComplete() async throws {
        let source = FakePushSource()
        for device in ["a", "b", "c"] { source.setAppend(PushStreams.hrSample, device, [hrRow(1)]) }
        let receiver = FakeReceiver(version: "1.0", streams: ["hrSample"])
        let report = try await push(receiver, source)
        XCTAssertEqual(report.outcome, .complete)
        XCTAssertEqual(report.acceptedBatches, 3)
        XCTAssertEqual(receiver.posts.map { lines($0.2)[0]["deviceId"]!.stringValue! }, ["a", "b", "c"])
    }

    func testProgressIsScopedByVersionSoAOneOneReceiverGetsAFreshBaseline() async throws {
        let source = FakePushSource()
        source.setAppend(PushStreams.hrSample, "a", [hrRow(1)])
        let store = MemoryPushStore()
        _ = try await push(FakeReceiver(version: "1.0", streams: ["hrSample"]), source, store: store)
        let again = FakeReceiver(version: "1.0", streams: ["hrSample"])
        _ = try await push(again, source, store: store)
        XCTAssertTrue(again.posts.isEmpty)
        let upgraded = FakeReceiver(version: "1.1", streams: ["hrSample"])
        _ = try await push(upgraded, source, store: store)
        XCTAssertEqual(upgraded.posts.count, 1)
    }

    // MARK: - Cycle bookkeeping (from `SelfHostedPushWorkerPolicyTest`)

    func testRetryableFailureKeepsTheFailingDeviceIndex() {
        let cycle = PushCycle(store: MemoryPushStore(["cycle.ns.device": "2"]), namespace: "ns")
        var run = PushRunResult()
        run.nextDeviceIndex = 3
        run.hasRetryableFailure = true
        run.failure = PushFailure(.httpServer, httpStatus: 503)
        XCTAssertEqual(cycle.settle(run), .retry(PushFailure(.httpServer, httpStatus: 503)))
        XCTAssertEqual(cycle.startDeviceIndex, 2)
    }

    func testSuccessfulSliceAdvancesTheDeviceIndexAndContinues() {
        let cycle = PushCycle(store: MemoryPushStore(), namespace: "ns")
        var run = PushRunResult()
        run.nextDeviceIndex = 1
        XCTAssertEqual(cycle.settle(run), .continuing)
        XCTAssertEqual(cycle.startDeviceIndex, 1)
    }

    func testARejectionIsCarriedThroughThePaginationPassAndReportedAtTheEnd() {
        let cycle = PushCycle(store: MemoryPushStore(), namespace: "ns")
        var first = PushRunResult()
        first.rejectedBatches = 1
        first.hasMoreAppendRows = true
        first.failure = .http(422, receiverCode: "bad_row")
        XCTAssertEqual(cycle.settle(first), .continuing)
        XCTAssertEqual(cycle.settle(PushRunResult()), .terminal(.http(422, receiverCode: "bad_row")))
        XCTAssertEqual(cycle.settle(PushRunResult()), .complete)
    }
}

func foodRecord(_ day: String, _ id: String, grams: Double = 50) -> PushMutableRecord {
    PushMutableRecord(key: ["day": .string(day), "id": .string(id)], data: [
        "loggedAt": 1_755_500_000, "meal": "breakfast", "name": "Oats", "brand": nil, "foodId": nil,
        "grams": .double(grams), "portionLabel": nil, "origin": "search", "recipeId": nil, "portionId": nil,
        "nutrients": .object(["energy_kcal": 190.0, "protein_g": 6.5]), "per100g": nil,
        "estimatedNutrients": .array([]), "updatedAt": 1_755_500_000,
    ])
}
