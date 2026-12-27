import XCTest
@testable import StrandAnalytics

/// `HRVAnalyzer.successiveDiffAcf1`, the report-only successive-difference correlation readout. The
/// expected values are the textbook ones: a slow tachogram differences to ACF1 near 1, a breathing line at f cycles per beat to cos(2πf), white interval noise to −1/2 and white
/// beat-time noise to −2/3.
final class HrvDiffAcf1Tests: XCTestCase {

    /// Deterministic uniform noise in −1...1 (an LCG; quality is ample for a mean-of-thousands check).
    struct Noise {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53) * 2 - 1
        }
    }

    private func acf(_ nn: [Double]) -> Double? {
        HRVAnalyzer.successiveDiffAcf1(nn, nn.indices.map { $0 > 0 })
    }

    func testSlowTachogramIsNearOne() {
        let nn = (0..<600).map { 1000 + 40 * sin(2 * Double.pi * Double($0) / 60) }
        XCTAssertGreaterThan(acf(nn)!, 0.98)
    }

    func testBreathingLineGivesCosTwoPiF() {
        for f in [0.25, 1.0 / 3.0, 0.2] {
            let nn = (0..<3000).map { 1000 + 50 * cos(2 * Double.pi * f * Double($0)) }
            XCTAssertEqual(acf(nn)!, cos(2 * Double.pi * f), accuracy: 0.01, "f=\(f)")
        }
    }

    func testWhiteIntervalNoiseIsMinusOneHalf() {
        var r = Noise(state: 7)
        let nn = (0..<20_000).map { _ in 1000 + 40 * r.next() }
        XCTAssertEqual(acf(nn)!, -0.5, accuracy: 0.02)
    }

    func testWhiteBeatTimeNoiseIsMinusTwoThirds() {
        var r = Noise(state: 11)
        let times = (0..<20_001).map { Double($0) * 1000 + 40 * r.next() }
        let nn = (1..<times.count).map { times[$0] - times[$0 - 1] }
        XCTAssertEqual(acf(nn)!, -2.0 / 3.0, accuracy: 0.02)
    }

    /// A pair needs three adjacent beats: a gap removes the difference across it and both lag pairs that
    /// would use it. Checked against the Pearson correlation of the matched pairs, written out by hand.
    func testGapBreaksDifferencesAndPairs() {
        var r = Noise(state: 3)
        let nn = (0..<80).map { _ in 900 + 60 * r.next() }
        var contiguous = nn.indices.map { $0 > 0 }
        contiguous[40] = false
        var diffs: [Int: Double] = [:]
        for i in 1..<nn.count where contiguous[i] { diffs[i] = nn[i] - nn[i - 1] }
        let matched = (1..<nn.count).compactMap { i -> (Double, Double)? in
            guard let a = diffs[i], let b = diffs[i - 1] else { return nil }
            return (a, b)
        }
        XCTAssertEqual(diffs.count, 78)
        XCTAssertEqual(matched.count, 76)
        let curMean = matched.map { $0.0 }.reduce(0, +) / Double(matched.count)
        let prevMean = matched.map { $0.1 }.reduce(0, +) / Double(matched.count)
        var lag = 0.0, cur = 0.0, prev = 0.0
        for (a, b) in matched {
            lag += (a - curMean) * (b - prevMean)
            cur += (a - curMean) * (a - curMean)
            prev += (b - prevMean) * (b - prevMean)
        }
        let expected = lag / (cur * prev).squareRoot()
        XCTAssertEqual(HRVAnalyzer.successiveDiffAcf1(nn, contiguous)!, expected, accuracy: 1e-12)
        XCTAssertNotEqual(HRVAnalyzer.successiveDiffAcf1(nn, contiguous)!, acf(nn)!)
    }

    /// Regression: a fragmented series with plenty of differences but few lag-1 pairs. The first version
    /// averaged the lag sum over pairs and the variance over all differences, and returned −15 here.
    func testFragmentedSeriesIsNilBelowMinPairsAndBoundedAbove() {
        // 30 differences, 1 pair: beats 0-1-2 adjacent, then isolated adjacent pairs.
        var nn: [Double] = [1000, 900, 1000]
        var contiguous = [false, true, true]
        for k in 0..<28 {
            nn += [1000, k % 2 == 0 ? 1001 : 999]
            contiguous += [false, true]
        }
        XCTAssertEqual(contiguous.filter { $0 }.count, 30)
        XCTAssertNil(HRVAnalyzer.successiveDiffAcf1(nn, contiguous))

        // Any fragmentation with enough pairs stays a correlation.
        var r = Noise(state: 19)
        for keep in [0.5, 0.6, 0.75, 0.9] {
            for _ in 0..<50 {
                let n = 400
                let series = (0..<n).map { _ in 900 + 150 * r.next() }
                let flags = (0..<n).map { i in i > 0 && (r.next() + 1) / 2 < keep }
                if let v = HRVAnalyzer.successiveDiffAcf1(series, flags) {
                    XCTAssertGreaterThanOrEqual(v, -1 - 1e-12)
                    XCTAssertLessThanOrEqual(v, 1 + 1e-12)
                }
            }
        }
    }

    /// Regression: differences that belong to no pair must not move the result. A shared mean over all
    /// differences turned these 30 perfectly anticorrelated pairs from −1 into +0.98.
    func testIsolatedDifferencesDoNotMoveTheCorrelation() {
        var nn: [Double] = []
        var contiguous: [Bool] = []
        for k in 0..<30 {   // three-beat runs: differences (+a, −a), one pair each
            let a = 10.0 + Double(k)
            nn += [1000, 1000 + a, 1000]
            contiguous += [false, true, true]
        }
        XCTAssertEqual(HRVAnalyzer.successiveDiffAcf1(nn, contiguous)!, -1, accuracy: 1e-12)
        for _ in 0..<30 {   // two-beat runs: one isolated difference of +100 each, no pair
            nn += [1000, 1100]
            contiguous += [false, true]
        }
        XCTAssertEqual(HRVAnalyzer.successiveDiffAcf1(nn, contiguous)!, -1, accuracy: 1e-12)
    }

    func testNilWhenTooFewPairsOrNoSpread() {
        // n beats, no gaps -> n-2 pairs.
        let short = (0..<(HRVAnalyzer.minAcf1Pairs + 1)).map { 1000 + Double($0 % 3) * 10 }
        XCTAssertNil(acf(short), "29 pairs")
        XCTAssertNotNil(acf(short + [1010]), "30 pairs")
        XCTAssertNil(acf(Array(repeating: 1000, count: 100)), "no spread")
        XCTAssertNil(acf([]))
        let alternating = (0..<100).map { 1000.0 + Double($0 % 2) * 10 }
        XCTAssertNil(HRVAnalyzer.successiveDiffAcf1(alternating,
                                                    alternating.indices.map { $0 % 2 == 1 }),
                     "differences but no two adjacent ones")
    }
}
