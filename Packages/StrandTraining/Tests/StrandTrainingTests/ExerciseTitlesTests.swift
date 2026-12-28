import XCTest
@testable import StrandTraining

/// The one resolver for an exercise's shown name (`ExerciseTitles`): which table a language reads, the
/// fallback to the stored English title, and that every shipped table only names catalogue exercises.
final class ExerciseTitlesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        ExerciseTitles.reset()
    }

    override func tearDown() {
        ExerciseTitles.reset()
        super.tearDown()
    }

    func testALanguageTagPicksItsTable() {
        XCTAssertEqual(ExerciseTitles.tableCode(forLanguageTag: "de"), "de")
        XCTAssertEqual(ExerciseTitles.tableCode(forLanguageTag: "de-AT"), "de")
        XCTAssertEqual(ExerciseTitles.tableCode(forLanguageTag: "es_MX"), "es")
        XCTAssertEqual(ExerciseTitles.tableCode(forLanguageTag: "FR"), "fr")
        XCTAssertEqual(ExerciseTitles.tableCode(forLanguageTag: "it"), "it")
        XCTAssertEqual(ExerciseTitles.tableCode(forLanguageTag: "pl-PL"), "pl")
        XCTAssertEqual(ExerciseTitles.tableCode(forLanguageTag: "ru"), "ru")
        XCTAssertEqual(ExerciseTitles.tableCode(forLanguageTag: "pt-PT"), "pt-PT")
        XCTAssertEqual(ExerciseTitles.tableCode(forLanguageTag: "pt-BR"), "pt-PT", "the only Portuguese the app offers")
        XCTAssertEqual(ExerciseTitles.tableCode(forLanguageTag: "pt"), "pt-PT")
        XCTAssertNil(ExerciseTitles.tableCode(forLanguageTag: "en"))
        XCTAssertNil(ExerciseTitles.tableCode(forLanguageTag: "en-GB"))
        XCTAssertNil(ExerciseTitles.tableCode(forLanguageTag: "ja"), "a language without a table stays English")
        XCTAssertNil(ExerciseTitles.tableCode(forLanguageTag: ""))
        XCTAssertNil(ExerciseTitles.tableCode(forLanguageTag: nil))
    }

    /// Chinese splits by script first, then by region: Taiwan, Hong Kong and Macau write Traditional.
    func testChineseSplitsByScriptThenRegion() {
        for tag in ["zh-Hant", "zh-Hant-HK", "zh-Hant-CN", "zh-TW", "zh-HK", "zh-MO", "zh_TW"] {
            XCTAssertEqual(ExerciseTitles.tableCode(forLanguageTag: tag), "zh-Hant", tag)
        }
        for tag in ["zh", "zh-Hans", "zh-Hans-TW", "zh-CN", "zh-SG", "zh_CN"] {
            XCTAssertEqual(ExerciseTitles.tableCode(forLanguageTag: tag), "zh-Hans", tag)
        }
    }

    func testTheTranslationOfTheAppLanguageIsShown() {
        ExerciseTitles.install(["exdb:0025": "Press de banca con barra"], code: "es")
        ExerciseTitles.install(["exdb:0025": "槓鈴臥推"], code: "zh-Hant")
        ExerciseTitles.install(["exdb:0025": "杠铃卧推"], code: "zh-Hans")
        XCTAssertEqual(ExerciseTitles.title(id: "exdb:0025", english: "Barbell Bench Press", languageTag: "es"),
                       "Press de banca con barra")
        XCTAssertEqual(ExerciseTitles.title(id: "exdb:0025", english: "Barbell Bench Press", languageTag: "zh-TW"),
                       "槓鈴臥推")
        XCTAssertEqual(ExerciseTitles.title(id: "exdb:0025", english: "Barbell Bench Press", languageTag: "zh-Hans"),
                       "杠铃卧推")
        XCTAssertEqual(ExerciseTitles.title(id: "exdb:0025", english: "Barbell Bench Press", languageTag: "en"),
                       "Barbell Bench Press")
    }

    /// The language a host names (Android) is the one the global resolver reads.
    func testTheHostNamedLanguageIsRead() {
        ExerciseTitles.install(["exdb:0025": "Bankdrücken mit der Langhantel"], code: "de")
        ExerciseTitles.languageTag = "de-DE"
        XCTAssertEqual(ExerciseTitles.title(id: "exdb:0025", english: "Barbell Bench Press"),
                       "Bankdrücken mit der Langhantel")
        ExerciseTitles.languageTag = "en"
        XCTAssertEqual(ExerciseTitles.title(id: "exdb:0025", english: "Barbell Bench Press"), "Barbell Bench Press")
    }

    func testAnIdWithoutATranslationKeepsItsEnglishTitle() {
        ExerciseTitles.install(["exdb:0025": "Press de banca con barra", "exdb:0026": "  "], code: "es")
        XCTAssertEqual(ExerciseTitles.title(id: "exdb:9999", english: "Unknown Lift", languageTag: "es"), "Unknown Lift")
        XCTAssertEqual(ExerciseTitles.title(id: "exdb:0026", english: "Blank Entry", languageTag: "es"), "Blank Entry",
                       "an empty translation is no translation")
        XCTAssertEqual(ExerciseTitles.title(id: "", english: "Logged Without Id", languageTag: "es"), "Logged Without Id")
    }

    /// The wearer's own and imported exercises keep their names, even where an id would match a table entry.
    func testCustomAndImportedExercisesKeepTheirNames() {
        ExerciseTitles.install(["exdb:0025": "Press de banca con barra", "user:abc": "No"], code: "es")
        ExerciseTitles.languageTag = "es"
        let mine = TrainingExercise(id: "user:abc", title: "My Cable Thing", mode: .weightReps, source: .user)
        let imported = TrainingExercise(id: "exdb:0025", title: "Bench (Hevy)", mode: .weightReps, source: .imported)
        let catalogue = TrainingExercise(id: "exdb:0025", title: "Barbell Bench Press", mode: .weightReps,
                                         source: .exerciseDB)
        XCTAssertEqual(ExerciseTitles.title(mine), "My Cable Thing")
        XCTAssertEqual(ExerciseTitles.title(imported), "Bench (Hevy)")
        XCTAssertEqual(ExerciseTitles.title(catalogue), "Press de banca con barra")
        XCTAssertEqual(catalogue.title, "Barbell Bench Press", "the definition itself is never rewritten")
    }

    /// Search finds an exercise by its shown name and by its English one, ignoring case and accents.
    func testSearchMatchesTheShownAndTheEnglishName() {
        ExerciseTitles.install(["exdb:0025": "Press de banca con barra"], code: "es")
        ExerciseTitles.languageTag = "es"
        let bench = TrainingExercise(id: "exdb:0025", title: "Barbell Bench Press", mode: .weightReps,
                                     source: .exerciseDB)
        XCTAssertTrue(ExerciseTitles.matches(bench, query: "banca"))
        XCTAssertTrue(ExerciseTitles.matches(bench, query: "BANCA"))
        XCTAssertTrue(ExerciseTitles.matches(bench, query: "bench"))
        XCTAssertTrue(ExerciseTitles.matches(bench, query: ""))
        XCTAssertFalse(ExerciseTitles.matches(bench, query: "sentadilla"))
        XCTAssertTrue(ExerciseTitles.matches(id: "exdb:0025", english: "Barbell Bench Press", query: "barbell"))
        XCTAssertTrue(ExerciseTitles.matches(id: "exdb:0025", english: "Barbell Bench Press", query: "Préss"),
                      "accents are ignored")
    }

    /// A library reads A to Z by its shown names, translated or renamed.
    func testATranslatedListIsOrderedByTheShownNames() {
        ExerciseTitles.install(["exdb:1": "Press de banca", "exdb:2": "Sentadilla", "exdb:3": "Peso muerto"], code: "es")
        let list = [
            TrainingExercise(id: "exdb:1", title: "Bench Press", mode: .weightReps, source: .exerciseDB),
            TrainingExercise(id: "exdb:3", title: "Deadlift", mode: .weightReps, source: .exerciseDB),
            TrainingExercise(id: "exdb:2", title: "Squat", mode: .weightReps, source: .exerciseDB),
        ]
        ExerciseTitles.languageTag = "es"
        XCTAssertEqual(ExerciseTitles.sortedByShownTitle(list).map(\.id), ["exdb:3", "exdb:1", "exdb:2"])
        ExerciseTitles.languageTag = "en"
        XCTAssertEqual(ExerciseTitles.sortedByShownTitle(list).map(\.id), ["exdb:1", "exdb:3", "exdb:2"])
    }

    func testEveryLanguageTheAppOffersBesidesEnglishHasATableCode() {
        XCTAssertEqual(Set(ExerciseTitles.tableCodes),
                       ["de", "es", "fr", "it", "pl", "pt-PT", "ru", "zh-Hans", "zh-Hant"])
        for code in ExerciseTitles.tableCodes {
            XCTAssertEqual(ExerciseTitles.tableCode(forLanguageTag: code), code, code)
        }
    }

    // MARK: The shipped tables

    /// Every shipped table names only exercises the app ships (the bundled catalogue and NOOP's starter definitions),
    /// with a non-empty name for each. A key outside them is a translation nobody can ever see, and usually a typo or
    /// a renumbered id.
    func testEveryShippedTableNamesOnlyCatalogueExercises() throws {
        let ids = Set(BundledExerciseCatalog.exercises.map(\.id)).union(TrainingStarterCatalog.exercises.map(\.id))
        XCTAssertFalse(ids.isEmpty)
        for code in ExerciseTitles.tableCodes {
            guard let url = ExerciseTitles.resourceURL(code: code) else { continue }
            let data = try Data(contentsOf: url)
            let table = try JSONDecoder().decode([String: String].self, from: data)
            let unknown = Set(table.keys).subtracting(ids).sorted()
            XCTAssertEqual(unknown, [], "\(code): keys outside the catalogue")
            let empty = table.filter { $0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.keys.sorted()
            XCTAssertEqual(empty, [], "\(code): empty names")
        }
    }

    /// A table file in the resources must be one the resolver reads: a misspelt code ("pt", "zh-CN") would ship and
    /// never be found.
    func testEveryTableFileInTheResourcesHasAKnownCode() throws {
        let resources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/StrandTraining/Resources")
        let names = try FileManager.default.contentsOfDirectory(atPath: resources.path)
        let prefix = "exercise-titles.", suffix = ".json"
        for name in names where name.hasPrefix(prefix) && name.hasSuffix(suffix) {
            let code = String(name.dropFirst(prefix.count).dropLast(suffix.count))
            XCTAssertTrue(ExerciseTitles.tableCodes.contains(code), "\(name): no language reads this table")
            XCTAssertNotNil(ExerciseTitles.resourceURL(code: code), "\(name): not in the package's resource bundle")
        }
    }
}
