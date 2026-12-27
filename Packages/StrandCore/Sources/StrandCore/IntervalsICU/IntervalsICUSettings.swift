import Foundation
import StrandImport

/// The four things Forge can do with an intervals.icu account (docs/fork/intervals-icu/PLAN.md).
public enum IntervalsICUDirection: String, CaseIterable, Codable, Sendable {
    /// Wellness up: one record per day.
    case wellness
    /// Workouts up as FIT files.
    case upload
    /// Activities down into the activity-file import.
    case download
    /// Planned workouts down as interval templates.
    case plan
}

/// When a direction runs: on its own (wellness every morning after the analysis, a workout after it is saved, the
/// downloads with the daily refresh) or only when the wearer presses its button. The button is the default.
public enum IntervalsICUMode: String, CaseIterable, Codable, Sendable {
    case automatic
    case onButton
}

/// The wearer's intervals.icu choices. Not secret: the API key is never here (Keychain on Apple, the encrypted store
/// the Hevy key uses on Android; the host hands it in as `IntervalsICUCredentials`). Stored the way Hevy keeps its
/// status: UserDefaults on Apple (`load(_:)` and `save(to:)`), on Android as JSON in the host's SharedPreferences,
/// passed to and from the core (`CoreIntervalsICU`). Decoding is lenient: a key missing from an older copy keeps its
/// default, so a new switch never resets the others.
public struct IntervalsICUSettings: Codable, Equatable, Sendable {
    /// The wearer's athlete id (intervals.icu Settings, Developer Settings), for example `i12345`.
    public var athleteID: String
    /// Which directions the wearer left on. All four by default; nothing runs before a key is connected.
    public var enabled: [String: Bool]
    /// How each direction runs, by `IntervalsICUDirection` raw value.
    public var modes: [String: String]
    /// The wellness switches, by wire name (`IntervalsICUWellnessField`).
    public var wellnessFields: [String: Bool]
    /// Whether Forge puts the planned sessions on the wearer's intervals.icu calendar (`IntervalsICUPlanOut`). Off
    /// until the wearer switches it on: it is the one thing that writes into a plan they may share with a coach.
    public var sendsPlannedSessions: Bool

    public init(athleteID: String = "", enabled: [String: Bool] = [:], modes: [String: String] = [:],
                wellnessFields: [String: Bool] = [:], sendsPlannedSessions: Bool = false) {
        self.athleteID = athleteID; self.enabled = enabled; self.modes = modes; self.wellnessFields = wellnessFields
        self.sendsPlannedSessions = sendsPlannedSessions
    }

    private enum CodingKeys: String, CodingKey { case athleteID, enabled, modes, wellnessFields, sendsPlannedSessions }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        athleteID = (try? c.decodeIfPresent(String.self, forKey: .athleteID)) ?? ""
        enabled = (try? c.decodeIfPresent([String: Bool].self, forKey: .enabled)) ?? [:]
        modes = (try? c.decodeIfPresent([String: String].self, forKey: .modes)) ?? [:]
        wellnessFields = (try? c.decodeIfPresent([String: Bool].self, forKey: .wellnessFields)) ?? [:]
        sendsPlannedSessions = (try? c.decodeIfPresent(Bool.self, forKey: .sendsPlannedSessions)) ?? false
    }

    public func isEnabled(_ direction: IntervalsICUDirection) -> Bool { enabled[direction.rawValue] ?? true }

    public mutating func setEnabled(_ on: Bool, _ direction: IntervalsICUDirection) {
        enabled[direction.rawValue] = on
    }

    public func mode(_ direction: IntervalsICUDirection) -> IntervalsICUMode {
        modes[direction.rawValue].flatMap(IntervalsICUMode.init(rawValue:)) ?? .onButton
    }

    public mutating func setMode(_ mode: IntervalsICUMode, _ direction: IntervalsICUDirection) {
        modes[direction.rawValue] = mode.rawValue
    }

    public func isOn(_ field: IntervalsICUWellnessField) -> Bool {
        wellnessFields[field.rawValue] ?? field.isOnByDefault
    }

    public mutating func setOn(_ on: Bool, _ field: IntervalsICUWellnessField) {
        wellnessFields[field.rawValue] = on
    }

    /// The wellness fields switched on, in wire order.
    public var wellnessFieldsOn: [IntervalsICUWellnessField] { IntervalsICUWellnessField.allCases.filter(isOn) }

    /// Every switch spelled out with its effective value, unknown keys dropped: what a host shows and stores.
    public var normalized: IntervalsICUSettings {
        IntervalsICUSettings(
            athleteID: athleteID.trimmingCharacters(in: .whitespacesAndNewlines),
            enabled: Dictionary(uniqueKeysWithValues: IntervalsICUDirection.allCases.map { ($0.rawValue, isEnabled($0)) }),
            modes: Dictionary(uniqueKeysWithValues: IntervalsICUDirection.allCases.map { ($0.rawValue, mode($0).rawValue) }),
            wellnessFields: Dictionary(uniqueKeysWithValues: IntervalsICUWellnessField.allCases.map { ($0.rawValue, isOn($0)) }),
            sendsPlannedSessions: sendsPlannedSessions)
    }

    /// The key Apple stores the JSON under.
    public static let defaultsKey = "intervalsICU.settings"

    public static func load(_ defaults: UserDefaults = .standard) -> IntervalsICUSettings {
        decode(defaults.data(forKey: defaultsKey)) ?? IntervalsICUSettings()
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(encoded, forKey: Self.defaultsKey)
    }

    /// Nil for missing or unreadable data.
    public static func decode(_ data: Data?) -> IntervalsICUSettings? {
        data.flatMap { try? JSONDecoder().decode(IntervalsICUSettings.self, from: $0) }
    }

    public var encoded: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(normalized)) ?? Data("{}".utf8)
    }
}

