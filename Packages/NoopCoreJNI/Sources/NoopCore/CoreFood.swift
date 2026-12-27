import Foundation
import StrandCore
import StrandImport
import WhoopStore

/// The food log on Android (decision 2026-11-08): every `food.*` operation over the shared `FoodLog`,
/// `FoodLibrary` and `FoodCatalog`, so the Kotlin screens only lay out what arrives. Health Connect writing
/// is Android's: operations that add or remove entries return them, and the app writes or deletes the
/// matching records, then reports the record id with `food.setHealthId`.
enum CoreFood {
    struct EntryWire: Codable {
        var id: String, loggedAt: Int, day: String, meal: String?, foodId: String?, name: String, brand: String?
        var grams: Double?, portionLabel: String?, per100g: FoodNutrientValues?, totals: FoodNutrientValues
        var origin: String, recipeId: String?, healthId: String?, photoId: String?
        /// The pot portion the entry belongs to (`FoodPot`); its entries are one dish and one Health meal.
        var portionId: String?
        /// The amount was read off a meal photo (`FoodEstimate.amountMark`), so the row says "estimated".
        var amountEstimated: Bool

        init(_ e: FoodLogEntry) {
            id = e.id; loggedAt = e.loggedAt; day = e.day; meal = e.meal; foodId = e.foodId; name = e.name; brand = e.brand
            grams = e.grams; portionLabel = e.portionLabel; per100g = e.per100g; totals = e.totals
            origin = e.origin.rawValue; recipeId = e.recipeId; healthId = e.healthId; photoId = e.photoId
            portionId = e.portionId
            amountEstimated = FoodEstimate.isAmountEstimated(e.estimatedKeys)
        }
    }
    /// `motif` names the still life the meal card shows (`FoodGroupMotif`), nil without one.
    struct MealWire: Codable { var kind: String; var start: Int; var entries: [EntryWire]; var totals: NutrientAmounts; var motif: String?; var slot: SlotWire }
    /// Where a food added from a meal's own plus goes (`FoodAddSlot`).
    struct SlotWire: Codable {
        var kind: String, mark: String?, at: Int
        init(_ s: FoodAddSlot) { kind = s.kind.rawValue; mark = s.mark?.rawValue; at = Int(s.at.timeIntervalSince1970) }
    }
    struct WeekDayWire: Codable { var day: String; var totals: NutrientAmounts }
    struct WeekWire: Encodable { var days: [WeekDayWire]; var loggedDays: Int; var score: FoodScore.Result? }
    struct HabitWire: Encodable { var kind: String; var days: Int; var entries: [EntryWire]; var motif: String? }
    struct PointWire: Encodable { var nutrient: String; var plenty: Bool; var watch: Bool }

    /// Stored groups of foods whose id does not carry one, for the meal pictures.
    static func groups(_ entries: [FoodLogEntry], store: WhoopStore) async -> [String: String] {
        var out: [String: String] = [:]
        for id in Set(entries.compactMap(\.foodId)) where FoodGroupMotif.forFoodId(id) == nil {
            if let group = await FoodLibrary.item(store: store, id: id)?.group { out[id] = group }
        }
        return out
    }
    struct DayWire: Codable { var day: String; var meals: [MealWire]; var totals: NutrientAmounts; var otherKcal: Double?; var otherSource: String?; var empty: [SlotWire] }
    struct RecentWire: Codable { var item: FoodItem; var lastGrams: Double? }

