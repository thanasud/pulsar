import Foundation
import StrandTraining
import WhoopStore

// MARK: - Training Studio: the coach's tools, behind the app's thin wrappers
//
// Each Studio coach tool is one function here: read the store, run the engine, write a draft, answer in the bridge's
// JSON. The iPhone's `CoachStudioTools.swift` only gathers the wearer's settings into a `StudioCoachEnvironment` and
// calls these; Android's shell does the same through the core, so both platforms plan, validate and store alike.
//
// Nothing here starts a plan. A plan the coach writes, revises or imports is stored as a draft and waits for the
// wearer in Training Studio; a revision of the plan being followed becomes a new draft beside it. Every plan passes
// `PlanValidator` before it is stored, and a plan the safety layer stops is not stored at all.
//
// Analysis migration required: no. Plans are the wearer's input; nothing derived changes.
//
// Every string here is read by the coach (a language model), never shown on a screen.
// i18n: prompt

/// The wearer's side of a coach tool call: what the coach may not supply itself.
public struct StudioCoachEnvironment: Sendable {
    /// The exercise library (starter, bundled, own, imported).
    public var catalog: [TrainingExercise]
    public var profile: AthleteProfile?
    /// The safety layer's limits (`PlanSafety`), the planner's own source.
    public var limits: PlanLimits
    public var defaults: StudioCoachBridge.Defaults
    /// Body parts spared today (`BodyCare.active`).
    public var spared: Set<BodyCare.Part>
    public var age: Int?
    /// Unix seconds, for the plan's timestamps.
    public var now: Int
    /// Exercises a joint report holds out for now (`ExerciseSwap.held`); the coach's solves leave them out too.
    public var held: Set<String> = []
    /// Whether the wearer let the coach read their own words of why (a coach goal's `shareMotivation`); the plan's
    /// `ownWhy` reaches the coach only then (round-2 plan C.P2.6).
    public var sharesOwnWhy = false
    /// Planned sessions of the current week whose day passed without a workout, counted by the host.
    public var missedThisWeek = 0

    public init(catalog: [TrainingExercise], profile: AthleteProfile?, limits: PlanLimits,
                defaults: StudioCoachBridge.Defaults, spared: Set<BodyCare.Part> = [], age: Int? = nil, now: Int) {
        self.catalog = catalog; self.profile = profile; self.limits = limits; self.defaults = defaults
        self.spared = spared; self.age = age; self.now = now
    }

    /// The validator's view of a plan for this wearer: the plan's own setup and today's spared parts.
    public func validation(for plan: StudioPlan) -> ValidationContext {
        ValidationContext(catalogue: catalog, limits: limits, spared: spared, equipment: plan.setup.usableEquipment,
                          profile: profile, age: age, today: defaults.today)
    }

    public var titles: [String: String] { StudioCoachBridge.titles(catalog) }
}

public enum StudioCoachDesk {

    /// What the coach is told to say about a stored draft, beside the review.
    static let draftStatus = "stored as a DRAFT in Training Studio; nothing is active. The wearer reviews it and "
        + "starts it there. Say it is waiting for them, never that it was started."

    // MARK: Reading

