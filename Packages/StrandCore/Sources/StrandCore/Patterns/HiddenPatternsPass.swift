// i18n: data (feature and outcome keys stored in the database; the screen names them)
import Foundation
import StrandAnalytics
import WhoopStore

// HiddenPatternsPass.swift — the weekly step of the daily analysis pass that looks for patterns the wearer is not
// aware of (memory coach plan 2026-12-12, package 5) and stores what it found in `hiddenPattern` (GRDB v119).
//
// The feature library, all derived from what is already stored, day by day:
//   - every journal answer (a behaviour, a feeling's end, a derived event such as a workout or a late meal);
//   - the bedtime against the wearer's own usual of the 28 nights before (45 minutes later or earlier);
//   - a hard day (Effort in the own top quarter of the 60 days before), a day without a workout, the third
//     training day running, a load spike (the last 7 days' mean Effort 30 % above the last 28 days'), steps far
//     below or above the usual, a short night (an hour under the usual).
// Conditions: the evening before a free day (Friday and Saturday), after a short night, during a load spike. Days are
// compared weekday with weekday and Friday or Saturday with Friday or Saturday, since those evenings differ anyway.
// Outcomes: Charge, HRV, resting heart rate, sleep performance (resolved as every screen resolves them), sleep minutes
// and the deep share, on the day the night after the factor ends (lag 1) and the two after it.
//
// Not in the library yet: the cycle phase, phone use before sleep, time zone changes, the energy balance and causes in
// free text (the plan's API-model step); each needs a reader of its own.
//
// Medication and the cycle are known influences: they are searched like everything else, since a find about them is
// worth knowing, but stored as not suggestable, so no suggestion is ever made from them. Feelings are not either.
//
// Analysis migration required: yes, rides on AI-40 (`AnalysisRecipe.RebuildStep.hiddenPatterns`).

public enum HiddenPatternsPass {

    public static let cursor = "hidden.patterns.v1"
    /// Days between two runs: the patterns move slowly and the search over every cutoff is the costliest step.
    public static let intervalDays = 7

    /// A prefix for the features the pass derives itself, so they never collide with a journal key.
    public static let derivedPrefix = "day."
    public static let lateBedtime = "day.late_bedtime"
    public static let earlyBedtime = "day.early_bedtime"
    public static let hardDay = "day.hard_day"
    public static let restDay = "day.rest_day"
    public static let trainingStreak = "day.training_streak"
    public static let loadSpike = "day.load_spike"
    public static let lowSteps = "day.low_steps"
    public static let highSteps = "day.high_steps"
    public static let shortNight = "day.short_night"
    public static let freeEvening = "day.free_evening"

    public static let outcomes = ["recovery", "hrv", "rhr", "sleep_performance", "sleep_minutes", "deep_share"]
    static let resolvedOutcomes = ["recovery", "hrv", "rhr", "sleep_performance"]

    /// Pairs that hold by definition or say what every wearer knows.
    public static let blocked: Set<String> = [
        lateBedtime + "|sleep_minutes", earlyBedtime + "|sleep_minutes", shortNight + "|sleep_minutes",
        shortNight + "|sleep_performance", lateBedtime + "|sleep_performance", hardDay + "|recovery",
    ]

    // MARK: - Run

    /// Runs the step when a week has passed since the last run (or `force`, the rebuild). Returns whether rows were
    /// written.
    @discardableResult
    public static func run(reader: StoreReader, now: Date = Date(), force: Bool = false,
                           calendar: Calendar = .current) async -> Bool {
        let today = StoreReader.localDayKey(now)
        // Counted from the local day key, like every other day here, so the week does not slip a day near midnight.
        let dayNumber = PatternSuggestions.days(from: "1970-01-01", to: today)
        if !force, let last = try? await reader.store.cursor(cursor), dayNumber - last < intervalDays { return false }

        let input = await self.input(reader: reader, now: now, calendar: calendar)
        let known = Set(((try? await reader.store.behaviourEffects(window: "all")) ?? [])
            .filter(\.shown).map { $0.behaviourId + "|" + $0.outcome })
        let rows = self.rows(HiddenPatterns.findingsAndWatchList(input), known: known, computedDay: today,
                             settings: await behaviourSettings(reader.store))
        do {
            try await reader.store.replaceHiddenPatterns(rows)
            try await reader.store.setCursor(cursor, dayNumber)
            return true
        } catch {
            return false
        }
    }

