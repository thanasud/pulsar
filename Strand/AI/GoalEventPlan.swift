import Foundation
import StrandAnalytics

/// What the goal notifications say and when (plan §17h, Q25), without delivering anything: a daily goal reached and
/// new badges in one notice, the evening reminder for a streak still doable or a box still open, and a long-term
/// milestone passed. Shared by Apple's `GoalEventNotifier`, which posts through UserNotifications, and the Android
/// core (parity plan 2.3), whose host posts through its own notification manager. Both keep `State` between runs.
///
/// The rules the wearer chose: at most two goal notifications a day, bundled when they fall together; never in the
/// quiet hours, never after 21:00, never during a workout; and while the app is open the ring's own moment says it
/// instead. What happened is marked as handled whether or not it is told, so nothing is sent hours later.
enum GoalEventPlan {
    enum Kind: String, CaseIterable, Codable { case reached, streak, badge, milestone }

    static let dailyLimit = 2
    /// Never later than this minute of the day (21:00).
    static let latestMinute = 21 * 60
    /// "Still doable" for a step streak in the evening: about 45 minutes of walking.
    static let doableSteps = 45 * 110

    /// Today's bookkeeping, replaced when the day changes, plus what was ever told.
    struct State: Codable, Equatable {
        var day = ""
        var sent = 0
        var reached: [String] = []
        var eveningSent = false
        var toldBadges: [String] = []
        var milestoneCounts: [String: Int] = [:]
        var milestoneRoutes: [String: String] = [:]
    }

    /// What the host knows at this moment.
    struct Context {
        var kinds: Set<Kind>
        var workoutInProgress = false
        var appIsActive = false
        /// Whether `now` falls in the wearer's quiet hours.
        var quiet = false
        /// The minute of the day the evening reminder may go from (`eveningMinute` on Apple).
        var eveningMinute = 19 * 60
        var seenBadgeIds: Set<String> = []
    }

    /// One notification to post. `tickGoalId` and `tickDay` let it tick the one open box; `evening` picks the
    /// category with "remind me in an hour".
    struct Message: Equatable {
        let id: String, title: String, body: String
        var tickGoalId: String?, tickDay: String?
        var evening = false
    }

    // MARK: - Daily

