import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

/// The owner's hidden pattern list for Android (memory coach plan 2026-12-12, package 5): the same stored finds
/// (`hiddenPattern`, written by `HiddenPatternsPass`) and the same words (`HiddenPatternsText`) the iPhone's memory page
/// shows, and the owner's answer to a find. Analysis migration required: no (reads what the pass stored).
enum CoreHiddenPatterns {
    static func run(_ op: String, args: [String: Any], store: WhoopStore, reader: StoreReader? = nil) async -> String? {
        switch op {
        case "coach.patterns":
            let lang = args["lang"] as? String ?? "en"
            return CoreRead.json(await words(store: store, lang: lang, reader: reader))
        case "coach.patterns.react":
            guard let id = args["id"] as? String, let raw = args["reaction"] as? String else { return #"{"ok":false}"# }
            await HiddenPatternsPass.setReaction(raw == "knew" ? .knew : .new, id: id, store: store)
            return #"{"ok":true}"#
        default:
            return nil
        }
    }

    /// Suggestions and experiments (package 8): the card, the wearer's answer, and the letters due.
    static func suggestions(_ op: String, args: [String: Any], store: WhoopStore, reader: StoreReader) async -> String? {
        let lang = args["lang"] as? String ?? "en"
        let name = await namer(store: store, lang: lang)
        switch op {
        case "coach.suggestions":
            return CoreRead.json(await PatternSuggestionsText.card(store: store, name: name))
        case "coach.suggestions.letters":
            return CoreRead.json(["letters": await PatternSuggestionsText.letters(store: store, name: name)])
        case "coach.suggestions.answer":
            guard let id = args["id"] as? String,
                  let action = (args["action"] as? String).flatMap(PatternSuggestions.Action.init(rawValue:)) else {
                return #"{"ok":false}"#
            }
            let reason = args["reason"] as? String
            guard let row = await PatternSuggestions.answer(store: store, id: id, action: action, reason: reason) else {
                return #"{"ok":false}"#
            }
            var goal = "none"
            if action == .notForMe, let reason = row.reason {
                let english = await namer(store: store, lang: "en")
                let fact = PatternSuggestionsText.memoryFact(row, reason: reason, name: english)
                await MainActor.run { _ = CoachMemory.shared.add(fact, category: .preference, source: .user,
                                                                  confirmedByUser: true) }
            }
            if action == .keep, let habit = PatternSuggestionsText.habitGoal(row) {
                let change = await CoreGoals.addPeriodGoal(store: store, metric: PeriodMetric.habitDays.rawValue,
                                                           period: PeriodGoal.Period.week.rawValue, target: habit.target,
                                                           threshold: nil, habitKey: habit.key,
                                                           habitWantsYes: habit.wantsYes)
                goal = change.ok ? "added" : (change.error ?? "failed")
            }
            return CoreRead.json(["ok": "true", "goal": goal])
        default:
            return nil
        }
    }

    private static func namer(store: WhoopStore, lang: String) async -> (String) -> String {
        let settings = Dictionary(((try? await store.journalBehaviourSettings()) ?? []).map { ($0.id, $0) },
                                  uniquingKeysWith: { _, b in b })
        return { JournalAnswers.displayName($0, languageTag: lang, settings: settings) }
    }

    static func words(store: WhoopStore, lang: String, reader: StoreReader? = nil) async -> HiddenPatternsText.Words {
        let rows = (try? await HiddenPatternsPass.trusted(store: store)) ?? []
        let reactions = await HiddenPatternsPass.reactions(store: store, ids: rows.map(\.id))
        let settings = Dictionary(((try? await store.journalBehaviourSettings()) ?? []).map { ($0.id, $0) },
                                  uniquingKeysWith: { _, b in b })
        // While nothing is found, how long until the first search can run (the search's own rule), as on the iPhone.
        var waiting: Int?
        if rows.isEmpty, let reader {
            waiting = HiddenPatterns.daysUntilFirstSearch(historyDays: await HiddenPatternsPass.historyDays(reader: reader))
        }
        return HiddenPatternsText.words(rows, reactions: reactions, daysUntilSearch: waiting) {
            JournalAnswers.displayName($0, languageTag: lang, settings: settings)
        }
    }
}
