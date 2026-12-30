#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// The redesign's "This week's plan" page (prototype board "WeekPlan"): each day's Effort, done or planned,
/// and the week day by day. What is planned is the coach's agreed sessions (`CoachPlanStore`) and the
/// routines scheduled in the training plan (`TrainingHubModel`); what is done is the recorded workouts.
struct ForgeWeekPlanView: View {
    var onAsk: (String) -> Void = { _ in }
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var session: ActiveSessionController
    @ObservedObject private var store = CoachPlanStore.shared
    @StateObject private var hub = TrainingHubModel()
    @AppStorage(CoachFeaturePrefs.enabledKey) private var coachFeatureEnabled = false
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    @AppStorage("training.weekStartsOn") private var weekStartRaw = TrainingWeekStart.monday.rawValue
    /// The week's sessions, routines and conflicts as the last read of this run found them (`ForgeLastValues`), so
    /// the page opened again draws the week at once while the plan library is read again behind it.
    @State private var rows: [WorkoutRow] = ForgeWeekPlanView.kept?.rows ?? []
    /// The sessions and the plans have been read once: until then a day without either loads, it is not "No workout".
    @State private var read = ForgeWeekPlanView.kept != nil
    @State private var scrolledPast = false
    @State private var editingDay: TrainingDaySelection?
    /// Heavy leg days too close before a key run (Q73), each with the day that would suit better.
    @State private var conflicts: [HybridWeek.Conflict] = ForgeWeekPlanView.kept?.conflicts ?? []
    /// The routines' titles by day from the last read, drawn until this visit's plan library is read.
    @State private var routineTitles: [String: [String]] = ForgeWeekPlanView.kept?.routineTitles ?? [:]
    /// The followed Studio plan's open sessions by day, named as the plan names them: it lives beside the schedule.
    @State private var studioTitles: [String: [String]] = [:]

    private struct Kept {
        let rows: [WorkoutRow]
        let conflicts: [HybridWeek.Conflict]
        let routineTitles: [String: [String]]
    }

    private static var kept: Kept? { ForgeLastValues.value(ForgeLastValues.dayKey("weekPlan.page")) }

