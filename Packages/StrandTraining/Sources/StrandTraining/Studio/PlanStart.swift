import Foundation

/// Starting a plan today instead of at the next week's first day.
///
/// A plan's weeks are the wearer's calendar weeks, so a plan made on a Thursday waits for Monday. Whoever wants to begin
/// at once gets the rest of this week as a short week of its own in front. Every later week keeps its date and its
/// content, which matters for a race: nothing before it moves.
///
/// Analysis migration required: no.
public enum PlanStart {
    static let phaseId = "start-week"

    /// Whether the plan opens with the short week `today` puts in front.
    public static func hasStartWeek(_ plan: StudioPlan) -> Bool { plan.phases.first?.id == phaseId }

    /// The up to four weeks a week's growth is measured against. The rest of a week a plan was begun in is no measure:
    /// the first full week would be cut down to it.
    static func weeksBefore(_ index: Int, in plan: StudioPlan) -> Range<Int> {
        let first = hasStartWeek(plan) ? 1 : 0
        return max(first, index - 4)..<max(first, index)
    }

    /// The plan begun on `today`, or nil when it already has a session today, begins later than the coming week or no
    /// session fits today beside the others.
    ///
    /// The short week holds the first week's sessions on the days still to come. When none of them stands on today, the
    /// first one that can moves there, in the order of `opening`. Asking to begin today is the
    /// wearer's word that the day is free, so today counts as a training day for that one session.
    public static func today(_ plan: StudioPlan, today: String, library: [String: TrainingExercise] = [:]) -> StudioPlan? {
        guard let wait = StudioDay.days(from: today, to: plan.startDay), (0..<7).contains(wait),
              let weekday = StudioDay.weekday(today), plan.totalWeeks > 0 else { return nil }
        let start = wait == 0 ? plan.startDay : StudioDay.add(plan.startDay, -7)
        // The first week as it would lie in this calendar week. A race happens once, on its own date.
        let shift = wait == 0 ? 0 : -7
        let week = plan.datedWeek(0).filter { (wait == 0 || !$0.session.isRace) && !PlanAdaptation.isRest($0.session) }
            .map { (day: StudioDay.add($0.day, shift), session: $0.session) }
        var kept = week.filter { $0.day >= today }
        // Only a walk is left of this week: a session that has gone by opens the plan in its place, where it fits.
        if wait > 0, let walk = kept.first(where: { $0.day == today && opening($0.session) == 1 }),
           !kept.contains(where: { $0.session.content != .fixed && opening($0.session) != 1 }) {
            let gone = week.filter { $0.day < today && opening($0.session) == 0 }
            let others = kept.filter { $0.session.id != walk.session.id }
            if let moved = moved(gone + others, to: today, weekday: weekday, start: start, plan: plan, library: library),
               opening(moved) == 0 {
                kept = [(today, moved)] + others
            }
        }
        if !kept.contains(where: { $0.day == today && $0.session.content != .fixed }) {
            guard let moved = moved(week, to: today, weekday: weekday, start: start, plan: plan, library: library) else { return nil }
            kept.removeAll { $0.session.id == moved.id }
            kept.insert((today, moved), at: 0)
        } else if wait == 0 {
            return nil
        }
        // A run off the bike whose ride has gone by has nothing to follow.
        let ids = Set(kept.map(\.session.id))
        let sessions = kept.map(\.session).filter { $0.brickAfter.map(ids.contains) ?? true }

        var begun = plan
        if wait == 0 {
            begun.overrides[0] = sessions
            return begun
        }
        begun.startDay = start
        begun.phases.insert(StudioPhase(id: phaseId, kind: plan.phases[0].kind, weeks: 1, template: sessions,
                                        growth: StudioGrowth(enduranceStep: 0), season: plan.phases[0].season), at: 0)
        begun.overrides = Dictionary(uniqueKeysWithValues: plan.overrides.map { ($0.key + 1, $0.value) })
        return begun
    }

    /// How well a session opens a plan, best first: a strength session or an easy one, then a walk (whoever asked for
    /// strength should not begin with a stroll), then the demanding endurance session.
    private static func opening(_ s: StudioSession) -> Int {
        if s.family.isStrength { return 0 }
        if s.isKey || s.effort.isHard { return 2 }
        return s.family == .walking ? 1 : 0
    }

    /// The session that comes to `today`, checked against the week's other sessions and the next week's first days.
    private static func moved(_ week: [(day: String, session: StudioSession)], to today: String, weekday: TrainingWeekday,
                              start: String, plan: StudioPlan, library: [String: TrainingExercise]) -> StudioSession? {
        let next = plan.datedWeek(start == plan.startDay ? 1 : 0).filter { $0.day < StudioDay.add(start, 10) }
        let rides = Set(week.compactMap(\.session.brickAfter))
        let inOrder = (0..<3).flatMap { rank in week.filter { opening($0.session) == rank } }
        for candidate in inOrder where PlanAdaptation.makesUp(candidate.session) && candidate.session.brickAfter == nil
            && !rides.contains(candidate.session.id) {
            var availability = plan.availability
            if (availability.day(weekday)?.minutes ?? 0) < candidate.session.minutes {
                availability.days.removeAll { $0.weekday == weekday }
                availability.days.append(.init(weekday: weekday, minutes: candidate.session.minutes))
            }
            let others = week.filter { $0.day >= today && $0.session.id != candidate.session.id } + next
            let context = PlanScheduler.Context(availability: availability, library: library, goals: plan.goals)
            guard let placed = PlanAdaptation.attempt(candidate.session, day: today, others: others, reference: start,
                                                      context: context) else { continue }
            var session = placed.0.session
            session.startMinute = nil
            return session
        }
        return nil
    }
}
