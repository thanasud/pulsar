import Foundation
import StrandCore
import StrandAnalytics
import StrandTraining
import WhoopStore

// The rules of the Training Studio's plan pages (the plan, its session sheet, the audit and the athlete profile),
// moved out of the iPhone's views (2026-12-11) so Android's `studio.plan.*` ops run the same code instead of a second
// copy. The views draw; what they show is decided here.
//
// Analysis migration required: no.

/// The plan page's rules: the week board's days, the event week, a session's nutrition line, the food week and every
/// edit's path through the validator.
enum StudioPlanLogic {
    /// The seven days of a plan week from its first day, each with its sessions, as the week board shows them.
    static func days(_ plan: StudioPlan, week index: Int) -> [(day: String, sessions: [StudioSession])] {
        let dated = plan.datedWeek(index)
        let start = plan.weekStart(index)
        return (0..<7).map { offset in
            let day = StudioDay.add(start, offset)
            return (day, dated.filter { $0.day == day }.map(\.session))
        }
    }

    /// The week of the leading goal's event, if it has one.
    static func eventWeek(_ plan: StudioPlan, today: String) -> Int? {
        plan.goals.anchorEvent(today: today)?.dueDay.flatMap(plan.weekIndex(of:))
    }

    /// The session's one nutrition line: the next day's sessions and a race later in the same week. `lowEnergy` is the
    /// guidance's low-energy flag, read only for the week holding today.
    static func nutritionLine(_ plan: StudioPlan, session: StudioSession, week: Int,
                              lowEnergy: Bool) -> StudioNutrition.SessionLine? {
        let sessions = plan.week(week)
        let next = session.weekday.rawValue % 7 + 1
        // Sunday's tomorrow is the next week's Monday.
        let tomorrow = (next == 1 ? plan.week(week + 1) : sessions).filter { $0.weekday.rawValue == next }
        let race = sessions.first { $0.isRace && $0.weekday.rawValue > session.weekday.rawValue }
        return StudioNutrition.sessionLine(session, tomorrow: tomorrow,
                                           raceIn: race.map { $0.weekday.rawValue - session.weekday.rawValue },
                                           raceMinutes: race?.minutes,
                                           lowEnergy: lowEnergy)
    }

    /// The health goal's food week (C.P3.4.6, S50) from the last seven days of the food log, nil without a health goal
    /// or with fewer logged days than the line needs.
    static func foodWeek(_ plan: StudioPlan, store: WhoopStore, today: String,
                         diet: DietPlan?) async -> StudioNutrition.FoodWeek? {
        guard plan.goals.goals.contains(where: { $0.kind == .health }) else { return nil }
        let entries = (try? await store.foodLogEntries(from: StudioDay.add(today, -6), to: today)) ?? []
        return StudioNutrition.foodWeek(entries: entries, lastDay: today, male: nil, options: .forDiet(diet?.form))
    }

    /// Whether the plan's page shows the weight card's data at all: a weight-loss goal.
    static func hasWeightLoss(_ plan: StudioPlan) -> Bool {
        plan.goals.goals.contains { $0.kind == .weightLoss }
    }

    /// A session dragged to another day of its week, nil for a day that is not a date.
    static func moved(_ plan: StudioPlan, sessionId: String, week: Int, to day: String, now: Int) -> StudioPlan? {
        guard let weekday = StudioDay.weekday(day) else { return nil }
        return plan.moving(sessionId: sessionId, inWeek: week, to: weekday, now: now)
    }

    /// A session saved from its sheet: the whole-plan swaps first, against the weeks as they were, then the liked
    /// exercises, then this week's edit.
    static func edited(_ plan: StudioPlan, session: StudioSession, sessionId: String, week: Int,
                       swaps: [(String, StudioSwapChoice)], likes: [String], catalogue: [TrainingExercise],
                       now: Int) -> StudioPlan {
        var next = plan
        for (entryId, choice) in swaps {
            next = next.swapping(entryId: entryId, sessionId: sessionId, week: week, to: choice.exerciseId,
                                 scope: .wholePlan, neverAgain: choice.neverAgain, catalogue: catalogue, now: now)
        }
        for id in likes { next = next.liking(id) }
        return next.replacing(session, inWeek: week, now: now)
    }

    /// An edit through the validator: the plan to store and the one line saying what the validator changed on top of
    /// the wearer's edit (nil when it changed nothing).
    @MainActor
    static func checked(_ edited: StudioPlan, studio: StudioController, limits: PlanLimits,
                        goals: [StudioGoal]) -> (plan: StudioPlan, notice: String?) {
        let (checked, findings) = studio.validated(edited, limits: limits)
        let repaired = findings.filter { $0.severity == .repaired }
        return (checked, repaired.first.map { StudioFindingText.sentence($0, goals: goals) })
    }
}

