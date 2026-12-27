import Foundation
import StrandTraining

// MARK: - Training Studio: the coach's door into the engine
//
// The coach (a language model calling tools) writes Studio requests and whole Studio plans as JSON, and reads the
// engine's answers back as small JSON. This file turns the coach's JSON into the engine's types; its companion
// (`StudioCoachBridge+Render.swift`) writes the answers. Both are pure, so the iPhone's coach tools and Android's
// shell read and write the same shapes through the same code.
//
// The format is the coach's, not the stored one: weekdays by name, times as "HH:mm", paces as "m:ss", weeks numbered
// from 1, a session's content told apart by which list it carries (exercises, steps or drills). Optional fields are
// read leniently (a missing id is made, a missing length is estimated); ids and fixed options are read strictly. An
// exercise id the catalogue does not hold, or a value outside a fixed option list, is an error naming the field and
// the allowed values, never a crash and never a silent guess. The plan that comes out still passes
// `PlanValidator` before it is stored or shown, like every other plan.
//
// Analysis migration required: no. Plans are the wearer's input; nothing derived is stored or changed.
//
// Every string here is read by the coach (a language model), never shown on a screen.
// i18n: prompt

public enum StudioCoachBridge {

    // MARK: Results

    /// Why the coach's input was not accepted: one line per problem, each naming the field.
    public struct BridgeError: Error, Equatable, Sendable, CustomStringConvertible {
        public let problems: [String]
        public init(_ problems: [String]) { self.problems = problems }
        public var description: String {
            "Not accepted. Fix these and call again:\n" + problems.prefix(25).map { "- " + $0 }.joined(separator: "\n")
                + (problems.count > 25 ? "\n- and \(problems.count - 25) more" : "")
        }
    }

    /// A decoded value with the notes on what was filled in or adjusted (never an error).
    public struct Decoded<Value> {
        public var value: Value
        public let notes: [String]
    }

    /// What the decoder uses when the coach leaves a field out: the wearer's own settings.
    public struct Defaults: Sendable {
        public var today: String
        public var weekStart: TrainingWeekStart
        public var experience: TrainingExperience
        public var place: PlanIntent.Place
        /// The wearer's saved equipment (canonical ids); empty means a full gym.
        public var equipment: Set<String>

        public init(today: String, weekStart: TrainingWeekStart = .monday, experience: TrainingExperience = .beginner,
                    place: PlanIntent.Place = .gym, equipment: Set<String> = []) {
            self.today = today; self.weekStart = weekStart; self.experience = experience; self.place = place
            self.equipment = equipment
        }

        /// The first week start on or after today, the day a new plan begins unless the coach names one.
        public var startDay: String { StudioCoachBridge.weekStart(onOrAfter: today, weekStart: weekStart) }
    }

    /// The first day on or after `day` that starts a week by the wearer's setting.
    public static func weekStart(onOrAfter day: String, weekStart: TrainingWeekStart) -> String {
        guard let w = StudioDay.weekday(day) else { return day }
        let target: TrainingWeekday = weekStart == .sunday ? .sunday : .monday
        return StudioDay.add(day, (target.rawValue - w.rawValue + 7) % 7)
    }

    /// Plans longer than two years are a wish list, not a plan.
    public static let maxWeeks = 104

    // MARK: Entry points

    /// The coach's JSON text as an object.
    public static func object(json: String) -> Result<[String: Any], BridgeError> {
        guard let data = json.data(using: .utf8),
              let any = try? JSONSerialization.jsonObject(with: data),
              let object = any as? [String: Any] else {
            return .failure(BridgeError(["the input is not a JSON object"]))
        }
        return .success(object)
    }

    /// A solver request from the coach's goals and wishes (`solve_plan`). The profile and the safety limits are the
    /// wearer's, supplied by the caller, never by the coach.
    public static func decodeRequest(_ o: [String: Any], catalog: [TrainingExercise], defaults: Defaults,
                                     profile: AthleteProfile, limits: PlanLimits) -> Result<Decoded<StudioRequest>, BridgeError> {
        let r = Reader(catalog: catalog, defaults: defaults)
        let frame = r.frame(o, path: "", requireDays: true)
        let weeks = r.int(o["weeks"], "weeks", in: 4...52)
        guard r.errors.isEmpty, let frame else { return .failure(BridgeError(r.errors)) }
        let request = StudioRequest(goals: frame.goals, availability: frame.availability, setup: frame.setup,
                                    periodization: frame.periodization, profile: profile, limits: limits,
                                    startDay: frame.startDay, today: defaults.today, openEndedWeeks: weeks ?? 12)
        return .success(Decoded(value: request, notes: r.notes))
    }

    /// A whole plan the coach wrote or translated (`propose_training_plan`, `import_training_plan`).
    public static func decodePlan(_ o: [String: Any], catalog: [TrainingExercise], defaults: Defaults,
                                  origin: StudioOrigin, now: Int, id: String? = nil) -> Result<Decoded<StudioPlan>, BridgeError> {
        let r = Reader(catalog: catalog, defaults: defaults)
        r.origin = origin
        let frame = r.frame(o, path: "", requireDays: false)
        r.goalIds = Set(frame?.goals.goals.map(\.id) ?? [])

        var phases: [StudioPhase] = []
        if let list = r.array(o["phases"], "phases") {
            if list.isEmpty { r.fail("phases", "at least one phase is needed") }
            for (k, raw) in list.enumerated() {
                guard let p = r.object(raw, "phases[\(k)]") else { continue }
                if let phase = r.phase(p, path: "phases[\(k)]", fallbackId: "p\(k + 1)") { phases.append(phase) }
            }
        } else if o["phases"] == nil {
            r.fail("phases", "missing; a plan is a list of phases, each with kind, weeks and sessions")
        }
        let ids = phases.map(\.id)
        if Set(ids).count != ids.count { r.fail("phases", "two phases share an id") }
        let total = phases.reduce(0) { $0 + $1.weeks }
        if total > maxWeeks { r.fail("phases", "\(total) weeks in all; at most \(maxWeeks)") }

        var overrides: [Int: [StudioSession]] = [:]
        if let list = r.array(o["overrides"], "overrides") {
            for (k, raw) in list.enumerated() {
                let path = "overrides[\(k)]"
                guard let w = r.object(raw, path) else { continue }
                guard let week = r.int(w["week"], path + ".week", in: 1...max(1, total), required: true) else { continue }
                if overrides[week - 1] != nil { r.fail(path + ".week", "week \(week) is given twice") }
                overrides[week - 1] = r.sessions(w["sessions"], path: path + ".sessions", idPrefix: "w\(week)")
            }
        }

        let critiques = r.critiques(o["critiques"], path: "critiques")
        let strategy = r.pick(StudioStrategy.Kind.self, o["strategy"], "strategy")
        guard r.errors.isEmpty, var frame else { return .failure(BridgeError(r.errors)) }
        if frame.availability.days.isEmpty {
            frame.availability = StudioAvailability(days: derivedDays(phases.first?.template ?? []),
                                                    fixed: frame.availability.fixed)
            r.note("days: none given; taken from the first phase's sessions")
        }
        let title = r.string(o["title"]) ?? PlanSolver.title(frame.goals)
        var plan = StudioPlan(id: id ?? r.string(o["id"]) ?? "\(origin.rawValue)-\(now)", title: title,
                              goals: frame.goals, availability: frame.availability, setup: frame.setup,
                              periodization: frame.periodization, startDay: frame.startDay, phases: phases,
                              overrides: overrides, origin: origin, strategy: strategy,
                              coachNotes: r.string(o["coach_notes"] ?? o["notes"]), critiques: critiques,
                              wearerMessage: r.string(o["source_text"] ?? o["wearer_message"]), createdAt: now)
        // Checked by the rules of the engine that reads it now.
        plan.engine = StudioEngine.version
        return .success(Decoded(value: plan, notes: r.notes))
    }

