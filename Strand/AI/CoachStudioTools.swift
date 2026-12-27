import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

// MARK: - Training Studio coach tools
//
// The coach's seven Studio tools: read the planning context, find exercise ids, let the engine solve, audit a plan,
// and propose, revise or import a plan as a draft. Each call here only gathers the wearer's own settings (the
// exercise library, the athlete model, the safety limits, the equipment, the spared body parts) into a
// `StudioCoachEnvironment` and hands over to `StudioCoachDesk` in the core, which decodes, validates, stores and
// answers, so Android's shell runs the same tools through the same code. Nothing is ever activated: every plan the
// coach writes waits as a draft until the wearer starts it in Training Studio.
//
// Analysis migration required: no. Plans are the wearer's input.

extension AICoachEngine {

    /// The wearer's side of a Studio tool call, read the way the planner reads it: limits through `PlanSafety` from
    /// the stored safety record and the profile's age, equipment from Settings (today's place first), spared parts
    /// from the body-care marks in force today.
    func studioCoachEnvironment() async -> (store: WhoopStore, env: StudioCoachEnvironment)? {
        guard let store = await repo.storeHandle() else { return nil }
        let catalog = await repo.nativeTrainingExercises()
        let profile = await AthleteModelPass.latest(store: store)
        let today = StoreReader.localDayKey(Date())
        let defaults = UserDefaults.standard
        let profileAge = repo.coachProfile().age
        let age = profileAge > 0 ? profileAge : nil
        let limits = PlanSafety.limits(settingsJSON: defaults.string(forKey: TrainingSafety.settingsKey), age: age)
        let marks = BodyCare.active(BodyCare.decode(defaults.string(forKey: BodyCare.settingsKey)), today: today)
        var env = StudioCoachEnvironment(
            catalog: catalog, profile: profile, limits: limits,
            defaults: StudioCoachBridge.Defaults(today: today, weekStart: TrainingWeekStart.stored(defaults),
                                                 experience: profile?.experience ?? .beginner, place: .gym,
                                                 equipment: TrainingPreferences.availableEquipment),
            spared: Set(marks.map(\.part)), age: age, now: Int(Date().timeIntervalSince1970))
        env.held = ExerciseSwap.held(ExerciseSwap.decode(defaults.string(forKey: ExerciseSwap.settingsKey)), today: today)
        // The plan's own words of why reach the coach only under a coach goal's motivation consent (C.P2.6).
        env.sharesOwnWhy = await MainActor.run { CoachGoalStore.shared.goals.contains { $0.shareMotivation } }
        return (store, env)
    }

    /// Runs one Studio tool. The wearer's last message travels with a proposal so it is kept with the plan.
    /// The Studio plan being followed, nil without one or without a store.
    func activeStudioPlan() async -> StudioPlan? {
        guard let context = await studioCoachEnvironment() else { return nil }
        return (try? await context.store.studioPlans())?.first { $0.status == .active }?.plan
    }

    /// The followed plan in outline for the coach's broad context (S52); nil without one.
    func studioOutlineBlock() async -> String? {
        guard let context = await studioCoachEnvironment(),
              let plan = (try? await context.store.studioPlans())?.first(where: { $0.status == .active })?.plan
        else { return nil }
        return StudioCoachReview.contextBlock(plan, today: context.env.defaults.today, titles: context.env.titles)
    }

    func studioCoachTool(_ tool: CoachTool, input: [String: Any]) async -> String {
        guard let context = await studioCoachEnvironment() else { return "Couldn't open the local store." }
        let (store, env) = context
        switch tool {
        case .planContext:
            return await StudioCoachDesk.context(store: store, env: env)
        case .findExercises:
            return StudioCoachDesk.find(input, env: env)
        case .solvePlan:
            return StudioCoachDesk.solve(input, env: env)
        case .auditPlan:
            return await StudioCoachDesk.audit(input, store: store, env: env)
        case .proposeTrainingPlan:
            let message = messages.last(where: { $0.role == .user })?.text
            return await StudioCoachDesk.propose(input, store: store, env: env, wearerMessage: message)
        case .reviseTrainingPlan:
            return await StudioCoachDesk.revise(input, store: store, env: env)
        case .importTrainingPlan:
            return await StudioCoachDesk.importPlan(input, store: store, env: env)
        default:
            return "Unknown Studio tool \"\(tool.rawValue)\"."
        }
    }
}

