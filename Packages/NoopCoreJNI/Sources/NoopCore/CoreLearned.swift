import Foundation
import StrandCore
import WhoopStore

/// "What Forge learned about you" for Android (plan "lebendig", step 3): the same lines the iPhone lists
/// (`LearnedAboutYou` in the core, worded by the shared `LearnedAboutYouText`), and the wearer's "Not true" and
/// "Forget". Texts arrive in the wearer's language through `CoreLocalization`. Analysis migration required: no.
///
/// - `learned.lines` `{lang}`: `{"sections":[{"source","title","lines":[{"id","source","text","note","actions"}]}]}`.
/// - `learned.mark` `{id, mark}`: `mark` is `notTrue` or `forgotten`, null or empty takes the mark back (the undo).
/// - `learned.commit` `{id?}`: after the undo window, what a mark asks of a source with no lossless undo (a coach
///   memory fact leaves the memory).
/// - `learned.whatWorks` `{lang}`: `{"lines":[{"id","name","verdict","text","note"}]}`, what works per behaviour for the
///   Forge journal's card (`JournalWhatWorksText`, Forge rounds wave 2).
///
/// - `learned.answerNote` `{place}`: what yesterday's answer fed, beside the figure (wave 3, `AnswerEchoText`).
///   `place` `trainingLoad` answers `{"note"}` for the session load, `sleepComparison` answers `{"text","note"}`, the
///   felt nights against the measured ones; both null when no answer fed the figure.
///
/// `learned.lines` takes `patternsShown`, the owner's patterns switch, which lives in Kotlin's preferences.
enum CoreLearned {
    static func run(_ op: String, args: [String: Any], reader: StoreReader) async -> String? {
        let store = reader.store
        switch op {
        case "learned.lines":
            let lang = (args["lang"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? JournalLanguage.tag
            let settings = Dictionary(((try? await store.journalBehaviourSettings()) ?? []).map { ($0.id, $0) },
                                      uniquingKeysWith: { _, b in b })
            let dismissed = args["dismissedWorkouts"] as? [String] ?? []
            let words = await LearnedAboutYouText.words(reader: reader, name: {
                JournalAnswers.displayName($0, languageTag: lang, settings: settings)
            }, dismissedDetectedSpans: dismissed, patternsShown: args["patternsShown"] as? Bool ?? false,
               languageTag: lang)
            return CoreRead.json(words)
        case "learned.whatWorks":
            let lang = (args["lang"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? JournalLanguage.tag
            return CoreRead.json(["lines": await JournalWhatWorksText.lines(store: store, languageTag: lang)])
        case "learned.mark":
            guard let id = args["id"] as? String, !id.isEmpty else { return #"{"ok":false}"# }
            let raw = args["mark"] as? String ?? ""
            let mark = LearnedAboutYou.Mark(rawValue: raw)
            guard mark != nil || raw.isEmpty else { return #"{"ok":false}"# }
            await LearnedAboutYouText.mark(id: id, mark: mark, store: store)
            return #"{"ok":true}"#
        case "learned.answerNote":
            struct Note: Encodable { var text: String?; var note: String? }
            switch args["place"] as? String {
            case AnswerEffects.Place.trainingLoad.rawValue:
                return CoreRead.json(Note(text: nil, note: await AnswerEchoText.trainingLoadNote(store: store)))
            case AnswerEffects.Place.sleepComparison.rawValue:
                let felt = await AnswerEchoText.sleepFelt(reader: reader)
                return CoreRead.json(Note(text: felt?.text, note: felt?.note))
            default:
                return CoreRead.json(Note(text: nil, note: nil))
            }
        case "learned.commit":
            await LearnedAboutYouText.commit(id: args["id"] as? String, store: store)
            return #"{"ok":true}"#
        default:
            return nil
        }
    }
}
