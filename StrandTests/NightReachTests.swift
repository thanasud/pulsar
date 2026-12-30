import XCTest
@testable import Strand

@MainActor
final class NightReachTests: XCTestCase {
    /// Far ahead, because a moved alarm is compared with the real clock.
    private let alarm = 4_000_000_000
    private func at(_ secondsBefore: Int) -> Date { Date(timeIntervalSince1970: Double(alarm - secondsBefore)) }

    func testMinutesCountBackFromTheAlarm() {
        XCTAssertEqual(NightReach.minute(of: at(1), before: alarm), 1)
        XCTAssertEqual(NightReach.minute(of: at(60), before: alarm), 1)
        XCTAssertEqual(NightReach.minute(of: at(61), before: alarm), 2)
        XCTAssertNil(NightReach.minute(of: at(0), before: alarm))
        XCTAssertNil(NightReach.minute(of: at(8 * 3_600 + 1), before: alarm))
    }

    func testHoldsOnlyInTheLastHour() {
        XCTAssertFalse(NightReach.holds(at(3_601), before: alarm))
        XCTAssertTrue(NightReach.holds(at(3_600), before: alarm))
        XCTAssertFalse(NightReach.holds(at(0), before: alarm))
    }

    func testGapAndCount() {
        var night = NightReach(alarmTs: alarm)
        XCTAssertEqual(night.longestGap(within: 60), 60)
        night.heartRates = Set(1...60).subtracting(10...14).union([200])
        XCTAssertEqual(night.reached(within: 60), 55)
        XCTAssertEqual(night.longestGap(within: 60), 5)
    }

    func testANightWithoutHeartRateSaysItCannotTell() {
        var night = NightReach(alarmTs: alarm)
        let cannotTell = "Too little heart rate arrived to tell whether it would have woken you."
        let slept = NightReachReport.Ring(hasHeartRate: true)
        XCTAssertEqual(NightReachReport.lines(night, slept).last, cannotTell)
        night.heartRates = Set(31...90)
        XCTAssertEqual(NightReachReport.lines(night, slept).last, cannotTell, "nothing in the last half hour")
        night.heartRates = Set(1...60)
        XCTAssertEqual(NightReachReport.lines(night, slept).last, "Would have let you sleep until your alarm.")
    }

    /// A WHOOP 5.0 may send its live heart rate only as REALTIME_DATA, never on the standard profile.
    func testTheStrapsOwnHeartRateIsReported() {
        let hex = "aa1800ff28020f3de10128663c0000000000000000000000da855212"
        let frame = stride(from: 0, to: hex.count, by: 2).map { i -> UInt8 in
            let start = hex.index(hex.startIndex, offsetBy: i)
            return UInt8(hex[start..<hex.index(start, offsetBy: 2)], radix: 16)!
        }
        let router = FrameRouter(state: LiveState())
        var reported = 0
        router.onReadableHeartRate = { reported += 1 }
        router.handle(frame: frame)
        XCTAssertEqual(reported, 1)
    }

    func testBatteryUsedIsUnknownWhileCharging() {
        var night = NightReach(alarmTs: alarm)
        XCTAssertNil(night.batteryUsed)
        night.batteryAtHold = 60; night.batteryAtEnd = 58
        XCTAssertEqual(night.batteryUsed, 2)
        night.batteryAtEnd = 70
        XCTAssertNil(night.batteryUsed)
    }

    private func recorder(on: Bool = true) -> NightReachRecorder {
        let defaults = UserDefaults(suiteName: "NightReachTests.\(UUID().uuidString)")!
        defaults.set(on, forKey: NightReachRecorder.enabledKey)
        let recorder = NightReachRecorder(defaults: defaults, file: nil)
        recorder.alarmTs = alarm
        return recorder
    }

    func testRecorderCountsMinutesAndTheHold() {
        let recorder = recorder()
        XCTAssertTrue(recorder.note(heartRate: false, battery: 90, now: at(3_700)))
        XCTAssertFalse(recorder.note(heartRate: true, battery: 90, now: at(3_690)))
        XCTAssertNil(recorder.nights[0].heldFrom)
        XCTAssertTrue(recorder.note(heartRate: true, battery: 90, now: at(3_590)))
        XCTAssertTrue(recorder.beginHold(now: at(3_590)))
        XCTAssertFalse(recorder.beginHold(now: at(3_580)))
        XCTAssertTrue(recorder.note(heartRate: true, battery: 80, now: at(3_500)))
        XCTAssertTrue(recorder.note(heartRate: true, battery: 78, now: at(30)))
        let night = recorder.nights[0]
        XCTAssertEqual(night.packets, [62, 60, 59, 1])
        XCTAssertEqual(night.heartRates, [62, 60, 59, 1])
        XCTAssertEqual(night.heldFrom, 60)
        XCTAssertEqual(night.batteryUsed, 2, "the reading from before the hold does not count")
        XCTAssertEqual(night.launches, 1)
        XCTAssertFalse(recorder.note(heartRate: true, battery: 78, now: at(-5)))
        XCTAssertFalse(recorder.wantsHeartRate(now: at(-5)))
        XCTAssertTrue(recorder.holding, "remembered until the stream was really let go")
    }

    func testAnAlarmMovedBeforeItRangStartsANewNight() {
        let recorder = recorder()
        XCTAssertTrue(recorder.note(heartRate: true, battery: 90, now: at(600)))
        XCTAssertTrue(recorder.beginHold(now: at(600)))
        recorder.alarmTs = alarm + 300
        XCTAssertTrue(recorder.nights.isEmpty)
        XCTAssertTrue(recorder.note(heartRate: true, battery: 90, now: at(590)))
        XCTAssertTrue(recorder.beginHold(now: at(590)))
        XCTAssertEqual(recorder.nights.map(\.heldFrom), [15])
    }

    func testSwitchedOffCountsNothing() {
        let recorder = recorder(on: false)
        XCTAssertFalse(recorder.note(heartRate: true, battery: 80, now: at(100)))
        XCTAssertFalse(recorder.wantsHeartRate(now: at(100)))
        XCTAssertTrue(recorder.nights.isEmpty)
    }

    // The rule, with the cases of Android's SleepWindowWatcherTest.
    private func rise(_ bpm: [Double], window: Int = 0, reached: (Int) -> Bool = { _ in true }) -> Int? {
        LightSleepRule.firstRise(in: bpm.enumerated().map { (ts: $0.offset, bpm: $0.element) },
                                 windowStart: window, alarm: bpm.count, reached: reached)
    }

    func testRule() {
        let calm = [Double](repeating: 50, count: 40)
        XCTAssertEqual(rise(calm + [58, 60]), 40)
        XCTAssertNil(rise(calm + [54]), "a small wobble")
        XCTAssertNil(rise([50, 50, 80]), "too few readings")
        XCTAssertNil(rise(calm + [0, -1]), "no heart rate")
        XCTAssertEqual(rise([120] + [Double](repeating: 48, count: 40) + [55]), 41, "a spike is not the low")
        XCTAssertNil(rise([Double](repeating: 110, count: 40)), "awake throughout: no low")
        XCTAssertEqual(rise(calm + [58, 58, 58], window: 42), 42, "not before the window")
        XCTAssertEqual(rise(calm + [58, 58, 58], reached: { $0 < 40 || $0 == 42 }), 42, "only in a minute that was reached")
        XCTAssertNil(rise(calm + [58, 58, 58], reached: { $0 >= 40 }), "a low that never arrived is not known")
    }
}
