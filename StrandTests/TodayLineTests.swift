import StrandAnalytics
import XCTest
@testable import Strand

/// The line above Today's rings follows the time of day and what was measured, and never plays where the advice has
/// something to say that must be read as written.
final class TodayLineTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Bangkok")!
        return c
    }()

    /// Tuesday 2026-12-29 unless another day is named.
    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 29) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func input(_ now: Date, reason: AdviceReason = .steady, stance: AdviceStance = .steady,
                       state: AdviceState = .ready, lane: TrainingLaneKind? = nil, recovery: Double? = 80, sleep: Double? = 85,
                       strain: Double? = nil, earlier: [Double?] = []) -> TodayLine.Input {
        .init(now: now, advice: MorningAdviceReading(stance: stance, reason: reason, state: state, limitedLane: lane,
                                                     effortBand21: 10...14, ateTooLittle: false),
              recovery: recovery, sleep: sleep, strain: strain, target: 47...67, woke: at(7), bedtime: at(23),
              earlierRecovery: { earlier }, calendar: calendar)
    }

    private func text(_ input: TodayLine.Input) -> String { TodayLine.resolve(input).text }

    func testTheDayHasItsMoments() {
        let moments: [(Int, Int, TodayLine.Moment)] = [(7, 30, .waking), (9, 30, .morning), (12, 0, .midday), (15, 0, .afternoon),
                                                       (19, 0, .evening), (22, 0, .bedtime), (23, 30, .bedtime)]
        for (hour, minute, moment) in moments {
            XCTAssertEqual(TodayLine.moment(input(at(hour, minute))), moment, "\(hour):\(minute)")
        }
        // Past midnight tonight's bedtime is the evening before.
        var late = input(at(1, day: 30))
        late.bedtime = at(23)
        XCTAssertEqual(TodayLine.moment(late), .late)
        // Someone who wakes at noon is waking then.
        var noon = input(at(13))
        noon.woke = at(12, 30)
        XCTAssertEqual(TodayLine.moment(noon), .waking)
    }

    func testWakingSaysHowTheBodyIs() {
        XCTAssertTrue(TodayLine.prime.contains(text(input(at(8)))))
        XCTAssertTrue(TodayLine.recovered.contains(text(input(at(8), sleep: 40))))
        XCTAssertTrue(TodayLine.middle.contains(text(input(at(8), recovery: 50, sleep: 40))))
        XCTAssertTrue((TodayLine.easy + TodayLine.lowBattery)
            .contains(text(input(at(8), reason: .lowCharge, stance: .easy, recovery: 20))))
        // Tired, but well recovered: nothing about a low battery.
        for day in 1...28 {
            var tired = input(at(8, day: day), reason: .feltTired, stance: .easy)
            tired.woke = at(7, day: day)
            XCTAssertTrue(TodayLine.easy.contains(text(tired)))
        }
    }

    func testWhatStandsOutIsMeasured() {
        let mixed: [Double?] = [60, 70, 55, 40, 71, 66, 50, 45, 62, 58, 64, nil, nil]
        XCTAssertTrue(TodayLine.twoWeekBest.contains(text(input(at(8), earlier: mixed))))
        // Ten days must be known, and one of them was better.
        XCTAssertFalse(TodayLine.twoWeekBest.contains(text(input(at(8), earlier: Array(mixed.prefix(9))))))
        XCTAssertFalse(TodayLine.twoWeekBest.contains(text(input(at(8), earlier: [60, 90] + mixed.dropFirst(2)))))
        XCTAssertTrue(text(input(at(8), earlier: [70, 90, 40])).hasPrefix("3 "))
        // A day without a value breaks the row.
        XCTAssertFalse(text(input(at(8), earlier: [70, nil, 90, 90])).hasPrefix("3 "))
    }

    func testAWarningIsNeverPlayedWith() {
        for reason in [AdviceReason.safety, .illness, .strainedRecovery] {
            for hour in 0..<24 {
                let day = input(at(hour), reason: reason, stance: .rest)
                XCTAssertEqual(text(day), TrainingGuidanceText.headline(day.advice), "\(reason) at \(hour)")
            }
        }
        let waiting = input(at(8), state: .waitingForNight, recovery: nil, sleep: nil)
        XCTAssertEqual(text(waiting), TrainingGuidanceText.headline(waiting.advice))
    }

    func testAPlanIsNamedUntilItIsDone() {
        let planned = input(at(15), reason: .planned)
        XCTAssertEqual(text(planned), TrainingGuidanceText.headline(planned.advice))
        XCTAssertTrue(TodayLine.trained.contains(text(input(at(15), reason: .planned, state: .done))))
        let lane = input(at(9, 30), reason: .cardioWellAbove, stance: .easy, lane: .cardio)
        XCTAssertEqual(text(lane), TrainingGuidanceText.headline(lane.advice))
    }

    func testStrainAgainstItsTarget() {
        XCTAssertTrue(TodayLine.afternoon.contains(text(input(at(15), strain: 20))))
        XCTAssertTrue(TodayLine.within.contains(text(input(at(15), strain: 55))))
        XCTAssertTrue((TodayLine.enough + TodayLine.above).contains(text(input(at(15), strain: 80))))
        // On a day meant to be gentle, too much earns no applause.
        for day in 1...28 {
            var over = input(at(15, day: day), reason: .lowCharge, stance: .easy, recovery: 20, strain: 80)
            over.woke = nil
            XCTAssertTrue(TodayLine.enough.contains(text(over)))
        }
    }

    func testMiddayIsAQuoteAndEveryLineTakesItsTurn() {
        var seen = Set<String>()
        for day in 1...28 {
            let line = TodayLine.resolve(input(at(12, day: day)))
            XCTAssertNotNil(line.by)
            seen.insert(line.text)
        }
        XCTAssertEqual(seen.count, TodayLine.quotes.count)
        // The line holds still within a moment.
        XCTAssertEqual(text(input(at(12))), text(input(at(13, 45))))
    }

    func testNoLineIsWrittenTwice() {
        let all = TodayLine.prime + TodayLine.recovered + TodayLine.twoWeekBest + TodayLine.middle + TodayLine.goodNight + TodayLine.easy
            + TodayLine.lowBattery + TodayLine.morning + TodayLine.monday + TodayLine.weekend + TodayLine.afternoon + TodayLine.trained
            + TodayLine.within + TodayLine.enough + TodayLine.above + TodayLine.evening + TodayLine.trainedEvening + TodayLine.stillTime
            + TodayLine.friday + TodayLine.bedtime + TodayLine.late + TodayLine.quotes.map(\.text)
        XCTAssertEqual(Set(all).count, all.count)
        XCTAssertGreaterThan(all.count, 150)
    }
}
