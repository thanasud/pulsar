import XCTest
import WhoopProtocol
import WhoopStore
import StrandAnalytics
@testable import StrandCore

/// AI-42, DX23876/noop#134: a night's HRV follows the beats and not the stand-ins, for several injected values,
/// decoded new and repaired from rows an older build stored. Synthetic v24 frames only.
final class Whoop4RRStandInNightTests: XCTestCase {
    private let device = "my-whoop"
    private let t0 = 1_790_000_100

    private struct Night { var frames: [[UInt8]]; var trueRmssd: Double }

    /// Two hours of one-second v24 records. `spread` sets the injected beat-to-beat change; every ninth interval is
    /// lost to a stand-in when `standIns` is on, as the reporter's strap does in sleep. The spreads stay where HRV's own
    /// 20 % outlier filter keeps every real beat, so what is measured is the stand-ins alone.
    private static let nights: [(mean: Double, spread: Double)] = [(960, 40), (960, 90), (610, 30), (610, 60)]

    private func night(mean: Double, spread: Double, standIns: Bool) -> Night {
        var seed: UInt64 = 0x134
        func unit() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 33) / Double(1 << 31)
        }
        var beats: [Double] = []
        var clock = 0.0, due: [Int: [(ms: Int, standIn: Bool)]] = [:]
        while clock < 7200 {
            let ms = (mean + (unit() + unit() + unit() - 1.5) * spread).rounded()
            beats.append(ms)
            clock += ms / 1000
            let lost = standIns && beats.count % 9 == 0
            due[Int(clock), default: []].append((lost ? 500 : Int(ms), lost))
        }
        let frames = (0..<7200).map { second -> [UInt8] in
            let rows = due[second] ?? []
            return syntheticV24Frame(unix: t0 + second, hr: UInt8(60_000 / mean), rr: rows.map(\.ms), flag: rows.contains { $0.standIn } ? 1 : 0)
        }
        let diffs = zip(beats.dropFirst(), beats).map { $0 - $1 }
        return Night(frames: frames, trueRmssd: (diffs.map { $0 * $0 }.reduce(0, +) / Double(diffs.count)).squareRoot())
    }

    private func streams(_ frames: [[UInt8]]) -> Streams {
        extractHistoricalStreams(frames.map { parseFrame($0, family: .whoop4) }, deviceClockRef: 0, wallClockRef: 0,
                                 family: .whoop4)
    }

    private func rmssd(_ store: WhoopStore) async throws -> Double {
        let rr = try await store.rrIntervals(deviceId: device, from: t0, to: t0 + 7200, limit: Int.max)
        return try XCTUnwrap(HRVAnalyzer.analyze(rr).rmssd)
    }

    func testHrvFollowsTheInjectedBeatsWithAndWithoutStandIns() async throws {
        for (mean, spread) in Self.nights {
            for standIns in [false, true] {
                let night = night(mean: mean, spread: spread, standIns: standIns)
                let store = try await WhoopStore.inMemory()
                try await store.insert(streams(night.frames), deviceId: device)
                let measured = try await rmssd(store)
                XCTAssertEqual(measured, night.trueRmssd, accuracy: night.trueRmssd * 0.05,
                               "mean \(mean), spread \(spread), stand-ins \(standIns)")
            }
        }
    }

    /// The same nights as an older build stored them, stand-ins among the beats: off before the repair, right after.
    func testTheRepairBringsAStoredNightBack() async throws {
        for (mean, spread) in Self.nights {
            let night = night(mean: mean, spread: spread, standIns: true)
            let store = try await WhoopStore.inMemory()
            var old = streams(night.frames)
            XCTAssertGreaterThan(old.rrStandIns.intervals.count, 700)
            old.rr = (old.rr + old.rrStandIns.intervals).sorted { $0.ts < $1.ts }
            try await store.insert(old, deviceId: device)
            let before = try await rmssd(store)
            // At a resting pulse the outlier filter already drops 500 ms; at a faster one it cannot tell.
            if mean == 610 { XCTAssertGreaterThan(before, night.trueRmssd * 1.2, "spread \(spread)") }
            let report = try await store.repairWhoop4StandInBeats()
            XCTAssertGreaterThan(Double(report.markedFromRecords), Double(old.rrStandIns.intervals.count) * 0.99)
            let after = try await rmssd(store)
            XCTAssertEqual(after, night.trueRmssd, accuracy: night.trueRmssd * 0.05, "spread \(spread)")
        }
    }
}