// MARK: - Descriptions and schemas

extension CoachTool {

    /// The Studio tools' descriptions. OpenAI rejects a request whose tool description passes 1024 characters
    /// (`OpenAICompatibleToolsTests`), so the plan's shape lives in the parameter schemas.
    var studioDescription: String {
        switch self {
        case .planContext:
            return "Read what Training Studio planning starts from: the user's athlete profile (estimated 1RMs, "
                + "critical speed pace, heart rates, hours to recover, training habits, each value with its basis and "
                + "range), the safety limits the planner holds, their saved equipment, the Studio plan they follow "
                + "(title, current week, phases) and the drafts waiting for them, with plan ids. Call it before you "
                + "solve, propose or revise a plan. Read only."
        case .findExercises:
            return "Search the user's Pulsar exercise library by words, movement pattern, muscle (a muscle id such as "
                + "quadriceps, or a region: chest, back, shoulders, arms, core, legs) or equipment. Returns each "
                + "exercise's id, title, pattern, primary muscles and equipment, and marks those needing gear the user "
                + "has not saved. This is the ONLY source of exercise ids for Training Studio plans: copy ids "
                + "verbatim, never invent or guess one. A plan naming an unknown id is rejected as a whole."
        case .solvePlan:
            return "Let the Training Studio engine plan from the user's goals (most important first) and their week. "
                + "It returns three strategies (primaryFirst, balanced, minimal), each with every goal's coverage in "
                + "a word and its expected band, weekly minutes, conflicts, what it gives up, its phases and week 1. "
                + "The engine uses the user's own athlete profile and safety limits; you never pass those. Nothing is "
                + "stored. Explain the trade-offs, then pass the chosen one to propose_training_plan as candidate "
                + "with the same request and any changes."
        case .auditPlan:
            return "Check a Training Studio plan the way a coach would: the validator's findings (what it would "
                + "repair and why, as codes with values and weeks) and the audit (minutes by effort and the easy "
                + "share, hard sets per body region, weekly load and its steepest rise, spacing of hard sessions, "
                + "goal coverage). Pass plan_id for a stored plan (from get_plan_context) or plan for one you are "
                + "drafting. Changes nothing."
        case .proposeTrainingPlan:
            return "Store a REVIEW-ONLY Training Studio plan as a draft: your whole plan (plan), or a solve_plan "
                + "strategy (candidate with the same request) plus changes. Exercise ids come only from "
                + "find_exercises. Every plan passes the app's validator; its repairs and findings come back so you "
                + "can revise. Where you advise against a wish, add a critique: the wish, your recommendation and "
                + "why, one short sentence each; the wish stays unless the user picks yours. coach_notes gives the "
                + "plan's idea in two or three sentences. Nothing is applied: the user reviews and starts the draft "
                + "in Training Studio. Say it is waiting there, never that it was started or changed their week."
        case .reviseTrainingPlan:
            return "Change a stored Training Studio plan by plan_id: replace, add, move or remove a session in one "
                + "week (week, numbered from 1) or in a phase's template (phase), reset a week, change, add or remove "
                + "a phase, reorder goals, set the title or start day. Session ids come from get_plan_context, "
                + "audit_plan or the last proposal; exercise ids only from find_exercises. The plan is validated "
                + "again. A draft changes in place; the plan the user follows stays untouched and the revision "
                + "becomes a new draft. Nothing is applied without the user starting it in Training Studio."
        case .importTrainingPlan:
            return "Bring a plan the user has from elsewhere (pasted text, the text of a PDF, a photo of a plan) "
                + "into Training Studio: translate it into the same plan as propose_training_plan, keeping its "
                + "sessions, sets, reps, rests and intervals as written, with an id from find_exercises for every "
                + "movement. Pass the original as source_text; it is kept with the draft. It is stored as a draft "
                + "marked imported and validated; the findings show what the app would change. The user reviews and "
                + "starts it in Training Studio; never say it was started."
        default:
            return ""
        }
    }

