import Foundation

/// Whether the values of a chart rise, fall or do neither, for the sentence a screen reader says about it.
///
/// The Mann-Kendall test (Mann 1945, Econometrica 13:245-259; Kendall, "Rank Correlation Methods"): it counts how many
/// pairs of values go up and how many go down, so one outlier at either end cannot name a direction the way "last minus
/// first" does. A direction is named only where the count would be unusual without one (two-sided 5 %).
///
/// The test expects independent readings; a smoothed line or a running total is not, so there it names a direction
/// sooner. That suits a description of what is drawn. It is not a finding, and nothing scores with it.
public enum SeriesDirection: String, Sendable {
    case rising, falling, unclear

    /// Fewer values than this can never reach the 5 % line, so nothing is said about them.
    public static let minimumCount = 5
    /// Longer series are averaged down to this many stretches first: the pairs grow with the square of the count.
    /// An assumption about cost, not from a source; at 200 the shape of a year is still there.
    static let maximumCount = 200

    /// The direction of `values` in the order given, nil with too few of them.
    public static func read(_ values: [Double]) -> SeriesDirection? {
        let v = condensed(values.filter(\.isFinite))
        let n = v.count
        guard n >= minimumCount else { return nil }
        var score = 0
        for i in 0..<(n - 1) {
            for j in (i + 1)..<n { score += v[j] > v[i] ? 1 : v[j] < v[i] ? -1 : 0 }
        }
        // Equal values make the count less certain; each group of them takes its share off the variance.
        func share(_ t: Int) -> Double { Double(t * (t - 1) * (2 * t + 5)) }
        let ties = Dictionary(grouping: v, by: { $0 }).values.map { share($0.count) }.reduce(0, +)
        let variance = (share(n) - ties) / 18
        guard variance > 0, score != 0 else { return .unclear }
        let z = Double(score - score.signum()) / variance.squareRoot()
        return z > 1.96 ? .rising : z < -1.96 ? .falling : .unclear
    }

    private static func condensed(_ v: [Double]) -> [Double] {
        guard v.count > maximumCount else { return v }
        return (0..<maximumCount).map { i in
            let part = v[(i * v.count / maximumCount)..<((i + 1) * v.count / maximumCount)]
            return part.reduce(0, +) / Double(part.count)
        }
    }
}
