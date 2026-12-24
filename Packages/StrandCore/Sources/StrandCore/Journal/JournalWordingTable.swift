import Foundation

// JournalWordingTable.swift — known journal question wordings, each pointed at a catalogue behaviour.
//
// A WHOOP export carries its journal as question text in the export language, and NOOP's own starter
// questions were English text too. This table is how those wordings find their behaviour id without anyone
// sorting them by hand. It holds wordings only: the questions as a WHOOP export spells them (collected from
// real exports, never from the WHOOP app; German, English and Spanish so far) and NOOP's own ten starter questions. A wording the table does not
// know is left for the journal's tidy-up, where the wearer (or the coach, when it is on) maps it once.
//
// Matching is on `JournalRead.normalize` (whitespace collapsed, lower case), the same key the journal has
// always folded on, so a trailing newline or a capital letter never makes a second behaviour.
//
// Analysis migration required: no. Nothing reads this table yet; the reader arrives with AI-40.

/// Where one known wording points.
public struct JournalWordingTarget: Hashable, Sendable {
    public let behaviourId: String
    /// For a yes/no question folded into a feeling scale: which end of the scale a yes stands for.
    public let qualifier: JournalQualifier?

    public init(_ behaviourId: String, _ qualifier: JournalQualifier? = nil) {
        self.behaviourId = behaviourId
        self.qualifier = qualifier
    }
}

/// The known wordings.
public enum JournalWordingTable {

    /// The behaviour a wording stands for, or nil when the table does not know it.
    public static func target(for wording: String) -> JournalWordingTarget? {
        byNormalized[JournalRead.normalize(wording)]
    }

    /// Every known wording, as written, with its target. Used by the tests and by the tidy-up to show which
    /// wordings were matched automatically.
    public static let entries: [(wording: String, target: JournalWordingTarget)] = noopStarters + whoopGerman
        + whoopEnglish + whoopSpanish

    private static let byNormalized: [String: JournalWordingTarget] = {
        var map: [String: JournalWordingTarget] = [:]
        for entry in entries { map[JournalRead.normalize(entry.wording)] = entry.target }
        return map
    }()

    /// NOOP's own starter questions (`JournalCatalog.starterQuestions` in the app), English.
    static let noopStarters: [(wording: String, target: JournalWordingTarget)] = [
        ("Did you drink any alcohol?", .init("alcohol")),
        ("Did you have caffeine late in the day?", .init("caffeine_late")),
        ("Did you view a screen in bed?", .init("screen_in_bed")),
        ("Did you eat close to bedtime?", .init("late_meal")),
        ("Did you feel stressed?", .init("tension", .high)),
        ("Did you use a sauna?", .init("sauna")),
        ("Did you share your bed?", .init("shared_bed")),
        ("Did you feel sick or ill?", .init("sick")),
        ("Did you take magnesium?", .init("magnesium")),
        ("Did you read before bed?", .init("read_in_bed")),
    ]

