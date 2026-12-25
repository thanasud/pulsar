import Foundation

// JournalBehaviourCatalog.swift — the journal's fixed behaviour catalogue (journal plan 2026-12-07, step 1).
//
// Until now the journal's identity was the QUESTION TEXT: the `journal` table's key, the Insights split and the
// coach all joined on it, so one habit asked in two wordings or two languages read as two habits, and an
// imported question carried no category at all. From here a behaviour has a stable id (`caffeine`,
// `magnesium`, `mood`), a category, a kind and the things it can capture; a wording only ever points at an id
// (`JournalWordingTable`), and the name shown is the id's name in the app language (`JournalBehaviourNames`).
//
// Ids are permanent: never renamed, never reused, because stored events and the wording map hold them. A
// behaviour that is no longer wanted stays in the list and is simply not active.
//
// Analysis migration required: no. Nothing reads this catalogue yet; the reader that changes derived values
// arrives with the recipe bump (AI-40).

/// Where a behaviour is filed in the journal. The raw value is stored and must never change.
public enum JournalBehaviourCategory: String, CaseIterable, Codable, Sendable {
    case drinks
    case food
    case supplements
    case medication
    case sleepEvening
    case movement
    case body
    case mind
    case life
    case cycle
    case other

    /// The order the journal lists categories in. The day check (the three feeling scales) is shown above
    /// all of them on its own, so `mind` here only orders the remaining mind questions.
    public static let displayOrder: [JournalBehaviourCategory] = [
        .drinks, .food, .supplements, .medication, .sleepEvening, .movement, .body, .mind, .life, .cycle, .other,
    ]

    /// Categories whose wordings never leave the device for the coach unless the wearer turns that on.
    public var isCoachPrivateByDefault: Bool { self == .mind || self == .medication || self == .cycle }
}

/// How a behaviour reaches the journal.
public enum JournalBehaviourKind: String, Codable, Sendable {
    /// Something done or taken, logged with an amount, a time or a duration (caffeine, a supplement).
    case logged
    /// A circumstance no source knows, answered yes or no (shared bed, travel).
    case asked
    /// A variant computed from another behaviour's times when they exist (late caffeine); asked otherwise.
    case derived
    /// One of the day check's feeling scales, 1 to 5. Never prefilled.
    case scale
}

/// What a behaviour can capture beyond yes or no. Every behaviour can be answered yes or no.
public struct JournalCaptures: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let amount = JournalCaptures(rawValue: 1 << 0)
    public static let time = JournalCaptures(rawValue: 1 << 1)
    public static let duration = JournalCaptures(rawValue: 1 << 2)
    public static let scale = JournalCaptures(rawValue: 1 << 3)
}

/// The unit an amount is entered and stored in. The raw value is stored.
public enum JournalUnit: String, CaseIterable, Codable, Sendable {
    case mg
    case g
    case ug
    case iu
    case ml
    /// Standard drinks of alcohol, `JournalBehaviourCatalog.gramsPerStandardDrink` grams of ethanol each.
    case drinks
    case minutes

    /// Whether the unit is written as a symbol in every language (mg, g, µg, IU, ml) or needs a translated
    /// word (`JournalBehaviourNames.unitName`).
    public var isSymbol: Bool {
        switch self {
        case .mg, .g, .ug, .iu, .ml, .minutes: return true
        case .drinks: return false
        }
    }

    /// The symbol for a symbol unit.
    public var symbol: String {
        switch self {
        case .mg: return "mg"
        case .g: return "g"
        case .ug: return "µg"
        case .iu: return "IU"
        case .ml: return "ml"
        case .drinks: return "drinks"
        case .minutes: return "min"
        }
    }
}

/// A one-tap amount shortcut ("cup of coffee" = 80 mg caffeine). A shortcut is never a behaviour of its own.
public struct JournalPreset: Hashable, Codable, Sendable {
    /// Stable id, also the key of its name in `JournalBehaviourNames`.
    public let id: String
    public let amount: Double

