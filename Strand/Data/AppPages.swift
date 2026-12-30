import Foundation

/// The app's pages, once for both phones: what each is called, the words it is found by, and the "All in <tab>" lists
/// they stand in, in order and with their explaining lines. The iPhone reads it here, Android through `pages.all`.
/// Each app keeps only what is its own: the symbol, and how the page opens.
///
/// Why one table: until 2026-12-23 both phones kept their lists and their search by hand. Rows went missing on Android,
/// and pages that were given a place in a list ("Weekly report") were found by neither search.
///
/// Analysis migration required: no. Presentation only.
enum AppPages {
    enum ID: String, CaseIterable {
        // Today
        case charge, momentum, messages, arrangeToday
        // Training
        case trainingStudio, race, weekPlan, routines, goals, workouts, strength, muscles, endurance, trainingLoad, fitness, trainingSettings
        // Nutrition
        case energyDay, energyPlan, water, foodData
        // Sleep
        case alarms, addSleep, jetLag
        // Health
        case vitals, live, heartDay, heartRhythm, weight, body, healthRecords, cycle, stress, mood, breathe
        case ageless, trends, weeklyReport, dailyRhythm, whatWorks, allMetrics, compare
        // In no tab's list: found by the search, and from the pages they belong to
        case food, journal, coach, scoringModel, valuesBySource, devices, dataSources, strap, powerSaving, backup, automations
        case intervalsICU, appleHealth, siri
        // Pages of their own on the iPhone only (13.8.0). On Android they are parts of `routines` and of Today.
        case dayLog, exercises, programs, trainingImport, achievements

        /// An action of its tab (arranging it, a settings sheet) with no page the search could open.
        var isAction: Bool { [.arrangeToday, .trainingSettings, .foodData, .addSleep].contains(self) }
    }

    enum Tab: String, CaseIterable {
        case today, training, nutrition, sleep, health

        /// The tab bar's own name.
        var title: String {
            switch self {
            case .today: return String(localized: "Today")
            case .training: return String(localized: "Training")
            case .nutrition: return String(localized: "Nutrition")
            case .sleep: return String(localized: "Sleep")
            case .health: return String(localized: "Health")
            }
        }
    }

    /// The topic whose colour a row's symbol takes, and a free hue where its group already shows that colour. The names
    /// are `MenuTopic`'s and `AppleInspiredColorRole`'s (`MenuHue` on Android).
    enum Topic: String { case heart, sleep, training, food, water, coach, body, device, mind, journal, goals, neutral }
    enum Hue: String { case blue, teal, cyan, indigo, purple, pink, red, orange, yellow, green, mint, brown, gray }

    struct Row {
        let id: ID
        let subtitle: String
        let topic: Topic
        var hue: Hue? = nil
        /// A Lab feature: the row says so before its subtitle.
        var lab = false
    }

    struct Group {
        /// Nil for a short list that needs no headings.
        let title: String?
        let rows: [Row]
    }

    /// What a phone decides before a list is drawn: the switches and the device some rows depend on.
    struct Switches: Hashable {
        var cycle = false
        var ageless = true
        var dailyRhythm = false
        /// False with a watch as the source: it never stores the R-R intervals the beat-to-beat picture reads.
        var beatToBeat = true
        var coach = true

        func shows(_ id: ID) -> Bool {
            switch id {
            case .cycle: return cycle
            case .ageless: return ageless
            case .dailyRhythm: return dailyRhythm
            case .heartRhythm: return beatToBeat
            case .coach: return coach
            default: return true
            }
        }
    }

    // MARK: - Names

