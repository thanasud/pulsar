import XCTest
@testable import StrandCore

final class JournalBehaviourCatalogTests: XCTestCase {

    private let languageCount = AppLanguageCatalog.offered.count

    func testIdsAreUnique() {
        let ids = JournalBehaviourCatalog.all.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count)
    }

    func testEveryBehaviourHasANameInEveryLanguage() {
        for def in JournalBehaviourCatalog.all {
            let names = JournalBehaviourNames.behaviours[def.id]
            XCTAssertEqual(names?.count, languageCount, "\(def.id) needs \(languageCount) names")
            XCTAssertFalse(names?.contains { $0.trimmingCharacters(in: .whitespaces).isEmpty } ?? true, def.id)
        }
        XCTAssertEqual(Set(JournalBehaviourNames.behaviours.keys), Set(JournalBehaviourCatalog.all.map(\.id)),
                       "a name without a behaviour is a typo")
    }

    func testEverythingHasAThaiName() {
        XCTAssertEqual(Set(JournalThaiNames.behaviours.keys), Set(JournalBehaviourNames.behaviours.keys))
        XCTAssertEqual(Set(JournalThaiNames.categories.keys), Set(JournalBehaviourNames.categories.keys))
        XCTAssertEqual(Set(JournalThaiNames.presets.keys), Set(JournalBehaviourNames.presets.keys))
        XCTAssertEqual(Set(JournalThaiNames.units.keys), Set(JournalBehaviourNames.units.keys))
        XCTAssertEqual(JournalThaiNames.scaleSteps.mapValues(\.count), JournalBehaviourNames.scaleSteps.mapValues(\.count))
        XCTAssertEqual(JournalBehaviourNames.name("caffeine", languageTag: "th-TH"), "คาเฟอีน")
        XCTAssertEqual(JournalBehaviourNames.id(forName: "คาเฟอีน"), "caffeine")
        XCTAssertEqual(JournalBehaviourNames.unitName(.drinks, count: 1, languageTag: "th"), "แก้ว")
    }

    func testEveryCategoryHasANameInEveryLanguage() {
        for category in JournalBehaviourCategory.allCases {
            XCTAssertEqual(JournalBehaviourNames.categories[category.rawValue]?.count, languageCount,
                           category.rawValue)
        }
        XCTAssertEqual(Set(JournalBehaviourCategory.displayOrder), Set(JournalBehaviourCategory.allCases))
    }

    func testEveryFeelingHasFiveStepsWithEmojiInEveryLanguage() {
        let feelings = JournalBehaviourCatalog.all.filter(\.isFeeling).map(\.id)
        XCTAssertEqual(Set(feelings), Set(JournalBehaviourCatalog.outcomeScales))
        XCTAssertEqual(JournalBehaviourCatalog.dayCheck.count, 3, "the day check stays at three")
        for id in feelings {
            let steps = JournalBehaviourNames.scaleSteps[id]
            XCTAssertEqual(steps?.count, 5, id)
            for step in steps ?? [] { XCTAssertEqual(step.count, languageCount, id) }
            XCTAssertEqual(JournalBehaviourNames.scaleEmojis[id]?.count, 5, id)
        }
    }

    func testFeelingsAreNeverPrefilledFromYesterday() {
        for def in JournalBehaviourCatalog.all {
            XCTAssertEqual(def.allowsYesterdayPrefill, !def.isFeeling, def.id)
        }
        XCTAssertFalse(JournalBehaviourCatalog.behaviour("mood")!.allowsYesterdayPrefill)
        XCTAssertTrue(JournalBehaviourCatalog.behaviour("sick")!.allowsYesterdayPrefill)
    }

    func testEveryNamedPresetHasANameAndEveryUnitWordIsTranslated() {
        for def in JournalBehaviourCatalog.all {
            // Supplement shortcuts are just their amount ("magnesium_300"); drinks and painkillers are named.
            guard def.category != .supplements else { continue }
            for preset in def.presets where def.id != "pain_relief" {
                XCTAssertEqual(JournalBehaviourNames.presets[preset.id]?.count, languageCount, preset.id)
            }
        }
        for unit in JournalUnit.allCases where !unit.isSymbol {
            XCTAssertEqual(JournalBehaviourNames.units[unit.rawValue]?.count, languageCount, unit.rawValue)
        }
    }

    func testAmountsHaveAUnitAndDerivedHaveARule() {
        for def in JournalBehaviourCatalog.all {
            if def.captures.contains(.amount) || def.captures.contains(.duration) {
                XCTAssertNotNil(def.unit, def.id)
            }
            XCTAssertEqual(def.kind == .derived, def.derivation != nil, def.id)
            for preset in def.presets { XCTAssertGreaterThan(preset.amount, 0, preset.id) }
        }
    }

    func testCoachPrivacyDefaults() {
        XCTAssertTrue(JournalBehaviourCatalog.behaviour("mood")!.category.isCoachPrivateByDefault)
        XCTAssertTrue(JournalBehaviourCatalog.behaviour("adhd_medication")!.category.isCoachPrivateByDefault)
        XCTAssertFalse(JournalBehaviourCatalog.behaviour("caffeine")!.category.isCoachPrivateByDefault)
    }

    // MARK: - Wording table

    func testEveryWordingPointsAtAKnownBehaviour() {
        for entry in JournalWordingTable.entries {
            XCTAssertNotNil(JournalBehaviourCatalog.behaviour(entry.target.behaviourId), entry.wording)
            if entry.target.qualifier != nil {
                XCTAssertTrue(JournalBehaviourCatalog.behaviour(entry.target.behaviourId)!.isFeeling,
                              "only a feeling scale takes a qualifier: \(entry.wording)")
            }
        }
    }

    func testNoWordingPointsAtTwoTargets() {
        var seen: [String: JournalWordingTarget] = [:]
        for entry in JournalWordingTable.entries {
            let key = JournalRead.normalize(entry.wording)
            if let earlier = seen[key] { XCTAssertEqual(earlier, entry.target, entry.wording) }
            seen[key] = entry.target
        }
    }

    func testTheStarterQuestionsAndTheGermanExportAreCovered() {
        XCTAssertEqual(JournalWordingTable.noopStarters.count, 10)
        XCTAssertEqual(JournalWordingTable.whoopGerman.count, 74)
        XCTAssertEqual(JournalWordingTable.target(for: "Did you take magnesium?\n"), .init("magnesium"))
        XCTAssertEqual(JournalWordingTable.target(for: "EIN MAGNESIUMPRÄPARAT  eingenommen?"), .init("magnesium"))
        XCTAssertEqual(JournalWordingTable.target(for: "Depressiv oder deprimiert gefühlt?"), .init("mood", .low))
        XCTAssertEqual(JournalWordingTable.target(for: "Hast du derzeit COVID-19-Symptome?"), .init("sick"))
        XCTAssertNil(JournalWordingTable.target(for: "Did you walk the dog?"))
    }

    func testTheEnglishAndSpanishExportSamplesAreCovered() {
        XCTAssertEqual(JournalWordingTable.whoopEnglish.count, 11)
        XCTAssertEqual(JournalWordingTable.whoopSpanish.count, 6)
        XCTAssertEqual(JournalWordingTable.target(for: "Consumed caffeine?"), .init("caffeine"))
        XCTAssertEqual(JournalWordingTable.target(for: "experienced a MIGRAINE?"), .init("migraine"))
        XCTAssertEqual(JournalWordingTable.target(for: "¿Consumiste cafeína?"), .init("caffeine"))
        // Breathing practice is its own entry, not meditation.
        XCTAssertEqual(JournalWordingTable.target(for: "¿Practicaste la respiración?"), .init("breathing"))
        XCTAssertEqual(JournalBehaviourCatalog.behaviour("breathing")?.autoSources, [.breathe])
        XCTAssertFalse(JournalBehaviourCatalog.behaviour("meditation")!.autoSources.contains(.breathe))
    }

    // MARK: - Language resolution

    func testLanguageColumns() {
        func name(_ tag: String) -> String? { JournalBehaviourNames.name("caffeine", languageTag: tag) }
        XCTAssertEqual(name("en"), "Caffeine")
        XCTAssertEqual(name("de"), "Koffein")
        XCTAssertEqual(name("de-AT"), "Koffein")
        XCTAssertEqual(name("pt-BR"), "Cafeína")
        XCTAssertEqual(JournalBehaviourNames.name("caffeine_late", languageTag: "pt"), "Cafeína ao fim do dia")
        XCTAssertEqual(JournalBehaviourNames.name("energy_drink", languageTag: "zh-Hant"), nil, "a preset is not a behaviour")
        XCTAssertEqual(JournalBehaviourNames.presetName("tea_cup", languageTag: "zh-Hans-CN"), "一杯茶")
        XCTAssertEqual(JournalBehaviourNames.name("magnesium", languageTag: "zh-Hans"), "镁")
        XCTAssertEqual(JournalBehaviourNames.name("magnesium", languageTag: "zh-TW"), "鎂")
        XCTAssertEqual(JournalBehaviourNames.name("magnesium", languageTag: "zh-Hant-HK"), "鎂")
        XCTAssertEqual(name("ja"), "Caffeine", "an unoffered language falls back to English")
        XCTAssertNil(JournalBehaviourNames.name("walk_the_dog", languageTag: "en"))
    }

    func testCountedUnitTakesItsNumber() {
        XCTAssertEqual(JournalBehaviourNames.unitName(.drinks, count: 1, languageTag: "de"), "Getränk")
        XCTAssertEqual(JournalBehaviourNames.unitName(.drinks, count: 2, languageTag: "de"), "Getränke")
        XCTAssertEqual(JournalBehaviourNames.unitName(.drinks, count: 1.5, languageTag: "en"), "drinks")
        XCTAssertEqual(JournalBehaviourNames.unitName(.drinks, count: 1, languageTag: "en"), "drink")
        XCTAssertEqual(JournalBehaviourNames.unitName(.drinks, count: 21, languageTag: "ru"), "порция")
        XCTAssertEqual(JournalBehaviourNames.unitName(.drinks, count: 3, languageTag: "ru"), "порции")
        XCTAssertEqual(JournalBehaviourNames.unitName(.drinks, count: 5, languageTag: "ru"), "порций")
        XCTAssertEqual(JournalBehaviourNames.unitName(.drinks, count: 12, languageTag: "pl"), "porcji")
        XCTAssertEqual(JournalBehaviourNames.unitName(.drinks, count: 22, languageTag: "pl"), "porcje")
        XCTAssertEqual(JournalBehaviourNames.unitName(.mg, count: 1, languageTag: "de"), "mg")
    }

    func testTheLargeCatalogueHoldsItsResearchedEntries() {
        // docs/fork/research/journal-catalogue.md: 77 entries before the large catalogue, 41 added.
        XCTAssertEqual(JournalBehaviourCatalog.all.count, 118)
        for id in ["glycine", "warm_bath", "pet_in_bed", "late_workout", "nap_long", "alcohol_late", "period",
                   "hot_flushes", "jet_lag", "night_shift", "nicotine", "cannabis", "tiredness"] {
            XCTAssertNotNil(JournalBehaviourCatalog.behaviour(id), id)
        }
        XCTAssertFalse(JournalBehaviourCatalog.behaviours(in: .cycle).isEmpty)
    }

    func testPrivateByDefault() {
        XCTAssertTrue(JournalBehaviourCatalog.behaviour("cannabis")!.isCoachPrivateByDefault)
        XCTAssertTrue(JournalBehaviourCatalog.behaviour("period")!.isCoachPrivateByDefault)
        XCTAssertTrue(JournalBehaviourCatalog.behaviour("work_pressure")!.isCoachPrivateByDefault)
        XCTAssertFalse(JournalBehaviourCatalog.behaviour("nicotine")!.isCoachPrivateByDefault)
        XCTAssertFalse(JournalBehaviourCatalog.behaviour("caffeine")!.isCoachPrivateByDefault)
    }

    func testUnitsAndScaleSteps() {
        XCTAssertEqual(JournalBehaviourNames.unitName(.mg, languageTag: "de"), "mg")
        XCTAssertEqual(JournalBehaviourNames.unitName(.drinks, languageTag: "de"), "Getränke")
        XCTAssertEqual(JournalBehaviourNames.scaleStep("mood", step: 1, languageTag: "de"), "Niedergeschlagen")
        XCTAssertEqual(JournalBehaviourNames.scaleEmoji("energy", step: 5), "⚡️")
        XCTAssertNil(JournalBehaviourNames.scaleStep("mood", step: 6, languageTag: "de"))
        XCTAssertNil(JournalBehaviourNames.scaleStep("caffeine", step: 1, languageTag: "de"))
        XCTAssertEqual(JournalBehaviourNames.categoryName(.sleepEvening, languageTag: "de"), "Schlaf und Abend")
    }

    func testTheNewEntriesOfGenerationTwoExistAndAreAsked() {
        XCTAssertEqual(Set(JournalBehaviourCatalog.newInGeneration2).count, JournalBehaviourCatalog.newInGeneration2.count)
        for id in JournalBehaviourCatalog.newInGeneration2 {
            let def = JournalBehaviourCatalog.behaviour(id)
            XCTAssertNotNil(def, id)
            XCTAssertNotEqual(def?.kind, .derived, "\(id) is worked out, never offered")
        }
    }
}