    public init(id: String, amount: Double) {
        self.id = id
        self.amount = amount
    }
}

/// Where the journal may prefill a behaviour from measured data. The wearer's own answer always wins.
public enum JournalAutoSource: String, CaseIterable, Codable, Sendable {
    case healthCaffeine
    case healthAlcohol
    case mindfulness
    case daylight
    case sexualActivity
    case foodLog
    case workouts
    case hydration
    case breathe
    case strapNaps
    /// Menstrual flow from Apple Health or Health Connect.
    case menstrualFlow
}

/// How a derived behaviour is worked out from another one when its times are known.
public enum JournalDerivation: String, Codable, Sendable {
    /// The last caffeine of the day falls within `lateCaffeineHoursBeforeSleep` of sleep onset.
    case lateCaffeine
    /// Food logged within `lateMealHoursBeforeSleep` of sleep onset.
    case lateMeal
    /// The last drink falls within `lateAlcoholHoursBeforeSleep` of sleep onset.
    case lateAlcohol
    /// A workout ends within `lateWorkoutHoursBeforeSleep` of sleep onset (set from the workouts themselves).
    case lateWorkout
    /// A nap of `longNapMinutes` or more.
    case longNap
}

/// Where a behaviour sits in the day's list.
public enum JournalSection: String, Codable, Sendable {
    case daily
    /// Rarely changes (relationship status, diet type): listed last, prefilled like yesterday.
    case mostlySame
}

/// When the wearer wants to be asked about a behaviour.
public enum JournalAskWhen: String, Codable, Sendable {
    case anyTime
    case evening
    case morning
    case afterWorkout
    case whenItHappens
}

/// Which end of a feeling scale an imported yes/no question stands for.
public enum JournalQualifier: String, Codable, Sendable {
    /// Yes means the scale was at its low end (a low-mood day).
    case low
    /// Yes means the scale was at its high end (a tense day, a day full of energy).
    case high
}

/// One behaviour in the catalogue.
public struct JournalBehaviourDef: Hashable, Sendable, Identifiable {
    public let id: String
    public let category: JournalBehaviourCategory
    public let kind: JournalBehaviourKind
    public let captures: JournalCaptures
    public let unit: JournalUnit?
    public let presets: [JournalPreset]
    public let section: JournalSection
    public let autoSources: [JournalAutoSource]
    public let derivation: JournalDerivation?
    /// SF Symbol name; Android maps it to its own icon set.
    public let symbol: String

    public init(id: String, category: JournalBehaviourCategory, kind: JournalBehaviourKind,
                captures: JournalCaptures = [], unit: JournalUnit? = nil, presets: [JournalPreset] = [],
                section: JournalSection = .daily, autoSources: [JournalAutoSource] = [],
                derivation: JournalDerivation? = nil, symbol: String) {
        self.id = id
        self.category = category
        self.kind = kind
        self.captures = captures
        self.unit = unit
        self.presets = presets
        self.section = section
        self.autoSources = autoSources
        self.derivation = derivation
        self.symbol = symbol
    }

    /// The three day-check scales. They are asked first and never prefilled: a suggested feeling biases how
    /// the wearer rates their own.
    public var isFeeling: Bool { kind == .scale }

    /// Whether "like yesterday" may prefill this behaviour. Everything but the feelings.
    public var allowsYesterdayPrefill: Bool { !isFeeling }

    /// Whether the wearer's answers stay off the coach unless the wearer turns that on.
    public var isCoachPrivateByDefault: Bool {
        category.isCoachPrivateByDefault || JournalBehaviourCatalog.coachPrivateIds.contains(id)
    }
}

/// The catalogue itself.
public enum JournalBehaviourCatalog {

    /// Grams of ethanol in one standard drink. The same figure `FoodScore` uses to turn logged alcohol
    /// into drinks, so the journal and the food score can never disagree on what a drink is.
    public static let gramsPerStandardDrink: Double = 14