    static func title(_ id: ID) -> String {
        switch id {
        case .charge: return String(localized: "Charge")
        case .momentum: return String(localized: "What matters today")
        case .messages: return String(localized: "Messages")
        case .arrangeToday: return String(localized: "Arrange Today")
        case .trainingStudio: return String(localized: "Plan for several sports")
        case .race: return String(localized: "Plan for a race")
        case .weekPlan: return String(localized: "This week's plan")
        case .routines: return String(localized: "Routines")
        case .goals: return String(localized: "Goals")
        case .workouts: return String(localized: "All workouts")
        case .strength: return String(localized: "Strength")
        case .muscles: return String(localized: "Muscles")
        case .endurance: return String(localized: "Cardio")
        case .trainingLoad: return String(localized: "Training load")
        case .fitness: return String(localized: "Fitness")
        case .trainingSettings: return TrainingFlagshipText.trainingSettings
        case .energyDay: return String(localized: "Calories in and out")
        case .energyPlan: return String(localized: "Calorie goal")
        case .water: return String(localized: "Water")
        case .foodData: return String(localized: "Nutrition settings")
        case .alarms: return String(localized: "Alarm")
        case .addSleep: return String(localized: "Add sleep")
        case .jetLag: return String(localized: "Plan a time zone change")
        case .vitals: return String(localized: "Your vitals")
        case .live: return String(localized: "Live heart rate")
        case .heartDay: return String(localized: "Heart rate")
        case .heartRhythm: return String(localized: "Heart rhythm")
        case .weight: return String(localized: "Weight")
        case .body: return String(localized: "Measurements")
        case .healthRecords: return String(localized: "Health records")
        case .cycle: return String(localized: "Cycle")
        case .stress: return String(localized: "Stress")
        case .mood: return String(localized: "Mood")
        case .breathe: return String(localized: "Breathing exercise")
        case .ageless: return String(localized: "Body age")
        case .trends: return String(localized: "Trends")
        case .weeklyReport: return String(localized: "Weekly report")
        case .dailyRhythm: return String(localized: "Daily rhythm")
        case .whatWorks: return String(localized: "What affects your scores")
        case .allMetrics: return String(localized: "All measures")
        case .compare: return String(localized: "Compare two")
        case .food: return String(localized: "Nutrition")
        case .journal: return String(localized: "Journal")
        case .coach: return String(localized: "Coach")
        case .scoringModel: return String(localized: "Your scoring model")
        case .valuesBySource: return String(localized: "Values by source")
        case .devices: return String(localized: "Devices")
        case .dataSources: return String(localized: "Data sources")
        case .strap: return String(localized: "Strap")
        case .powerSaving: return String(localized: "Power saving")
        case .backup: return String(localized: "Backup")
        case .automations: return String(localized: "Strap actions")
        case .intervalsICU: return "intervals.icu"
        case .appleHealth: return "Apple Health"
        case .siri: return String(localized: "Siri and Shortcuts")
        case .dayLog: return String(localized: "Day log")
        case .exercises: return String(localized: "Exercises")
        case .programs: return String(localized: "Programs")
        case .trainingImport: return String(localized: "Import and export")
        case .achievements: return String(localized: "Achievements")
        }
    }

    /// The one tab a page is kept under on the iPhone since 13.8.0; nil is the Settings sheet. The search lists the
    /// pages by it and the coach tells the way by it, so neither can name a place the page has left.
    static func home(_ id: ID) -> Tab? {
        switch id {
        case .charge, .momentum, .messages, .arrangeToday, .dayLog, .journal, .goals, .achievements, .coach: return .today
        case .trainingStudio, .race, .weekPlan, .routines, .exercises, .programs, .trainingImport, .workouts, .strength,
             .muscles, .endurance, .trainingLoad, .fitness:
            return .training
        case .energyDay, .energyPlan, .water, .food: return .nutrition
        case .alarms, .addSleep, .jetLag: return .sleep
        case .vitals, .live, .heartDay, .heartRhythm, .weight, .body, .healthRecords, .cycle, .stress, .mood, .breathe,
             .ageless, .trends, .weeklyReport, .dailyRhythm, .whatWorks, .allMetrics, .compare:
            return .health
        case .trainingSettings, .foodData, .scoringModel, .valuesBySource, .devices, .dataSources, .strap, .powerSaving,
             .backup, .automations, .intervalsICU, .appleHealth, .siri:
            return nil
        }
    }

