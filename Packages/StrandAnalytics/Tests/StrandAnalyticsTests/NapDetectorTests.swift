import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// Fork (DX23876): the nap detector moved from Android's Kotlin into the core keeps its tri-state verdict.
final class NapDetectorTests: XCTestCase {
    private let on = NapDetector.Config(enabled: true)

    /// A still wrist every 30 s for `minutes`, starting at `t0`.
    private func still(_ t0: Int, minutes: Int) -> [GravitySample] {
        (0..<(minutes * 2)).map { GravitySample(ts: t0 + $0 * 30, x: 0, y: 0, z: 1) }
    }

    func testAQuietSettledStretchIsANap() {
        let g = still(1_000, minutes: 40)
        let hr = (0..<80).map { HRSample(ts: 1_000 + $0 * 30, bpm: 52) }
        let d = NapDetector.evaluate(gravity: g, hr: hr, restingHr: 55, config: on)
        XCTAssertEqual(d.verdict, .nap)
        XCTAssertEqual(d.candidate?.meanHr, 52)
        XCTAssertGreaterThan(d.candidate?.confidence ?? 0, 0.4)
    }

    func testAnElevatedHeartRateMeansAwake() {
        let g = still(1_000, minutes: 40)
        let hr = (0..<80).map { HRSample(ts: 1_000 + $0 * 30, bpm: 80) }
        XCTAssertEqual(NapDetector.evaluate(gravity: g, hr: hr, restingHr: 55, config: on).verdict, .none)
    }

    func testTooShortIsNoneTooLongIsInconclusiveAndSparseCannotTell() {
        XCTAssertEqual(NapDetector.evaluate(gravity: still(0, minutes: 12), hr: [], restingHr: nil, config: on).verdict, .none)
        XCTAssertEqual(NapDetector.evaluate(gravity: still(0, minutes: 120), hr: [], restingHr: nil, config: on).verdict,
                       .inconclusive)
        let sparse = (0..<25).map { GravitySample(ts: $0 * 600, x: 0, y: 0, z: 1) }
        XCTAssertEqual(NapDetector.evaluate(gravity: sparse, hr: [], restingHr: nil, config: on).verdict, .inconclusive)
        XCTAssertEqual(NapDetector.evaluate(gravity: still(0, minutes: 40), hr: [], restingHr: nil,
                                            config: NapDetector.Config()).verdict, .inconclusive)
    }

    func testAnUnknownRestingBandCapsTheConfidence() {
        let d = NapDetector.evaluate(gravity: still(0, minutes: 90), hr: [], restingHr: nil, config: on)
        XCTAssertEqual(d.verdict, .nap)
        XCTAssertEqual(d.candidate?.confidence ?? 1, 0.7, accuracy: 1e-9)
    }

    private func span(_ fromMin: Int, _ toMin: Int) -> SleepEditGuard.Span { .init(start: fromMin * 60, end: toMin * 60) }

    /// Minutes of one day: three made-up still stretches, inside a night or right after it.
    func testTheNightsOwnStillStretchesAreNotNaps() {
        let morning = [span(500, 530), span(465, 495), span(425, 460)]
        XCTAssertEqual(NapDetector.apartFromSleep(morning, sleeps: [span(30, 540)]), [], "inside the night")
        XCTAssertEqual(NapDetector.apartFromSleep(morning, sleeps: [span(30, 420)]), [], "dozing on after it")
        XCTAssertEqual(NapDetector.apartFromSleep(morning, sleeps: []), [], "the night is not stored yet")
        XCTAssertEqual(NapDetector.apartFromSleep(morning, sleeps: [span(30 - 1440, 420 - 1440)]), [],
                       "only the night before is stored")
    }

    func testAnAfternoonStretchAfterAStoredNightIsANap() {
        let nap = span(840, 875)
        XCTAssertEqual(NapDetector.apartFromSleep([nap, span(425, 460)], sleeps: [span(30, 420)]), [nap])
        XCTAssertEqual(NapDetector.apartFromSleep([nap], sleeps: [span(30, 150), span(170, 420)]), [nap], "a split night")
        XCTAssertEqual(NapDetector.apartFromSleep([nap], sleeps: [span(30, 420), span(840, 870)]), [], "already stored")
        XCTAssertEqual(NapDetector.apartFromSleep([span(1350, 1390)], sleeps: [span(30, 420), span(1400, 1800)]), [],
                       "lying still before falling asleep")
    }
}
