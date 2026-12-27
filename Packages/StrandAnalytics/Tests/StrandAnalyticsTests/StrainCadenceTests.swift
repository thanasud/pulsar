import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// The per-reading credit follows the stream's own cadence: strap streams keep the two-minute ceiling
/// bit for bit, a watch stream read every five minutes is credited its five minutes.
final class StrainCadenceTests: XCTestCase {
    private func stream(every sec: Int, count: Int, bpm: Int = 120, start: Int = 1_700_000_000) -> [HRSample] {
        (0..<count).map { HRSample(ts: start + $0 * sec, bpm: bpm) }
    }

    func testStrapCadencesKeepTheTwoMinuteCeiling() {
        for sec in [1, 30, 60, 200] {
            XCTAssertEqual(StrainScorer.gapCapMinutes(stream(every: sec, count: 50)), StrainScorer.maxSampleGapMin)
        }
        // A strap stream with dropouts: the median stays the cadence, the dropouts stay capped at two.
        var hr = stream(every: 30, count: 100)
        hr += stream(every: 30, count: 100, start: hr.last!.ts + 3_600)
        let d = StrainScorer.sampleDurationsMinutes(hr)
        XCTAssertEqual(d.max(), StrainScorer.maxSampleGapMin)
        XCTAssertEqual(d[0], 0.5, accuracy: 1e-12)
    }

    func testWatchCadenceIsCreditedItsOwnGap() {
        let hr = stream(every: 300, count: 24)
        XCTAssertEqual(StrainScorer.gapCapMinutes(hr), 7.5, accuracy: 1e-12)
        let d = StrainScorer.sampleDurationsMinutes(hr)
        XCTAssertEqual(d.reduce(0, +), 24 * 5, accuracy: 1e-9)
    }

    func testSparseCeilingStopsAtTenMinutesAndHoursStayGaps() {
        XCTAssertEqual(StrainScorer.gapCapMinutes(stream(every: 900, count: 16)), StrainScorer.maxSparseSampleGapMin)
        var hr = stream(every: 300, count: 12)
        hr += stream(every: 300, count: 12, start: hr.last!.ts + 3 * 3_600)
        let lane = StrainScorer.laneDurations(hr)
        XCTAssertEqual(lane[11], 0, "a three-hour hole between readings covers nothing")
    }

    func testFewReadingsKeepTheStrapRule() {
        XCTAssertEqual(StrainScorer.gapCapMinutes(stream(every: 600, count: 11)), StrainScorer.maxSampleGapMin)
    }

    func testWatchDayScoresAboutAsMuchAsTheSameDayAtStrapCadence() throws {
        // One hour at 150 bpm inside a quiet day, read once a second versus once every five minutes.
        func day(every sec: Int) -> [HRSample] {
            let start = 1_700_000_000
            return stride(from: 0, to: 86_400, by: sec).map { t in
                HRSample(ts: start + t, bpm: (36_000..<39_600).contains(t) ? 150 : 62)
            }
        }
        let dense = try XCTUnwrap(StrainScorer.strain(day(every: 1), maxHR: 190, restingHR: 55))
        let sparse = try XCTUnwrap(StrainScorer.strain(day(every: 300), maxHR: 190, restingHR: 55))
        XCTAssertEqual(sparse, dense, accuracy: dense * 0.05)
    }
}
