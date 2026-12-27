import XCTest
import StrandCore
@testable import NoopCore

/// `strap.helloRetryDue` and `strap.syncHealth`: Android's handshake retry and Today warning, answered by the
/// shared rules (`HelloRetrySchedule`, `StrapSyncHealth`).
final class CoreStrapTests: XCTestCase {
    func testTheRetryFollowsTheSharedSchedule() async {
        let legacy = await CoreCall.run("strap.helloRetryDue", #"{"retries":0,"nowSec":1800000000}"#)
        let early = await CoreCall.run("strap.helloRetryDue",
                                       #"{"latchedAtSec":1799999000,"retries":0,"nowSec":1800000000}"#)
        let due = await CoreCall.run("strap.helloRetryDue",
                                     #"{"latchedAtSec":1799996400,"retries":0,"nowSec":1800000000}"#)
        XCTAssertEqual([legacy, early, due], ["true", "false", "true"])
    }

    func testNoStrapNeedsNoStoreAndWarnsOfNothing() async {
        let answer = await CoreCall.run("strap.syncHealth", #"{"hasStrap":false,"nowSec":1800000000}"#)
        XCTAssertEqual(answer, "null")
    }

    func testTheWarningWireCarriesSecondsAndNames() {
        let warning = StrapSyncWarningFixture.make()
        XCTAssertEqual(CoreStrap.wire(warning),
                       #"{"cause":"handshakeOff","kind":"noHistory","sinceSec":1799838000,"urgent":true}"#)
    }

    // MARK: - Strap Health

    func testStrapHealthNeedsAStore() async throws {
        // The session is one per process, and another suite may have opened its store already.
        try XCTSkipIf(ShadowSession.reader != nil, "a session is open in this process")
        let answer = await CoreCall.run("strap.health", #"{"hasStrap":true,"nowSec":1800000000}"#)
        XCTAssertEqual(answer, "null")
    }

    /// The names the Android page reads by: every action, tone and night state it draws, and a headline for each finding.
    func testEveryStateOfStrapHealthHasWordsAndAtMostOneStep() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for kind in [nil, "noPulse", "outOfRange", "apart", "bluetoothOff", "catchingUp", "justBack"] {
            let page = StrapHealthText.page(StrapHealthDemo.reading(kind: kind, now: now), now: now)
            XCTAssertFalse(page.headline.isEmpty)
            XCTAssertFalse(page.detail.isEmpty)
            XCTAssertEqual(Set(page.rows.map(\.id)).count, page.rows.count)
            let json = CoreRead.json(page)
            XCTAssertTrue(json.contains("\"headline\""), json)
        }
        let thin = StrapHealthText.page(StrapHealthDemo.reading(kind: "noPulse", now: now), now: now)
        let night = try XCTUnwrap(thin.night)
        XCTAssertEqual(night.parts.map(\.share).reduce(0, +), 1, accuracy: 0.001)
        XCTAssertEqual(Set(night.parts.map(\.state)), Set(night.keys.map(\.state)))
        XCTAssertEqual(thin.tone, .attention)
    }

    // MARK: - Bluetooth itself in the way

    func testTheRadioCrossesTheBridgeAndAnUnknownWordClaimsNothing() {
        XCTAssertEqual(CoreStrap.linkFacts(["radio": "off"]).radio, .off)
        XCTAssertEqual(CoreStrap.linkFacts(["radio": "notAllowed"]).radio, .notAllowed)
        XCTAssertEqual(CoreStrap.linkFacts(["radio": "blue"]).radio, .unknown)
        XCTAssertEqual(CoreStrap.linkFacts([:]).radio, .unknown)
        XCTAssertEqual(CoreStrap.wire(StrapSyncWarning(kind: .noBluetooth, cause: .bluetoothOff, since: nil, urgent: false)),
                       #"{"cause":"bluetoothOff","kind":"noBluetooth","urgent":false}"#)
    }

    /// Every named cause has a title and a step on every host; the button exists only where a step does.
    func testEveryNamedCauseHasWordsOnEveryHostAndTheOthersHaveNone() throws {
        for host in [StrapRadioText.Host.iPhone, .mac, .android, .androidLocation] {
            XCTAssertNil(StrapRadioText.words(.ready, host: host))
            XCTAssertNil(StrapRadioText.words(.unknown, host: host))
            let off = try XCTUnwrap(StrapRadioText.words(.off, host: host))
            let refused = try XCTUnwrap(StrapRadioText.words(.notAllowed, host: host))
            let missing = try XCTUnwrap(StrapRadioText.words(.unsupported, host: host))
            XCTAssertEqual(Set([off.title, refused.title, missing.title]).count, 3)
            XCTAssertNotNil(off.button)
            XCTAssertNotNil(refused.button)
            XCTAssertNil(missing.button)
        }
    }

    func testAndroidGetsTheWordsOrNothing() async {
        let off = await CoreCall.run("strap.radioText", #"{"radio":"off","host":"android"}"#)
        XCTAssertEqual(off, CoreRead.json(StrapRadioText.words(.off, host: .android)))
        XCTAssertTrue(off.contains("\"button\""))
        let ready = await CoreCall.run("strap.radioText", #"{"radio":"ready","host":"android"}"#)
        let unknown = await CoreCall.run("strap.radioText", #"{"radio":"blue","host":"android"}"#)
        XCTAssertEqual([ready, unknown], ["null", "null"])
    }

    // MARK: - The strap's clock (`StrapClockExchange`)

    /// One connect as Android drives it: the exchange goes back and forth as text, and only text.
    func testAndroidDrivesTheClockExchangeOverTheBridge() async throws {
        var exchange: String?
        func step(_ event: String, _ more: [String: Any] = [:], at now: Double) async throws -> CoreStrap.ClockStep {
            var args: [String: Any] = ["event": event, "now": now]
            exchange.map { args["exchange"] = $0 }
            args.merge(more) { $1 }
            let json = String(decoding: try JSONSerialization.data(withJSONObject: args), as: UTF8.self)
            let answer = try JSONDecoder().decode(CoreStrap.ClockStep.self,
                                                  from: Data(await CoreCall.run("strap.clock", json).utf8))
            exchange = answer.exchange
            return answer
        }
        let t = 1_790_000_000.0
        var answer = try await step("begin", ["leadIn": [35]], at: t)
        XCTAssertEqual(answer.output.writes.map(\.command), [35])
        XCTAssertEqual(answer.wakeAt, t + 0.5)
        answer = try await step("tick", at: t + 0.5)
        XCTAssertEqual(answer.output.writes.first?.payload.count, 8)
        XCTAssertEqual(answer.output.writes.first?.confirmed, true)
        answer = try await step("reply", ["command": 10, "number": 2], at: t + 0.6)
        answer = try await step("due", at: t + 0.6)
        XCTAssertEqual(answer.gate, .wait)
        answer = try await step("reply", ["command": 10, "number": 3], at: t + 0.7)
        answer = try await step("reply", ["command": 11, "number": 4, "clock": 1_790_000_000], at: t + 0.8)
        XCTAssertTrue(answer.output.ended)
        XCTAssertEqual(answer.output.correlation?.device, 1_790_000_000)
        XCTAssertEqual(answer.standing, .good)
        answer = try await step("due", at: t + 3)
        XCTAssertEqual(answer.gate, .go)
        XCTAssertEqual(CoreStrap.linkFacts(["clock": answer.verdict]).clock,
                       StrapClockVerdict(standing: .good, evidence: .readBack, observedAt: 1_790_000_000, strapTime: 1_790_000_000))
        XCTAssertEqual(CoreStrap.linkFacts([:]).clock, .unchecked)
        let unknown = await CoreCall.run("strap.clock", #"{"event":"other"}"#)
        XCTAssertTrue(unknown.contains("error"))
    }

    func testTheClockWarningBringsItsWords() {
        let wire = CoreStrap.wire(StrapSyncWarning(kind: .noHistory, cause: .clockWrong, since: nil, urgent: false))
        XCTAssertTrue(wire.contains(#""cause":"clockWrong""#))
        XCTAssertTrue(wire.contains(#""title":"#) && wire.contains("100%"))
    }

    func testTheEarlierLinksCrossTheBridgeAndTheirWarningBringsItsWords() {
        let links = CoreStrap.linkFacts(["earlierLinks": [[100, 160], [200], [300, 310]]]).earlierLinks
        XCTAssertEqual(links.map { $0.end.timeIntervalSince($0.start) }, [60, 10])
        let wire = CoreStrap.wire(StrapSyncWarning(kind: .noHistory, cause: .linkDrops, since: nil, urgent: false))
        XCTAssertTrue(wire.contains(#""title":"#) && wire.contains(#""detail":"#), wire)
    }

    // MARK: - A sync that brought nothing (`SyncProblemText`)

    func testEverySyncProblemHasItsOwnWords() {
        let all: [SyncProblemText.Problem] = [.strapQuiet, .clockAhead, .silentFor(days: 24), .clockLost, .clockWrong, .noMeasurements,
                                              .unreadable(lost: false), .unreadable(lost: true)]
        XCTAssertEqual(Set(all.map(SyncProblemText.message)).count, all.count)
        // Charging helps a stopped clock, so only those cases advise it (#1754), and nobody is sent to another app.
        XCTAssertTrue(SyncProblemText.message(.clockLost).contains("100%"))
        XCTAssertFalse(SyncProblemText.message(.noMeasurements).contains("100%"))
        XCTAssertFalse(all.map(SyncProblemText.message).contains { $0.contains("WHOOP") })
    }

    func testAnEmptySyncNamesTheAgeOfTheNewestEntryFirst() {
        let now = 1_787_820_941
        XCTAssertEqual(SyncProblemText.emptySync(newestUnix: 1_785_692_420, now: now, noFlashCursor: true), .silentFor(days: 24))
        XCTAssertEqual(SyncProblemText.emptySync(newestUnix: nil, now: now, noFlashCursor: true), .clockLost)
        XCTAssertEqual(SyncProblemText.emptySync(newestUnix: nil, now: now, noFlashCursor: false), .noMeasurements)
    }

    func testAndroidReadsTheSameSyncWords() async {
        let cases: [(String, SyncProblemText.Problem)] = [
            (#"{"problem":"strapQuiet"}"#, .strapQuiet), (#"{"problem":"clockAhead"}"#, .clockAhead),
            (#"{"problem":"empty","nowSec":1787820941,"newestSec":1785692420,"noFlashCursor":true}"#, .silentFor(days: 24)),
            (#"{"problem":"empty","nowSec":1787820941,"noFlashCursor":true}"#, .clockLost),
            (#"{"problem":"empty","nowSec":1787820941,"noFlashCursor":false}"#, .noMeasurements),
            (#"{"problem":"empty","nowSec":1787820941,"newestSec":1785692420,"noFlashCursor":true,"clock":"wrong"}"#, .clockWrong),
            (#"{"problem":"empty","nowSec":1787820941,"noFlashCursor":true,"clock":"good"}"#, .noMeasurements),
        ]
        for (args, problem) in cases {
            let answer = await CoreCall.run("strap.syncProblem", args)
            XCTAssertEqual(answer, CoreRead.json(["text": SyncProblemText.message(problem)]), args)
        }
        let unknown = await CoreCall.run("strap.syncProblem", #"{"problem":"other"}"#)
        XCTAssertEqual(unknown, "null")
    }
}

private enum StrapSyncWarningFixture {
    static func make() -> StrapSyncWarning {
        StrapSyncWarning(kind: .noHistory, cause: .handshakeOff,
                         since: Date(timeIntervalSince1970: 1_799_838_000), urgent: true)
    }
}
