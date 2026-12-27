#if os(iOS)
import Foundation
import StrandCore
import StrandUtterance
import StrandWatchLink
import WhoopStore

/// Stores the wearer's watch entries through the phone's own write paths, each exactly once.
///
/// Every `WatchWrite` carries its id. `WatchWriteIntake` (StrandWatchLink) decides the order: the entry is
/// written first, its id is remembered (30 days) only when the write reached the store, and only then is it
/// acknowledged. A write that failed (no store open yet, a refused database write) is not acknowledged, so
/// the watch's outbox sends it again; a write that arrives twice after a success (a retry after a lost ack)
/// is acknowledged again but stored once.
///
/// The id is remembered after the store write returns, so a phone killed in between gets the entry again
/// with an id it never recorded. Each write below is therefore idempotent in its own store: water records
/// the id in the transaction that adds it (`addToMetricSeries(onceFor:)`), caffeine keys the intake on it,
/// a weigh-in upserts on its instant, and the journal, mood, status and sport list set a value.
///
/// The entries keep their own day and time: water lands on the day the wearer drank it, a caffeine
/// intake at the minute it was logged on the wrist, however late the phone hears about it.
@MainActor
final class WatchWriteApplier {
    typealias Outcome = WatchWriteIntake.Outcome

    static let registryKey = "noop.watch.appliedWriteRegistry"

    private let intake: WatchWriteIntake

    init(defaults: UserDefaults = .standard) {
        let registry: WatchAppliedWriteRegistry
        if let data = defaults.data(forKey: Self.registryKey),
           let decoded = try? WatchLinkCoder.decoder().decode(WatchAppliedWriteRegistry.self, from: data) {
            registry = decoded
        } else {
            registry = WatchAppliedWriteRegistry()
        }
        intake = WatchWriteIntake(registry: registry) { registry in
            if let data = try? WatchLinkCoder.encoder().encode(registry) {
                defaults.set(data, forKey: Self.registryKey)
            }
        }
    }

    /// The newest stored ids, for the bundle's `appliedWriteIds`.
    var recentIds: [UUID] { intake.recentIds }

    /// Stores one entry. A spoken sentence is never stored here: the bridge reads it and proposes writes.
    func apply(_ write: WatchWrite, repo: Repository, now: Date = Date()) async -> Outcome {
        guard write.isPlausible else { return .rejected("implausible") }
        switch write.kind {
        case .rawUtterance:
            return .rejected("unsupported")
        case .breath:
            // The phone keeps no mindful-minutes record of its own, so there is nowhere honest to store it.
            return .rejected("unsupported")
        case .activityStatus(let id) where ActivityStatus.State(rawValue: id) == nil:
            return .rejected("unsupported")
        case .hydration(let ml) where Int(ml.rounded()) <= 0:
            return .rejected("implausible")
        default:
            break
        }
        return await intake.apply(write.id, now: now) { await Self.persist(write, repo: repo) }
    }

    /// Writes one entry; true only when it is in the phone's store. The settings-backed kinds (caffeine,
    /// the day's status, the sport list) are kept in the app's defaults, which do not refuse a write.
    private static func persist(_ write: WatchWrite, repo: Repository) async -> Bool {
        switch write.kind {
        case .hydration(let ml):
            // The day a drink counts to is the phone's 04:00 day of the moment it was logged (`HydrationRead.day`),
            // as for a drink logged on the phone: the watch's calendar day would put a sip at 01:00 on a day the
            // phone does not show yet.
            return await repo.storeHydration(amountMl: Int(ml.rounded()), day: HydrationRead.day(of: write.loggedAt),
                                             at: write.loggedAt, entryId: write.id)
        case .caffeine(_, let mg):
            CaffeineLogStore.shared.log(at: write.loggedAt, mg: mg, id: write.id)
            return true
        case .journal(let question, let yes, let value):
            return await journal(id: question, yes: yes, value: value, day: write.day, repo: repo)
        case .mood(let value):
            return await repo.saveMood(day: write.day, value: value)
        case .activityStatus(let id):
            guard let state = ActivityStatus.State(rawValue: id) else { return false }
            ActivityStatusStore.save(status(state, at: write.loggedAt))
            return true
        case .weight(let kg):
            // Idempotent by the store's natural key (device, instant to the second, source): a resend
            // carries the same `loggedAt`, so it updates the first row instead of adding one.
            return await repo.logWeight(kg: kg, at: write.loggedAt, note: nil, source: .manual) != nil
        case .sportList(let ids):
            // The newer edit wins; a stale one is still acknowledged, so the watch stops resending it,
            // and the next bundle carries the list that won.
            WatchWorkoutPrefs.setSportIds(ids, at: write.loggedAt)
            return true
        case .breath, .rawUtterance:
            // Refused before the store is reached (`apply`).
            return false
        }
    }

