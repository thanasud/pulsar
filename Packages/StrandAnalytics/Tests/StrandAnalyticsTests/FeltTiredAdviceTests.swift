import XCTest
@testable import StrandAnalytics

/// "I feel tired" in the day's advice.
final class FeltTiredAdviceTests: XCTestCase {
    private func input(charge: Double = 80, recovery: RecoveryState = .unknown, unwell: Bool = false,
                       strength: RelativeLoadBand? = nil, cardio: RelativeLoadBand? = nil, planned: Bool = false,
                       behind: Bool = false, trained: Bool = false, stop: Bool = false,
                       tired: Bool = true) -> MorningAdviceInput {
        MorningAdviceInput(charge: charge, night: .scored, unwell: unwell, recovery: recovery, strengthBand: strength,
                           cardioBand: cardio, plannedToday: planned, behindGoal: behind, trainedToday: trained,
                           safetyStop: stop, feltTired: tired)
    }

    func testTheRulesAboveWin() {
        XCTAssertEqual(MorningAdvice.resolve(input(stop: true)).reason, .safety)
        XCTAssertEqual(MorningAdvice.resolve(input(unwell: true)).reason, .illness)
        XCTAssertEqual(MorningAdvice.resolve(input(recovery: .strained, cardio: .muchHigher)).reason, .strainedRecovery)
        XCTAssertEqual(MorningAdvice.resolve(input(charge: 20)).reason, .lowCharge)
    }

    func testItWinsOverTheRulesBelow() {
        for below in [input(cardio: .muchHigher), input(strength: .muchHigher),
                      input(strength: .muchHigher, cardio: .muchHigher), input(planned: true), input(behind: true),
                      input(), input(trained: true)] {
            let advice = MorningAdvice.resolve(below)
            XCTAssertEqual(advice.reason, .feltTired)
            XCTAssertEqual(advice.stance, .easy)
            XCTAssertNil(advice.limitedLane)
            XCTAssertEqual(advice.effortBand21, 10...14)
        }
    }

    func testTheTargetGoesOneBandDown() {
        func band(_ charge: Double, tired: Bool) -> ClosedRange<Int>? {
            MorningAdvice.resolve(input(charge: charge, tired: tired)).effortBand21
        }
        XCTAssertEqual(band(80, tired: false), 14...18)
        XCTAssertEqual(band(80, tired: true), 10...14)
        XCTAssertEqual(band(50, tired: false), 10...14)
        XCTAssertEqual(band(50, tired: true), 4...10)
        XCTAssertEqual(band(20, tired: true), 4...10)
        // The same stance with a lower target is easier too.
        let both = MorningAdvice.resolve(input(charge: 50, strength: .muchHigher, cardio: .muchHigher, tired: false))
        XCTAssertTrue(MorningAdvice.isEasier(MorningAdvice.resolve(input(charge: 50)), than: both))
    }

    func testHeldBothWaysAndAfterTheWorkout() {
        let morning = MorningAdvice.resolve(input(behind: true, tired: false))
        let tired = MorningAdvice.resolve(input(behind: true))
        XCTAssertEqual(MorningAdvice.held(tired, given: morning), tired)
        XCTAssertEqual(MorningAdvice.held(morning, given: tired), morning)
        let after = MorningAdvice.held(MorningAdvice.resolve(input(behind: true, trained: true)), given: tired)
        XCTAssertEqual(after, tired.with(state: .done))
    }

    func testAGivenRestDayStaysOne() {
        let rest = MorningAdvice.resolve(input(unwell: true, tired: false))
        XCTAssertEqual(MorningAdvice.held(MorningAdvice.resolve(input()), given: rest), rest)
    }

    func testEasierOnlyWhenTheAdviceReallyChanged() {
        let push = MorningAdvice.resolve(input(behind: true, tired: false))
        let tired = MorningAdvice.resolve(input())
        XCTAssertTrue(MorningAdvice.isEasier(tired, than: push))
        XCTAssertFalse(MorningAdvice.isEasier(push, than: tired))
        XCTAssertFalse(MorningAdvice.isEasier(tired, than: tired))
        XCTAssertTrue(MorningAdvice.isEasier(tired, than: MorningAdvice.resolve(input(cardio: .muchHigher, tired: false))))
        let low = MorningAdvice.resolve(input(charge: 20, tired: false))
        XCTAssertFalse(MorningAdvice.isEasier(MorningAdvice.resolve(input(charge: 20)), than: low))
    }
}
