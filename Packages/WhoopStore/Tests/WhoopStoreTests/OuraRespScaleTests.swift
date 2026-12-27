import XCTest
import WhoopProtocol
@testable import WhoopStore

/// `OuraRespScale` is the single seam between two different physical quantities that share the
/// `respSample` table: a WHOOP's raw respiration ADC waveform and an Oura ring's own per-window
/// RATE (0x6A `breath`). These pin the scale, and pin that a ring's rows are refused for scoring by
/// PROVENANCE — not by happening to be too sparse for the stager's window.
final class OuraRespScaleTests: XCTestCase {

    private let ring = "oura-2H3B2405003655"
    private let strap = "whoop-AABBCCDD"

    // MARK: - The scale

    /// The wire field is `u8 / 8`, so its whole alphabet is 0…31.875 bpm in 0.125 steps, and milli-bpm
    /// represents every one of them EXACTLY (`wireByte × 125`). This is the reason the scale is milli
    /// and not the codebase's usual centi: at centi, half the alphabet lands on `x.5` and needs a
    /// rounding rule both platforms would then have to agree about forever.
    func testEveryWireValueIsExactInMilliBpm() {
        for byte in 0...255 {
            let bpm = Double(byte) / 8.0
            let raw = OuraRespScale.milliBpm(fromBreathsPerMin: bpm)
            XCTAssertEqual(raw, byte * 125)
            XCTAssertEqual(OuraRespScale.breathsPerMin(raw: raw), bpm, accuracy: 1e-12)
        }
    }

    /// The values actually observed on real nights, spelled out so a scale change cannot pass quietly.
    func testObservedNightMediansMapAsWritten() {
        XCTAssertEqual(OuraRespScale.milliBpm(fromBreathsPerMin: 14.250), 14_250)
        XCTAssertEqual(OuraRespScale.milliBpm(fromBreathsPerMin: 14.375), 14_375)
        XCTAssertEqual(OuraRespScale.milliBpm(fromBreathsPerMin: 14.625), 14_625)
        XCTAssertEqual(OuraRespScale.milliBpm(fromBreathsPerMin: 15.000), 15_000)
    }

    // MARK: - Which owner's rows are a rate

    func testOnlyARingsRowsAreARate() {
        XCTAssertTrue(OuraRespScale.isRingRateStream(deviceId: ring))
        XCTAssertTrue(OuraRespScale.isRingRateStream(deviceId: HealthPlatformDevice.appleWatch))
        XCTAssertTrue(OuraRespScale.isRingRateStream(deviceId: HealthPlatformDevice.healthConnectWatch))
        XCTAssertFalse(OuraRespScale.isRingRateStream(deviceId: strap))
        XCTAssertFalse(OuraRespScale.isRingRateStream(deviceId: "my-whoop"))
        XCTAssertFalse(OuraRespScale.isRingRateStream(deviceId: ""))
    }

    /// A ring's or a watch's row plots as breaths/min, never as the stored milli-bpm (14.375, not 14,375).
    func testTheTimelinePlotsARatesRowsAsBreathsPerMinute() {
        XCTAssertEqual(OuraRespScale.timelineRate(raw: 14_375, deviceId: ring) ?? -1, 14.375, accuracy: 1e-12)
        XCTAssertEqual(OuraRespScale.timelineRate(raw: 15_000, deviceId: HealthPlatformDevice.appleWatch) ?? -1,
                       15.0, accuracy: 1e-12)
        XCTAssertEqual(OuraRespScale.timelineRate(raw: 13_500, deviceId: HealthPlatformDevice.healthConnectWatch) ?? -1,
                       13.5, accuracy: 1e-12)
    }

    /// A WHOOP row is never drawn as respiration. The only WHOOP rows are the 4.0 v24 `@80`, an optical
    /// slot-control word (#2945): on real nights it holds 0x0C01 (3073) almost always and 0x0B01 (2817)
    /// otherwise, which the Deep Timeline used to plot verbatim on its "Respiration" track. Registered,
    /// legacy and empty ids alike.
    func testTheTimelineNeverPlotsAWhoopsRowsAsRespiration() {
        for id in [strap, "my-whoop", "WHOOP-4C1B2A", ""] {
            for word in [3_073, 2_817, 43_777, 14_375] {
                XCTAssertNil(OuraRespScale.timelineRate(raw: word, deviceId: id), "\(id) \(word)")
            }
        }
    }

    // MARK: - The scoring refusal

    /// The instrumentation disposition's hard half: stored, shown, never scored. The stager reads this
    /// stream as a ~1 Hz raw ADC waveform and runs a peak detector over it, which a per-window rate is
    /// not. Since AI-40 a WHOOP's rows are refused too: the 4.0 `@80` they came from is an optical
    /// slot-control word, not breathing (#2945).
    func testRespirationRowsNeverReachTheStager() {
        let rows = [RespSample(ts: 1_000, raw: 14_375, unit: OuraRespScale.unitTag),
                    RespSample(ts: 1_296, raw: 14_500, unit: OuraRespScale.unitTag)]
        XCTAssertTrue(OuraRespScale.forScoring(rows, deviceId: ring).isEmpty)
        XCTAssertEqual(OuraRespScale.forScoring(rows, deviceId: strap), [])
        XCTAssertEqual(OuraRespScale.forScoring([], deviceId: ring), [])
    }
}