    /// Where Android's search says a page lives.
    static func place(_ id: ID) -> String {
        switch id {
        case .charge, .momentum, .messages, .arrangeToday, .dayLog, .achievements: return String(localized: "Today")
        case .trainingStudio, .race, .weekPlan, .routines, .goals, .workouts, .strength, .muscles, .endurance, .trainingLoad, .fitness,
             .trainingSettings, .exercises, .programs, .trainingImport:
            return String(localized: "Training")
        case .energyDay, .energyPlan, .water, .foodData, .food: return String(localized: "Nutrition")
        case .alarms, .addSleep, .jetLag: return String(localized: "Sleep")
        case .vitals, .live, .heartDay, .heartRhythm, .weight, .body, .healthRecords, .cycle, .stress, .mood, .breathe,
             .ageless, .trends, .weeklyReport, .whatWorks, .allMetrics, .compare, .coach:
            return String(localized: "Health")
        case .journal, .scoringModel, .valuesBySource, .dataSources, .strap, .backup, .automations, .intervalsICU, .appleHealth, .siri:
            return String(localized: "Profile")
        case .devices, .powerSaving: return String(localized: "Strap")
        case .dailyRhythm: return String(localized: "Lab")
        }
    }

    /// The English words a page is found by beside its title; `SearchWordTable` carries them into the other languages.
    static func keywords(_ id: ID) -> [String] {
        switch id {
        case .charge: return ["recovery", "charge", "readiness"]
        case .momentum: return ["momentum", "priority", "what matters", "levers", "today"]
        case .messages: return ["inbox", "letters", "coach letter", "updates", "notifications", "news", "messages"]
        case .trainingStudio: return ["training studio", "studio", "plan builder", "training plan", "new plan", "hybrid"]
        case .race: return ["race", "competition", "marathon", "half marathon", "triathlon", "target time", "pacing", "taper",
                            "fuelling", "running shoes", "sweat test"]
        case .weekPlan: return ["plan", "schedule", "week"]
        case .routines: return ["routine", "routines and exercises", "plans and exercises", "exercise library", "import", "hevy", "training plan"]
        case .goals: return ["target", "milestone", "weekly goal", "monthly goal", "journey", "progress"]
        case .workouts: return ["workouts", "manage sessions", "sessions", "history", "activity", "activities", "exercise", "training"]
        case .strength: return ["lifting", "gym", "volume", "routine", "records", "sessions", "muscle load", "strength analysis",
                                "hevy", "sets", "reps", "1rm", "soreness"]
        case .muscles: return ["body map", "fatigue", "balance", "soreness"]
        case .endurance: return ["endurance", "running", "pace", "ride", "cycling", "swimming", "rowing", "distance", "speed", "km"]
        case .trainingLoad: return ["load", "injury", "acute", "chronic", "session RPE", "training stress", "strength load", "cardio load"]
        case .fitness: return ["fitness and progress", "fitness test", "walk test", "vo2max", "progress"]
        case .energyDay: return ["energy", "calories", "kcal", "food", "eaten", "burned"]
        case .energyPlan: return ["energy plan", "weight goal", "maintenance", "deficit", "diet", "tdee", "surplus", "bmr", "calories", "kcal", "intake"]
        case .water: return ["hydration", "drink", "fluid"]
        case .alarms: return ["alarms", "smart alarm", "wake", "wake-up window", "night test", "light sleep", "nap"]
        case .jetLag: return ["jet lag", "time zone", "travel", "trip", "flight"]
        case .vitals: return ["heart and vitals", "usual range", "hrv", "resting heart rate", "blood oxygen", "skin temperature"]
        case .live: return ["live readings", "live", "zones", "bpm", "now"]
        case .heartDay: return ["the whole day", "day chart", "timeline"]
        case .heartRhythm: return ["beat rhythm", "beat-to-beat", "irregular", "beta", "R-R", "regularity", "experimental"]
        case .weight: return ["weigh-in", "kg", "lb", "scale", "forecast"]
        case .body: return ["body", "photos", "waist", "measurements", "blood pressure", "body fat", "composition", "tape", "circumference", "weight", "scale"]
        case .healthRecords: return ["lab book", "biomarkers", "blood tests", "blood pressure", "cholesterol", "imaging", "appointment", "lab results"]
        case .cycle: return ["cycle awareness", "period"]
        case .stress: return ["tension", "calm", "strain"]
        case .mood: return ["mood", "feeling"]
        case .breathe: return ["breathe", "breathing", "box breathing", "calm", "relax", "biofeedback"]
        case .ageless: return ["AgeLess", "age", "healthspan", "fitness age", "biological age", "levers"]
        case .trends: return ["months", "history", "recap"]
        case .weeklyReport: return ["weekly report", "week in review", "recap", "summary"]
        case .dailyRhythm: return ["rhythm age", "circadian", "CosinorAge", "daily rhythm", "day and night"]
        case .whatWorks: return ["what works", "what Rhova learned", "insights", "habits", "alcohol", "patterns", "effects", "correlations", "weekly review"]
        case .allMetrics: return ["all metrics", "explore", "metrics", "every signal", "history", "trends"]
        case .compare: return ["compare", "correlation", "two metrics", "overlay"]
        case .food: return ["food", "nutrition", "meal", "diary", "protein", "barcode", "calories"]
        case .journal: return ["log", "behaviour", "experiment", "caffeine", "alcohol", "supplement", "medication", "mood", "habit"]
        case .coach: return ["chat", "ask", "ai", "svea"]
        case .scoringModel: return ["how scoring works", "intelligence", "forecast", "tomorrow", "scoring", "on-device"]
        case .valuesBySource: return ["your data, fused", "fused", "merged record", "all sources", "sources", "one timeline"]
        case .devices: return ["strap", "pair", "battery", "bluetooth", "strap health", "training sensors", "power meter",
                               "smart trainer", "chest strap"]
        case .dataSources: return ["import", "apple health", "conflict"]
        case .strap: return ["sync now", "sync", "connection", "strap actions", "heart rate sharing"]
        case .powerSaving: return ["battery", "recording"]
        case .backup: return ["restore", "export", "icloud"]
        case .automations: return ["automations", "double-tap", "buzz", "shortcuts", "rules"]
        case .intervalsICU: return ["intervals", "icu", "wellness", "upload", "training plan", "activities", "sync"]
        case .appleHealth: return ["health app", "sync", "import"]
        case .siri: return ["voice", "shortcut"]
        case .dayLog: return ["log", "entries", "timeline", "today's entries"]
        case .exercises: return ["exercise library", "create an exercise", "muscle", "technique"]
        case .programs: return ["program", "template", "block", "training plan", "walking plan", "running plan"]
        case .trainingImport: return ["hevy", "opengym", "csv", "gpx", "tcx", "fit", "pdf", "share a plan"]
        case .achievements: return ["badge", "badges", "medal", "record", "personal best", "streak", "heat map", "consistency"]
        case .arrangeToday: return ["arrange page", "tiles", "widgets"]
        case .trainingSettings: return ["rest timer", "warm-up", "plates", "RPE", "RIR"]
        case .foodData: return ["food data", "food sources", "meal reminders", "calorie targets"]
        case .addSleep: return ["missed sleep", "add a sleep", "nap"]
        }
    }