    /// Hours before sleep onset after which caffeine counts as late (caffeine's half-life is around five to
    /// six hours, so a dose this close to bed is still largely active at sleep onset).
    public static let lateCaffeineHoursBeforeSleep: Double = 8
    /// Clock fallback for late caffeine when no sleep is known: 14:00.
    public static let lateCaffeineFallbackMinuteOfDay = 14 * 60
    /// Hours before sleep onset within which a meal counts as late.
    public static let lateMealHoursBeforeSleep: Double = 3
    /// Hours before sleep onset within which a drink counts as late: the Sleep Hygiene Index's window for
    /// alcohol, tobacco and caffeine (Mastin et al. 2006).
    public static let lateAlcoholHoursBeforeSleep: Double = 4
    /// Hours before sleep onset within which a workout's end counts as late: the Sleep Hygiene Index asks about
    /// exercise within an hour of bed, and Stutz et al. 2019 found only exercise that close disturbing sleep.
    public static let lateWorkoutHoursBeforeSleep: Double = 1
    /// Minutes from which a nap counts as long: the Sleep Hygiene Index asks about naps of two hours or more.
    public static let longNapMinutes: Double = 120

    /// The three day-check scales, in the order they are asked.
    public static let dayCheck: [String] = ["mood", "tension", "energy"]

    /// Felt scales the wearer may choose besides the day check (owner decision 2026-12-07): rated like the day
    /// check, never prefilled, and read as outcomes only. The day check stays at three.
    public static let feltScales: [String] = ["sleep_quality_felt", "muscle_soreness", "tiredness"]

    /// Every scale the effects read as an outcome: the day check, then the felt scales.
    public static let outcomeScales: [String] = dayCheck + feltScales

    /// The catalogue's generation. A wearer who started on an older one sees "New in the catalogue" once.
    public static let generation = 2

    /// What generation 2 added that the wearer answers (the derived ones are worked out, never asked): the
    /// entries a "New in the catalogue" hint offers to someone who started before (owner decision 2026-12-07).
    public static let newInGeneration2: [String] = [
        "fatty_fish", "takeout", "glycine", "l_theanine", "valerian", "iron", "sleep_medication",
        "busy_late", "todo_list", "warm_bath", "bright_light_evening", "light_while_sleeping", "bedroom_warm",
        "noisy_night", "sleep_mask", "pet_in_bed", "slept_elsewhere", "sleep_quality_felt",
        "breathing", "strength_training", "massage", "muscle_soreness",
        "vaccination", "pain", "allergy_symptoms", "tiredness", "headache", "migraine",
        "went_to_bed_upset", "worried_in_bed", "work_pressure",
        "jet_lag", "high_altitude", "day_off", "night_shift",
        "period", "period_pain", "pms_symptoms", "hormonal_contraception", "hot_flushes",
        "nicotine", "cannabis",
    ]

    /// Single behaviours kept off the coach by default although their category is not.
    public static let coachPrivateIds: Set<String> = ["cannabis"]

    /// Every behaviour, in catalogue order within its category.
    public static let all: [JournalBehaviourDef] = drinks + food + supplements + medication + sleepEvening
        + movement + body + mind + life + cycle + other

    private static let byId: [String: JournalBehaviourDef] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    /// The behaviour with this id, or nil for an id the catalogue does not know (a custom behaviour).
    public static func behaviour(_ id: String) -> JournalBehaviourDef? { byId[id] }

    /// The catalogue behaviours of one category, in catalogue order.
    public static func behaviours(in category: JournalBehaviourCategory) -> [JournalBehaviourDef] {
        all.filter { $0.category == category }
    }

    // MARK: - Drinks