    /// Targeted changes to a stored plan (`revise_training_plan`, or a solved candidate with the coach's changes).
    /// Each change names its target; one bad change rejects them all, so a plan never ends up half revised.
    public static func applyChanges(_ changes: Any?, to plan: StudioPlan, catalog: [TrainingExercise],
                                    defaults: Defaults, now: Int) -> Result<Decoded<StudioPlan>, BridgeError> {
        let r = Reader(catalog: catalog, defaults: defaults)
        r.origin = plan.origin
        r.goalIds = Set(plan.goals.goals.map(\.id))
        guard let list = r.array(changes, "changes", required: true) else { return .failure(BridgeError(r.errors)) }
        var out = plan
        for (k, raw) in list.enumerated() {
            guard let c = r.object(raw, "changes[\(k)]") else { continue }
            out = r.apply(c, to: out, path: "changes[\(k)]", now: now)
        }
        guard r.errors.isEmpty else { return .failure(BridgeError(r.errors)) }
        out.updatedAt = now
        return .success(Decoded(value: out, notes: r.notes))
    }

    /// Weekdays and minutes from a week of sessions, for a plan given without its availability (an import).
    static func derivedDays(_ sessions: [StudioSession]) -> [StudioAvailability.Day] {
        var minutes: [TrainingWeekday: Int] = [:]
        var count: [TrainingWeekday: Int] = [:]
        for s in sessions {
            if case .rest = s.content { continue }
            minutes[s.weekday, default: 0] += s.minutes
            if s.countsTowardDayLimit { count[s.weekday, default: 0] += 1 }
        }
        return minutes.keys.sorted { $0.rawValue < $1.rawValue }.map {
            StudioAvailability.Day(weekday: $0, minutes: max(minutes[$0] ?? 0, 20), allowsDouble: (count[$0] ?? 0) > 1)
        }
    }
}

// MARK: - The reader

/// Goals, week and setup: what a request and a plan share.
struct StudioFrame {
    var goals: StudioGoalStack
    var availability: StudioAvailability
    var setup: StudioSetup
    var periodization: StudioPeriodization
    var startDay: String
}

/// Reads the coach's JSON, collecting every problem with its path instead of stopping at the first.
final class StudioCoachReader {
    let defaults: StudioCoachBridge.Defaults
    let catalogIds: Set<String>
    /// Identity key by catalogue id (`ExerciseIdentity`), for the avoided list.
    let keyById: [String: String]
    var goalIds: Set<String> = []
    var origin: StudioOrigin = .coach
    private(set) var errors: [String] = []
    private(set) var notes: [String] = []

    init(catalog: [TrainingExercise], defaults: StudioCoachBridge.Defaults) {
        self.defaults = defaults
        catalogIds = Set(catalog.map(\.id))
        var keys: [String: String] = [:]
        for e in catalog where keys[e.id] == nil { keys[e.id] = ExerciseIdentity.key(e) }
        keyById = keys
    }

    func fail(_ path: String, _ message: String) { errors.append(path.isEmpty ? message : "\(path): \(message)") }
    func note(_ message: String) { notes.append(message) }

    // MARK: Scalars

