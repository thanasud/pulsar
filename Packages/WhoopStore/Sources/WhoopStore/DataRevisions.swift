import Foundation
import GRDB

/// One change counter per kind of stored data: a screen or a cached derivation keys on the kinds it reads, so
/// it is computed again only when one of them changed, not on every strap sync.
///
/// Counted by the store itself (`DataRevisionObserver`), from every committed write, so no write path can forget
/// to report one and both platforms see the same counters. The counters start at zero with each open of the
/// store and only grow; a value means "changed since", never a count of rows. Raw sample streams (heart rate,
/// R-R, motion, the optical waveforms) are left out on purpose: they reach a screen only through the derived
/// rows below, which are counted when the analysis writes them.
public struct DataRevisions: Hashable, Sendable {
    public var sleep = 0
    public var workouts = 0
    public var strength = 0
    public var soreness = 0
    public var daily = 0
    public var body = 0
    public var food = 0
    public var energy = 0
    public var series = 0
    public var journal = 0
    public var profile = 0

    public init() {}

    public enum Kind: String, CaseIterable, Sendable {
        case sleep, workouts, strength, soreness, daily, body, food, energy, series, journal, profile

        /// The name Android's screens key on (`CoreRevisions`).
        public var name: String { rawValue }
    }

    public subscript(kind: Kind) -> Int {
        get {
            switch kind {
            case .sleep: sleep
            case .workouts: workouts
            case .strength: strength
            case .soreness: soreness
            case .daily: daily
            case .body: body
            case .food: food
            case .energy: energy
            case .series: series
            case .journal: journal
            case .profile: profile
            }
        }
        set {
            switch kind {
            case .sleep: sleep = newValue
            case .workouts: workouts = newValue
            case .strength: strength = newValue
            case .soreness: soreness = newValue
            case .daily: daily = newValue
            case .body: body = newValue
            case .food: food = newValue
            case .energy: energy = newValue
            case .series: series = newValue
            case .journal: journal = newValue
            case .profile: profile = newValue
            }
        }
    }

    /// The counters of some kinds only, as a key: equal while none of those kinds changed.
    public func key(_ kinds: Kind...) -> [Int] { kinds.map { self[$0] } }

    /// The kind a table's rows belong to; nil for tables no screen derives from directly.
    public static func kind(ofTable table: String) -> Kind? {
        if let exact = exactTables[table] { return exact }
        if table.hasPrefix("food") { return .food }
        // The running workout, written on every ticked set: no finished figure changes until it is saved.
        if table == "trainingWorkoutDraft" { return nil }
        if table.hasPrefix("hevy") || table.hasPrefix("lift") || table.hasPrefix("training")
            || table == "strengthExerciseMapping" || table == "intervalTemplate" || table == "studioFeedback"
            || table == "plannedDay" { return .strength }
        if table.hasPrefix("workout") { return .workouts }
        if table.hasPrefix("journal") { return .journal }
        if table.hasPrefix("whoopEnergy") || table == "whoopDailyEnergy" || table == "healthEnergyBucket"
            || table == "energyCalibrationModel" { return .energy }
        return nil
    }

    private static let exactTables: [String: Kind] = [
        // Not `sleepStateSample`: a per-second raw stream every offload batch writes (and, as a WITHOUT ROWID table,
        // invisible to the update hook on converted stores). The pass's `sleepSession` writes mark new nights.
        "sleepSession": .sleep, "dismissedSleep": .sleep,
        "liveSession": .workouts, "dismissedWorkout": .workouts, "activityCandidate": .workouts,
        "activitySuggestionAnswer": .workouts,
        "muscleRecoveryFeedback": .soreness,
        "dailyMetric": .daily, "appleDaily": .daily, "appleStepHour": .daily, "dayOwnership": .daily,
        "bodyWeightEntry": .body, "labMarker": .body,
        "metricSeries": .series,
        // What the journal's effects and patterns derive (Today's "What works"); a pass can rewrite them alone.
        "behaviourEffect": .journal, "hiddenPattern": .journal, "patternExperiment": .journal,
        "athleteProfile": .profile, "coreSetting": .profile, "goalPreferenceState": .profile,
    ]
}

/// Counts committed writes per `DataRevisions.Kind`. Runs on the store's writer queue: a change only notes its
/// kind in a set, the commit then bumps each noted counter once. A rolled-back transaction counts nothing.
final class DataRevisionObserver: TransactionObserver, @unchecked Sendable {
    private let lock = NSLock()
    private var current = DataRevisions()
    private var commitCount = 0
    private var pending = Set<DataRevisions.Kind>()
    private var kindByTable: [String: DataRevisions.Kind?] = [:]

    private var handler: (@Sendable (DataRevisions) -> Void)?

    var revisions: DataRevisions {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    /// Every commit of this store's writer, whatever table it wrote (`SharedReads`). It counts a table no kind covers,
    /// and one the update hook cannot see, because it does not depend on which rows changed.
    var commits: Int {
        lock.lock(); defer { lock.unlock() }
        return commitCount
    }

    /// Called after each commit that moved a counter, on the writer's queue: keep it short and hop elsewhere.
    func onChange(_ handler: @escaping @Sendable (DataRevisions) -> Void) {
        lock.lock(); self.handler = handler; lock.unlock()
    }

    func observes(eventsOfKind eventKind: DatabaseEventKind) -> Bool {
        kind(of: eventKind.tableName) != nil
    }

    func databaseDidChange(with event: DatabaseEvent) {
        if let kind = kind(of: event.tableName) { pending.insert(kind) }
    }

    func databaseDidCommit(_ db: Database) {
        lock.lock()
        commitCount &+= 1
        guard !pending.isEmpty else { lock.unlock(); return }
        for kind in pending { current[kind] &+= 1 }
        let now = current, notify = handler
        lock.unlock()
        pending.removeAll(keepingCapacity: true)
        notify?(now)
    }

    func databaseDidRollback(_ db: Database) {
        pending.removeAll(keepingCapacity: true)
    }

    /// Memoized per table name: `observes` runs for every statement the writer prepares.
    private func kind(of table: String) -> DataRevisions.Kind? {
        if let known = kindByTable[table] { return known }
        let kind = DataRevisions.kind(ofTable: table)
        kindByTable[table] = kind
        return kind
    }
}
