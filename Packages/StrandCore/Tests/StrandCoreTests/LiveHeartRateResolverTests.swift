import XCTest
@testable import StrandCore

/// Pins the one resolver every live heart-rate surface on the phone reads.
final class LiveHeartRateResolverTests: XCTestCase {
    private typealias R = LiveHeartRateResolver
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func inputs(_ wearer: R.Wearer = .appleWatch, strap: Int? = nil, connected: Bool = false,
                        watch: Int? = nil, watchAge: TimeInterval? = nil,
                        health: Int? = nil, healthAge: TimeInterval? = nil) -> R.Inputs {
        R.Inputs(wearer: wearer, strapConnected: connected, strapBpm: strap,
                 watchBpm: watch, watchReceivedAt: watchAge.map { now.addingTimeInterval(-$0) },
                 healthBpm: health, healthMeasuredAt: healthAge.map { now.addingTimeInterval(-$0) })
    }

    // MARK: Order

    func testStrapWinsOverWatchAndHealth() {
        let r = R.resolve(inputs(.bluetooth, strap: 72, connected: true, watch: 90, watchAge: 1, health: 60, healthAge: 60), now: now)
        XCTAssertEqual(r, LiveHeartRateReading(bpm: 72, source: .strap, measuredAt: now))
    }

    func testWatchSessionWinsOverHealth() {
        let r = R.resolve(inputs(watch: 91, watchAge: 2, health: 60, healthAge: 60), now: now)
        XCTAssertEqual(r?.source, .watch)
        XCTAssertEqual(r?.bpm, 91)
        XCTAssertEqual(r?.measuredAt, now.addingTimeInterval(-2))
    }

    func testHealthRecentAnswersWhenNothingStreams() {
        let r = R.resolve(inputs(health: 68, healthAge: 4 * 60), now: now)
        XCTAssertEqual(r?.source, .healthRecent)
        XCTAssertEqual(r?.bpm, 68)
        XCTAssertEqual(r?.ageMinutes(at: now), 4)
    }

    func testNothingWhenNoSourceHasAFigure() {
        XCTAssertNil(R.resolve(inputs(), now: now))
    }

    // MARK: Strap

    func testDisconnectedStrapFallsThrough() {
        let r = R.resolve(inputs(.appleWatch, strap: 72, connected: false, watch: 80, watchAge: 1), now: now)
        XCTAssertEqual(r?.source, .watch)
    }

    func testImplausibleStrapValueFallsThrough() {
        XCTAssertEqual(R.resolve(inputs(strap: 0, connected: true, watch: 80, watchAge: 1), now: now)?.source, .watch)
        XCTAssertEqual(R.resolve(inputs(strap: 250, connected: true, watch: 80, watchAge: 1), now: now)?.source, .watch)
        XCTAssertEqual(R.resolve(inputs(strap: 30, connected: true), now: now)?.source, .strap)
        XCTAssertEqual(R.resolve(inputs(strap: 220, connected: true), now: now)?.source, .strap)
    }

    // MARK: Watch freshness

    func testWatchSampleExpiresAfterFreshWindow() {
        XCTAssertEqual(R.resolve(inputs(watch: 80, watchAge: R.watchFreshFor), now: now)?.source, .watch)
        XCTAssertNil(R.resolve(inputs(watch: 80, watchAge: R.watchFreshFor + 1), now: now))
        // A stale session hands over to Health, never keeps its last figure.
        XCTAssertEqual(R.resolve(inputs(watch: 80, watchAge: 30, health: 66, healthAge: 120), now: now)?.source,
                       .healthRecent)
    }

    func testWatchSampleWithoutReceiveTimeIsIgnored() {
        XCTAssertNil(R.resolve(R.Inputs(wearer: .appleWatch, watchBpm: 80, watchReceivedAt: nil), now: now))
    }

    // MARK: Apple Health

    func testHealthOlderThanTheWindowIsNotShown() {
        XCTAssertEqual(R.resolve(inputs(health: 68, healthAge: R.healthRecentWithin), now: now)?.bpm, 68)
        XCTAssertNil(R.resolve(inputs(health: 68, healthAge: R.healthRecentWithin + 1), now: now))
    }

    func testHealthIsNotOfferedToABluetoothWearer() {
        // A strap wearer whose strap dropped sees Live's connect story, not an old figure from Health.
        XCTAssertNil(R.resolve(inputs(.bluetooth, strap: 70, connected: false, health: 68, healthAge: 60), now: now))
        XCTAssertEqual(R.resolve(inputs(.other, health: 68, healthAge: 60), now: now)?.source, .healthRecent)
    }

