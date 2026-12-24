import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore

/// One weekly or monthly goal in full (design §7): where it stands, how to get there, how it went,
/// what counted, what it serves, and its settings.
struct PeriodGoalDetailView: View {
    let goalId: UUID

    @EnvironmentObject private var repo: Repository
    @ObservedObject private var store = PeriodGoalStore.shared
    @ObservedObject private var tracking = GoalTrackingStore.shared
    @ObservedObject private var longTerm = CoachGoalStore.shared
    @ObservedObject private var corrections = GoalCountingCorrections.shared
    @AppStorage(AppleInspiredColorsPrefs.enabledKey) private var appleColors = AppleInspiredColorsPrefs.defaultEnabled
    @Environment(\.dismiss) private var dismiss

    @State private var selectedHistory: String?
    @State private var showNotCounted = false
    /// The new design folds "What counted" away: the count above already says how many; the list is for checking.
    @State private var showCounted = false
    @State private var showAdvanced = false
    @State private var showDeleteConfirm = false
    @State private var showPauseConfirm = false
    @State private var journeyId: UUID?
    @State private var draftTarget: Double?
    /// Cross-source pairs in this period that wait for the wearer's "same session?" answer. Until it is
    /// given they count twice here, as they show twice in Training; the answer is offered where it counts.
    @State private var pendingPairs: [[TrainingSessionComponent]] = []

    private var snapshot: PeriodGoalSnapshot? { tracking.periodSnapshot(for: goalId) }
    private var goal: PeriodGoal? { store.goal(id: goalId) }

    var body: some View {
        ScreenScaffold(title: nil, topBackground: liquidScaffoldSky()) {
            if let snapshot, let goal {
                if NoopVisualStyle.skin == .forge {
                    forgeStage(snapshot)
                } else {
                    header(snapshot)
                    hero(snapshot)
                    facts(snapshot)
                }
                if let ramp = snapshot.rampSuggestion { rampCard(snapshot, suggested: ramp) }
                planCard(snapshot)
                historyCard(snapshot)
                countedCard(snapshot)
                chainCard(goal)
                settingsCard(goal)
            } else if let goal {
                // Ended or not computed yet: the settings are still reachable.
                Text(GoalFormat.title(goal)).font(StrandFont.title2)
                settingsCard(goal)
            } else {
                Text("This goal no longer exists.")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
            }
        }
        // The header carries the goal's name; the bar names the kind of goal instead of repeating it.
        .navigationTitle(goal.map { $0.period == .week ? String(localized: "Weekly goal") : String(localized: "Monthly goal") }
                         ?? String(localized: "Goal"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await tracking.refresh(repo: repo) }
        .task(id: snapshot.map { "\($0.periodStart)|\($0.counted.count)" }) { await loadPendingPairs() }
        .sheet(isPresented: Binding(get: { journeyId != nil }, set: { if !$0 { journeyId = nil } })) {
            if let journeyId { JourneyView(goalId: journeyId) }
        }
        .confirmationDialog("Delete this goal?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Delete goal", role: .destructive) {
                store.remove(goalId)
                refresh()
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the goal and its history from the device. Ending it keeps the history.")
        }
        .confirmationDialog("Pause this goal?", isPresented: $showPauseConfirm, titleVisibility: .visible) {
            ForEach(CoachGoal.PauseReason.allCases) { reason in
                Button(reason.label.localizedCatalogValue) {
                    store.pause(goalId, reason: reason)
                    refresh()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Paused weeks are protected: they don't count as missed and your series stays.")
        }
    }

    private func refresh() { Task { await tracking.refresh(repo: repo) } }

    private func loadPendingPairs() async {
        guard let s = snapshot, s.goal.metric.isWorkoutBased,
              let first = s.periodDays.first.flatMap({ PeriodGoalTracker.date($0, calendar: .autoupdatingCurrent) }),
              let last = s.periodDays.last.flatMap({ PeriodGoalTracker.date($0, calendar: .autoupdatingCurrent) })
        else { pendingPairs = []; return }
        let lo = Int(first.timeIntervalSince1970), hi = Int(last.timeIntervalSince1970) + 86_400
        let counted = Set(s.counted.compactMap(\.startTs))
        let fusion = await repo.trainingSessions(from: lo - 86_400, to: hi + 86_400)
        pendingPairs = fusion.ambiguous.filter { group in
            group.contains { $0.row.startTs >= lo && $0.row.startTs < hi && counted.contains($0.row.startTs) }
        }
    }

    private func decide(_ group: [TrainingSessionComponent], merge: Bool) {
        Task {
            await repo.decideTrainingSessionPair(group, merge: merge)
            await tracking.refresh(repo: repo)
            await loadPendingPairs()
        }
    }

    @ViewBuilder private var pendingPairsBlock: some View {
        ForEach(Array(pendingPairs.enumerated()), id: \.offset) { _, group in
            VStack(alignment: .leading, spacing: 8) {
                Label("Maybe recorded twice", systemImage: "rectangle.on.rectangle")
                    .font(StrandFont.footnote.weight(.semibold)).foregroundStyle(StrandPalette.textPrimary)
                ForEach(group) { component in
                    HStack(spacing: 8) {
                        Text(WorkoutSource.localizedDisplaySport(component.row.sport))
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textPrimary)
                        Text(Date(timeIntervalSince1970: TimeInterval(component.row.startTs)),
                             format: .dateTime.weekday(.abbreviated).hour().minute())
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                        Spacer(minLength: 6)
                        Text(Self.sourceLabel(component.row.source))
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    }
                }
                Text("Until you decide, both count.")
                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                HStack {
                    Button("Keep separate") { decide(group, merge: false) }.buttonStyle(.bordered)
                    Button("Same session") { decide(group, merge: true) }.buttonStyle(.borderedProminent)
                }
                .controlSize(.small)
            }
            Divider().overlay(StrandPalette.hairline)
        }
    }

    // MARK: - Header and hero

    /// The new design's head (design round 2026-12-05): one large thin number inside an
    /// open arc, the verdict under it, the days as dots, three quiet figures. Sentences moved out or behind a tap.
    private func forgeStage(_ s: PeriodGoalSnapshot) -> some View {
        let r = s.result
        return VStack(spacing: NoopMetrics.space3) {
            NoopCard(padding: NoopMetrics.space4) {
                VStack(alignment: .leading, spacing: NoopMetrics.space4) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: NoopMetrics.spaceHalf) {
                            Text(GoalFormat.title(s.goal))
                                .font(StrandFont.footnote.weight(.semibold))
                                .foregroundStyle(StrandPalette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space1) {
                                Text(GoalFormat.number(r.current, s.goal.metric))
                                    .font(StrandFont.rounded(48, weight: .light))
                                    .foregroundStyle(StrandPalette.textPrimary)
                                Text(s.goal.metric.aggregation == .average
                                     ? GoalFormat.unit(s.goal.metric, count: r.current)
                                     : String(localized: "of \(GoalFormat.amount(r.target, s.goal.metric))"))
                                    .font(StrandFont.subhead)
                                    .foregroundStyle(StrandPalette.textSecondary)
                            }
                            Text(GoalFormat.remainingLine(s))
                                .font(StrandFont.footnote)
                                .foregroundStyle(StrandPalette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: NoopMetrics.space2)
                        StatePill(s.style.word, tone: s.style.tone, showsDot: false)
                    }
                    if s.goal.period == .week,
                       [.count, .hitDays].contains(s.goal.metric.aggregation) {
                        let week = s.weekColumns()
                        GoalWeekColumns(columns: week.columns, scale: week.scale, tint: s.trackTint)
                    } else {
                        // The bar alone: "by today" and the projection have their own tiles below.
                        if s.goal.metric.aggregation != .average {
                            PaceTrack(fraction: r.fraction, paceFraction: nil, tint: s.trackTint, height: 6,
                                      animationKey: "detail-\(s.id)-\(s.periodStart)")
                        }
                        stageGraphic(s)
                    }
                }
            }
            if !stageTileList(s).isEmpty { stageTiles(s) }
        }
    }

