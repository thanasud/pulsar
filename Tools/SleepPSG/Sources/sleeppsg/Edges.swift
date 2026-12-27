import Foundation
import StrandAnalytics
import WhoopProtocol

// Edges — score NOOP's sleep DETECTION (where a night starts and ends, and how much of it is wake) against
// polysomnography, where every other section of this tool scores staging inside a window handed to it.
//
// The question it answers is the one a tester asked with a WHOOP 4.0: "wake-ups are missed and the morning
// wake time trails by 10 to 15 minutes; lying in bed reading counts as sleep". Detection sets a night's edges
// from wrist stillness, so a wearer who lies still awake reads asleep. A lab night is the hardest case for
// that: the subject lies in the dark wired to a PSG, still, before sleep and after the final awakening.
//
// What it runs: `SleepStager.detectSleep`, the shipped entry point, over the subject's streams from
// `padBeforeSec` before lights-out to `padAfterSec` after lights-on, as the app hands a day to it (Wearanize+
// records only the lab night, so there the window starts at lights-out). Motion is one gravity vector per
// second, the rate both strap families bank (a WHOOP 4.0 stores one row a second since #104). With
// `EDGES_1MIN=1` it is also replayed at one mean vector per minute; that row is a stress test, not a strap:
// it loses hours of sleep on both sets, the opposite of what 4.0 wearers report.
// Truth is the PSG hypnogram on its own 30 s grid. NOOP calls an epoch asleep when it lies inside an accepted
// session and its stage is not wake; everything else, including time outside every session, is awake.
// Epochs the lab did not score are left out.
//
// Metrics, per night, all on the scored window only:
//   onset error   NOOP's first asleep epoch − the lab's first sleep epoch (minutes; + = NOOP late)
//   final error   NOOP's last asleep epoch − the lab's last sleep epoch (minutes; + = NOOP late)
//   wake error    NOOP's awake share − the lab's awake share (points; − = NOOP misses wake)
//   tst error     NOOP's asleep minutes − the lab's (minutes)
// The calm-sleeper guard agreed on 2026-11-26 is printed for every variant against the incumbent. Its "1 in 30
// over-called" limit was set for staging; detection already exceeds it (8 of 88 on Wearanize+), so read that
// count against the incumbent's, which is printed beside it.

struct EdgeNight {
    let id: String
    let start: Int            // first scored epoch (unix)
    let truth: [String?]
    let grav1hz: [GravitySample]
    let hr: [HRSample]
    let rr: [RRInterval]

    /// One gravity vector per minute: the mean of that minute's per-second vectors, stamped at the minute.
    /// A strap that banks one vector a minute reports a settled orientation, not one noisy instant.
    var grav1min: [GravitySample] {
        var out: [GravitySample] = []
        var minute = Int.min, sx = 0.0, sy = 0.0, sz = 0.0, n = 0.0
        func flush() { if n > 0 { out.append(GravitySample(ts: minute * 60, x: sx / n, y: sy / n, z: sz / n)) } }
        for g in grav1hz {
            let m = g.ts / 60
            if m != minute { flush(); minute = m; sx = 0; sy = 0; sz = 0; n = 0 }
            sx += g.x; sy += g.y; sz += g.z; n += 1
        }
        flush()
        return out
    }
}

struct EdgeScore {
    let id: String
    let onsetErrMin: Double?
    let finalErrMin: Double?
    let wakeErrPts: Double
    let tstErrMin: Double
    let labWakePct: Double
    let noopWakePct: Double
    let wakeSens: Double?     // share of lab-wake epochs NOOP calls awake
    let sleepSpec: Double?    // share of lab-sleep epochs NOOP calls asleep
}

enum Edges {
    static let padBeforeSec = 6 * 3600
    static let padAfterSec = 2 * 3600

