import XCTest
import WhoopProtocol
import WhoopStore
import StrandAnalytics
@testable import StrandCore

/// The one thing the Strap Health page leads with (`StrapHealth.finding`) and the night it reads (`StrapNight`).
final class StrapHealthTests: XCTestCase {
    private let id = "my-whoop"
    private let window = SleepWindow(bedtimeMinute: 23 * 60, wakeMinute: 7 * 60, source: .standard)
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c
    }()
    /// 2026-12-22 00:00 UTC.
    private let midnight = 1_797_897_600
    private var now: Int { midnight + 10 * 3_600 }

    private func facts(hasStrap: Bool = true, connected: Bool = true, clock: StrapClockVerdict = .unchecked,
                       radio: StrapRadioState = .unknown) -> StrapLinkFacts {
        StrapLinkFacts(hasStrap: hasStrap, connected: connected,
                       connectedSince: connected ? Date(timeIntervalSince1970: TimeInterval(now - 60)) : nil,
                       handshakeOff: false, pairingRefused: false, radio: radio, clock: clock)
    }

    private func battery(_ percent: Double? = 80, connected: Bool = true, charging: Bool = false, active: Bool = true) -> StrapBatteryStatus {
        .resolve(strapIsActive: active, link: connected ? .connected : .notConnected, livePercent: percent, liveReadAt: now - 60,
                 liveCharging: charging, stored: nil, wristThisLink: true, now: now, calendar: calendar)
    }

    private func strap(_ warning: StrapSyncWarning? = nil, history: Int? = nil, arrived: Int? = nil,
                       none: Bool = false) -> TodayStateLine.StrapReading {
        let history = none ? nil : history ?? now - 600
        return .init(warning: warning, lastContactTs: history, lastHistoryTs: history, lastArrivalTs: arrived ?? history, nowTs: now)
    }

    private func night(pulse: ClosedRange<Int>?, motion: ClosedRange<Int>?, arrived: Int?, off: [(start: Int, end: Int)] = [],
                       sleep: Bool = false) -> StrapNight? {
        func buckets(_ r: ClosedRange<Int>?) -> Set<Int> {
            r.map { Set(stride(from: midnight + $0.lowerBound * 60, to: midnight + $0.upperBound * 60, by: 300)) } ?? []
        }
        return .resolve(start: midnight - 3_600, end: midnight + 7 * 3_600, isSleep: sleep, arrivedUntil: arrived.map { midnight + $0 * 60 },
                        pulse: buckets(pulse), motion: buckets(motion), offWrist: off)
    }

    private func finding(facts f: StrapLinkFacts? = nil, strap s: TodayStateLine.StrapReading? = nil, battery b: StrapBatteryStatus? = nil,
                         night n: StrapNight? = nil) -> StrapHealth.Finding {
        StrapHealth.finding(facts: f ?? facts(), strap: s ?? strap(), battery: b ?? battery(), night: n)
    }

    // MARK: - The order of the findings

    func testAFullNightAndAChargedStrapIsGood() {
        XCTAssertEqual(finding(night: night(pulse: -60...420, motion: -60...420, arrived: 590)), .good)
    }

    func testNoStrapOrAnotherActiveDeviceSaysSoAndNothingElse() {
        XCTAssertEqual(finding(facts: facts(hasStrap: false)), .noStrap)
        XCTAssertEqual(finding(battery: battery(active: false)), .noStrap)
    }

    func testASyncWarningComesBeforeBatteryAndNight() {
        let warning = StrapSyncWarning(kind: .noHistory, cause: .clockWrong, since: nil, urgent: false)
        XCTAssertEqual(finding(strap: strap(warning), battery: battery(5), night: night(pulse: nil, motion: nil, arrived: 590)), .sync(warning))
    }

    func testOutOfReachWithAnEmptyLastReadingNamesTheBattery() {
        let warning = StrapSyncWarning(kind: .outOfRange, cause: .unknown, since: nil, urgent: true)
        XCTAssertEqual(finding(facts: facts(connected: false), strap: strap(warning), battery: battery(8, connected: false)), .flat(percent: 8))
        XCTAssertEqual(finding(facts: facts(connected: false), strap: strap(warning), battery: battery(40, connected: false)), .sync(warning))
        XCTAssertEqual(finding(facts: facts(connected: false), strap: strap(warning), battery: battery(nil, connected: false)), .sync(warning))
    }

    func testALowLevelCountsOnlyWhileItIsCurrentAndNotCharging() {
        XCTAssertEqual(finding(battery: battery(12)), .batteryLow(percent: 12))
        XCTAssertEqual(finding(battery: battery(12, charging: true)), .good)
        XCTAssertEqual(finding(facts: facts(connected: false), battery: battery(12, connected: false)), .apart)
    }

    func testNothingEverHandedOverIsWaiting() {
        XCTAssertEqual(finding(strap: strap(none: true)), .waiting)
    }

    /// A walk without the phone or Bluetooth switched off: the page says so calmly and names no fault.
    func testAStrapApartForAWhileIsNoFault() {
        let full = night(pulse: -60...420, motion: -60...420, arrived: 590)
        for radio in [StrapRadioState.off, .ready] {
            let away = facts(connected: false, radio: radio)
            XCTAssertEqual(finding(facts: away, battery: battery(connected: false), night: full), .apart)
        }
        // A night still on the strap: Bluetooth is the step, else bringing the phone near.
        let pending = night(pulse: nil, motion: nil, arrived: nil)
        XCTAssertEqual(finding(facts: facts(connected: false, radio: .off), battery: battery(connected: false), night: pending), .apart)
        XCTAssertEqual(finding(facts: facts(connected: false, radio: .ready), battery: battery(connected: false), night: pending), .nightPending)
    }

    /// Back again: it hands over its oldest data first, so nothing may be called missing or fine yet.
    func testAStrapHandingOverIsCatchingUp() {
        let behind = strap(history: now - 60 * 3_600, arrived: now - 60)
        XCTAssertEqual(finding(strap: behind, night: night(pulse: nil, motion: nil, arrived: nil)), .catchingUp)
        XCTAssertEqual(finding(strap: strap(history: now - 60 * 3_600, arrived: now - 7_200),
                               night: night(pulse: nil, motion: nil, arrived: nil)), .nightPending)
        XCTAssertEqual(finding(strap: strap(history: now - 600, arrived: now - 60)), .good)
    }

    /// Connected again after an afternoon away, nothing has come in yet: neither a fault nor "its data arrives".
    func testAStrapJustBackIsNotCalledFineYet() {
        let full = night(pulse: -60...420, motion: -60...420, arrived: 590)
        XCTAssertEqual(finding(strap: strap(history: now - 5 * 3_600), night: full), .justBack)
        XCTAssertEqual(finding(strap: strap(history: now - 5 * 3_600, arrived: now + 7 * 86_400), night: full), .justBack,
                       "noted while the phone's clock ran ahead")
        XCTAssertEqual(finding(strap: strap(history: now - 2 * 3_600), night: full), .good, "an ordinary gap between two offloads")
    }

    // MARK: - The night

    func testMotionWithoutPulseIsTheSensorAndNoMotionIsTheRecording() {
        XCTAssertEqual(finding(night: night(pulse: 200...215, motion: -60...420, arrived: 590)), .noPulse)
        XCTAssertEqual(finding(night: night(pulse: 200...215, motion: 200...215, arrived: 590)), .hardlyRecorded)
    }

    func testTheStrapsOwnReportNamesTheWristEvenWhileItRecordedMotion() {
        let off = [(start: midnight - 7_200, end: midnight + 8 * 3_600)]
        XCTAssertEqual(finding(night: night(pulse: nil, motion: -60...420, arrived: 590, off: off)), .offWrist)
    }

    func testANightThatHasNotArrivedIsNotBlamedOnAnything() {
        let n = night(pulse: nil, motion: -60...0, arrived: 0)
        XCTAssertEqual(finding(night: n), .nightPending)
        XCTAssertEqual(n?.seconds(.pending), 7 * 3_600)
        XCTAssertEqual(n?.seconds(.empty), 0)
        XCTAssertEqual(finding(night: night(pulse: nil, motion: nil, arrived: nil)), .nightPending)
    }

    /// A night a watch or an import supplied says nothing about the strap, whose own data is still on it.
    func testANightFromAnotherSourceStillWaitsForTheStrap() {
        XCTAssertEqual(finding(night: night(pulse: nil, motion: nil, arrived: nil, sleep: true)), .nightPending)
        XCTAssertEqual(finding(night: night(pulse: -60...420, motion: nil, arrived: nil, sleep: true)), .good)
    }

    /// The rule of the missing-night message: a night the app found is not missing, however thin its pulse.
    func testANightTheAppFoundHasNoReason() {
        XCTAssertEqual(finding(night: night(pulse: 200...215, motion: -60...420, arrived: 590, sleep: true)), .good)
    }

    func testTheSegmentsCoverTheNightWithoutGaps() throws {
        let n = try XCTUnwrap(night(pulse: 0...120, motion: 0...180, arrived: 240))
        XCTAssertEqual(n.segments.map(\.state), [.empty, .pulse, .noPulse, .empty, .pending])
        XCTAssertEqual(n.segments.first?.start, n.start)
        XCTAssertEqual(n.segments.last?.end, n.end)
        for (a, b) in zip(n.segments, n.segments.dropFirst()) { XCTAssertEqual(a.end, b.start) }
        XCTAssertEqual(StrapNight.State.allCases.map(n.seconds).reduce(0, +), n.end - n.start)
        XCTAssertEqual(try XCTUnwrap(n.pulseShare), 2.0 / 3, accuracy: 0.001)
    }

    func testBoundsBetweenTwoStretchesAreCutNotRounded() {
        let n = StrapNight.resolve(start: midnight + 100, end: midnight + 1_000, isSleep: true, arrivedUntil: midnight + 2_000,
                                   pulse: [midnight, midnight + 300, midnight + 600, midnight + 900], motion: [], offWrist: [])
        XCTAssertEqual(n?.segments, [.init(state: .pulse, start: midnight + 100, end: midnight + 1_000)])
        XCTAssertNil(StrapNight.resolve(start: 5, end: 5, isSleep: false, arrivedUntil: nil, pulse: [], motion: [], offWrist: []))
    }

    // MARK: - The clock

    func testAWrongClockStopsCountingOnceNewerHistoryArrived() {
        let wrong = StrapClockVerdict(standing: .wrong, evidence: .readBack, observedAt: now - 3_600, strapTime: 0)
        func clock(history: Int?) -> StrapHealth.Clock {
            StrapHealth.Reading(facts: facts(clock: wrong), strap: strap(history: history, none: history == nil), battery: battery(), night: nil).clock
        }
        XCTAssertEqual(clock(history: nil), .wrong(at: now - 3_600))
        XCTAssertEqual(clock(history: now - 7_200), .wrong(at: now - 3_600))
        XCTAssertEqual(clock(history: now - 60), .wrongBefore(at: now - 3_600))
    }

    // MARK: - From the store

    private func read(_ streams: Streams, at: Int? = nil, sleep: (start: Int, end: Int)? = nil) async throws -> StrapHealth.Reading {
        let store = try await WhoopStore.inMemory()
        try await store.upsertDevice(id: id, mac: nil, name: nil)
        try await store.insert(streams, deviceId: id)
        if let sleep {
            try await store.upsertSleepSessions([CachedSleepSession(startTs: sleep.start, endTs: sleep.end, efficiency: nil,
                                                                    restingHr: nil, avgHrv: nil, stagesJSON: nil)], deviceId: id)
        }
        let reader = StoreReader(store: store, activeDeviceId: id, registeredWhoopIds: [id])
        return await StrapHealth.read(reader: reader, facts: facts(), battery: battery(), window: window,
                                      now: Date(timeIntervalSince1970: TimeInterval(at ?? now)), calendar: calendar)
    }

    private func minutes(_ range: ClosedRange<Int>) -> [Int] {
        stride(from: midnight + range.lowerBound * 60, through: midnight + range.upperBound * 60, by: 60).map { $0 }
    }

    func testTheStoreReadFindsMotionWithoutPulse() async throws {
        let r = try await read(Streams(hr: minutes(200...215).map { HRSample(ts: $0, bpm: 60) },
                                       gravity: minutes(-60...590).map { GravitySample(ts: $0, x: 0, y: 0, z: 1) }))
        XCTAssertEqual(r.finding, .noPulse)
        XCTAssertEqual(r.night?.isSleep, false)
        XCTAssertEqual(r.night?.end, midnight + 7 * 3_600)
        XCTAssertEqual(r.strap.lastHistoryTs, midnight + 590 * 60)
    }

    func testASleepTheAppFoundGivesTheBounds() async throws {
        let sleep = (start: midnight + 3_600, end: midnight + 9 * 3_600)
        let r = try await read(Streams(hr: minutes(-60...590).map { HRSample(ts: $0, bpm: 60) },
                                       gravity: minutes(-60...590).map { GravitySample(ts: $0, x: 0, y: 0, z: 1) }), sleep: sleep)
        XCTAssertEqual(r.finding, .good)
        XCTAssertEqual(r.night?.start, sleep.start)
        XCTAssertEqual(r.night?.end, sleep.end)
        XCTAssertEqual(r.night?.pulseShare, 1)
    }

    /// At three in the morning the last finished night is the one before.
    func testBeforeTheUsualWakeTheNightBeforeIsShown() async throws {
        let r = try await read(Streams(), at: midnight + 3 * 3_600)
        XCTAssertEqual(r.night?.end, midnight - 17 * 3_600)
    }
}
