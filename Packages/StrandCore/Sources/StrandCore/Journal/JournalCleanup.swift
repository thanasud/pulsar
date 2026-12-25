import Foundation
import WhoopStore

// JournalCleanup.swift — the coach's two journal jobs (journal plan 2026-12-07, section F), in the core so both apps
// send the same instructions and accept only what the same checks let through:
//
// - Tidy-up: imported wordings the table does not know are matched to a catalogue entry (with a feeling's end),
//   proposed as an own entry, grouped with another unknown wording, or left out.
// - Assistant: one sentence ("I take 2 g of glycine before bed") becomes the fields of an own entry.
//
// Each platform makes the one model call itself (the stronger model: a wrong match folds years of answers into the
// wrong entry). Everything else here is pure, so the prompt and the checks are pinned by tests without a network.
// Nothing is applied without the wearer's confirmation, and only wordings leave the device: no answers, no dates.
//
// Analysis migration required: no. A confirmed decision is a stored input; the effects read it on their next run.

public enum JournalCleanup {

    // MARK: - Tidy-up

    /// One proposal for one unknown wording.
    public struct Suggestion: Codable, Equatable, Sendable {
        /// `map` (onto `behaviourId`, a feeling with its `qualifier`), `new` (`own`), or `skip`.
        public var action: String
        public var wording: String
        public var behaviourId: String?
        public var qualifier: String?
        public var own: JournalBook.OwnEntry?
        /// Set when the model grouped this wording with another one; the proposal is that wording's.
        public var sameAs: String?

        public init(action: String, wording: String, behaviourId: String? = nil, qualifier: String? = nil,
                    own: JournalBook.OwnEntry? = nil, sameAs: String? = nil) {
            self.action = action
            self.wording = wording
            self.behaviourId = behaviourId
            self.qualifier = qualifier
            self.own = own
            self.sameAs = sameAs
        }
    }

    /// The instruction for the tidy-up. A line format rather than JSON: models keep a keyword line shape more
    /// reliably than they keep JSON valid.
    public static let system = """
    You sort the questions of one person's habit journal onto a fixed catalogue. The person imported them from \
    another app; they may be in any language and are worded as questions. You get the catalogue (id, English \
    name, category, what it records) and a numbered list of questions the catalogue table did not recognise.

    For every numbered question write exactly one line, and nothing else:
    MAP <number> <catalogue id> [low|high]
    NEW <number> <category> <captures> <unit> | <name in the app language> | <name in English>
    SAME <number> <other number>
    SKIP <number>

    Rules:
    - MAP when the question asks the same thing as a catalogue entry, in any language or wording.
    - The three feelings (mood, tension, energy) are scales. A yes/no question about a feeling maps to its end: \
    "felt down" is MAP mood low, "stressed", "anxious", "irritable" or "nervous" is MAP tension high, "full of \
    energy" or "felt rested" is MAP energy high. Never write low or high for anything else.
    - "Late" is part of the entry, not a new one: late caffeine is caffeine_late, eating late is late_meal.
    - Different supplements, nutrients, substances or activities are different entries: magnesium is not zinc, \
    fat is not carbohydrates, meat is not caffeine, reading in bed is not screen time in bed. A shared sentence \
    frame ("Did you take ...?", "Hast du ... eingenommen?") is never a reason to match.
    - Medication only matches medication with the same active ingredient.
    - NEW only when nothing in the catalogue fits. <category> is one of the catalogue categories. <captures> is \
    a comma list of amount, time, duration, scale, or - for a plain yes/no. <unit> is one of mg, g, ug, iu, ml, \
    drinks, minutes, or - when nothing is measured. Names are short, without a question mark.
    - SAME when two numbered questions are one habit and nothing in the catalogue fits; the first follows the second.
    - SKIP when the question is not a habit or circumstance worth keeping.
    Never invent an id or a number, never write prose.
    """

    /// The user message: the catalogue, then the numbered wordings.
    public static func prompt(wordings: [String], languageTag: String) -> String {
        var lines = ["App language: \(languageTag)", "", "Catalogue (id | English name | category | records):"]
        for def in JournalBehaviourCatalog.all {
            let name = JournalBehaviourNames.name(def.id, languageTag: "en") ?? def.id
            lines.append("\(def.id) | \(name) | \(def.category.rawValue) | \(records(def))")
        }
        lines.append("")
        lines.append("Categories: " + JournalBehaviourCategory.allCases.map(\.rawValue).joined(separator: ", "))
        lines.append("")
        lines.append("Questions:")
        lines += wordings.enumerated().map { "\($0.offset + 1). \($0.element)" }
        return lines.joined(separator: "\n")
    }

