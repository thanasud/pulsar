import Foundation

/// The phone's current state for the watch: every value the watch shows, already computed by the phone.
/// The watch never computes a score; it draws these numbers (or "needs more data") and nothing else.
///
/// The widget snapshots the phone already publishes for its own widgets travel as their encoded JSON
/// (`scoreSnapshot` = `WatchScoreSnapshot`, `fitness` = `FitnessWidgetSnapshot`, `goals` =
/// `GoalWidgetSnapshot`), so the watch decodes the very same types and the same builder feeds both.
/// Everything else is a small struct of its own.
public struct WatchStateBundle: Codable, Equatable, Sendable {
    public static let kind = "bundle"

    /// An evenly spaced series for a day chart (stress, heart rate): value i belongs to
    /// `start + i * step`; nil is a gap. The phone thins it to at most `maxPoints` before sending.
    public struct Trace: Codable, Equatable, Sendable {
        public static let maxPoints = 96
        public var start: Date
        public var step: TimeInterval
        public var values: [Double?]
        public init(start: Date, step: TimeInterval, values: [Double?]) {
            self.start = start
            self.step = step
            self.values = values
        }

        /// Averages neighbouring values so at most `limit` points remain; gaps stay gaps.
        public func thinned(to limit: Int = Trace.maxPoints) -> Trace {
            guard limit > 0, values.count > limit else { return self }
            let factor = Int((Double(values.count) / Double(limit)).rounded(.up))
            var out: [Double?] = []
            var i = 0
            while i < values.count {
                let chunk = values[i..<min(i + factor, values.count)].compactMap { $0 }
                out.append(chunk.isEmpty ? nil : chunk.reduce(0, +) / Double(chunk.count))
                i += factor
            }
            return Trace(start: start, step: step * Double(factor), values: out)
        }

        public var lastValue: Double? { values.last(where: { $0 != nil }) ?? nil }
    }

    /// One score day for the 7-day trend strip.
    public struct TrendDay: Codable, Equatable, Sendable {
        public var day: String
        public var charge: Double?
        public var effort: Double?
        public var rest: Double?
        public init(day: String, charge: Double?, effort: Double?, rest: Double?) {
            self.day = day
            self.charge = charge
            self.effort = effort
            self.rest = rest
        }
    }