    static let drinks: [JournalBehaviourDef] = [
        .init(id: "caffeine", category: .drinks, kind: .logged, captures: [.amount, .time], unit: .mg,
              presets: [.init(id: "coffee_cup", amount: 80), .init(id: "espresso", amount: 60),
                        .init(id: "tea_cup", amount: 40), .init(id: "cola", amount: 35),
                        .init(id: "energy_drink", amount: 80), .init(id: "pre_workout", amount: 200)],
              autoSources: [.healthCaffeine, .foodLog], symbol: "cup.and.saucer.fill"),
        .init(id: "caffeine_late", category: .drinks, kind: .derived, derivation: .lateCaffeine,
              symbol: "moon.zzz.fill"),
        .init(id: "alcohol", category: .drinks, kind: .logged, captures: [.amount, .time], unit: .drinks,
              presets: [.init(id: "beer_large", amount: 1.4), .init(id: "beer_small", amount: 0.9),
                        .init(id: "wine_glass", amount: 1.0), .init(id: "spirit_shot", amount: 0.9)],
              autoSources: [.healthAlcohol, .foodLog], symbol: "wineglass.fill"),
        // Sources: Sleep Hygiene Index (Mastin et al. 2006), Ebrahim et al. 2013 (alcohol delays dream sleep).
        .init(id: "alcohol_late", category: .drinks, kind: .derived, derivation: .lateAlcohol,
              symbol: "moon.stars.fill"),
        .init(id: "enough_water", category: .drinks, kind: .asked, autoSources: [.hydration],
              symbol: "drop.fill"),
    ]

    // MARK: - Food

    private static func meal(_ id: String, _ symbol: String, derivation: JournalDerivation? = nil,
                             section: JournalSection = .daily, sources: [JournalAutoSource] = [.foodLog],
                             grams: Bool = false) -> JournalBehaviourDef {
        .init(id: id, category: .food, kind: derivation == nil ? .asked : .derived,
              captures: grams ? [.amount] : [], unit: grams ? .g : nil, section: section,
              autoSources: sources, derivation: derivation, symbol: symbol)
    }

    static let food: [JournalBehaviourDef] = [
        meal("breakfast", "sunrise.fill"),
        meal("lunch", "sun.max.fill"),
        meal("dinner", "sunset.fill"),
        meal("late_meal", "moon.fill", derivation: .lateMeal),
        meal("meals_daytime", "clock.fill"),
        meal("snacks", "takeoutbag.and.cup.and.straw.fill"),
        meal("cravings", "flame.fill", sources: []),
        meal("intermittent_fasting", "timer"),
        meal("keto", "leaf.fill", section: .mostlySame, sources: []),
        meal("fruit_veg", "carrot.fill"),
        meal("fibre", "leaf.arrow.triangle.circlepath"),
        meal("dairy", "drop.triangle.fill"),
        meal("meat", "fork.knife"),
        meal("added_sugar", "birthday.cake.fill"),
        meal("avoided_processed", "checkmark.seal.fill"),
        meal("counted_calories", "list.number"),
        meal("protein", "bolt.fill", grams: true),
        meal("fat", "circle.hexagongrid.fill", grams: true),
        meal("carbs", "square.stack.3d.up.fill", grams: true),
        meal("takeout", "bag.fill", sources: []),
        // Source: Hansen et al. 2014, J Clin Sleep Med (fatty fish, sleep and HRV).
        meal("fatty_fish", "fish.fill"),
    ]

    // MARK: - Supplements

    private static func supplement(_ id: String, _ unit: JournalUnit?, _ presets: [Double],
                                   time: Bool = false) -> JournalBehaviourDef {
        var captures: JournalCaptures = unit == nil ? [] : [.amount]
        if time { captures.insert(.time) }
        let format: (Double) -> String = { $0 == $0.rounded() ? String(Int($0)) : String($0) }
        return .init(id: id, category: .supplements, kind: .logged, captures: captures, unit: unit,
                     presets: presets.map { .init(id: "\(id)_\(format($0))", amount: $0) },
                     symbol: "pills.fill")
    }

