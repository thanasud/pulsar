import Foundation
import GRDB

/// Fork (DX23876): opens a store written by a sibling app that grew out of upstream NOOP, with the data
/// only that app keeps.
///
/// Such an app's `.noopbak` is a GRDB store this fork already opens: the shared tables (strap history,
/// sleep, workouts, journal, strength log, metric series) are read as they are, and
/// `UpstreamMigrationBridge` maps the upstream steps it carries. What the bridge cannot reach is the data
/// it stores in tables of its own (its v50–v55). Opened plain, those tables stay inert and the wearer's
/// food log, weigh-ins, day log and workout efforts disappear from view. This step copies them once into
/// this store's own tables:
///
/// - `foodLog` (joined to its `logEntry` for the day and time) → `foodLogEntry`, totals banked per day;
///   `foodItem` with a known serving weight → `foodCustom`, its favourites → `foodFavourite`.
/// - `bodyMeasurement` weights, and `logEntry` weights on days without one → `bodyWeightEntry`.
/// - `logEntry` rows the wearer logged there → `journal` under the native journal source. Rows the app
///   itself derived from the journal (`source` journal or migration) are already in `journal` and are
///   skipped, as are the water and coffee mirrors of stores kept elsewhere.
/// - `workoutFeel` (a 1–10 effort after a workout) → `trainingSessionRating`.
///
/// Body fat, circumferences, progress photos, recipe ingredients and coach messages have no table here;
/// they stay in the app's tables, untouched. Nothing is ever deleted, an existing row always wins, and the
/// analysis recipe starts over so every derived value is scored again under this fork's rules.
///
/// Every column is read as optional: the copy runs while the store opens, so a row of an unexpected shape
/// must be skipped, never trap.
public enum SiblingStoreAdoption {
    /// What one adoption copied, by destination.
    public struct Report: Sendable, Equatable {
        public var foodEntries = 0
        public var customFoods = 0
        public var favourites = 0
        public var weighIns = 0
        public var journalAnswers = 0
        public var effortRatings = 0
        public init() {}
    }

    /// Migration identifiers only the sibling app records. Upstream and this fork use other names for every one.
    static let siblingMigrations = ["v50-body-log", "v51-workout-feel", "v52-log-entry", "v53-food"]

    /// Set once the copy finished, so a later open never runs it again.
    static let doneCursor = "noopai:siblingStoreAdoption"

    /// The id prefix of every copied row, so a second run (after one that failed half way) meets its own rows.
    static let idPrefix = "sibling-"

    /// The journal source the fork's own logging card writes under.
    static let journalDeviceId = "noop-journal"

    /// Log items that mirror a store the app keeps elsewhere (hydration totals already travel in
    /// `metricSeries`; caffeine lives in app settings), or that this step maps itself.
    static let skippedItems: Set<String> = ["water", "coffee", "weight", "food"]

    /// Log sources whose rows were derived from the journal table that came along unchanged.
    static let derivedSources: Set<String> = ["journal", "migration"]

    /// Whether the store at hand was written by the sibling app.
    static func isSiblingStore(_ db: Database) throws -> Bool {
        guard try db.tableExists("grdb_migrations") else { return false }
        let marks = databaseQuestionMarks(count: siblingMigrations.count)
        return try Bool.fetchOne(db, sql: """
            SELECT EXISTS(SELECT 1 FROM grdb_migrations WHERE identifier IN (\(marks)))
            """, arguments: StatementArguments(siblingMigrations)) ?? false
    }

    /// The journal question a log item answers: the WHOOP journal wording where the app borrowed one,
    /// its own name otherwise. A wearer's own item (`q:<question>`) keeps its question.
    static func journalQuestion(forItem item: String) -> String {
        if item.hasPrefix("q:") { return String(item.dropFirst(2)) }
        return itemQuestions[item] ?? item
    }