    /// One tap on the wrist says what today is, like Today's "Unwell" chip (`ActivityStatus.settingSick`):
    /// an exception status lasts until the end of that day and is extended on the phone if it runs longer.
    static func status(_ state: ActivityStatus.State, at date: Date) -> ActivityStatus {
        guard state != .active else { return ActivityStatus(state: .active, validUntil: nil, setAt: date) }
        return ActivityStatus(state: state, validUntil: ActivityStatus.Duration.today.validUntil(from: date),
                              setAt: date)
    }
}

/// Reads a spoken sentence from the watch into proposed writes: first with the offline reader both apps
/// share (`UtteranceParser`), then, only when the wearer has the coach on and connected, by asking the
/// coach for strict JSON. Nothing is stored from here; the wearer confirms each proposal on the watch,
/// which then sends ordinary writes.
@MainActor
enum WatchUtteranceReader {
    /// The names the reader may map a sentence onto.
    struct Vocabulary {
        var journal: [(id: String, display: String)]
        var weightUnit: String

        var context: UtteranceContext {
            UtteranceContext(
                drinks: [],
                journalQuestions: journal.map { q in
                    UtteranceContext.Named(id: q.id, names: Array(Set([q.id.lowercased(), q.display.lowercased()])))
                },
                statuses: ActivityStatus.State.allCases.map { state in
                    UtteranceContext.Named(id: state.rawValue,
                                           names: [state.rawValue.lowercased(), state.displayName.lowercased()])
                },
                weightUnit: weightUnit, inWorkout: false)
        }
    }

    static func proposals(for write: WatchWrite, text: String, locale: String, vocabulary: Vocabulary,
                          coach: AICoachEngine?) async -> [WatchWrite] {
        let reading = UtteranceParser.parse(text, locale: locale, context: vocabulary.context)
        var kinds = reading.isUsable ? reading.intents.compactMap(kind(for:)) : []
        if kinds.isEmpty, let coach, CoachFeaturePrefs.isEnabled, coach.isConfigured,
           let reply = await coach.cheapComplete(system: system, user: prompt(text: text, locale: locale,
                                                                             vocabulary: vocabulary)) {
            kinds = parse(reply: reply, vocabulary: vocabulary)
        }
        return kinds.prefix(5)
            .map { WatchWrite(day: write.day, loggedAt: write.loggedAt, kind: $0, source: "voice") }
            .filter(\.isPlausible)
    }

    /// The offline reader's intents as writes. Set and rest counts belong to a running session on the
    /// watch, not to the phone's log, so they are not proposed here.
    static func kind(for intent: UtteranceIntent) -> WatchWrite.Kind? {
        switch intent {
        case .hydration(let ml): return .hydration(ml: ml)
        case .caffeine(let drinkId, let mg, let count): return .caffeine(drinkId: drinkId, mg: mg * Double(max(1, count)))
        case .mood(let value): return .mood(value: value)
        case .journal(let questionId, let yes): return .journal(questionId: questionId, yes: yes, value: nil)
        case .activityStatus(let id): return .activityStatus(id: id)
        case .weight(let kg): return .weight(kg: kg)
        case .strengthSets, .rest: return nil
        }
    }

    // MARK: - Coach fallback

