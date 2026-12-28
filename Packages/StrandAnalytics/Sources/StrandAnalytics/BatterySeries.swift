import Foundation

/// Keeps readings no strap battery could have produced out of the SoC series. Several sources write that one
/// series, so this judges only how far the value moved in the time passed, never which source sent it. Pure.
public enum BatterySeries {

    public typealias Reading = (ts: Int, soc: Double)

    /// A step may move by this many points at any spacing, plus the per-minute rate below. The rates sit well above
    /// a real charge and a real discharge, so only a step no strap makes is caught.
    public static let slackPct: Double = 3
    public static let risePctPerMin: Double = 1.25
    public static let fallPctPerMin: Double = 0.2

    static func isImpossibleStep(from a: Reading, to b: Reading) -> Bool {
        let minutes = Double(max(0, b.ts - a.ts)) / 60
        let rise = b.soc - a.soc
        return rise > slackPct + risePctPerMin * minutes || -rise > slackPct + fallPctPerMin * minutes
    }

    /// Whether the run's last point stands out above or below both its neighbours, which fit each other.
    private static func isSpike(at run: [Reading], before point: Reading) -> Bool {
        guard run.count > 1 else { return false }
        let last = run[run.count - 1].soc, earlier = run[run.count - 2]
        return (last > max(earlier.soc, point.soc) || last < min(earlier.soc, point.soc))
            && !isImpossibleStep(from: earlier, to: point)
    }

    /// The series (oldest first) split at impossible steps, without the runs of a single point. A series with
    /// no longer run comes back whole.
    public static func cleaned(_ series: [Reading]) -> [Reading] {
        var runs: [[Reading]] = []
        for point in series {
            let last = runs.count - 1
            if last > 0, runs[last].count == 1, let before = runs[last - 1].last,
               !isImpossibleStep(from: before, to: point) {
                // Back where it was: the lone point between was the spike, and this one carries the run on.
                runs.removeLast()
                runs[last - 1].append(point)
            } else if last >= 0, let previous = runs[last].last, !isImpossibleStep(from: previous, to: point) {
                runs[last].append(point)
            } else if last >= 0, isSpike(at: runs[last], before: point) {
                // The spike was slow enough to join the run, but not to leave it.
                runs[last][runs[last].count - 1] = point
            } else {
                runs.append([point])
            }
        }
        guard runs.contains(where: { $0.count > 1 }) else { return series }
        return runs.filter { $0.count > 1 }.flatMap { $0 }
    }

    /// A reading that makes an impossible step from the last accepted one has to wait for a second one that
    /// makes a possible step from it.
    public static func isHeld(_ reading: Reading, after previous: Reading?) -> Bool {
        guard let previous else { return false }
        return isImpossibleStep(from: previous, to: reading)
    }
}
