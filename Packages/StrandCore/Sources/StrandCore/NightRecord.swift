import Foundation
import WhoopStore

// Analysis migration required: no. Reads what is stored about a night; changes no figure and stores nothing.

/// Where a night came from and how much of it was measured, as the Forge Sleep pages say it under the night.
///
/// The old Sleep screen said both (a source badge, "Partly recorded", "May be incomplete", the rough-stages
/// footnote); the Forge pages said neither, so a night seen in part read as a whole one and an imported night as
/// one the strap measured (review 2026-12-17). Both phones ask this, the Apple page from its night's blocks and
/// Android through the night the core hands it (`CoreRead.Night`), so the two cannot word one night differently.
/// The thresholds are the old screen's (`HypnogramCoverage.minCoverage`, and 70 % of the usual or four hours for a
/// sparse night that reads short), so the old and the new page flag the same nights.
public enum NightRecord {

    /// Where the night's stages came from, by the stored rows it was drawn from.
    public enum Source: String, Codable, Sendable {
        /// A WHOOP export the wearer imported: those figures win the day's merge.
        case whoopImport
        /// The device's own stages, stored as it sent them (a ring's hypnogram).
        case deviceStages
        /// Worked out on the phone from the strap's raw data.
        case onDevice
    }

    /// The canonical namespace a WHOOP export is stored under (`MetricResolver.whoopSource`).
    static let whoopImportId = MetricResolver.whoopSource

    /// The source of a night drawn from rows stored under `deviceIds`; nil when the rows do not say. An imported
    /// WHOOP row wins, as it wins the merge. A row an Oura ring sent carries the ring's own stages
    /// (`DeviceBrandCatalog.isOura`, by the row's id, so a WHOOP night from before a switch to the ring is not
    /// named after it). Everything else NOOP worked out from the strap's raw data.
    public static func source(deviceIds: [String?]) -> Source? {
        let ids = deviceIds.compactMap { $0 }
        guard !ids.isEmpty else { return nil }
        if ids.contains(whoopImportId) { return .whoopImport }
        if ids.contains(where: { DeviceBrandCatalog.isOura($0) }) { return .deviceStages }
        return .onDevice
    }

    /// How loudly a night staged on patchy movement is captioned.
    public enum SparseNote: String, Codable, Sendable {
        case none, subtle, prominent
    }

    /// A sparse night reads short below this share of the usual night.
    public static let sparseShortFraction = 0.70
    /// Without a usual, a sparse night reads short below this many minutes asleep.
    public static let sparseShortFloorMin = 240.0

    public struct Completeness: Equatable, Sendable {
        /// The share of the night's window with stage data, floored to a whole percent, only when it is below
        /// `HypnogramCoverage.minCoverage`; nil for a whole night or one whose coverage cannot be measured.
        public let partialPercent: Int?
        public let sparse: SparseNote
    }

    /// The share with stage data, floored, when the night is partial: 94.8 % must not print as 95 % and appear to
    /// contradict the gate that flagged it.
    public static func partialPercent(coverage: Double?) -> Int? {
        guard let coverage, coverage < HypnogramCoverage.minCoverage else { return nil }
        return Int((coverage * 100).rounded(.down))
    }

    /// The old screen's rule: a sparse night is captioned loudly only when its total reads short; a partial night
    /// already says what is missing, so beside it the sparse caption stays quiet.
    public static func sparseNote(sparse: Bool, asleepMin: Double, typicalAsleepMin: Double?,
                                  partial: Bool) -> SparseNote {
        guard sparse else { return .none }
        if partial { return .subtle }
        let short = typicalAsleepMin.map { asleepMin < sparseShortFraction * $0 } ?? (asleepMin < sparseShortFloorMin)
        return short ? .prominent : .subtle
    }

    /// Both answers for a night drawn from `group`, the bridged main-night rows.
    public static func completeness(group: [CachedSleepSession], asleepMin: Double,
                                    typicalAsleepMin: Double?) -> Completeness {
        let partial = partialPercent(coverage: HypnogramCoverage.groupFraction(group))
        return Completeness(partialPercent: partial,
                            sparse: sparseNote(sparse: group.contains { $0.stagingSparse == true },
                                               asleepMin: asleepMin, typicalAsleepMin: typicalAsleepMin,
                                               partial: partial != nil))
    }
}