    static let system = """
    You turn one short spoken log entry into JSON. Answer with ONE JSON object and nothing else:
    {"intents":[...]} where each intent is one of
    {"type":"hydration","ml":<number>}
    {"type":"caffeine","mg":<number>}
    {"type":"mood","value":<1-5>}
    {"type":"journal","question":"<one of the listed questions, verbatim>","yes":<true|false>}
    {"type":"journal","question":"<one of the listed questions, verbatim>","value":<number>}
    {"type":"status","id":"<one of the listed status ids>"}
    {"type":"weight","kg":<number>}
    Convert units yourself (a glass of water is 250 ml, an espresso 64 mg, a coffee 95 mg, pounds to kg).
    Only include what the sentence clearly says. If nothing fits, answer {"intents":[]}.
    """

    static func prompt(text: String, locale: String, vocabulary: Vocabulary) -> String {
        let questions = vocabulary.journal.map { "- \($0.id)" }.joined(separator: "\n")
        let statuses = ActivityStatus.State.allCases.map(\.rawValue).joined(separator: ", ")
        return """
        Language: \(locale)
        Bare weights are in: \(vocabulary.weightUnit)
        Journal questions:
        \(questions.isEmpty ? "(none)" : questions)
        Status ids: \(statuses)
        Sentence: \(text)
        """
    }

    /// Reads the coach's reply defensively: the first JSON object in it, known types only, journal
    /// questions and statuses only from the lists the coach was given.
    static func parse(reply: String, vocabulary: Vocabulary) -> [WatchWrite.Kind] {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let data = String(reply[start...end]).data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let intents = object["intents"] as? [[String: Any]] else { return [] }
        let statusIds = Set(ActivityStatus.State.allCases.map(\.rawValue))
        var out: [WatchWrite.Kind] = []
        for intent in intents.prefix(5) {
            guard let type = intent["type"] as? String else { continue }
            func number(_ key: String) -> Double? {
                // A JSON true/false also arrives as an NSNumber; it is not a number here.
                guard let n = intent[key] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
                let value = n.doubleValue
                return value.isFinite ? value : nil
            }
            switch type {
            case "hydration":
                if let ml = number("ml") { out.append(.hydration(ml: ml)) }
            case "caffeine":
                if let mg = number("mg") { out.append(.caffeine(drinkId: nil, mg: mg)) }
            case "mood":
                if let v = number("value") { out.append(.mood(value: Int(v.rounded()))) }
            case "journal":
                guard let asked = intent["question"] as? String,
                      let match = vocabulary.journal.first(where: {
                          $0.id.caseInsensitiveCompare(asked) == .orderedSame
                              || $0.display.caseInsensitiveCompare(asked) == .orderedSame
                      }) else { continue }
                if let value = number("value") {
                    out.append(.journal(questionId: match.id, yes: nil, value: value))
                } else if let yes = intent["yes"] as? Bool {
                    out.append(.journal(questionId: match.id, yes: yes, value: nil))
                }
            case "status":
                if let id = intent["id"] as? String, statusIds.contains(id) { out.append(.activityStatus(id: id)) }
            case "weight":
                if let kg = number("kg") { out.append(.weight(kg: kg)) }
            default:
                continue
            }
        }
        return out
    }
}

extension WatchWriteApplier {
    /// A journal answer from the watch. Its id is the behaviour id the bundle listed (`JournalBook.dayPage`), written
    /// through the journal book with the behaviour's own unit; an id the book does not know (a watch build from before
    /// the journal book, which sent the question text) is answered by name, as `saveJournalAnswer` and
    /// `saveJournalNumeric` do. True only when the answer reached the store.
    static func journal(id: String, yes: Bool?, value: Double?, day: String, repo: Repository) async -> Bool {
        guard let store = await repo.storeHandle() else { return false }
        let page = await JournalBook.dayPage(reader: repo.storeReader(store), day: day, today: day,
                                             languageTag: JournalLanguage.tag)
        do {
            if let entry = page.entries.first(where: { $0.id == id }) {
                try await JournalBook.answer(store: store, day: day, id: id, answer: value != nil || (yes ?? false),
                                             amount: value, unit: value != nil ? entry.unit : nil, origin: .new)
            } else if let value {
                try await JournalBook.answer(store: store, day: day, named: id, answer: true, amount: value)
            } else {
                try await JournalBook.answer(store: store, day: day, named: id, answer: yes ?? false)
            }
        } catch {
            return false
        }
        repo.journalWritten(day: day)
        return true
    }
}
#endif