    /// The app's nutrient name → this fork's key. Both use kcal, g, mg and µg; water ml is taken as g.
    /// Nutrients this fork does not track (added and trans sugars, chloride, selenium, chromium,
    /// molybdenum, caffeine) are left out.
    static let nutrientKeys: [String: String] = [
        "energy": "energy_kcal", "protein": "protein_g", "carbs": "carbs_g", "fat": "fat_g",
        "fiber": "fiber_g", "sugar": "sugar_g", "saturatedFat": "sat_fat_g", "monoFat": "mono_fat_g",
        "polyFat": "poly_fat_g", "cholesterol": "cholesterol_mg", "sodium": "sodium_mg",
        "potassium": "potassium_mg", "calcium": "calcium_mg", "iron": "iron_mg", "magnesium": "magnesium_mg",
        "zinc": "zinc_mg", "phosphorus": "phosphorus_mg", "copper": "copper_mg", "manganese": "manganese_mg",
        "iodine": "iodine_ug", "vitaminA": "vitamin_a_ug", "vitaminC": "vitamin_c_mg", "vitaminD": "vitamin_d_ug",
        "vitaminE": "vitamin_e_mg", "vitaminK": "vitamin_k_ug", "thiamin": "thiamin_mg",
        "riboflavin": "riboflavin_mg", "niacin": "niacin_mg", "pantothenicAcid": "pantothenic_mg",
        "vitaminB6": "vitamin_b6_mg", "biotin": "biotin_ug", "folate": "folate_ug",
        "vitaminB12": "vitamin_b12_ug", "alcohol": "alcohol_g", "water": "water_g",
    ]

    /// The app's nutrient JSON (`{"energy": 120, …}`) as this fork's values. Nil when it does not parse.
    static func nutrients(fromJSON json: String?) -> FoodNutrientValues? {
        guard let data = json?.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var out: FoodNutrientValues = [:]
        for (name, value) in raw {
            guard let key = nutrientKeys[name], let number = (value as? NSNumber)?.doubleValue,
                  number.isFinite, number >= 0 else { continue }
            out[key] = number
        }
        return out
    }

    /// Scales whole-portion values to 100 g, when the portion's weight is known.
    static func per100g(_ values: FoodNutrientValues, grams: Double?) -> FoodNutrientValues? {
        guard let grams, grams.isFinite, grams > 0 else { return nil }
        return values.mapValues { $0 * 100 / grams }
    }

    /// How many times an entry's stored nutrients count. A food entry keeps a `servings` count beside its
    /// nutrients, and the day-log row that dates it states the energy the wearer logged. Where that energy is
    /// the stored energy times the servings (and not the stored energy itself), the nutrients are one
    /// serving's and are multiplied; otherwise they are already the entry's totals. Without both figures the
    /// nutrients are taken as they stand.
    static func servingsFactor(storedKcal: Double?, servings: Double?, loggedKcal: Double?) -> Double {
        guard let servings, servings.isFinite, servings > 0, servings != 1,
              let storedKcal, storedKcal > 0, let loggedKcal, loggedKcal.isFinite, loggedKcal > 0 else { return 1 }
        let tolerance = max(1, loggedKcal * 0.02)
        let matchesTotal = abs(loggedKcal - storedKcal) <= tolerance
        let matchesServings = abs(loggedKcal - storedKcal * servings) <= tolerance
        return matchesServings && !matchesTotal ? servings : 1
    }

    /// A day-log weight in kilograms. The row carries its unit: kilograms (or no unit) pass through, pounds are
    /// converted; any other unit is not a body weight this step can read and gives nil.
    static func weightKg(amount: Double?, unit: String?) -> Double? {
        guard let amount, amount.isFinite, amount > 0 else { return nil }
        switch unit?.trimmingCharacters(in: .whitespaces).lowercased() ?? "" {
        case "", "kg", "kgs", "kilogram", "kilograms": return amount
        case "lb", "lbs", "pound", "pounds": return amount * 0.453_592_37
        default: return nil
        }
    }

