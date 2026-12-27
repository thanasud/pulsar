import XCTest
@testable import StrandCore
import StrandAnalytics
import WhoopStore

/// The resolvers Forge round 2026-12-17 (package A) added to Today: which night Rest belongs to, the one Effort target,
/// the empty-ring reason after the first week, the advice's basis, the new state-line states and the illness hint's
/// moved signals.
final class TodayForgeRoundTests: XCTestCase {

    private func row(_ day: String, sleep: Double? = nil, efficiency: Double? = nil, rhr: Int? = nil, hrv: Double? = nil,
                     recovery: Double? = nil, strain: Double? = nil) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: sleep, efficiency: efficiency, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: rhr, avgHrv: hrv, recovery: recovery, strain: strain,
                    exerciseCount: nil)
    }

    private func snapshot(_ days: [DailyMetric], today: String, series: [(day: String, value: Double)] = [])
        -> TodaySnapshot {
        TodaySnapshot(days: days, logicalKey: today, localKey: today, importedRest: nil, restTraits: .empty,
                      restSeries: series, hrvEpoch: 0, recoveryEpoch: 0)
    }

    /// Seven scored nights with HRV, so the baseline is past its seed, and an unscored today with its HRV.
    private func carryDays() -> [DailyMetric] {
        (10...16).map { row("2026-06-\($0)", hrv: 60, recovery: 50 + Double($0)) } + [row("2026-06-17", hrv: 58)]
    }

    // MARK: - Rest's night (item 1)

    func testACarriedRestNamesItsNight() {
        let snap = snapshot(carryDays(), today: "2026-06-17", series: [(day: "2026-06-16", value: 74)])
        XCTAssertEqual(snap.rest, 74)
        XCTAssertEqual(snap.restDay, "2026-06-16")
        XCTAssertEqual(snap.restCarriedDay, "2026-06-16")
    }

    func testTodaysOwnRestIsNotCarried() {
        let snap = snapshot(carryDays(), today: "2026-06-17",
                            series: [(day: "2026-06-16", value: 74), (day: "2026-06-17", value: 81)])
        XCTAssertEqual(snap.rest, 81)
        XCTAssertEqual(snap.restDay, "2026-06-17")
        XCTAssertNil(snap.restCarriedDay)
    }

    func testResolveRestNightKeepsResolveRestsValue() {
        let series = [(day: "2026-06-18", value: 77.0)]
        let night = TodaySnapshot.resolveRestNight(todayKey: "2026-06-19", displayDay: nil, days: [], importedPct: nil,
                                                   restTraits: .empty, series: series)
        XCTAssertEqual(night.value, TodaySnapshot.resolveRest(todayKey: "2026-06-19", displayDay: nil, days: [],
                                                              importedPct: nil, restTraits: .empty, series: series))
        XCTAssertEqual(night.day, "2026-06-18")
        let stale = TodaySnapshot.resolveRestNight(todayKey: "2026-06-25", displayDay: nil, days: [], importedPct: nil,
                                                   restTraits: .empty, series: series)
        XCTAssertNil(stale.value)
        XCTAssertNil(stale.day)
    }

    // MARK: - One Effort target (item 3)

    func testTheTargetComesFromTheAdviceFirstThenFromCharge() {
        let advice = 20.0...40.0
        XCTAssertEqual(TodaySnapshot.effortTarget(advice: advice, charge: .scored(pct: 80)), advice)
        XCTAssertEqual(TodaySnapshot.effortTarget(advice: nil, charge: .scored(pct: 80)),
                       EffortTargetBand.stored(14...18))
    }

    func testACarriedOrMissingChargeSetsNoTarget() {
        XCTAssertNil(TodaySnapshot.effortTarget(advice: 20...40,
                                                charge: .carried(pct: 80, day: "2026-06-16", anchorDay: "2026-06-17")))
        XCTAssertNil(TodaySnapshot.effortTarget(advice: nil, charge: .calibrating(nights: 2)))
        XCTAssertNil(TodaySnapshot.effortTarget(advice: nil, charge: .noData))
        XCTAssertNil(TodaySnapshot.effortTarget(advice: 20...40, ownCharge: nil))
        XCTAssertEqual(TodaySnapshot.effortTarget(advice: nil, ownCharge: 50), EffortTargetBand.stored(10...14))
    }

    // MARK: - Empty rings after the first week (item 2)

    func testRecalibratingNamesTheCount() {
        let snap = snapshot([row("2026-06-16", sleep: 400)], today: "2026-06-17")
        guard case .calibrating(let n) = snap.charge else { return XCTFail("expected calibrating, got \(snap.charge)") }
        XCTAssertEqual(snap.emptyRings(firstWeekShown: false), .recalibrating(nights: n, of: Baselines.minNightsSeed))
        XCTAssertNil(snap.emptyRings(firstWeekShown: true), "the first-week line speaks then")
    }

    func testNoHistorySaysNothing() {
        XCTAssertNil(snapshot([], today: "2026-06-17").emptyRings(firstWeekShown: false))
    }

    func testACarriedChargeWithoutRestIsANightMissing() {
        let snap = snapshot(carryDays(), today: "2026-06-17")
        XCTAssertNil(snap.rest)
        XCTAssertNil(snap.emptyRings(firstWeekShown: false), "today's night is on record, waiting to be scored")
        let days = Array(carryDays().dropLast())
        let missing = snapshot(days, today: "2026-06-17")
        XCTAssertEqual(missing.emptyRings(firstWeekShown: false), .nightsMissing(lastNight: "2026-06-16"))
    }

    // MARK: - The advice's basis (item 9)

    func testBasisCountsMeasuredNightsInTheWindow() {
        var days = (1...9).map { row("2026-05-0\($0)", hrv: 50) }
        days += (10...17).map { row("2026-06-\($0)", hrv: 55) }
        XCTAssertEqual(TodaySnapshot.basisNights(days: days, through: "2026-06-17"), 8)
        let snap = snapshot(carryDays(), today: "2026-06-17")
        XCTAssertEqual(snap.basisNights, 8)
        XCTAssertEqual(snap.adviceLastNight, .carried(day: "2026-06-16", anchorDay: "2026-06-17"))
    }

    // MARK: - The state line (items 1, 2, 11)

    func testPauseComesAfterTheStrapAndBeforeTheReturn() {
        let now = 1_766_000_000
        var i = TodayStateLine.Inputs(openLog: .init(lastDay: "2026-12-10"), nightsWhileAway: 2,
                                      pausedUntil: now + 86_400)
        XCTAssertEqual(TodayStateLine.resolve(i, nowTs: now, today: "2026-12-17"), .paused(until: now + 86_400))
        i.pausedUntil = now - 1
        XCTAssertEqual(TodayStateLine.resolve(i, nowTs: now, today: "2026-12-17"), .welcomeBack(nights: 2, awayDays: 7))
    }

    func testEmptyRingsLeadTheCarriesAndRestFollowsCharge() {
        let now = 1_766_000_000
        var i = TodayStateLine.Inputs(carriedDay: "2026-12-16", carriedAnchorDay: "2026-12-17",
                                      ringsEmpty: .nightsMissing(lastNight: "2026-12-14"), restCarriedDay: "2026-12-16")
        XCTAssertEqual(TodayStateLine.resolve(i, nowTs: now, today: "2026-12-17"),
                       .ringsEmpty(.nightsMissing(lastNight: "2026-12-14")))
        i.ringsEmpty = nil
        XCTAssertEqual(TodayStateLine.resolve(i, nowTs: now, today: "2026-12-17"),
                       .carried(day: "2026-12-16", anchorDay: "2026-12-17"))
        i.carriedDay = nil
        XCTAssertEqual(TodayStateLine.resolve(i, nowTs: now, today: "2026-12-17"),
                       .restCarried(day: "2026-12-16", anchorDay: "2026-12-17"))
    }

    // MARK: - One strap reading (item 4)

    func testTheLinesSilenceReadsTheSameReadingAsTheCard() {
        let now = 1_766_000_000
        let facts = StrapLinkFacts(hasStrap: true, connected: false, connectedSince: nil, handshakeOff: false,
                                   pairingRefused: false)
        let quiet = TodayStateLine.StrapReading(warning: nil, lastContactTs: now - 4 * 3_600, nowTs: now)
        XCTAssertEqual(quiet.silentSince(facts), now - 4 * 3_600)
        let warned = TodayStateLine.StrapReading(
            warning: StrapSyncWarning(kind: .outOfRange, cause: .unknown, since: nil, urgent: false),
            lastContactTs: now - 8 * 3_600, nowTs: now)
        XCTAssertNil(warned.silentSince(facts), "the card says it")
    }

    // MARK: - The illness hint (item 10)

    func testMovedSignalsNameOnlyWhatCrossedTheBar() {
        var days: [DailyMetric] = []
        for d in 1...30 {
            let key = String(format: "2026-11-%02d", d)
            days.append(row(key, rhr: d % 2 == 0 ? 54 : 56, hrv: d % 2 == 0 ? 60 : 64))
        }
        XCTAssertEqual(TodayIllnessHint.movedSignals(days: days), [])
        days.append(row("2026-12-01", rhr: 72, hrv: 62))
        days.append(row("2026-12-02", rhr: 74, hrv: 62))
        XCTAssertEqual(TodayIllnessHint.movedSignals(days: days), [.restingHeartRate])
    }

    func testDoesntFitIsKeptForTheDay() {
        XCTAssertTrue(TodayIllnessHint.isDismissed(storedDay: "2026-12-17", today: "2026-12-17"))
        XCTAssertFalse(TodayIllnessHint.isDismissed(storedDay: "2026-12-16", today: "2026-12-17"))
        let c = TodayIllnessHint.candidate(day: "2026-12-17")
        XCTAssertEqual(c.kind, "illness")
        XCTAssertEqual(c.priority, .urgent)
        XCTAssertEqual(c.channel, .card)
    }
}
