#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// The redesign's Workouts page (prototype board "Workouts"): thirteen weeks of activity as a calendar,
/// this week in numbers, and the sessions grouped by week. Each session opens the shipped workout detail;
/// holding one edits, relabels or removes it; a session can be added afterwards. The shipped list stays one
/// tap away for its filters, multi-select and merging. Every row carries a visible "•••" with the same choices.
struct ForgeWorkoutsView: View {
    @EnvironmentObject private var repo: Repository
    @State private var editor: ForgeWorkoutEditor.Target?
    @State private var removal: WorkoutRemoval?
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceSystemRaw = ""
    @AppStorage("training.weekStartsOn") private var weekStartRaw = TrainingWeekStart.monday.rawValue
    @State private var rows: [WorkoutRow] = []
    @State private var scrolledPast = false

    private var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }
    private var distanceSystem: UnitSystem {
        UnitPrefs.resolveDistance(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric, override: distanceSystemRaw)
    }
    private var calendar: Calendar {
        var cal = Calendar.current
        cal.firstWeekday = (TrainingWeekStart(rawValue: weekStartRaw) ?? .monday) == .monday ? 2 : 1
        return cal
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                ForgeDetailHeader(overline: nil, title: String(localized: "Workouts"),
                                  scrolledPast: $scrolledPast, picture: PagePicture(symbol: "figure.run", accent: "flame.fill", tint: ForgeColor.effort))
                actions
                calendarCard
                weekNumbers
                ForEach(weeks, id: \.start) { week in
                    Text(Self.weekTitle(week.start, calendar: calendar))
                        .font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
                        .padding(.horizontal, 4).padding(.top, 4)
                    ForgeGroup {
                        ForEach(Array(week.rows.enumerated()), id: \.offset) { index, row in
                            if index > 0 { ForgeRowDivider() }
                            HStack(spacing: 0) {
                                NavigationLink(value: ForgeRoute.workout(startTs: row.startTs, sport: row.sport)) {
                                    sessionRow(row)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    ForgeWorkoutMenuItems(row: row, edit: { editor = $0 }, ask: { removal = $0 }, removed: {
                                        rows.removeAll { $0.startTs == row.startTs && $0.sport == row.sport }
                                    })
                                }
                                ForgeWorkoutActionsButton(row: row, onRemoved: {
                                    rows.removeAll { $0.startTs == row.startTs && $0.sport == row.sport }
                                }).padding(.trailing, 4)
                            }
                        }
                    }
                }
                if rows.isEmpty {
                    Text("Workouts you record or import appear here.")
                        .font(ForgeFont.body).foregroundStyle(ForgeColor.secondary).padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .background(ForgeBackground(tab: .training))
        .forgeDetailBar(title: String(localized: "Workouts"), showsTitle: scrolledPast)
        .task(id: repo.refreshSeq) {
            rows = (await repo.workoutRows(days: 91, reconcileHrCap: 0)).sorted { $0.startTs > $1.startTs }
        }
        .sheet(item: $editor) { ForgeWorkoutEditor(target: $0) }
        .workoutRemovalDialog($removal)
    }

    // MARK: Actions

    private var actions: some View {
        HStack(spacing: 8) {
            Button { editor = .init() } label: {
                ForgeWorkoutActionChip(title: "Add workout", symbol: "plus", prominent: true)
            }
            .buttonStyle(.plain)
            NavigationLink(value: TabRoute.workouts) {
                ForgeWorkoutActionChip(title: "Manage sessions", symbol: "line.3.horizontal.decrease")
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Calendar

    /// Active energy (or Effort when energy is missing) per day for the last 13 weeks, one column per week.
    private var calendarCard: some View {
        let cal = calendar
        let today = cal.startOfDay(for: Date())
        let thisWeek = cal.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let first = cal.date(byAdding: .weekOfYear, value: -12, to: thisWeek) ?? thisWeek
        var load: [Date: Double] = [:]
        for r in rows {
            let day = cal.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(r.startTs)))
            load[day, default: 0] += r.energyKcal ?? (r.strain ?? 0) * 8
        }
        let top = max(load.values.max() ?? 1, 1)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Last 13 weeks").font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                Spacer()
                Text("active energy per day").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            }
            HStack(spacing: 4) {
                ForEach(0..<13, id: \.self) { w in
                    VStack(spacing: 4) {
                        ForEach(0..<7, id: \.self) { d in
                            let day = cal.date(byAdding: .day, value: w * 7 + d, to: first) ?? first
                            let v = load[day] ?? 0
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(day > today ? Color.clear
                                      : v > 0 ? Self.heat(v / top) : ForgeColor.fill)
                                .aspectRatio(1, contentMode: .fit)
                        }
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Training days in the last 13 weeks"))
            .accessibilityValue(Text("\(Set(load.keys).count) days with a workout"))
        }
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

    // MARK: This week

    private var weekNumbers: some View {
        let start = calendar.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
        let week = rows.filter { Date(timeIntervalSince1970: TimeInterval($0.startTs)) >= start }
        let minutes = week.reduce(0.0) { $0 + ($1.durationS ?? Double(max($1.endTs - $1.startTs, 0))) / 60 }
        let effort = week.compactMap(\.strain).reduce(0, +)
        return HStack(alignment: .top, spacing: 12) {
            stat("\(week.count)", String(localized: "this week"))
            stat(ForgeTrainingView.duration(minutes), String(localized: "time"))
            stat(ForgeToday.effortText(effort, scale: effortScale), String(localized: "Effort total"))
        }
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(ForgeFont.figure(22)).foregroundStyle(ForgeColor.text).lineLimit(1).minimumScaleFactor(0.5)
            Text(label).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: Sessions by week

    private struct Week { let start: Date; let rows: [WorkoutRow] }

    private var weeks: [Week] {
        let cal = calendar
        let grouped = Dictionary(grouping: rows) { cal.dateInterval(of: .weekOfYear, for: Date(timeIntervalSince1970: TimeInterval($0.startTs)))?.start ?? .distantPast }
        return grouped.keys.sorted(by: >).map { Week(start: $0, rows: grouped[$0] ?? []) }
    }

    static func weekTitle(_ start: Date, calendar: Calendar) -> String {
        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: Date())?.start else { return "" }
        if calendar.isDate(start, inSameDayAs: thisWeek) { return String(localized: "This week") }
        if let last = calendar.date(byAdding: .weekOfYear, value: -1, to: thisWeek), calendar.isDate(start, inSameDayAs: last) {
            return String(localized: "Last week")
        }
        return String(localized: "Week of \(start.formatted(.dateTime.day().month(.abbreviated).locale(AppLanguage.activeLocale)))")
    }

    private func sessionRow(_ row: WorkoutRow) -> some View {
        // One quiet colour for every sport on Training pages (design round 2026-12-05).
        let tint = ForgeColor.trainingData
        let start = Date(timeIntervalSince1970: TimeInterval(row.startTs))
        let secs = row.durationS ?? Double(max(row.endTs - row.startTs, 0))
        var parts = [start.formatted(.dateTime.weekday(.abbreviated).hour().minute().locale(AppLanguage.activeLocale)),
                     String(localized: "\(WorkoutDuration.displayedMinutes(seconds: secs)) min")]
        if let dm = row.distanceM, dm > 0 { parts.append(UnitFormatter.distanceFromMeters(dm, system: distanceSystem)) }
        return HStack(spacing: 12) {
            // The list rows' one mark: the sport's symbol alone in its colour (design review 2026-11-28).
            WorkoutTypeIcon(workoutType: row.sport, size: 20, weight: .semibold, color: tint)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(Repository.sessionName(row, titles: repo.sessionTitles))
                    .font(.system(.callout, weight: .semibold)).foregroundStyle(ForgeColor.text).lineLimit(1)
                Text(parts.joined(separator: " · ")).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let strain = row.strain {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(ForgeToday.effortText(strain, scale: effortScale)).font(ForgeFont.figure(19))
                        .foregroundStyle(ForgeColor.effortInk)
                    Text(DomainTheme.effort.productName).font(.system(.caption2)).foregroundStyle(ForgeColor.secondary)
                }
            }
        }
        .padding(.leading, 14).padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A capsule action at the top of the Workouts page.
private struct ForgeWorkoutActionChip: View {
    let title: LocalizedStringKey
    let symbol: String
    var prominent = false

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.system(.subheadline, weight: .semibold))
            .foregroundStyle(prominent ? ForgeColor.onTrainingAccent : ForgeColor.text)
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(Capsule().fill(prominent ? ForgeColor.trainingAccent : ForgeColor.fill))
    }
}

/// The workout editor, saving the way the shipped list does: the session is rescored from the strap's heart
/// rate right away, and every screen reading the list refreshes.
struct ForgeWorkoutEditor: View {
    struct Target: Identifiable {
        var editing: WorkoutRow? = nil
        /// A copy pre-fills the form but replaces nothing (see `WorkoutsView`).
        var isCopy = false
        let id = UUID()
    }

    var target = Target()
    /// Called with the workout's first part once it is saved and again once it is scored, so a page showing this
    /// workout can read it anew.
    var onSaved: (WorkoutRow) -> Void = { _ in }
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var intelligence: IntelligenceEngine

    var body: some View {
        ManualWorkoutSheet(editing: target.editing, isCopy: target.isCopy, hrSource: repo) { parts, replacing, typedKcal in
            guard await repo.saveWorkoutParts(parts, replacing: replacing, typedKcal: typedKcal) else { return false }
            let first = replacing.isEmpty ? nil : parts.min { $0.startTs < $1.startTs }
            Task {
                await repo.refresh()
                if let first { onSaved(first) }
                await intelligence.analyzeRecent(allowDayReuse: false)
                await repo.refresh()
                if let first { onSaved(first) }
            }
            return true
        }
    }
}

/// Opens one workout's shipped detail page directly: finds the row the list showed and hands it over.
struct ForgeWorkoutDetailHost: View {
    let startTs: Int
    let sport: String
    @EnvironmentObject private var repo: Repository
    @StateObject private var strength = StrengthModel()
    @State private var row: WorkoutRow?
    @State private var lift: (breakdown: StrengthSessionBreakdown, source: StrengthDataSource)?
    @State private var looked = false
    /// The workout after an edit from this page (its start or sport may be new), and how often it was read.
    @State private var edited: (startTs: Int, sport: String)?
    @State private var reads = 0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        LoadingFade(loaded: looked) {
            VStack(alignment: .leading, spacing: 16) {
                Text(WorkoutSource.localizedDisplaySport(sport))
                    .font(ForgeFont.largeTitle)
                    .foregroundStyle(ForgeColor.text)
                RoundedRectangle(cornerRadius: ForgeRadius.card, style: .continuous)
                    .fill(ForgeColor.card)
                    .frame(height: 112)
                RoundedRectangle(cornerRadius: ForgeRadius.card, style: .continuous)
                    .fill(ForgeColor.card)
                    .frame(height: 180)
                RoundedRectangle(cornerRadius: ForgeRadius.card, style: .continuous)
                    .fill(ForgeColor.card)
                    .frame(height: 96)
                Spacer(minLength: 0)
            }
            .padding(16)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Reading the session…"))
        } content: {
            if let lift {
                // A logged strength session opens its own analysis: exercises, sets and volume, with the
                // strap's heart rate when it covered the window.
                StrengthSessionDetailView(breakdown: lift.breakdown, matchedRow: row, source: lift.source, embedded: true)
            } else if let row {
                WorkoutDetailView(row: row, showsDone: false)
            } else {
                Text("This workout is no longer stored.")
                    .font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ForgeBackground(tab: .training))
        .toolbar {
            if let row {
                ToolbarItem(placement: .topBarTrailing) {
                    ForgeWorkoutActionsButton(row: row, onRemoved: { dismiss() }, onSaved: {
                        edited = ($0.startTs, $0.sport)
                        reads += 1
                    })
                }
            }
        }
        .task(id: reads) {
            let startTs = edited?.startTs ?? self.startTs, sport = edited?.sport ?? self.sport
            let age = max(1, Int(Date().timeIntervalSince1970) - startTs) / 86_400 + 2
            let found = (await repo.workoutRows(days: age, reconcileHrCap: 0)).first { $0.startTs == startTs && $0.sport == sport }
            // Which page it is gets decided before either shows. The complete strength history is read only when a
            // logged session lies in the workout's window, so every other workout opens at once.
            if let found, await hasLoggedSession(found) {
                await strength.load(repo: repo)
                // The logged session this row mirrors, by the same overlap rule the Strength page uses.
                if let summary = strength.summaries.first(where: { strength.matchedRow(for: $0)?.startTs == found.startTs }),
                   let breakdown = strength.breakdown(for: summary.workoutId) {
                    lift = (breakdown, strength.source(for: summary.workoutId))
                }
            }
            row = found
            looked = true
        }
    }

    /// Whether a logged strength session overlaps the workout. A session counts as an hour long without an end
    /// (`StrengthModel.matchedRow`), and none is looked for that began more than half a day earlier.
    private func hasLoggedSession(_ row: WorkoutRow) async -> Bool {
        guard let store = await repo.storeHandle() else { return false }
        let from = row.startTs - 12 * 3_600, to = row.endTs
        let imported = (try? await store.strengthWorkouts(from: from, to: to)) ?? []
        if imported.contains(where: { max($0.endTs, $0.startTs + 3_600) > row.startTs }) { return true }
        let own = (try? await store.nativeWorkouts(from: from, to: to)) ?? []
        return own.contains { max($0.endedAt, $0.startedAt + 3_600) > row.startTs }
    }
}
#endif


#if os(iOS)
extension ForgeWorkoutsView {
    /// Four fire steps for a day's active energy. A transparent orange turns brown on a dark card, so each
    /// step is its own colour: deep ember to bright flame in the dark, pale to full orange in the light.
    static func heat(_ share: Double) -> Color {
        let step = min(3, Int((min(1, max(0, share)) * 4).rounded(.down)))
        let light: [UInt32] = [0xFFD8BF, 0xFFB07A, 0xF5803A, 0xD4560F]
        let dark: [UInt32] = [0x6E2412, 0xA83A16, 0xE0601E, 0xFF9447]
        return ForgeColor.dyn(light[step], dark[step])
    }
}
#endif