    /// The period itself, under the bar: the week's days as dots, the month as a calendar, an average as columns.
    @ViewBuilder
    private func stageGraphic(_ s: PeriodGoalSnapshot) -> some View {
        switch s.goal.metric.aggregation {
        case .count, .hitDays:
            if s.goal.period == .week {
                DayDotStrip(days: s.dayDots(diameter: 22, withSymbols: true), tint: s.trackTint,
                            diameter: 22, suggested: Set(s.suggestedDays))
            } else {
                GoalMonthCalendar(snapshot: s)
            }
        case .sum:
            if s.goal.period == .month { GoalMonthCalendar(snapshot: s) }
        case .average:
            TargetColumns(values: s.dayValues.enumerated().map { $0.offset <= s.todayIndex ? $0.element : nil },
                          target: s.result.target, tint: s.trackTint, height: 90)
        }
    }

    /// The figures as small tiles, two to a row: a light number with its unit beside it,
    /// one short line under it. No sentence carries a figure the tiles already show.
    private func stageTiles(_ s: PeriodGoalSnapshot) -> some View {
        // One card, the figures side by side: separate cards repeated one shape three times.
        let tiles = stageTileList(s)
        return NoopCard(padding: NoopMetrics.space4) {
            HStack(alignment: .top, spacing: NoopMetrics.space3) {
                ForEach(Array(tiles.enumerated()), id: \.offset) { index, tile in
                    if index > 0 {
                        Rectangle().fill(StrandPalette.hairline).frame(width: 1)
                    }
                    figure(tile)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func stageTileList(_ s: PeriodGoalSnapshot) -> [(value: String, unit: String, label: String)] {
        let r = s.result
        let metric = s.goal.metric
        var tiles: [(value: String, unit: String, label: String)] = []
        // The count and the target already stand in the head ("15 of 10 workouts"); the tiles carry only
        // what the head does not say.
        if let pace = r.paceFraction, pace < 0.999, s.state != .achieved, r.current < r.target {
            let value = pace * r.target
            tiles.append((GoalFormat.number(value, metric), GoalFormat.unit(metric, count: value),
                          String(localized: "Target by today")))
        } else if metric.aggregation == .average {
            tiles.append((GoalFormat.number(r.target, metric), GoalFormat.unit(metric, count: r.target),
                          String(localized: "Target")))
        }
        // A projection only says something while days are left to change it.
        if let projected = r.projected, s.daysLeft > 1, metric.aggregation != .average,
           ![.achieved, .outOfReach, .protected, .noData].contains(s.state) {
            tiles.append(("≈ \(GoalFormat.number(projected, metric))", GoalFormat.unit(metric, count: projected),
                          String(localized: "Projected")))
        }
        // When this period is the best one, the first tile already shows that number: no second copy.
        if let best = s.history.map(\.value).max(), metric.aggregation != .average, best > r.current {
            // The goal's own periods only (at most `historyCount` plus this one), so name the stretch: an
            // all-time record elsewhere may be higher without either being wrong.
            let periods = s.history.count + 1
            tiles.append((GoalFormat.number(best, metric), GoalFormat.unit(metric, count: best),
                          s.goal.period == .week ? String(localized: "Best of \(periods) weeks")
                                                 : String(localized: "Best of \(periods) months")))
        } else if let needed = r.requiredPerDay {
            tiles.append((GoalFormat.number(needed, metric), GoalFormat.unit(metric, count: needed),
                          String(localized: "Needed")))
        }
        return tiles
    }

    private func figure(_ tile: (value: String, unit: String, label: String)) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.spaceHalf) {
            HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.spaceHalf) {
                Text(tile.value)
                    .font(StrandFont.rounded(28, weight: .light))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(tile.unit)
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Text(tile.label)
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    private func header(_ s: PeriodGoalSnapshot) -> some View {
        let identity = goalIdentityColor(s.goal.metric, appleColors: appleColors)
        return HStack(alignment: .center, spacing: 12) {
            Image(systemName: s.goal.metric.icon)
                .font(.system(size: 20, weight: .semibold)).foregroundStyle(identity)
                .frame(width: 44, height: 44)
                .background(Circle().fill(identity.opacity(0.14)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                // The state sits above the title in the flow, never on top of it: a long goal name
                // ("6 nights of 7.5 h a week") used to run underneath an overlaid pill.
                StatePill(s.style.word, tone: s.style.tone)
                Text(GoalFormat.title(s.goal))
                    .font(StrandFont.title2).foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(GoalFormat.range(s.periodDays)) · \(GoalFormat.remainingLine(s))")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func hero(_ s: PeriodGoalSnapshot) -> some View {
        let r = s.result
        NoopCard(padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                switch s.goal.metric.aggregation {
                case .count, .hitDays:
                    if s.goal.period == .week {
                        DayDotStrip(days: s.dayDots(diameter: 28, withSymbols: true), tint: s.trackTint,
                                    diameter: 28, suggested: Set(s.suggestedDays))
                    } else {
                        GoalMonthCalendar(snapshot: s)
                    }
                    PaceTrack(fraction: r.fraction, paceFraction: s.state == .achieved ? nil : r.paceFraction,
                              tint: s.trackTint, height: 12, segments: s.trackSegments,
                              projectedFraction: r.projected.map { $0 / max(r.target, 0.0001) },
                              animationKey: "detail-\(s.id)-\(s.periodStart)")
                case .sum:
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(GoalFormat.number(r.current, s.goal.metric))
                            .font(StrandFont.heroNumber).foregroundStyle(StrandPalette.textPrimary).monospacedDigit()
                        Text(String(localized: "of \(GoalFormat.amount(r.target, s.goal.metric))"))
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                    }
                    PaceTrack(fraction: r.fraction, paceFraction: s.state == .achieved ? nil : r.paceFraction,
                              tint: s.trackTint, height: 12,
                              projectedFraction: r.projected.map { $0 / max(r.target, 0.0001) },
                              animationKey: "detail-\(s.id)-\(s.periodStart)")
                    if s.goal.period == .month { GoalMonthCalendar(snapshot: s) }
                case .average:
                    TargetColumns(values: s.dayValues.enumerated().map { $0.offset <= s.todayIndex ? $0.element : nil },
                                  target: r.target, tint: s.trackTint, height: 90)
                }
                // A projection only says something while days are left to change it; on the last day,
                // or once the period is out of reach, it would just repeat the count.
                if let projected = r.projected, s.daysLeft > 1,
                   ![.achieved, .outOfReach, .protected, .noData].contains(s.state),
                   s.goal.metric.aggregation != .average {
                    Text(s.goal.period == .week
                         ? String(localized: "At your pace: about \(GoalFormat.amount(projected, s.goal.metric)) by the end of the week")
                         : String(localized: "At your pace: about \(GoalFormat.amount(projected, s.goal.metric)) by the end of the month"))
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func facts(_ s: PeriodGoalSnapshot) -> some View {
        let r = s.result
        let metric = s.goal.metric
        // One card with three columns, the same surface as every other card on the page (separate
        // opaque tiles floated on it as white blocks).
        return NoopCard(padding: 14) {
            HStack(spacing: 12) {
                // The new design's ring and hero already carry the count; a third "So far" repeats it.
                if NoopVisualStyle.skin != .forge {
                    fact(label: "So far", value: GoalFormat.amount(r.current, metric))
                    factDivider
                }
                // Once reached, a "by today" target is a hurdle already cleared: show the target itself.
                if let pace = r.paceFraction, pace < 0.999, s.state != .achieved, r.current < r.target {
                    fact(label: "Target by today", value: GoalFormat.amount(pace * r.target, metric))
                } else {
                    fact(label: "Target", value: GoalFormat.amount(r.target, metric))
                }
                // When this period is the best one, the first tile already shows that number: no second copy.
        if let best = s.history.map(\.value).max(), metric.aggregation != .average, best > r.current {
                    factDivider
                    // The goal's own periods only (at most `historyCount` plus this one), so name the
                    // stretch: an all-time record elsewhere may be higher without either being wrong.
                    let periods = s.history.count + 1
                    fact(label: s.goal.period == .week ? "Best of \(periods) weeks" : "Best of \(periods) months",
                         value: GoalFormat.amount(max(best, r.current), metric))
                } else if let needed = r.requiredPerDay {
                    factDivider
                    fact(label: "Needed", value: GoalFormat.amount(needed, metric))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var factDivider: some View {
        Rectangle().fill(StrandPalette.hairline).frame(width: 1).accessibilityHidden(true)
    }

    private func fact(label: LocalizedStringKey, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
            Text(value).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Plan and step-up

    @ViewBuilder
    private func planCard(_ s: PeriodGoalSnapshot) -> some View {
        // Out of reach, a plan has nothing left to plan; the state line already looks ahead.
        if !s.suggestedDays.isEmpty || !s.restDays.isEmpty, s.state != .achieved, s.state != .outOfReach {
            NoopCard(padding: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Plan to the end of the \(GoalFormat.periodWord(s.goal.period))").strandOverline()
                    if !s.suggestedDays.isEmpty {
                        // When the suggestion is every day that is left, "suggested" would be a pretence.
                        Text(s.suggestedDays.count >= openPlannedDays(s)
                             ? String(localized: "Every day left counts: \(dayNames(s.suggestedDays))")
                             : String(localized: "Suggested: \(dayNames(s.suggestedDays))"))
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textPrimary)
                    }
                    let restLeft = s.restDays.filter { $0 >= (s.periodDays[safe: max(0, s.todayIndex)] ?? "") }.sorted()
                    if !restLeft.isEmpty {
                        Text("Rest days: \(dayNames(restLeft))")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    }
                    // For a days goal every planned day needs exactly one day: the line would say nothing.
                    if [.close, .behind].contains(s.state), s.goal.metric.aggregation != .hitDays,
                       let needed = s.result.requiredPerDay {
                        Text("That is \(GoalFormat.amount(needed, s.goal.metric)) per planned day.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    }
                }
            }
        }
    }

    /// Planned days that can still add to the goal: from today, or tomorrow once today is final.
    private func openPlannedDays(_ s: PeriodGoalSnapshot) -> Int {
        let first = max(0, s.todayIndex) + (s.todayClosed ? 1 : 0)
        return s.periodDays.indices.filter { $0 >= first && !s.restDays.contains(s.periodDays[$0]) }.count
    }

    private func dayNames(_ days: [String]) -> String {
        let names = days.compactMap { day -> String? in
            guard let date = PeriodGoalTracker.date(day, calendar: .autoupdatingCurrent) else { return nil }
            return date.formatted(.dateTime.weekday(.wide))
        }
        return names.formatted(.list(type: .and))
    }

    private func rampCard(_ s: PeriodGoalSnapshot, suggested: Double) -> some View {
        NoopCard(padding: 14, tint: StrandPalette.accent) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Next step").strandOverline()
                Text("Your long-term plan suggests \(GoalFormat.amount(suggested, s.goal.metric)) this week instead of \(GoalFormat.amount(s.goal.target, s.goal.metric)).")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 16) {
                    Button(String(localized: "Take \(GoalFormat.number(suggested, s.goal.metric))")) {
                        store.setTarget(s.id, suggested, today: s.periodStart)
                        store.markRampAnswered(s.id, periodStart: s.periodStart)
                        StrandHaptic.commit.play()
                        refresh()
                    }
                    Button(String(localized: "Stay at \(GoalFormat.number(s.goal.target, s.goal.metric))")) {
                        store.markRampAnswered(s.id, periodStart: s.periodStart)
                        refresh()
                    }
                }
                .font(StrandFont.footnote.weight(.semibold)).foregroundStyle(StrandPalette.accent)
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - History

    @ViewBuilder
    private func historyCard(_ s: PeriodGoalSnapshot) -> some View {
        if !s.history.isEmpty {
            NoopCard(padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    if NoopVisualStyle.skin == .forge {
                        forgeSeriesHead(s)
                    } else {
                        Text(s.goal.period == .week ? "Last weeks" : "Last months").strandOverline()
                    }
                    // Reached periods in the goal's colour, "almost" lighter, missed ones as a quiet grey:
                    // the eye counts the coloured columns. The dashed line is the target.
                    if NoopVisualStyle.skin == .forge {
                        // Each week as a tile with its own amount; the newest eleven plus the running one.
                        GoalSeriesTiles(tiles: s.history.suffix(11).map { entry in
                            .init(id: entry.periodStart, value: GoalFormat.number(entry.value, s.goal.metric),
                                  outcome: entry.outcome, fraction: entry.fraction, spoken: spokenPeriod(entry, s))
                        } + [.init(id: s.periodStart, value: GoalFormat.number(s.result.current, s.goal.metric),
                                   outcome: nil, isCurrent: true,
                                   spoken: "\(s.goal.period == .week ? String(localized: "This week") : String(localized: "This month")): \(GoalFormat.progress(s))")],
                                        tint: s.identityColor, selection: $selectedHistory,
                                        isWeek: s.goal.period == .week)
                    } else {
                        PeriodHistoryBars(bars: s.history.map {
                            .init(id: $0.periodStart, fraction: $0.fraction, tint: historyTint($0.outcome, s))
                        } + [.init(id: s.periodStart, fraction: s.result.fraction, tint: s.identityColor, isCurrent: true)],
                                          height: 44, showsTarget: true, selection: $selectedHistory)
                    }
                    if let id = selectedHistory, let entry = s.history.first(where: { $0.periodStart == id }) {
                        let days = PeriodGoalTracker.periodDays(s.goal.period, containing: entry.periodStart,
                                                                calendar: TrainingPreferences.weekCalendar)
                        Text("\(GoalFormat.range(days)): \(GoalFormat.amount(entry.value, s.goal.metric)) of \(GoalFormat.amount(entry.target, s.goal.metric)) · \(GoalStatusStyle.of(entry.outcome).wordText)")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textPrimary)
                    } else if NoopVisualStyle.skin != .forge {
                        let reached = s.history.filter { $0.outcome == .achieved }.count
                        Text(s.goal.period == .week
                             ? String(localized: "Reached in \(reached) of the last \(s.history.count) weeks. Tap a column for details.")
                             : String(localized: "Reached in \(reached) of the last \(s.history.count) months. Tap a column for details."))
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    // A series of zero is not news. Say the running series when there is one, otherwise
                    // the best one so far, otherwise nothing.
                    if NoopVisualStyle.skin != .forge, s.currentStreak > 0 || s.bestStreak > 0 {
                        Text(streakLine(s))
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        Text("A period at 80 % or more keeps the series as “Almost”. Paused periods don't break it.")
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    /// A finished period as VoiceOver reads it: its dates, the amount against its own target and the verdict.
    private func spokenPeriod(_ entry: PeriodGoalSnapshot.HistoryEntry, _ s: PeriodGoalSnapshot) -> String {
        let days = PeriodGoalTracker.periodDays(s.goal.period, containing: entry.periodStart,
                                                calendar: TrainingPreferences.weekCalendar)
        return String(localized: "\(GoalFormat.range(days)): \(GoalFormat.amount(entry.value, s.goal.metric)) of \(GoalFormat.amount(entry.target, s.goal.metric)) · \(GoalStatusStyle.of(entry.outcome).wordText)")
    }

    private func historyTint(_ outcome: PeriodOutcome, _ s: PeriodGoalSnapshot) -> Color {
        switch outcome {
        case .achieved: return s.identityColor
        case .almost: return s.identityColor.opacity(0.5)
        // Grey, not the hairline tokens: in light mode those read as a white gap, not as a missed period.
        case .missed: return StrandPalette.textTertiary.opacity(0.45)
        case .protected, .noData: return StrandPalette.textTertiary.opacity(0.2)
        }
    }

    /// The new design's history head: the series as one large number, the rule behind the info symbol.
    private func forgeSeriesHead(_ s: PeriodGoalSnapshot) -> some View {
        let week = s.goal.period == .week
        let number = s.currentStreak
        return HStack(alignment: .firstTextBaseline) {
            if number > 0 {
                Text(emphasizing: number.formatted(), in: streakLine(s),
                     numberFont: StrandFont.rounded(32, weight: .light), textFont: StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let tally = reachedTally(s) {
                // No running series: how often the goal was met reads better than a row of grey tiles.
                VStack(alignment: .leading, spacing: NoopMetrics.spaceHalf) {
                    Text(emphasizing: tally.reached.formatted(), in: tally.line,
                         numberFont: StrandFont.rounded(32, weight: .light), textFont: StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    if s.bestStreak > 1 {
                        Text(streakLine(s))
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    }
                }
            } else {
                // No running series: a past best of one week is no headline; name the stretch instead.
                VStack(alignment: .leading, spacing: NoopMetrics.spaceHalf) {
                    Text(week ? "Last weeks" : "Last months").strandOverline()
                    if s.bestStreak > 1 {
                        Text(streakLine(s))
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// "Reached in 2 of 11 weeks" over the finished periods the tiles show; protected and empty ones are left
    /// out, since they never counted.
    private func reachedTally(_ s: PeriodGoalSnapshot) -> (reached: Int, line: String)? {
        let judged = s.history.suffix(11).filter { $0.outcome != .protected && $0.outcome != .noData }
        guard judged.count >= 2 else { return nil }
        let reached = judged.filter { $0.outcome == .achieved }.count
        let line = s.goal.period == .week
            ? String(localized: "Reached in \(reached) of \(judged.count) weeks")
            : String(localized: "Reached in \(reached) of \(judged.count) months")
        return (reached, line)
    }

    private func streakLine(_ s: PeriodGoalSnapshot) -> String {
        let week = s.goal.period == .week
        if s.currentStreak > 0 {
            let running = week ? String(localized: "\(s.currentStreak) weeks in a row")
                               : String(localized: "\(s.currentStreak) months in a row")
            return s.bestStreak > s.currentStreak ? String(localized: "\(running) · best \(s.bestStreak)") : running
        }
        return week ? String(localized: "Best series so far: \(s.bestStreak) weeks")
                    : String(localized: "Best series so far: \(s.bestStreak) months")
    }

    // MARK: - What counted (Q20)

    @ViewBuilder
    private func countedCard(_ s: PeriodGoalSnapshot) -> some View {
        NoopCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                let folded = NoopVisualStyle.skin == .forge && !showCounted
                if NoopVisualStyle.skin == .forge {
                    Button { withAnimation(StrandMotion.fade) { showCounted.toggle() } } label: {
                        HStack {
                            Text("What counted").strandOverline()
                            Spacer()
                            Text(s.counted.count.formatted())
                                .font(StrandFont.number(15, weight: .regular)).foregroundStyle(StrandPalette.textSecondary)
                            Image(systemName: showCounted ? "chevron.up" : "chevron.down")
                                .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("What counted").strandOverline()
                }
                // A pair waiting for an answer stays open even when the list is folded: it changes the count.
                if !pendingPairs.isEmpty { pendingPairsBlock }
                if !folded {
                    if s.counted.isEmpty {
                        Text("Nothing yet this \(GoalFormat.periodWord(s.goal.period)).")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    }
                    ForEach(s.counted) { item in contributionRow(item, goal: s.goal, counted: true) }
                    if s.goal.metric.isWorkoutBased {
                        Text("Missing a workout? Add it as a manual workout and it counts here.")
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !s.notCounted.isEmpty {
                        Divider().overlay(StrandPalette.hairline)
                        Button { withAnimation(StrandMotion.fade) { showNotCounted.toggle() } } label: {
                            HStack {
                                Text("Not counted (\(s.notCounted.count))")
                                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                                Spacer()
                                Image(systemName: showNotCounted ? "chevron.up" : "chevron.down")
                                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            }
                        }
                        .buttonStyle(.plain)
                        if showNotCounted {
                            ForEach(s.notCounted) { item in contributionRow(item, goal: s.goal, counted: false) }
                        }
                    }
                }
            }
        }
    }

    private func contributionRow(_ item: PeriodGoalSnapshot.Contribution, goal: PeriodGoal, counted: Bool) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(rowTitle(item, goal: goal))
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textPrimary)
                if let reason = item.reason {
                    Text(reason).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                }
            }
            Spacer(minLength: 6)
            if let source = item.source {
                Text(Self.sourceLabel(source))
                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(StrandPalette.surfaceInset))
            }
            if item.isManual {
                Image(systemName: "hand.raised.fill").font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .accessibilityLabel(Text("Corrected by you"))
            }
            if goal.metric.isWorkoutBased {
                Menu {
                    if counted {
                        Button("Doesn't count", systemImage: "minus.circle") {
                            corrections.set(goalId: goal.id, workoutKey: item.id, counts: false); refresh()
                        }
                    } else {
                        Button("Counts", systemImage: "plus.circle") {
                            corrections.set(goalId: goal.id, workoutKey: item.id, counts: true); refresh()
                        }
                    }
                    if item.isManual {
                        Button("Let NOOP decide", systemImage: "arrow.uturn.backward") {
                            corrections.set(goalId: goal.id, workoutKey: item.id, counts: nil); refresh()
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").foregroundStyle(StrandPalette.textSecondary)
                }
                .accessibilityLabel(Text("Change whether this counts"))
            }
        }
    }

    /// Where a workout came from, as a short chip.
    static func sourceLabel(_ source: String) -> String {
        switch WorkoutSource.classify(source) {
        case .whoop:        return String(localized: "Strap")
        case .apple:        return String(localized: "Health")
        case .detected, .confirmed: return String(localized: "Detected")
        case .manual:       return String(localized: "Manual")
        case .lifting:      return String(localized: "Lifting log")
        case .activityFile: return String(localized: "File")
        case .hevy:         return "Hevy"
        case .oura:         return "Oura"
        }
    }

    private func rowTitle(_ item: PeriodGoalSnapshot.Contribution, goal: PeriodGoal) -> String {
        let date = PeriodGoalTracker.date(item.day, calendar: .autoupdatingCurrent)?
            .formatted(.dateTime.weekday(.abbreviated).day()) ?? item.day
        switch goal.metric {
        // The sport in the wearer's language, as the pair above and Training name it.
        case .workouts:
            return "\(date) · \(WorkoutSource.localizedDisplaySport(item.title))"
        case .trainingMinutes, .distance, .zoneMinutes, .strengthMinutes:
            return "\(date) · \(WorkoutSource.localizedDisplaySport(item.title)) · \(GoalFormat.amount(item.value, goal.metric))"
        case .moderateMinutes, .vigorousMinutes:
            return "\(date) · \(GoalFormat.amount(item.value, goal.metric))"
        case .stepDays:
            return "\(date) · \(Int(item.value).formatted()) \(String(localized: "steps"))"
        case .sleepNights, .sleepAverage:
            return "\(date) · \(item.value.formatted(.number.precision(.fractionLength(1)))) h"
        case .workingSets:
            return "\(date) · \(Int(item.value)) \(String(localized: "sets"))"
        case .activeEnergy:
            return "\(date) · \(Int(item.value).formatted()) kcal"
        case .hydrationDays:
            return "\(date) · \((item.value / 1000).formatted(.number.precision(.fractionLength(1)))) l"
        case .restDays, .habitDays:
            return date
        }
    }

    // MARK: - Chain

    @ViewBuilder
    private func chainCard(_ goal: PeriodGoal) -> some View {
        NoopCard(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Belongs to").strandOverline()
                if let parentId = goal.parentGoalId, let parent = longTerm.goal(id: parentId) {
                    Button { journeyId = parentId } label: {
                        HStack {
                            Image(systemName: parent.kind.icon).foregroundStyle(StrandPalette.accent)
                                .accessibilityHidden(true)
                            Text(parent.title.isEmpty ? parent.kind.label.localizedCatalogValue : parent.title)
                                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textPrimary)
                            Spacer()
                            Image(systemName: "chevron.right").font(StrandFont.caption)
                                .foregroundStyle(StrandPalette.textTertiary).accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Menu {
                    Button("No long-term goal") { link(nil) }
                    ForEach(longTerm.activeGoals) { parent in
                        Button(parent.title.isEmpty ? parent.kind.label.localizedCatalogValue : parent.title) { link(parent.id) }
                    }
                } label: {
                    Text(goal.parentGoalId == nil ? "Link to a long-term goal" : "Change link")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.accent)
                }
            }
        }
    }

    private func link(_ parentId: UUID?) {
        guard let index = store.goals.firstIndex(where: { $0.id == goalId }) else { return }
        store.goals[index].parentGoalId = parentId
        refresh()
    }

    // MARK: - Settings (Q14: change the target right here)

    private func settingsCard(_ goal: PeriodGoal) -> some View {
        let range = goal.metric.range(for: goal.period)
        let step = goal.metric.step(for: goal.period)
        let target = Binding<Double>(
            get: { draftTarget ?? goal.target },
            set: { draftTarget = $0 })
        return NoopCard(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Settings").strandOverline()
                Stepper(value: target, in: range, step: step) {
                    HStack {
                        Text("Target value")
                        Spacer()
                        Text(GoalFormat.amount(target.wrappedValue, goal.metric)).monospacedDigit()
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                    .font(StrandFont.footnote)
                }
                if let draft = draftTarget, draft != goal.target {
                    Button("Save new target") {
                        store.setTarget(goal.id, draft, today: Repository.localDayKey(Date()))
                        draftTarget = nil
                        StrandHaptic.commit.play()
                        refresh()
                    }
                    .font(StrandFont.footnote.weight(.semibold))
                    .buttonStyle(.noopProminent)
                    Text("Applies from this \(GoalFormat.periodWord(goal.period)) on; earlier ones keep their target.")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                }
                if goal.metric.usesRestDays {
                    DisclosureGroup(isExpanded: $showAdvanced) {
                        RestDaysPicker(selection: Binding(
                            get: { Set(goal.restWeekdaysOverride ?? TrainingPreferences.restWeekdays) },
                            set: { newValue in
                                guard let index = store.goals.firstIndex(where: { $0.id == goal.id }) else { return }
                                store.goals[index].restWeekdaysOverride = newValue.sorted()
                                refresh()
                            }))
                        if goal.restWeekdaysOverride != nil {
                            Button("Use my usual rest days") {
                                guard let index = store.goals.firstIndex(where: { $0.id == goal.id }) else { return }
                                store.goals[index].restWeekdaysOverride = nil
                                refresh()
                            }
                            .font(StrandFont.footnote)
                        }
                    } label: {
                        Text("Advanced: rest days for this goal").font(StrandFont.footnote)
                    }
                }
                Divider().overlay(StrandPalette.hairline)
                // Real buttons, not blue words: these change the goal.
                HStack(spacing: 8) {
                    if goal.status == .paused {
                        Button { store.resume(goal.id); refresh() } label: { Label("Resume", systemImage: "play.fill") }
                    } else if goal.status == .active {
                        Button { showPauseConfirm = true } label: { Label("Pause", systemImage: "pause.fill") }
                    }
                    if goal.isOpen {
                        Button { store.end(goal.id); refresh() } label: { Label("End goal", systemImage: "flag.checkered") }
                    }
                    Spacer(minLength: 0)
                    Button(role: .destructive) { showDeleteConfirm = true } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel(Text("Delete"))
                    .tint(StrandPalette.statusCritical)
                }
                .font(StrandFont.footnote.weight(.semibold))
                .buttonStyle(.bordered)
                #if os(iOS)
                .buttonBorderShape(.capsule)
                #endif
                .controlSize(.small)
                .tint(StrandPalette.accent)
            }
        }
    }
}

/// The days of a month as a calendar, one cell per day, filled by how much the day contributed.
struct GoalMonthCalendar: View {
    let snapshot: PeriodGoalSnapshot

    var body: some View {
        let first = snapshot.periodDays.first.flatMap(PeriodCalendar.weekday) ?? 2
        let firstWeekday = TrainingPreferences.firstWeekday
        let leading = (first - firstWeekday + 7) % 7
        let maxValue = max(1, snapshot.dayValues.compactMap { $0 }.max() ?? 1)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        LazyVGrid(columns: columns, spacing: 4) {
            ForEach(0..<leading, id: \.self) { _ in Color.clear.frame(height: 22) }
            // Keyed by the day, not its position: the blank lead-in cells above are keyed 0, 1, 2…, and
            // two ForEach blocks sharing ids in one grid made SwiftUI drop the first days of the month.
            ForEach(Array(snapshot.periodDays.enumerated()), id: \.element) { index, day in
                let value = snapshot.dayValues[index] ?? 0
                let future = index > snapshot.todayIndex
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(future ? Color.clear : (value > 0 ? snapshot.trackTint.opacity(0.3 + 0.7 * min(1, value / maxValue))
                                                            : StrandPalette.hairline))
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(index == snapshot.todayIndex ? StrandPalette.textPrimary
                                      : (future ? StrandPalette.hairline : Color.clear),
                                      lineWidth: index == snapshot.todayIndex ? 1.5 : 1))
                    .frame(height: 22)
                    .overlay(Text(String(Int(day.suffix(2)) ?? 0)).font(.system(size: 9))
                        .foregroundStyle(StrandPalette.textSecondary))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Seven weekday chips in the training week's order.
struct RestDaysPicker: View {
    @Binding var selection: Set<Int>

    var body: some View {
        let order = (0..<7).map { ((TrainingPreferences.firstWeekday - 1 + $0) % 7) + 1 }
        let symbols = Calendar.autoupdatingCurrent.shortStandaloneWeekdaySymbols
        HStack(spacing: 6) {
            ForEach(order, id: \.self) { weekday in
                let on = selection.contains(weekday)
                Button {
                    if on { selection.remove(weekday) } else { selection.insert(weekday) }
                    StrandHaptic.selection.play()
                } label: {
                    Text(TrainingFlagshipText.weekdayShort(weekday - 1))
                        .font(StrandFont.footnote)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .foregroundStyle(on ? StrandPalette.surfaceRaised : StrandPalette.textPrimary)
                        .background(Capsule().fill(on ? StrandPalette.accent : StrandPalette.surfaceInset))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(symbols[weekday - 1]))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