    static func daily(todayActions: [GoalActionOccurrence], motivation: GoalMotivationSnapshot?, state input: State,
                      context: Context, now: Date, calendar: Calendar) -> (Message?, State) {
        let day = GoalActionEvaluator.dayKey(now, calendar: calendar)
        var state = input
        if state.day != day {
            state.day = day; state.sent = 0; state.reached = []; state.eveningSent = false
        }
        let freshReached = todayActions.filter {
            $0.isCompleted && $0.fraction != nil && !state.reached.contains($0.action.id.uuidString)
        }
        state.reached += freshReached.map(\.action.id.uuidString)
        var told = Set(state.toldBadges)
        let freshBadges = (motivation?.earned ?? []).filter {
            !told.contains($0.id) && !context.seenBadgeIds.contains($0.id)
        }
        told.formUnion(freshBadges.map(\.id))
        state.toldBadges = told.sorted()
        // Only what was just earned is news: a new kind of badge finds a long history already behind it.
        let lastWeek = GoalActionEvaluator.dayKey(now.addingTimeInterval(-7 * 86_400), calendar: calendar)
        let newsBadges = freshBadges.filter { ($0.earnedOn ?? "") >= lastWeek }

        guard !context.kinds.isEmpty, !context.workoutInProgress, !context.appIsActive else { return (nil, state) }
        let minute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        guard minute < latestMinute, !context.quiet, state.sent < dailyLimit else { return (nil, state) }

        // Reached and new badges, in one notification.
        var title: String?
        var lines: [String] = []
        if context.kinds.contains(.reached), !freshReached.isEmpty {
            title = freshReached.count == 1 ? String(localized: "⭐ \(freshReached[0].action.title) reached")
                                            : String(localized: "⭐ \(freshReached.count) daily goals reached")
            for o in freshReached {
                if let streak = motivation?.streaks[o.action.id]?.current, streak >= 2 {
                    lines.append(String(localized: "\(o.action.title): day \(streak) in a row."))
                }
            }
        }
        if context.kinds.contains(.badge), !newsBadges.isEmpty {
            if title == nil {
                title = newsBadges.count == 1 ? String(localized: "New badge")
                                              : String(localized: "\(newsBadges.count) new badges")
            }
            lines.append(newsBadges.prefix(2).map(\.title).joined(separator: " · "))
        }
        if let title {
            let message = Message(id: "goal-event-\(day)-\(state.sent)", title: title, body: lines.joined(separator: " "))
            state.sent += 1
            return (message, state)
        }

        // Evening: a streak worth keeping that today has not met yet, while it is still doable.
        guard context.kinds.contains(.streak), !state.eveningSent, minute >= context.eveningMinute else {
            return (nil, state)
        }
        var text: String?
        for o in todayActions where !o.isCompleted {
            guard let streak = motivation?.streaks[o.action.id]?.current, streak >= 3,
                  let measured = o.measured, let target = o.measuredTarget else { continue }
            let left = target - measured
            switch o.action.requirement {
            case .steps where left > 0 && left <= Double(doableSteps):
                let steps = Int(left.rounded())
                text = String(localized: "\(steps.formatted()) steps to go for day \(streak + 1) in a row, about \(MomentumBuilder.walkMinutes(steps)) min of walking.")
            case .activeCalories where left > 0 && left <= 250:
                text = String(localized: "\(Int(left.rounded())) kcal to go for day \(streak + 1) in a row.")
            default:
                continue
            }
            break
        }
        // A box still to tick rides along; with exactly one, the notification can tick it.
        let openTicks = todayActions.filter { !$0.isCompleted && isTick($0.action.requirement) }
        guard text != nil || !openTicks.isEmpty else { return (nil, state) }
        var body = text ?? ""
        if !openTicks.isEmpty {
            let names = openTicks.prefix(2).map(\.action.title).joined(separator: ", ")
            body += (body.isEmpty ? "" : " ") + String(localized: "Still open: \(names).")
        }
        let tick = openTicks.count == 1 ? openTicks.first : nil
        let message = Message(id: "goal-evening-\(day)",
                              title: text != nil ? String(localized: "Keep your streak") : String(localized: "Still open today"),
                              body: body, tickGoalId: tick?.action.id.uuidString, tickDay: tick?.day, evening: true)
        state.eveningSent = true
        state.sent += 1
        return (message, state)
    }

    private static func isTick(_ requirement: GoalAction.Requirement) -> Bool {
        if case .manual = requirement { return true }
        return false
    }

    // MARK: - Long-term milestones

    /// A long-term goal passing a waypoint. Counted on every run and marked as seen whether or not it is told; the
    /// first count of a goal only records where it stands, so a goal that started past its first marks does not
    /// announce them.
    static func longTerm(_ snapshots: [GoalTrackingSnapshot], state input: State, context: Context, now: Date,
                         calendar: Calendar) -> (Message?, State) {
        var state = input
        var fresh: [String] = []
        var newMarks = 0
        for snapshot in snapshots where snapshot.goal.status == .active {
            guard let (window, metric) = milestones(snapshot.reading) else { continue }
            let key = snapshot.id.uuidString
            let step = MilestoneLedger.advance(high: state.milestoneCounts[key], storedRoute: state.milestoneRoutes[key],
                                               window: window)
            if step.fresh > 0 {
                newMarks += step.fresh
                fresh.append(String(localized: "\(snapshot.displayTitle): \(LongTermFormat.value(window.values[step.high - 1], metric))"))
            }
            state.milestoneCounts[key] = step.high
            state.milestoneRoutes[key] = MilestoneLedger.route(window)
        }
        guard !fresh.isEmpty, context.kinds.contains(.milestone), !context.workoutInProgress, !context.appIsActive
        else { return (nil, state) }
        let day = GoalActionEvaluator.dayKey(now, calendar: calendar)
        if state.day != day { state.day = day; state.sent = 0; state.reached = []; state.eveningSent = false }
        let minute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        guard minute < latestMinute, !context.quiet, state.sent < dailyLimit else { return (nil, state) }
        let message = Message(id: "goal-milestone-\(day)-\(state.sent)",
                              title: newMarks == 1 ? String(localized: "Milestone reached")
                                                   : String(localized: "\(newMarks) milestones reached"),
                              body: fresh.prefix(2).joined(separator: " · "))
        state.sent += 1
        return (message, state)
    }

    // MARK: - The messages page (plan B4)