/// How one direction last went: shown on the settings page, and the inbox speaks only when a failure has lasted
/// `IntervalsICUStatus.inboxAfterSeconds`.
public struct IntervalsICUDirectionStatus: Codable, Equatable, Sendable {
    /// Unix seconds of the last run that ended without error, whether or not it moved anything: "Last checked".
    public var lastSuccessAt: Int?
    /// Unix seconds of the last run that moved something (days sent, workouts uploaded, ...): "Last sent". A run
    /// that found nothing to send leaves it where it was.
    public var lastSentAt: Int?
    /// Unix seconds of the last run, whatever its outcome.
    public var lastAttemptAt: Int?
    /// The last failure (`IntervalsICUError` raw value), cleared by a success.
    public var lastError: String?
    /// When the current run of failures began; nil while things work.
    public var failingSince: Int?
    /// What the last successful run moved (days sent, workouts uploaded, ...).
    public var lastCount: Int?
    /// What the last successful run of workouts up or activities down left out, by reason
    /// (`IntervalsICUWorkoutExport.Refusal`, `IntervalsICUActivityImport.SkipReason`) and count; nil for the other
    /// directions and before the first such run.
    public var lastSkipped: [String: Int]?
    /// What that run tried and could not move, by reason (`IntervalsICUError` raw value or an import failure) and
    /// count; tried again on a later run.
    public var lastFailed: [String: Int]?

    public init(lastSuccessAt: Int? = nil, lastSentAt: Int? = nil, lastAttemptAt: Int? = nil,
                lastError: String? = nil, failingSince: Int? = nil, lastCount: Int? = nil,
                lastSkipped: [String: Int]? = nil, lastFailed: [String: Int]? = nil) {
        self.lastSuccessAt = lastSuccessAt; self.lastSentAt = lastSentAt; self.lastAttemptAt = lastAttemptAt
        self.lastError = lastError; self.failingSince = failingSince; self.lastCount = lastCount
        self.lastSkipped = lastSkipped; self.lastFailed = lastFailed
    }

    private enum CodingKeys: String, CodingKey {
        case lastSuccessAt, lastSentAt, lastAttemptAt, lastError, failingSince, lastCount, lastSkipped, lastFailed
    }

    /// Lenient, as the rest of the status: a copy from before `lastSentAt` existed takes it from its last success
    /// when that run moved something.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lastSuccessAt = try? c.decodeIfPresent(Int.self, forKey: .lastSuccessAt)
        lastAttemptAt = try? c.decodeIfPresent(Int.self, forKey: .lastAttemptAt)
        lastError = try? c.decodeIfPresent(String.self, forKey: .lastError)
        failingSince = try? c.decodeIfPresent(Int.self, forKey: .failingSince)
        lastCount = try? c.decodeIfPresent(Int.self, forKey: .lastCount)
        lastSkipped = try? c.decodeIfPresent([String: Int].self, forKey: .lastSkipped)
        lastFailed = try? c.decodeIfPresent([String: Int].self, forKey: .lastFailed)
        if c.contains(.lastSentAt) {
            lastSentAt = try? c.decodeIfPresent(Int.self, forKey: .lastSentAt)
        } else {
            lastSentAt = (lastCount ?? 0) > 0 ? lastSuccessAt : nil
        }
    }
}

/// The status of all four directions. Presentation state, stored beside the settings and not in the database, so a
/// "forget" of the ledger does not depend on it.
public struct IntervalsICUStatus: Codable, Equatable, Sendable {
    public var wellness: IntervalsICUDirectionStatus
    public var upload: IntervalsICUDirectionStatus
    public var download: IntervalsICUDirectionStatus
    public var plan: IntervalsICUDirectionStatus

