import Foundation

// SearchWords.swift: how the app's own search finds a page or a setting, on both phones.
//
// A row is found by its title, which is in the reader's language, or by its search words, which are English only.
// So a German reader typing "Blutdruck" found nothing, although the page is there. The table beside this file
// (`SearchWordTable`) names each thing in every language the app offers; a typed word stands for the whole group, and
// a row that carries any word of it is found.
//
// Analysis migration required: no.

/// One typed query, prepared once and then asked about every row.
public struct SearchWords: Sendable {
    /// The words typed, folded. Empty when nothing was typed; that is "no search", not "no results".
    public let tokens: [String]
    /// For the query as a whole and for each word of it: the words that mean the same thing.
    private let phraseTerms: [String]
    private let tokenTerms: [[String]]

    /// `language` is the app's language code ("de", "pt-PT", "zh-Hans"): the start of a word is enough in that one.
    public init(_ query: String, language: String) {
        let code = String(language.lowercased().prefix { $0.isLetter })
        let folded = Self.fold(query)
        let phrase = Self.words(folded)
        tokens = folded.split(separator: " ").map(String.init)
        phraseTerms = SearchWordTable.terms(for: phrase, language: code)
        tokenTerms = tokens.count < 2 ? [] : tokens.map { SearchWordTable.terms(for: Self.words($0), language: code) }
    }

    /// Whether a row with this title and these search words belongs in the list.
    ///
    /// What was typed is looked for anywhere in a word, so half-remembered middles still land, and every word typed has
    /// to land somewhere. A word from the table is looked for at the start of a word only: it was not typed, and "sen"
    /// (Polish for sleep) must not find a sensor.
    public func matches(_ row: [String]) -> Bool {
        guard !tokens.isEmpty else { return true }
        let plain = row.map(Self.fold)
        func typed(_ token: String) -> Bool { plain.contains { $0.contains(token) } }
        if tokens.allSatisfy(typed) { return true }
        let spaced = plain.map(Self.words)
        func means(_ terms: [String]) -> Bool { terms.contains { term in spaced.contains { Self.has(term, in: $0) } } }
        if means(phraseTerms) { return true }
        guard tokens.count > 1 else { return false }
        return zip(tokens, tokenTerms).allSatisfy { typed($0) || means($1) }
    }

    /// Which of `rows` belong in the list, by position.
    public func hits(in rows: [[String]]) -> [Int] { rows.indices.filter { matches(rows[$0]) } }

    // MARK: Folding

    /// Case, accents, letter widths and ligatures folded away, on both sides of every comparison. The Polish ł and the
    /// German ß are letters of their own to Unicode, so they are written out here.
    static func fold(_ text: String) -> String {
        text.precomposedStringWithCompatibilityMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "ł", with: "l")
            .replacingOccurrences(of: "ß", with: "ss")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// A folded text as words with one space between them: "heart-rate zones" and "heart rate zones" are one.
    static func words(_ folded: String) -> String {
        folded.split { !($0.isLetter || $0.isNumber) }.joined(separator: " ")
    }

    /// Chinese is written without spaces between words, so a term is looked for anywhere in the text.
    static func isUnspaced(_ term: String) -> Bool { term.unicodeScalars.contains { $0.value >= 0x2E80 } }

    /// Whether `text` has `term` as words of its own. A longer term may also begin a longer word ("energie" in
    /// "energieplan", "weight" in "weights"); a short one has to be the whole word.
    static func has(_ term: String, in text: String) -> Bool {
        if isUnspaced(term) { return text.contains(term) }
        let padded = " " + text + " "
        return padded.contains(" " + term + (term.count >= 5 ? "" : " "))
    }
}