    static func load(root: String, id: String) -> EdgeNight? {
        let labelRows = SleepAccel.readRows((root as NSString)
            .appendingPathComponent("labels/\(id)_labeled_sleep.txt"), expecting: 2)
        var byEpoch: [Int: String] = [:]
        var minT = Int.max, maxT = Int.min
        for r in labelRows {
            let t = Int((r[0] / 30.0).rounded()) * 30
            guard let stage = SleepAccel.stageForCode(Int(r[1].rounded())) else { continue }
            byEpoch[t] = stage
            minT = min(minT, t); maxT = max(maxT, t)
        }
        guard minT != Int.max else { return nil }
        let n = (maxT + 30 - minT) / 30
        var truth = [String?](repeating: nil, count: n)
        for (t, s) in byEpoch { truth[(t - minT) / 30] = s }
        let lo = minT - padBeforeSec, hi = maxT + 30 + padAfterSec
        let base = SleepAccel.timeBase
        let hr = SleepAccel.readRows((root as NSString).appendingPathComponent("heart_rate/\(id)_heartrate.txt"),
                                     expecting: 2)
            .compactMap { r -> HRSample? in
                let bpm = Int(r[1].rounded()), sec = SleepAccel.wholeSecond(r[0])
                guard bpm > 0, bpm < 300, sec >= lo, sec < hi else { return nil }
                return HRSample(ts: base + sec, bpm: bpm)
            }.sorted { $0.ts < $1.ts }
        let grav = SleepAccel.readAccelerationPerSecond((root as NSString)
            .appendingPathComponent("motion/\(id)_acceleration.txt"), loSec: lo, hiSec: hi)
        let rr = SleepAccel.readRows((root as NSString).appendingPathComponent("rr/\(id)_rr.txt"), expecting: 2)
            .compactMap { r -> RRInterval? in
                let ms = Int(r[1].rounded()), sec = SleepAccel.wholeSecond(r[0])
                guard ms >= 250, ms <= 2500, sec >= lo, sec < hi else { return nil }
                return RRInterval(ts: base + sec, rrMs: ms)
            }.sorted { $0.ts < $1.ts }
        guard grav.count > 100, hr.count > 30 else { return nil }
        return EdgeNight(id: id, start: base + minT, truth: truth, grav1hz: grav, hr: hr, rr: rr)
    }

    /// NOOP's asleep flag per scored epoch for one detection result.
    static func asleepFlags(_ sessions: [SleepSession], night: EdgeNight) -> [Bool] {
        // An epoch counts as asleep when its midpoint lies inside an accepted session and inside a stage
        // segment that is not wake.
        let asleep = sessions.flatMap { s in
            s.stages.filter { !SleepStageVocabulary.isWake($0.stage) }
                .map { (max($0.start, s.start), min($0.end, s.end)) }
        }
        return (0..<night.truth.count).map { i in
            let mid = night.start + i * 30 + 15
            return asleep.contains { mid >= $0.0 && mid < $0.1 }
        }
    }

    static func score(_ night: EdgeNight, flags: [Bool]) -> EdgeScore {
        var labAsleep = 0, noopAsleep = 0, scored = 0
        var labWake = 0, labWakeCaught = 0, labSleep = 0, labSleepCaught = 0
        var labFirst: Int?, labLast: Int?, noopFirst: Int?, noopLast: Int?
        for (i, t) in night.truth.enumerated() {
            guard let t else { continue }
            scored += 1
            let lab = t != "wake"
            if lab { labAsleep += 1; labSleep += 1; if flags[i] { labSleepCaught += 1 }
                if labFirst == nil { labFirst = i }; labLast = i
            } else { labWake += 1; if !flags[i] { labWakeCaught += 1 } }
            if flags[i] { noopAsleep += 1; if noopFirst == nil { noopFirst = i }; noopLast = i }
        }
        let labWakePct = 100.0 * Double(scored - labAsleep) / Double(max(scored, 1))
        let noopWakePct = 100.0 * Double(scored - noopAsleep) / Double(max(scored, 1))
        func diff(_ a: Int?, _ b: Int?) -> Double? { (a != nil && b != nil) ? Double(a! - b!) * 0.5 : nil }
        return EdgeScore(id: night.id,
                         onsetErrMin: diff(noopFirst, labFirst),
                         finalErrMin: diff(noopLast, labLast),
                         wakeErrPts: noopWakePct - labWakePct,
                         tstErrMin: Double(noopAsleep - labAsleep) * 0.5,
                         labWakePct: labWakePct, noopWakePct: noopWakePct,
                         wakeSens: labWake > 0 ? Double(labWakeCaught) / Double(labWake) : nil,
                         sleepSpec: labSleep > 0 ? Double(labSleepCaught) / Double(labSleep) : nil)
    }

