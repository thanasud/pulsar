import XCTest
import StrandCore
import StrandAnalytics
import WhoopStore

/// `TodaySnapshot` is the one block every Today surface reads its rings from: the Forge Today page, the home screen
/// widget and the watch. These pin the rules it was lifted from (`Repository.resolveToday` / `widgetRows`,
/// `ChargeDisplay.resolve`, `DashboardRestScore`, `TodayView.freshRestScore`, `CarriedRecovery`), so moving them
/// into the core changed no figure.
final class TodaySnapshotTests: XCTestCase {

    private func row(_ day: String, sleep: Double? = nil, efficiency: Double? = nil, hrv: Double? = nil,
                     recovery: Double? = nil, strain: Double? = nil) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: sleep, efficiency: efficiency, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: nil, avgHrv: hrv, recovery: recovery, strain: strain,
                    exerciseCount: nil)
    }

    // MARK: - Today's row

    func testTodayRowIsTheLogicalDaysRowInTheDaytime() {
        let days = [row("2026-06-18", recovery: 60), row("2026-06-19", recovery: 70)]
        XCTAssertEqual(TodaySnapshot.resolveTodayRow(days: days, logicalKey: "2026-06-19", localKey: "2026-06-19")?.day,
                       "2026-06-19")
    }

    func testBeforeTheRolloverAScoredLocalNightWins() {
        let days = [row("2026-06-17", recovery: 60), row("2026-06-18", sleep: 420)]
        XCTAssertEqual(TodaySnapshot.resolveTodayRow(days: days, logicalKey: "2026-06-17", localKey: "2026-06-18")?.day,
                       "2026-06-18")
    }

    func testBeforeTheRolloverALocalRowWithoutANightDoesNotWin() {
        let days = [row("2026-06-17", recovery: 60), row("2026-06-18")]
        XCTAssertEqual(TodaySnapshot.resolveTodayRow(days: days, logicalKey: "2026-06-17", localKey: "2026-06-18")?.day,
                       "2026-06-17")
    }

    // MARK: - The day the widgets' series end on

    /// Until 04:00 the series end on the evening's day, unless the new day's night is already banked.
    func testTheAnchorDateIsTheDayTodayIsAbout() {
        let calendar = Calendar.current.gregorianForDayKeys
        func at(_ day: Int, _ hour: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 6, day: day, hour: hour))!
        }
        func anchor(_ days: [DailyMetric], _ now: Date) -> String {
            StoreReader.localDayKey(TodaySnapshot.anchorDate(days: days, now: now))
        }
        let evening = [row("2026-06-17", recovery: 60, strain: 12)]
        XCTAssertEqual(anchor(evening, at(17, 23)), "2026-06-17")
        XCTAssertEqual(anchor(evening, at(18, 1)), "2026-06-17", "the evening before is still today at 01:00")
        XCTAssertEqual(anchor(evening, at(18, 5)), "2026-06-18")
        XCTAssertEqual(anchor(evening + [row("2026-06-18")], at(18, 1)), "2026-06-17", "a row without a night is no new day")
        XCTAssertEqual(anchor(evening + [row("2026-06-18", sleep: 420)], at(18, 3)), "2026-06-18")
    }

    // MARK: - The rows off the app's pages

    func testAnUnscoredTodayCarriesTheLatestStrictlyPriorScoredRowForCharge() {
        let days = [row("2026-11-21", recovery: 55), row("2026-11-22", recovery: 61),
                    row("2026-11-23", strain: 4), row("2026-11-24", recovery: 99)]
        let rows = TodaySnapshot.resolveRows(days: days, logicalKey: "2026-11-23", localKey: "2026-11-23")
        XCTAssertEqual(rows.recoveryRow?.day, "2026-11-22")
        XCTAssertEqual(rows.metricRow?.day, "2026-11-23")
    }

    func testWithNoRowForTodayTheMetricRowFallsBackToTheCarriedRow() {
        let days = [row("2026-11-22", recovery: 61)]
        let rows = TodaySnapshot.resolveRows(days: days, logicalKey: "2026-11-23", localKey: "2026-11-23")
        XCTAssertEqual(rows.recoveryRow?.day, "2026-11-22")
        XCTAssertEqual(rows.metricRow?.day, "2026-11-22")
    }

    // MARK: - Charge

    func testAScoredTodayShowsItsOwnCharge() {
        let today = row("2026-06-19", recovery: 72)
        XCTAssertEqual(TodaySnapshot.resolveCharge(days: [today], displayDay: today, selectedDayKey: "2026-06-19",
                                            isToday: true), .scored(pct: 72))
    }

    func testAPastDayNeverCarriesNorCalibrates() {
        let past = row("2026-06-17")
        let days = [row("2026-06-16", recovery: 50), past]
        XCTAssertEqual(TodaySnapshot.resolveCharge(days: days, displayDay: past, selectedDayKey: "2026-06-17",
                                            isToday: false), .noData)
    }

    func testABrandNewWearerIsCalibratingFromZeroNights() {
        XCTAssertEqual(TodaySnapshot.resolveCharge(days: [], displayDay: nil, selectedDayKey: "2026-06-19", isToday: true),
                       .calibrating(nights: 0))
    }

    /// What the widgets say in the first nights: the nights still missing, never "0 more nights".
    func testTheNightsLeftUntilTheFirstCharge() {
        XCTAssertEqual(TodaySnapshot.Charge.calibrating(nights: 0).nightsLeft, Baselines.minNightsSeed)
        XCTAssertEqual(TodaySnapshot.Charge.calibrating(nights: 2).nightsLeft, Baselines.minNightsSeed - 2)
        XCTAssertEqual(TodaySnapshot.Charge.calibrating(nights: Baselines.minNightsSeed).nightsLeft, 1)
        XCTAssertNil(TodaySnapshot.Charge.scored(pct: 60).nightsLeft)
        XCTAssertNil(TodaySnapshot.Charge.noData.nightsLeft)
    }

    func testCarryIsAnchoredOnTodaysOwnRowKey() {
        // Seven nights with HRV so the baseline is past its seed gate and a missing Charge is a carry.
        var days = (10...16).map { row("2026-06-\($0)", hrv: 60, recovery: 50 + Double($0)) }
        let today = row("2026-06-17", sleep: 400, hrv: 58)
        days.append(today)
        let charge = TodaySnapshot.resolveCharge(days: days, displayDay: today, selectedDayKey: "2026-06-17", isToday: true)
        XCTAssertEqual(charge, .carried(pct: 66, day: "2026-06-16", anchorDay: "2026-06-17"))
        XCTAssertEqual(charge.pct, 66)
    }

    // MARK: - Carry rules

    func testCarryStalenessIsTwoDays() {
        XCTAssertFalse(TodayCarry.isStale(priorDayKey: "2026-06-17", todayKey: "2026-06-19"))
        XCTAssertTrue(TodayCarry.isStale(priorDayKey: "2026-06-16", todayKey: "2026-06-19"))
        XCTAssertFalse(TodayCarry.isStale(priorDayKey: "garbage", todayKey: "2026-06-19"))
    }

    func testLastScoredNeverPicksTodayOrAFutureRow() {
        let days = [row("2026-06-17", recovery: 50), row("2026-06-19", recovery: 70), row("2026-06-20", recovery: 80)]
        XCTAssertEqual(TodayCarry.lastScored(days: days, selectedDayKey: "2026-06-19", isToday: true,
                                             todayScored: false, isCalibrating: false)?.day, "2026-06-17")
        XCTAssertNil(TodayCarry.lastScored(days: days, selectedDayKey: "2026-06-19", isToday: true,
                                           todayScored: false, isCalibrating: true))
    }

    // MARK: - Rest

    func testAnImportedRestWinsOverEverything() {
        let rest = TodaySnapshot.resolveRest(todayKey: "2026-06-19", displayDay: nil, days: [], importedPct: 88,
                                      restTraits: .empty, series: [(day: "2026-06-19", value: 40)])
        XCTAssertEqual(rest, 88)
    }

    func testTheSeriesCarriesLastNightsRestWhileItIsFresh() {
        let series = [(day: "2026-06-18", value: 77.0)]
        XCTAssertEqual(TodaySnapshot.resolveRest(todayKey: "2026-06-19", displayDay: nil, days: [], importedPct: nil,
                                          restTraits: .empty, series: series), 77)
        XCTAssertNil(TodaySnapshot.resolveRest(todayKey: "2026-06-25", displayDay: nil, days: [], importedPct: nil,
                                        restTraits: .empty, series: series))
    }

    func testTheSeriesValueOfTodaysOwnRowWins() {
        let today = row("2026-06-19")
        let series = [(day: "2026-06-19", value: 81.0), (day: "2026-06-18", value: 50.0)]
        XCTAssertEqual(TodaySnapshot.resolveRest(todayKey: "2026-06-19", displayDay: today, days: [], importedPct: nil,
                                          restTraits: .empty, series: series), 81)
        XCTAssertEqual(TodaySnapshot.freshRest(todayValue: nil, lastDay: "2026-06-18", lastValue: 50,
                                               isTodaySelected: false, todayKey: "2026-06-19"), nil,
                       "only today carries")
    }

    func testAScoredNightIsRebuiltFromItsRowAndStoredTraits() throws {
        let night = row("2026-06-19", sleep: 450, efficiency: 0.9)
        let expected = try XCTUnwrap(AnalyticsEngine.Rest.composite(daily: night,
                                                                    inputs: RestTraitLookup.empty.inputs(forDay: night.day)))
        XCTAssertEqual(TodaySnapshot.restValue(day: night.day, days: [night], importedPct: nil, restTraits: .empty),
                       expected)
    }

    func testSameWakeDateKeepsItsScoreWhenSeriesDisagrees() throws {
        let night = row("2026-12-24", sleep: 405, efficiency: 0.9)
        let live = try XCTUnwrap(TodaySnapshot.restValue(day: night.day, days: [night],
                                                       importedPct: nil, restTraits: .empty))
        for key in [night.day, "2026-12-25"] {
            let snapshot = TodaySnapshot(days: [night], logicalKey: key, localKey: key, importedRest: nil,
                                         restTraits: .empty, restSeries: [(night.day, live + 2)], dayKey: night.day)
            XCTAssertEqual(snapshot.restDay, night.day)
            XCTAssertEqual(snapshot.rest, live)
        }
    }

    // MARK: - The snapshot

    func testTheSnapshotCombinesTheRules() {
        let days = [row("2026-06-18", recovery: 64, strain: 9), row("2026-06-19", sleep: 420, efficiency: 0.9,
                                                                      strain: 3)]
        let snap = TodaySnapshot(days: days, logicalKey: "2026-06-19", localKey: "2026-06-19", importedRest: nil,
                                 restTraits: .empty, restSeries: [])
        XCTAssertEqual(snap.todayRow?.day, "2026-06-19")
        XCTAssertEqual(snap.recoveryRow?.day, "2026-06-18")
        XCTAssertEqual(snap.metricRow?.day, "2026-06-19")
        XCTAssertEqual(snap.charge, TodaySnapshot.resolveCharge(days: days, displayDay: snap.todayRow,
                                                         selectedDayKey: "2026-06-19", isToday: true))
        XCTAssertEqual(snap.rest, TodaySnapshot.restValue(day: "2026-06-19", days: days, importedPct: nil,
                                                          restTraits: .empty))
        XCTAssertEqual(snap.storedEffort, 3)
        XCTAssertEqual(snap.effort(live: 5), 5, "the live figure raises the ring")
        XCTAssertEqual(snap.effort(live: 1), 3, "and never pulls it under the stored row")
        XCTAssertEqual(snap.effort(live: nil), 3)
    }

    func testBeforeTheRolloverTheLocalRowLendsNoStoredEffort() {
        let days = [row("2026-06-17", recovery: 60, strain: 12), row("2026-06-18", sleep: 420, strain: 2)]
        let snap = TodaySnapshot(days: days, logicalKey: "2026-06-17", localKey: "2026-06-18", importedRest: nil,
                                 restTraits: .empty, restSeries: [])
        XCTAssertEqual(snap.todayRow?.day, "2026-06-18")
        XCTAssertNil(snap.storedEffort)
        XCTAssertEqual(snap.effort(live: 7), 7)
    }

    // MARK: - Recalibration floor (Android #94, now both platforms)

    func testTheFloorIsTheFirstNightAfterTheLaterEpoch() {
        XCTAssertNil(TodaySnapshot.recalibrationFloor(hrvEpoch: 0, recoveryEpoch: 0))
        // 2026-12-06 14:00 UTC: the next UTC day.
        XCTAssertEqual(TodaySnapshot.recalibrationFloor(hrvEpoch: 0, recoveryEpoch: 1_796_565_600), "2026-12-07")
        // 2026-12-06 00:00 UTC: its own day.
        XCTAssertEqual(TodaySnapshot.recalibrationFloor(hrvEpoch: 1_796_515_200, recoveryEpoch: 0), "2026-12-06")
        XCTAssertEqual(TodaySnapshot.recalibrationFloor(hrvEpoch: 1_796_515_200, recoveryEpoch: 1_796_565_600),
                       "2026-12-07")
    }

    /// Seven scored nights with HRV, so the HRV baseline is past its seed, and an unscored today.
    private func carryDays() -> (days: [DailyMetric], today: DailyMetric) {
        var days = (10...16).map { row("2026-06-\($0)", hrv: 60, recovery: 50 + Double($0)) }
        let today = row("2026-06-17", sleep: 400, hrv: 58)
        days.append(today)
        return (days, today)
    }

    func testAChargeScoredBeforeARecalibrationIsNeverCarried() {
        let (days, today) = carryDays()
        // Recalibrated 2026-06-16 12:00 UTC: the first night that counts is 06-17, which is today's own.
        let floor = TodaySnapshot.recalibrationFloor(hrvEpoch: 0, recoveryEpoch: 1_781_611_200)
        XCTAssertEqual(floor, "2026-06-17")
        XCTAssertEqual(TodaySnapshot.resolveCharge(days: days, displayDay: today, selectedDayKey: "2026-06-17",
                                                   isToday: true, hrvEpoch: 0, carryFloor: floor), .noData)
        // Recalibrated 2026-06-15 12:00 UTC: 06-16 still counts and is carried.
        let earlier = TodaySnapshot.recalibrationFloor(hrvEpoch: 0, recoveryEpoch: 1_781_524_800)
        XCTAssertEqual(TodaySnapshot.resolveCharge(days: days, displayDay: today, selectedDayKey: "2026-06-17",
                                                   isToday: true, hrvEpoch: 0, carryFloor: earlier),
                       .carried(pct: 66, day: "2026-06-16", anchorDay: "2026-06-17"))
    }

    func testTheSnapshotAppliesTheFloorFromItsEpochs() {
        let (days, _) = carryDays()
        let snap = TodaySnapshot(days: days, logicalKey: "2026-06-17", localKey: "2026-06-17", importedRest: nil,
                                 restTraits: .empty, restSeries: [], hrvEpoch: 0, recoveryEpoch: 1_781_611_200)
        XCTAssertEqual(snap.charge, .noData)
        let open = TodaySnapshot(days: days, logicalKey: "2026-06-17", localKey: "2026-06-17", importedRest: nil,
                                 restTraits: .empty, restSeries: [], hrvEpoch: 0, recoveryEpoch: 0)
        XCTAssertEqual(open.charge.pct, 66)
    }

    func testTheCarriedRowIsTheNightTheRingShows() {
        let (days, _) = carryDays()
        let snap = TodaySnapshot(days: days, logicalKey: "2026-06-17", localKey: "2026-06-17", importedRest: nil,
                                 restTraits: .empty, restSeries: [], hrvEpoch: 0, recoveryEpoch: 0)
        XCTAssertEqual(snap.carriedRow(in: days)?.day, "2026-06-16")
        let scored = TodaySnapshot(days: [row("2026-06-17", recovery: 70)], logicalKey: "2026-06-17",
                                   localKey: "2026-06-17", importedRest: nil, restTraits: .empty, restSeries: [],
                                   hrvEpoch: 0, recoveryEpoch: 0)
        XCTAssertNil(scored.carriedRow(in: days), "a scored day carries no row")
    }

    func testACarriedChargeSaysWhetherItsNightIsStale() {
        XCTAssertEqual(TodaySnapshot.Charge.carried(pct: 60, day: "2026-06-17", anchorDay: "2026-06-19").carriedIsStale,
                       false)
        XCTAssertEqual(TodaySnapshot.Charge.carried(pct: 60, day: "2026-06-16", anchorDay: "2026-06-19").carriedIsStale,
                       true)
        XCTAssertNil(TodaySnapshot.Charge.scored(pct: 60).carriedIsStale)
    }

    // MARK: - A navigated past day (Android's Today pages back through days)

    func testAPastDayShowsOnlyItsOwnFigures() {
        let days = [row("2026-06-16", recovery: 50, strain: 9), row("2026-06-17", sleep: 420, efficiency: 0.9, strain: 4)]
        let snap = TodaySnapshot(days: days, logicalKey: "2026-06-19", localKey: "2026-06-19", importedRest: nil,
                                 restTraits: .empty, restSeries: [(day: "2026-06-18", value: 90)],
                                 dayKey: "2026-06-17")
        XCTAssertFalse(snap.isToday)
        XCTAssertEqual(snap.dayKey, "2026-06-17")
        XCTAssertEqual(snap.todayRow?.day, "2026-06-17")
        XCTAssertEqual(snap.charge, .noData, "a past day never carries nor calibrates")
        XCTAssertEqual(snap.rest, TodaySnapshot.restValue(day: "2026-06-17", days: days, importedPct: nil,
                                                          restTraits: .empty))
        XCTAssertEqual(snap.storedEffort, 4, "a past day's Effort is its stored row")
        XCTAssertEqual(snap.effort(live: nil), 4)
    }

    func testAPastDayWithoutARowReadsOnlyItsOwnSeriesPoint() {
        let series = [(day: "2026-06-15", value: 70.0), (day: "2026-06-18", value: 90.0)]
        let own = TodaySnapshot(days: [], logicalKey: "2026-06-19", localKey: "2026-06-19", importedRest: nil,
                                restTraits: .empty, restSeries: series, dayKey: "2026-06-15")
        XCTAssertEqual(own.rest, 70)
        let none = TodaySnapshot(days: [], logicalKey: "2026-06-19", localKey: "2026-06-19", importedRest: nil,
                                 restTraits: .empty, restSeries: series, dayKey: "2026-06-16")
        XCTAssertNil(none.rest)
        XCTAssertNil(none.todayRow)
        XCTAssertNil(none.recoveryRow)
    }

    func testTodaysKeyAsDayKeyIsToday() {
        let days = [row("2026-06-19", recovery: 70, strain: 5)]
        let snap = TodaySnapshot(days: days, logicalKey: "2026-06-19", localKey: "2026-06-19", importedRest: nil,
                                 restTraits: .empty, restSeries: [], dayKey: "2026-06-19")
        XCTAssertTrue(snap.isToday)
        XCTAssertEqual(snap.charge, .scored(pct: 70))
    }
}
