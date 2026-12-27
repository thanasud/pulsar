import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// The Training Studio's `studio.entry.*` start pages (start sheet, systems, import, draft review) on Android (see `CoreStudio` and
/// `docs/fork/android/STUDIO-PARITY.md`). Every text comes from the shared `Studio*Text` enums and
/// `StudioStartLogic`/`StudioDraftLogic` (`Strand/Screens/StudioStartLogic.swift`), the code the iPhone's views run.
///
/// Analysis migration required: no.
@MainActor
enum CoreStudioStart {
    static func run(_ op: String, _ args: [String: Any], studio: StudioController,
                    host: CoreStudio.Host) async -> String? {
        switch op {
        case "studio.entry.startSheet":
            return CoreStudio.object(startSheet(offerWalk: args["offerWalk"] as? Bool ?? false,
                                                offerRun: args["offerRun"] as? Bool ?? false))
        case "studio.entry.systems":
            return CoreStudio.object(systems())
        case "studio.entry.system":
            guard let id = args["id"] as? String, let system = StudioSystems.all.first(where: { $0.id == id }) else {
                return CoreStudio.error("system")
            }
            return CoreStudio.object(systemDetail(system, start: TrainingWeekStart.resolve(stored: args["weekStartsOn"] as? String)))
        case "studio.entry.importRules":
            return CoreStudio.object(["minimum": StudioStartLogic.importMinimum])
        case "studio.entry.importReady":
            return CoreStudio.object(["ready": StudioStartLogic.canImport(args["text"] as? String ?? "",
                                                                          reading: args["reading"] as? Bool ?? false)])
        case "studio.entry.importAppend":
            // The text after a photo or PDF was read; `empty` when nothing was found in it.
            let text = args["text"] as? String ?? ""
            guard let joined = StudioStartLogic.appended(text, read: args["read"] as? String ?? "") else {
                return CoreStudio.object(["text": text, "empty": true])
            }
            return CoreStudio.object(["text": joined, "empty": false])
        case "studio.entry.draft":
            guard let plan = CoreStudio.plan(args) else { return CoreStudio.error("plan") }
            let week = (args["week"] as? NSNumber)?.intValue ?? 0
            return CoreStudio.object(draft(plan, week: week, begins: StudioBegin(rawValue: args["begins"] as? String ?? "") ?? .week,
                                           studio: studio, host: host))
        case "studio.entry.draftCritique":
            // The review's "Take the coach's suggestion" switch: only the draft on the page changes, nothing is saved.
            guard var plan = CoreStudio.plan(args), let index = (args["index"] as? NSNumber)?.intValue,
                  plan.critiques.indices.contains(index) else { return CoreStudio.error("critique") }
            plan.critiques[index].accepted = args["accepted"] as? Bool ?? false
            return CoreStudio.object(["plan": CoreStudio.encode(plan) as Any])
        case "studio.entry.demoPage":
            // `StudioDemoPageView` (DEBUG screenshots): the followed plan and what its pages need.
            if args["page"] as? String == "triathlon" { await studio.seedDemoTriathlon(repo: host) }
            if args["page"] as? String == "triathlonRace" { await studio.seedDemoTriathlonRace(repo: host) }
            return CoreStudio.object(demoPage(studio: studio, host: host))
        default: return nil
        }
    }

    /// `StudioStartSheet`: the systems tile's title and the "Just one kind" rows (strength always, walk and run when
    /// offered), each with its symbol and kind colour.
    static func startSheet(offerWalk: Bool, offerRun: Bool) -> [String: Any] {
        var rows: [[String: Any]] = [
            ["choice": "strength", "symbol": "dumbbell.fill", "tint": StudioKind.tint(.strength).token,
             "title": TrainingFlagshipText.strengthPlan, "subtitle": TrainingFlagshipText.strengthPlanPitch],
        ]
        if offerWalk {
            rows.append(["choice": "walk", "symbol": "figure.walk", "tint": StudioKind.tint(.walking).token,
                         "title": TrainingFlagshipText.planName(.walk), "subtitle": TrainingFlagshipText.walkPlanPitch])
        }
        if offerRun {
            rows.append(["choice": "run", "symbol": "figure.run", "tint": StudioKind.tint(.running).token,
                         "title": TrainingFlagshipText.planName(.run), "subtitle": TrainingFlagshipText.runPlanPitch])
        }
        return ["systemsTitle": StudioWarmText.systemsTitle, "rows": rows]
    }

    /// `StudioSystemsList`: the systems by area, each row's photo, name, suits line, colour and figures.
    static func systems() -> [String: Any] {
        ["title": StudioWarmText.systemsTitle,
         "areas": StudioStartLogic.areas().map { entry -> [String: Any] in
             ["area": entry.area.rawValue, "title": StudioSystemText.area(entry.area),
              "systems": entry.systems.map { s -> [String: Any] in
                  ["id": s.id, "name": StudioSystemText.name(s), "suits": StudioSystemText.suits(s),
                   "photo": StudioSystemText.photo(s), "tint": StudioSystemText.tint(s.area).token,
                   "summary": StudioStartLogic.summary(s)]
              }]
         }]
    }