    static let supplements: [JournalBehaviourDef] = [
        supplement("magnesium", .mg, [200, 300, 400]),
        supplement("zinc", .mg, [10, 25]),
        supplement("vitamin_d", .iu, [1000, 2000, 4000]),
        supplement("multivitamin", nil, []),
        supplement("fish_oil", .g, [1, 2, 3]),
        supplement("creatine", .g, [3, 5]),
        supplement("probiotic", nil, []),
        supplement("melatonin", .mg, [0.5, 1, 3], time: true),
        supplement("ashwagandha", .mg, [300, 600]),
        supplement("rhodiola", .mg, [200, 400]),
        supplement("cbd", .mg, [10, 25], time: true),
        // Yamadera et al. 2007 (3 g before bed).
        supplement("glycine", .g, [3], time: true),
        // Bulman et al. 2025, Sleep Med Rev (meta-analysis).
        supplement("l_theanine", .mg, [200, 400], time: true),
        // Bent et al. 2006, Am J Med (meta-analysis).
        supplement("valerian", .mg, [300, 600], time: true),
        // Vaucher et al. 2012, CMAJ (fatigue with low ferritin).
        supplement("iron", .mg, [14, 80]),
    ]

    // MARK: - Medication

    static let medication: [JournalBehaviourDef] = [
        .init(id: "adhd_medication", category: .medication, kind: .logged, captures: [.amount, .time], unit: .mg,
              symbol: "cross.case.fill"),
        .init(id: "pain_relief", category: .medication, kind: .logged, captures: [.amount, .time], unit: .mg,
              presets: [.init(id: "pain_relief_200", amount: 200), .init(id: "pain_relief_400", amount: 400)],
              symbol: "cross.case.fill"),
        // Consensus Sleep Diary, expanded (Carney et al. 2012): medication or substance taken to sleep.
        .init(id: "sleep_medication", category: .medication, kind: .logged, captures: [.time],
              symbol: "bed.double.circle.fill"),
    ]

    // MARK: - Sleep and evening

    static let sleepEvening: [JournalBehaviourDef] = [
        .init(id: "screen_in_bed", category: .sleepEvening, kind: .asked, symbol: "iphone"),
        .init(id: "read_in_bed", category: .sleepEvening, kind: .asked, symbol: "book.fill"),
        .init(id: "sleep_sounds", category: .sleepEvening, kind: .asked, symbol: "speaker.wave.2.fill"),
        .init(id: "earplugs", category: .sleepEvening, kind: .asked, symbol: "ear.fill"),
        .init(id: "shared_bed", category: .sleepEvening, kind: .asked, symbol: "bed.double.fill"),
        .init(id: "sexual_activity", category: .sleepEvening, kind: .asked, autoSources: [.sexualActivity],
              symbol: "heart.fill"),
        // Sources for the rest: docs/fork/research/journal-catalogue.md. SHI = Sleep Hygiene Index.
        .init(id: "busy_late", category: .sleepEvening, kind: .asked, symbol: "laptopcomputer"), // SHI
        .init(id: "todo_list", category: .sleepEvening, kind: .asked, symbol: "checklist"), // Scullin 2018
        .init(id: "warm_bath", category: .sleepEvening, kind: .asked, symbol: "bathtub.fill"), // Haghayegh 2019
        .init(id: "bright_light_evening", category: .sleepEvening, kind: .asked, symbol: "lightbulb.max.fill"), // Gooley 2011
        .init(id: "light_while_sleeping", category: .sleepEvening, kind: .asked, symbol: "lamp.desk.fill"), // Mason 2022
        .init(id: "bedroom_warm", category: .sleepEvening, kind: .asked, symbol: "thermometer.sun.fill"), // Okamoto-Mizuno 2012
        .init(id: "noisy_night", category: .sleepEvening, kind: .asked, symbol: "speaker.wave.3.fill"), // Basner 2018
        .init(id: "sleep_mask", category: .sleepEvening, kind: .asked, symbol: "eye.slash.fill"), // Hu 2010
        .init(id: "pet_in_bed", category: .sleepEvening, kind: .asked, symbol: "pawprint.fill"), // Patel 2017
        .init(id: "slept_elsewhere", category: .sleepEvening, kind: .asked, symbol: "suitcase.fill"), // Tamaki 2016
        // Felt sleep quality: Consensus Sleep Diary, Hooper wellness ratings.
        .init(id: "sleep_quality_felt", category: .sleepEvening, kind: .scale, captures: [.scale],
              symbol: "star.fill"),
    ]