    /// The Studio tools' parameters. Every tool definition rides along with every request, so the plan's full shape is
    /// written out once, in `propose_training_plan`; the other tools name it instead of repeating it.
    var studioInputSchema: [String: Any] {
        let s = StudioToolSchema.self
        switch self {
        case .planContext:
            return ["type": "object", "properties": [String: Any]()]
        case .findExercises:
            return ["type": "object", "properties": [
                "query": ["type": "string", "description": "Words from the exercise's name, e.g. \"romanian deadlift\". All words must appear."],
                "pattern": s.choice(TrainingMovementPattern.allCases.map(\.rawValue)),
                "muscle": ["type": "string", "description": "A muscle id (quadriceps, lats, front_delts, ...) or a region (chest, back, shoulders, arms, core, legs)."],
                "equipment": s.choice(TrainingEquipmentCatalog.known.sorted()),
                "limit": ["type": "integer", "description": "1 to 40, default 15."],
            ]]
        case .solvePlan:
            return ["type": "object", "properties": s.requestProperties, "required": ["goals", "days"]]
        case .auditPlan:
            return ["type": "object", "properties": [
                "plan_id": ["type": "string", "description": "A stored plan's id from get_plan_context."],
                "plan": s.planReference,
            ]]
        case .proposeTrainingPlan:
            return ["type": "object", "properties": [
                "plan": s.plan,
                "candidate": s.choice(StudioStrategy.Kind.allCases.map(\.rawValue), "A strategy from solve_plan, instead of plan."),
                "request": ["type": "object", "description": "With candidate: the same request you passed to solve_plan."],
                "changes": s.changes,
                "title": ["type": "string"],
                "coach_notes": ["type": "string", "description": "The plan's idea in two or three sentences."],
                "critiques": s.critiques,
            ]]
        case .reviseTrainingPlan:
            return ["type": "object", "properties": [
                "plan_id": ["type": "string"],
                "changes": s.changes,
                "coach_notes": ["type": "string"],
                "critiques": s.critiques,
            ], "required": ["plan_id", "changes"]]
        case .importTrainingPlan:
            return ["type": "object", "properties": [
                "plan": s.planReference,
                "source_text": ["type": "string", "description": "The plan as the user gave it (text, PDF text, or what the photo shows)."],
                "coach_notes": ["type": "string"],
            ], "required": ["plan", "source_text"]]
        default:
            return ["type": "object", "properties": [String: Any]()]
        }
    }
}

/// The plan's shape for the tool schemas: the coach's format read by `StudioCoachBridge`.
/// Some nested parts describe optional fields in prose to keep the tool definitions small.
enum StudioToolSchema {
    static func list(_ item: [String: Any], _ description: String? = nil) -> [String: Any] {
        var out: [String: Any] = ["type": "array", "items": item]
        if let description { out["description"] = description }
        return out
    }

    static func choice(_ values: [String], _ description: String? = nil) -> [String: Any] {
        var out: [String: Any] = ["type": "string", "enum": values]
        if let description { out["description"] = description }
        return out
    }

    static func words<T: RawRepresentable>(_ values: [T]) -> String where T.RawValue == String {
        values.map(\.rawValue).joined(separator: "|")
    }

    static let weekday = choice(["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"])