    /// The search's input over the whole stored history, read from the store; the experiments are judged on the same.
    public static func input(reader: StoreReader, now: Date = Date(), calendar: Calendar = .current) async
        -> HiddenPatterns.Input {
        let today = StoreReader.localDayKey(now)
        let from = "2000-01-01"
        let dailyRows = StoreReader.mergeDaily(imported: await reader.unionDailyMetrics(from: from, to: today),
                                               computed: await reader.unionComputedDailyMetrics(from: from, to: today))
        let onsets = await JournalEffectsPass.sleepOnsets(reader: reader, from: from, now: now)
        let observations = await JournalObservations.read(reader: reader, from: from, to: today,
                                                          sleepOnsetByDay: onsets,
                                                          autoMissingIsNo: await JournalEffectsPass.autoMissing(store: reader.store))
        var resolved: [String: [String: Double]] = [:]
        for key in resolvedOutcomes {
            let series = await reader.exploreSeries(key: key, source: "my-whoop", from: from, to: today,
                                                    dailyRows: dailyRows, suppressedSleepWakeDays: [])
            resolved[key] = Dictionary(series.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
        }
        return makeInput(dailyRows: dailyRows, entries: JournalAnswers.entries(observations), onsets: onsets,
                         resolved: resolved, through: today, calendar: calendar)
    }

    /// The stored rows: findings the "What works for you" page already shows (the same factor and outcome, the day
    /// after, under no condition) are left out, being known.
    public static func rows(_ findings: [HiddenPatterns.Finding], known: Set<String>, computedDay: String,
                            settings: [String: JournalBehaviourSetting] = [:]) -> [HiddenPatternRow] {
        findings.compactMap { f -> HiddenPatternRow? in
            let t = f.test
            if t.condition == nil, t.lag == 1, known.contains(t.feature + "|" + t.outcome) { return nil }
            let forward = "[" + f.forward.map { String(format: "%.3f", $0) }.joined(separator: ",") + "]"
            return HiddenPatternRow(id: t.id, feature: t.feature, outcome: t.outcome, lag: t.lag,
                                    condition: t.condition, effect: t.effect, standardized: t.standardized,
                                    pairs: t.pairs, p: t.pValue, foundDay: f.foundDay, forward: forward,
                                    state: f.state.rawValue, suggestable: isSuggestable(t.feature, settings: settings),
                                    computedDay: computedDay)
        }
    }

    /// Whether a factor is something to try changing: never a medication, the cycle or a feeling. `settings` are the
    /// wearer's own entries and overrides by id: an own entry filed under Medication, a catalogue one moved there, or
    /// one whose own name names a medicine is never suggestable (review B1: an own "Elvanse" has an opaque id).
    public static func isSuggestable(_ feature: String, settings: [String: JournalBehaviourSetting] = [:]) -> Bool {
        if feature.hasPrefix(derivedPrefix) { return true }
        var id = feature
        if let dot = feature.lastIndex(of: "."),
           JournalBehaviourCatalog.behaviour(String(feature[..<dot]))?.isFeeling == true {
            id = String(feature[..<dot])
        }
        let setting = settings[id]
        if let name = setting?.nameOverride, namesAMedicine(name) { return false }
        if let category = category(of: setting), category == .medication || category == .cycle { return false }
        guard let def = JournalBehaviourCatalog.behaviour(id) else {
            // An own entry without a category is not known to be something one does.
            if setting?.custom == true, category(of: setting) == nil { return false }
            return !namesAMedicine(feature)
        }
        if def.isFeeling { return false }
        return def.category != .medication && def.category != .cycle
    }

    /// The category the wearer gave an entry, if any.
    static func category(of setting: JournalBehaviourSetting?) -> JournalBehaviourCategory? {
        setting?.category.flatMap(JournalBehaviourCategory.init(rawValue:))
    }

    /// The wearer's entries and overrides by id, for `isSuggestable` and `PatternSuggestions.isSteerable`.
    public static func behaviourSettings(_ store: WhoopStore) async -> [String: JournalBehaviourSetting] {
        Dictionary(((try? await store.journalBehaviourSettings()) ?? []).map { ($0.id, $0) },
                   uniquingKeysWith: { first, _ in first })
    }

    /// Word stems that mark an unsorted wording as a medicine in the app's languages, so "took ibuprofen" stays a
    /// factor and is never offered as something to try. A safety net for wordings outside the catalog, not a
    /// classification: a miss only means the wearer can still answer "not for me".
    static let medicineStems = [
        "medic", "medik", "medy", "médic", "farmac", "pharma", "pill", "pille", "pilul", "tablet", "comprim",
        "capsul", "kapsel", "kapsuł", "dose", "dosis", "insulin", "antibio", "ibuprofen", "paracetamol", "aspirin",
        "melatonin", "elvanse", "ritalin", "лекарств", "таблет", "препарат", "药", "藥", "錠", "片剂",
    ]

    static func namesAMedicine(_ wording: String) -> Bool {
        let text = wording.lowercased()
        return medicineStems.contains { text.contains($0) }
    }

    // MARK: - The owner's answer

    /// What the owner said to a find: knew it already, or new to them (the plan's "Did you know that already?").
    public enum Reaction: Int, Sendable { case knew = 1, new = 2 }

    static func reactionCursor(_ id: String) -> String { "hidden.reaction." + id }

    /// The finds the wearer has not disowned. "Not true" or "Forget" on a find's line on the learned page
    /// (`LearnedAboutYou`, forge rounds 2026-12-17 item 4) takes it out of the pattern cards and out of the
    /// suggestions built on finds; before, the mark only hid that one line. A running experiment keeps being judged.
    public static func trusted(store: WhoopStore) async throws -> [HiddenPatternRow] {
        let rows = try await store.hiddenPatterns()
        let disowned = disownedIds(await LearnedAboutYou.marks(store: store))
        return disowned.isEmpty ? rows : rows.filter { !disowned.contains($0.id) }
    }

    /// The finds a learned mark disowns.
    static func disownedIds(_ marks: [String: LearnedAboutYou.Mark]) -> Set<String> {
        Set(marks.keys.compactMap { LearnedAboutYou.patternReaction(fromId: $0)?.0 })
    }

    /// The owner's answers to `ids`, by id; a find without one is absent.
    public static func reactions(store: WhoopStore, ids: [String]) async -> [String: Reaction] {
        var out: [String: Reaction] = [:]
        for id in ids {
            if let raw = try? await store.cursor(reactionCursor(id)), let reaction = Reaction(rawValue: raw) {
                out[id] = reaction
            }
        }
        return out
    }

    public static func setReaction(_ reaction: Reaction, id: String, store: WhoopStore) async {
        try? await store.setCursor(reactionCursor(id), reaction.rawValue)
    }

    // MARK: - Input

    /// The first day of the search's history: the earliest day with a daily row or a journal answer, nil when there is
    /// none up to `last`.
    static func historyStart(_ days: [String], through last: String) -> String? {
        guard let first = days.min(), first <= last else { return nil }
        return first
    }

    /// How many days of history the search would read now (`input`'s range, the same start and end), for the line
    /// that says how long until the first search (`HiddenPatterns.daysUntilFirstSearch`).
    public static func historyDays(reader: StoreReader, now: Date = Date()) async -> Int {
        let today = StoreReader.localDayKey(now)
        let from = "2000-01-01"
        let daily = StoreReader.mergeDaily(imported: await reader.unionDailyMetrics(from: from, to: today),
                                           computed: await reader.unionComputedDailyMetrics(from: from, to: today))
        let entries = JournalAnswers.entries(await JournalObservations.read(reader: reader, from: from, to: today))
        guard let first = historyStart(daily.map(\.day) + entries.map(\.day), through: today),
              let gap = ConversationLedger.dayGap(from: first, to: today) else { return 0 }
        return gap + 1
    }

    /// The search's input from the merged daily rows, the journal's yes/no rows, the night onsets (keyed by the
    /// evening's day) and the resolved outcome series. Pure, so the feature library is tested without a store.
    public static func makeInput(dailyRows: [DailyMetric], entries: [JournalEntry], onsets: [String: Int],
                                 resolved: [String: [String: Double]], through last: String,
                                 calendar: Calendar = .current) -> HiddenPatterns.Input {
        var input = HiddenPatterns.Input()
        let byDay = Dictionary(dailyRows.map { ($0.day, $0) }, uniquingKeysWith: { _, b in b })
        guard let first = historyStart(dailyRows.map(\.day) + entries.map(\.day), through: last) else { return input }
        var days: [String] = []
        var day = first
        while day <= last { days.append(day); day = WeeklyDigestEngine.addDays(day, 1) }
        input.days = days

        // Outcomes.
        input.outcomes = resolved.filter { !$0.value.isEmpty }
        var sleep: [String: Double] = [:], deep: [String: Double] = [:]
        for row in dailyRows {
            if let total = row.totalSleepMin, total > 0 {
                sleep[row.day] = total
                if let d = row.deepMin { deep[row.day] = d / total * 100 }
            }
        }
        if !sleep.isEmpty { input.outcomes["sleep_minutes"] = sleep }
        if !deep.isEmpty { input.outcomes["deep_share"] = deep }

        // Journal answers.
        for entry in entries { input.features[entry.question, default: [:]][entry.day] = entry.answeredYes }

        // Derived features, each against the wearer's own usual before the day.
        let strain = days.map { byDay[$0]?.strain }
        let exercise = days.map { byDay[$0]?.exerciseCount }
        let steps = days.map { byDay[$0]?.steps.map(Double.init) }
        let nights = days.map { sleep[$0] }
        let bedtime = days.map { onsets[$0].map { clockMinutes($0, calendar: calendar) } }
        var shortNights = Set<String>(), spikes = Set<String>(), freeEvenings = Set<String>()
        for (i, day) in days.enumerated() {
            func set(_ name: String, _ value: Bool?) { if let value { input.features[name, default: [:]][day] = value } }
            if let b = bedtime[i], let usual = median(window(bedtime, before: i, length: 28), minimum: 10) {
                set(lateBedtime, b > usual + 45)
                set(earlyBedtime, b < usual - 45)
            }
            if let s = strain[i], let cut = quantile(window(strain, before: i, length: 60), 0.75, minimum: 20) {
                set(hardDay, s >= cut)
            }
            if let e = exercise[i] {
                set(restDay, e == 0)
                if i >= 2, let a = exercise[i - 1], let b = exercise[i - 2] { set(trainingStreak, e > 0 && a > 0 && b > 0) }
            }
            let acute = window(strain, before: i + 1, length: 7), chronic = window(strain, before: i + 1, length: 28)
            if strain[i] != nil, acute.count >= 5, chronic.count >= 20 {
                let a = acute.reduce(0, +) / Double(acute.count), c = chronic.reduce(0, +) / Double(chronic.count)
                if c > 0 {
                    set(loadSpike, a / c >= 1.3)
                    if a / c >= 1.3 { spikes.insert(day) }
                }
            }
            if let s = steps[i], s > 0, let usual = median(window(steps, before: i, length: 28), minimum: 14), usual > 0 {
                set(lowSteps, s < 0.6 * usual)
                set(highSteps, s > 1.4 * usual)
            }
            if let n = nights[i], let usual = median(window(nights, before: i, length: 28), minimum: 14) {
                set(shortNight, n < usual - 60)
                if n < usual - 60 { shortNights.insert(day) }
            }
            let weekday = weekdayNumber(day, calendar: calendar)
            let free = weekday == 6 || weekday == 7 // Friday or Saturday evening
            if free { freeEvenings.insert(day) }
            input.group[day] = free ? 1 : 0
        }
        input.conditions = [freeEvening: freeEvenings, shortNight: shortNights, loadSpike: spikes]

        // The morning each day started from.
        input.contextDimensions = [.init("charge"), .init("hrv"), .init("rhr"), .init("sleep"),
                                   .init("effort before", weight: 0.5)]
        for (i, day) in days.enumerated() {
            let values: [Double?] = [resolved["recovery"]?[day], resolved["hrv"]?[day], resolved["rhr"]?[day],
                                     sleep[day], i > 0 ? strain[i - 1] : nil]
            if values.contains(where: { $0 != nil }) { input.context[day] = values }
        }
        input.blocked = blocked

        // Sick, travel, jet lag and vaccination days leave the search as they leave the journal's effects: as factor
        // days, as controls and as outcome days. Rest days and low steps cluster on being ill, which matching on the
        // morning does not undo (review B6).
        let excluded = JournalEffectsPass.excludedDays(input.features)
        if !excluded.isEmpty {
            for key in input.features.keys { for day in excluded { input.features[key]?[day] = nil } }
            for key in input.outcomes.keys { for day in excluded { input.outcomes[key]?[day] = nil } }
        }
        return input
    }

    /// Minutes after the evening's midnight before; an onset before noon counts as after midnight (+24 h).
    static func clockMinutes(_ ts: Int, calendar: Calendar) -> Double {
        let parts = calendar.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: TimeInterval(ts)))
        let minutes = Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
        return (parts.hour ?? 0) < 12 ? minutes + 24 * 60 : minutes
    }

    /// 1 Sunday ... 7 Saturday.
    static func weekdayNumber(_ day: String, calendar: Calendar) -> Int? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: day).map { calendar.component(.weekday, from: $0) }
    }

    static func window(_ series: [Double?], before i: Int, length: Int) -> [Double] {
        series[max(0, i - length)..<max(0, i)].compactMap { $0 }
    }

    static func median(_ values: [Double], minimum: Int) -> Double? {
        quantile(values, 0.5, minimum: minimum)
    }

    static func quantile(_ values: [Double], _ q: Double, minimum: Int) -> Double? {
        guard values.count >= minimum, !values.isEmpty else { return nil }
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * q).rounded()))]
    }
}
