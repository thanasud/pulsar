import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// The Training Studio's shared pieces on Android (`StudioKit.swift`, `StudioVisuals.swift` on the iPhone): the view
/// models every page group embeds for a session card, a week's mix, a step profile, the plan hero and the season
/// curve, so a card reads the same on every Android page as on every iPhone page. See `CoreStudio` and
/// `docs/fork/android/STUDIO-PARITY.md`.
///
/// Analysis migration required: no.
@MainActor
enum CoreStudioKit {
    static func run(_ op: String, _ args: [String: Any], studio: StudioController,
                    host: CoreStudio.Host) async -> String? {
        switch op {
        default: return nil
        }
    }

    /// `StudioSessionCard(session:exerciseName:compact:)`: everything the card shows, exercise names resolved.
    static func sessionCard(_ session: StudioSession, studio: StudioController) -> [String: Any] {
        var out: [String: Any] = [
            "id": session.id, "family": session.family.rawValue, "tint": StudioKind.tint(session.family).token,
            "symbol": StudioKind.symbol(session.family), "title": StudioSessionText.title(session),
            "minutes": session.minutes, "isKey": session.isKey,
        ]
        var subtitle = String(localized: "\(session.minutes) min")
        switch session.content {
        case .endurance:
            out["content"] = "endurance"
            out["detail"] = StudioSessionText.follows(session) ?? StudioKind.effortWord(session.effort)
            subtitle = "\(subtitle) · \(StudioKind.effortWord(session.effort))"
            // The steps along the card's foot, only when the session has a shape (a steady one reads as a progress bar).
            let bars = StudioProfileBar.bars(for: session)
            if let low = bars.map(\.height).min(), let high = bars.map(\.height).max(), high - low > 0.05 {
                out["profileFoot"] = profileBars(bars)
            }
        case .strength(let strength):
            out["content"] = "strength"
            out["exercises"] = strength.exercises.prefix(3).map { exercise -> [String: Any] in
                ["name": studio.exerciseName(exercise.exerciseId), "sets": setsLine(exercise)]
            }
            if strength.exercises.count > 3 { out["more"] = strength.exercises.count - 3 }
        case .mobility(let drills):
            out["content"] = "mobility"
            out["drills"] = drills.count
        case .fixed, .rest:
            out["content"] = "none"
        }
        var parts = [StudioKind.name(session.family), StudioSessionText.title(session), subtitle]
        if let follows = StudioSessionText.follows(session) { parts.append(follows) }
        if session.isKey { parts.append(String(localized: "studio.session.key", defaultValue: "Matters most this week")) }
        out["accessibility"] = parts.joined(separator: ", ")
        return out
    }

    /// "3 × 6–8" for the working sets of an exercise (iOS `StudioSessionCard.setsLine`).
    static func setsLine(_ exercise: StudioExercise) -> String {
        let working = exercise.sets.filter { $0.kind != .warmup }
        guard let first = working.first else { return "" }
        let reps: String
        switch (first.repsMin, first.repsMax) {
        case let (lo?, hi?) where lo != hi: reps = "\(lo)–\(hi)"
        case let (lo?, _): reps = "\(lo)"
        case let (nil, hi?): reps = "\(hi)"
        default: reps = first.durationS.map { "\($0) s" } ?? ""
        }
        return "\(working.count) × \(reps)"
    }

    /// `StudioWeekMix(sessions:)`: minutes by kind in first-seen order, the total as the plan photo says it.
    static func weekMix(_ sessions: [StudioSession]) -> [String: Any] {
        var order: [PlannedDay.Family] = []
        var sums: [PlannedDay.Family: Int] = [:]
        for s in sessions where s.minutes > 0 {
            if sums[s.family] == nil { order.append(s.family) }
            sums[s.family, default: 0] += s.minutes
        }
        let total = sums.values.reduce(0, +)
        return ["total": total, "totalText": StudioStrategyText.duration(total),
                "parts": order.map { f -> [String: Any] in
                    ["family": f.rawValue, "name": StudioKind.name(f), "tint": StudioKind.tint(f).token,
                     "minutes": sums[f] ?? 0]
                }]
    }

    /// `StudioStepProfile(bars:)`: the bars as `StudioProfileBar` holds them.
    static func profileBars(_ bars: [StudioProfileBar]) -> [[String: Any]] {
        bars.map { ["id": $0.id, "start": $0.start, "width": $0.width, "height": $0.height, "role": $0.role.rawValue] }
    }

    /// `StudioPlanHero(plan:currentWeek:showsWeekTime:)`.
    static func planHero(_ plan: StudioPlan, currentWeek: Int?, showsWeekTime: Bool = false) -> [String: Any] {
        let week = currentWeek ?? 0
        let subtitle: String
        if let currentWeek {
            let line = String(localized: "Week \(currentWeek + 1) of \(plan.totalWeeks)")
            subtitle = plan.phase(ofWeek: currentWeek).map { "\(line) · \(StudioPhaseText.name($0.phase))" } ?? line
        } else {
            subtitle = String(localized: "Starts \(StudioDateText.dayOfMonth(plan.startDay))")
        }
        let sessions = plan.week(week).filter { $0.minutes > 0 }
        let minutes = sessions.map(\.minutes).reduce(0, +)
        var figures: [[String: Any]] = []
        if showsWeekTime {
            figures.append(["value": StudioStrategyText.duration(minutes), "label": String(localized: "this week")])
        }
        figures.append(["value": "\(sessions.count)",
                        "label": String(localized: "studio.hero.sessions", defaultValue: "sessions")])
        figures.append(["value": "\(max(plan.totalWeeks - week - (currentWeek == nil ? 0 : 1), 0))",
                        "label": String(localized: "studio.hero.weeksLeft", defaultValue: "weeks left")])
        return ["photo": plan.goals.goals.first.map(StudioGoalText.photo) ?? "goalPhoto_fitness",
                "title": StudioPlanText.title(plan), "subtitle": subtitle, "figures": figures]
    }

    /// `StudioSeasonCurve(weeks:)`: one entry per `StudioSeasonWeek`, kinds in the band's fixed order.
    static func seasonWeeks(_ weeks: [StudioSeasonWeek]) -> [[String: Any]] {
        weeks.map { week -> [String: Any] in
            var out: [String: Any] = [
                "id": week.id, "total": week.total, "lighter": week.lighter, "start": week.start,
                "parts": week.minutes.map { ["family": $0.family.rawValue, "tint": StudioKind.tint($0.family).token,
                                              "minutes": $0.minutes] },
            ]
            if let phase = week.phase { out["phase"] = phase.rawValue }
            return out
        }
    }
}