    /// How a food source reads as this fork's logging origin.
    static func entryOrigin(_ source: String, hasGrams: Bool) -> FoodLogEntry.Origin {
        switch source {
        case "barcode": return .barcode
        case "label": return .label
        case "recipe": return .recipe
        case "off", "usda", "online": return .online
        case "svea", "ai", "coach", "photo": return .coach
        default: return hasGrams ? .search : .quick
        }
    }

    static func customOrigin(_ source: String) -> CustomFood.Origin {
        switch source {
        case "label": return .label
        case "off", "usda", "online": return .online
        case "svea", "ai", "coach", "photo": return .coach
        default: return .own
        }
    }

    /// Noon of a `yyyy-MM-dd` day in the current time zone, for a log row kept without a time.
    static func noon(of day: String) -> Int? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var components = DateComponents()
        components.year = parts[0]; components.month = parts[1]; components.day = parts[2]; components.hour = 12
        return Calendar.current.gregorianForDayKeys.date(from: components).map { Int($0.timeIntervalSince1970) }
    }

    /// The local day of an epoch second, as the fork keys weigh-ins and food entries.
    static func localDay(_ ts: Int) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(ts)))
    }

    /// A row's text id as this store keys the copy, or nil when the id is missing. An integer id reads as its digits.
    static func copiedId(_ row: Row) -> String? {
        guard let value: DatabaseValue = row.soft("id") else { return nil }
        switch value.storage {
        case .string(let s) where !s.isEmpty: return idPrefix + s
        case .int64(let n): return idPrefix + String(n)
        default: return nil
        }
    }
}

