import XCTest
import WhoopStore
import StrandAnalytics
@testable import Strand

/// Pins T3.2 of Etappe T: `get_sleep_detail`'s description already promised "bed/wake times" —
/// `sleepDetailTool` never delivered them. `AICoachEngine.formatSleepDetail` is the pure core (no
/// `repo`/store reads) that was extracted so this is testable without a database, mirroring the
/// codebase's "pure core, thin I/O shell" convention (`SleepPhantomNightFallbackTests` does the same
/// for `SleepView.stubDaySession`).
final class CoachSleepDetailFormatTests: XCTestCase {

    private func day(_ dayStr: String) -> DailyMetric {
        DailyMetric(day: dayStr, totalSleepMin: 420, efficiency: 0.9, deepMin: 80, remMin: 90,
                    lightMin: 250, disturbances: 2, restingHr: 50, avgHrv: 60, recovery: 70,
                    strain: 10, exerciseCount: nil)
    }

    func testEmptyDaysMeansNoSleepDataRecordedYet() {
        let text = AICoachEngine.formatSleepDetail(recentDays: [], sessions: [], habitualMidsleepSec: nil)
        XCTAssertEqual(text, "No sleep data recorded yet.")
    }

    /// A session whose wake-day matches a `DailyMetric`'s day shows real clock times.
    func testMatchingSessionShowsBedAndWakeTimes() {
        let endTs = 1_780_000_000
        let startTs = endTs - 8 * 3_600
        let offsetSec = TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(endTs)))
        let dayStr = AnalyticsEngine.dayString(endTs, offsetSec: offsetSec)
        let session = CachedSleepSession(startTs: startTs, endTs: endTs, efficiency: 0.9, restingHr: 50,
                                         avgHrv: 60, stagesJSON: nil)

        let text = AICoachEngine.formatSleepDetail(recentDays: [day(dayStr)], sessions: [session],
                                                    habitualMidsleepSec: nil)
        XCTAssertTrue(text.contains("→"), "expected a bed→wake clock range, got:\n\(text)")
        XCTAssertFalse(text.contains("bed/wake —"))
    }

    /// A day with no matching session (no stored block for that wake-day) degrades honestly instead of
    /// showing a fabricated or stale time.
    func testDayWithoutAMatchingSessionShowsAPlaceholder() {
        let text = AICoachEngine.formatSleepDetail(recentDays: [day("2026-01-01")], sessions: [],
                                                    habitualMidsleepSec: nil)
        XCTAssertTrue(text.contains("bed/wake —"))
    }

    /// A large shift (≥20 min) from the learned habitual midsleep is called out, with the correct
    /// direction (earlier/later).
    func testLargeShiftFromHabitualMidsleepIsCalledOutWithDirection() {
        let endTs = 1_780_000_000
        let startTs = endTs - 8 * 3_600
        let offsetSec = TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(endTs)))
        let dayStr = AnalyticsEngine.dayString(endTs, offsetSec: offsetSec)
        let session = CachedSleepSession(startTs: startTs, endTs: endTs, efficiency: nil, restingHr: nil,
                                         avgHrv: nil, stagesJSON: nil)
        let mid = (startTs + endTs) / 2
        let localMid = (((mid + offsetSec) % 86_400) + 86_400) % 86_400
        // Habitual midsleep 30 min LATER than tonight's → tonight reads "earlier".
        let habitual = (localMid + 1_800) % 86_400

        let text = AICoachEngine.formatSleepDetail(recentDays: [day(dayStr)], sessions: [session],
                                                    habitualMidsleepSec: habitual)
        XCTAssertTrue(text.contains("~30 min earlier than the user's usual, learned midsleep"),
                     "got:\n\(text)")
    }

    /// A shift under the 20-minute threshold is noise, not signal — no line, so the coach doesn't
    /// nag over an ordinary night-to-night wobble.
    func testSmallShiftFromHabitualMidsleepStaysSilent() {
        let endTs = 1_780_000_000
        let startTs = endTs - 8 * 3_600
        let offsetSec = TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(endTs)))
        let dayStr = AnalyticsEngine.dayString(endTs, offsetSec: offsetSec)
        let session = CachedSleepSession(startTs: startTs, endTs: endTs, efficiency: nil, restingHr: nil,
                                         avgHrv: nil, stagesJSON: nil)
        let mid = (startTs + endTs) / 2
        let localMid = (((mid + offsetSec) % 86_400) + 86_400) % 86_400
        let habitual = (localMid + 300) % 86_400   // 5 min later

        let text = AICoachEngine.formatSleepDetail(recentDays: [day(dayStr)], sessions: [session],
                                                    habitualMidsleepSec: habitual)
        XCTAssertFalse(text.contains("usual, learned midsleep"))
    }

    /// No learned habitual value yet (cold-start) → no comparison line, never a fabricated one.
    func testNoHabitualValueMeansNoComparisonLine() {
        let text = AICoachEngine.formatSleepDetail(recentDays: [day("2026-01-01")], sessions: [],
                                                    habitualMidsleepSec: nil)
        XCTAssertFalse(text.contains("usual, learned midsleep"))
    }

    func testNightPlusNapUnderOneDayPrintsNightTimesNotNap() {
        let utc = TimeZone(identifier: "UTC")!
        let midnight = 1_793_318_400 // 2026-10-30 00:00 UTC
        let night = CachedSleepSession(startTs: midnight - 3_600, endTs: midnight + 7 * 3_600,
                                       efficiency: 0.9, restingHr: 50, avgHrv: 60, stagesJSON: nil)
        let nap = CachedSleepSession(startTs: midnight + 14 * 3_600, endTs: midnight + 14 * 3_600 + 1_800,
                                     efficiency: 0.9, restingHr: 55, avgHrv: 50, stagesJSON: nil)

        let text = AICoachEngine.formatSleepDetail(recentDays: [day("2026-10-30")],
                                                   sessions: [night, nap],
                                                   habitualMidsleepSec: 3 * 3_600,
                                                   timeZone: utc)
        XCTAssertTrue(text.contains("23:00→07:00"), "expected main night bed/wake, got:\n\(text)")
        XCTAssertFalse(text.contains("14:00→14:30"), "nap must not overwrite main night, got:\n\(text)")
        XCTAssertFalse(text.contains("usual, learned midsleep"),
                       "midsleep comparison must use main night (03:00), not nap, got:\n\(text)")
    }

    func testTwoBlockNightWithGapCountsGapAsAwakeAndMergesStagesInUTC() throws {
        let utc = TimeZone(identifier: "UTC")!
        let midnight = 1_793_318_400 // 2026-10-30 00:00 UTC

        func segJSON(_ segs: [(Int, Int, String)]) throws -> String {
            let arr: [[String: Any]] = segs.map { ["start": $0.0, "end": $0.1, "stage": $0.2] }
            let data = try JSONSerialization.data(withJSONObject: arr)
            return String(decoding: data, as: UTF8.self)
        }

        // Older day also has segments — only the newest day should get a timeline.
        let older = CachedSleepSession(
            startTs: midnight - 86_400 - 3_600,
            endTs: midnight - 86_400 + 6 * 3_600,
            efficiency: 0.9, restingHr: 50, avgHrv: 60,
            stagesJSON: try segJSON([(midnight - 86_400 - 3_600, midnight - 86_400 + 6 * 3_600, "light")])
        )

        // Newest night: 23:41-02:00 (11m wake, 39m light, 89m deep) + 6m gap + 02:06-03:00 (4m+20m light, 30m rem).
        let t0 = midnight - 19 * 60 // 23:41
        let t1 = midnight - 8 * 60  // 23:52
        let t2 = midnight + 31 * 60 // 00:31
        let t3 = midnight + 120 * 60 // 02:00
        let t4 = midnight + 126 * 60 // 02:06
        let t5 = midnight + 130 * 60 // 02:10
        let t6 = midnight + 150 * 60 // 02:30
        let t7 = midnight + 180 * 60 // 03:00

        let block1 = CachedSleepSession(
            startTs: t0, endTs: t3, efficiency: 0.9, restingHr: 50, avgHrv: 60,
            stagesJSON: try segJSON([(t0, t1, "wake"), (t1, t2, "light"), (t2, t3, "deep")])
        )
        let block2 = CachedSleepSession(
            startTs: t4, endTs: t7, efficiency: 0.9, restingHr: 50, avgHrv: 60,
            stagesJSON: try segJSON([(t4, t5, "light"), (t5, t6, "light"), (t6, t7, "rem")])
        )

        let text = AICoachEngine.formatSleepDetail(recentDays: [day("2026-10-29"), day("2026-10-30")],
                                                   sessions: [older, block1, block2],
                                                   habitualMidsleepSec: nil,
                                                   timeZone: utc)
        let expectedTimeline = "    awake 17m; stages: 23:41-23:52 awake, 23:52-00:31 light, "
            + "00:31-02:00 deep, 02:00-02:06 awake, 02:06-02:30 light, 02:30-03:00 rem"
        XCTAssertTrue(text.contains(expectedTimeline), "got:\n\(text)")
        let stageLines = text.components(separatedBy: "\n").filter { $0.contains("stages:") }
        XCTAssertEqual(stageLines.count, 1, "only newest day should include stages timeline, got:\n\(text)")
    }

    func testPreOnsetStubIsDroppedFromTimelineAndBedtime() throws {
        let utc = TimeZone(identifier: "UTC")!
        let midnight = 1_793_318_400 // 2026-10-30 00:00 UTC
        let stubStart = midnight - 120 * 60 // 22:00
        let stubEnd = midnight - 90 * 60    // 22:30 (30m sleepless lead, < 60m gap so it bridges)
        let mainStart = midnight - 60 * 60  // 23:00
        let mainEnd = midnight + 6 * 3_600  // 06:00

        let stubJSON = String(decoding: try JSONSerialization.data(withJSONObject: [
            ["start": stubStart, "end": stubEnd, "stage": "wake"]
        ]), as: UTF8.self)
        let mainJSON = String(decoding: try JSONSerialization.data(withJSONObject: [
            ["start": mainStart, "end": mainEnd, "stage": "light"]
        ]), as: UTF8.self)

        let stub = CachedSleepSession(startTs: stubStart, endTs: stubEnd, efficiency: nil,
                                      restingHr: nil, avgHrv: nil, stagesJSON: stubJSON)
        let main = CachedSleepSession(startTs: mainStart, endTs: mainEnd, efficiency: 0.9,
                                      restingHr: 50, avgHrv: 60, stagesJSON: mainJSON)

        let text = AICoachEngine.formatSleepDetail(recentDays: [day("2026-10-30")],
                                                   sessions: [stub, main],
                                                   habitualMidsleepSec: nil,
                                                   timeZone: utc)
        XCTAssertTrue(text.contains("23:00→06:00"), "got:\n\(text)")
        XCTAssertTrue(text.contains("    awake 0m; stages: 23:00-06:00 light"), "got:\n\(text)")
        XCTAssertFalse(text.contains("22:00"), "pre-onset stub must be dropped, got:\n\(text)")
    }

    func testImportedMinutesDictPrintsAwakeWithoutTimeline() {
        let utc = TimeZone(identifier: "UTC")!
        let midnight = 1_793_318_400
        let night = CachedSleepSession(startTs: midnight - 3_600, endTs: midnight + 7 * 3_600,
                                       efficiency: 0.9, restingHr: 50, avgHrv: 60,
                                       stagesJSON: #"{"light": 200, "deep": 60, "rem": 80, "awake": 17}"#)

        let text = AICoachEngine.formatSleepDetail(recentDays: [day("2026-10-30")],
                                                   sessions: [night],
                                                   habitualMidsleepSec: nil,
                                                   timeZone: utc)
        XCTAssertTrue(text.contains("    awake 17m"), "got:\n\(text)")
        XCTAssertFalse(text.contains("stages:"), "minutes dict must not emit a stages timeline, got:\n\(text)")
    }

    func testEfficiencyFractionAndPercentageBothFormatAsPercentage() {
        func dayWithEfficiency(_ eff: Double?) -> DailyMetric {
            DailyMetric(day: "2026-10-30", totalSleepMin: 420, efficiency: eff, deepMin: 80, remMin: 90,
                        lightMin: 250, disturbances: 2, restingHr: 50, avgHrv: 60, recovery: 70,
                        strain: 10, exerciseCount: nil)
        }
        let fractionText = AICoachEngine.formatSleepDetail(recentDays: [dayWithEfficiency(0.96)],
                                                           sessions: [], habitualMidsleepSec: nil)
        XCTAssertTrue(fractionText.contains("eff 96%"), "got:\n\(fractionText)")

        let percentText = AICoachEngine.formatSleepDetail(recentDays: [dayWithEfficiency(96)],
                                                          sessions: [], habitualMidsleepSec: nil)
        XCTAssertTrue(percentText.contains("eff 96%"), "got:\n\(percentText)")
    }
}