    /// The journal questions of a German WHOOP export.
    static let whoopGerman: [(wording: String, target: JournalWordingTarget)] = [
        // Drinks
        ("Koffein konsumiert?", .init("caffeine")),
        ("Alkohol konsumiert?", .init("alcohol")),
        ("Genug Wasser getrunken?", .init("enough_water")),
        // Food
        ("Gefrühstückt?", .init("breakfast")),
        ("Zu Mittag gegessen?", .init("lunch")),
        ("Schon zu Abend gegessen?", .init("dinner")),
        ("Kurz vor dem Schlafengehen noch etwas gegessen?", .init("late_meal")),
        ("Hast du alle deine Mahlzeiten tagsüber eingenommen?", .init("meals_daytime")),
        ("Zwischen den Mahlzeiten Snacks gegessen?", .init("snacks")),
        ("Hast du Heißhungerattacken erlebt?", .init("cravings")),
        ("Intermittierendes Fasten befolgt?", .init("intermittent_fasting")),
        ("Ketogen ernährt?", .init("keto")),
        ("Obst und/oder Gemüse konsumiert?", .init("fruit_veg")),
        ("Verzehrte Ballaststoffe?", .init("fibre")),
        ("Milchprodukte konsumiert?", .init("dairy")),
        ("Fleisch konsumiert?", .init("meat")),
        ("Zusätzlichen Zucker konsumiert?", .init("added_sugar")),
        ("Verarbeitete Lebensmittel vermieden?", .init("avoided_processed")),
        ("Deine Kalorien gezählt?", .init("counted_calories")),
        ("Eiweiß eingenommen?", .init("protein")),
        ("Fett zu dir genommen?", .init("fat")),
        ("Kohlenhydrate zu dir genommen?", .init("carbs")),
        // Supplements
        ("Magnesium eingenommen?", .init("magnesium")),
        ("Ein Magnesiumpräparat eingenommen?", .init("magnesium")),
        ("Ein Zinkpräparat eingenommen?", .init("zinc")),
        ("Vitamin D eingenommen?", .init("vitamin_d")),
        ("Ein Multivitamin eingenommen?", .init("multivitamin")),
        ("Fischöl eingenommen?", .init("fish_oil")),
        ("Kreatin eingenommen?", .init("creatine")),
        ("Probiotikum eingenommen?", .init("probiotic")),
        ("Ein Melatoninpräparat eingenommen?", .init("melatonin")),
        ("Ashwaganda eingenommen?", .init("ashwagandha")),
        ("Hast du Rhodiola-Rosea-Extrakt eingenommen?", .init("rhodiola")),
        ("CBD-Öl verwendet?", .init("cbd")),
        // Medication
        ("AD(H)D-Medikamente eingenommen?", .init("adhd_medication")),
        // Sleep and evening
        ("Im Bett auf ein Gerät mit Bildschirm geschaut?", .init("screen_in_bed")),
        ("im Bett gelesen (kein Gerät mit Bildschirm)?", .init("read_in_bed")),
        ("Während des Schlafens Geräusche angehört?", .init("sleep_sounds")),
        ("Zum Schlafen Ohrstöpsel getragen?", .init("earplugs")),
        ("Masturbiert?", .init("sexual_activity")),
        // Movement and recovery
        ("Cardio in Zone 2 gemacht?", .init("zone2")),
        ("Hast du Zeit mit Dehnübungen verbracht?", .init("stretching")),
        ("Eine kalte Dusche genommen?", .init("cold_exposure")),
        ("Hast du eine Überdruckkammer benutzt?", .init("hyperbaric")),
        ("Meditiert?", .init("meditation")),
        ("Zeit im Freien verbracht?", .init("outdoors")),
        ("Beim Aufwachen direktes Sonnenlicht gesehen?", .init("morning_light")),
        // Body and health
        ("Dich krank gefühlt?", .init("sick")),
        ("Hast du derzeit COVID-19-Symptome?", .init("sick")),
        ("Blähungen gehabt?", .init("bloating")),
        ("Hattest du heute Herzklopfen?", .init("palpitations")),
        // Mind and mood: feelings fold into the day-check scales
        ("Depressiv oder deprimiert gefühlt?", .init("mood", .low)),
        ("Unter Stress gestanden?", .init("tension", .high)),
        ("Mich nervös oder ängstlich gefühlt?", .init("tension", .high)),
        ("Hast du dich gereizt gefühlt?", .init("tension", .high)),
        ("Den ganzen Tag über voller Energie gefühlt?", .init("energy", .high)),
        ("Dich erholt gefühlt?", .init("energy", .high)),
        ("Emotional und mental stabil gefühlt?", .init("emotionally_stable")),
        ("Hast du dich motiviert gefühlt?", .init("motivated")),
        ("Gefühl der Zielstrebigkeit gehabt?", .init("motivated")),
        ("Haben du bei einem wichtigen Ziel Fortschritte gemacht?", .init("goal_progress")),
        ("Hattest du Herausforderungen?", .init("challenges")),
        ("Etwas Interessantes oder Wichtiges gelernt?", .init("learned_something")),
        ("Dankbarkeit ausgedrückt?", .init("gratitude")),
        ("Deine Gedanken aufgeschrieben?", .init("wrote_thoughts")),
        ("Eine Therapie-Sitzung gehabt?", .init("therapy")),
        ("Das Gefühl gehabt, dein Leben im Griff zu haben?", .init("life_in_control")),
        ("Schaust du generell positiv in die Zukunft?", .init("optimism")),
        ("Das Gefühl gehabt, dass du über die Ressourcen/Fähigkeiten verfügst, die du brauchst, um deine täglichen Ziele zu erreichen?",
         .init("enough_resources")),
        // Life and surroundings
        ("Kontakt mit Familie oder Freunden gehabt?", .init("social_contact")),
        ("Das Gefühl gehabt, ein erfülltes Sozialleben zu haben?", .init("social_life")),
        ("Im Home Office gearbeitet?", .init("home_office")),
        ("Bist du mit dem Auto oder dem Zug gereist?", .init("travel")),
        ("Single?", .init("single")),
    ]

    /// Journal questions of an English WHOOP export: the question texts of the export a user attached to
    /// ryanbr/noop#631 (texts only, no answers kept).
    static let whoopEnglish: [(wording: String, target: JournalWordingTarget)] = [
        ("Have any alcoholic drinks?", .init("alcohol")),
        ("Consumed caffeine?", .init("caffeine")),
        ("Ate food close to bedtime?", .init("late_meal")),
        ("Ate takeout?", .init("takeout")),
        ("Consumed protein?", .init("protein")),
        ("Consumed meat?", .init("meat")),
        ("Spend time outdoors?", .init("outdoors")),
        ("Travelled in a car or train?", .init("travel")),
        ("Engaged in sexual activity?", .init("sexual_activity")),
        ("Experienced a headache?", .init("headache")),
        ("Experienced a migraine?", .init("migraine")),
    ]

    /// Journal questions of a Spanish WHOOP export: the question texts of the anonymised test export in the
    /// public whoop-lab project (Stebandido77/whoop-lab, MIT), texts only.
    static let whoopSpanish: [(wording: String, target: JournalWordingTarget)] = [
        ("¿Consumiste cafeína?", .init("caffeine")),
        ("¿Pasaste tiempo estirándote?", .init("stretching")),
        ("¿Lees (sin pantalla) mientras estás en la cama?", .init("read_in_bed")),
        ("¿Pasas tiempo al aire libre?", .init("outdoors")),
        ("¿Escribiste tus pensamientos en un diario?", .init("wrote_thoughts")),
        ("¿Practicaste la respiración?", .init("breathing")),
    ]
}