    static func records(_ def: JournalBehaviourDef) -> String {
        if def.isFeeling { return "scale 1 to 5 (yes/no questions map to low or high)" }
        var parts = ["yes/no"]
        if def.captures.contains(.amount) { parts.append("amount" + (def.unit.map { " in \($0.rawValue)" } ?? "")) }
        if def.captures.contains(.time) { parts.append("time") }
        if def.captures.contains(.duration) { parts.append("duration") }
        return parts.joined(separator: ", ")
    }

    /// The proposals of one reply, one per wording at most, in list order. Lines that fail a check are dropped;
    /// nil when the reply had text but not one usable line (the caller says the answer could not be used).
    /// An empty reply is an empty list.
    public static func parse(_ raw: String, wordings: [String], languageTag: String) -> [Suggestion]? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var byIndex: [Int: Suggestion] = [:]
        var same: [Int: Int] = [:]
        func index(_ token: Substring?) -> Int? {
            guard let token, let n = Int(token.trimmingCharacters(in: CharacterSet(charactersIn: ".:"))),
                  wordings.indices.contains(n - 1) else { return nil }
            return n - 1
        }
        for line in trimmed.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            let head = text.split(separator: "|", maxSplits: 1).first.map(String.init) ?? text
            let words = head.split(separator: " ", omittingEmptySubsequences: true)
            guard let verb = words.first?.uppercased(), let i = index(words.dropFirst().first),
                  byIndex[i] == nil, same[i] == nil else { continue }
            let wording = wordings[i]
            switch verb {
            case "MAP":
                guard words.count >= 3, let def = JournalBehaviourCatalog.behaviour(String(words[2])) else { continue }
                let qualifier = words.count >= 4 ? JournalQualifier(rawValue: words[3].lowercased()) : nil
                guard def.isFeeling == (qualifier != nil) else { continue }
                byIndex[i] = Suggestion(action: "map", wording: wording, behaviourId: def.id, qualifier: qualifier?.rawValue)
            case "NEW":
                guard let own = ownEntry(text, words: words, languageTag: languageTag) else { continue }
                byIndex[i] = Suggestion(action: "new", wording: wording, own: own)
            case "SAME":
                guard words.count >= 3, let j = index(words[2]), j != i else { continue }
                same[i] = j
            case "SKIP":
                byIndex[i] = Suggestion(action: "skip", wording: wording)
            default:
                continue
            }
        }
        // A grouped wording takes its partner's proposal, one step deep (no chains, no cycles).
        for (i, j) in same {
            guard var target = byIndex[j], target.sameAs == nil else { continue }
            target.wording = wordings[i]
            target.sameAs = wordings[j]
            byIndex[i] = target
        }
        guard !byIndex.isEmpty else { return nil }
        return byIndex.keys.sorted().compactMap { byIndex[$0] }
    }

    /// The own entry a NEW line describes, or nil when a field fails its check.
    static func ownEntry(_ line: String, words: [Substring], languageTag: String) -> JournalBook.OwnEntry? {
        let parts = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard words.count >= 5, parts.count >= 2,
              let category = JournalBehaviourCategory(rawValue: String(words[2])) else { return nil }
        guard let captures = captures(String(words[3])) else { return nil }
        let unit = unit(String(words[4]), captures: captures)
        let localName = parts[1]
        let englishName = parts.count >= 3 ? parts[2] : localName
        let name = (languageTag.hasPrefix("en") ? englishName : localName).trimmingCharacters(in: CharacterSet(charactersIn: "?"))
        guard !name.isEmpty, name.count <= 60 else { return nil }
        return JournalBook.OwnEntry(name: name, category: category.rawValue, captures: captures, unit: unit,
                                    section: JournalSection.daily.rawValue,
                                    askWhen: category == .sleepEvening ? JournalAskWhen.evening.rawValue
                                        : JournalAskWhen.anyTime.rawValue)
    }

    static let allowedCaptures = ["amount", "time", "duration", "scale"]

    static func captures(_ token: String) -> [String]? {
        if token == "-" { return [] }
        let list = token.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard list.allSatisfy(allowedCaptures.contains) else { return nil }
        return allowedCaptures.filter(list.contains)
    }

    static func unit(_ token: String, captures: [String]) -> String? {
        guard captures.contains("amount"), token != "-" else { return nil }
        let raw = token.lowercased() == "µg" ? "ug" : token.lowercased()
        return JournalUnit(rawValue: raw)?.rawValue
    }

    /// Applies the confirmed proposals: a match and a skip become decisions, a new entry is created first and the
    /// wording decided onto it. Returns how many wordings were decided.
    @discardableResult
    public static func apply(store: WhoopStore, suggestions: [Suggestion], languageTag: String,
                             now: Date = Date()) async throws -> Int {
        var created: [String: String] = [:]   // own entry name → id, so a SAME group lands on one entry
        var count = 0
        for s in suggestions {
            switch s.action {
            case "map":
                try await JournalBook.decide(store: store, wording: s.wording, behaviourId: s.behaviourId,
                                             qualifier: s.qualifier, origin: .coach, now: now)
            case "new":
                guard let own = s.own else { continue }
                let id: String
                if let known = created[own.name] {
                    id = known
                } else {
                    id = try await JournalBook.create(store: store, own: own, languageTag: languageTag, now: now)
                    created[own.name] = id
                }
                try await JournalBook.decide(store: store, wording: s.wording, behaviourId: id, origin: .coach, now: now)
            case "skip":
                try await JournalBook.decide(store: store, wording: s.wording, behaviourId: nil, origin: .coach, now: now)
            default:
                continue
            }
            count += 1
        }
        return count
    }

    // MARK: - Assistant

    /// The instruction for turning one sentence into an own entry.
    public static let assistantSystem = """
    You set up one entry in a habit journal from the person's own sentence. Write exactly one line and nothing else:
    ENTRY <category> | <captures> | <unit> | <morning|evening> | <daily|mostlySame> | <short name in the app language>

    <category> is one of the listed categories. <captures> is a comma list of amount, time, duration, scale, or - \
    for a plain yes/no. <unit> is one of mg, g, ug, iu, ml, drinks, minutes, or - when nothing is measured. \
    Ask in the evening for things done before sleep, otherwise in the morning. mostlySame is for things that \
    rarely change (being single, living situation). The name is short, without a question mark.
    If the sentence describes something the catalogue already has, write instead:
    CATALOGUE <catalogue id>
    """

    /// The user message for the assistant: the language, the categories, the catalogue ids and the sentence.
    public static func assistantPrompt(_ sentence: String, languageTag: String) -> String {
        let catalogue = JournalBehaviourCatalog.all.filter { !$0.isFeeling }.map {
            "\($0.id) (\(JournalBehaviourNames.name($0.id, languageTag: "en") ?? $0.id))"
        }
        return ["App language: \(languageTag)",
                "Categories: " + JournalBehaviourCategory.allCases.map(\.rawValue).joined(separator: ", "),
                "Catalogue: " + catalogue.joined(separator: ", "),
                "", "Sentence: " + sentence].joined(separator: "\n")
    }

    /// What the assistant's reply proposes: an own entry, or an existing catalogue entry to turn on.
    public enum AssistantResult: Equatable, Sendable {
        case own(JournalBook.OwnEntry)
        case catalogue(String)
    }

    /// The assistant's reply, checked; nil when it cannot be used.
    public static func parseAssistant(_ raw: String) -> AssistantResult? {
        for line in raw.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.uppercased().hasPrefix("CATALOGUE ") {
                let id = text.dropFirst("CATALOGUE ".count).trimmingCharacters(in: .whitespaces)
                if let def = JournalBehaviourCatalog.behaviour(id), !def.isFeeling { return .catalogue(def.id) }
                continue
            }
            guard text.uppercased().hasPrefix("ENTRY ") else { continue }
            let parts = text.dropFirst("ENTRY ".count).split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 6, let category = JournalBehaviourCategory(rawValue: parts[0]),
                  let captures = captures(parts[1]),
                  let askWhen = JournalAskWhen(rawValue: parts[3]), askWhen != .afterWorkout,
                  let section = JournalSection(rawValue: parts[4]) else { continue }
            let name = parts[5].trimmingCharacters(in: CharacterSet(charactersIn: "?"))
            guard !name.isEmpty, name.count <= 60 else { continue }
            return .own(JournalBook.OwnEntry(name: name, category: category.rawValue, captures: captures,
                                             unit: unit(parts[2], captures: captures), section: section.rawValue,
                                             askWhen: askWhen.rawValue))
        }
        return nil
    }
}
