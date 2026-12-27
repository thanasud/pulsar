import Foundation

// SleepNeedGap.swift — one night's sleep against its need, as a signed gap in whole minutes.
//
// Pure and database-free. The Sleep page states the night in words ("1 h 12 min more than you need") and
// labels its hours-against-need ring in the same minutes; both read this one resolver so the two readouts
// cannot disagree. The tolerance is the sleep-debt ledger's own on-target band (`SleepDebt.onTargetBandMin`),
// so a night that reads "right on your need" is also one that adds no debt.

public enum SleepNeedGap: Equatable, Sendable {
    /// Within `toleranceMin` of the need either way.
    case onNeed
    /// Slept this many minutes more than the need.
    case more(minutes: Int)
    /// Slept this many minutes less than the need.
    case short(minutes: Int)

    /// Minutes either side of the need that still read as meeting it.
    public static let toleranceMin: Double = SleepDebt.onTargetBandMin

    /// The gap for one night, or nil when either figure is missing, non-positive or not finite.
    public static func resolve(asleepMin: Double, needMin: Double) -> SleepNeedGap? {
        guard asleepMin.isFinite, needMin.isFinite, asleepMin > 0, needMin > 0 else { return nil }
        let diff = asleepMin - needMin
        if abs(diff) < toleranceMin { return .onNeed }
        // From the whole minutes the page writes both figures in: 7:15 against 7:57 is 42, never 41.
        let minutes = abs(Int(asleepMin.rounded()) - Int(needMin.rounded()))
        return diff > 0 ? .more(minutes: minutes) : .short(minutes: minutes)
    }

    /// The gap as signed minutes: positive above the need, negative below, zero on it.
    public var signedMinutes: Int {
        switch self {
        case .onNeed: return 0
        case .more(let m): return m
        case .short(let m): return -m
        }
    }
}
