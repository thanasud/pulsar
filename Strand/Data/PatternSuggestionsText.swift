import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

/// The words of suggestions and experiments (memory coach plan 2026-12-12, package 8), one text for both phones
/// (Android reads it through the core ops `coach.suggestions` and `coach.suggestions.letters`): the card on the coach's
/// memory page, and the two letters, one offering a suggestion and one with an experiment's result. It never says why
/// a factor works, only what came with it and what the two weeks showed.
enum PatternSuggestionsText {
    /// The owner's switch for hidden patterns; suggestions follow it while patterns are shown to the owner only.
    static let showKey = "coach.patterns.show"

    struct Item: Equatable, Encodable {
        let id: String
        /// `PatternSuggestions.State` raw value.
        let state: String
        let label: String
        /// What the pattern was.
        let finding: String
        /// What to try.
        let proposal: String
        let progress: String?
        let result: String?
        /// The wearer's reason for "not for me".
        let reason: String?
        /// The answers that apply now, `PatternSuggestions.Action` raw values in the order to show them.
        let actions: [String]
    }

    struct Words: Equatable, Encodable {
        let title: String
        let intro: String
        let empty: String
        let tryIt: String
        let notNow: String
        let notForMe: String
        let reasonPrompt: String
        let reasonPlaceholder: String
        let send: String
        let stop: String
        let keep: String
        let drop: String
        let footnote: String
        let items: [Item]
    }

    struct Letter: Equatable, Encodable {
        let kind: String
        let id: String
        let title: String
        let body: String
    }