    // MARK: - Movement and recovery

    private static func minutes(_ id: String, _ symbol: String, time: Bool = false,
                                sources: [JournalAutoSource] = []) -> JournalBehaviourDef {
        .init(id: id, category: .movement, kind: .logged, captures: time ? [.duration, .time] : [.duration],
              unit: .minutes, autoSources: sources, symbol: symbol)
    }

    static let movement: [JournalBehaviourDef] = [
        minutes("zone2", "figure.run", sources: [.workouts]),
        minutes("stretching", "figure.flexibility", sources: [.workouts]),
        minutes("sauna", "flame.fill", time: true, sources: [.workouts]),
        minutes("cold_exposure", "snowflake"),
        minutes("hyperbaric", "circle.circle.fill"),
        minutes("meditation", "brain.head.profile", sources: [.mindfulness]),
        // Slow paced breathing is its own entry: it has its own evidence on heart rate variability, apart from
        // meditation (owner decision 2026-12-07). NOOP's breathing session fills it.
        minutes("breathing", "wind", sources: [.breathe]),
        minutes("outdoors", "tree.fill", sources: [.daylight]),
        .init(id: "morning_light", category: .movement, kind: .asked, autoSources: [.daylight],
              symbol: "sun.horizon.fill"),
        minutes("nap", "powersleep", time: true, sources: [.strapNaps]),
        // Sleep Hygiene Index: naps of two hours or more.
        .init(id: "nap_long", category: .movement, kind: .derived, derivation: .longNap, symbol: "zzz"),
        // Kovacevic et al. 2018, Sleep Med Rev.
        minutes("strength_training", "dumbbell.fill", sources: [.workouts]),
        // Sleep Hygiene Index (exercise within an hour of bed); Stutz et al. 2019, Sports Med.
        .init(id: "late_workout", category: .movement, kind: .derived, autoSources: [.workouts],
              derivation: .lateWorkout, symbol: "figure.run.circle.fill"),
        // Davis et al. 2020 (soreness and flexibility); covers foam rolling.
        minutes("massage", "hand.raised.fill", sources: [.workouts]),
        // Hooper wellness ratings: muscle soreness, as a felt scale.
        .init(id: "muscle_soreness", category: .movement, kind: .scale, captures: [.scale],
              symbol: "figure.cooldown"),
    ]

    // MARK: - Body and health

    static let body: [JournalBehaviourDef] = [
        .init(id: "sick", category: .body, kind: .asked, symbol: "thermometer.medium"),
        .init(id: "bloating", category: .body, kind: .asked, symbol: "circle.dotted"),
        .init(id: "palpitations", category: .body, kind: .asked, symbol: "waveform.path.ecg"),
        .init(id: "headache", category: .body, kind: .asked, symbol: "bandage.fill"),
        .init(id: "migraine", category: .body, kind: .asked, symbol: "exclamationmark.triangle.fill"),
        .init(id: "vaccination", category: .body, kind: .asked, symbol: "syringe.fill"), // Quer 2022
        .init(id: "pain", category: .body, kind: .asked, symbol: "bolt.trianglebadge.exclamationmark.fill"), // Finan 2013
        .init(id: "allergy_symptoms", category: .body, kind: .asked, symbol: "allergens.fill"), // Léger 2006
        // Hooper wellness ratings: fatigue, as a felt scale.
        .init(id: "tiredness", category: .body, kind: .scale, captures: [.scale], symbol: "battery.25percent"),
    ]

    // MARK: - Mind and mood

    private static func feeling(_ id: String, _ symbol: String) -> JournalBehaviourDef {
        .init(id: id, category: .mind, kind: .scale, captures: [.scale], symbol: symbol)
    }

