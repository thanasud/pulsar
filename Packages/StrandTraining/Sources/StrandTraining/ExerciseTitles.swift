import Foundation

/// The name of a catalogue exercise in the app's language: the one resolver every screen asks, on both platforms.
///
/// **Display only.** The stored title stays the catalogue's English one everywhere: in the database, plans, history,
/// exports and backups, and in everything that compares titles (`ExerciseAnatomyCatalog.normalize`, import
/// matching, dedup). The coach's tools keep receiving the English title and the id too, since the model reasons in
/// English. A screen asks this at the moment it shows a name, and never writes the answer back.
///
/// **Data:** one flat table per language, `{"<exercise id>": "<title>"}`, shipped beside the catalogue as
/// `Resources/exercise-titles.<code>.json` (a dotted name rather than a folder, because `.process` flattens
/// folders). Only the ids the app ships are in it (the bundled catalogue's and NOOP's starter definitions'); an
/// exercise the wearer made, an imported one, or an id a table lacks keeps its English title. The steps of an
/// exercise have their own tables (`ExerciseInstructions`).
///
/// **Language:** the app's own, as other shared text picks it. Apple reads the language the running bundle chose
/// (`Bundle.main.preferredLocalizations`, which follows the in-app language picker); Android has no localized
/// bundle, so the host names the language with the core's text table (`CoreLocalization.load` sets
/// `languageTag`), exactly as it does for the food catalogue and the journal.
public enum ExerciseTitles {
    /// The table codes that can ship, which are the app's languages other than English. Simplified and Traditional
    /// Chinese are separate tables; Portuguese is the European one the app offers.
    public static let tableCodes = ["de", "es", "fr", "it", "pl", "pt-PT", "ru", "zh-Hans", "zh-Hant"]

    private static let lock = NSLock()
    nonisolated(unsafe) private static var tagOverride: String?
    nonisolated(unsafe) private static var tables: [String: [String: String]] = [:]
    /// The language the app's bundle chose at launch; Apple fixes it for the life of the process, and it is read for
    /// every row of a search, so once is enough.
    private static let bundleLanguage = Bundle.main.preferredLocalizations.first ?? "en"

    /// The app's language tag ("de", "pt-PT", "zh-Hant", "zh-TW"). Set by a host that has no localized bundle
    /// (Android); otherwise the language the app's bundle runs in.
    public static var languageTag: String {
        get {
            lock.lock(); defer { lock.unlock() }
            return tagOverride ?? bundleLanguage
        }
        set {
            lock.lock(); tagOverride = newValue.isEmpty ? nil : newValue; lock.unlock()
        }
    }

    /// The title to show for a catalogue exercise: the translation in the app's language, or `english`.
    public static func title(id: String, english: String) -> String {
        title(id: id, english: english, languageTag: languageTag)
    }

    /// The title to show for an exercise definition. The wearer's own and imported exercises keep their name.
    public static func title(_ exercise: TrainingExercise) -> String {
        title(exercise, languageTag: languageTag)
    }

    /// `title(_:)` for a stated language.
    public static func title(_ exercise: TrainingExercise, languageTag: String) -> String {
        switch exercise.source {
        case .user, .imported: return exercise.title
        case .noop, .exerciseDB: return title(id: exercise.id, english: exercise.title, languageTag: languageTag)
        }
    }

    /// `title(id:english:)` for a stated language, so tests and a host that knows better need not set the global.
    public static func title(id: String, english: String, languageTag: String) -> String {
        guard let code = tableCode(forLanguageTag: languageTag),
              let translated = table(code: code)[id]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !translated.isEmpty
        else { return english }
        return translated
    }

    /// Whether a search matches an exercise, by its English name OR the name shown in the app's language, ignoring
    /// case and accents: a Spanish wearer finds "Press de banca" by typing "banca", and still finds it by "bench".
    /// Words may come in any order and as the abbreviations lifters write (`ExerciseSearch`), "press db" for instance.
    public static func matches(id: String, english: String, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if needle.isEmpty { return true }
        if contains(english, needle) { return true }
        let shown = title(id: id, english: english)
        if shown != english, contains(shown, needle) { return true }
        return ExerciseSearch.meetsEveryWord(needle, names: [english, shown])
    }

