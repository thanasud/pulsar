// i18n: data
import Foundation
import StrandAnalytics
import WhoopStore

/// Suggestions and experiments grown from hidden patterns (memory coach plan 2026-12-12, package 8).
///
/// Only a pattern the days after its find confirmed, about something the wearer can steer, becomes a suggestion, and
/// at most one a week. The wearer can try it, put it off (it may come back after four weeks) or say it does not suit
/// them (with a reason if they like; it rests for 90 days). Trying it starts a two-week experiment; up to three run at
/// once, never two on the same factor or the same outcome. When an experiment has run, the days the wearer kept to it
/// are judged against the most similar days before it (`PatternExperiment`), and the wearer keeps it as a habit or
/// lets it go.
public enum PatternSuggestions {
    public static let offerGapDays = 7
    public static let notNowDays = 28
    public static let notForMeDays = 90

    public enum State: String, Sendable, CaseIterable {
        case offered, notNow, notForMe, running, finished, kept, dropped
    }

    public enum Action: String, Sendable, CaseIterable {
        /// Start the experiment.
        case tryIt = "try"
        case notNow, notForMe
        /// Stop a running experiment early.
        case stop
        /// After the verdict.
        case keep, drop
    }

    /// Derived factors the wearer can steer; a short night or a free evening follows from other things or the calendar.
    static let steerableDerived: Set<String> = [
        HiddenPatternsPass.lateBedtime, HiddenPatternsPass.earlyBedtime, HiddenPatternsPass.restDay,
        HiddenPatternsPass.hardDay, HiddenPatternsPass.trainingStreak, HiddenPatternsPass.loadSpike,
        HiddenPatternsPass.lowSteps, HiddenPatternsPass.highSteps,
    ]

    /// Journal categories of things one does; being ill, travelling or the cycle are not suggestions.
    static let steerableCategories: Set<JournalBehaviourCategory> = [.drinks, .food, .supplements, .sleepEvening,
                                                                     .movement, .mind]

    /// Whether a factor is something to try changing (never a medication, the cycle, a feeling or what happens to one).
    public static func isSteerable(_ feature: String, settings: [String: JournalBehaviourSetting] = [:]) -> Bool {
        guard HiddenPatternsPass.isSuggestable(feature, settings: settings) else { return false }
        if feature.hasPrefix(HiddenPatternsPass.derivedPrefix) { return steerableDerived.contains(feature) }
        // The category the wearer gave it rules, then the catalogue's; an unsorted wording is something they chose to
        // note down, and "not for me" answers the odd one that is not.
        if let category = HiddenPatternsPass.category(of: settings[feature]) { return steerableCategories.contains(category) }
        guard let def = JournalBehaviourCatalog.behaviour(feature) else { return settings[feature]?.custom != true }
        return steerableCategories.contains(def.category)
    }

    /// Ways round that two weeks cannot test: "now and then" or "once a week" gives two kept days at most, short of
    /// `PatternExperiment.minimumPairs`, so the experiment could only end with too few days (review B4).
    static let untestable: Set<String> = [HiddenPatternsPass.lateBedtime + "|true", HiddenPatternsPass.hardDay + "|true",
                                          HiddenPatternsPass.loadSpike + "|true", HiddenPatternsPass.lowSteps + "|true"]

    /// Whether `feature` done (`intended` true) or left out can be tried for two weeks.
    public static func isTestable(_ feature: String, intended: Bool) -> Bool {
        !untestable.contains(feature + "|" + String(intended))
    }

    /// Whether more of the outcome is better: everything but the resting heart rate.
    public static func higherIsBetter(_ outcome: String) -> Bool { outcome != "rhr" }

    /// What to try: do the factor (true) when it came with a better outcome, else leave it out.
    public static func intended(for p: HiddenPatternRow) -> Bool {
        (p.effect > 0) == higherIsBetter(p.outcome)
    }

    // MARK: - Offering