    /// A cart as Kotlin's `CoreFood.logCart` sends it (`items`: item, grams, portionLabel, photoId per line). Nil
    /// when it is empty or any line does not read, so a cart is logged whole or not at all.
    static func cartLines(_ args: [String: Any]) -> [FoodCartLog.Line]? {
        let wired = (args["items"] as? [[String: Any]]) ?? []
        let lines = wired.compactMap { line -> FoodCartLog.Line? in
            guard let value = line["item"], JSONSerialization.isValidJSONObject(value),
                  let data = try? JSONSerialization.data(withJSONObject: value),
                  let food = try? JSONDecoder().decode(FoodItem.self, from: data),
                  let grams = (line["grams"] as? NSNumber)?.doubleValue else { return nil }
            return FoodCartLog.Line(item: food, grams: grams, portionLabel: line["portionLabel"] as? String,
                                    photoId: line["photoId"] as? String,
                                    amountEstimated: line["amountEstimated"] as? Bool ?? false)
        }
        return !lines.isEmpty && lines.count == wired.count ? lines : nil
    }

    static func run(_ op: String, args: [String: Any], store: WhoopStore) async -> String {
        func string(_ k: String) -> String { args[k] as? String ?? "" }
        func double(_ k: String) -> Double? { (args[k] as? NSNumber)?.doubleValue }
        func date(_ k: String) -> Date { Date(timeIntervalSince1970: double(k) ?? Date().timeIntervalSince1970) }
        func meal(_ k: String) -> FoodLog.MealKind? { (args[k] as? String).flatMap(FoodLog.MealKind.init(rawValue:)) }
        func item(_ value: Any?) -> FoodItem? {
            guard let value, JSONSerialization.isValidJSONObject(value),
                  let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
            return try? JSONDecoder().decode(FoodItem.self, from: data)
        }
        func entries(_ list: [FoodLogEntry]) -> String { CoreRead.json(["entries": list.map(EntryWire.init)]) }
        let catalog = FoodCatalog.shared
        if let handled = await CoreFoodNotes.run(op, args: args, store: store) { return handled }
        if let handled = await CoreFoodBlock.run(op, args: args, store: store) { return handled }

        switch op {
        case "food.prepare":
            // Builds the BLS search file on first use, or after an app update brought a newer table.
            do { try await catalog.prepareBundled(); return #"{"ok":true}"# }
            catch { return #"{"error":"catalogUnavailable"}"# }
        case "food.portions":
            // The amount sheet's choices (`FoodPortions`), so Android offers exactly what iOS offers.
            guard let food = item(args["item"]) else { return #"{"options":[]}"# }
            struct OptionWire: Codable { var kind: String; var label: String?; var count: Int?; var amount: Double }
            let options = FoodPortions.options(for: food, lastAmount: double("lastGrams")).map { option -> OptionWire in
                switch option.kind {
                case .serving(let label): return OptionWire(kind: "serving", label: label, amount: option.amount)
                case .lastTime: return OptionWire(kind: "lastTime", amount: option.amount)
                case .piece(let count): return OptionWire(kind: "piece", count: count, amount: option.amount)
                case .halfPack: return OptionWire(kind: "halfPack", amount: option.amount)
                case .wholePack(let count): return OptionWire(kind: "wholePack", count: count, amount: option.amount)
                case .amount: return OptionWire(kind: "amount", amount: option.amount)
                }
            }
            return CoreRead.json(["options": options])
        case "food.attribution":
            return CoreRead.json(["bls": FoodCatalog.bundledMeta()])
        case "food.search":
            return CoreRead.json(["items": await FoodLibrary.search(store: store, query: string("query"),
                                                                   limit: (args["limit"] as? Int) ?? 40)])
        case "food.recents":
            let recents = await FoodLibrary.recents(store: store, limit: (args["limit"] as? Int) ?? 30)
            return CoreRead.json(["items": recents.map { RecentWire(item: $0.item, lastGrams: $0.lastGrams) }])
        case "food.favourites":
            return CoreRead.json(["items": await FoodLibrary.favourites(store: store)])
        case "food.setFavourite":
            // `ok` is what the store did, not what was attempted: a star the write did not keep comes
            // back on the next read anyway, and a screen told otherwise would draw it filled until then.
            let starred = (try? await store.setFoodFavourite(
                .init(foodId: string("foodId"), name: string("name"),
                      addedAt: Int(Date().timeIntervalSince1970)),
                on: args["on"] as? Bool ?? true)) != nil
            return #"{"ok":\#(starred)}"#
        case "food.calorieGoal":
            // The fixed calorie goal kept in the core (`CalorieGoal`, D2). `legacy` is the value Android kept in
            // its preferences before, handed over the first time; `kcal` is absent while the plan's goal applies.
            let kcal = await CalorieGoal.read(store: store, adopting: double("legacy"))
            return CoreRead.json(["kcal": kcal])
        case "food.setCalorieGoal":
            // Zero clears the fixed goal. `ok` is what the store read back.
            let ok = await CalorieGoal.set(store: store, kcal: double("kcal") ?? 0)
            return #"{"ok":\#(ok)}"#
        case "food.item":
            guard let found = await FoodLibrary.item(store: store, id: string("id")) else { return "null" }
            return CoreRead.json(found)
        case "food.barcode":
            guard let found = await FoodLibrary.item(store: store, barcode: string("code")) else { return "null" }
            return CoreRead.json(found)
        case "food.day":
            // `hidden`: entries whose delete waits on the undo bar (decision 7, 2026-12-17), left out of the meals
            // and the totals as the delete will take them (`FoodLog.hiding`).
            let summary = FoodLog.hiding(Set(args["hidden"] as? [String] ?? []),
                                         in: await FoodLog.day(store: store, string("day")))
            let other = await FoodLog.otherIntake(store: store, string("day"))
            let groups = await groups(summary.entries, store: store)
            return CoreRead.json(DayWire(day: summary.day, meals: summary.meals.map {
                MealWire(kind: $0.kind.rawValue, start: Int($0.start.timeIntervalSince1970),
                         entries: $0.entries.map(EntryWire.init), totals: $0.totals,
                         motif: FoodGroupMotif.forMeal($0.entries, groups: groups)?.rawValue, slot: SlotWire(.joining($0)))
            }, totals: summary.totals, otherKcal: other?.kcal, otherSource: other?.source.rawValue,
               empty: FoodAddSlot.empties(meals: summary.meals, day: summary.day).map(SlotWire.init)))
        case "food.week":
            // The week strip and, behind the Lab switch, the week's nutrition score (`FoodScore`).
            let days = FoodLog.weekDays(shown: string("day"), today: string("today"))
            guard let first = days.first, let last = days.last else { return "null" }
            let entries = (try? await store.foodLogEntries(from: first, to: last)) ?? []
            let byDay = Dictionary(grouping: entries, by: \.day)
            var score: FoodScore.Result?
            if args["score"] as? Bool == true {
                var facts: [String: FoodScore.FoodFacts] = [:]
                for id in Set(entries.compactMap(\.foodId)) where !id.hasPrefix("bls:") {
                    if let found = await FoodLibrary.item(store: store, id: id) { facts[id] = found.scoreFacts }
                }
                let sex = string("sex").lowercased()
                score = FoodScore.week(entries: entries, lastDay: last, facts: facts,
                                       male: sex == "male" ? true : sex == "female" ? false : nil)
            }
            return CoreRead.json(WeekWire(days: days.map { day in
                WeekDayWire(day: day, totals: .sum((byDay[day] ?? []).map { NutrientAmounts(stored: $0.totals) }))
            }, loggedDays: byDay.count, score: score))
        case "food.habit":
            // "As usual": a meal eaten on several of the last days, offered at its time of day.
            let today = string("day")
            guard let todayDate = WeightSeries.date(forDay: today),
                  let start = Calendar.current.date(byAdding: .day, value: -FoodRepeat.window, to: todayDate),
                  let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: todayDate) else { return "null" }
            let history = (try? await store.foodLogEntries(from: StoreReader.localDayKey(start), to: StoreReader.localDayKey(yesterday))) ?? []
            let todayEntries = (try? await store.foodLogEntries(from: today, to: today)) ?? []
            guard let habit = FoodRepeat.suggestion(history: history, todayEntries: todayEntries, today: today, now: date("now")) else { return "null" }
            return CoreRead.json(HabitWire(kind: habit.kind.rawValue, days: habit.days, entries: habit.entries.map(EntryWire.init),
                                           motif: FoodGroupMotif.forMeal(habit.entries, groups: await groups(habit.entries, store: store))?.rawValue))
        case "food.sentence":
            // The evening sentence's observations, against the same goals the plate and the nutrient card use.
            let entries = (try? await store.foodLogEntries(from: string("day"), to: string("day"))) ?? []
            let references = FoodReference.values(profileSex: string("sex"), age: (args["age"] as? Int) ?? 40,
                                                  weightKg: double("weightKg"), heightCm: double("heightCm"),
                                                  energyKcal: double("energyKcal"))
            let points = FoodDaySentence.points(totals: .sum(entries.map { NutrientAmounts(stored: $0.totals) }),
                                                proteinGoalG: double("proteinGoalG"), references: references)
            return CoreRead.json(["points": points.map { PointWire(nutrient: $0.nutrient.rawValue, plenty: $0.plenty, watch: $0.watch) }])
        case "food.logCart":
            // The add sheet's cart and a favourite, without the coach (`coach.foodLogCart` with it): the one
            // sequence iOS runs too (`FoodCartLog`); the origin is the core's rule, never the caller's.
            guard let lines = cartLines(args),
                  let logged = await FoodCartLog.log(lines, at: date("at"), meal: meal("meal"), store: store)
            else { return #"{"error":"invalid"}"# }
            return entries(logged.entries)
        case "food.quick":
            guard let kcal = double("kcal") else { return #"{"error":"invalid"}"# }
            let entry = FoodLog.quickEntry(name: string("name"), kcal: kcal, proteinG: double("proteinG"),
                                           carbsG: double("carbsG"), fatG: double("fatG"), at: date("at"), meal: meal("meal"))
            guard await FoodLog.save(store: store, [entry]) else { return #"{"error":"invalid"}"# }
            return entries([entry])
        case "food.edit":
            guard let old = try? await store.foodLogEntry(id: string("id")) else { return #"{"error":"notFound"}"# }
            let next = FoodLog.edited(old, grams: double("grams"), at: args["at"] != nil ? date("at") : nil,
                                      meal: args["meal"] != nil ? .some(meal("meal")) : nil)
            guard await FoodLog.save(store: store, [next]) else { return #"{"error":"invalid"}"# }
            return CoreRead.json(["entry": EntryWire(next), "previous": EntryWire(old)])
        case "food.delete":
            // A pot portion goes whole and back to its pot (`FoodPot.delete`), as on iOS.
            return CoreRead.json(["removed": await FoodPot.delete(store: store, ids: args["ids"] as? [String] ?? [])
                .map(EntryWire.init)])
        case "food.copy":
            let originals = (try? await store.foodLogEntries(ids: args["ids"] as? [String] ?? [])) ?? []
            let copies = FoodLog.copies(of: originals, toDays: args["days"] as? [String] ?? [])
            guard !copies.isEmpty, await FoodLog.save(store: store, copies) else { return #"{"error":"invalid"}"# }
            return entries(copies)
        case "food.repeatDays":
            // `weekdays` in the Apple calendar's numbering, 1 = Sunday to 7 = Saturday.
            let weekdays = Set((args["weekdays"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue })
            return CoreRead.json(["days": FoodLog.repeatDays(after: string("day"), through: string("until"),
                                                             weekdays: weekdays)])
        case "food.setHealthId":
            let linked = (try? await store.setFoodLogHealthId(entryId: string("id"),
                                                              healthId: args["healthId"] as? String)) != nil
            return #"{"ok":\#(linked)}"#
        case "food.own":
            return CoreRead.json(["items": ((try? await store.customFoods()) ?? []).map(FoodLibrary.item(for:))])
        case "food.saveOwn":
            guard let food = item(args["item"]),
                  let saved = await FoodLibrary.saveOwn(store: store, food,
                                                        origin: CustomFood.Origin(rawValue: string("origin")) ?? .own)
            else { return #"{"error":"invalid"}"# }
            return CoreRead.json(saved)
        case "food.energyCheck":
            // The correction screen's energy card: what the nutrients come to, how the stated figure stands to it,
            // and the split per nutrient (`FoodEnergy`), from one set of per-100 g values.
            let values = (args["per100g"] as? [String: Any] ?? [:]).reduce(into: [FoodNutrient: Double]()) { out, pair in
                if let key = FoodNutrient(rawValue: pair.key), let number = (pair.value as? NSNumber)?.doubleValue {
                    out[key] = number
                }
            }
            let amounts = NutrientAmounts(values)
            guard let check = FoodEnergy.check(amounts) else { return "null" }
            struct Part: Encodable { var nutrient: String; var kcal: Double }
            struct Wire: Encodable {
                var computed: Double; var stated: Double?; var difference: Double?
                var isMissing: Bool; var disagrees: Bool; var parts: [Part]
            }
            return CoreRead.json(Wire(computed: check.computed, stated: check.stated, difference: check.difference,
                                      isMissing: check.isMissing, disagrees: check.disagrees,
                                      parts: FoodEnergy.contributions(amounts).map { Part(nutrient: $0.nutrient.rawValue, kcal: $0.kcal) }))
        case "food.correctable":
            // The entries of the last 14 days a correction to this product may restate, under every id it has.
            guard let food = item(args["item"]) else { return entries([]) }
            return entries(await FoodLog.recentEntries(store: store, foodIds: await FoodLibrary.logIds(store: store, for: food)))
        case "food.correct":
            guard let food = item(args["item"]) else { return #"{"error":"invalid"}"# }
            let ids = Set(args["restate"] as? [String] ?? [])
            let chosen = ids.isEmpty ? [] : ((try? await store.foodLogEntries(ids: Array(ids))) ?? [])
            guard let correction = await FoodLibrary.correct(store: store, food, restating: chosen)
            else { return #"{"error":"invalid"}"# }
            struct Pair: Encodable { var entry: EntryWire; var previous: EntryWire }
            struct Wire: Encodable { var item: FoodItem; var restated: [Pair] }
            return CoreRead.json(Wire(item: correction.kept, restated: correction.restated.map {
                Pair(entry: EntryWire($0.new), previous: EntryWire($0.old))
            }))
        case "food.deleteOwn":
            return CoreRead.json(["ok": (try? await store.deleteCustomFood(id: string("id"))) ?? false])
        case "food.recipes":
            return CoreRead.json(["items": ((try? await store.foodRecipes()) ?? []).compactMap(FoodLog.item(for:))])
        case "food.makeRecipe":
            let chosen = (try? await store.foodLogEntries(ids: args["ids"] as? [String] ?? [])) ?? []
            guard let recipe = FoodLog.recipe(name: string("name"), from: chosen, servings: double("servings") ?? 1),
                  (try? await store.saveFoodRecipe(recipe)) == true, let made = FoodLog.item(for: recipe)
            else { return #"{"error":"invalid"}"# }
            return CoreRead.json(made)
        case "food.deleteRecipe":
            return CoreRead.json(["ok": (try? await store.deleteFoodRecipe(id: string("id").replacingOccurrences(of: "recipe:", with: ""))) ?? false])
        case "food.parseLabel":
            let reading = NutritionLabelParser.parse(lines: args["lines"] as? [String] ?? [])
            return CoreRead.json(LabelWire(per100: reading.per100, basis: reading.basis.rawValue,
                                           servingAmount: reading.servingAmount, complete: reading.isComplete))
        case "food.packs":
            return CoreRead.json(["packs": await catalog.installedPacks()])
        case "food.installPack":
            let path = string("path")
            guard path.hasPrefix("/") else { return #"{"error":"invalid"}"# }
            do {
                return CoreRead.json(try await catalog.installPack(archive: URL(fileURLWithPath: path),
                                                                   expectedSha256: string("sha256")))
            } catch let failure as FoodCatalog.Failure {
                return CoreRead.json(["error": failure.rawValue])
            } catch {
                return #"{"error":"invalidArchive"}"#
            }
        case "food.onlineSearch":
            // Only when the wearer chose online search; Kotlin passes the countries it chose.
            do {
                let found = try await FoodOnline.search(string("query"), countries: args["countries"] as? [String] ?? [],
                                                        language: string("language").isEmpty ? "de" : string("language"))
                return CoreRead.json(["items": await FoodLibrary.preferKept(store: store, found)])
            } catch { return #"{"error":"offline"}"# }
        case "food.onlineBarcode":
            do {
                guard let found = try await FoodOnline.product(barcode: string("code"),
                    language: string("language").isEmpty ? "de" : string("language")) else { return "null" }
                return CoreRead.json(await FoodLibrary.preferKept(store: store, [found]).first ?? found)
            } catch { return #"{"error":"offline"}"# }
        case "food.importHealth":
            // Health Connect's daily nutrition per app, as Apple's import resolves it: one app per day, the
            // preferred one when several wrote, a day left out when several did and none is preferred.
            let rows = (args["rows"] as? [[String: Any]]) ?? []
            let preferred = (args["preferred"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let from = string("from"), to = string("to")
            guard !from.isEmpty, !to.isEmpty else { return #"{"error":"invalid"}"# }
            var byDay: [String: [[String: Any]]] = [:]
            for row in rows { if let day = row["day"] as? String { byDay[day, default: []].append(row) } }
            var points: [MetricPoint] = []
            var unresolved: [String] = []
            for (day, candidates) in byDay {
                let chosen = preferred.flatMap { id in candidates.first { $0["source"] as? String == id } }
                    ?? (candidates.count == 1 ? candidates.first : nil)
                guard let chosen else { unresolved.append(day); continue }
                for (key, field) in [(NutritionReads.caloriesKey, "calories"), (NutritionReads.proteinKey, "protein"),
                                     (NutritionReads.carbsKey, "carbs"), (NutritionReads.fatKey, "fat")] {
                    if let value = (chosen[field] as? NSNumber)?.doubleValue, value.isFinite, value > 0 {
                        points.append(MetricPoint(day: day, key: key, value: value))
                    }
                }
            }
            do {
                try await store.replaceMetricSeriesWindow(points, deviceId: MetricResolver.healthConnectSource,
                    keys: [NutritionReads.caloriesKey, NutritionReads.proteinKey, NutritionReads.carbsKey, NutritionReads.fatKey],
                    from: from, to: to)
            } catch { return #"{"error":"storeFailed"}"# }
            struct ImportWire: Encodable { var ok: Bool; var unresolvedDays: [String] }
            return CoreRead.json(ImportWire(ok: true, unresolvedDays: unresolved.sorted()))
        case "food.nutrients":
            // The nutrient card and page: seven days against the EFSA references for this person.
            let references = FoodReference.values(profileSex: string("sex"), age: (args["age"] as? Int) ?? 40,
                                                  weightKg: double("weightKg"), heightCm: double("heightCm"),
                                                  energyKcal: double("energyKcal"))
            if string("span") == "day" {
                // One day as a nutrition label: the same rows, over that day's entries only.
                let entries = (try? await store.foodLogEntries(from: string("day"), to: string("day"))) ?? []
                return CoreRead.json(FoodNutrientReport.report(entries: entries, from: string("day"), to: string("day"), references: references))
            }
            return CoreRead.json(await FoodNutrientReport.report(store: store, to: string("day"), references: references))
        case "food.removePack":
            await catalog.removePack(country: string("country"))
            return #"{"ok":true}"#
        default:
            return #"{"error":"unknownOp"}"#
        }
    }

    struct LabelWire: Codable { var per100: [String: Double]; var basis: String; var servingAmount: Double?; var complete: Bool }
}
