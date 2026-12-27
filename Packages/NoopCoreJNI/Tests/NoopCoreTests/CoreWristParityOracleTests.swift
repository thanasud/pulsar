import Foundation
import XCTest
import StrandAnalytics
@testable import NoopCore

/// Android's JVM tests run without the shared core, so they drive the wrist alerts' timers with hand-written copies of
/// the core's answers (`FakeWristDecider`, `FakeRepeatRules` in `android/app/src/test/java/com/noop/notif/`). These
/// oracles pin those copies to the core: `CoreWrist.run` over a spread of `wrist.decide`, `wrist.plan` and
/// `wrist.step` inputs, written to `android/app/src/test/resources/core_parity/`, where `CoreParityTest.kt` asks the
/// copies the same questions. Rewrite with `NOOP_WRITE_PARITY=1 swift test --filter CoreWristParity`.
///
/// `wrist.call` has no oracle: no Kotlin copy of the call rule exists (the JVM tests never reach it), so there is
/// nothing on the Android side to compare.
final class CoreWristParityOracleTests: XCTestCase {
    static let dir = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("android/app/src/test/resources/core_parity", isDirectory: true)

    struct Oracle {
        let name: String
        let op: String
        let inputs: [[String: Any]]
    }

    /// Every combination of the eight switches, then the cues and the post rules over a ready strap.
    static func decideInputs() -> [[String: Any]] {
        var inputs: [[String: Any]] = []
        let switches = ["master", "channelEnabled", "strapReady", "worn", "onlyWhenWorn", "quiet", "test", "hidden"]
        for bits in 0..<(1 << switches.count) {
            var input: [String: Any] = [:]
            for (i, name) in switches.enumerated() { input[name] = bits & (1 << i) != 0 }
            inputs.append(input)
        }
        let ready: [String: Any] = ["master": true, "channelEnabled": true, "strapReady": true, "onlyWhenWorn": true,
                                    "hidden": false]
        for cue in ["haptics.breathing", "haptics.targetZone", "noop_smart_alarm", "com.example.chat:messages"] {
            for quiet in [false, true] {
                for worn in [false, true] {
                    for test in [false, true] {
                        inputs.append(ready.merging(["cue": cue, "quiet": quiet, "worn": worn, "test": test]) { $1 })
                    }
                }
            }
        }
        let postFlags = ["update", "groupSummary", "ongoing", "onlyAlertOnce"]
        for bits in 0..<(1 << postFlags.count) {
            var post: [String: Any] = [:]
            for (i, name) in postFlags.enumerated() { post[name] = bits & (1 << i) != 0 }
            for worn in [false, true] {
                for test in [false, true] {
                    inputs.append(ready.merging(["post": post, "worn": worn, "quiet": true, "test": test]) { $1 })
                }
            }
        }
        return inputs
    }

    /// Each kind from each source, fresh or not, with and without dismissal, over in-range and clamped timings. Loops
    /// stay in 1...8 and the timings above zero: the only patterns Android's `BuzzPattern` can hold.
    static func planInputs() -> [[String: Any]] {
        let timings: [(loops: Int, delay: Int, timeout: Int)] = [(1, 4, 30), (8, 1, 1), (3, 16, 65), (2, 50, 10),
                                                                 (5, 4, 400)]
        var inputs: [[String: Any]] = []
        for kind in WristBuzzKind.allCases {
            for source in WristAlertSource.allCases {
                for fresh in [false, true] {
                    for dismiss in [false, true] {
                        for t in timings {
                            inputs.append(["kind": kind.rawValue, "source": source.rawValue, "fresh": fresh,
                                           "dismiss": dismiss, "loops": t.loops, "delay": t.delay,
                                           "timeout": t.timeout])
                        }
                    }
                }
            }
        }
        return inputs
    }

    /// A tick on time, late by less and more than half an interval, early, and after the forced end.
    static func stepInputs() -> [[String: Any]] {
        var inputs: [[String: Any]] = []
        let due = 10_000
        for now in [9_000, 10_000, 10_500, 11_999, 12_000, 13_000, 25_000] {
            for remaining in [-1, 0, 1, 500, 30_000] {
                for interval in [0, 1, 2_000, 4_000] {
                    for valid in [false, true] {
                        inputs.append(["dueMs": due, "nowMs": now, "remainingMs": remaining, "intervalMs": interval,
                                       "valid": valid])
                    }
                }
            }
        }
        return inputs
    }

    static let oracles = [
        Oracle(name: "CoreWrist.decide", op: "wrist.decide", inputs: decideInputs()),
        Oracle(name: "CoreWrist.plan", op: "wrist.plan", inputs: planInputs()),
        Oracle(name: "CoreWrist.step", op: "wrist.step", inputs: stepInputs()),
    ]

    static func answer(_ op: String, _ input: [String: Any]) throws -> Any {
        let json = try XCTUnwrap(CoreWrist.run(op, input), "\(op) gave no answer")
        return try JSONSerialization.jsonObject(with: Data(json.utf8))
    }

    func testEveryWristOracleMatchesTheCore() throws {
        let write = ProcessInfo.processInfo.environment["NOOP_WRITE_PARITY"] == "1"
        for oracle in Self.oracles {
            let url = Self.dir.appendingPathComponent("\(oracle.name).json")
            if write {
                let cases = try oracle.inputs.map { ["input": $0, "output": try Self.answer(oracle.op, $0)] }
                let data = try JSONSerialization.data(withJSONObject: ["function": oracle.name, "cases": cases],
                                                      options: [.prettyPrinted, .sortedKeys])
                try data.write(to: url)
                continue
            }
            let file = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            let cases = try XCTUnwrap(file["cases"] as? [[String: Any]])
            // A new input must reach the committed oracle, or Android's copies would never be asked about it.
            XCTAssertEqual(cases.compactMap { $0["input"] as? [String: Any] }.map(Self.key), oracle.inputs.map(Self.key),
                           "\(oracle.name): regenerate the oracle")
            for (i, c) in cases.enumerated() {
                let input = try XCTUnwrap(c["input"] as? [String: Any])
                XCTAssertEqual(c["output"] as? NSObject, try Self.answer(oracle.op, input) as? NSObject,
                               "\(oracle.name) case \(i)")
            }
        }
    }

    static func key(_ input: [String: Any]) -> String {
        (try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys]))
            .map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