    /// A waypoint a long-term goal passed, as a note for the messages page: one per goal, route and waypoint.
    struct PageMark: Equatable {
        let id: String, line: String
    }

    /// The page's own count of waypoints per goal, kept apart from the notifications' so a note lands on the page
    /// whether or not goal notifications are switched on.
    struct PageLedger: Codable, Equatable {
        var counts: [String: Int] = [:]
        var routes: [String: String] = [:]
    }

    /// The waypoints passed since the ledger was last kept. A goal seen for the first time only records where it
    /// stands (`MilestoneLedger`), so turning this on never tells old news.
    static func pageMarks(_ snapshots: [GoalTrackingSnapshot], ledger input: PageLedger) -> ([PageMark], PageLedger) {
        var ledger = input
        var marks: [PageMark] = []
        for snapshot in snapshots where snapshot.goal.status == .active {
            guard let (window, metric) = milestones(snapshot.reading) else { continue }
            let key = snapshot.id.uuidString
            let step = MilestoneLedger.advance(high: ledger.counts[key], storedRoute: ledger.routes[key], window: window)
            let route = MilestoneLedger.route(window)
            if step.fresh > 0 {
                marks.append(PageMark(id: "goal-milestone:\(key):\(route):\(step.high)",
                                      line: String(localized: "\(snapshot.displayTitle): \(LongTermFormat.value(window.values[step.high - 1], metric))")))
            }
            ledger.counts[key] = step.high
            ledger.routes[key] = route
        }
        return (marks, ledger)
    }

    /// One goal event for the messages page: its kind, id and words.
    struct PageEvent: Equatable {
        let kind: AppMessageKind, id: String, title: String, body: String
    }

    /// The goals reached and the finished week, each once (`posted` holds the keys already told), for the messages
    /// page only: the goal notifications tell them on their own terms. Shared with the Android core
    /// (`messages.goalMarks`). Returns the events and the keys to keep.
    static func pageEvents(_ snapshots: [PeriodGoalSnapshot], posted input: [String]) -> ([PageEvent], [String]) {
        var posted = Set(input)
        var events: [PageEvent] = []
        for snapshot in snapshots where snapshot.goal.status == .active && snapshot.state == .achieved {
            let key = "achieved:\(snapshot.id.uuidString):\(snapshot.periodStart)"
            guard !posted.contains(key) else { continue }
            posted.insert(key)
            events.append(PageEvent(kind: .goalAchieved, id: "goal-achieved:\(snapshot.id.uuidString):\(snapshot.periodStart)",
                                    title: String(localized: "Goal reached"), body: GoalFormat.title(snapshot.goal)))
        }
        if let week = snapshots.first(where: { $0.goal.period == .week && $0.goal.status == .active && !$0.history.isEmpty }),
           week.todayIndex == 0 {
            let key = "review:\(week.periodStart)"
            if !posted.contains(key) {
                posted.insert(key)
                let last = snapshots.filter { $0.goal.period == .week }.compactMap(\.history.last)
                let reached = last.filter { $0.outcome == .achieved }.count
                events.append(PageEvent(kind: .goalReview, id: "goal-review:\(week.periodStart)",
                                        title: String(localized: "Your week in goals"),
                                        body: String(localized: "\(reached) of \(last.count) goals reached last week.")))
            }
        }
        guard posted.count != input.count else { return (events, input) }
        // Keep the record small: only this year's keys matter.
        return (events, Array(posted.sorted().suffix(400)))
    }

    private static func milestones(_ reading: GoalShapeReading?) -> (LongTermGoalMath.MilestoneWindow, LongTermMetric)? {
        switch reading {
        case .sum(let d)?: return d.milestones.map { ($0, d.metric) }
        case .target(let d)?: return d.milestones.map { ($0, d.metric) }
        case .best(let d)?: return d.milestones.map { ($0, .longestDistance) }
        default: return nil
        }
    }
}

// MARK: - Badges, in words (shared with the Android core)