/// The session sheet's rules: the figures on its photo and an exercise's name.
enum StudioSessionSheetLogic {
    /// Minutes and the count of exercises or steps, as the plan's photo shows its week.
    static func figures(_ session: StudioSession) -> [(value: String, label: String)] {
        var out: [(value: String, label: String)] = [(StudioStrategyText.duration(session.minutes),
                                                      String(localized: "studio.hero.length", defaultValue: "length"))]
        switch session.content {
        case .strength(let st):
            out.append(("\(st.exercises.count)", String(localized: "studio.hero.exercises", defaultValue: "exercises")))
            let sets = st.exercises.reduce(0) { $0 + $1.sets.filter { $0.kind != .warmup }.count }
            out.append(("\(sets)", String(localized: "studio.hero.sets", defaultValue: "sets")))
        case .endurance(let e) where e.flattened.count > 1:
            // A steady session is one step; the count only says something once there are several.
            out.append(("\(e.flattened.count)", String(localized: "studio.hero.steps", defaultValue: "steps")))
        default: break
        }
        return out
    }

    /// Other rides of the same kind for this one (`StudioRides.alternatives`), each with what it asks for: "5 × 3:00".
    /// Two that read the same are one choice.
    static func rides(for session: StudioSession, profile: AthleteProfile) -> [(label: String, session: StudioSession)] {
        let own = work(session)
        var seen = Set([own].compactMap { $0 }), out: [(label: String, session: StudioSession)] = []
        for ride in StudioRides.alternatives(for: session, profile: profile) {
            guard let work = work(ride) else { continue }
            let label = ride.title == session.title ? work : "\(StudioSessionText.title(ride)): \(work)"
            if seen.insert(label).inserted { out.append((label, ride)) }
        }
        return out
    }

    /// The hard part of a ride in figures, nil when it has none.
    private static func work(_ session: StudioSession) -> String? {
        guard case .endurance(let e) = session.content else { return nil }
        let parts = e.steps.compactMap { step -> String? in
            if step.children.isEmpty { return step.role == .work ? StudioStepText.length(step.length) : nil }
            guard let main = step.children.first(where: { $0.role == .work }) ?? step.children.first else { return nil }
            return "\(max(1, step.repeats)) × \(StudioStepText.length(main.length))"
        }
        return parts.isEmpty ? nil : parts.joined(separator: " + ")
    }

    /// Whether this run is on a treadmill; nil where the question makes no sense (no run, or a race).
    static func treadmill(_ session: StudioSession) -> Bool? {
        if StudioRuns.isOnTreadmill(session) { return true }
        return StudioRuns.onTreadmill(session) == session ? nil : false
    }

    static func setTreadmill(_ session: StudioSession, _ on: Bool) -> StudioSession {
        on ? StudioRuns.onTreadmill(session) : StudioRuns.outside(session)
    }

    /// An exercise's or a drill's name: the catalogue's, else the drill key's, else the id.
    static func exerciseName(_ id: String, exercises: [TrainingExercise]) -> String {
        exercises.first { $0.id == id }.map { ExerciseNameText.title($0) } ?? StudioDrillText.keyName(id) ?? id
    }
}

/// The audit page's rules: which findings each section holds and the numbers of its small charts.
enum StudioAuditLogic {
    static let effortCodes: Set<StudioFinding.Code> = [.easyShareLow, .easyShareHigh, .monotonousWeek]
    static let hardSetCodes: Set<StudioFinding.Code> = [.regionUnderTarget, .regionOverTolerance, .tooManyHardSetsForRegion]
    static let rampCodes: Set<StudioFinding.Code> = [.loadRampSteep, .noLighterWeek, .enduranceJumpCapped,
                                                     .legLoadSteep]
    static let spacingCodes: Set<StudioFinding.Code> = [.hardDaysTooClose, .legsBeforeKeySession, .interferenceSameDay,
                                                        .noRestDay, .dayAfterHardNotEasy, .tooManyHardSessions]
    static let coverageCodes: Set<StudioFinding.Code> = [.goalUncovered]
    /// Every code a section above holds; the rest go under "Adjusted for you".
    static var shownCodes: Set<StudioFinding.Code> {
        effortCodes.union(hardSetCodes).union(rampCodes).union(spacingCodes).union(coverageCodes)
    }

    /// A section's findings for `week` (a finding of no week shows in every week).
    static func findings(_ audit: StudioAudit, codes: Set<StudioFinding.Code>, week: Int) -> [StudioFinding] {
        audit.findings.filter { codes.contains($0.code) && ($0.weekIndex == nil || $0.weekIndex == week) }
    }

    /// Findings no section holds (repairs of exercises, equipment, limits).
    static func otherFindings(_ audit: StudioAudit) -> [StudioFinding] {
        audit.findings.filter { !shownCodes.contains($0.code) }
    }

