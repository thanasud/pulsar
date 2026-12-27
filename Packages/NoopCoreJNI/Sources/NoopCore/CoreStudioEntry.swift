import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// The Training Studio's `studio.entry.*` pages on Android (see `CoreStudio` and
/// `docs/fork/android/STUDIO-PARITY.md`).
///
/// Analysis migration required: no.
@MainActor
enum CoreStudioEntry {
    static func run(_ op: String, _ args: [String: Any], studio: StudioController,
                    host: CoreStudio.Host) async -> String? {
        let limits = host.limits
        switch op {
        case "studio.entry.activeCard":
            guard let plan = studio.active else { return CoreStudio.object(["plan": NSNull()]) }
            if args["refresh"] as? Bool == true {
                // The card's `.task`: the week behind, the lighter week, feedback and the app's signals, read again.
                await studio.loadWeekBehind(plan, repo: host)
                await studio.loadLighterWeek(plan, repo: host)
                await studio.loadFeedback(repo: host)
                await studio.loadAppSignals(repo: host)
                await studio.loadMissed(plan, repo: host)
            }
            // Today's routines are read on every call: a session logged or skipped since takes its start away.
            await studio.loadTodayRoutines(repo: host)
            return CoreStudio.object(activeCard(plan, studio: studio, host: host))
        case "studio.entry.drafts":
            return CoreStudio.object(["drafts": studio.drafts.map { draft -> [String: Any] in
                ["plan": CoreStudio.encode(draft) as Any, "title": StudioPlanText.title(draft),
                 "line": StudioOriginText.line(draft.origin),
                 "symbol": draft.origin == .coach || draft.origin == .imported ? "sparkles" : "doc.text"]
            }])
        case "studio.entry.take":
            guard let plan = studio.active, let offer = CoreStudio.decode(StudioOffer.self, args["offer"]) else {
                return CoreStudio.error("offer")
            }
            await studio.take(offer, plan: plan, limits: limits, repo: host)
            if args["thenCloseWeek"] as? Bool == true, let behind = studio.weekBehind, let now = studio.active {
                await studio.answer(behind, take: false, plan: now, limits: limits, repo: host)
            }
            return CoreStudio.state(studio, host: host)
        case "studio.entry.keep":
            guard let offer = CoreStudio.decode(StudioOffer.self, args["offer"]) else { return CoreStudio.error("offer") }
            studio.keep(offer)
            if args["thenCloseWeek"] as? Bool == true, let behind = studio.weekBehind, let plan = studio.active {
                await studio.answer(behind, take: false, plan: plan, limits: limits, repo: host)
            }
            return CoreStudio.state(studio, host: host)
        case "studio.entry.lighter":
            guard let plan = studio.active, let lighter = studio.lighterWeek else { return CoreStudio.error("lighter") }
            await studio.answerLighter(lighter, take: args["take"] as? Bool ?? false, plan: plan, limits: limits, repo: host)
            return CoreStudio.state(studio, host: host)
        case "studio.entry.weekAnswer":
            guard let plan = studio.active, let behind = studio.weekBehind,
                  let answer = (args["answer"] as? NSNumber).flatMap({ PlanFeedback.WeekAnswer(rawValue: $0.intValue) })
            else { return CoreStudio.error("week") }
            await studio.answerWeek(behind, answer, plan: plan, repo: host)
            return CoreStudio.state(studio, host: host)
        case "studio.entry.weekClose":
            // "Take the smaller week" (take true) or closing "Your week" (take false).
            guard let plan = studio.active, let behind = studio.weekBehind else { return CoreStudio.error("week") }
            await studio.answer(behind, take: args["take"] as? Bool ?? false, plan: plan, limits: limits, repo: host)
            return CoreStudio.state(studio, host: host)
        default:
            return nil
        }
    }

