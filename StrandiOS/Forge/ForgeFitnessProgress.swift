#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// "Fitness & progress" (design round 2026-12-02): what the training builds, split off the Training tab so the tab
/// is for acting. Your fitness with the self tests, what works for you and the key values; Training Load's
/// development cards (strength, VO₂max and the performance evidence) follow on the same page
/// (`TrainingLoadView(page: .fitness)`), so each fact is shown in one place.
struct ForgeFitnessProgressCards: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var session: ActiveSessionController
    @StateObject private var hub = TrainingHubModel()
    @AppStorage("training.weekStartsOn") private var weekStartRaw = TrainingWeekStart.monday.rawValue
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceSystemRaw = ""
    /// The last 30 days' sessions, the same read the Training tab keeps (`ForgeLastValues`), so the key values draw
    /// at once when the tab read them first.
    @State private var recent: [WorkoutRow] = ForgeLastValues.value(ForgeLastValues.dayKey("training.recent")) ?? []
    @State private var recentLoaded = (ForgeLastValues.value(ForgeLastValues.dayKey("training.recent")) as [WorkoutRow]?) != nil

    private var weekStart: TrainingWeekStart { TrainingWeekStart(rawValue: weekStartRaw) ?? .monday }
    private var distanceSystem: UnitSystem {
        UnitPrefs.resolveDistance(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric, override: distanceSystemRaw)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Release C (Q74, Q30): your fitness against your own eight weeks ago, with the self tests.
            // Both wait for the strength history: worked out over the empty one first, they replaced their kept
            // figures with a strength-less reading for a moment.
            ForgeFitnessProfileCard(history: hub.resolvedHistory, historyReady: hub.loaded)
            // Release C (Q50 to Q52): what works for you, compact until opened.
            ForgeWhatWorksCard(history: hub.resolvedHistory, historyReady: hub.loaded)
            keyValues
        }
        .task(id: "\(repo.refreshSeq)|\(weekStartRaw)") {
            // The plan library and the sessions read side by side.
            let repo = repo, hub = hub, session = session, weekStart = weekStart
            async let hubRead: Void = hub.load(repo: repo, session: session, weekStartsOn: weekStart)
            let rows = (await repo.workoutRows(days: 30, reconcileHrCap: 0)).sorted { $0.startTs > $1.startTs }
            if !Task.isCancelled {
                recent = rows
                recentLoaded = true
                ForgeLastValues.keep(rows, ForgeLastValues.dayKey("training.recent"))
            }
            await hubRead
        }
    }

    // MARK: Key values

    /// The pace tile follows what the wearer actually does: runs when there are any, walks otherwise.
    private func paceTile(_ rows: [WorkoutRow]) -> (label: String, paces: [Double])? {
        let runs = paces(matching: "run", in: rows)
        if !runs.isEmpty { return (String(localized: "Running pace"), runs) }
        let walks = paces(matching: "walk", in: rows)
        if !walks.isEmpty { return (String(localized: "Walking pace"), walks) }
        return nil
    }

    private func paces(matching sport: String, in rows: [WorkoutRow]) -> [Double] {
        rows.filter { $0.sport.lowercased().contains(sport) && ($0.distanceM ?? 0) > 500 }
            .sorted { $0.startTs < $1.startTs }
            .suffix(8)
            .compactMap { row in
                let secs = row.durationS ?? Double(max(row.endTs - row.startTs, 0))
                guard let m = row.distanceM, m > 0, secs > 0 else { return nil }
                return secs / (m / 1000)
            }
    }

    /// The month's sessions and the pace. The pace carries no verdict: "Your progress" above judges each sport by its
    /// heartbeats, and a second verdict from raw pace could contradict it. Effort belongs to Training Load, and VO₂max is not a tile here: the VO₂max
    /// card below shows it with its source and date, and a second copy could read a different day.
    ///
    /// Midnight, a new time zone and the 30-day edge all pass without a new workout, so the tile is drawn again every
    /// minute while it is on screen.
    private var keyValues: some View {
        TimelineView(.everyMinute) { _ in keyValues(at: Date()) }
    }

    private func keyValues(at now: Date) -> some View {
        let rows = recent.filter { WorkoutWeeks.inLastThirtyDays($0.startTs, now: now) }
        let weeks = WorkoutWeeks(timestamps: rows.map(\.startTs), now: now)
        let labels = weeks.starts.map { $0.formatted(.dateTime.day().month(.defaultDigits)) }
        return VStack(alignment: .leading, spacing: 8) {
            ForgeSectionTitle(title: "Key metrics")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                NavigationLink(value: ForgeRoute.workouts) {
                    ForgeMetricTile(label: String(localized: "Last 30 days"), value: recentLoaded ? "\(rows.count)" : nil,
                                    unit: String(localized: "workouts"),
                                    trend: nil, tint: ForgeColor.trainingData,
                                    bars: recentLoaded ? weeks.counts : nil, axisLabels: labels,
                                    loading: !recentLoaded)
                }
                if let pace = paceTile(rows) {
                    NavigationLink(value: TabRoute.cardio) {
                        ForgeMetricTile(label: pace.label,
                                        value: pace.paces.last.map { UnitFormatter.paceFromSecPerKm($0, system: distanceSystem) },
                                        unit: "", trend: pace.paces.count > 1 ? pace.paces.map { -$0 } : nil, tint: ForgeColor.trainingData)
                    }
                }
            }
            .buttonStyle(LiquidPressStyle())
        }
    }
}
#endif
