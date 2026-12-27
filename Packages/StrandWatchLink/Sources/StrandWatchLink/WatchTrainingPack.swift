import Foundation
import StrandTraining

/// Everything the watch needs to run a strength session without the phone: the wearer's routines (read
/// only on the watch), the exercises they use, the newest finished workout per exercise for "last time"
/// prefills, what is planned today, and the settings the phone's logger runs with. Sent as a file when
/// its revision changes.
public struct WatchTrainingPack: Codable, Equatable, Sendable {
    public static let kind = "trainingPack"

    public struct Settings: Codable, Equatable, Sendable {
        public var weightUnit: String
        public var defaultRestSeconds: Int
        public var autoStartRest: Bool
        /// How the wearer rates a set on the phone: "rpe", "rir" or "off". Nil from an older phone (RPE).
        public var effortScale: String?
        public init(weightUnit: String, defaultRestSeconds: Int, autoStartRest: Bool, effortScale: String? = nil) {
            self.weightUnit = weightUnit
            self.defaultRestSeconds = defaultRestSeconds
            self.autoStartRest = autoStartRest
            self.effortScale = effortScale
        }
    }

    /// A cardio sport the watch offers, with the HealthKit activity raw value the phone maps it to.
    public struct CardioSport: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var symbol: String
        public var activityTypeRaw: UInt
        public var isOutdoor: Bool
        public var tracksDistance: Bool
        public init(id: String, name: String, symbol: String, activityTypeRaw: UInt, isOutdoor: Bool,
                    tracksDistance: Bool) {
            self.id = id
            self.name = name
            self.symbol = symbol
            self.activityTypeRaw = activityTypeRaw
            self.isOutdoor = isOutdoor
            self.tracksDistance = tracksDistance
        }
    }

    public var revision: String
    public var generatedAt: Date
    public var routines: [TrainingRoutine]
    public var exercises: [TrainingExercise]
    public var history: [NativeWorkout]
    public var plannedRoutineIds: [UUID]
    /// The phone's day (yyyy-MM-dd) `plannedRoutineIds` were read for. Nil from an older phone, or when nothing is
    /// planned.
    public var plannedDay: String?
    public var settings: Settings
    public var cardioSports: [CardioSport]
    /// Records, progress and the week's muscles. Nil from a phone that predates them.
    public var progress: WatchStrengthProgress?
    /// The phone's day (yyyy-MM-dd) `studioSessions` were read for. Nil from a phone that predates the Studio.
    public var studioDay: String?
    /// The active Studio plan's endurance sessions on `studioDay`, in plan order, for the guided session on the
    /// wrist (`GuidedScript`). Nil from a phone that predates them; empty when nothing is planned.
    public var studioSessions: [StudioSession]?
    /// The stored athlete profile the guided script resolves its bands from. Nil from an older phone or before
    /// the first analysis pass; the script then falls back to effort words without bands.
    public var athleteProfile: AthleteProfile?

    // The optional fields are synthesised with `decodeIfPresent` and `encodeIfPresent`: a pack from an older
    // phone decodes with them nil, an older watch ignores them, and a pack that leaves them nil encodes (and so
    // revisions) exactly as before.

    public init(revision: String, generatedAt: Date = Date(), routines: [TrainingRoutine],
                exercises: [TrainingExercise], history: [NativeWorkout], plannedRoutineIds: [UUID],
                settings: Settings, cardioSports: [CardioSport], progress: WatchStrengthProgress? = nil,
                studioDay: String? = nil, studioSessions: [StudioSession]? = nil,
                athleteProfile: AthleteProfile? = nil, plannedDay: String? = nil) {
        self.revision = revision
        self.generatedAt = generatedAt
        self.routines = routines
        self.exercises = exercises
        self.history = history
        self.plannedRoutineIds = plannedRoutineIds
        self.plannedDay = plannedDay
        self.settings = settings
        self.cardioSports = cardioSports
        self.progress = progress
        self.studioDay = studioDay
        self.studioSessions = studioSessions
        self.athleteProfile = athleteProfile
    }

    /// The Studio sessions to offer on `day`: none when the phone read them for another day (the watch is past
    /// midnight and the phone has not sent a new pack yet).
    public func studioSessions(on day: String) -> [StudioSession] {
        guard studioDay == day else { return [] }
        return studioSessions ?? []
    }

    /// The routines planned for `day`: none when the phone read them for another day. A watch away from the phone
    /// overnight offered yesterday's workout as today's.
    public func plannedRoutineIds(on day: String) -> [UUID] {
        guard let plannedDay else { return plannedRoutineIds }
        return plannedDay == day ? plannedRoutineIds : []
    }

    /// A content revision: FNV-1a 64 over the encoded pack with revision and time blanked, so the same
    /// content always gives the same revision on any platform.
    public static func revision(of pack: WatchTrainingPack) -> String {
        var copy = pack
        copy.revision = ""
        copy.generatedAt = Date(timeIntervalSince1970: 0)
        let data = (try? WatchLinkCoder.encoder().encode(copy)) ?? Data()
        return String(format: "%016llx", WatchLinkHash.fnv1a64(data))
    }

    /// The pack with its revision filled in.
    public func stamped() -> WatchTrainingPack {
        var copy = self
        copy.revision = Self.revision(of: self)
        return copy
    }
}

