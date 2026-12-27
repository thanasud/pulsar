import Foundation
import StrandAnalytics
import StrandTraining
import WhoopStore

/// Feeds `LighterWeekOffer` from the logged history, the same way on both platforms: the plan's main lifts, each
/// read under every catalogue id that is the same exercise (`ExerciseIdentity`), one best estimate per day.
///
/// Analysis migration required: no. Read on demand, nothing stored.
public enum LighterWeekReading {

    public static func offer(program: TrainingProgram, routines: [TrainingRoutine], library: [TrainingExercise],
                             workouts: [HevyWorkout], templates: [String: HevyExerciseTemplate],
                             dietPlanJSON: String?, today: String, tzOffsetSeconds: Int) -> LighterWeekOffer.Offer? {
        guard LighterWeekOffer.applies(to: program, today: today) else { return nil }
        let lifts = LighterWeekOffer.mainLifts(of: program, routines: routines).map { id in
            (id: id, sessions: sessions(of: id, library: library, workouts: workouts, templates: templates,
                                        tzOffsetSeconds: tzOffsetSeconds))
        }
        return LighterWeekOffer.evaluate(lifts: lifts, today: today, dieting: dieting(dietPlanJSON),
                                         answeredThrough: program.targets.lighterWeekAnsweredThrough)
    }

    /// The same signal for a Studio plan (round-2 plan A.4): the main lifts are the first exercise of each strength
    /// session of week `weekIndex`, in weekday order, once each. Nil when that week is already a lighter one or lies in
    /// a taper, where less is the plan anyway. `answeredThrough` holds the offer back until a session newer than the
    /// last one an answer read, as for an own plan.
    public static func studioOffer(plan: StudioPlan, weekIndex: Int, library: [TrainingExercise],
                                   workouts: [HevyWorkout], templates: [String: HevyExerciseTemplate],
                                   dietPlanJSON: String?, today: String, tzOffsetSeconds: Int,
                                   answeredThrough: String? = nil) -> LighterWeekOffer.Offer? {
        studioOffer(plan: plan, weekIndex: weekIndex, today: today, dieting: dieting(dietPlanJSON),
                    answeredThrough: answeredThrough) { id in
            sessions(of: id, library: library, workouts: workouts, templates: templates, tzOffsetSeconds: tzOffsetSeconds)
        }
    }

    /// The pure half of `studioOffer`: `sessions` reads one lift's logged sessions.
    static func studioOffer(plan: StudioPlan, weekIndex: Int, today: String, dieting: Bool, answeredThrough: String?,
                            sessions: (String) -> [LighterWeekOffer.Session]) -> LighterWeekOffer.Offer? {
        guard weekIndex >= 0, weekIndex < plan.totalWeeks, !plan.isLighterWeek(weekIndex),
              plan.phase(ofWeek: weekIndex)?.phase.kind != .taper else { return nil }
        let lifts = studioMainLifts(plan.week(weekIndex)).map { (id: $0, sessions: sessions($0)) }
        guard !lifts.isEmpty else { return nil }
        return LighterWeekOffer.evaluate(lifts: lifts, today: today, dieting: dieting, answeredThrough: answeredThrough)
    }

    /// The first exercise of each strength session, in weekday order, once each.
    static func studioMainLifts(_ week: [StudioSession]) -> [String] {
        var seen = Set<String>()
        return week.sorted { $0.weekday.rawValue < $1.weekday.rawValue }.compactMap { session -> String? in
            guard case .strength(let st) = session.content else { return nil }
            return st.exercises.first?.exerciseId
        }.filter { seen.insert($0).inserted }
    }

    /// A diet that takes weight off is the one in which falling numbers are expected.
    public static func dieting(_ dietPlanJSON: String?) -> Bool {
        DietPlan.decode(dietPlanJSON)?.goal == .lose
    }

    public static func sessions(of id: String, library: [TrainingExercise], workouts: [HevyWorkout],
                                templates: [String: HevyExerciseTemplate],
                                tzOffsetSeconds: Int) -> [LighterWeekOffer.Session] {
        var best: [String: Double] = [:]
        for sibling in ExerciseIdentity.siblings(of: id, in: library) {
            for point in StrengthSession.exerciseHistory(templateId: sibling, workouts: workouts, templates: templates,
                                                         tzOffsetSeconds: tzOffsetSeconds) {
                guard let e1rm = point.bestE1RMKg else { continue }
                best[point.day] = max(best[point.day] ?? 0, e1rm)
            }
        }
        return best.map { LighterWeekOffer.Session(day: $0.key, e1rmKg: $0.value) }.sorted { $0.day < $1.day }
    }

    /// The plan after the wearer answered the offer: a yes starts the lighter week today, either answer holds the
    /// offer back until a newer session.
    public static func answered(_ program: TrainingProgram, throughDay: String, take: Bool,
                                today: String) -> TrainingProgram {
        var changed = program
        changed.targets.lighterWeekAnsweredThrough = throughDay
        if take { changed.targets.lighterWeekFrom = today }
        return changed
    }
}
