import Foundation

/// The question the plan page hands the coach ("Talk it through with your coach"): the plan, today's phase, this
/// week's check and Forge's suggestions, ending on the tool that drafts a change. One text for both phones, so the
/// coach reads the same plan the same way on each (fork, 2026-11-30; it was built on the iOS page alone). The first
/// line is the wearer's own question in their language, which the platform passes in; the rest is data for the
/// coach and stays in English, as the coach's other context does.
///
/// Analysis migration required: no. A prompt, not a stored derived value.
public enum DietCoachPrompt {
    public static func text(opening: String, plan: DietPlan, result r: DietTargets.Result, phase: DietProgram.Phase,
                            week: DietAdjust.Outcome?, adviceKinds: [String]) -> String {
        var lines = [opening]
        lines.append("Goal: \(r.goal.rawValue), way of eating: \(plan.form.rawValue), mode: \(plan.mode.rawValue).")
        lines.append("Average \(Int(r.averageKcal)) kcal a day, protein \(Int(r.proteinG)) g, carbs \(Int(r.carbsG)) g, fat \(Int(r.fatG)) g; usual burn \(Int(r.burnKcal)) kcal.")
        if r.goal == .lose || r.goal == .gain {
            lines.append("Pace \(r.pacePercent) % of body weight a week; goal weight \(r.goalWeightKg.map { String(Int($0)) } ?? "none").")
        }
        lines.append("Phase today: \(phase.rawValue). Adjustments so far: \(Int(r.adjustmentKcal)) kcal.")
        if let week {
            let trend = week.trendKgPerWeek.map { String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "unknown"
            lines.append("This week's check: \(week.hold?.rawValue ?? "changed \(Int(week.changeKcal)) kcal"), trend \(trend) kg a week.")
        }
        if !adviceKinds.isEmpty { lines.append("Pulsar's suggestions this week: \(adviceKinds.joined(separator: ", ")).") }
        lines.append("If a change makes sense, propose it with propose_diet_change.")
        return lines.joined(separator: "\n")
    }
}
