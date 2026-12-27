import XCTest
@testable import StrandAnalytics

/// The one safety layer (Training Load plan §9.7, Q67 and Q68).
final class TrainingSafetyTests: XCTestCase {
    typealias S = TrainingSafety

    func testNothingReportedHoldsNothingBack() {
        XCTAssertTrue(S.constraints(S.Settings(), S.Inputs(age: 40)).isClear)
    }

    func testAWarningSignStopsEverythingUntilCleared() {
        var settings = S.Settings()
        settings.report([.chestPain], today: "2026-12-01")
        settings.report([.dizziness, .chestPain], today: "2026-12-02")
        XCTAssertEqual(settings.warningSigns, [.chestPain, .dizziness])
        XCTAssertEqual(settings.warningSince, "2026-12-01", "the first day stays")
        let c = S.constraints(settings, S.Inputs())
        XCTAssertTrue(c.stop); XCTAssertTrue(c.noProgression); XCTAssertTrue(c.noTests); XCTAssertTrue(c.noPush)
        XCTAssertTrue(c.doctorNote)
        XCTAssertEqual(c.reasons, [.warningSigns])
        settings.clearWarnings()
        XCTAssertTrue(S.constraints(settings, S.Inputs()).isClear)
    }

    func testPregnancyAndPostpartumHoldProgressionPaceDeficitAndTests() {
        for state in [S.LifeState.pregnant, .postpartum] {
            let c = S.constraints(S.Settings(lifeState: state), S.Inputs(inDeficit: true))
            XCTAssertTrue(c.noProgression); XCTAssertTrue(c.noPaceTargets); XCTAssertTrue(c.noDeficitAdvice)
            XCTAssertTrue(c.noTests); XCTAssertTrue(c.showWarningSigns); XCTAssertFalse(c.stop)
            XCTAssertEqual(c.clearanceNote, state == .postpartum, "after the birth: clearance before returning")
        }
    }

    func testUnderEighteenHasNoAmbitiousTierAndNoMaxStrength() {
        let young = S.constraints(S.Settings(), S.Inputs(age: 16))
        XCTAssertTrue(young.noAmbitiousTier); XCTAssertTrue(young.noMaxStrengthGoals)
        XCTAssertFalse(young.noProgression, "a teenager still progresses")
        XCTAssertTrue(S.constraints(S.Settings(), S.Inputs(age: 18)).isClear)
        XCTAssertTrue(S.constraints(S.Settings(), S.Inputs(age: nil)).isClear, "an unknown age assumes nothing")
    }

    func testRedSNeedsAllThreeSigns() {
        let all = S.constraints(S.Settings(), S.Inputs(inDeficit: true, highTrainingVolume: true, periodOverdue: true))
        XCTAssertTrue(all.noCelebrations); XCTAssertTrue(all.noDeficitAdvice); XCTAssertTrue(all.professionalNote)
        XCTAssertEqual(all.reasons, [.energyAvailability])
        XCTAssertTrue(S.constraints(S.Settings(), S.Inputs(inDeficit: true, highTrainingVolume: true)).isClear)
        XCTAssertTrue(S.constraints(S.Settings(), S.Inputs(inDeficit: true, periodOverdue: true)).isClear)
    }

    func testPulseMedicationAndTheGapThatOnlyAsks() {
        XCTAssertTrue(S.constraints(S.Settings(pulseMedication: true), S.Inputs()).pulseUnreliable)
        let gap = S.constraints(S.Settings(), S.Inputs(restingDayNightGap: 18))
        XCTAssertTrue(gap.askPulseMedication)
        XCTAssertFalse(gap.pulseUnreliable, "the gap only asks, it never decides")
        XCTAssertFalse(S.constraints(S.Settings(pulseMedication: false), S.Inputs(restingDayNightGap: 18))
            .askPulseMedication, "an answered question is not asked again")
        XCTAssertFalse(S.constraints(S.Settings(), S.Inputs(restingDayNightGap: 9)).askPulseMedication)
    }

    func testKnownConditionSuggestsClearanceWithoutBlocking() {
        let c = S.constraints(S.Settings(knownCondition: true), S.Inputs())
        XCTAssertTrue(c.clearanceNote); XCTAssertFalse(c.stop); XCTAssertFalse(c.noProgression)
    }

    func testTheRecordRoundTripsAndToleratesUnknownValues() {
        var s = S.Settings(lifeState: .postpartum, lifeStateSince: "2026-10-01", knownCondition: false,
                           pulseMedication: true)
        s.report([.palpitations], today: "2026-12-01")
        XCTAssertEqual(S.Settings.decode(s.encoded()), s)
        let newer = #"{"warningSigns":["palpitations","somethingNew"],"lifeState":"somethingElse"}"#
        let read = S.Settings.decode(newer)
        XCTAssertEqual(read.warningSigns, [.palpitations])
        XCTAssertEqual(read.lifeState, .none)
        XCTAssertEqual(S.Settings.decode(nil), S.Settings())
        XCTAssertEqual(S.Settings.decode("not json"), S.Settings())
    }

    func testTheMorningAdviceRestsOnAWarningSignAndNeverPushesWhenHeldBack() {
        let stop = MorningAdvice.resolve(MorningAdviceInput(charge: 90, night: .scored, behindGoal: true,
                                                            safetyStop: true))
        XCTAssertEqual(stop.stance, .rest)
        XCTAssertEqual(stop.reason, .safety)
        let held = MorningAdvice.resolve(MorningAdviceInput(charge: 90, night: .scored, behindGoal: true,
                                                            noPush: true))
        XCTAssertEqual(held.stance, .steady, "behind the goal at a high Charge would push; held back it stays steady")
        let free = MorningAdvice.resolve(MorningAdviceInput(charge: 90, night: .scored, behindGoal: true))
        XCTAssertEqual(free.stance, .push)
        // A warning sign reported after the morning's advice replaces it, like a raised illness signal.
        XCTAssertEqual(MorningAdvice.held(stop, given: free).reason, .safety)
    }

    /// "You are recovered enough" needs a measured night: with a session planned and no night, the advice said it anyway.
    func testAPlannedDayWithoutAMeasuredNightDoesNotCallTheWearerRecovered() {
        func advice(_ charge: Double?, _ night: AdviceNight, trained: Bool = false) -> MorningAdviceReading {
            MorningAdvice.resolve(MorningAdviceInput(charge: charge, night: night, plannedToday: true, trainedToday: trained))
        }
        XCTAssertEqual(advice(nil, .missing).reason, .noNight)
        XCTAssertEqual(advice(nil, .missing).stance, .steady, "the plan itself stands")
        XCTAssertEqual(advice(nil, .pending, trained: true).reason, .noNight, "done before the night arrived")
        XCTAssertEqual(advice(nil, .pending).state, .waitingForNight)
        XCTAssertEqual(advice(80, .scored).reason, .planned)
        XCTAssertEqual(advice(50, .scored).reason, .plannedShorter)
        // The night arriving later replaces it.
        XCTAssertEqual(MorningAdvice.held(advice(80, .scored), given: advice(nil, .missing)).reason, .planned)
    }
}