    func string(_ v: Any?) -> String? {
        guard let s = v as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    func number(_ v: Any?) -> Double? {
        if let i = v as? Int { return Double(i) }
        if let d = v as? Double { return d.isFinite ? d : nil }
        if let s = v as? String { return Double(s.trimmingCharacters(in: .whitespaces)).flatMap { $0.isFinite ? $0 : nil } }
        return nil
    }

    func double(_ v: Any?, _ path: String, in range: ClosedRange<Double>, required: Bool = false) -> Double? {
        guard let v, !(v is NSNull) else {
            if required { fail(path, "missing") }
            return nil
        }
        guard let d = number(v) else { fail(path, "expected a number"); return nil }
        guard range.contains(d) else { fail(path, "\(trim(d)) is outside \(trim(range.lowerBound))...\(trim(range.upperBound))"); return nil }
        return d
    }

    func int(_ v: Any?, _ path: String, in range: ClosedRange<Int>, required: Bool = false) -> Int? {
        guard let v, !(v is NSNull) else {
            if required { fail(path, "missing") }
            return nil
        }
        guard let d = number(v), let i = Int(exactly: d.rounded()) else { fail(path, "expected a whole number"); return nil }
        guard range.contains(i) else { fail(path, "\(i) is outside \(range.lowerBound)...\(range.upperBound)"); return nil }
        return i
    }

    func bool(_ v: Any?) -> Bool? {
        if let b = v as? Bool { return b }
        if let s = v as? String { return ["true", "yes", "1"].contains(s.lowercased()) ? true : ["false", "no", "0"].contains(s.lowercased()) ? false : nil }
        return nil
    }

    func array(_ v: Any?, _ path: String, required: Bool = false) -> [Any]? {
        guard let v, !(v is NSNull) else {
            if required { fail(path, "missing") }
            return nil
        }
        guard let a = v as? [Any] else { fail(path, "expected a list"); return nil }
        return a
    }

    func object(_ v: Any?, _ path: String) -> [String: Any]? {
        guard let o = v as? [String: Any] else { fail(path, "expected an object"); return nil }
        return o
    }

    private func trim(_ d: Double) -> String {
        d == d.rounded() && abs(d) < 1e9 ? String(Int(d)) : String(d)
    }

    // MARK: Fixed options

    static func folded(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// A value of a fixed option list, matched without case, spaces, dashes or underscores ("weight_loss" is
    /// `weightLoss`). Anything else is an error that lists the allowed values.
    func pick<E: RawRepresentable & CaseIterable>(_ type: E.Type, _ v: Any?, _ path: String, required: Bool = false,
                                                  aliases: [String: E] = [:]) -> E? where E.RawValue == String {
        guard let v, !(v is NSNull) else {
            if required { fail(path, "missing; one of " + E.allCases.map(\.rawValue).joined(separator: ", ")) }
            return nil
        }
        guard let s = v as? String else { fail(path, "expected one of " + E.allCases.map(\.rawValue).joined(separator: ", ")); return nil }
        let f = Self.folded(s)
        if let a = aliases[f] { return a }
        if let e = E.allCases.first(where: { Self.folded($0.rawValue) == f }) { return e }
        fail(path, "unknown value \"\(s)\"; one of " + E.allCases.map(\.rawValue).joined(separator: ", "))
        return nil
    }

    func picks<E: RawRepresentable & CaseIterable & Equatable>(_ type: E.Type, _ v: Any?, _ path: String,
                                                   aliases: [String: E] = [:]) -> [E] where E.RawValue == String {
        guard let list = array(v, path) else { return [] }
        var out: [E] = []
        for (k, x) in list.enumerated() {
            if let e = pick(type, x, "\(path)[\(k)]", aliases: aliases), !out.contains(e) { out.append(e) }
        }
        return out
    }

    static let weekdayNames: [String: TrainingWeekday] = [
        "monday": .monday, "mon": .monday, "tuesday": .tuesday, "tue": .tuesday, "tues": .tuesday,
        "wednesday": .wednesday, "wed": .wednesday, "thursday": .thursday, "thu": .thursday, "thur": .thursday,
        "thurs": .thursday, "friday": .friday, "fri": .friday, "saturday": .saturday, "sat": .saturday,
        "sunday": .sunday, "sun": .sunday,
    ]

    func weekday(_ v: Any?, _ path: String, required: Bool = true) -> TrainingWeekday? {
        guard let v, !(v is NSNull) else {
            if required { fail(path, "missing; monday ... sunday") }
            return nil
        }
        if let s = v as? String, let w = Self.weekdayNames[Self.folded(s)] { return w }
        if let n = number(v), let i = Int(exactly: n), let w = TrainingWeekday(rawValue: i) { return w }
        fail(path, "unknown weekday \(v); monday ... sunday")
        return nil
    }

    /// Minutes after midnight from "HH:mm" or a number of minutes.
    func clock(_ v: Any?, _ path: String) -> Int? {
        guard let v, !(v is NSNull) else { return nil }
        if let s = v as? String {
            let parts = s.split(separator: ":").map { Int($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count == 2, let h = parts[0], let m = parts[1], (0..<24).contains(h), (0..<60).contains(m) {
                return h * 60 + m
            }
        } else if let n = number(v), let i = Int(exactly: n.rounded()), (0..<1440).contains(i) {
            return i
        }
        fail(path, "expected a time \"HH:mm\"")
        return nil
    }

    /// Seconds from "m:ss", "h:mm:ss" or a number of seconds.
    func duration(_ v: Any?, _ path: String) -> Int? {
        guard let v, !(v is NSNull) else { return nil }
        if let n = number(v), n > 0 { return Int(n.rounded()) }
        if let s = v as? String {
            let parts = s.split(separator: ":").map { Int($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count >= 2, parts.count <= 3, parts.allSatisfy({ $0 != nil && $0! >= 0 }) {
                return parts.reduce(0) { $0 * 60 + $1! }
            }
        }
        fail(path, "expected a duration \"m:ss\" or seconds")
        return nil
    }

    func day(_ v: Any?, _ path: String) -> String? {
        guard let s = string(v) else {
            if v != nil, !(v is NSNull) { fail(path, "expected a date yyyy-MM-dd") }
            return nil
        }
        guard s.count == 10, StudioDay.weekday(s) != nil else { fail(path, "\"\(s)\" is not a date yyyy-MM-dd"); return nil }
        return s
    }

    func exerciseId(_ v: Any?, _ path: String, required: Bool = true) -> String? {
        guard let s = string(v) else {
            if required { fail(path, "missing; take the id from find_exercises") }
            return nil
        }
        guard catalogIds.contains(s) else {
            fail(path, "\"\(s)\" is not an exercise id in the wearer's catalogue; take ids only from find_exercises")
            return nil
        }
        return s
    }

    // MARK: Aliases

    static let effortAliases: [String: StudioEffort] = [
        "rest": .recovery, "veryeasy": .recovery, "moderate": .steady, "aerobic": .steady, "comfortablyhard": .tempo,
        "vo2": .hard, "vo2max": .hard, "interval": .hard, "intervals": .hard, "max": .sprint, "allout": .sprint,
    ]
    static let familyAliases: [String: PlannedDay.Family] = [
        "run": .running, "bike": .cycling, "ride": .cycling, "cycle": .cycling, "swim": .swimming, "row": .rowing,
        "walk": .walking, "hike": .hiking, "lift": .strength, "lifting": .strength, "weights": .strength,
        "gym": .strength, "yoga": .mobility, "stretching": .mobility, "sport": .other,
    ]
    static let placeAliases: [String: PlanIntent.Place] = ["outdoors": .outside, "outdoor": .outside, "park": .outside]

    // MARK: Frame

    func frame(_ o: [String: Any], path: String, requireDays: Bool) -> StudioFrame? {
        var goals: [StudioGoal] = []
        if let list = array(o["goals"], "goals", required: true) {
            if list.isEmpty { fail("goals", "at least one goal, most important first") }
            for (k, raw) in list.enumerated() {
                guard let g = object(raw, "goals[\(k)]") else { continue }
                if let goal = goal(g, path: "goals[\(k)]", fallbackId: "g\(k + 1)") { goals.append(goal) }
            }
        }
        if goals.count > StudioGoalStack.maxGoals {
            note("goals: only the first \(StudioGoalStack.maxGoals) are kept")
        }
        let gids = goals.map(\.id)
        if Set(gids).count != gids.count { fail("goals", "two goals share an id") }

        var days: [StudioAvailability.Day] = []
        if let list = array(o["days"] ?? o["availability"], "days", required: requireDays) {
            for (k, raw) in list.enumerated() {
                let p = "days[\(k)]"
                guard let d = object(raw, p), let w = weekday(d["weekday"] ?? d["day"], p + ".weekday") else { continue }
                guard let minutes = int(d["minutes"], p + ".minutes", in: 10...360, required: true) else { continue }
                if days.contains(where: { $0.weekday == w }) { fail(p, "\(w) is given twice") }
                days.append(.init(weekday: w, minutes: minutes, preferredStart: clock(d["start"], p + ".start"),
                                  allowsDouble: bool(d["double"] ?? d["allows_double"]) ?? false))
            }
            if requireDays, list.isEmpty { fail("days", "at least one day the wearer can train") }
        }
        let fixed = sessions(o["fixed"], path: "fixed", idPrefix: "fixed", defaultKind: "fixed")
        let availability = StudioAvailability(days: days, fixed: fixed,
                                              usesCalendar: bool(o["uses_calendar"]) ?? false,
                                              writesCalendar: bool(o["writes_calendar"]) ?? false)

        var equipment = defaults.equipment
        if let list = array(o["equipment"], "equipment") {
            equipment = []
            for (k, raw) in list.enumerated() {
                guard let s = string(raw) else { fail("equipment[\(k)]", "expected a string"); continue }
                let c = TrainingEquipmentCatalog.canonical(s)
                if TrainingEquipmentCatalog.isKnown(c) { equipment.insert(c) } else {
                    fail("equipment[\(k)]", "unknown equipment \"\(s)\"; one of "
                         + TrainingEquipmentCatalog.known.sorted().joined(separator: ", "))
                }
            }
        }
        var wanted: [String] = []
        if let list = array(o["wanted"], "wanted") {
            for (k, raw) in list.enumerated() {
                if let id = exerciseId(raw, "wanted[\(k)]"), !wanted.contains(id) { wanted.append(id) }
            }
        }
        var avoided = Set<String>()
        if let list = array(o["avoided"], "avoided") {
            for (k, raw) in list.enumerated() {
                if let id = exerciseId(raw, "avoided[\(k)]") { avoided.insert(keyById[id] ?? id) }
            }
        }
        let setup = StudioSetup(
            place: pick(PlanIntent.Place.self, o["place"], "place", aliases: Self.placeAliases) ?? defaults.place,
            equipment: equipment,
            experience: pick(TrainingExperience.self, o["experience"], "experience") ?? defaults.experience,
            spare: Set(picks(BodyCare.Part.self, o["spare"], "spare")), wanted: wanted, avoided: avoided,
            weightStepKg: double(o["weight_step_kg"], "weight_step_kg", in: 0.5...10) ?? 2.5,
            detailed: bool(o["detailed"]) ?? false,
            statedLongestRunMinutes: int(o["longest_run_minutes"], "longest_run_minutes", in: 5...300),
            statedWeeklyRunMinutes: int(o["weekly_run_minutes"], "weekly_run_minutes", in: 0...1_500))
        // How the wearer likes to lift (round-2 plan D); left out, the engine plans as before.
        var setupWithPrefs = setup
        let focus = picks(TrainingBodyRegion.self, o["focus_regions"], "focus_regions")
        let prefs = StudioStrengthPrefs(
            style: pick(StudioStrengthStyle.self, o["style"], "style",
                        aliases: ["free_weights": .freeWeights, "freeweights": .freeWeights, "body_weight": .bodyweight]),
            supersets: pick(StudioSupersetUse.self, o["supersets"], "supersets",
                            aliases: ["when_short": .whenShort, "sometimes": .whenShort]),
            rotation: pick(StudioRotation.self, o["rotation"], "rotation",
                           aliases: ["accessories_and_variants": .accessoriesAndVariants, "variants": .accessoriesAndVariants]),
            length: pick(StudioSessionLength.self, o["session_length"], "session_length"),
            focus: focus.isEmpty ? nil : focus,
            progression: pick(ProgressionPolicy.self, o["progression"], "progression",
                              aliases: ["double": .doubleProgression, "manual": .off, "by_hand": .off]),
            programme: string(o["programme"]).flatMap { id in
                if StudioProgrammes.ids.contains(id) { return id }
                fail("programme", "unknown programme \"\(id)\"; one of " + StudioProgrammes.ids.joined(separator: ", "))
                return nil
            })
        if !prefs.isEmpty { setupWithPrefs.strength = prefs }
        let periodization = pick(StudioPeriodization.self, o["periodization"], "periodization") ?? .automatic

        var start = defaults.startDay
        if let given = day(o["start_day"], "start_day") {
            let snapped = StudioCoachBridge.weekStart(onOrAfter: given, weekStart: defaults.weekStart)
            if snapped != given { note("start_day: moved to \(snapped), the first day of that training week") }
            start = snapped
        }
        guard errors.isEmpty else { return nil }
        return StudioFrame(goals: StudioGoalStack(goals), availability: availability, setup: setupWithPrefs,
                           periodization: periodization, startDay: start)
    }

    func goal(_ g: [String: Any], path: String, fallbackId: String) -> StudioGoal? {
        let kind = pick(StudioGoal.Kind.self, g["kind"] ?? g["type"], path + ".kind", required: true,
                        aliases: ["lose": .weightLoss, "weight": .weightLoss, "fatloss": .weightLoss,
                                  "hypertrophy": .muscle, "event": .race, "fitness": .health])
        let due = day(g["due_day"] ?? g["date"], path + ".due_day")
        let tier = pick(StudioGoal.EventTier.self, g["tier"], path + ".tier")
        let family = pick(PlannedDay.Family.self, g["sport_family"] ?? g["family"], path + ".sport_family",
                          aliases: Self.familyAliases)
        var distance = double(g["distance_m"], path + ".distance_m", in: 50...1_000_000)
        if distance == nil, let km = double(g["distance_km"], path + ".distance_km", in: 0.05...1000) { distance = km * 1000 }
        let target = duration(g["target_time"] ?? g["target_time_s"], path + ".target_time")
        let weight = double(g["target_weight_kg"], path + ".target_weight_kg", in: 25...400)
        var lifts: [StudioGoal.Lift] = []
        if let list = array(g["lifts"], path + ".lifts") {
            for (k, raw) in list.enumerated() {
                let p = "\(path).lifts[\(k)]"
                if let s = raw as? String, let id = exerciseId(s, p) { lifts.append(.init(exerciseId: id)); continue }
                guard let l = object(raw, p), let id = exerciseId(l["exercise_id"], p + ".exercise_id") else { continue }
                lifts.append(.init(exerciseId: id, targetKg: double(l["target_kg"], p + ".target_kg", in: 1...600)))
            }
        }
        let regions = picks(TrainingBodyRegion.self, g["regions"], path + ".regions")
        let sport = pick(StudioGoal.Sport.self, g["sport"], path + ".sport")
        let seasonStart = day(g["season_start"], path + ".season_start")
        let seasonEnd = day(g["season_end"], path + ".season_end")
        let format = pick(StudioMultisport.Format.self, g["multisport"], path + ".multisport")
        let weak = pick(PlannedDay.Family.self, g["weak_side"], path + ".weak_side", aliases: Self.familyAliases)
        let openWater = bool(g["open_water"])
        guard let kind else { return nil }
        if kind == .race, due == nil { note("\(path): a race without due_day is planned as an endurance goal") }
        if kind == .race, let format {
            // A race of several sports names its legs itself; one sport and one distance would contradict them.
            return StudioGoal(id: string(g["id"]) ?? fallbackId, kind: .race, dueDay: due, tier: tier, targetTimeS: target,
                              multisport: StudioMultisport(format: format, weakLeg: weak), openWater: openWater)
        }
        if kind == .race, family == nil { note("\(path): no sport_family; running is assumed") }
        return StudioGoal(id: string(g["id"]) ?? fallbackId, kind: kind, dueDay: due, tier: tier,
                          family: family ?? (kind == .race ? .running : nil), distanceM: distance, targetTimeS: target,
                          targetWeightKg: weight, lifts: lifts, regions: regions, sport: sport,
                          seasonStart: kind == .sport ? seasonStart : nil, seasonEnd: kind == .sport ? seasonEnd : nil,
                          openWater: openWater)
    }

    func critiques(_ v: Any?, path: String) -> [StudioCritique] {
        guard let list = array(v, path) else { return [] }
        var out: [StudioCritique] = []
        for (k, raw) in list.enumerated() {
            let p = "\(path)[\(k)]"
            guard let c = object(raw, p) else { continue }
            guard let wish = string(c["wish"]), let rec = string(c["recommendation"]), let why = string(c["why"]) else {
                fail(p, "a critique needs wish, recommendation and why")
                continue
            }
            out.append(StudioCritique(wish: wish, recommendation: rec, why: why))
        }
        return out
    }

    // MARK: Phases and sessions

    func phase(_ p: [String: Any], path: String, fallbackId: String) -> StudioPhase? {
        let kind = pick(StudioPhase.Kind.self, p["kind"], path + ".kind", required: true,
                        aliases: ["hypertrophy": .accumulation, "strength": .intensification, "peaking": .realization,
                                  "deload": .recovery, "event": .race])
        let weeks = int(p["weeks"], path + ".weeks", in: 1...52, required: true)
        let id = string(p["id"]) ?? fallbackId
        let template = sessions(p["sessions"] ?? p["template"], path: path + ".sessions", idPrefix: id)
        let growth = self.growth(p["growth"], path: path + ".growth")
        guard let kind, let weeks else { return nil }
        return StudioPhase(id: id, kind: kind, weeks: weeks, template: template, growth: growth)
    }

    func growth(_ v: Any?, path: String) -> StudioGrowth {
        guard let v, !(v is NSNull), let g = object(v, path) else { return .init() }
        return StudioGrowth(enduranceStep: double(g["endurance_step"], path + ".endurance_step", in: 0...0.3) ?? 0,
                            addSetEveryWeeks: int(g["add_set_every_weeks"], path + ".add_set_every_weeks", in: 0...12) ?? 0,
                            lighterEvery: int(g["lighter_every"], path + ".lighter_every", in: 0...12) ?? 0,
                            lighterShare: double(g["lighter_share"], path + ".lighter_share", in: 0.3...1) ?? 0.6)
    }

    func sessions(_ v: Any?, path: String, idPrefix: String, defaultKind: String? = nil) -> [StudioSession] {
        guard let list = array(v, path) else { return [] }
        var out: [StudioSession] = []
        for (k, raw) in list.enumerated() {
            guard let o = object(raw, "\(path)[\(k)]") else { continue }
            var id = string(o["id"]) ?? "\(idPrefix)-s\(k + 1)"
            while out.contains(where: { $0.id == id }) { id += "b" }
            if let s = session(o, path: "\(path)[\(k)]", id: id, defaultKind: defaultKind) { out.append(s) }
        }
        return out
    }

    enum ContentKind: String, CaseIterable { case strength, endurance, mobility, fixed, rest }

    func session(_ o: [String: Any], path: String, id: String, defaultKind: String? = nil) -> StudioSession? {
        let weekday = self.weekday(o["weekday"] ?? o["day"], path + ".weekday")
        var kind = pick(ContentKind.self, o["kind"] ?? (defaultKind as Any?), path + ".kind")
        if kind == nil {
            if o["exercises"] != nil { kind = .strength }
            else if o["steps"] != nil { kind = .endurance }
            else if o["drills"] != nil { kind = .mobility }
            else if o["family"] != nil || o["minutes"] != nil { kind = .endurance }
            else { fail(path, "say what the session holds: exercises, steps, drills, or kind fixed or rest") }
        }
        let familyGiven = pick(PlannedDay.Family.self, o["family"] ?? o["sport"], path + ".family", aliases: Self.familyAliases)
        let effortGiven = pick(StudioEffort.self, o["effort"], path + ".effort", aliases: Self.effortAliases)
        let minutesGiven = int(o["minutes"], path + ".minutes", in: 1...600)
        let start = clock(o["start"], path + ".start")
        var serves: [String] = []
        if let list = array(o["serves"] ?? o["goals"], path + ".serves") {
            for (k, raw) in list.enumerated() {
                guard let g = string(raw), goalIds.isEmpty || goalIds.contains(g) else {
                    fail("\(path).serves[\(k)]", "not a goal id of this plan (" + goalIds.sorted().joined(separator: ", ") + ")")
                    continue
                }
                serves.append(g)
            }
        }
        var reasons = picks(StudioReason.self, o["reasons"], path + ".reasons")
        if bool(o["race"]) == true, !reasons.contains(.raceDay) { reasons.append(.raceDay) }
        if origin == .imported, !reasons.contains(.keptFromImport) { reasons.append(.keptFromImport) }

        var content: StudioContent = .rest
        var family: PlannedDay.Family = familyGiven ?? .other
        var effort: StudioEffort = effortGiven ?? .easy
        var estimate = 0
        switch kind {
        case .strength?:
            let exercises = strengthExercises(o["exercises"], path: path + ".exercises", sessionId: id)
            if (o["exercises"] as? [Any])?.isEmpty == true { fail(path + ".exercises", "at least one exercise") }
            content = .strength(StudioStrength(exercises: exercises))
            family = familyGiven ?? .strength
            effort = effortGiven ?? .hard
            estimate = Self.estimatedMinutes(exercises)
        case .endurance?:
            var steps = self.steps(o["steps"], path: path + ".steps", idPrefix: id)
            if o["steps"] == nil {
                // A session given only by its length: one steady block at the session's effort.
                let distance = double(o["distance_m"], path + ".distance_m", in: 50...1_000_000)
                    ?? double(o["distance_km"], path + ".distance_km", in: 0.05...1000).map { $0 * 1000 }
                if let distance {
                    steps = [StudioStep(id: "\(id)-st1", role: .steady, length: .meters(distance),
                                        target: .effort(effortGiven ?? .easy))]
                } else if let minutesGiven {
                    steps = [StudioStep(id: "\(id)-st1", role: .steady, length: .seconds(minutesGiven * 60),
                                        target: .effort(effortGiven ?? .easy))]
                } else {
                    fail(path, "an endurance session needs steps, minutes or distance_m")
                }
            }
            content = .endurance(StudioEndurance(steps: steps))
            family = familyGiven ?? .running
            effort = effortGiven ?? Self.hardestEffort(steps) ?? .easy
            estimate = Self.estimatedMinutes(steps)
        case .mobility?:
            let drills = self.drills(o["drills"], path: path + ".drills")
            content = .mobility(drills)
            family = familyGiven ?? .mobility
            effort = effortGiven ?? .recovery
            estimate = Int((Double(drills.reduce(0) { $0 + $1.seconds * $1.rounds * ($1.perSide ? 2 : 1) }) / 60).rounded(.up))
        case .fixed?:
            content = .fixed
            effort = effortGiven ?? .steady
            estimate = 60
            if minutesGiven == nil { note("\(path): a fixed session without minutes is counted as 60") }
        case .rest?:
            content = .rest
            effort = .recovery
        case nil:
            break
        }
        guard let weekday, let kind else { return nil }
        let title = string(o["title"]) ?? Self.defaultTitle(kind, family: family, effort: effort)
        return StudioSession(id: id, family: family, effort: effort, title: title, weekday: weekday, startMinute: start,
                             minutes: minutesGiven ?? max(estimate, kind == .rest ? 0 : 5),
                             isKey: bool(o["key"] ?? o["is_key"]) ?? false, serves: serves, content: content,
                             reasons: reasons, brickAfter: string(o["follows"]))
    }

    static func defaultTitle(_ kind: ContentKind, family: PlannedDay.Family, effort: StudioEffort) -> String {
        switch kind {
        case .strength: return "Strength"
        case .mobility: return "Mobility"
        case .rest: return "Rest"
        case .fixed: return family == .other ? "Practice" : family.rawValue.capitalized
        case .endurance: return "\(effort.rawValue.capitalized) \(family.rawValue)"
        }
    }

    static func hardestEffort(_ steps: [StudioStep]) -> StudioEffort? {
        StudioEndurance(steps: steps).flattened.filter { $0.role == .work || $0.role == .steady }
            .compactMap { $0.target?.effort }.max()
    }

    /// A strength session's length when the coach gave none: each set about 40 seconds plus its rest.
    static func estimatedMinutes(_ exercises: [StudioExercise]) -> Int {
        let seconds = exercises.reduce(0) { sum, ex in
            sum + ex.sets.reduce(0) { $0 + ($1.durationS ?? 40) + ex.restSeconds }
        }
        return Int((Double(seconds) / 60).rounded(.up)) + 5
    }

    /// An endurance session's length when the coach gave none; distances at an easy 6:00/km.
    static func estimatedMinutes(_ steps: [StudioStep]) -> Int {
        let seconds = StudioEndurance(steps: steps).flattened.reduce(0) { sum, s in
            switch s.length {
            case .seconds(let x): return sum + x
            case .meters(let m): return sum + Int(m * 0.36)
            case .untilHeartRateBelow(_, let maxS): return sum + maxS
            case .open: return sum + 300
            }
        }
        return Int((Double(seconds) / 60).rounded(.up))
    }

    func strengthExercises(_ v: Any?, path: String, sessionId: String) -> [StudioExercise] {
        guard let list = array(v, path) else { return [] }
        var out: [StudioExercise] = []
        for (k, raw) in list.enumerated() {
            let p = "\(path)[\(k)]"
            guard let e = object(raw, p) else { continue }
            let id = exerciseId(e["exercise_id"] ?? e["id"], p + ".exercise_id")
            let sets = self.sets(e, path: p)
            let rest = duration(e["rest_s"] ?? e["rest"], p + ".rest_s") ?? 120
            let superset = int(e["superset"] ?? e["superset_group"], p + ".superset", in: 1...20)
            guard let id else { continue }
            if sets.isEmpty {
                // Sets that were given but did not read are reported where they failed.
                if (e["sets"] == nil && e["set_count"] == nil) || (e["sets"] as? [Any])?.isEmpty == true {
                    fail(p + ".sets", "missing; set_count with reps, or a list of sets")
                }
                continue
            }
            out.append(StudioExercise(id: "\(sessionId)-e\(k + 1)", exerciseId: id, sets: sets, restSeconds: min(rest, 900),
                                      supersetGroup: superset, note: string(e["note"])))
        }
        return out
    }

    /// Sets as a list of set objects, or as a count with the fields every set shares ("set_count": 3, "reps": "6-8";
    /// a number in "sets" reads the same).
    func sets(_ e: [String: Any], path: String) -> [StudioSet] {
        var out: [StudioSet] = []
        if let n = e["set_count"] ?? (e["sets"] is [Any] ? nil : e["sets"]) {
            guard let count = int(n, path + ".set_count", in: 1...20) else { return [] }
            if let warm = int(e["warmup_sets"], path + ".warmup_sets", in: 0...5) {
                out += (0..<warm).map { _ in StudioSet(kind: .warmup, repsMin: 5, repsMax: 8, rir: 5) }
            }
            guard let one = set(e, path: path, kind: .working) else { return [] }
            out += Array(repeating: one, count: count)
            return out
        }
        guard let list = array(e["sets"], path + ".sets") else { return [] }
        for (k, raw) in list.enumerated() {
            guard let s = object(raw, "\(path).sets[\(k)]") else { continue }
            let kind = pick(StudioSet.Kind.self, s["kind"] ?? s["type"], "\(path).sets[\(k)].kind",
                            aliases: ["normal": .working, "warmup": .warmup, "failure": .working, "drop": .backoff,
                                      "dropset": .backoff]) ?? .working
            if let one = set(s, path: "\(path).sets[\(k)]", kind: kind) { out.append(one) }
        }
        return out
    }

    func set(_ s: [String: Any], path: String, kind: StudioSet.Kind) -> StudioSet? {
        var lo: Int?, hi: Int?
        if let text = s["reps"] as? String, text.contains("-") {
            let parts = text.split(separator: "-").map { Int($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count == 2, let a = parts[0], let b = parts[1], 1...100 ~= a, a...100 ~= b { lo = a; hi = b }
            else { fail(path + ".reps", "expected a number or a range like \"6-8\"") }
        } else if let r = int(s["reps"], path + ".reps", in: 1...100) {
            lo = r; hi = r
        }
        if let a = int(s["reps_min"], path + ".reps_min", in: 1...100) { lo = a }
        if let b = int(s["reps_max"], path + ".reps_max", in: 1...100) { hi = b }
        if let a = lo, let b = hi, b < a { fail(path, "reps_max is below reps_min") }
        var percent = double(s["percent_1rm"], path + ".percent_1rm", in: 0.2...100)
        if let p = percent, p > 1.5 { percent = p / 100 }
        let durationS = duration(s["duration_s"] ?? s["hold_s"], path + ".duration_s")
        if lo == nil, durationS == nil, kind != .amrap { fail(path, "a set needs reps or duration_s") }
        if let t = string(s["tempo"]), !Self.isTempo(t) { fail(path + ".tempo", "expected four numbers like \"3-1-1-0\"") }
        return StudioSet(kind: kind, repsMin: lo, repsMax: hi, rir: double(s["rir"], path + ".rir", in: 0...6),
                         percent1RM: percent, weightKg: double(s["weight_kg"], path + ".weight_kg", in: 0...600),
                         tempo: string(s["tempo"]), durationS: durationS,
                         backoffShare: double(s["backoff_share"], path + ".backoff_share", in: 0.3...1))
    }

    static func isTempo(_ t: String) -> Bool {
        let parts = t.split(separator: "-")
        return parts.count == 4 && parts.allSatisfy { p in p.count <= 2 && p.allSatisfy { $0.isNumber || $0 == "X" || $0 == "x" } }
    }

    func steps(_ v: Any?, path: String, idPrefix: String) -> [StudioStep] {
        guard let list = array(v, path) else { return [] }
        var out: [StudioStep] = []
        for (k, raw) in list.enumerated() {
            guard let o = object(raw, "\(path)[\(k)]") else { continue }
            if let s = step(o, path: "\(path)[\(k)]", id: "\(idPrefix)-st\(k + 1)") { out.append(s) }
        }
        return out
    }

    func step(_ o: [String: Any], path: String, id: String) -> StudioStep? {
        let role = pick(StudioStep.Role.self, o["role"], path + ".role",
                        aliases: ["warmup": .warmup, "warm": .warmup, "interval": .work, "rep": .work, "rest": .recover,
                                  "recovery": .recover, "easy": .steady, "cool": .cooldown, "stride": .strides])
        let cue = string(o["cue"])
        if o["steps"] != nil || o["repeats"] != nil {
            let children = steps(o["steps"], path: path + ".steps", idPrefix: id)
            let repeats = int(o["repeats"], path + ".repeats", in: 1...50) ?? 1
            if children.isEmpty { fail(path + ".steps", "a repeat needs the steps it repeats"); return nil }
            return StudioStep(id: id, role: role ?? .work, length: .seconds(0), children: children, repeats: repeats,
                              cue: cue)
        }
        var length: StudioStepLength?
        if let s = duration(o["seconds"] ?? o["duration"], path + ".seconds") { length = .seconds(s) }
        else if let m = double(o["minutes"], path + ".minutes", in: 0.05...600) { length = .seconds(Int((m * 60).rounded())) }
        else if let m = double(o["meters"] ?? o["distance_m"], path + ".meters", in: 10...500_000) { length = .meters(m) }
        else if let km = double(o["km"] ?? o["distance_km"], path + ".km", in: 0.01...500) { length = .meters(km * 1000) }
        else if let bpm = int(o["until_hr_below"], path + ".until_hr_below", in: 60...200) {
            length = .untilHeartRateBelow(bpm: bpm, maxSeconds: duration(o["max_s"], path + ".max_s") ?? 180)
        } else if bool(o["open"]) == true { length = .open }
        let target = self.target(o["target"], path: path + ".target")
        guard let length else {
            fail(path, "a step needs seconds, minutes, meters, km, until_hr_below or open")
            return nil
        }
        return StudioStep(id: id, role: role ?? .steady, length: length, target: target, cue: cue)
    }

    /// An effort word ("easy"), or one of zone, pace ["4:30", "4:45"] per km, hr [lo, hi], power [lo, hi],
    /// cs_share [lo, hi], cp_share [lo, hi], css_share [lo, hi].
    func target(_ v: Any?, path: String) -> StudioTarget? {
        guard let v, !(v is NSNull) else { return nil }
        if v is String { return pick(StudioEffort.self, v, path, aliases: Self.effortAliases).map(StudioTarget.effort) }
        guard let t = object(v, path) else { return nil }
        if let e = t["effort"] { return pick(StudioEffort.self, e, path + ".effort", aliases: Self.effortAliases).map(StudioTarget.effort) }
        if let z = t["zone"] { return int(z, path + ".zone", in: 1...5).map(StudioTarget.zone) }
        func pair(_ key: String, _ range: ClosedRange<Double>, _ read: (Any?, String) -> Double?) -> (Double, Double)? {
            guard let list = array(t[key], "\(path).\(key)"), list.count == 2,
                  let a = read(list[0], "\(path).\(key)[0]"), let b = read(list[1], "\(path).\(key)[1]") else {
                fail("\(path).\(key)", "expected two values [low, high]")
                return nil
            }
            guard range.contains(a), range.contains(b) else { fail("\(path).\(key)", "outside \(range)"); return nil }
            return (min(a, b), max(a, b))
        }
        let plain: (Any?, String) -> Double? = { [unowned self] x, _ in self.number(x) }
        if t["pace"] != nil {
            return pair("pace", 90...1800, { [unowned self] x, p in self.duration(x, p).map(Double.init) })
                .map { StudioTarget.pace(fastS: Int($0.0), slowS: Int($0.1)) }
        }
        if t["hr"] != nil || t["heart_rate"] != nil {
            let key = t["hr"] != nil ? "hr" : "heart_rate"
            return pair(key, 40...230, plain).map { StudioTarget.heartRate(low: Int($0.0), high: Int($0.1)) }
        }
        if t["power"] != nil { return pair("power", 20...2000, plain).map { StudioTarget.power(low: Int($0.0), high: Int($0.1)) } }
        if t["cs_share"] != nil { return pair("cs_share", 0.3...1.6, plain).map { StudioTarget.criticalSpeedShare(low: $0.0, high: $0.1) } }
        if t["cp_share"] != nil { return pair("cp_share", 0.3...2.0, plain).map { StudioTarget.criticalPowerShare(low: $0.0, high: $0.1) } }
        if t["css_share"] != nil { return pair("css_share", 0.5...1.4, plain).map { StudioTarget.cssShare(low: $0.0, high: $0.1) } }
        fail(path, "expected an effort word or one of effort, zone, pace, hr, power, cs_share, cp_share, css_share")
        return nil
    }

    func drills(_ v: Any?, path: String) -> [StudioDrill] {
        guard let list = array(v, path, required: true) else { return [] }
        var out: [StudioDrill] = []
        for (k, raw) in list.enumerated() {
            let p = "\(path)[\(k)]"
            guard let d = object(raw, p) else { continue }
            let id = d["exercise_id"] == nil ? nil : exerciseId(d["exercise_id"], p + ".exercise_id")
            let key = string(d["key"] ?? d["name"])
            if id == nil, key == nil, d["exercise_id"] == nil { fail(p, "a drill needs exercise_id or key") ; continue }
            guard let seconds = duration(d["seconds"] ?? d["duration"], p + ".seconds") else {
                fail(p + ".seconds", "missing")
                continue
            }
            if d["exercise_id"] != nil, id == nil { continue }
            out.append(StudioDrill(exerciseId: id, key: key, seconds: min(seconds, 600),
                                   perSide: bool(d["per_side"]) ?? false,
                                   rounds: int(d["rounds"], p + ".rounds", in: 1...10) ?? 1))
        }
        return out
    }

    // MARK: Changes

    func apply(_ c: [String: Any], to plan: StudioPlan, path: String, now: Int) -> StudioPlan {
        guard let op = string(c["op"]) else { fail(path + ".op", "missing"); return plan }
        var plan = plan
        switch Self.folded(op) {
        case "replacesession", "addsession", "movesession", "removesession":
            guard let target = sessionTarget(c, plan: plan, path: path) else { return plan }
            var list = target.sessions
            let sid = string(c["session_id"])
            let at = sid.flatMap { id in list.firstIndex { $0.id == id } }
            if Self.folded(op) != "addsession", at == nil {
                fail(path + ".session_id", "\(sid ?? "missing") is not a session of \(target.label); ids: "
                     + list.map(\.id).joined(separator: ", "))
                return plan
            }
            switch Self.folded(op) {
            case "replacesession":
                guard let o = object(c["session"], path + ".session"),
                      let s = session(o, path: path + ".session", id: list[at!].id) else { return plan }
                list[at!] = s
            case "addsession":
                guard let o = object(c["session"], path + ".session") else { return plan }
                var n = list.count + 1, id = string(o["id"]) ?? "\(target.prefix)-a\(n)"
                while list.contains(where: { $0.id == id }) { n += 1; id = "\(target.prefix)-a\(n)" }
                guard let s = session(o, path: path + ".session", id: id) else { return plan }
                list.append(s)
            case "movesession":
                guard let w = weekday(c["weekday"] ?? c["to"], path + ".weekday") else { return plan }
                list[at!].weekday = w
                list[at!].startMinute = clock(c["start"], path + ".start")
                if !list[at!].reasons.contains(.wantedByWearer) { list[at!].reasons.append(.wantedByWearer) }
            default:
                list.remove(at: at!)
            }
            target.write(&plan, list)
        case "resetweek":
            guard let week = int(c["week"], path + ".week", in: 1...max(1, plan.totalWeeks), required: true) else { return plan }
            plan.overrides[week - 1] = nil
        case "changephase":
            guard let i = phaseIndex(c["phase"], plan: plan, path: path + ".phase") else { return plan }
            var p = plan.phases[i]
            if let k = pick(StudioPhase.Kind.self, c["kind"], path + ".kind") { p.kind = k }
            if let w = int(c["weeks"], path + ".weeks", in: 1...52) { p.weeks = w }
            if c["growth"] != nil { p.growth = growth(c["growth"], path: path + ".growth") }
            if c["sessions"] != nil { p.template = sessions(c["sessions"], path: path + ".sessions", idPrefix: p.id) }
            plan.phases[i] = p
        case "addphase":
            guard let o = object(c["phase_spec"] ?? c["phase"], path + ".phase_spec") else { return plan }
            var n = plan.phases.count + 1
            while plan.phases.contains(where: { $0.id == "p\(n)" }) { n += 1 }
            guard let p = phase(o, path: path + ".phase_spec", fallbackId: "p\(n)") else { return plan }
            if plan.phases.contains(where: { $0.id == p.id }) { fail(path + ".phase_spec.id", "\(p.id) is taken"); return plan }
            let position = int(c["position"], path + ".position", in: 1...(plan.phases.count + 1)) ?? plan.phases.count + 1
            plan.phases.insert(p, at: position - 1)
        case "removephase":
            guard let i = phaseIndex(c["phase"], plan: plan, path: path + ".phase") else { return plan }
            guard plan.phases.count > 1 else { fail(path, "the last phase cannot be removed"); return plan }
            plan.phases.remove(at: i)
        case "ordergoals":
            guard let list = array(c["goal_ids"], path + ".goal_ids", required: true) else { return plan }
            let ids = list.compactMap { string($0) }
            let known = plan.goals.goals.map(\.id)
            for id in ids where !known.contains(id) { fail(path + ".goal_ids", "\(id) is not a goal; goals: " + known.joined(separator: ", ")) }
            let first = ids.compactMap { id in plan.goals.goals.first { $0.id == id } }
            plan.goals = StudioGoalStack(first + plan.goals.goals.filter { !ids.contains($0.id) })
        case "settitle":
            guard let t = string(c["title"]) else { fail(path + ".title", "missing"); return plan }
            plan.title = t
        case "setstartday":
            guard let d = day(c["start_day"], path + ".start_day") else { fail(path + ".start_day", "missing"); return plan }
            plan.startDay = StudioCoachBridge.weekStart(onOrAfter: d, weekStart: defaults.weekStart)
        default:
            fail(path + ".op", "unknown op \"\(op)\"; one of replace_session, add_session, move_session, "
                 + "remove_session, reset_week, change_phase, add_phase, remove_phase, order_goals, set_title, set_start_day")
        }
        if plan.totalWeeks > StudioCoachBridge.maxWeeks { fail(path, "the plan would run \(plan.totalWeeks) weeks") }
        let beyond = plan.overrides.keys.filter { $0 >= plan.totalWeeks }.sorted()
        if !beyond.isEmpty {
            plan.overrides = plan.overrides.filter { $0.key < plan.totalWeeks }
            note("\(path): rewritten weeks " + beyond.map { String($0 + 1) }.joined(separator: ", ")
                 + " fell outside the shorter plan and were dropped")
        }
        return plan
    }

    /// A week (its override, made from the week as it stands) or a phase (its template) a session change aims at.
    struct SessionTarget {
        let label: String
        let prefix: String
        let sessions: [StudioSession]
        let write: (inout StudioPlan, [StudioSession]) -> Void
    }

    func sessionTarget(_ c: [String: Any], plan: StudioPlan, path: String) -> SessionTarget? {
        if c["week"] != nil {
            guard let week = int(c["week"], path + ".week", in: 1...max(1, plan.totalWeeks)) else { return nil }
            return SessionTarget(label: "week \(week)", prefix: "w\(week)", sessions: plan.week(week - 1)) {
                $0.overrides[week - 1] = $1
            }
        }
        if c["phase"] != nil {
            guard let i = phaseIndex(c["phase"], plan: plan, path: path + ".phase") else { return nil }
            return SessionTarget(label: "phase \(i + 1)", prefix: plan.phases[i].id, sessions: plan.phases[i].template) {
                $0.phases[i].template = $1
            }
        }
        fail(path, "name week (a number from 1) or phase (a number from 1 or its id)")
        return nil
    }

    func phaseIndex(_ v: Any?, plan: StudioPlan, path: String) -> Int? {
        if let s = string(v), let i = plan.phases.firstIndex(where: { $0.id == s }) { return i }
        if let n = number(v), let i = Int(exactly: n), plan.phases.indices.contains(i - 1) { return i - 1 }
        fail(path, "no such phase; phases 1...\(plan.phases.count) or ids " + plan.phases.map(\.id).joined(separator: ", "))
        return nil
    }
}

extension StudioCoachBridge {
    typealias Reader = StudioCoachReader
}