    private static func mindAsked(_ id: String, _ symbol: String,
                                  section: JournalSection = .daily) -> JournalBehaviourDef {
        .init(id: id, category: .mind, kind: .asked, section: section, symbol: symbol)
    }

    static let mind: [JournalBehaviourDef] = [
        feeling("mood", "face.smiling"),
        feeling("tension", "waveform"),
        feeling("energy", "bolt.heart.fill"),
        mindAsked("emotionally_stable", "figure.mind.and.body"),
        mindAsked("motivated", "flag.fill"),
        mindAsked("goal_progress", "chart.line.uptrend.xyaxis"),
        mindAsked("challenges", "mountain.2.fill"),
        mindAsked("learned_something", "lightbulb.fill"),
        mindAsked("gratitude", "hands.sparkles.fill"),
        mindAsked("wrote_thoughts", "pencil.and.scribble"),
        mindAsked("therapy", "person.2.fill"),
        mindAsked("life_in_control", "steeringwheel", section: .mostlySame),
        mindAsked("optimism", "sun.max", section: .mostlySame),
        mindAsked("enough_resources", "square.stack.fill", section: .mostlySame),
        mindAsked("went_to_bed_upset", "cloud.rain.fill"), // Sleep Hygiene Index
        mindAsked("worried_in_bed", "bubble.left.and.exclamationmark.bubble.right.fill"), // Sleep Hygiene Index
        // Järvelin-Pasanen et al. 2018: a circumstance (a deadline, a conflict), not the tension scale's feeling.
        mindAsked("work_pressure", "briefcase.fill"),
    ]

    // MARK: - Life and surroundings

    static let life: [JournalBehaviourDef] = [
        .init(id: "social_contact", category: .life, kind: .asked, symbol: "person.3.fill"),
        .init(id: "social_life", category: .life, kind: .asked, section: .mostlySame, symbol: "person.2.wave.2.fill"),
        .init(id: "home_office", category: .life, kind: .asked, symbol: "house.fill"),
        .init(id: "travel", category: .life, kind: .asked, symbol: "car.fill"),
        .init(id: "single", category: .life, kind: .asked, section: .mostlySame, symbol: "person.fill"),
        .init(id: "jet_lag", category: .life, kind: .asked, symbol: "airplane"), // Roach and Sargent 2019
        .init(id: "high_altitude", category: .life, kind: .asked, symbol: "mountain.2.fill"), // Patrician 2024
        .init(id: "day_off", category: .life, kind: .asked, symbol: "calendar.badge.checkmark"), // Wittmann 2006
        .init(id: "night_shift", category: .life, kind: .asked, symbol: "moon.circle.fill"), // Åkerstedt 1998
    ]

    // MARK: - Cycle

    // Baker and Lee 2018 (sleep across the cycle), Schmalenberger et al. 2019 (HRV across the cycle), Kravitz
    // et al. 2008 (hot flushes in the menopausal transition).
    static let cycle: [JournalBehaviourDef] = [
        .init(id: "period", category: .cycle, kind: .asked, autoSources: [.menstrualFlow], symbol: "drop.circle.fill"),
        .init(id: "period_pain", category: .cycle, kind: .asked, symbol: "waveform.path"),
        .init(id: "pms_symptoms", category: .cycle, kind: .asked, symbol: "cloud.fill"),
        .init(id: "hormonal_contraception", category: .cycle, kind: .asked, section: .mostlySame,
              symbol: "pills.circle.fill"),
        .init(id: "hot_flushes", category: .cycle, kind: .asked, symbol: "thermometer.high"),
    ]

    // MARK: - Substances

    static let other: [JournalBehaviourDef] = [
        // Jaehne et al. 2012; Sleep Hygiene Index (tobacco within four hours of bed).
        .init(id: "nicotine", category: .other, kind: .logged, captures: [.time], symbol: "smoke.fill"),
        // Kesner and Lovinger 2020. Kept off the coach by default (`coachPrivateIds`).
        .init(id: "cannabis", category: .other, kind: .logged, captures: [.time], symbol: "leaf.circle.fill"),
    ]
}
