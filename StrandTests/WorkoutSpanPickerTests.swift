import XCTest
import WhoopStore
@testable import Strand

/// Pins the math behind the HR curve of the workout editor: the framing keeps room around the parts, an edge near the
/// end of the picture asks for a new one, and a part's average comes from its own minutes only. How an edge moves is
/// `WorkoutPartsEditorTests` in StrandCore.
final class WorkoutSpanPickerTests: XCTestCase {

    private func t(_ minutes: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + minutes * 60) }
    private func ts(_ minutes: Double) -> Int { Int(t(minutes).timeIntervalSince1970) }

    func testFocusViewportPadsAndNeverPassesNow() {
        let v = WorkoutSpanPicker.focusViewport(start: t(100), end: t(130), now: t(150))
        XCTAssertEqual(v.upperBound, t(150))
        XCTAssertLessThanOrEqual(v.lowerBound, t(55))
        XCTAssertGreaterThanOrEqual(v.upperBound.timeIntervalSince(v.lowerBound), 2 * 3600)
    }

    func testAnEdgeNearTheEndOfThePictureIsCrampedUnlessThatEndIsNow() {
        let viewport = t(0)...t(120)
        XCTAssertFalse(WorkoutSpanPicker.isCramped(ts(60), in: viewport, now: t(300)))
        XCTAssertTrue(WorkoutSpanPicker.isCramped(ts(5), in: viewport, now: t(300)))
        XCTAssertTrue(WorkoutSpanPicker.isCramped(ts(115), in: viewport, now: t(300)))
        XCTAssertFalse(WorkoutSpanPicker.isCramped(ts(120), in: viewport, now: t(120)))
    }

    func testAverageCountsOnlyMeasuredMinutesInside() {
        let buckets = [(0, 100.0, 60), (1, 150, 60), (2, 160, 30), (3, 0, 0), (4, 90, 60)].map {
            HRBucket(ts: ts(Double($0.0)), bpm: $0.1, minBpm: $0.1, maxBpm: $0.1, sampleSeconds: $0.2)
        }
        XCTAssertEqual(WorkoutSpanPicker.average(buckets, from: ts(1), to: ts(4)), 153)
        XCTAssertNil(WorkoutSpanPicker.average(buckets, from: ts(3), to: ts(4)))
    }
}
