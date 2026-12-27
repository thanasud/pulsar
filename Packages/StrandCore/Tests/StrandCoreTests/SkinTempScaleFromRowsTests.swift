import XCTest
import StrandAnalytics
import WhoopProtocol
import WhoopStore
@testable import StrandCore

/// AI-42: a night is read on the scale its own rows show, so a change of strap under one id does not blank the nights
/// before it. Synthetic rows only.
final class SkinTempScaleFromRowsTests: XCTestCase {
    private let t0 = 1_790_000_000

    private func strap(_ model: String, brand: String = "WHOOP") -> [PairedDevice] {
        [PairedDevice(id: "s", brand: brand, model: model, sourceKind: .liveBLE, capabilities: [.hr], status: .active,
                      addedAt: 1, lastSeenAt: 1)]
    }

    private func rows(_ raws: [Int], aux: Int? = nil) -> [SkinTempSample] {
        raws.enumerated().map { SkinTempSample(ts: t0 + $0.offset, raw: $0.element, aux1Raw: aux) }
    }

    private func temperature(_ samples: [SkinTempSample], _ devices: [PairedDevice]) -> Double? {
        AnalyticsEngine.skinTempFunnel(
            [SleepSession(start: t0, end: t0 + samples.count, efficiency: 0.9, stages: [], restingHR: nil, avgHRV: nil)],
            hr: samples.map { HRSample(ts: $0.ts, bpm: 55) }, skinTemp: samples,
            family: DailyAnalysis.skinTempFamily(forOwner: "s", devices: devices, samples: samples)).mean
    }

    /// Several injected temperatures, each strap generation under each registered model.
    func testANightKeepsItsTemperatureWhateverTheDeviceListSaysToday() throws {
        for celsius in [31.0, 33.5, 36.0] {
            for model in ["4.0", "5.0", "MG"] {
                let four = rows(Array(repeating: Int(celsius * 10), count: 600))
                let five = rows(Array(repeating: Int(celsius * 100), count: 600))
                XCTAssertEqual(try XCTUnwrap(temperature(four, strap(model))), celsius, accuracy: 1e-9, model)
                XCTAssertEqual(try XCTUnwrap(temperature(five, strap(model))), celsius, accuracy: 1e-9, model)
            }
        }
    }

    func testTheRowsSayWhoWroteThem() {
        XCTAssertEqual(WhoopProtocol.skinTempFamily(of: rows([335, 341, 230])), .whoop4)
        XCTAssertEqual(WhoopProtocol.skinTempFamily(of: rows([3057, 2247, 1900])), .whoop5)
        // The auxiliary channels name a 5/MG even on a cold strap.
        XCTAssertEqual(WhoopProtocol.skinTempFamily(of: rows([400, 410], aux: 210)), .whoop5)
        // Counts of the old 4.0 register, a night half and half, and no rows: nothing is claimed.
        XCTAssertNil(WhoopProtocol.skinTempFamily(of: rows([826, 1290, 2047])))
        XCTAssertNil(WhoopProtocol.skinTempFamily(of: rows([335, 3350])))
        XCTAssertNil(WhoopProtocol.skinTempFamily(of: []))
    }

    /// Rows that say nothing keep the registered model, and no temperature comes out of the wrong scale.
    func testUndecidedRowsNeverInventATemperature() {
        let old = rows(Array(repeating: 826, count: 600))
        XCTAssertEqual(DailyAnalysis.skinTempFamily(forOwner: "s", devices: strap("4.0"), samples: old), .whoop4)
        XCTAssertEqual(DailyAnalysis.skinTempFamily(forOwner: "s", devices: strap("5.0"), samples: old), .whoop5)
        for devices in [strap("4.0"), strap("5.0"), []] { XCTAssertNil(temperature(old, devices)) }
    }

    func testADeviceOfAnotherBrandKeepsItsScale() {
        let samples = rows([335, 341, 338])
        XCTAssertEqual(DailyAnalysis.skinTempFamily(forOwner: "s", devices: strap("Ring", brand: "Oura"),
                                                    samples: samples), .whoop5)
    }

    func testTheLogSpeaksOnlyWhenRowsAndDeviceListDisagreeOrNothingDecides() throws {
        func line(_ s: [SkinTempSample], _ d: [PairedDevice]) -> String? {
            DailyAnalysis.skinTempFamilyLine(day: "2026-12-01", owner: "s", devices: d, samples: s)
        }
        XCTAssertNil(line(rows([335, 341]), strap("4.0")))
        XCTAssertNil(line(rows([3350, 3410]), strap("5.0")))
        XCTAssertNil(line(rows([826, 1290]), strap("4.0")))
        XCTAssertNil(line([], []))
        XCTAssertTrue(try XCTUnwrap(line(rows([335, 341]), strap("5.0"))).contains("read as whoop4"))
        XCTAssertTrue(try XCTUnwrap(line(rows([826, 1290]), [])).contains("neither"))
    }
}