    /// The suggestion to offer today, or nil: one a week, none while one waits for an answer, none while three
    /// experiments run, the strongest confirmed steerable pattern that clashes with no running experiment and is not
    /// resting after "not now" or "not for me".
    public static func nextOffer(patterns: [HiddenPatternRow], experiments: [PatternExperimentRow],
                                 today: String, settings: [String: JournalBehaviourSetting] = [:]) -> PatternExperimentRow? {
        if experiments.contains(where: { $0.state == State.offered.rawValue }) { return nil }
        if let last = experiments.map(\.offeredDay).max(), days(from: last, to: today) < offerGapDays { return nil }
        let running = experiments.filter { $0.state == State.running.rawValue }
        if running.count >= PatternExperiment.maximumRunning { return nil }
        // The last experiment of each factor and outcome, whatever its lag or id: the same relation found at another
        // lag is the same suggestion, never offered twice (review B3).
        let byRelation = Dictionary(experiments.map { ($0.feature + "|" + $0.outcome, $0) },
                                    uniquingKeysWith: { a, b in a.offeredDay >= b.offeredDay ? a : b })
        let candidates = patterns.filter { p in
            // A find that holds only under a condition (a free evening, after a short night) is not offered: the
            // experiment would ask for it every day and judge it on days it never applied to (review B2).
            guard p.state == HiddenPatterns.State.confirmed.rawValue, p.condition == nil, p.suggestable,
                  isSteerable(p.feature, settings: settings), isTestable(p.feature, intended: intended(for: p)),
                  !running.contains(where: { $0.feature == p.feature || $0.outcome == p.outcome }) else { return false }
            guard let earlier = byRelation[p.feature + "|" + p.outcome] else { return true }
            let since = days(from: earlier.decidedDay ?? earlier.offeredDay, to: today)
            switch State(rawValue: earlier.state) {
            case .notNow?: return since >= notNowDays
            case .notForMe?: return since >= notForMeDays
            default: return false
            }
        }
        guard let best = candidates.min(by: { (-abs($0.standardized), $0.p, $0.id) < (-abs($1.standardized), $1.p, $1.id) })
        else { return nil }
        return PatternExperimentRow(id: best.id, feature: best.feature, outcome: best.outcome, lag: best.lag,
                                    condition: best.condition, intended: intended(for: best),
                                    state: State.offered.rawValue, offeredDay: today)
    }

    // MARK: - Answering

    /// The row after the wearer's `action`, or nil when the action does not apply to its state (trying a fourth
    /// experiment, keeping one that has not been judged).
    public static func applying(_ action: Action, to row: PatternExperimentRow, others: [PatternExperimentRow],
                                reason: String? = nil, today: String) -> PatternExperimentRow? {
        var r = row
        let state = State(rawValue: row.state)
        switch action {
        case .tryIt:
            guard state == .offered || state == .notNow else { return nil }
            let running = others.filter { $0.id != row.id && $0.state == State.running.rawValue }
            guard running.count < PatternExperiment.maximumRunning,
                  !running.contains(where: { $0.feature == row.feature || $0.outcome == row.outcome }) else { return nil }
            r.state = State.running.rawValue
            r.startDay = today
            r.endDay = addDays(today, PatternExperiment.durationDays - 1)
        case .notNow:
            guard state == .offered else { return nil }
            r.state = State.notNow.rawValue
        case .notForMe:
            guard state == .offered || state == .notNow else { return nil }
            r.state = State.notForMe.rawValue
            let trimmed = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
            r.reason = (trimmed?.isEmpty ?? true) ? nil : trimmed
        case .stop:
            guard state == .running else { return nil }
            r.state = State.dropped.rawValue
        case .keep, .drop:
            guard state == .finished else { return nil }
            r.state = (action == .keep ? State.kept : State.dropped).rawValue
        }
        r.decidedDay = today
        return r
    }

    /// The running experiments whose outcome days have all passed, judged on `input`.
    public static func judging(_ experiments: [PatternExperimentRow], input: HiddenPatterns.Input,
                               today: String, foundDays: [String: String] = [:]) -> [PatternExperimentRow] {
        experiments.compactMap { e -> PatternExperimentRow? in
            guard e.state == State.running.rawValue, let start = e.startDay, let end = e.endDay,
                  addDays(end, e.lag) < today else { return nil }
            let result = PatternExperiment.evaluate(input: input, feature: e.feature, outcome: e.outcome, lag: e.lag,
                                                    intended: e.intended, start: start, end: end,
                                                    higherIsBetter: higherIsBetter(e.outcome),
                                                    foundDay: foundDays[e.id])
            var r = e
            r.state = State.finished.rawValue
            r.verdict = result.verdict.rawValue
            r.difference = result.difference
            r.keptDays = result.keptDays
            r.knownDays = result.knownDays
            return r
        }
    }

    /// Running experiments' progress: kept and known days so far.
    public static func progress(_ e: PatternExperimentRow, input: HiddenPatterns.Input, today: String)
        -> (day: Int, kept: Int, known: Int)? {
        guard e.state == State.running.rawValue, let start = e.startDay, let end = e.endDay else { return nil }
        let a = PatternExperiment.adherence(input: input, feature: e.feature, intended: e.intended, start: start,
                                            end: min(end, today))
        return (day(of: e, on: today) ?? 1, a.kept, a.known)
    }

