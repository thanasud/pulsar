#if os(iOS)
import SwiftUI
import UIKit
import StrandDesign
import StrandAnalytics
import StrandCore

/// Heart, body and mind as one row each on the Health tab (design A). Each row opens the page it names and
/// shows the same latest figure that page shows. The journal does not publish a refresh, so mood is read
/// again while this tab is on screen.
struct ForgeHealthHomeRows: View {
    @EnvironmentObject private var repo: Repository
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @State private var heart: (day: String, bpm: Int)?
    @State private var weight: [(day: String, value: Double)] = []
    @State private var fat: (day: String, percent: Double)?
    @State private var stress: StressMath.Daily?
    @State private var moodToday: Int?
    @State private var read = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            heartGroup
            bodyGroup
            mindGroup
        }
        .forgeShownTask(id: repo.refreshSeq) { await load() }
        .forgeShownTask(id: repo.reloadKey(.journal, .series)) { await reloadMood() }
        .background {
            ForgeHealthAppear { Task { await reloadMood() } }
        }
    }

    private var heartGroup: some View {
        ForgeGroup {
            NavigationLink(value: ForgeRoute.heart(.day)) {
                ForgeRow(systemImage: "heart.fill", tint: ForgeColor.tabTint(.health),
                         title: AppPages.title(.heartDay),
                         subtitle: String(localized: "The day, live now, and beat to beat"),
                         value: heart.map { String($0.bpm) },
                         unit: heart.map { String(localized: "average") + ", " + Self.dayNote($0.day) })
            }
            .buttonStyle(LiquidPressStyle())
        }
    }

    private var bodyGroup: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForgeSectionTitle(title: "Body")
            ForgeGroup {
                NavigationLink(value: TabRoute.weight) {
                    ForgeRow(systemImage: "scalemass", tint: ForgeColor.tabTint(.health),
                             title: AppPages.title(.weight), subtitle: String(localized: "Trend and goal"),
                             value: weightText, unit: weekNote)
                }
                ForgeRowDivider(inset: 56)
                NavigationLink(value: MoreDestination.body) {
                    ForgeRow(systemImage: "figure.stand", tint: ForgeColor.tabTint(.health),
                             title: AppPages.title(.body),
                             subtitle: String(localized: "Body fat, waist and more"),
                             value: fat.map { Self.oneDecimal($0.percent) + " %" },
                             unit: fat.map { String(localized: "body fat") + ", " + Self.dayNote($0.day) })
                }
                ForgeRowDivider(inset: 56)
                NavigationLink(value: MoreDestination.labBook) {
                    ForgeRow(systemImage: "testtube.2", tint: ForgeColor.tabTint(.health),
                             title: AppPages.title(.healthRecords),
                             subtitle: String(localized: "Blood tests, blood pressure"))
                }
            }
            .buttonStyle(LiquidPressStyle())
        }
    }

    private var mindGroup: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForgeSectionTitle(title: "Mind")
            ForgeGroup {
                NavigationLink(value: TabRoute.stress) {
                    ForgeRow(systemImage: "bolt.heart", tint: ForgeColor.tabTint(.health),
                             title: AppPages.title(.stress), subtitle: String(localized: "Calm and tense hours"),
                             value: stress.map { Self.oneDecimal($0.score) },
                             unit: stress.map { ForgeMeasureWidget.stressWord($0.score) + ", " + Self.dayNote($0.day) })
                }
                ForgeRowDivider(inset: 56)
                NavigationLink(value: ForgeRoute.mood) {
                    ForgeRow(systemImage: "face.smiling", tint: ForgeColor.tabTint(.health),
                             title: AppPages.title(.mood),
                             subtitle: read && moodToday == nil ? String(localized: "Not yet today")
                                : String(localized: "How your days felt"),
                             value: moodToday.map { "\($0) / 5" }, unit: moodToday == nil ? nil : String(localized: "today"))
                }
                ForgeRowDivider(inset: 56)
                NavigationLink(value: MoreDestination.breathe) {
                    ForgeRow(systemImage: "wind", tint: ForgeColor.tabTint(.health),
                             title: AppPages.title(.breathe),
                             subtitle: String(localized: "Guided, as long as you like"))
                }
            }
            .buttonStyle(LiquidPressStyle())
        }
    }

    /// The same merged series the Weight page reads, oldest first. The last point is the newest weigh-in.
    private var weightText: String? {
        guard let kg = weight.last?.value, kg > 10 else { return nil }
        let system = UnitSystem(rawValue: unitSystemRaw) ?? .metric
        return UnitFormatter.massFromKilograms(kg, system: system)
    }

    /// Change against the weigh-in about seven days earlier, in the same units as the figure.
    /// Requires the latest weigh-in to be recent and the comparison reading within 5–14 days before it,
    /// so a multi-month gap is never labelled "this week".
    private var weekNote: String? {
        let today = Repository.logicalDayKey(Date())
        guard let last = weight.last, last.value > 10,
              let minRecent = CycleSnapshot.add(-7, to: today), last.day >= minRecent,
              let low = CycleSnapshot.add(-14, to: last.day),
              let ago = CycleSnapshot.add(-7, to: last.day),
              let high = CycleSnapshot.add(-5, to: last.day),
              let then = weight.last(where: { $0.day >= low && $0.day <= ago })
                ?? weight.first(where: { $0.day > ago && $0.day <= high }),
              then.value > 10 else { return nil }
        let delta = last.value - then.value
        guard abs(delta) >= 0.05 else { return nil }
        let text = UnitFormatter.weeklyRate(delta, decimals: 1, signed: true)
        return String(localized: "\(text) this week")
    }

    private static func oneDecimal(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(1)).locale(AppLanguage.activeLocale))
    }

    /// "today", otherwise the day, so an old figure is not read as today's.
    private static func dayNote(_ key: String) -> String {
        let today = Repository.logicalDayKey(Date())
        if key == today { return String(localized: "today") }
        guard let d = StoreReader.localDay(fromKey: key) else { return key }
        if Calendar.current.isDateInYesterday(d) { return String(localized: "yesterday") }
        return d.formatted(.dateTime.day().month(.abbreviated).locale(AppLanguage.activeLocale))
    }

    private func load() async {
        async let heartRead = repo.exploreSeries(key: "avg_hr", source: Repository.whoopSource, days: 14)
        async let weightRead = repo.weightDailyValues(days: 120)
        async let stressRead = repo.exploreSeries(key: "stress", source: Repository.whoopSource, days: 120)
        async let fatRead = repo.bodyMetrics()
        let heartSeries = await heartRead
        let nextWeight = await weightRead
        let storedStress = await stressRead
        let metrics = await fatRead
        guard !Task.isCancelled else { return }
        if let last = heartSeries.last {
            heart = (last.day, Int(last.value.rounded()))
        } else {
            heart = nil
        }
        weight = nextWeight
        let stored = Dictionary(storedStress.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
        stress = StressMath.daily(days: repo.days, stored: stored, cut: .current())
        fat = Self.latestFat(metrics)
        await reloadMood()
        read = true
    }

    /// Newest measured body fat that is not the tape estimate. DEXA wins a tie on the same day.
    private static func latestFat(_ metrics: BodyMetrics) -> (day: String, percent: Double)? {
        let rows = Dictionary(grouping: metrics.series("body_fat"), by: \.source)
            .filter { $0.key != "navy" }
            .compactMap { source, points -> (String, String, Double)? in
                guard let last = points.last else { return nil }
                return (source, last.day, last.value)
            }
        guard let best = rows.max(by: { a, b in
            if a.1 != b.1 { return a.1 < b.1 }
            return (a.0 == "dexa" ? 1 : 0) < (b.0 == "dexa" ? 1 : 0)
        }) else { return nil }
        return (best.1, best.2)
    }

    private func reloadMood() async {
        let day = Repository.logicalDayKey(Date())
        let next = await repo.mood(day: day)
        guard !Task.isCancelled else { return }
        moodToday = next
    }
}