    /// A failing automatic run reaches the inbox only once it has kept failing this long (PLAN.md: three days).
    public static let inboxAfterSeconds = 3 * 86_400

    public init(wellness: IntervalsICUDirectionStatus = .init(), upload: IntervalsICUDirectionStatus = .init(),
                download: IntervalsICUDirectionStatus = .init(), plan: IntervalsICUDirectionStatus = .init()) {
        self.wellness = wellness; self.upload = upload; self.download = download; self.plan = plan
    }

    private enum CodingKeys: String, CodingKey { case wellness, upload, download, plan }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        wellness = (try? c.decodeIfPresent(IntervalsICUDirectionStatus.self, forKey: .wellness)) ?? .init()
        upload = (try? c.decodeIfPresent(IntervalsICUDirectionStatus.self, forKey: .upload)) ?? .init()
        download = (try? c.decodeIfPresent(IntervalsICUDirectionStatus.self, forKey: .download)) ?? .init()
        plan = (try? c.decodeIfPresent(IntervalsICUDirectionStatus.self, forKey: .plan)) ?? .init()
    }

    public subscript(direction: IntervalsICUDirection) -> IntervalsICUDirectionStatus {
        get {
            switch direction {
            case .wellness: return wellness
            case .upload: return upload
            case .download: return download
            case .plan: return plan
            }
        }
        set {
            switch direction {
            case .wellness: wellness = newValue
            case .upload: upload = newValue
            case .download: download = newValue
            case .plan: plan = newValue
            }
        }
    }

    /// A run of `direction` that ended well at `now`, having moved `count` things. `summary` (workouts up,
    /// activities down) keeps what it left out and what failed, counted by reason.
    public mutating func recordSuccess(_ direction: IntervalsICUDirection, count: Int, now: Int,
                                       summary: IntervalsICUTransferSummary? = nil) {
        self[direction] = IntervalsICUDirectionStatus(
            lastSuccessAt: now, lastSentAt: count > 0 ? now : self[direction].lastSentAt, lastAttemptAt: now,
            lastError: nil, failingSince: nil, lastCount: count,
            lastSkipped: summary.map { Self.counted($0.skipped) }, lastFailed: summary.map { Self.counted($0.failed) })
    }

    /// The directions in `changes` replaced by theirs (`IntervalsICUSync.statusChanges`), the others kept.
    public mutating func apply(_ changes: [IntervalsICUDirection: IntervalsICUDirectionStatus]) {
        for (direction, entry) in changes { self[direction] = entry }
    }

    private static func counted(_ items: [IntervalsICUTransferSummary.Item]) -> [String: Int] {
        items.reduce(into: [:]) { $0[$1.reason, default: 0] += 1 }
    }

    /// A run of `direction` that failed at `now`. The start of the failing stretch is kept, not moved.
    public mutating func recordFailure(_ direction: IntervalsICUDirection, error: IntervalsICUError, now: Int) {
        var entry = self[direction]
        entry.lastAttemptAt = now
        entry.lastError = error.rawValue
        entry.failingSince = entry.failingSince ?? now
        self[direction] = entry
    }

    /// Whether the inbox should mention `direction`: it has been failing for at least three days.
    public func needsInbox(_ direction: IntervalsICUDirection, now: Int) -> Bool {
        guard let since = self[direction].failingSince else { return false }
        return now - since >= Self.inboxAfterSeconds
    }

    public static let defaultsKey = "intervalsICU.status"

    public static func load(_ defaults: UserDefaults = .standard) -> IntervalsICUStatus {
        decode(defaults.data(forKey: defaultsKey)) ?? IntervalsICUStatus()
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(encoded, forKey: Self.defaultsKey)
    }

    /// Reads the stored status, applies `changes` and stores it again: what a run saves, so two runs that end close
    /// together each keep the directions they recorded. Returns the status now stored. Call it without suspending
    /// in between (on Apple, on the main actor), so the read and the write are one step.
    @discardableResult
    public static func saveChanges(_ changes: [IntervalsICUDirection: IntervalsICUDirectionStatus],
                                   defaults: UserDefaults = .standard) -> IntervalsICUStatus {
        var stored = load(defaults)
        stored.apply(changes)
        stored.save(to: defaults)
        return stored
    }

    public static func decode(_ data: Data?) -> IntervalsICUStatus? {
        data.flatMap { try? JSONDecoder().decode(IntervalsICUStatus.self, from: $0) }
    }

    public var encoded: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)) ?? Data("{}".utf8)
    }

    /// Forget everything (disconnect).
    public static func reset(_ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: defaultsKey)
        defaults.removeObject(forKey: IntervalsICUSettings.defaultsKey)
        defaults.removeObject(forKey: IntervalsICUDirectionStatus.planOutDefaultsKey)
    }
}