    static let exercise: [String: Any] = ["type": "object", "required": ["exercise_id"], "properties": [
        "exercise_id": ["type": "string", "description": "Verbatim id from find_exercises."],
    ], "description":
        "set_count with reps (\"8\" or \"6-8\"), rir (0 to 6), percent_1rm "
        + "or weight_kg, tempo (\"3-1-1-0\"), duration_s for holds; or sets: [{kind: \(words(StudioSet.Kind.allCases)), "
        + "reps, rir, percent_1rm, weight_kg, backoff_share}]; warmup_sets, rest_s, superset (exercises sharing a number), "
        + "note."]

    static let step: [String: Any] = ["type": "object", "description":
        "role: \(words(StudioStep.Role.allCases)); length: seconds, minutes, meters or km, or until_hr_below with max_s, "
        + "or open; target: {effort | zone 1-5 | pace [\"m:ss\",\"m:ss\"] per km | hr [low,high] | power [low,high] | "
        + "cs_share [low,high] (running) | cp_share [low,high] (cycling, share of critical power) | "
        + "css_share [low,high] (swimming, share of critical swim speed)}; cue (a drill step names its drill). "
        + "A repeat is {repeats, steps: [...]}."]

    static let session: [String: Any] = ["type": "object", "required": ["weekday"], "properties": [
        "weekday": weekday,
        "kind": choice(["strength", "endurance", "mobility", "fixed", "rest"], "Optional; read from exercises, steps or drills."),
        "title": ["type": "string"],
        "family": choice(PlannedDay.Family.allCases.map(\.rawValue)),
        "effort": choice(StudioEffort.allCases.map(\.rawValue)),
        "minutes": ["type": "integer", "description": "Estimated when left out."],
        "start": ["type": "string", "description": "\"HH:mm\"."],
        "key": ["type": "boolean", "description": "The session the week is built around."],
        "race": ["type": "boolean", "description": "The race of a dated goal."],
        "follows": ["type": "string", "description": "Id of the same day's session this one follows without a break: the ride before a run."],
        "serves": list(["type": "string"], "Goal ids."),
        "exercises": list(exercise),
        "steps": list(step, "Endurance steps in order."),
        "distance_m": ["type": "number", "description": "Endurance without steps: one steady block."],
        "drills": list(["type": "object", "description": "exercise_id, or key (a drill name when no exercise fits); seconds, per_side, rounds."]),
    ]]

    static let sessionReference: [String: Any] = ["type": "object", "description": "A session as in propose_training_plan."]

    static let goal: [String: Any] = ["type": "object", "required": ["kind"], "properties": [
        "kind": choice(StudioGoal.Kind.allCases.map(\.rawValue)),
    ], "description": "id; due_day (yyyy-MM-dd); tier \(words(StudioGoal.EventTier.allCases)) (a: the season peaks for it); "
        + "sport_family; distance_m; multisport \(words(StudioMultisport.Format.allCases)) (a triathlon or duathlon race, instead of "
        + "sport_family and distance_m) with an optional weak_side (swimming, cycling, running); open_water (true: long swims "
        + "outside the pool); target_time (\"h:mm:ss\"); target_weight_kg; lifts [{exercise_id, target_kg}]; "
        + "regions [\(words(TrainingBodyRegion.allCases.filter { $0 != .other }))]; sport \(words(StudioGoal.Sport.allCases)); "
        + "season_start and season_end (yyyy-MM-dd, a sport goal's season: pre-season before, one strength session a week in it)."]