    /// `StudioActiveCard`: the plan's photo header, the season as a compact band, today's sessions with their start,
    /// the next session while nothing is due, "Not feeling it?" choices, and the offers under the card.
    static func activeCard(_ plan: StudioPlan, studio: StudioController, host: CoreStudio.Host) -> [String: Any] {
        let current = studio.currentWeekIndex(of: plan)
        let today = plan.sessions(on: studio.today)
        var out: [String: Any] = ["plan": CoreStudio.encode(plan) as Any, "planId": plan.id]
        out["current"] = current
        out["photo"] = plan.goals.goals.first.map(StudioGoalText.photo) ?? "goalPhoto_fitness"
        out["title"] = StudioPlanText.title(plan)
        out["weekLine"] = current.map { index -> String in
            let phase = plan.phase(ofWeek: index).map { StudioPhaseText.name($0.phase) }
            let week = String(localized: "Week \(index + 1) of \(plan.totalWeeks)")
            // The first four weeks name no training phase: a newcomer reads the week and what counts in it.
            return plan.firstSteps == nil ? phase.map { "\(week) · \($0)" } ?? week : week
        } ?? String(localized: "Starts \(StudioDateText.dayOfMonth(plan.startDay))")
        if plan.firstSteps != nil, let current { out["firstLine"] = StudioFirstText.week(current + 1) }
        let seasonWeeks = StudioSeasonWeek.weeks(of: plan)
        out["seasonWeeks"] = CoreStudioKit.seasonWeeks(seasonWeeks)
        out["eventWeek"] = plan.goals.anchorEvent(today: studio.today)?.dueDay.flatMap(plan.weekIndex(of:))
        out["today"] = today.map { session -> [String: Any] in
            var row: [String: Any] = ["card": CoreStudioKit.sessionCard(session, studio: studio),
                                      "session": CoreStudio.encode(session) as Any,
                                      "tint": StudioKind.tint(session.family).token,
                                      "startLabel": String(localized: "Start \(StudioSessionText.title(session))")]
            switch session.content {
            case .endurance: row["start"] = "guided"
            case .strength:
                // This session's own routine of this week among today's open ones (`StudioPlanSync.todayRoutines`),
                // never another session's: a missing routine shows no start rather than a wrong one.
                if let week = current,
                   let routine = StudioMaterialize.routine(of: session, planId: plan.id, week: week,
                                                           among: studio.todayRoutines) {
                    row["start"] = "routine"
                    row["routineId"] = routine.id.uuidString
                }
            default: break
            }
            return row
        }
        if today.isEmpty {
            if let next = plan.nextSession(after: studio.today) {
                out["nextLine"] = current == nil
                    ? String(localized: "First: \(StudioSessionText.title(next.session)), \(StudioDateText.weekday(next.day)) \(StudioDateText.dayOfMonth(next.day))")
                    : String(localized: "Nothing today. Next: \(StudioSessionText.title(next.session)), \(StudioDateText.weekday(next.day)).")
            } else {
                out["nextLine"] = String(localized: "Nothing planned today.")
            }
        }
        let advice = host.advice
        let choices = today.isEmpty ? [] : studio.todayChoices(for: plan, advice: advice)
        out["choices"] = choices.compactMap { offer -> [String: Any]? in
            guard let chosen = offer.changes[offer.day]?.first(where: { $0.id == offer.values["session"] }) else { return nil }
            return ["offer": CoreStudio.encode(offer) as Any, "card": CoreStudioKit.sessionCard(chosen, studio: studio),
                    "label": String(localized: "Do \(StudioSessionText.title(chosen)) today instead")]
        }
        func before(_ offer: StudioOffer) -> Any {
            today.first { offer.changes[offer.day]?.contains($0) != true }.flatMap { CoreStudio.encode($0) } ?? NSNull()
        }
        var offers: [[String: Any]] = []
        if let lighter = studio.lighterWeek {
            offers.append(["kind": "lighter", "offer": CoreStudio.encode(lighter.offer) as Any, "before": NSNull()])
        }
        if let offer = studio.morningOffer(for: plan, advice: advice, illness: TrainingGuidancePrefs.illnessRaised) {
            offers.append(["kind": "morning", "offer": CoreStudio.encode(offer) as Any, "before": before(offer)])
        }
        if let offer = studio.missedOffer(for: plan, advice: advice, illness: TrainingGuidancePrefs.illnessRaised) {
            offers.append(["kind": "missed", "offer": CoreStudio.encode(offer) as Any, "before": NSNull()])
        }
        for offer in studio.answerOffers(for: plan) {
            offers.append(["kind": "answer", "offer": CoreStudio.encode(offer) as Any,
                           "before": offer.changes[offer.day] == nil ? NSNull() : before(offer)])
        }
        out["offers"] = offers
        out["hasWeekBehind"] = studio.weekBehind != nil
        out["profile"] = CoreStudio.encode(plan.setup.effectiveProfile(studio.profile))
        return out
    }
}