extension WhoopStore {
    /// Copies the sibling app's own data into this store's tables, once. A no-op for every store that app did
    /// not write and for one already adopted. Returns what was copied, or nil when nothing ran.
    @discardableResult
    public func adoptSiblingStoreDataIfNeeded() async throws -> SiblingStoreAdoption.Report? {
        let pending = try syncRead { db -> Bool in
            guard try SiblingStoreAdoption.isSiblingStore(db) else { return false }
            let done = try Int.fetchOne(db, sql: "SELECT value FROM cursors WHERE name = ?",
                                        arguments: [SiblingStoreAdoption.doneCursor])
            return done == nil
        }
        guard pending else { return nil }

        var report = SiblingStoreAdoption.Report()
        let now = Int(Date().timeIntervalSince1970)
        let tables = try syncRead { db in
            Set(try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table'"))
        }

        // Food: an entry is a foodLog row plus the logEntry row of the same id that dates it.
        if tables.contains("foodLog"), tables.contains("logEntry") {
            let rows = try syncRead { db in
                try Row.fetchAll(db, sql: """
                    SELECT f.*, e.day AS entryDay, e.start AS entryStart, e.amount AS entryAmount,
                           e.unit AS entryUnit
                    FROM foodLog f JOIN logEntry e ON e.id = f.id
                    """)
            }
            var entries: [FoodLogEntry] = []
            for row in rows {
                guard let stored = SiblingStoreAdoption.nutrients(fromJSON: row.soft("nutrients")),
                      let id = SiblingStoreAdoption.copiedId(row),
                      let name: String = row.soft("name"), !name.isEmpty,
                      let day: String = row.soft("entryDay") else { continue }
                let start: Int? = row.soft("entryStart")
                guard let loggedAt = start ?? SiblingStoreAdoption.noon(of: day) else { continue }
                let unit: String? = row.soft("entryUnit")
                let loggedKcal: Double? = unit?.lowercased() == "kcal" ? row.soft("entryAmount") : nil
                let factor = SiblingStoreAdoption.servingsFactor(storedKcal: stored["energy_kcal"],
                                                                 servings: row.soft("servings"), loggedKcal: loggedKcal)
                // Scaled from one serving: the serving weight scales with it, so per 100 g reads the same food.
                let storedGrams: Double? = row.soft("grams")
                let grams = storedGrams.map { $0 * factor }
                let totals = stored.mapValues { $0 * factor }
                let source: String = row.soft("source") ?? ""
                let createdAt: Int = row.soft("createdAt") ?? now
                let entry = FoodLogEntry(
                    id: id, loggedAt: loggedAt, day: day, foodId: nil,
                    name: name, brand: row.soft("brand"), grams: grams, portionLabel: row.soft("serving"),
                    per100g: SiblingStoreAdoption.per100g(totals, grams: grams), totals: totals,
                    origin: SiblingStoreAdoption.entryOrigin(source, hasGrams: grams != nil),
                    createdAt: createdAt, updatedAt: createdAt)
                if Self.isValid(entry) { entries.append(entry) }
            }
            if !entries.isEmpty, try await saveFoodLogEntries(entries) { report.foodEntries = entries.count }
        }

        if tables.contains("foodItem") {
            let rows = try syncRead { try Row.fetchAll($0, sql: "SELECT * FROM foodItem") }
            for row in rows {
                guard let values = SiblingStoreAdoption.nutrients(fromJSON: row.soft("nutrients")),
                      let id = SiblingStoreAdoption.copiedId(row),
                      let name: String = row.soft("name"), !name.isEmpty else { continue }
                let serving = Self.firstSiblingServing(row.soft("servings"))
                // A food is stored per 100 g here; without a serving weight there is nothing to scale by.
                guard let per100g = SiblingStoreAdoption.per100g(values, grams: serving?.grams) else { continue }
                let createdAt: Int = row.soft("createdAt") ?? now
                let food = CustomFood(
                    id: id, name: name, brand: row.soft("brand"), barcode: row.soft("barcode"),
                    servingG: serving?.grams, servingLabel: serving?.label, per100g: per100g,
                    origin: SiblingStoreAdoption.customOrigin(row.soft("source") ?? ""),
                    createdAt: createdAt, updatedAt: createdAt)
                guard try await saveCustomFood(food) else { continue }
                report.customFoods += 1
                if (row.soft("favorite") as Int?) == 1 {
                    try await setFoodFavourite(FoodFavourite(foodId: id, name: food.name, addedAt: createdAt), on: true)
                    report.favourites += 1
                }
            }
        }

        // Weigh-ins: the body log first; a day-log weight only on a day the body log has none.
        var weights: [BodyWeightRow] = []
        var weighedDays = Set<String>()
        if tables.contains("bodyMeasurement") {
            let rows = try syncRead { db in
                try Row.fetchAll(db, sql: "SELECT * FROM bodyMeasurement WHERE kind = 'weight' ORDER BY ts")
            }
            for row in rows {
                guard let id = SiblingStoreAdoption.copiedId(row), let ts: Int = row.soft("ts"),
                      let kg: Double = row.soft("value"), kg.isFinite, kg > 0 else { continue }
                let day = SiblingStoreAdoption.localDay(ts)
                weighedDays.insert(day)
                weights.append(BodyWeightRow(id: id, deviceId: Self.noopWeightSourceId,
                                             day: day, takenAt: ts, weightKg: kg,
                                             source: BodyWeightRow.Source.imported.rawValue, note: row.soft("note")))
            }
        }
        if tables.contains("logEntry") {
            let rows = try syncRead { db in
                try Row.fetchAll(db, sql: "SELECT * FROM logEntry WHERE item = 'weight' AND amount > 0 ORDER BY day")
            }
            for row in rows {
                guard let id = SiblingStoreAdoption.copiedId(row), let day: String = row.soft("day"),
                      !weighedDays.contains(day),
                      let kg = SiblingStoreAdoption.weightKg(amount: row.soft("amount"), unit: row.soft("unit")),
                      let takenAt = (row.soft("start") as Int?) ?? SiblingStoreAdoption.noon(of: day) else { continue }
                weighedDays.insert(day)
                weights.append(BodyWeightRow(id: id, deviceId: Self.noopWeightSourceId,
                                             day: day, takenAt: takenAt, weightKg: kg,
                                             source: BodyWeightRow.Source.imported.rawValue, note: row.soft("note")))
            }
        }
        if !weights.isEmpty { report.weighIns = try await upsertBodyWeights(weights) }

        // The day log: one journal answer per item and day, counts and amounts summed.
        if tables.contains("logEntry") {
            let rows = try syncRead { try Row.fetchAll($0, sql: "SELECT * FROM logEntry ORDER BY day, createdAt") }
            struct Key: Hashable { let day: String; let question: String }
            var answers: [Key: (yes: Bool, amount: Double?, notes: [String])] = [:]
            var order: [Key] = []
            for row in rows {
                guard let item: String = row.soft("item"), let day: String = row.soft("day") else { continue }
                let source: String = row.soft("source") ?? ""
                guard !SiblingStoreAdoption.skippedItems.contains(item),
                      !SiblingStoreAdoption.derivedSources.contains(source) else { continue }
                let key = Key(day: day, question: SiblingStoreAdoption.journalQuestion(forItem: item))
                let answer: Int? = row.soft("answer")
                let amount: Double? = row.soft("amount")
                var current = answers[key] ?? (yes: false, amount: nil, notes: [])
                if answers[key] == nil { order.append(key) }
                current.yes = current.yes || answer.map { $0 != 0 } ?? true
                if let amount, amount.isFinite { current.amount = (current.amount ?? 0) + amount }
                if let note: String = row.soft("note"), !note.isEmpty { current.notes.append(note) }
                answers[key] = current
            }
            if !order.isEmpty {
                report.journalAnswers = try syncWrite { db in
                    var written = 0
                    for key in order {
                        guard let answer = answers[key] else { continue }
                        try db.execute(sql: """
                            INSERT OR IGNORE INTO journal (deviceId, day, question, answeredYes, notes, numericValue)
                            VALUES (?, ?, ?, ?, ?, ?)
                            """, arguments: [SiblingStoreAdoption.journalDeviceId, key.day, key.question,
                                             answer.yes ? 1 : 0,
                                             answer.notes.isEmpty ? nil : answer.notes.joined(separator: "\n"),
                                             answer.amount])
                        written += db.changesCount
                    }
                    return written
                }
            }
        }

        if tables.contains("workoutFeel") {
            let rows = try syncRead { try Row.fetchAll($0, sql: "SELECT * FROM workoutFeel ORDER BY startTs") }
            for row in rows {
                guard let startTs: Int = row.soft("startTs"), let rating: Double = row.soft("rating"),
                      rating.isFinite, (1...10).contains(rating) else { continue }
                let exists = try syncRead { db in
                    try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM trainingSessionRating WHERE workoutStartTs = ?)",
                                      arguments: [startTs]) ?? false
                }
                guard !exists else { continue }
                try await upsertTrainingSessionRating(TrainingSessionRating(
                    id: "session-rpe-\(startTs)", sessionId: nil, workoutStartTs: startTs,
                    ratedAtTs: (row.soft("ts") as Int?) ?? startTs,
                    rpe: rating, sport: nil, source: TrainingSessionRating.manualSource))
                report.effortRatings += 1
            }
        }