    static let requestProperties: [String: Any] = [
        "goals": list(goal, "Most important first, at most six."),
        "days": list(["type": "object", "required": ["weekday", "minutes"], "properties": [
            "weekday": weekday, "minutes": ["type": "integer"],
            "start": ["type": "string", "description": "\"HH:mm\"."], "double": ["type": "boolean"],
        ]], "Days the user can train."),
        "fixed": list(sessionReference, "Sessions to plan around, e.g. club practice."),
        "place": choice(PlanIntent.Place.allCases.map(\.rawValue)),
        "equipment": list(["type": "string"], "Equipment ids; leave out to use the saved equipment."),
        "experience": choice(TrainingExperience.allCases.map(\.rawValue)),
        "longest_run_minutes": ["type": "integer", "description":
            "What the user says their longest recent run was. Only when the context shows no recorded runs."],
        "weekly_run_minutes": ["type": "integer", "description":
            "What the user says they run in a usual week. Only when the context shows no recorded runs."],
        "spare": list(choice(BodyCare.Part.allCases.map(\.rawValue)), "Body parts to spare."),
        "wanted": list(["type": "string"], "Exercise ids the user wants."),
        "avoided": list(["type": "string"], "Exercise ids the user does not want."),
        "periodization": choice(StudioPeriodization.allCases.map(\.rawValue)),
        "style": choice(StudioStrengthStyle.allCases.map(\.rawValue)),
        "supersets": choice(StudioSupersetUse.allCases.map(\.rawValue)),
        "rotation": choice(StudioRotation.allCases.map(\.rawValue)),
        "session_length": choice(StudioSessionLength.allCases.map(\.rawValue)),
        "progression": choice([ProgressionPolicy.linear, .doubleProgression, .off].map(\.rawValue)),
        "programme": choice(StudioProgrammes.ids),
        "focus_regions": list(choice(TrainingBodyRegion.allCases.map(\.rawValue)),
                              "Regions to give extra work without a muscle goal."),
        "start_day": ["type": "string", "description": "yyyy-MM-dd; defaults to the next week start."],
        "weeks": ["type": "integer", "description": "Length when no goal has a date, 4 to 52."],
    ]

    static let growth: [String: Any] = ["type": "object", "description":
        "endurance_step (weekly growth of endurance minutes, 0 to 0.3), add_set_every_weeks, lighter_every, lighter_share."]

    static let phase: [String: Any] = ["type": "object", "required": ["kind", "weeks", "sessions"], "properties": [
        "id": ["type": "string"], "kind": choice(StudioPhase.Kind.allCases.map(\.rawValue)),
        "weeks": ["type": "integer"], "growth": growth,
        "sessions": list(session, "The week this phase repeats."),
    ]]

    static let plan: [String: Any] = {
        var properties = requestProperties
        properties["weeks"] = nil
        properties["title"] = ["type": "string"]
        properties["phases"] = list(phase, "The season in order.")
        properties["overrides"] = list(["type": "object", "required": ["week", "sessions"], "properties": [
            "week": ["type": "integer", "description": "Numbered from 1."], "sessions": list(sessionReference),
        ]], "Single weeks written out, e.g. the race week.")
        return ["type": "object", "required": ["goals", "phases"], "properties": properties,
                "description": "Weeks are numbered from 1."]
    }()

    static let planReference: [String: Any] = ["type": "object", "description": "A whole plan in the shape propose_training_plan takes."]

    static let critiques: [String: Any] = list(["type": "object", "required": ["wish", "recommendation", "why"], "properties": [
        "wish": ["type": "string"], "recommendation": ["type": "string"], "why": ["type": "string"],
    ]])

    static let changes: [String: Any] = list(["type": "object", "required": ["op"], "properties": [
        "op": choice(["replace_session", "add_session", "move_session", "remove_session", "reset_week", "change_phase",
                      "add_phase", "remove_phase", "order_goals", "set_title", "set_start_day"]),
        "week": ["type": "integer", "description": "Numbered from 1; for one week only."],
        "phase": ["type": "string", "description": "Phase number from 1 or its id; for a phase's template."],
        "session_id": ["type": "string"], "session": sessionReference, "weekday": weekday,
    ], "description": "Also by op: start (move_session), kind, weeks, growth, sessions (change_phase), phase_spec and "
        + "position (add_phase), goal_ids (order_goals), title, start_day."])
}
