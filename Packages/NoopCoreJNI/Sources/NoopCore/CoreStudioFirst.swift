import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// Train first, plan afterwards on Android (`studio.first.*`): the iPhone's `StudioFirstWorkoutSheet` and
/// `StudioFirstCards` over the same `StudioController+FirstSteps` and `StudioFirstText`.
///
/// Ops: `card` answers the way in; `questions` {wish?} the three questions; `workout` {wish, minutes, place} the one
/// workout with its plan; `start` {plan?} takes that plan up (without one: today's workout of the followed first plan)
/// and answers how it starts; `state` where the followed first plan stands; `weeks` {days} makes the four weeks; `rest`
/// puts the first plan aside. `weekStartsOn`, `equipmentProfiles` and `painReports` are Android's stored settings.
///
/// Analysis migration required: no.
@MainActor
enum CoreStudioFirst {
    static func run(_ op: String, _ args: [String: Any], studio: StudioController,
                    host: CoreStudio.Host) async -> String? {
        let equipment = (args["equipmentProfiles"] as? String) ?? UserDefaults.standard.string(forKey: EquipmentProfiles.settingsKey)
        let pain = (args["painReports"] as? String) ?? UserDefaults.standard.string(forKey: ExerciseSwap.settingsKey)
        let weekStart = CoreTrainingWeek.weekStart(args)
        switch op {
        case "studio.first.card":
            return CoreStudio.object(["title": StudioFirstText.cardTitle, "body": StudioFirstText.cardBody,
                                      "start": StudioFirstText.cardStart])
        case "studio.first.questions":
            return CoreStudio.object(questions())
        case "studio.first.workout":
            guard let wish = StudioFirstSteps.Wish(rawValue: args["wish"] as? String ?? ""),
                  let minutes = (args["minutes"] as? NSNumber)?.intValue,
                  let place = PlanIntent.Place(rawValue: args["place"] as? String ?? "") else { return CoreStudio.error("args") }
            let steps = StudioFirstSteps(wish: wish, minutes: minutes, place: wish.asksPlace ? place : .outside,
                                         startedOn: studio.today)
            guard let plan = await studio.firstWorkout(steps, weekStart: weekStart, limits: host.limits,
                                                       equipmentProfiles: equipment, painReports: pain),
                  let session = plan.sessions(on: studio.today).first else {
                return CoreStudio.object(["nothing": StudioFirstText.nothing])
            }
            return CoreStudio.object(["plan": CoreStudio.encode(plan) as Any, "title": StudioFirstText.yourWorkout,
                                      "card": CoreStudioKit.sessionCard(session, studio: studio),
                                      "hint": StudioFirstText.hint(session)])
        case "studio.first.start":
            if let plan = CoreStudio.plan(args) { await studio.activate(plan, repo: host) }
            guard let followed = studio.active, followed.firstSteps?.stage == .workout else { return CoreStudio.error("plan") }
            let plan = await studio.firstWorkoutToday(followed, repo: host)
            guard let session = plan.sessions(on: studio.today).first else { return CoreStudio.error("session") }
            var out: [String: Any] = ["planId": plan.id, "session": CoreStudio.encode(session) as Any,
                                      "profile": CoreStudio.encode(plan.setup.effectiveProfile(studio.profile)) as Any]
            if session.family.isStrength {
                if let routine = await studio.firstRoutine(of: session, in: plan, repo: host) {
                    out["start"] = "routine"
                    out["routineId"] = routine.id.uuidString
                }
            } else {
                out["start"] = "guided"
            }
            return CoreStudio.object(out)
        case "studio.first.state":
            await studio.loadFirstSteps(repo: host)
            return CoreStudio.object(state(studio, weekStart: weekStart))
        case "studio.first.weeks":
            guard let plan = studio.active else { return CoreStudio.error("plan") }
            let days = Set((args["days"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue }
                .compactMap(TrainingWeekday.init(rawValue:)))
            let made = await studio.startFourWeeks(after: plan, days: days, weekStart: weekStart, limits: host.limits,
                                                   equipmentProfiles: equipment, painReports: pain, repo: host)
            return CoreStudio.object(made ? ["made": true] : ["made": false, "nothing": StudioFirstText.nothing])
        case "studio.first.rest":
            guard let plan = studio.active, plan.firstSteps != nil else { return CoreStudio.error("plan") }
            await studio.rest(plan, repo: host)
            return CoreStudio.state(studio, host: host)
        default:
            return nil
        }
    }

    static func questions() -> [String: Any] {
        ["title": StudioFirstText.cardTitle, "what": StudioFirstText.whatQuestion, "time": StudioFirstText.timeQuestion,
         "where": StudioFirstText.placeQuestion, "show": StudioFirstText.show, "start": StudioFirstText.start,
         "change": StudioFirstText.change,
         "wishes": StudioFirstSteps.Wish.allCases.map { w -> [String: Any] in
             ["key": w.rawValue, "title": StudioFirstText.wish(w), "line": StudioFirstText.wishLine(w),
              "symbol": StudioFirstText.symbol(w), "tint": StudioKind.tint(StudioFirstText.family(w)).token,
              "asksPlace": w.asksPlace]
         },
         "minutes": StudioFirstSteps.minuteOptions,
         "minuteLabels": StudioFirstSteps.minuteOptions.map { String(localized: "\($0) min") },
         "places": StudioFirstText.places.map { ["key": $0.rawValue, "title": StudioFirstText.place($0)] }]
    }

    /// Which card stands for the followed first plan; `none` when no first plan is followed.
    static func state(_ studio: StudioController, weekStart: TrainingWeekStart) -> [String: Any] {
        guard let plan = studio.active, let first = studio.firstSteps, first.planId == plan.id else { return ["standing": "none"] }
        switch first.standing {
        case .lapsed:
            return ["standing": "none"]
        case .workout:
            var out: [String: Any] = ["standing": "workout", "title": StudioFirstText.planWorkout, "line": StudioFirstText.waiting,
                                      "start": StudioFirstText.start, "notNow": StudioFirstText.notNow]
            if let session = plan.phases.first?.template.first {
                out["card"] = CoreStudioKit.sessionCard(session, studio: studio)
                out["hint"] = StudioFirstText.hint(session)
            }
            return out
        case .askDays:
            return ["standing": "askDays", "title": StudioFirstText.daysTitle, "body": StudioFirstText.daysBody,
                    "start": StudioFirstText.daysStart, "notNow": StudioFirstText.notNow,
                    "max": StudioFirstSteps.dayRange.upperBound,
                    "suggested": StudioFirstSteps.suggestedDays(today: studio.today, count: 3).map(\.rawValue),
                    "weekdays": StudioWeekCardLogic.order(weekStart).map { ["value": $0.rawValue, "short": StudioWeekdayText.short($0),
                                                                "name": StudioWeekdayText.name($0)] as [String: Any] }]
        case .week(let n):
            return ["standing": "week", "week": n]
        case .through:
            return ["standing": "through", "title": StudioFirstText.throughTitle,
                    "body": first.gains.isEmpty ? StudioFirstText.throughNothing : StudioFirstText.throughBody,
                    "gains": first.gains.map { ["text": StudioFirstText.gain($0), "symbol": StudioFirstText.gainSymbol($0)] },
                    "goOn": StudioFirstText.goOn, "enough": StudioFirstText.enough]
        }
    }
}