        // The app scored its derived rows under its own rules: the recipe starts over, as for a Room store.
        try syncWrite { db in
            try db.execute(sql: """
                INSERT INTO cursors (name, value) VALUES ('noopai:analysisRecipeVersion', 0)
                ON CONFLICT(name) DO UPDATE SET value = 0
                """)
            try db.execute(sql: "DELETE FROM cursors WHERE name = 'noopai:analysisRebuildPosition'")
            try db.execute(sql: """
                INSERT INTO cursors (name, value) VALUES (?, ?)
                ON CONFLICT(name) DO UPDATE SET value = excluded.value
                """, arguments: [SiblingStoreAdoption.doneCursor, now])
        }
        return report
    }

    /// The first serving of a saved food (`[{"label": "1 cup", "grams": 240}]`).
    static func firstSiblingServing(_ json: String?) -> (label: String, grams: Double?)? {
        guard let data = json?.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let first = list.first, let label = first["label"] as? String else { return nil }
        return (label, (first["grams"] as? NSNumber)?.doubleValue)
    }
}

extension Row {
    /// A column as `T`, or nil when it is missing, NULL or of another type. GRDB's own subscripts trap on a value
    /// they cannot convert, and the adoption runs while the store opens.
    fileprivate func soft<T: DatabaseValueConvertible>(_ column: String) -> T? {
        guard let value = self[column] as DatabaseValue? else { return nil }
        return T.fromDatabaseValue(value)
    }
}


