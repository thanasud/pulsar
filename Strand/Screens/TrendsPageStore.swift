import SwiftUI
import StrandAnalytics
import StrandCore
import WhoopStore

/// Reads the Trends page's input once per data change and builds the page for the chosen range from it, off the main
/// actor. The page on screen stays until the next one is ready. Used by the iPhone and the Mac; Android asks the core
/// for the same page (`trends.page`). Analysis migration required: no.
@MainActor final class TrendsPageStore: ObservableObject {
    /// What the page depends on besides the stored data.
    struct Question: Equatable {
        /// nil for all history.
        var spanDays: Int?
        var effortFromDayBefore = false
        var units = TrendsPageModel.Units()
        var firstWeekday = 2
    }

    /// The question behind the wearer's settings as the page's `@AppStorage` values hold them.
    static func question(range: TrendsView.Range, effortFromDayBefore: Bool, effortScaleRaw: String,
                         unitSystemRaw: String, temperatureRaw: String) -> Question {
        let system = UnitSystem(rawValue: unitSystemRaw) ?? .metric
        return Question(spanDays: range.days, effortFromDayBefore: effortFromDayBefore,
                        units: .init(system: system, temperature: UnitPrefs.resolveTemperature(system: system, override: temperatureRaw),
                                     effortScale: UnitPrefs.resolveEffortScale(effortScaleRaw)),
                        firstWeekday: TrainingPreferences.firstWeekday)
    }

    @Published private(set) var page: TrendsPageModel?
    /// Each day's Rest score from the same read, for the single day shown under "Week by week".
    @Published private(set) var restByDay: [String: Double] = [:]
    private var reading: (key: Repository.DataReloadKey, task: Task<TrendsPageInput, Never>)?

    init(kept: TrendsPageModel? = nil) { page = kept }

    /// The stored tables the page reads.
    static func key(_ repo: Repository) -> Repository.DataReloadKey {
        repo.reloadKeyWithCaches(.daily, .series, .sleep, .journal, .body)
    }

    func load(_ question: Question, repo: Repository) async {
        guard let input = await input(repo: repo), !Task.isCancelled else { return }
        let today = Repository.localDayKey(Date())
        let built = await runUnescalated(priority: .userInitiated) {
            TrendsPageModel.make(input, spanDays: question.spanDays, today: today, firstWeekday: question.firstWeekday,
                                 effortFromDayBefore: question.effortFromDayBefore, units: question.units)
        }
        guard !Task.isCancelled else { return }
        if restByDay != input.scores.rest { restByDay = input.scores.rest }
        if page != built { page = built }
    }

    /// One read serves every range: a range chosen while it runs waits for it instead of starting another.
    private func input(repo: Repository) async -> TrendsPageInput? {
        let key = Self.key(repo)
        if let reading, reading.key == key { return await reading.task.value }
        guard let store = await repo.storeHandle() else { return nil }
        if let reading, reading.key == key { return await reading.task.value }
        let reader = repo.storeReader(store), today = Repository.localDayKey(Date())
        let suppressed = Set(UserDefaults.standard.stringArray(forKey: Repository.suppressedSleepWakeDaysDefaultsKey) ?? [])
        let task = Task.detached(priority: .userInitiated) {
            await TrendsPageRead.input(reader: reader, today: today, suppressedSleepWakeDays: suppressed)
        }
        reading = (key, task)
        return await task.value
    }
}

extension TrendsPageModel.Link {
    /// The measure's own page. Weight has one that also takes a weigh-in.
    var route: TabRoute { key == TrendsPageRead.weightKey ? .weight : .metricSourced(key: key, source: source) }
}