extension GoalMotivation.Badge {
    var title: String {
        switch family {
        case .dailySteps: return String(localized: "\(threshold.formatted()) steps in a day")
        case .lifetimeSteps: return String(localized: "\(threshold.formatted()) steps in total")
        case .stepStreak: return String(localized: "\(threshold) days in a row")
        case .weeksReached:
            return threshold == 1 ? String(localized: "First weekly goal reached")
                                  : String(localized: "\(threshold) weekly goals reached")
        case .workouts: return String(localized: "\(threshold) workouts")
        case .trainingWeeks: return String(localized: "\(threshold) weeks in a row with 2 workouts")
        case .trainingHours: return String(localized: "\(threshold) hours of training")
        case .distance: return String(localized: "\(threshold.formatted()) km in total")
        case .sports: return String(localized: "\(threshold) different sports")
        case .weightLifted: return String(localized: "\(threshold.formatted()) tonnes lifted")
        case .strengthRecords:
            return threshold == 1 ? String(localized: "First strength record")
                                  : String(localized: "\(threshold) strength records")
        case .goodNights:
            return threshold == 1 ? String(localized: "First night of 7 hours")
                                  : String(localized: "\(threshold) nights of 7 hours")
        case .nightStreak: return String(localized: "\(threshold) nights of 7 hours in a row")
        case .highRecovery:
            return threshold == 1 ? String(localized: "First recovery of 70 or more")
                                  : String(localized: "\(threshold) recoveries of 70 or more")
        case .daysWorn: return String(localized: "\(threshold) days with your strap")
        case .specialDays: return special?.title ?? ""
        }
    }

    var special: GoalMotivation.SpecialDay? {
        family == .specialDays ? GoalMotivation.SpecialDay(rawValue: threshold) : nil
    }

    /// The short figure on the medal. Some locales (German among them) do not abbreviate thousands, so
    /// from 100,000 on a figure the locale left whole is written with the SI "k": "500.000" did not fit.
    var shortValue: String {
        guard special == nil else { return "" }
        guard threshold >= 1_000 else { return "\(threshold)" }
        let compact = threshold.formatted(.number.notation(.compactName))
        guard threshold >= 100_000, !compact.contains(where: \.isLetter) else { return compact }
        return "\((threshold / 1_000).formatted())k"
    }
}

extension GoalMotivation.BadgeFamily {
    var title: String {
        switch self {
        case .dailySteps: return String(localized: "Steps in a day")
        case .lifetimeSteps: return String(localized: "Steps in total")
        case .stepStreak: return String(localized: "Step goal streaks")
        case .weeksReached: return String(localized: "Weekly goals reached")
        case .workouts: return String(localized: "Workouts")
        case .trainingWeeks: return String(localized: "Training weeks in a row")
        case .trainingHours: return String(localized: "Hours of training")
        case .distance: return String(localized: "Kilometres in total")
        case .sports: return String(localized: "Different sports")
        case .weightLifted: return String(localized: "Tonnes lifted")
        case .strengthRecords: return String(localized: "Strength records")
        case .goodNights: return String(localized: "Nights of 7 hours")
        case .nightStreak: return String(localized: "Nights of 7 hours in a row")
        case .highRecovery: return String(localized: "High recovery")
        case .daysWorn: return String(localized: "Days with your strap")
        case .specialDays: return String(localized: "Special days")
        }
    }
}

extension GoalMotivation.SpecialDay {
    var title: String {
        switch self {
        case .earlyBird: return String(localized: "Early bird")
        case .longNight: return String(localized: "Long night")
        case .topRecovery: return String(localized: "Fully charged")
        case .fullDay: return String(localized: "All in one day")
        case .longWorkout: return String(localized: "Long haul")
        case .twoSports: return String(localized: "Two sports")
        case .fullWeekend: return String(localized: "Active weekend")
        case .comeback: return String(localized: "Comeback")
        case .newYear: return String(localized: "New year")
        }
    }

    /// What earns it.
    var rule: String {
        switch self {
        case .earlyBird: return String(localized: "A workout before 7 in the morning")
        case .longNight: return String(localized: "A night of 9 hours or more")
        case .topRecovery: return String(localized: "A recovery of 90 or more")
        case .fullDay: return String(localized: "10,000 steps, a workout and 7 hours of sleep in one day")
        case .longWorkout: return String(localized: "A workout of 2 hours or more")
        case .twoSports: return String(localized: "Two different sports in one day")
        case .fullWeekend: return String(localized: "A workout on Saturday and on Sunday")
        case .comeback: return String(localized: "A workout after two weeks without one")
        case .newYear: return String(localized: "A workout on 1 January")
        }
    }
}