    /// One factor behind today's Charge, as the phone names and judges it.
    public struct ChargeDriver: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var valueText: String
        /// -1 pulls Charge down, 0 neutral, +1 lifts it.
        public var direction: Int
        public init(id: String, name: String, valueText: String, direction: Int) {
            self.id = id
            self.name = name
            self.valueText = valueText
            self.direction = direction
        }
    }

    /// One stretch of last night's hypnogram.
    public struct SleepSegment: Codable, Equatable, Sendable {
        /// "awake", "light", "deep" or "rem".
        public var stage: String
        public var start: Date
        public var end: Date
        public init(stage: String, start: Date, end: Date) {
            self.stage = stage
            self.start = start
            self.end = end
        }
    }

    public struct SleepNight: Codable, Equatable, Sendable {
        public var bedtime: Date?
        public var wake: Date?
        public var segments: [SleepSegment]
        /// Sleep debt in minutes, when the phone tracks one.
        public var debtMin: Double?
        public init(bedtime: Date?, wake: Date?, segments: [SleepSegment], debtMin: Double?) {
            self.bedtime = bedtime
            self.wake = wake
            self.segments = segments
            self.debtMin = debtMin
        }
    }

    public struct Hydration: Codable, Equatable, Sendable {
        public var day: String
        public var totalMl: Double
        public var goalMl: Double?
        /// The quick amounts the wearer set on the phone.
        public var presetsMl: [Double]
        public init(day: String, totalMl: Double, goalMl: Double?, presetsMl: [Double]) {
            self.day = day
            self.totalMl = totalMl
            self.goalMl = goalMl
            self.presetsMl = presetsMl
        }
    }

    public struct CaffeineDrink: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var mg: Double
        public var symbol: String
        public init(id: String, name: String, mg: Double, symbol: String) {
            self.id = id
            self.name = name
            self.mg = mg
            self.symbol = symbol
        }
    }

    public struct Caffeine: Codable, Equatable, Sendable {
        public var day: String
        public var totalMg: Double
        /// What is still active now, as the phone's decay model says.
        public var activeMg: Double?
        public var cutoff: Date?
        public var drinks: [CaffeineDrink]
        public init(day: String, totalMg: Double, activeMg: Double?, cutoff: Date?, drinks: [CaffeineDrink]) {
            self.day = day
            self.totalMg = totalMg
            self.activeMg = activeMg
            self.cutoff = cutoff
            self.drinks = drinks
        }
    }

    public struct Momentum: Codable, Equatable, Sendable {
        public var score: Double?
        public var headline: String
        public var streakDays: Int?
        public init(score: Double?, headline: String, streakDays: Int?) {
            self.score = score
            self.headline = headline
            self.streakDays = streakDays
        }
    }

    public struct Energy: Codable, Equatable, Sendable {
        public var activeKcal: Double?
        public var totalKcal: Double?
        public var intakeKcal: Double?
        public init(activeKcal: Double?, totalKcal: Double?, intakeKcal: Double?) {
            self.activeKcal = activeKcal
            self.totalKcal = totalKcal
            self.intakeKcal = intakeKcal
        }
    }

    public struct NextSession: Codable, Equatable, Sendable {
        public var title: String
        public var symbol: String
        public var at: Date?
        public var routineId: UUID?
        public var sportKey: String?
        public init(title: String, symbol: String, at: Date?, routineId: UUID?, sportKey: String?) {
            self.title = title
            self.symbol = symbol
            self.at = at
            self.routineId = routineId
            self.sportKey = sportKey
        }
    }

    public struct Cycle: Codable, Equatable, Sendable {
        public var dayOfCycle: Int?
        public var phase: String
        public init(dayOfCycle: Int?, phase: String) {
            self.dayOfCycle = dayOfCycle
            self.phase = phase
        }
    }

    public struct Strap: Codable, Equatable, Sendable {
        public var batteryPercent: Double?
        public var connected: Bool
        public var nextAlarm: Date?
        public init(batteryPercent: Double?, connected: Bool, nextAlarm: Date?) {
            self.batteryPercent = batteryPercent
            self.connected = connected
            self.nextAlarm = nextAlarm
        }
    }

    public struct JournalQuestion: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var text: String
        /// "yesNo" or "numeric".
        public var style: String
        public var answeredYes: Bool?
        public var value: Double?
        public init(id: String, text: String, style: String, answeredYes: Bool?, value: Double?) {
            self.id = id
            self.text = text
            self.style = style
            self.answeredYes = answeredYes
            self.value = value
        }
    }

    public struct StatusOption: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var symbol: String
        public init(id: String, name: String, symbol: String) {
            self.id = id
            self.name = name
            self.symbol = symbol
        }
    }

    /// One heart-rate zone, lower bound inclusive.
    public struct Zone: Codable, Equatable, Sendable {
        public var index: Int
        public var lowerBpm: Int
        public var upperBpm: Int
        public init(index: Int, lowerBpm: Int, upperBpm: Int) {
            self.index = index
            self.lowerBpm = lowerBpm
            self.upperBpm = upperBpm
        }
    }

    public struct Profile: Codable, Equatable, Sendable {
        public var hrMax: Int?
        public var restingHr: Int?
        public var zones: [Zone]
        /// "kg" or "lb".
        public var weightUnit: String
        public var latestWeightKg: Double?
        /// "km" or "mi", as the phone shows distances. Nil from an older phone (the watch's region then decides).
        public var distanceUnit: String?
        public init(hrMax: Int?, restingHr: Int?, zones: [Zone], weightUnit: String, latestWeightKg: Double?,
                    distanceUnit: String? = nil) {
            self.hrMax = hrMax
            self.restingHr = restingHr
            self.zones = zones
            self.weightUnit = weightUnit
            self.latestWeightKg = latestWeightKg
            self.distanceUnit = distanceUnit
        }

        /// The zone a heart rate falls in, nil outside every zone or without zones.
        public func zone(forBpm bpm: Int) -> Int? {
            if let hit = zones.first(where: { bpm >= $0.lowerBpm && bpm < $0.upperBpm }) { return hit.index }
            if let top = zones.max(by: { $0.upperBpm < $1.upperBpm }), bpm >= top.upperBpm { return top.index }
            return nil
        }
    }

    /// The phone's local day the values belong to (yyyy-MM-dd).
    public var day: String
    public var generatedAt: Date

    public var scoreSnapshot: Data?
    public var fitness: Data?
    public var goals: Data?
    public var stressTrace: Trace?
    public var hrTrace: Trace?

    public var trend: [TrendDay]
    public var chargeDrivers: [ChargeDriver]
    public var sleepNight: SleepNight?
    public var hydration: Hydration?
    public var caffeine: Caffeine?
    public var mood: Int?
    public var activityStatusId: String?
    public var momentum: Momentum?
    public var energy: Energy?
    public var nextSession: NextSession?
    public var cycle: Cycle?
    public var strap: Strap?
    public var journal: [JournalQuestion]
    public var statusOptions: [StatusOption]
    public var profile: Profile?
    /// How workouts run on the watch; nil from a phone that predates the setting.
    public var workoutSettings: WatchWorkoutSettings?

    /// Revisions of the files the phone has sent, so the watch can ask for a missing one.
    public var trainingPackRevision: String?
    public var mediaRevision: String?
    /// Write ids the phone has applied lately; the watch drops them from its ledger on sight.
    public var appliedWriteIds: [UUID]

    public init(day: String, generatedAt: Date = Date(), scoreSnapshot: Data? = nil, fitness: Data? = nil,
                goals: Data? = nil, stressTrace: Trace? = nil, hrTrace: Trace? = nil, trend: [TrendDay] = [],
                chargeDrivers: [ChargeDriver] = [], sleepNight: SleepNight? = nil, hydration: Hydration? = nil,
                caffeine: Caffeine? = nil, mood: Int? = nil, activityStatusId: String? = nil,
                momentum: Momentum? = nil, energy: Energy? = nil, nextSession: NextSession? = nil,
                cycle: Cycle? = nil, strap: Strap? = nil, journal: [JournalQuestion] = [],
                statusOptions: [StatusOption] = [], profile: Profile? = nil,
                workoutSettings: WatchWorkoutSettings? = nil, trainingPackRevision: String? = nil,
                mediaRevision: String? = nil, appliedWriteIds: [UUID] = []) {
        self.day = day
        self.generatedAt = generatedAt
        self.scoreSnapshot = scoreSnapshot
        self.fitness = fitness
        self.goals = goals
        self.stressTrace = stressTrace
        self.hrTrace = hrTrace
        self.trend = trend
        self.chargeDrivers = chargeDrivers
        self.sleepNight = sleepNight
        self.hydration = hydration
        self.caffeine = caffeine
        self.mood = mood
        self.activityStatusId = activityStatusId
        self.momentum = momentum
        self.energy = energy
        self.nextSession = nextSession
        self.cycle = cycle
        self.strap = strap
        self.journal = journal
        self.statusOptions = statusOptions
        self.profile = profile
        self.workoutSettings = workoutSettings
        self.trainingPackRevision = trainingPackRevision
        self.mediaRevision = mediaRevision
        self.appliedWriteIds = appliedWriteIds
    }

    /// `updateApplicationContext` refuses payloads much above 64 KB. The phone fits the bundle under this.
    public static let contextBudgetBytes = 60_000

    /// Encodes the bundle, dropping the largest optional parts (traces first, then the fitness series,
    /// then the hypnogram) until it fits the budget. The headline numbers always survive.
    public func encodedWithinBudget(_ budget: Int = WatchStateBundle.contextBudgetBytes) throws -> Data {
        var copy = self
        let reductions: [(inout WatchStateBundle) -> Void] = [
            { $0.hrTrace = nil },
            { $0.stressTrace = nil },
            { $0.sleepNight?.segments = [] },
            { $0.fitness = nil },
            { $0.appliedWriteIds = Array($0.appliedWriteIds.suffix(50)) },
        ]
        var data = try WatchLinkCoder.encode(WatchEnvelope(kind: Self.kind, payload: copy))
        for reduce in reductions where data.count > budget {
            reduce(&copy)
            data = try WatchLinkCoder.encode(WatchEnvelope(kind: Self.kind, payload: copy))
        }
        return data
    }

    /// True when anything a complication draws differs from `other`, so the phone spends the
    /// complication-transfer budget only then.
    public func headlineDiffers(from other: WatchStateBundle?) -> Bool {
        guard let other else { return true }
        return scoreSnapshot != other.scoreSnapshot || hydration?.totalMl != other.hydration?.totalMl
            || nextSession != other.nextSession || day != other.day || goals != other.goals
            || fitness != other.fitness || stressTrace?.lastValue != other.stressTrace?.lastValue
            || sleepNight != other.sleepNight
    }
}