    /// `matches(id:english:query:)` for an exercise definition.
    public static func matches(_ exercise: TrainingExercise, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if needle.isEmpty { return true }
        if contains(exercise.title, needle) { return true }
        let shown = title(exercise)
        if shown != exercise.title, contains(shown, needle) { return true }
        return ExerciseSearch.meetsEveryWord(needle, names: [exercise.title, shown] + exercise.aliases,
                                             extra: exercise.equipmentIds.flatMap(ExerciseSearch.words))
    }

    /// Exercises in the alphabetical order of the names a screen shows. The store lists them by their English title,
    /// which reads as no order at all once the names are translated; in English the given order is kept as it is.
    public static func sortedByShownTitle(_ exercises: [TrainingExercise]) -> [TrainingExercise] {
        let tag = languageTag
        guard tableCode(forLanguageTag: tag) != nil else { return exercises }
        let locale = Locale(identifier: tag)
        return exercises.map { (title($0, languageTag: tag), $0) }
            .sorted { $0.0.compare($1.0, options: [.caseInsensitive], range: nil, locale: locale) == .orderedAscending }
            .map { $0.1 }
    }

    /// The table a language tag reads, or nil for English and for a language without a table.
    ///
    /// Chinese is split by script, then by region: "zh-Hant", "zh-Hant-HK", "zh-TW", "zh-HK" and "zh-MO" read the
    /// Traditional table; "zh", "zh-Hans" and "zh-CN" the Simplified one. Any Portuguese reads "pt-PT", the only
    /// Portuguese the app offers. Underscores are accepted ("zh_TW", as some locale identifiers spell it).
    public static func tableCode(forLanguageTag tag: String?) -> String? {
        guard let tag else { return nil }
        let parts = tag.split(whereSeparator: { $0 == "-" || $0 == "_" }).map { $0.lowercased() }
        guard let language = parts.first else { return nil }
        switch language {
        case "zh":
            let rest = parts.dropFirst()
            if rest.contains("hant") { return "zh-Hant" }
            if rest.contains("hans") { return "zh-Hans" }
            if rest.contains(where: { ["tw", "hk", "mo"].contains($0) }) { return "zh-Hant" }
            return "zh-Hans"
        case "pt": return "pt-PT"
        case "de", "es", "fr", "it", "pl", "ru": return language
        default: return nil
        }
    }

    /// One language's table, read once and kept. An absent or unreadable file is an empty table, so every name
    /// falls back to English instead of failing a screen.
    static func table(code: String) -> [String: String] {
        lock.lock()
        if let cached = tables[code] { lock.unlock(); return cached }
        lock.unlock()
        let loaded = resourceURL(code: code)
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        lock.lock(); defer { lock.unlock() }
        if let raced = tables[code] { return raced }
        tables[code] = loaded
        return loaded
    }

    /// The file name a language's table ships under, without its extension.
    static func resourceName(code: String) -> String { "exercise-titles.\(code)" }

    /// Where a language's table is: beside the catalogue in the directory Android unpacks its assets to, or in the
    /// package's resource bundle on Apple.
    static func resourceURL(code: String) -> URL? {
        if let directory = BundledExerciseCatalog.resourceDirectory {
            return directory.appendingPathComponent(resourceName(code: code) + ".json")
        }
        #if os(Android)
        return nil
        #else
        return Bundle.module.url(forResource: resourceName(code: code), withExtension: "json")
        #endif
    }

    /// Replaces a language's table, for tests.
    static func install(_ table: [String: String], code: String) {
        lock.lock(); tables[code] = table; lock.unlock()
    }

    /// Forgets every table read so far and any language a host set, for tests.
    static func reset() {
        lock.lock(); tables = [:]; tagOverride = nil; lock.unlock()
    }

    private static func contains(_ text: String, _ needle: String) -> Bool {
        text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
}
