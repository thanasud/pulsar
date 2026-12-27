import Foundation

/// How an exercise is done, in the app's language: the one resolver every screen asks, on both platforms.
///
/// **Display only,** like `ExerciseTitles`, whose language it reads: the stored definition keeps the catalogue's text.
///
/// **Data:** NOOP's own short texts, one table per language, `{"<exercise id>": ["<step>", ...]}`, shipped beside the
/// catalogue as `Resources/exercise-instructions.<code>.json`. They cover the exercises NOOP itself puts in front of
/// people: the starter exercises, the ones the plan builder picks first and the strength work of the endurance plans.
/// English has a table too, since the starter exercises carry no text in their definition. An exercise without an
/// entry keeps the English steps of its definition, as do the wearer's own and imported ones.
public enum ExerciseInstructions {
    /// The table for English, which is also what a language without a table reads.
    static let englishCode = "en"
    /// Every table that ships.
    public static let tableCodes = [englishCode] + ExerciseTitles.tableCodes

    private static let lock = NSLock()
    nonisolated(unsafe) private static var tables: [String: [String: [String]]] = [:]

    /// The steps to show for an exercise, in the app's language.
    public static func steps(_ exercise: TrainingExercise) -> [String] {
        steps(exercise, languageTag: ExerciseTitles.languageTag)
    }

    /// `steps(_:)` for a stated language.
    public static func steps(_ exercise: TrainingExercise, languageTag: String) -> [String] {
        switch exercise.source {
        case .user, .imported: return exercise.instructions
        case .noop, .exerciseDB:
            let code = ExerciseTitles.tableCode(forLanguageTag: languageTag) ?? englishCode
            for code in [code, englishCode] {
                if let steps = table(code: code)[exercise.id], !steps.isEmpty { return steps }
            }
            return exercise.instructions
        }
    }

    /// One language's table, read once and kept. An absent or unreadable file is an empty table.
    static func table(code: String) -> [String: [String]] {
        lock.lock(); defer { lock.unlock() }
        if let cached = tables[code] { return cached }
        let loaded = resourceURL(code: code)
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([String: [String]].self, from: $0) } ?? [:]
        tables[code] = loaded
        return loaded
    }

    private static func resourceURL(code: String) -> URL? {
        let name = "exercise-instructions.\(code)"
        if let directory = BundledExerciseCatalog.resourceDirectory {
            return directory.appendingPathComponent(name + ".json")
        }
        #if os(Android)
        return nil
        #else
        return Bundle.module.url(forResource: name, withExtension: "json")
        #endif
    }
}
