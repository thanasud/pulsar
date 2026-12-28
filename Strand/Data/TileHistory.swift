import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

/// The measures Today's tile gallery offers, in its order, and the source each one is READ from.
///
/// One table, because a tile's history must not be fetched from different places on the two phones. Until
/// 2026-11-19 the iPhone carried this list with its sources in `ForgeWidgetMeasures` while Android asked for
/// every measure under the strap's source, so its weight tile read an empty series and its two-column form
/// silently fell back to the usual-and-range line: "Weighed today · ±0,0 kg this week" on one phone and no
/// line at all on the other, from the same data.
///
/// Pure data. Analysis migration required: no.
enum TileMeasures {

    /// The catalogue's own groups, which the gallery now shows as sections (owner, 2026-11-18). A list of
    /// twenty-odd measures in one run is a list nobody reads to the end.
    enum Section: String, CaseIterable, Sendable {
        case charge, rest, effort, heart, body, food, mind
    }

    /// Catalogue key, preferred source and the section it is offered under, in the gallery's order.
    ///
    /// Charge, Effort and Rest lead their own sections and are only ever drawn across the whole row, since
    /// the three rings above already say today's number.
    static let all: [(key: String, source: String, section: Section)] = [
        ("recovery", MetricResolver.whoopSource, .charge),

        ("sleep_performance", MetricResolver.whoopSource, .rest),
        ("sleep_total_min", MetricResolver.whoopSource, .rest),
        ("sleep_debt_min", MetricResolver.whoopSource, .rest),

        ("strain", MetricResolver.whoopSource, .effort),
        ("steps", MetricResolver.whoopSource, .effort),
        ("active_kcal", MetricResolver.appleHealthSource, .effort),
        ("hr_zones13_min", MetricResolver.whoopSource, .effort),
        ("hr_zones45_min", MetricResolver.whoopSource, .effort),

        ("hrv", MetricResolver.whoopSource, .heart),
        ("rhr", MetricResolver.whoopSource, .heart),
        ("spo2", MetricResolver.whoopSource, .heart),
        ("resp_rate", MetricResolver.whoopSource, .heart),
        // The measured VO₂max (`MeasuredVO2`), never NOOP's estimate; a tile saved with the estimate's key reads
        // this one (`MeasuredVO2.headlineKey`).
        ("vo2max", MetricResolver.appleHealthSource, .heart),
        ("stress", MetricResolver.whoopSource, .heart),

        ("weight", "noop-weight", .body),
        ("body_fat", MetricResolver.appleHealthSource, .body),
        ("lean_mass", MetricResolver.appleHealthSource, .body),
        ("skin_temp", MetricResolver.whoopSource, .body),
        // One age heads anything (Training Load plan Q32): AgeLess, its own card. Fitness age and body age join the
        // fitness profile later and stay in the Lab until then; a saved tile of either becomes the AgeLess card
        // (`retiredAgeKeys`).
        ("vitality", MetricResolver.whoopSource, .body),

        // The two nutrition keys name a lane here only for the route they open; what they SHOW is
        // resolved for every reader in `NutritionReads` (Apple Health, an import, the food log, a typed
        // correction), so the tile cannot hold different days from the Food page.
        ("calories_in", "nutrition-csv", .food),
        // The one macro with a goal of its own in the core, so the only one worth a tile beside the
        // Nutrition card (owner, 2026-11-18).
        ("protein_g", "nutrition-csv", .food),

        ("mood", "noop-mood", .mind),
    ]

    /// Which colour a measure is drawn in, NAMED rather than coloured.
    ///
    /// Each phone keeps its own palette and its own way of resolving a colour; which measure gets which
    /// colour is one decision, and it belongs here. The two tables had drifted apart: the iPhone drew
    /// Charge, Effort and Rest in the plain accent blue because its table never listed them, and protein
    /// blue where Android drew it in the energy colour; Android drew the weight and the skin temperature
    /// in the sleep violet where the iPhone used amber. Four measures, two phones, one account
    /// (2026-11-19).
    ///
    /// Unlisted falls to `rest`, which is what Android's table already did.
    enum Tint: String, Sendable, CaseIterable {
        case charge, effort, rest, cyan, rose, amber, energy
    }

    /// Measures whose saved Today tile becomes the AgeLess card (Q32): one age heads anything.
    static let retiredAgeKeys: Set<String> = ["fitness_age", "body_age"]

    static func tint(forKey key: String) -> Tint {
        switch key {
        case "recovery", "steps", "vo2max", "vo2max_est": return .charge
        case "strain", "stress": return .effort
        case "sleep_performance", "sleep_total_min", "sleep_debt_min": return .rest
        case "hrv", "spo2", "mood": return .cyan
        case "rhr", "resp_rate", "hr_zones13_min", "hr_zones45_min": return .rose
        case "weight", "skin_temp", "body_fat", "lean_mass": return .amber
        case "active_kcal", "calories_in", "protein_g": return .energy
        default: return .rest
        }
    }

    /// The keys alone, in the same order.
    static var keys: [String] { all.map(\.key) }

    /// The source a key is read from, the strap's for anything the gallery does not name.
    static func source(forKey key: String) -> String {
        all.first { $0.key == key }?.source ?? MetricResolver.whoopSource
    }

    /// How far back a tile reads, decided here so both phones hold the same history in their hands.
    ///
    /// Sixty days covers the thirty a tile draws plus the thirty its change chip is read against. Four
    /// measures need a year instead: VO2max, the fitness age and the two body ages move too slowly for a
    /// month to show anything, and their own row-wide form is a year (owner, 2026-11-19). Reading them over
    /// sixty days was why their wider forms could say nothing about a change at all.
    static func windowDays(forKey key: String) -> Int {
        ["vo2max", "vo2max_est", "fitness_age", "vitality", "body_age"].contains(key) ? 365 : 60
    }
}