    /// The card's words. `progress` holds a running experiment's days so far, by id.
    static func words(_ experiments: [PatternExperimentRow], patterns: [HiddenPatternRow],
                      progress: [String: (day: Int, kept: Int, known: Int)], name: (String) -> String) -> Words {
        let byId = Dictionary(patterns.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return Words(
            title: String(localized: "Suggestions and experiments"),
            intro: String(localized: "When a pattern has held up, the coach suggests trying it for two weeks. Afterwards it compares the days you kept to it with similar days before."),
            empty: String(localized: "No suggestion yet. One comes at most once a week, from a pattern the days after it confirmed."),
            tryIt: String(localized: "Try it"),
            notNow: String(localized: "Not now"),
            notForMe: String(localized: "Not for me"),
            reasonPrompt: String(localized: "Why does it not suit you? The coach will remember."),
            reasonPlaceholder: String(localized: "Optional"),
            send: String(localized: "Done"),
            stop: String(localized: "Stop the experiment"),
            keep: String(localized: "Keep as a habit"),
            drop: String(localized: "Let it go"),
            footnote: String(localized: "Up to three experiments run at once, never two on the same thing."),
            items: experiments.map { item($0, pattern: byId[$0.id], progress: progress[$0.id], name: name) })
    }

    static func item(_ e: PatternExperimentRow, pattern: HiddenPatternRow?,
                     progress: (day: Int, kept: Int, known: Int)?, name: (String) -> String) -> Item {
        let state = PatternSuggestions.State(rawValue: e.state) ?? .offered
        let label: String
        var actions: [PatternSuggestions.Action] = []
        var progressText: String?
        var result: String?
        switch state {
        case .offered:
            label = String(localized: "Suggestion")
            actions = [.tryIt, .notNow, .notForMe]
        case .notNow:
            label = String(localized: "Later")
            actions = [.tryIt, .notForMe]
        case .notForMe:
            label = String(localized: "Not for me")
        case .running:
            let day = progress?.day ?? 1
            label = String(localized: "Experiment, day \(day) of \(PatternExperiment.durationDays)")
            if let p = progress, p.known > 0 {
                progressText = String(localized: "Kept to it so far: \(p.kept) of \(p.known)")
            } else {
                progressText = String(localized: "Nothing noted yet for these days.")
            }
            actions = [.stop]
        case .finished:
            label = String(localized: "Result")
            result = resultText(e)
            actions = [.keep, .drop]
        case .kept:
            label = String(localized: "Kept as a habit")
            result = resultText(e)
        case .dropped:
            label = String(localized: "Let go")
            result = e.verdict == nil ? nil : resultText(e)
        }
        let finding = pattern.map { HiddenPatternsText.row(for: $0, reaction: nil, name: name).sentence }
            ?? HiddenPatternsText.outcomeName(e.outcome)
        return Item(id: e.id, state: e.state, label: label, finding: finding, proposal: proposal(e, name: name),
                    progress: progressText, result: result, reason: e.reason, actions: actions.map(\.rawValue))
    }

    /// What to try, in words.
    static func proposal(_ e: PatternExperimentRow, name: (String) -> String) -> String {
        switch (e.feature, e.intended) {
        case (HiddenPatternsPass.lateBedtime, false), (HiddenPatternsPass.earlyBedtime, false):
            return String(localized: "For two weeks, go to bed at your usual time.")
        case (HiddenPatternsPass.lateBedtime, true):
            return String(localized: "For two weeks, allow yourself a later bedtime now and then.")
        case (HiddenPatternsPass.earlyBedtime, true):
            return String(localized: "For two weeks, go to bed a little earlier than usual.")
        case (HiddenPatternsPass.restDay, true):
            return String(localized: "For two weeks, plan more days without a workout.")
        case (HiddenPatternsPass.restDay, false):
            return String(localized: "For two weeks, move a little on days you would otherwise rest.")
        case (HiddenPatternsPass.hardDay, false):
            return String(localized: "For two weeks, keep your training days moderate.")
        case (HiddenPatternsPass.hardDay, true):
            return String(localized: "For two weeks, plan one hard day a week.")
        case (HiddenPatternsPass.trainingStreak, false):
            return String(localized: "For two weeks, rest after two training days in a row.")
        case (HiddenPatternsPass.trainingStreak, true):
            return String(localized: "For two weeks, train on more days in a row.")
        case (HiddenPatternsPass.loadSpike, false):
            return String(localized: "For two weeks, raise your training load only gradually.")
        case (HiddenPatternsPass.loadSpike, true):
            return String(localized: "For two weeks, allow yourself one harder week.")
        case (HiddenPatternsPass.lowSteps, false), (HiddenPatternsPass.highSteps, true):
            return String(localized: "For two weeks, walk at least as much as usual.")
        case (HiddenPatternsPass.highSteps, false), (HiddenPatternsPass.lowSteps, true):
            return String(localized: "For two weeks, take it a little easier on your feet.")
        default:
            let factor = "\u{201C}" + name(e.feature) + "\u{201D}"
            return e.intended
                ? String(localized: "For two weeks, do \(factor) more often.")
                : String(localized: "For two weeks, leave out \(factor).")
        }
    }

    static func resultText(_ e: PatternExperimentRow) -> String {
        let outcome = HiddenPatternsText.outcomeName(e.outcome)
        let amount = HiddenPatternsText.amountText(e.outcome, abs(e.difference ?? 0))
        let kept = e.keptDays ?? 0, known = e.knownDays ?? 0
        let days = String(localized: "Days you kept to it: \(kept) of \(known).")
        switch PatternExperiment.Verdict(rawValue: e.verdict ?? "") {
        case .helped?:
            return String(localized: "It helped: \(outcome) was better by about \(amount) than on similar days before.") + " " + days
        case .worse?:
            return String(localized: "Rather worse: \(outcome) was worse by about \(amount) than on similar days before.") + " " + days
        case .noDifference?:
            return String(localized: "No clear difference against similar days before.") + " " + days
        case .tooFewDays?, nil:
            return String(localized: "Too few days to tell: it needs at least five kept days with a similar day before.") + " " + days
        }
    }

    /// The letters due now: an offer that waits, and a result that waits for keep or let go. The ids carry the day, so
    /// one offer or one result is one letter however often this is asked.
    static func letters(_ experiments: [PatternExperimentRow], patterns: [HiddenPatternRow],
                        name: (String) -> String) -> [Letter] {
        let byId = Dictionary(patterns.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return experiments.compactMap { e -> Letter? in
            switch PatternSuggestions.State(rawValue: e.state) {
            case .offered?:
                let finding = byId[e.id].map { HiddenPatternsText.row(for: $0, reaction: nil, name: name).sentence } ?? ""
                let body = [finding,
                            String(localized: "That has held up on the days since."),
                            proposal(e, name: name),
                            String(localized: "You decide on the coach's memory page: try it, not now, or not for me.")]
                    .filter { !$0.isEmpty }.joined(separator: "\n")
                return Letter(kind: AppMessageKind.coachSuggestion.rawValue, id: "suggestion:\(e.id):\(e.offeredDay)",
                              title: String(localized: "A suggestion from your coach"), body: body)
            case .finished?:
                let body = [proposal(e, name: name), resultText(e),
                            String(localized: "Keep it as a habit or let it go, on the coach's memory page.")]
                    .joined(separator: "\n")
                return Letter(kind: AppMessageKind.experimentResult.rawValue,
                              id: "experiment:\(e.id):\(e.endDay ?? e.offeredDay)",
                              title: String(localized: "Your two weeks are over"), body: body)
            default:
                return nil
            }
        }
    }

    /// The letter an answer settles, as the start of its id (`letters`): a suggestion's answer settles its offer, a
    /// result's answer its result, and nothing else in the inbox. Nil for an answer that settles no letter.
    static func answeredLetterPrefix(id: String, action: PatternSuggestions.Action) -> String? {
        switch action {
        case .tryIt, .notNow, .notForMe: return "suggestion:\(id):"
        case .keep, .drop: return "experiment:\(id):"
        case .stop: return nil
        }
    }

    /// What the coach remembers when the wearer says a suggestion does not suit them, in English like every fact.
    static func memoryFact(_ e: PatternExperimentRow, reason: String, name: (String) -> String) -> String {
        let action = e.intended ? "doing \(name(e.feature)) more often" : "leaving out \(name(e.feature))"
        return "A suggestion of \(action) does not suit me: \(reason)"
    }

    /// The habit goal "keep as a habit" makes: a journal entry on five days a week (or kept off them). Nil for the
    /// factors NOOP derives itself, which no journal goal counts.
    static func habitGoal(_ e: PatternExperimentRow) -> (key: String, wantsYes: Bool, target: Double)? {
        guard !e.feature.hasPrefix(HiddenPatternsPass.derivedPrefix) else { return nil }
        return (e.feature, e.intended, 5)
    }

    /// Reads and words the card for one store: the shared read both phones use. Only stored rows: the daily pass
    /// (`PatternSuggestions.run`) keeps each running experiment's kept and known days on its row, so opening the
    /// page never reads the history.
    static func card(store: WhoopStore, name: (String) -> String, now: Date = Date()) async -> Words {
        let experiments = (try? await store.patternExperiments()) ?? []
        let patterns = (try? await HiddenPatternsPass.trusted(store: store)) ?? []
        // The day the stored kept days are as of, so the day and the days kept on the card describe one moment.
        let asOf = await PatternSuggestions.progressDay(store: store) ?? StoreReader.localDayKey(now)
        var progress: [String: (day: Int, kept: Int, known: Int)] = [:]
        for e in experiments where e.state == PatternSuggestions.State.running.rawValue {
            guard let day = PatternSuggestions.day(of: e, on: asOf) else { continue }
            progress[e.id] = (day, e.keptDays ?? 0, e.knownDays ?? 0)
        }
        return words(experiments, patterns: patterns, progress: progress, name: name)
    }

    static func letters(store: WhoopStore, name: (String) -> String) async -> [Letter] {
        letters((try? await store.patternExperiments()) ?? [], patterns: (try? await store.hiddenPatterns()) ?? [],
                name: name)
    }
}