/// Mood over time, with the way to answer for today on the page itself.
struct ForgeMoodPage: View {
    @EnvironmentObject private var repo: Repository
    @State private var today: Int?
    @State private var logging = false

    var body: some View {
        if let metric = MetricCatalog.metric(key: "mood", source: "noop-mood") {
            MetricDetailView(metric: metric)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(today == nil ? String(localized: "Log today") : String(localized: "Change today")) { logging = true }
                    }
                }
                .task(id: repo.reloadKey(.journal, .series)) { today = await repo.mood(day: Repository.logicalDayKey(Date())) }
                .sheet(isPresented: $logging) {
                    ForgeMoodDaySheet(current: today) { value in
                        guard await repo.saveMood(day: Repository.logicalDayKey(Date()), value: value) else { return }
                        today = value
                    }
                }
        }
    }
}

/// Five faces for today. Saving writes the journal and the row updates before the sheet closes.
private struct ForgeMoodDaySheet: View {
    let current: Int?
    let save: (Int) async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Log today's mood")
                .font(.headline)
                .foregroundStyle(ForgeColor.text)
            HStack(spacing: 4) {
                ForEach(1...5, id: \.self) { step in
                    Button {
                        guard !saving else { return }
                        saving = true
                        Task {
                            await save(step)
                            dismiss()
                        }
                    } label: {
                        Text(verbatim: JournalBehaviourNames.scaleEmoji("mood", step: step) ?? "")
                            .font(.largeTitle)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Capsule().fill(current == step ? ForgeColor.accent.opacity(0.22) : Color.clear))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: JournalBehaviourNames.scaleStep("mood", step: step, languageTag: JournalLanguage.tag) ?? ""))
                }
            }
            Button("Cancel") { dismiss() }
                .font(.body)
                .foregroundStyle(ForgeColor.secondary)
        }
        .padding(20)
        .presentationDetents([.height(220)])
        .presentationDragIndicator(.visible)
    }
}

/// Reloads when this tab's controller is shown again, including after a pushed page is popped.
private struct ForgeHealthAppear: UIViewControllerRepresentable {
    var onAppear: () -> Void

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.onAppear = onAppear
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.onAppear = onAppear
    }

    final class Controller: UIViewController {
        var onAppear: (() -> Void)?
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            onAppear?()
        }
    }
}

#endif