/// A finished workout from the watch, sent to the phone as a file. The phone stores it through the same
/// idempotent path as its own logger (`workout.id`), then acks `workout.id`.
public struct WatchCompletedWorkout: Codable, Equatable, Sendable {
    public static let kind = "completedWorkout"

    public struct Cardio: Codable, Equatable, Sendable {
        public var sportId: String
        public var distanceMeters: Double?
        public var activeKcal: Double?
        public var avgHr: Double?
        public var maxHr: Double?
        public var elevationGainMeters: Double?
        /// Recorded time, pauses left out. Nil from an older watch.
        public var durationS: Double?
        public init(sportId: String, distanceMeters: Double?, activeKcal: Double?, avgHr: Double?, maxHr: Double?,
                    elevationGainMeters: Double?, durationS: Double? = nil) {
            self.sportId = sportId
            self.distanceMeters = distanceMeters
            self.activeKcal = activeKcal
            self.avgHr = avgHr
            self.maxHr = maxHr
            self.elevationGainMeters = elevationGainMeters
            self.durationS = durationS
        }
    }

    public var id: UUID
    public var start: Date
    public var end: Date
    /// The HealthKit workout's UUID, when the session saved one, so the phone links rather than duplicates.
    public var healthKitWorkoutId: UUID?
    public var strength: NativeWorkout?
    public var cardio: Cardio?

    public init(id: UUID, start: Date, end: Date, healthKitWorkoutId: UUID?, strength: NativeWorkout?,
                cardio: Cardio?) {
        self.id = id
        self.start = start
        self.end = end
        self.healthKitWorkoutId = healthKitWorkoutId
        self.strength = strength
        self.cardio = cardio
    }
}

/// The exercise animations copied to the watch: a subset chosen by the phone, small frames, within a
/// budget, sent only after the wearer agreed on the phone.
public struct WatchMediaManifest: Codable, Equatable, Sendable {
    public static let kind = "mediaManifest"
    public static let defaultBudgetBytes = 40 * 1024 * 1024

    public struct Item: Codable, Equatable, Sendable {
        public var exerciseId: String
        public var fileName: String
        public var bytes: Int
        public var frameCount: Int
        public var frameDuration: Double
        public init(exerciseId: String, fileName: String, bytes: Int, frameCount: Int, frameDuration: Double) {
            self.exerciseId = exerciseId
            self.fileName = fileName
            self.bytes = bytes
            self.frameCount = frameCount
            self.frameDuration = frameDuration
        }
    }

    public var revision: String
    public var items: [Item]
    /// False once the pack is removed on the phone: the watch deletes its copy.
    public var enabled: Bool

    public init(revision: String, items: [Item], enabled: Bool) {
        self.revision = revision
        self.items = items
        self.enabled = enabled
    }

    public var totalBytes: Int { items.reduce(0) { $0 + $1.bytes } }

    /// Takes items in priority order until the budget is used; items that do not fit are skipped.
    public static func selecting(_ candidates: [Item], budget: Int = defaultBudgetBytes) -> [Item] {
        var used = 0
        var out: [Item] = []
        var seen = Set<String>()
        for item in candidates where !seen.contains(item.exerciseId) {
            guard used + item.bytes <= budget else { continue }
            used += item.bytes
            seen.insert(item.exerciseId)
            out.append(item)
        }
        return out
    }

    /// Files the watch holds that the manifest no longer lists.
    public func stale(stored fileNames: Set<String>) -> Set<String> {
        enabled ? fileNames.subtracting(items.map(\.fileName)) : fileNames
    }
}

/// The file format of one exercise animation on the watch: a binary property list holding the frames as
/// JPEG data, in order. The manifest item carries the frame count and the time per frame. The watch shows
/// it by cycling the frames; no GIF decoding on the wrist.
public enum WatchMediaFrames {
    public static func encode(_ frames: [Data]) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(frames)
    }

    public static func decode(_ data: Data) throws -> [Data] {
        try PropertyListDecoder().decode([Data].self, from: data)
    }
}

public enum WatchLinkHash {
    public static func fnv1a64(_ data: Data) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }
}