    /// One week's minutes by effort, the easy share and the floor it is judged against.
    struct EffortMix {
        /// Efforts with minutes, recovery to sprint.
        let parts: [(effort: StudioEffort, minutes: Int)]
        let total: Int
        let easy: Int
        let floor: Double
        var easyPercent: Int { Int((Double(easy) / Double(total) * 100).rounded()) }
        var floorPercent: Int { Int((floor * 100).rounded()) }
    }

    static func effortMix(_ audit: StudioAudit, week: Int) -> EffortMix {
        let minutes = audit.effortMinutes.indices.contains(week) ? audit.effortMinutes[week] : [:]
        let total = max(minutes.values.reduce(0, +), 1)
        let easy = minutes.filter { $0.key.isEasy }.values.reduce(0, +)
        let parts = StudioEffort.allCases.compactMap { effort -> (effort: StudioEffort, minutes: Int)? in
            guard let m = minutes[effort], m > 0 else { return nil }
            return (effort, m)
        }
        return EffortMix(parts: parts, total: total, easy: easy,
                         floor: StudioConstants.easyShareFloor(weeklyEnduranceMinutes: total))
    }

    /// One week's hard sets per region, most first, each with the range the audit judges it against, and the scale's
    /// top (the most sets or the highest range).
    struct HardSets {
        let rows: [(region: TrainingBodyRegion, count: Double, range: ClosedRange<Int>)]
        let top: Double
    }

    static func hardSets(_ audit: StudioAudit, week: Int, level: TrainingExperience) -> HardSets {
        let sets = audit.hardSets.indices.contains(week) ? audit.hardSets[week] : [:]
        // Equal counts fall back to the regions' own order: a dictionary has none, and two readouts of one week (or two
        // platforms) must not list tied regions differently.
        let order = TrainingBodyRegion.allCases
        let rows = sets.sorted {
            $0.value != $1.value ? $0.value > $1.value
                : (order.firstIndex(of: $0.key) ?? 0) < (order.firstIndex(of: $1.key) ?? 0)
        }
        let top = max(rows.first?.value ?? 1,
                      Double(rows.map { StudioConstants.regionHardSets($0.key, level).upperBound }.max() ?? 20))
        return HardSets(rows: rows.map { ($0.key, $0.value, StudioConstants.regionHardSets($0.key, level)) }, top: top)
    }

    /// Hours between one hard session and the next in `week`.
    static func gaps(_ audit: StudioAudit, week: Int) -> [Int] {
        audit.hardSpacingHours.indices.contains(week) ? audit.hardSpacingHours[week] : []
    }

    /// A gap shorter than the engine's spacing for hard endurance days.
    static func isShort(_ hours: Int) -> Bool { hours < StudioConstants.hoursBetweenHardEndurance }
}

/// The athlete profile page's rules: which lifts and sections it shows.
enum StudioAthleteProfileLogic {
    /// The lifts with a catalogue name, heaviest first. A lift whose key names no catalogue exercise (an imported
    /// title the catalogue lacks) is left out rather than shown by its internal key.
    static func lifts(_ profile: AthleteProfile,
                      exerciseName: (String) -> String) -> [(key: String, value: StudioEstimate)] {
        profile.oneRepMax.sorted { $0.value.value > $1.value.value }.filter { exerciseName($0.key) != $0.key }
    }

    /// Running paces, the wearer's stated cycling power or swim test, or a pulse: any of them shows the section.
    static func hasEndurance(_ profile: AthleteProfile) -> Bool {
        profile.criticalSpeed != nil || profile.criticalPower != nil || profile.criticalSwimSpeed != nil
            || profile.maxHeartRate != nil
    }

    static func showsStrength(_ profile: AthleteProfile, lifts: Int) -> Bool {
        lifts > 0 || profile.strengthGainPerWeek != nil
    }

    static func showsHabits(_ profile: AthleteProfile) -> Bool {
        !profile.adherenceByWeekday.isEmpty || profile.durationKept != nil
    }

    static func isEmpty(_ profile: AthleteProfile, lifts: Int) -> Bool {
        lifts == 0 && profile.strengthGainPerWeek == nil && !hasEndurance(profile) && profile.recoveryHours.isEmpty
            && profile.adherenceByWeekday.isEmpty && profile.durationKept == nil
    }

    /// Recovery per kind in the kind's order.
    static func recovery(_ profile: AthleteProfile) -> [(key: StudioRecoveryKind, value: StudioEstimate)] {
        profile.recoveryHours.sorted { $0.key.rawValue < $1.key.rawValue }
    }

    /// The three weekdays trained on most reliably.
    static func reliableDays(_ profile: AthleteProfile) -> [TrainingWeekday] {
        profile.adherenceByWeekday.sorted { $0.value.value > $1.value.value }.prefix(3).map(\.key)
    }

    /// Whether a value shows its basis line: always in detailed mode, and for a typical value in simple mode too.
    static func showsBasis(_ estimate: StudioEstimate, detailed: Bool) -> Bool {
        detailed || estimate.basis == .population
    }
}