    /// `StudioSystemDetail`: the picture, the three figures, how it works, who it suits and the usual week.
    static func systemDetail(_ s: StudioSystem, start: TrainingWeekStart) -> [String: Any] {
        let week = StudioStartLogic.week(s, start: start)
        return ["id": s.id, "name": StudioSystemText.name(s), "area": StudioSystemText.area(s.area),
                "photo": StudioSystemText.photo(s), "tint": StudioSystemText.tint(s.area).token,
                "weeks": "\(s.weeks)", "days": "\(s.sessionsPerWeek)", "clock": StudioSystemText.clock(s.weeklyMinutes),
                "method": StudioSystemText.method(s), "suits": StudioSystemText.suits(s),
                "most": max(s.days.map(\.minutes).max() ?? 1, 1),
                "week": week.map { ["short": StudioWeekdayText.short($0.weekday), "minutes": $0.minutes,
                                    "label": $0.label] }]
    }

    /// `StudioDraftReview`: the origin, the coach's notes and critiques, the season band and the chosen week's board,
    /// what the engine adjusted, and the checked plan with its audit for "Start plan" and "Check the whole plan".
    static func draft(_ draft: StudioPlan, week: Int, begins: StudioBegin = .week, studio: StudioController, host: CoreStudio.Host) -> [String: Any] {
        let limits = host.limits
        let begun = StudioBeginLogic.today(draft, today: studio.today, catalogue: studio.exercises) { studio.validated($0, limits: limits) }
        let plan = begins == .today ? begun?.plan ?? draft : draft
        let checked = begins == .today && begun != nil ? (plan: begun!.plan, findings: begun!.findings) : studio.validated(draft, limits: limits)
        let seasonWeeks = StudioSeasonWeek.weeks(of: plan)
        let selected = min(max(week, 0), max(plan.totalWeeks - 1, 0))
        var out: [String: Any] = [
            "plan": CoreStudio.encode(draft) as Any, "title": StudioPlanText.title(plan),
            "originLine": StudioOriginText.line(plan.origin),
            "originSymbol": plan.origin == .coach || plan.origin == .imported ? "sparkles" : "square.and.pencil",
            "critiques": plan.critiques.map { ["wish": $0.wish, "recommendation": $0.recommendation, "why": $0.why,
                                               "accepted": $0.accepted] },
            "seasonWeeks": CoreStudioKit.seasonWeeks(seasonWeeks), "selected": selected,
            "days": CoreStudioPlan.boardDays(plan, week: selected, studio: studio),
            "findings": StudioDraftLogic.shown(checked.findings).map { StudioFindingText.sentence($0, goals: plan.goals.goals) },
            "checked": CoreStudio.encode(checked.plan) as Any,
            "audit": CoreStudio.encode(studio.audit(checked.plan, limits: limits)) as Any,
            "experience": studio.profile.experience.rawValue, "today": studio.today,
        ]
        if begun != nil { out["begin"] = CoreStudioBuilder.begin(begins, later: draft, plan: plan) }
        if let notes = plan.coachNotes, !notes.isEmpty { out["notes"] = notes }
        if let event = StudioPlanLogic.eventWeek(plan, today: studio.today) { out["eventWeek"] = event }
        if let message = StudioDraftLogic.askMessage(plan) { out["askMessage"] = message }
        return out
    }

    /// `StudioDemoPageView`: the followed plan, its audit, the profile's level and the sessions the demo pages open.
    static func demoPage(studio: StudioController, host: CoreStudio.Host) -> [String: Any] {
        guard let plan = studio.active else { return ["plan": NSNull()] }
        let limits = host.limits
        let week = studio.currentWeekIndex(of: plan) ?? 0
        var out: [String: Any] = [
            "plan": CoreStudio.encode(plan) as Any, "week": week,
            "audit": CoreStudio.encode(studio.audit(plan, limits: limits)) as Any,
            "experience": studio.profile.experience.rawValue,
            "detailed": plan.setup.detailed,
            "profile": CoreStudio.encode(plan.setup.effectiveProfile(studio.profile)) as Any,
        ]
        if let endurance = plan.week(week).first(where: { if case .endurance = $0.content { return true }; return false }) {
            out["endurance"] = CoreStudio.encode(endurance)
            out["enduranceTint"] = StudioKind.tint(endurance.family).token
        }
        let strength = (0..<plan.totalWeeks).lazy.flatMap { plan.week($0) }
            .first { if case .strength = $0.content { return true }; return false }
        if let strength { out["strength"] = CoreStudio.encode(strength) }
        return out
    }
}