    /// The pages the search offers, in the order it lists them. A phone leaves out those it has no page for.
    static func searchable(_ switches: Switches) -> [ID] {
        ID.allCases.filter { !$0.isAction && switches.shows($0) }
    }

    // MARK: - All in <tab>

    /// A tab's list. No page stands under two tabs, except goals, which the owner wants under Training as well as on
    /// the "You" page. No colour appears twice in one group.
    static func list(_ tab: Tab, _ switches: Switches = Switches()) -> [Group] {
        groups(tab).map { group in Group(title: group.title, rows: group.rows.filter { switches.shows($0.id) }) }
    }

    private static func groups(_ tab: Tab) -> [Group] {
        switch tab {
        case .today:
            return [Group(title: nil, rows: [
                Row(id: .charge, subtitle: String(localized: "Why it is where it is"), topic: .heart),
                Row(id: .momentum, subtitle: String(localized: "What is next"), topic: .goals),
                Row(id: .messages, subtitle: String(localized: "Letters from the coach and app messages"), topic: .coach),
                Row(id: .arrangeToday, subtitle: String(localized: "Choose and order the tiles"), topic: .device),
            ])]
        case .training:
            return [Group(title: String(localized: "Train"), rows: [
                Row(id: .trainingStudio, subtitle: String(localized: "All your training in one plan"), topic: .training, hue: .mint),
                Row(id: .race, subtitle: String(localized: "Target time, course and fuelling"), topic: .training, hue: .cyan),
                Row(id: .weekPlan, subtitle: String(localized: "What is planned for each day"), topic: .training),
                Row(id: .routines, subtitle: String(localized: "Plans, library and imports"), topic: .training, hue: .brown),
                Row(id: .goals, subtitle: String(localized: "Week, month and long term"), topic: .goals),
            ]), Group(title: String(localized: "Understand"), rows: [
                Row(id: .workouts, subtitle: String(localized: "Thirteen weeks at a glance"), topic: .training, hue: .green),
                Row(id: .strength, subtitle: String(localized: "Volume, sessions and muscles"), topic: .training, hue: .indigo),
                Row(id: .muscles, subtitle: String(localized: "Balance, fatigue and strength on a body map"), topic: .body),
                Row(id: .endurance, subtitle: String(localized: "Load, pace and bests"), topic: .heart),
                Row(id: .trainingLoad, subtitle: String(localized: "Both lanes against your usual"), topic: .training, hue: .teal),
                Row(id: .fitness, subtitle: String(localized: "What your training builds"), topic: .training, hue: .purple),
            ]), Group(title: String(localized: "Settings"), rows: [
                Row(id: .trainingSettings, subtitle: String(localized: "Sets, rest timers and weights"), topic: .device),
            ])]
        case .nutrition:
            return [Group(title: nil, rows: [
                Row(id: .energyDay, subtitle: String(localized: "Burned and eaten"), topic: .food),
                Row(id: .energyPlan, subtitle: String(localized: "Maintenance, deficit and what it takes"), topic: .goals),
                Row(id: .water, subtitle: String(localized: "Today and the last week"), topic: .water),
                Row(id: .foodData, subtitle: String(localized: "Targets, sources and reminders"), topic: .device),
            ])]
        case .sleep:
            return [Group(title: nil, rows: [
                Row(id: .alarms, subtitle: String(localized: "Wake alarm and wind-down"), topic: .sleep),
                Row(id: .addSleep, subtitle: String(localized: "A night or a nap the strap missed"), topic: .sleep, hue: .purple),
                Row(id: .jetLag, subtitle: String(localized: "Light and sleep times for a trip"), topic: .sleep, hue: .teal),
            ])]
        case .health:
            return [Group(title: String(localized: "Heart"), rows: [
                Row(id: .vitals, subtitle: String(localized: "Each vital against your usual"), topic: .heart),
                Row(id: .live, subtitle: String(localized: "Heart rate as it happens"), topic: .heart, hue: .orange),
                Row(id: .heartDay, subtitle: String(localized: "The whole day, beat by beat"), topic: .heart, hue: .yellow),
                Row(id: .heartRhythm, subtitle: String(localized: "Beat to beat, experimental"), topic: .heart, hue: .indigo),
            ]), Group(title: String(localized: "Body"), rows: [
                Row(id: .weight, subtitle: String(localized: "Weigh-ins and trend"), topic: .body),
                Row(id: .body, subtitle: String(localized: "Measurements and composition"), topic: .body, hue: .teal),
                Row(id: .healthRecords, subtitle: String(localized: "Blood tests, blood pressure"), topic: .body, hue: .blue),
                Row(id: .cycle, subtitle: String(localized: "Phase, period and your nights"), topic: .body, hue: .brown),
            ]), Group(title: String(localized: "Mind"), rows: [
                Row(id: .stress, subtitle: String(localized: "Through the day"), topic: .mind),
                Row(id: .mood, subtitle: String(localized: "How your days felt"), topic: .mind, hue: .green),
                Row(id: .breathe, subtitle: String(localized: "Guided breathing"), topic: .mind, hue: .indigo),
            ]), Group(title: String(localized: "Over time"), rows: [
                Row(id: .ageless, subtitle: String(localized: "Your health age and fitness age"), topic: .goals),
                Row(id: .trends, subtitle: String(localized: "Charge, Effort and Rest over months"), topic: .neutral),
                Row(id: .weeklyReport, subtitle: String(localized: "Your week read back"), topic: .journal),
                Row(id: .dailyRhythm, subtitle: String(localized: "Your rhythm age"), topic: .sleep, lab: true),
            ]), Group(title: String(localized: "Discover"), rows: [
                Row(id: .whatWorks, subtitle: String(localized: "What went together with your scores"), topic: .coach),
                Row(id: .allMetrics, subtitle: String(localized: "Every measure and its history"), topic: .device),
                Row(id: .compare, subtitle: String(localized: "Measures side by side"), topic: .water),
            ])]
        }
    }
}