    func testHealthSampleFromTheFutureIsClampedOrRefused() {
        let ahead = R.resolve(inputs(health: 70, healthAge: -60), now: now)
        XCTAssertEqual(ahead?.measuredAt, now)
        XCTAssertEqual(ahead?.ageMinutes(at: now), 0)
        XCTAssertNil(R.resolve(inputs(health: 70, healthAge: -(R.clockSkewTolerance + 1)), now: now))
    }

    func testLiveNeverReturnsHealth() {
        XCTAssertNil(R.live(inputs(health: 68, healthAge: 60), now: now))
        XCTAssertEqual(R.live(inputs(watch: 88, watchAge: 3), now: now)?.source, .watch)
    }

    // MARK: Watch status

    private func status(wanted: Bool = true, installed: Bool? = true, askedAgo: TimeInterval? = 5,
                        failed: Bool = false, sampleAgo: TimeInterval? = nil) -> LiveHeartRateWatchStatus {
        LiveHeartRateWatchStatus.resolve(wanted: wanted, watchAppInstalled: installed,
                                         askedAt: askedAgo.map { now.addingTimeInterval(-$0) }, startFailed: failed,
                                         lastSampleAt: sampleAgo.map { now.addingTimeInterval(-$0) }, now: now)
    }

    func testWatchStatusTable() {
        XCTAssertEqual(status(wanted: false, sampleAgo: 1), .idle)
        XCTAssertEqual(status(installed: false), .notInstalled)
        XCTAssertEqual(status(installed: nil), .asking)
        XCTAssertEqual(status(), .asking)
        XCTAssertEqual(status(askedAgo: LiveHeartRateWatchStatus.answerWithin), .noAnswer)
        XCTAssertEqual(status(askedAgo: nil), .noAnswer)
        XCTAssertEqual(status(failed: true), .couldNotStart)
        XCTAssertEqual(status(askedAgo: 2, sampleAgo: 1), .streaming)
        // Samples that stopped are "no answer", not "asking" and not "streaming".
        XCTAssertEqual(status(askedAgo: 60, sampleAgo: 30), .noAnswer)
        // A session already running on the watch answers even before the phone asked.
        XCTAssertEqual(status(askedAgo: nil, sampleAgo: 2), .streaming)
        // Fresh samples win over a stale "not installed" fact.
        XCTAssertEqual(status(installed: false, sampleAgo: 2), .streaming)
    }

    // MARK: Source lock

    func testAsksTheWatchAgainOnlyWhenSilentLongEnough() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let old = now.addingTimeInterval(-LiveHeartRateWatchStatus.askAgainAfter)
        let recent = now.addingTimeInterval(-5)
        XCTAssertTrue(LiveHeartRateWatchStatus.noAnswer.shouldAskAgain(lastAskedAt: old, now: now))
        XCTAssertTrue(LiveHeartRateWatchStatus.couldNotStart.shouldAskAgain(lastAskedAt: old, now: now))
        XCTAssertFalse(LiveHeartRateWatchStatus.noAnswer.shouldAskAgain(lastAskedAt: recent, now: now))
        XCTAssertFalse(LiveHeartRateWatchStatus.noAnswer.shouldAskAgain(lastAskedAt: nil, now: now))
        for status in [LiveHeartRateWatchStatus.streaming, .asking, .notInstalled, .idle] {
            XCTAssertFalse(status.shouldAskAgain(lastAskedAt: old, now: now), "\(status)")
        }
    }

    func testLockKeepsTheFirstLiveSource() {
        var lock = LiveHeartRateSourceLock()
        XCTAssertNil(lock.admit(LiveHeartRateReading(bpm: 70, source: .healthRecent, measuredAt: now)))
        XCTAssertNil(lock.source)
        XCTAssertEqual(lock.admit(LiveHeartRateReading(bpm: 101, source: .watch, measuredAt: now)), 101)
        XCTAssertEqual(lock.source, .watch)
        XCTAssertNil(lock.admit(LiveHeartRateReading(bpm: 99, source: .strap, measuredAt: now)))
        XCTAssertEqual(lock.admit(LiveHeartRateReading(bpm: 104, source: .watch, measuredAt: now)), 104)
        XCTAssertNil(lock.admit(nil))
        lock.reset()
        XCTAssertEqual(lock.admit(LiveHeartRateReading(bpm: 99, source: .strap, measuredAt: now)), 99)
    }
}