    /// `get_plan_context`.
    public static func context(store: WhoopStore, env: StudioCoachEnvironment) async -> String {
        let rows = (try? await store.studioPlans()) ?? []
        let active = rows.first { $0.status == .active }?.plan
        let drafts = rows.filter { $0.status == .draft }.compactMap(\.plan)
        let plans = StudioCoachBridge.renderPlanContext(profile: env.profile, limits: env.limits,
                                                        equipment: env.defaults.equipment, active: active, drafts: drafts,
                                                        today: env.defaults.today, titles: env.titles)
        let today = env.defaults.today
        let answers = (try? await store.studioFeedback(
            from: StudioDay.add(today, -StudioFeedbackSummary.feelingWindowDays), to: today)) ?? []
        let said = StudioCoachBridge.renderFeedback(answers, spared: env.spared, active: active, today: today,
                                                    titles: env.titles)
        let why = active.map { StudioCoachBridge.renderMotives($0, today: today, missed: env.missedThisWeek,
                                                               lastWeekAnswer: StudioFeedbackSummary.make(answers, today: today).weekAnswers.first,
                                                               sharesOwnWhy: env.sharesOwnWhy) } ?? ""
        return [plans, said, why].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// `find_exercises`.
    public static func find(_ input: [String: Any], env: StudioCoachEnvironment) -> String {
        let limit = (input["limit"] as? Int) ?? (input["limit"] as? Double).flatMap { $0.isFinite ? Int($0) : nil } ?? 15
        return StudioCoachBridge.findExercises(env.catalog, query: input["query"] as? String,
                                               pattern: input["pattern"] as? String, muscle: input["muscle"] as? String,
                                               equipment: input["equipment"] as? String,
                                               available: env.defaults.equipment, limit: limit)
    }

    /// `solve_plan`: the engine's three strategies for the coach's goals and wishes.
    public static func solve(_ input: [String: Any], env: StudioCoachEnvironment) -> String {
        guard !env.limits.stop else { return stopped }
        let request: StudioCoachBridge.Decoded<StudioRequest>
        switch decodeRequest(input, env: env) {
        case .failure(let e): return e.description
        case .success(let r): request = r
        }
        let candidates = PlanSolver.solve(request.value, catalog: env.catalog, now: env.now)
        return StudioCoachBridge.renderCandidates(candidates, notes: request.notes, titles: env.titles)
    }

    /// `audit_plan`: the validator's findings and the audit of a plan JSON or of a stored plan. Changes nothing.
    public static func audit(_ input: [String: Any], store: WhoopStore, env: StudioCoachEnvironment) async -> String {
        var plan: StudioPlan
        var status: String?
        if let id = input["plan_id"] as? String {
            guard let row = try? await store.studioPlan(id: id), let stored = row.plan else { return await unknownPlan(id, store: store) }
            plan = stored
            status = row.status.rawValue
        } else if let object = input["plan"] as? [String: Any] {
            switch StudioCoachBridge.decodePlan(object, catalog: env.catalog, defaults: env.defaults, origin: .coach,
                                                now: env.now) {
            case .failure(let e): return e.description
            case .success(let d): plan = d.value
            }
            status = "not stored (audit only)"
        } else {
            return "Name plan_id (from get_plan_context) or give plan."
        }
        let (checked, findings) = PlanValidator.validate(plan, context: env.validation(for: plan))
        let audit = PlanAudit.audit(checked, context: env.validation(for: checked))
        return StudioCoachBridge.renderReview(plan: checked, findings: findings, audit: audit,
                                              notes: ["findings marked repaired are what the validator would change"],
                                              status: status, today: env.defaults.today, titles: env.titles)
    }

    // MARK: Writing drafts

    /// `propose_training_plan`: the coach's whole plan, or a solved candidate with the coach's changes, validated and
    /// stored as a draft of origin coach.
    public static func propose(_ input: [String: Any], store: WhoopStore, env: StudioCoachEnvironment,
                               wearerMessage: String?) async -> String {
        guard !env.limits.stop else { return stopped }
        var plan: StudioPlan
        var notes: [String] = []
        if let object = input["plan"] as? [String: Any] {
            switch StudioCoachBridge.decodePlan(object, catalog: env.catalog, defaults: env.defaults, origin: .coach,
                                                now: env.now) {
            case .failure(let e): return e.description
            case .success(let d): plan = d.value; notes = d.notes
            }
        } else if let strategy = input["candidate"] as? String {
            guard let raw = input["request"] as? [String: Any] else {
                return "Give request: the same goals and wishes you passed to solve_plan, so the engine can solve again."
            }
            let request: StudioCoachBridge.Decoded<StudioRequest>
            switch decodeRequest(raw, env: env) {
            case .failure(let e): return e.description
            case .success(let r): request = r
            }
            let folded = StudioCoachReader.folded(strategy)
            guard let candidate = PlanSolver.solve(request.value, catalog: env.catalog, now: env.now)
                .first(where: { StudioCoachReader.folded($0.strategy.rawValue) == folded }) else {
                return "No candidate \"\(strategy)\"; one of " + StudioStrategy.Kind.allCases.map(\.rawValue).joined(separator: ", ")
            }
            plan = candidate.plan
            notes = request.notes
            if input["changes"] != nil {
                switch StudioCoachBridge.applyChanges(input["changes"], to: plan, catalog: env.catalog,
                                                      defaults: env.defaults, now: env.now) {
                case .failure(let e): return e.description
                case .success(let d): plan = d.value; notes += d.notes
                }
            }
        } else {
            return "Give plan (the whole plan) or candidate with request (a strategy from solve_plan)."
        }
        // A plan of the coach's, whoever drafted its sessions: a new id, so it never overwrites the engine's own.
        plan = StudioPlan(id: "coach-\(env.now)", title: plan.title, goals: plan.goals, availability: plan.availability,
                          setup: plan.setup, periodization: plan.periodization, startDay: plan.startDay,
                          phases: plan.phases, overrides: plan.overrides, origin: .coach, strategy: plan.strategy,
                          coachNotes: plan.coachNotes, critiques: plan.critiques,
                          wearerMessage: plan.wearerMessage ?? wearerMessage, createdAt: env.now)
        plan.engine = StudioEngine.version
        switch annotate(&plan, input) {
        case .failure(let e): return e.description
        case .success: break
        }
        return await saveDraft(plan, store: store, env: env, notes: notes)
    }

    /// `revise_training_plan`: targeted changes to a stored plan. A draft is changed in place; the plan being followed
    /// (or a resting one) stays as it is and the revision becomes a new draft beside it.
    public static func revise(_ input: [String: Any], store: WhoopStore, env: StudioCoachEnvironment) async -> String {
        guard !env.limits.stop else { return stopped }
        guard let id = input["plan_id"] as? String else { return "Name plan_id (from get_plan_context)." }
        guard let row = try? await store.studioPlan(id: id), var plan = row.plan else { return await unknownPlan(id, store: store) }
        var notes: [String] = []
        switch StudioCoachBridge.applyChanges(input["changes"], to: plan, catalog: env.catalog, defaults: env.defaults,
                                              now: env.now) {
        case .failure(let e): return e.description
        case .success(let d): plan = d.value; notes = d.notes
        }
        if row.status != .draft {
            plan = StudioPlan(id: "\(plan.id)-rev\(env.now)", title: plan.title, goals: plan.goals,
                              availability: plan.availability, setup: plan.setup, periodization: plan.periodization,
                              startDay: plan.startDay, phases: plan.phases, overrides: plan.overrides, origin: .coach,
                              strategy: plan.strategy, coachNotes: plan.coachNotes, critiques: plan.critiques,
                              wearerMessage: plan.wearerMessage, createdAt: env.now)
            plan.engine = StudioEngine.version
            notes.append("the \(row.status.rawValue) plan \(id) is unchanged; the revision is a new draft \(plan.id)")
        }
        switch annotate(&plan, input) {
        case .failure(let e): return e.description
        case .success: break
        }
        return await saveDraft(plan, store: store, env: env, notes: notes)
    }

    /// `import_training_plan`: another plan (pasted text, a PDF's text, a photo's content) the coach translated into
    /// the plan JSON, stored as a draft of origin imported with the source text kept beside it.
    public static func importPlan(_ input: [String: Any], store: WhoopStore, env: StudioCoachEnvironment) async -> String {
        guard !env.limits.stop else { return stopped }
        guard let object = input["plan"] as? [String: Any] else { return "Give plan: the translated plan." }
        var plan: StudioPlan
        var notes: [String] = []
        switch StudioCoachBridge.decodePlan(object, catalog: env.catalog, defaults: env.defaults, origin: .imported,
                                            now: env.now, id: "import-\(env.now)") {
        case .failure(let e): return e.description
        case .success(let d): plan = d.value; notes = d.notes
        }
        if let source = (input["source_text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty {
            plan.wearerMessage = String(source.prefix(Self.sourceTextLimit))
            if source.count > Self.sourceTextLimit { notes.append("source_text kept to its first \(Self.sourceTextLimit) characters") }
        }
        switch annotate(&plan, input) {
        case .failure(let e): return e.description
        case .success: break
        }
        return await saveDraft(plan, store: store, env: env, notes: notes)
    }

    /// The most source text kept with an imported plan.
    public static let sourceTextLimit = 20_000

    // MARK: Shared steps

    static let stopped = "No plan: the safety layer has open warning signs, so the planner builds nothing until a "
        + "doctor has checked them. Do not write a plan; suggest the check."

    static func decodeRequest(_ input: [String: Any], env: StudioCoachEnvironment)
        -> Result<StudioCoachBridge.Decoded<StudioRequest>, StudioCoachBridge.BridgeError> {
        StudioCoachBridge.decodeRequest(input, catalog: env.catalog, defaults: env.defaults,
                                        profile: env.profile ?? AthleteProfile(computedFor: env.defaults.today),
                                        limits: env.limits).map { decoded in
            var d = decoded
            d.value.held = env.held
            return d
        }
    }

    /// The tool call's own notes and critiques, laid over the plan's.
    static func annotate(_ plan: inout StudioPlan, _ input: [String: Any]) -> Result<Void, StudioCoachBridge.BridgeError> {
        let reader = StudioCoachReader(catalog: [], defaults: .init(today: ""))
        if let notes = reader.string(input["coach_notes"]) { plan.coachNotes = notes }
        if let title = reader.string(input["title"]) { plan.title = title }
        if input["critiques"] != nil {
            let critiques = reader.critiques(input["critiques"], path: "critiques")
            guard reader.errors.isEmpty else { return .failure(.init(reader.errors)) }
            plan.critiques = critiques
        }
        return .success(())
    }

    /// Validates, stores as a draft and answers with the review. A plan the safety layer blocks is not stored.
    static func saveDraft(_ plan: StudioPlan, store: WhoopStore, env: StudioCoachEnvironment, notes: [String]) async -> String {
        let (checked, findings) = PlanValidator.validate(plan, context: env.validation(for: plan))
        let audit = PlanAudit.audit(checked, context: env.validation(for: checked))
        guard !findings.contains(where: { $0.severity == .blocking }) else {
            return StudioCoachBridge.renderReview(plan: checked, findings: findings, audit: nil, notes: notes,
                                                  status: "NOT stored: the safety layer blocks this plan",
                                                  today: env.defaults.today, titles: env.titles)
        }
        let before = (try? await store.studioPlan(id: checked.id))?.json
        do {
            guard try await store.saveStudioPlan(checked, status: .draft) else { return "Nothing stored: the plan did not encode." }
        } catch {
            return "Nothing stored: the local store refused the write."
        }
        // The wearer can take the coach's change back (plan S5.6). A record that could not be written costs only that.
        if let after = (try? await store.studioPlan(id: checked.id))?.json, after != before {
            try? await store.recordTrainingChange(TrainingChange(at: env.now, source: .coach, planId: checked.id,
                                                                 planBefore: before, planAfter: after))
        }
        var all = notes
        if findings.contains(where: { $0.severity == .repaired }) {
            all.append("the stored draft already carries the repairs listed under findings; revise it with plan_id \(checked.id)")
        }
        return StudioCoachBridge.renderReview(plan: checked, findings: findings, audit: audit, notes: all,
                                              status: draftStatus, today: env.defaults.today, titles: env.titles)
    }

    static func unknownPlan(_ id: String, store: WhoopStore) async -> String {
        let ids = ((try? await store.studioPlans()) ?? []).filter { $0.status != .archived }
            .prefix(10).map { "\($0.id) (\($0.status.rawValue))" }
        return "No Studio plan \(id). Plans: " + (ids.isEmpty ? "none" : ids.joined(separator: ", "))
    }
}