    typealias Variant = (name: String, run: (EdgeNight, [GravitySample]) -> [SleepSession])

    static func run(root: String, ids: [String], variants: [Variant]) {
        var nights = [EdgeNight?](repeating: nil, count: ids.count)
        nights.withUnsafeMutableBufferPointer { buf in
            let out = buf
            DispatchQueue.concurrentPerform(iterations: ids.count) { i in out[i] = load(root: root, id: ids[i]) }
        }
        let ns = nights.compactMap { $0 }
        print("\nEDGES — detection against PSG. root=\(root) nights=\(ns.count) of \(ids.count) "
              + "(rr on \(ns.filter { !$0.rr.isEmpty }.count))")
        for motion in (ProcessInfo.processInfo.environment["EDGES_1MIN"] != nil ? ["1hz", "1min"] : ["1hz"]) {
            var baseline: [EdgeScore]?
            for v in variants {
                let scores = ns.map { n -> EdgeScore in
                    let g = motion == "1hz" ? n.grav1hz : n.grav1min
                    return score(n, flags: asleepFlags(v.run(n, g), night: n))
                }
                report(motion: motion, name: v.name, scores, baseline: baseline)
                if baseline == nil { baseline = scores }
                if ProcessInfo.processInfo.environment["EDGES_PER_NIGHT"] != nil {
                    for s in scores {
                        print(String(format: "    %@ onset %+6.1f final %+6.1f wake lab %5.1f noop %5.1f tst %+6.1f",
                                     s.id, s.onsetErrMin ?? .nan, s.finalErrMin ?? .nan,
                                     s.labWakePct, s.noopWakePct, s.tstErrMin))
                    }
                }
            }
        }
    }

    static func report(motion: String, name: String, _ s: [EdgeScore], baseline: [EdgeScore]?) {
        let onset = s.compactMap(\.onsetErrMin), final = s.compactMap(\.finalErrMin)
        let wakeErr = s.map(\.wakeErrPts), tst = s.map(\.tstErrMin)
        let sens = s.compactMap(\.wakeSens), spec = s.compactMap(\.sleepSpec)
        var line = String(format: "  [%@] %-18@ onset med %+5.1f mae %5.1f | final med %+5.1f mae %5.1f | "
                          + "wake err mean %+5.1f mae %4.1f pts (lab %4.1f%%) | tst err %+6.1f mae %5.1f min | wakeSens %4.1f%% sleepSpec %4.1f%%",
                          motion, name, median(onset), mae(onset), median(final), mae(final),
                          mean(wakeErr), mae(wakeErr), mean(s.map(\.labWakePct)), mean(tst), mae(tst),
                          100 * mean(sens), 100 * mean(spec))
        if let b = baseline {
            // The agreed guard (2026-11-26): calm sleepers (<6 % lab wake) gain at most 1 point of mean wake
            // error; at most 1 in 30 nights is over-called by more than 5 points of wake against the baseline.
            let pairs = zip(s, b).filter { $0.1.labWakePct < 6 }
            let calmDelta = mean(pairs.map { abs($0.0.wakeErrPts) }) - mean(pairs.map { abs($0.1.wakeErrPts) })
            // Over-called is counted against the lab, as section 8 counts it: NOOP's wake share more than 5
            // points above the lab's. The incumbent's own count is printed beside it.
            let over = s.filter { $0.wakeErrPts > 5 }.count
            let baseOver = b.filter { $0.wakeErrPts > 5 }.count
            let allowed = max(1, s.count / 30)
            let calmOK = pairs.isEmpty || calmDelta <= 1.0
            line += String(format: "\n      guard: calm(n=%d) |wake err| %+4.2f pts %@ ; over-called >5 pts %d (incumbent %d, allowed %d) %@",
                           pairs.count, calmDelta, calmOK ? "ok" : "FAIL", over, baseOver, allowed,
                           over <= allowed ? "ok" : "FAIL")
        }
        print(line)
    }
}