extension SiblingStoreAdoption {
    /// The sibling app's day-log catalogue (its 12.2), item id → the question its journal answer is filed under.
    static let itemQuestions: [String: String] = [
        "lateCaffeine": "Did you have caffeine late in the day?", "tea": "Tea", "energyDrink": "Energy drink",
        "alcohol": "Alcohol", "electrolytes": "Electrolytes", "addedSugar": "Added sugar", "dairy": "Dairy",
        "meal": "Meal", "lateMeal": "Did you eat close to bedtime?", "vegetarian": "Vegetarian", "vegan": "Vegan",
        "keto": "Keto", "lowCarb": "Low carb", "glutenFree": "Gluten-free", "dairyFree": "Dairy-free",
        "magnesium": "Did you take magnesium?", "melatonin": "Melatonin", "creatine": "Creatine",
        "fishOil": "Fish oil", "zinc": "Zinc", "calcium": "Calcium", "ashwagandha": "Ashwagandha",
        "turmeric": "Turmeric", "probiotics": "Probiotics", "vitaminA": "Vitamin A", "vitaminB6": "Vitamin B6",
        "vitaminB12": "Vitamin B12", "vitaminC": "Vitamin C", "vitaminD": "Vitamin D", "vitaminE": "Vitamin E",
        "vitaminK": "Vitamin K", "multivitamin": "Multivitamin", "iron": "Iron", "collagen": "Collagen",
        "protein": "Protein", "sauna": "Did you use a sauna?", "iceBath": "Ice bath", "coldShower": "Cold shower",
        "hotTub": "Hot tub", "massage": "Massage", "percussion": "Massage gun", "compression": "Compression",
        "redLight": "Red light", "acupuncture": "Acupuncture", "cupping": "Cupping", "physio": "Physical therapy",
        "stretching": "Stretching", "breathing": "Breathing", "mindfulness": "Mindfulness",
        "talkTherapy": "Talk therapy", "footBath": "Foot bath", "mouthTape": "Mouth tape", "eyeMask": "Eye mask",
        "earPlugs": "Ear plugs", "whiteNoise": "White noise", "nasalStrip": "Nasal strip",
        "coolingMattress": "Cooling mattress", "weightedBlanket": "Weighted blanket", "humidifier": "Humidifier",
        "petInBedroom": "Pet in bedroom", "sharedBed": "Did you share your bed?",
        "deviceInBed": "Did you view a screen in bed?", "readingInBed": "Did you read before bed?", "cpap": "CPAP",
        "blueLightGlasses": "Blue-light glasses", "mood": "Mood", "stress": "Did you feel stressed?",
        "sick": "Did you feel sick or ill?", "fever": "Fever", "injury": "Injury", "allergies": "Seasonal allergies",
        "sleepInterruption": "Woken in the night", "cramps": "Cramps", "pms": "PMS", "pregnant": "Pregnant",
        "travelling": "Travelling", "painMeds": "Pain medicine", "sleepMeds": "Sleep medicine",
        "antiAnxiety": "Anti-anxiety", "adhdMeds": "ADHD medicine", "birthControl": "Birth control",
        "weightLossMeds": "Weight-loss medicine", "tobacco": "Tobacco", "cannabis": "Cannabis", "cbd": "CBD",
        "morningSun": "Morning sunlight", "daylight": "Daylight 20+ min", "naturalWake": "Woke with daylight",
        "artificialWake": "Woke with artificial light", "nap": "Nap", "intimacy": "Intimacy",
    ]
}
