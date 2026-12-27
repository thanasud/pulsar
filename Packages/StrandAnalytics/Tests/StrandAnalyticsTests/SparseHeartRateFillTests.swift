import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// Synthetic days: a known minute-by-minute heart rate driven by movement, read the way a watch reads it (about
/// every five minutes), then filled. Two ways of reading: an even cadence that ignores movement, and a watch that
/// waits for a still wrist. The fill must recover what the second misses, leave the first about where it is,
/// rank days with different loads as the truth does, and leave a dense stream and a bare wrist alone.
final class SparseHeartRateFillTests: XCTestCase {
    private let rest = 60.0, maxHR = 190.0
    private let day0 = 1_795_219_200
    private let minutes = 600

    private struct Day {
        var hr: [HRSample]
        var activity: [SparseHeartRateFill.Activity]
        var movement: [Double]
    }

    /// Movement in kcal per minute for each minute; the true heart rate follows it with a lag.
    private func day(_ movement: (Int) -> Double, gain: Double = 12) -> Day {
        let moves = (0..<minutes).map(movement)
        var hr: [HRSample] = [], level = moves[0]
        let alpha = 1 - exp(-1 / 1.5)
        for m in 0..<minutes {
            level += alpha * (moves[m] - level)
            hr.append(HRSample(ts: day0 + m * 60, bpm: Int((rest + 8 + gain * level).rounded())))
        }
        let activity = stride(from: 0, to: minutes, by: 5).map { start in
            SparseHeartRateFill.Activity(start: day0 + start * 60, seconds: 300,
                                         activeKcal: moves[start..<start + 5].reduce(0, +), steps: nil)
        }
        return Day(hr: hr, activity: activity, movement: moves)
    }

    /// Every fifth minute from `offset`, whatever the wearer does.
    private func evenReadings(_ d: Day, offset: Int) -> [HRSample] {
        d.hr.enumerated().filter { ($0.offset + offset) % 5 == 0 }.map(\.element)
    }

    /// A reading falls due every five minutes and waits for the next minute without movement.
    private func stillReadings(_ d: Day, offset: Int) -> [HRSample] {
        var out: [HRSample] = [], due = offset
        for m in 0..<minutes where m >= due && d.movement[m] <= 1.5 { out.append(d.hr[m]); due = m + 5 }
        return out
    }

    private func effort(_ hr: [HRSample]) -> Double {
        StrainScorer.strain(hr, maxHR: maxHR, restingHR: rest, lowIntensity: .counted) ?? 0
    }

    private func filled(_ hr: [HRSample], _ d: Day) -> [HRSample] {
        SparseHeartRateFill.effortSeries(hr: hr, activity: d.activity, restingHR: rest, maxHR: maxHR)
    }

    private let climbs = Set((0..<12).flatMap { b in (0..<3).map { 40 + b * 47 + $0 } })

    func testWhatAWatchWaitingForStillnessMissesIsRecovered() {
        let d = day { self.climbs.contains($0) ? 10 : 1.2 }
        let truth = effort(d.hr)
        for offset in 0..<5 {
            let sparse = stillReadings(d, offset: offset)
            let sparseError = abs(effort(sparse) - truth), filledError = abs(effort(filled(sparse, d)) - truth)
            XCTAssertGreaterThan(sparseError, 10, "the still readings miss the climbs")
            XCTAssertLessThan(filledError, sparseError / 2, "offset \(offset): sparse \(sparseError), filled \(filledError)")
        }
    }

    func testAnHourWalkWithoutOneReadingIsFilledWhileTheWatchRecordsMovement() {
        let d = day { (100..<160).contains($0) ? 5 : 1.0 }
        let truth = effort(d.hr), sparse = stillReadings(d, offset: 0)
        XCTAssertLessThan(effort(sparse), truth / 2)
        XCTAssertEqual(effort(filled(sparse, d)), truth, accuracy: truth * 0.15)
    }

    func testEvenReadingsStayAboutWhereTheyAre() {
        let d = day { self.climbs.contains($0) ? 10 : 1.2 }
        let truth = effort(d.hr)
        for offset in 0..<5 {
            XCTAssertEqual(effort(filled(evenReadings(d, offset: offset), d)), truth, accuracy: max(3, truth * 0.15))
        }
    }

    func testTheFillTracksAChangingInputNotOneValue() {
        var truths: [Double] = [], fills: [Double] = []
        for load in [3.0, 6, 9] {
            let bouts = Set((0..<10).flatMap { b in (0..<4).map { 30 + b * 53 + $0 } })
            let d = day { bouts.contains($0) ? load : 1.0 }
            truths.append(effort(d.hr)); fills.append(effort(filled(stillReadings(d, offset: 2), d)))
        }
        XCTAssertEqual(truths, truths.sorted())
        XCTAssertEqual(fills, fills.sorted(), "filled \(fills) against true \(truths)")
        for (t, f) in zip(truths, fills) { XCTAssertEqual(f, t, accuracy: max(3, t * 0.2)) }
    }

    func testAStillDayStaysStill() {
        let d = day { _ in 1.0 }
        XCTAssertEqual(effort(filled(evenReadings(d, offset: 0), d)), effort(d.hr), accuracy: 0.5)
    }

    func testReadingsStayAndABareWristStaysEmpty() {
        let a = HRSample(ts: day0, bpm: 70), b = HRSample(ts: day0 + 300, bpm: 80)
        let c = HRSample(ts: day0 + 300 + 3_600, bpm: 75)
        let out = SparseHeartRateFill.effortSeries(hr: [a, b, c], activity: [], restingHR: rest, maxHR: maxHR)
        XCTAssertTrue(out.contains(a) && out.contains(b) && out.contains(c))
        XCTAssertEqual(out.filter { $0.ts > b.ts && $0.ts < c.ts }.count, 0, "an hour without movement stays empty")
        let between = out.filter { $0.ts > a.ts && $0.ts < b.ts }.map(\.bpm)
        XCTAssertEqual(between.count, 4)
        XCTAssertTrue(between.allSatisfy { $0 >= 69 && $0 <= 81 }, "\(between)")
    }

    func testADenseStreamIsUntouched() {
        let dense = (0..<600).map { HRSample(ts: day0 + $0, bpm: 100) }
        XCTAssertEqual(SparseHeartRateFill.effortSeries(hr: dense, activity: [], restingHR: rest, maxHR: maxHR), dense)
    }
}