    /// Which day of its two weeks a running experiment is on `day`: the one rule the card and the stored progress share.
    public static func day(of e: PatternExperimentRow, on day: String) -> Int? {
        guard let start = e.startDay else { return nil }
        return max(1, min(PatternExperiment.durationDays, days(from: start, to: day) + 1))
    }

    /// The day (counted from 1970-01-01) the running experiments' kept and known days were last stored for.
    public static let progressCursor = "patterns.progress.day"

    /// The day key the stored progress is as of, or nil before the first pass stored any.
    public static func progressDay(store: WhoopStore) async -> String? {
        guard let n = try? await store.cursor(progressCursor) else { return nil }
        return addDays("1970-01-01", n)
    }

    // MARK: - Running

    /// Judges what has run and offers what is due; part of the daily analysis pass. Returns whether anything changed.
    @discardableResult
    public static func run(reader: StoreReader, now: Date = Date()) async -> Bool {
        let store = reader.store
        let today = StoreReader.localDayKey(now)
        guard let patterns = try? await store.hiddenPatterns(),
              var experiments = try? await store.patternExperiments() else { return false }
        var changed: [PatternExperimentRow] = []
        let due = experiments.contains { e in
            e.state == State.running.rawValue && e.endDay.map { addDays($0, e.lag) < today } == true
        }
        let running = experiments.filter { $0.state == State.running.rawValue }
        let dayNumber = days(from: "1970-01-01", to: today)
        // Once a day, never on every analysis pass (each sync runs one) and never when a page opens: the judged
        // verdicts, and for the experiments still running the days kept so far, stored on their rows for the card.
        let progressStored = try? await store.cursor(progressCursor)
        if !running.isEmpty, due || progressStored != dayNumber {
            let input = await HiddenPatternsPass.input(reader: reader, now: now)
            let foundDays = Dictionary(patterns.map { ($0.id, $0.foundDay) }, uniquingKeysWith: { first, _ in first })
            if due { changed += judging(experiments, input: input, today: today, foundDays: foundDays) }
            for e in running where !changed.contains(where: { $0.id == e.id }) {
                guard let p = progress(e, input: input, today: today),
                      p.kept != e.keptDays || p.known != e.knownDays else { continue }
                var r = e
                r.keptDays = p.kept
                r.knownDays = p.known
                changed.append(r)
            }
            try? await store.setCursor(progressCursor, dayNumber)
        }
        for c in changed { experiments.removeAll { $0.id == c.id }; experiments.append(c) }
        // A find the wearer called not true on the learned page is offered no more (forge rounds 2026-12-17).
        let disowned = HiddenPatternsPass.disownedIds(await LearnedAboutYou.marks(store: store))
        if let offer = nextOffer(patterns: patterns.filter { !disowned.contains($0.id) }, experiments: experiments,
                                 today: today,
                                 settings: await HiddenPatternsPass.behaviourSettings(store)) {
            changed.append(offer)
        }
        for row in changed { try? await store.upsertPatternExperiment(row) }
        return !changed.isEmpty
    }

    /// Applies the wearer's answer to the stored row. Returns the row as stored, or nil when nothing changed.
    @discardableResult
    public static func answer(store: WhoopStore, id: String, action: Action, reason: String? = nil,
                              now: Date = Date()) async -> PatternExperimentRow? {
        guard let all = try? await store.patternExperiments(), let row = all.first(where: { $0.id == id }),
              let next = applying(action, to: row, others: all, reason: reason, today: StoreReader.localDayKey(now))
        else { return nil }
        do {
            try await store.upsertPatternExperiment(next)
            return next
        } catch {
            return nil
        }
    }

    // MARK: - Days

    public static func days(from a: String, to b: String) -> Int {
        guard let x = date(a), let y = date(b) else { return 0 }
        return Int((y.timeIntervalSince(x) / 86_400).rounded())
    }

    static func addDays(_ day: String, _ n: Int) -> String {
        guard let d = date(day) else { return day }
        let c = utc.dateComponents([.year, .month, .day], from: d.addingTimeInterval(Double(n) * 86_400))
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private static func date(_ key: String) -> Date? {
        let p = DayKeyNumbers.of(key)
        guard p.count == 3 else { return nil }
        return utc.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }
}