/// One measure's history as a Today tile reads it: the days it has, oldest first, and the scale they are on
/// where that is a question.
struct TileHistory: Sendable {
    let days: [String]
    let values: [Double]
    /// Which of skin temperature's two scales these values are on, nil for every other measure.
    let skinKind: SkinTempDisplay.Kind?

    init(days: [String], values: [Double], skinKind: SkinTempDisplay.Kind? = nil) {
        self.days = days; self.values = values; self.skinKind = skinKind
    }

    var points: [MeasureFacts.Point] {
        zip(days, values).map { MeasureFacts.Point(day: $0, value: $1) }
    }

    static let none = TileHistory(days: [], values: [])
}

extension StoreReader {

    /// Read a tile's history for `key`, by the route that measure needs.
    ///
    /// Three measures do not come from the plain Explore read, and each is a case where reading the stored
    /// column instead prints a plausible figure that is not the one the rest of the app shows:
    ///
    /// - **Steps** go through the app's one step resolver and the source the wearer chose (`StepsSource`),
    ///   the same read the steps page, the rolling tile and AgeLess use. The stored `steps` column alone is
    ///   the strap's count, so a phone-steps wearer would see a different total on Today than on the steps
    ///   page.
    /// - **Skin temperature** is bimodal: one column holds a wrist temperature from an import and a
    ///   baseline move from the computed pipeline (#1705), so the pair is read per night and reduced to the
    ///   newest night's scale. Averaging across the two is arithmetic on two scales and looks entirely
    ///   plausible.
    /// - **Weight** is the merged daily series the Weight page uses (`WeightSeries.series`): a typed weigh-in
    ///   and a newer scale reading on another day both count, newest last. The first source with any days
    ///   would hide the newer one.
    /// - Everything else takes its gallery source, then any other catalogue source of the same measure that
    ///   has days, which is how a measure only an import carries still fills its tile.
    ///
    /// - **VO₂max** is the measured value only (`MeasuredVO2`: the entered test while it counts, else Apple Health,
    ///   else Health Connect), as the line of the source that heads it. NOOP's estimate never fills a tile, and a
    ///   tile saved with the estimate's key reads the measured one. No measurement is an empty history, which the
    ///   tile words as "no measurement yet".
    func tileHistory(key requested: String, from: String, to: String, dailyRows: [DailyMetric],
                     suppressedSleepWakeDays: Set<String>,
                     skinTempPrefer: SkinTempDisplay.Kind = .absolute,
                     manualVO2: (day: String, value: Double)? = nil) async -> TileHistory {
        let key = MeasuredVO2.headlineKey(requested)
        if key == MeasuredVO2.measuredKey {
            func points(_ source: String) async -> [(day: String, value: Double)] {
                await exploreSeries(key: key, source: source, from: CycleSnapshot.add(-365, to: from) ?? from, to: to,
                                    dailyRows: [], suppressedSleepWakeDays: [])
                    .map { (day: $0.day, value: $0.value) }
            }
            let apple = await points(MetricResolver.appleHealthSource)
            let healthConnect = await points(MetricResolver.healthConnectSource)
            let tests = FitnessFieldTests.stored()
            let reading = MeasuredVO2.resolve(manual: manualVO2, appleHealth: apple, healthConnect: healthConnect,
                                              strapTests: tests, through: to)
            let line = MeasuredVO2.line(for: reading, appleHealth: apple, strapTests: tests,
                                        healthConnect: healthConnect, through: to)
            // The window's readings, and the headline itself even when it was measured before the window opened.
            let shown = line.filter { $0.day >= from }
            let kept = shown.isEmpty ? Array(line.suffix(1)) : shown
            return TileHistory(days: kept.map(\.day), values: kept.map(\.value))
        }
        if key == "steps" {
            let points = await MetricResolver.resolvedSteps(store: store, actualWhoopSource: activeDeviceId,
                                                            from: from, to: to).points
            return TileHistory(days: points.map(\.day), values: points.map(\.value))
        }
        if key == "weight" {
            let points = await WeightSeries.series(reader: self, from: from, to: to)
            guard !points.isEmpty else { return .none }
            return TileHistory(days: points.map(\.day), values: points.map(\.value))
        }
        if key == "skin_temp" {
            let readings = dailyRows
                .filter { $0.day >= from && $0.day <= to }
                .sorted { $0.day < $1.day }
                .compactMap { row -> (day: String, reading: SkinTempDisplay.Reading)? in
                    SkinTempDisplay.leadReading(absC: row.skinTempC, devC: row.skinTempDevC,
                                                prefer: skinTempPrefer).map { (row.day, $0) }
                }
            // The newest night decides the scale and the older nights on the other one are dropped rather
            // than mixed in: the kind is KNOWN here instead of guessed from how large the number looks.
            guard let kind = readings.last?.reading.kind else { return .none }
            let kept = readings.filter { $0.reading.kind == kind }
            return TileHistory(days: kept.map(\.day), values: kept.map(\.reading.value), skinKind: kind)
        }
        var sources = [TileMeasures.source(forKey: key)]
        sources += MetricCatalog.all.filter { $0.key == key && !sources.contains($0.source) }.map { $0.source }
        for source in sources {
            let series = await exploreSeries(key: key, source: source, from: from, to: to,
                                            dailyRows: dailyRows,
                                            suppressedSleepWakeDays: suppressedSleepWakeDays)
            if !series.isEmpty {
                return TileHistory(days: series.map { $0.day }, values: series.map { $0.value })
            }
        }
        return .none
    }
}
