import XCTest
@testable import StrandAnalytics

/// #731: the epoch-drop diagnostic must report exactly what the epoch-aware fold drops, so a "Charge is
/// stuck" strap log explains itself. Pinned against `foldHistory`'s own behaviour, not just in isolation.
final class BaselineEpochDiagnosticTests: XCTestCase {

    /// 2026-07-19 00:00:00 UTC — the recalibration instant used throughout.
    private let epoch: Double = 1_784_419_200

    private let days = ["2026-07-16", "2026-07-17", "2026-07-18",   // before the epoch → dropped
                        "2026-07-19", "2026-07-20", "2026-07-21"]   // on/after → kept

    func testNoEpochDropsNothing() {
        let d = Baselines.epochDropDiagnostic(dayKeys: days, baselineEpoch: 0)
        XCTAssertEqual(d.dropped, 0)
        XCTAssertNil(d.epochDay, "no recalibration → no epoch day to report")
    }

    func testDropsOnlyNightsStrictlyBeforeTheEpoch() {
        let d = Baselines.epochDropDiagnostic(dayKeys: days, baselineEpoch: epoch)
        XCTAssertEqual(d.dropped, 3, "16/17/18 precede the epoch; the epoch day itself is KEPT")
        XCTAssertEqual(d.epochDay, "2026-07-19")
    }

    /// The diagnostic is only useful if it agrees with the fold it describes: dropped + used == total.
    func testAgreesWithFoldHistory() {
        let cfg = Baselines.metricCfg["hrv"]!
        let values: [Double?] = [40, 41, 42, 43, 44, 45]   // all in-range, so every KEPT night is valid
        let state = Baselines.foldHistory(values, dayKeys: days, cfg: cfg, baselineEpoch: epoch)
        let d = Baselines.epochDropDiagnostic(dayKeys: days, baselineEpoch: epoch)
        XCTAssertEqual(d.dropped + state.nValid, days.count,
                       "every night is either dropped by the epoch or counted by the fold")
        XCTAssertEqual(state.nValid, 3, "the reporter's exact signature: 6 nights on file, 3 usable")
    }

    /// The reporter's case (#731): plenty of valid history, but a recent recalibration leaves the
    /// baseline one night short of `minNightsSeed` — which read as "stuck" with no explanation.
    func testReproducesTheStuckAtThreeSignature() {
        let cfg = Baselines.metricCfg["hrv"]!
        // 15 nights of good HRV, recalibrated so only the last 3 survive.
        let allDays = (8...22).map { String(format: "2026-07-%02d", $0) }
        let values: [Double?] = Array(repeating: 45.0, count: allDays.count)
        let state = Baselines.foldHistory(values, dayKeys: allDays, cfg: cfg, baselineEpoch: 1_784_505_600) // 07-20
        let d = Baselines.epochDropDiagnostic(dayKeys: allDays, baselineEpoch: 1_784_505_600)
        XCTAssertEqual(d.dropped, 12)
        XCTAssertEqual(state.nValid, 3)
        XCTAssertFalse(state.usable, "3 < minNightsSeed(4) → Charge stays nil, exactly as reported")
    }

    /// The drop rule against the calendar it stands for: the night's UTC day, read by a `DateFormatter`, starts
    /// before the epoch. Every day of 2000 to 2100, a second either side of its start, and keys that name no day.
    func testNightPredatesAgreesWithTheCalendar() {
        let fmt = DateFormatter()
        fmt.calendar = Calendar(identifier: .gregorian)
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        fmt.dateFormat = "yyyy-MM-dd"
        var start = 946_684_800.0   // 2000-01-01 00:00 UTC
        while start < 4_133_980_800 {   // 2101-01-01
            let key = fmt.string(from: Date(timeIntervalSince1970: start))
            XCTAssertFalse(Baselines.nightPredates(key, epoch: start - 1), key)
            XCTAssertFalse(Baselines.nightPredates(key, epoch: start), key)
            XCTAssertTrue(Baselines.nightPredates(key, epoch: start + 1), key)
            start += 86_400
        }
        for key in ["", "bad", "2026-13-01", "2026-00-10", "2024-2-3", "2024-02-29"] {
            XCTAssertEqual(Baselines.nightPredates(key, epoch: 4_133_980_800), fmt.date(from: key) != nil, key)
        }
        // A `DateFormatter` reads these as 1 and 2 March. No writer makes such a key; like `isoEpochDay`'s other
        // readers, the cut takes it for no day.
        for key in ["2025-02-29", "2026-02-30"] {
            XCTAssertFalse(Baselines.nightPredates(key, epoch: 4_133_980_800), key)
        }
    }

    /// Fold, trace and diagnostic drop the same nights, a key that names no day included (it is kept).
    func testFoldTraceAndDiagnosticShareOneCut() {
        let keys = ["2024-02-28", "2024-02-29", "bad", "2024-03-01"]
        let values: [Double?] = [44, 53, 47, 49]
        let cfg = ChargeBaselines.hrvCfg
        for (epoch, dropped) in [(1_709_164_800.0, 1), (1_709_164_801, 2), (1_709_337_600, 3)] {
            let fold = Baselines.foldHistory(values, dayKeys: keys, cfg: cfg, baselineEpoch: epoch)
            let kept = values.enumerated().filter { !Baselines.nightPredates(keys[$0.offset], epoch: epoch) }
            XCTAssertEqual(fold, Baselines.foldHistory(kept.map(\.element), cfg: cfg))
            XCTAssertEqual(fold, Baselines.foldHistoryTrace(values, dayKeys: keys, cfg: cfg, metric: "hrv",
                                                            baselineEpoch: epoch).state)
            XCTAssertEqual(Baselines.epochDropDiagnostic(dayKeys: keys, baselineEpoch: epoch).dropped, dropped)
        }
    }

    /// `firstNightAfterRecalibration` is the fold's own cut written as a day key: every night the fold
    /// drops sorts below it, every night it keeps sorts at or above it.
    func testFirstNightAfterRecalibrationMatchesTheFoldsCut() {
        XCTAssertNil(Baselines.firstNightAfterRecalibration(epoch: 0))
        let keys = (1...9).map { String(format: "2026-10-%02d", $0) }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        fmt.dateFormat = "yyyy-MM-dd HH:mm"
        for stamp in ["2026-10-04 10:30", "2026-10-04 00:00", "2026-10-04 23:59"] {
            let epoch = fmt.date(from: stamp)!.timeIntervalSince1970
            let first = Baselines.firstNightAfterRecalibration(epoch: epoch)!
            let dropped = Baselines.epochDropDiagnostic(dayKeys: keys, baselineEpoch: epoch).dropped
            XCTAssertEqual(keys.filter { $0 < first }.count, dropped, stamp)
        }
        XCTAssertEqual(Baselines.firstNightAfterRecalibration(
            epoch: fmt.date(from: "2026-10-04 10:30")!.timeIntervalSince1970), "2026-10-05")
        XCTAssertEqual(Baselines.firstNightAfterRecalibration(
            epoch: fmt.date(from: "2026-10-04 00:00")!.timeIntervalSince1970), "2026-10-04")
    }
}