    private var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }
    private var weekStart: TrainingWeekStart { TrainingWeekStart(rawValue: weekStartRaw) ?? .monday }

    private var days: [Date] {
        var cal = Calendar.current
        cal.firstWeekday = weekStart == .monday ? 2 : 1
        let start = cal.dateInterval(of: .weekOfYear, for: Date())?.start ?? cal.startOfDay(for: Date())
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
    }

    /// One day of the week as the page shows it.
    struct Day: Identifiable {
        let date: Date
        let done: [WorkoutRow]
        let planned: [String]
        let firstOpenSession: String?
        let plannedEffort: Double?
        let effort: Double?
        var id: Date { date }
    }

    private var week: [Day] {
        let cal = Calendar.current
        let effortByDay = Dictionary(repo.days.map { ($0.day, $0.strain) }, uniquingKeysWith: { _, last in last })
        return days.map { date in
            let key = Repository.localDayKey(date)
            let done = rows.filter { cal.isDate(Date(timeIntervalSince1970: TimeInterval($0.startTs)), inSameDayAs: date) }
            let proposals = store.proposals(forDay: key).filter { $0.status.isCommitment || $0.status == .proposed }
            func label(_ p: PlanProposal) -> String {
                p.intent == .rest ? String(localized: "Rest day")
                    : [WorkoutSource.localizedDisplaySport(p.sport), p.durationMin.map { String(localized: "\($0) min") }]
                        .compactMap { $0 }.joined(separator: " · ")
            }
            let routines = hub.loaded ? hub.routines(on: date).map(\.title) : routineTitles[key] ?? []
            let studio = studioTitles[key] ?? []
            let openCoach = proposals.first { $0.status.isCommitment && $0.status != .completed && $0.intent != .rest }
            let firstOpen = openCoach.map(label) ?? hub.openRoutines(on: date).first?.title ?? studio.first
            return Day(date: date, done: done, planned: proposals.map(label) + routines + studio,
                       firstOpenSession: firstOpen,
                       plannedEffort: proposals.compactMap(\.targetEffort).max(),
                       effort: effortByDay[key] ?? nil)
        }
    }

    var body: some View {
        let week = self.week
        let today = Calendar.current.startOfDay(for: Date())
        let next = week.first { $0.date >= today && $0.firstOpenSession != nil }?.id
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForgeDetailHeader(overline: nil, title: String(localized: "This week's plan"),
                                  scrolledPast: $scrolledPast, picture: PagePicture(symbol: "calendar", accent: "checkmark", tint: .blue))
                if !conflicts.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(conflicts.enumerated()), id: \.offset) { _, c in
                            Label(HybridWeekText.conflict(c), systemImage: "figure.run")
                                .font(ForgeFont.body).foregroundStyle(ForgeColor.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .forgeCard(radius: ForgeRadius.card, padding: 16)
                }
                ForgeSectionTitle(title: "This week")
                ForgeGroup {
                    ForEach(Array(week.enumerated()), id: \.element.id) { index, day in
                        if index > 0 { ForgeRowDivider() }
                        Button { editingDay = TrainingDaySelection(date: day.date) } label: {
                            dayRow(day, isNext: day.id == next)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(Text("Change this day"))
                    }
                }
                if week.contains(where: { ($0.effort ?? 0) > 0 || ($0.plannedEffort ?? 0) > 0 }) {
                    effortColumns(week)
                }
                if coachFeatureEnabled {
                    ForgeChip(title: String(localized: "Change the plan with the coach"), systemImage: "bubble.left.and.text.bubble.right",
                              prominent: true) {
                        onAsk(String(localized: "Look at this week's plan, my Charge and what I have done so far, and suggest changes to the rest of the week."))
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .background(ForgeBackground(tab: .training))
        .forgeDetailBar(title: String(localized: "This week's plan"), showsTitle: scrolledPast)
        .sheet(item: $editingDay) { selection in
            NavigationStack {
                TrainingDayEditorView(date: selection.date, plan: hub.plan,
                    onSave: { override in Task { await hub.saveOverride(override, repo: repo) } },
                    onReset: { day in Task { await hub.clearOverride(day: day, repo: repo) } })
            }
        }
        .task(id: repo.refreshSeq) {
            // The plan library and the sessions read side by side; the conflicts need the library.
            let repo = repo, hub = hub, session = session, weekStart = weekStart
            async let hubRead: Void = hub.load(repo: repo, session: session, weekStartsOn: weekStart)
            let sessions = await repo.workoutRows(days: 8, reconcileHrCap: 0)
            if !Task.isCancelled { rows = sessions }
            await hubRead
            if let store = await repo.storeHandle(), let first = days.first, let last = days.last {
                let titles = await StudioWeekSessions.titles(store: store, from: Repository.localDayKey(first),
                                                             to: Repository.localDayKey(last))
                if !Task.isCancelled { studioTitles = titles }
            }
            if !Task.isCancelled { read = true }
            await loadConflicts()
            guard !Task.isCancelled, hub.loaded else { return }
            routineTitles = Dictionary(days.map { (Repository.localDayKey($0), hub.routines(on: $0).map(\.title)) },
                                       uniquingKeysWith: { first, _ in first })
            ForgeLastValues.keep(Kept(rows: rows, conflicts: conflicts, routineTitles: routineTitles),
                                 ForgeLastValues.dayKey("weekPlan.page"))
        }
    }

    /// Strength and running together (Q73): the week's routines and running-plan days through `HybridWeek`.
    private func loadConflicts() async {
        guard let store = await repo.storeHandle(), let first = days.first, let last = days.last else { return }
        let runs = (try? await store.plannedDays(from: Repository.localDayKey(first), to: Repository.localDayKey(last),
                                                 source: .runPlan)) ?? []
        let byDay = Dictionary(days.map { (PlannedWeek.weekday(of: Repository.localDayKey($0)), hub.routines(on: $0)) },
                               uniquingKeysWith: { a, _ in a })
        let exercises = Dictionary(hub.exercises.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        conflicts = HybridWeek.conflicts(HybridWeek.planned(routines: byDay, exercises: exercises,
                                                            runs: runs.filter { $0.status == .planned || $0.status == .moved }))
    }

    // MARK: Effort per day

    /// Effort per day on the stored 0 to 100 axis: a filled column for what was done, a dashed outline for
    /// what the plan targets on a day still to come.
    private func effortColumns(_ week: [Day]) -> some View {
        let cal = Calendar.current
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Effort").font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                Spacer()
                Text("filled: done · dashed: planned").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            }
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(week) { day in
                    let future = cal.startOfDay(for: day.date) > cal.startOfDay(for: Date())
                    VStack(spacing: 6) {
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ForgeColor.fill)
                            if let e = day.effort, !future, e > 0 {
                                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ForgeColor.effort)
                                    .frame(height: 96 * min(1, e / 100))
                            } else if let p = day.plannedEffort {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(ForgeColor.effort, style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                                    .frame(height: 96 * min(1, p / 100))
                            }
                        }
                        .frame(height: 96)
                        Text(day.date, format: .dateTime.weekday(.narrow).locale(AppLanguage.activeLocale))
                            .font(.system(.caption, weight: cal.isDateInToday(day.date) ? .bold : .regular))
                            .foregroundStyle(cal.isDateInToday(day.date) ? ForgeColor.trainingAccent : ForgeColor.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(day.date.formatted(.dateTime.weekday(.wide).locale(AppLanguage.activeLocale))))
                    .accessibilityValue(Text(day.effort.map { ForgeToday.effortText($0, scale: effortScale) } ?? String(localized: "No Effort yet")))
                }
            }
        }
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

    // MARK: Day rows

    private func dayRow(_ day: Day, isNext: Bool) -> some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let start = cal.startOfDay(for: day.date)
        let isToday = start == today
        let past = start < today
        var planned = day.planned
        if isNext, let firstOpen = day.firstOpenSession, let index = planned.firstIndex(of: firstOpen) {
            planned.remove(at: index)
            planned.insert(firstOpen, at: 0)
        }
        let title: String = {
            if let first = day.done.first {
                let names = day.done.map { WorkoutSource.localizedDisplaySport($0.sport) }
                return names.count > 1 ? names.joined(separator: ", ") : WorkoutSource.localizedDisplaySport(first.sport)
            }
            return planned.first ?? (past ? String(localized: "No workout") : String(localized: "Nothing planned"))
        }()
        let detail: String? = {
            if !day.done.isEmpty, isNext, let firstOpen = day.firstOpenSession {
                return [String(localized: "Up next"), firstOpen].joined(separator: " · ")
            }
            if !day.done.isEmpty, let e = day.effort { return String(localized: "done · Effort \(ForgeToday.effortText(e, scale: effortScale))") }
            if planned.count > 1 { return planned.dropFirst().joined(separator: " · ") }
            if let p = day.plannedEffort, !past { return String(localized: "target Effort about \(ForgeToday.effortText(p, scale: effortScale))") }
            return nil
        }()
        let tag: (String, ForgeBadge.Tone)? = !day.done.isEmpty ? (String(localized: "done"), .good)
            : isToday && !day.planned.isEmpty ? (String(localized: "today"), .attention)
            : isNext ? (String(localized: "Up next"), .attention)
            : nil
        return HStack(spacing: 14) {
            VStack(spacing: 0) {
                Text(day.date, format: .dateTime.day().locale(AppLanguage.activeLocale))
                    .font(ForgeFont.figure(20))
                    .foregroundStyle(past && day.done.isEmpty ? ForgeColor.secondary : ForgeColor.text)
                Text(day.date, format: .dateTime.weekday(.abbreviated).locale(AppLanguage.activeLocale))
                    .font(.system(.caption)).foregroundStyle(ForgeColor.secondary)
            }
            .frame(width: 44)
            VStack(alignment: .leading, spacing: 2) {
                if !read && day.done.isEmpty && planned.isEmpty {
                    LoadingBar(width: 140, height: 12)
                        .accessibilityElement()
                        .accessibilityLabel(Text("loading"))
                } else {
                    Text(title).font(.system(.callout, weight: .semibold))
                        .foregroundStyle(past && day.done.isEmpty ? ForgeColor.secondary : ForgeColor.text)
                }
                if let detail { Text(detail).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary) }
            }
            Spacer(minLength: 8)
            if let tag { ForgeBadge(text: tag.0, tone: tag.1) }
            Image(systemName: "chevron.right").font(.system(.footnote, weight: .semibold))
                .foregroundStyle(ForgeColor.tertiary).accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
#endif
