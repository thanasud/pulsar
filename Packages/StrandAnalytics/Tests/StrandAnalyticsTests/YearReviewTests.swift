import XCTest
@testable import StrandAnalytics

final class YearReviewTests: XCTestCase {
    private func day(_ offset: Int, from start: String = "2025-01-01", sleep: Double? = 420, charge: Double? = 60,
                     effort: Double? = 40, rhr: Double? = 55, hrv: Double? = 60) -> YearReview.Day {
        let key = TrendLongView.dayKey(epoch: TrendLongView.epochDay(start)! + offset)
        return .init(day: key, sleepMin: sleep, charge: charge, effort: effort, restingHR: rhr, hrv: hrv)
    }

    // MARK: The 300-day rule

    func testAFullLetterNeedsThreeHundredDaysOfData() {
        XCTAssertEqual(YearReview.fullYearMinimumDays, 300)
        XCTAssertFalse(YearReview.qualifiesAsFullYear(dataDays: 299))
        XCTAssertTrue(YearReview.qualifiesAsFullYear(dataDays: 300))
        let days = (0..<300).map { day($0) } + [day(310, sleep: nil, charge: nil, effort: nil)]
        XCTAssertEqual(YearReview.dataDays(days, year: 2025, through: "2026-01-05"), 300)
        // A day with only an Effort counts; a day in another year does not.
        let other = [day(0, sleep: 0, charge: nil, effort: 30), day(400)]
        XCTAssertEqual(YearReview.dataDays(other, year: 2025, through: "2026-12-31"), 1)
    }

    func testOfferedByItselfOnlyInTheFirstTwoWeeksOfJanuary() {
        XCTAssertEqual(YearReview.deliveryYear(today: "2027-01-01"), 2026)
        XCTAssertEqual(YearReview.deliveryYear(today: "2027-01-14"), 2026)
        XCTAssertNil(YearReview.deliveryYear(today: "2027-01-15"))
        XCTAssertNil(YearReview.deliveryYear(today: "2026-12-31"))
    }

    func testOnDemandPicksTheYearThatHasALetter() {
        func check(_ today: String, _ this: Int, _ last: Int, _ year: Int, _ kind: YearReview.Kind,
                   line: UInt = #line) {
            let a = YearReview.onDemand(today: today, dataDaysThisYear: this, dataDaysLastYear: last)
            XCTAssertEqual(a?.year, year, line: line)
            XCTAssertEqual(a?.kind, kind, line: line)
        }
        // Early in January with a full year behind: last year's letter.
        check("2027-01-20", 19, 340, 2026, .fullYear)
        // A short year so far: "so far".
        check("2026-06-01", 120, 0, 2026, .soFar)
        // Enough days this year: the full letter of this year.
        check("2026-12-18", 330, 0, 2026, .fullYear)
        XCTAssertNil(YearReview.onDemand(today: "2026-01-10", dataDaysThisYear: 9, dataDaysLastYear: 200))
    }

    // MARK: The figures

    func testTooFewDaysWriteNoLetter() {
        let days = (0..<13).map { day($0) }
        XCTAssertNil(YearReview.build(year: 2025, kind: .soFar, days: days, sessions: [], goals: nil, today: "2025-12-31"))
    }

    func testTheLetterStatesItsFiguresWithTheirBasis() throws {
        // January: short nights and low Charge; June: long nights and high Charge; resting pulse falls.
        var days: [YearReview.Day] = []
        for i in 0..<31 { days.append(day(i, sleep: 400, charge: 50, effort: 30, rhr: 60, hrv: 50)) }
        for i in 151..<181 { days.append(day(i, sleep: 460, charge: 70, effort: 50, rhr: 54, hrv: 52)) }
        let sessions = [YearReview.Session(day: "2025-01-10", minutes: 60), YearReview.Session(day: "2025-06-10", minutes: 60),
                        YearReview.Session(day: "2026-01-02", minutes: 90)]
        let letter = try XCTUnwrap(YearReview.build(year: 2025, kind: .soFar, days: days, sessions: sessions,
                                                    goals: .init(achieved: 2, waypoints: 5), today: "2025-12-31"))
        let n = letter.numbers
        XCTAssertEqual(letter.id, "year-letter:2025-sofar")
        XCTAssertEqual(n["dataDays"], 61)
        XCTAssertEqual(n["nights"], 61)
        XCTAssertEqual(n["sleepFromMonth"], 1); XCTAssertEqual(n["sleepFromMin"], 400); XCTAssertEqual(n["sleepFromNights"], 31)
        XCTAssertEqual(n["sleepToMonth"], 6); XCTAssertEqual(n["sleepToMin"], 460); XCTAssertEqual(n["sleepToNights"], 30)
        XCTAssertEqual(n["chargeHighMonth"], 6); XCTAssertEqual(n["chargeHighMean"], 70); XCTAssertEqual(n["chargeHighDays"], 30)
        XCTAssertEqual(n["chargeLowMonth"], 1); XCTAssertEqual(n["chargeLowMean"], 50)
        XCTAssertEqual(n["chargeLow"], 50); XCTAssertEqual(n["chargeHigh"], 70); XCTAssertEqual(n["chargeDays"], 61)
        XCTAssertEqual(n["effortLow"], 30); XCTAssertEqual(n["effortHigh"], 50)
        // Only this year's sessions.
        XCTAssertEqual(n["sessions"], 2); XCTAssertEqual(n["trainingMin"], 120)
        // Resting pulse moved 10 %, more than heart rate variability (4 %) or the training time (none: equal).
        XCTAssertEqual(n["changeMeasure"], Double(YearReview.ChangeMeasure.restingHR.rawValue))
        XCTAssertEqual(n["changeFrom"], 60); XCTAssertEqual(n["changeTo"], 54)
        XCTAssertEqual(n["changeFromCount"], 31); XCTAssertEqual(n["changeToCount"], 30)
        XCTAssertEqual(n["goalsAchieved"], 2); XCTAssertEqual(n["waypoints"], 5)
        // The months the page charts: only those with enough days, each under its own number.
        XCTAssertEqual(n["sleepM1"], 400); XCTAssertEqual(n["sleepM6"], 460); XCTAssertNil(n["sleepM2"])
        XCTAssertEqual(n["chargeM1"], 50); XCTAssertEqual(n["chargeM6"], 70)
        XCTAssertEqual(n["trainingMinM1"], 60); XCTAssertEqual(n["sessionsM6"], 1); XCTAssertNil(n["trainingMinM2"])
    }

    func testAMonthTheStrapCoveredWithoutASessionCountsAsNoTraining() throws {
        // February was worn all month and holds no session; March holds one on too few days to be counted.
        let days = (0..<62).map { day($0) }
        let sessions = [YearReview.Session(day: "2025-01-10", minutes: 90), YearReview.Session(day: "2025-03-02", minutes: 45)]
        let n = try XCTUnwrap(YearReview.build(year: 2025, kind: .soFar, days: days, sessions: sessions, goals: nil,
                                               today: "2025-12-31")).numbers
        XCTAssertEqual(n["trainingMinM1"], 90)
        XCTAssertEqual(n["trainingMinM2"], 0); XCTAssertEqual(n["sessionsM2"], 0)
        XCTAssertNil(n["trainingMinM3"])
    }

    func testNoChangeIsNamedBelowFivePercent() throws {
        var days: [YearReview.Day] = []
        for i in 0..<31 { days.append(day(i, rhr: 55, hrv: 60)) }
        for i in 151..<181 { days.append(day(i, rhr: 56, hrv: 61)) }
        let letter = try XCTUnwrap(YearReview.build(year: 2025, kind: .soFar, days: days, sessions: [], goals: nil,
                                                    today: "2025-12-31"))
        XCTAssertNil(letter.numbers["changeMeasure"])
        XCTAssertNil(letter.numbers["goalsAchieved"])
        // One month of Charge cannot name a high and a low.
        XCTAssertNil(letter.numbers["chargeHighMonth"])
    }

    func testDaysAfterTodayAreNotCounted() throws {
        let days = (0..<60).map { day($0) }
        let letter = try XCTUnwrap(YearReview.build(year: 2025, kind: .soFar, days: days, sessions: [], goals: nil,
                                                    today: "2025-01-20"))
        XCTAssertEqual(letter.numbers["dataDays"], 20)
    }
}
