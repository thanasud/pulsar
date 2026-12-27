import Foundation
import StrandCore
import StrandTraining

// The words and numbers of the race page, its setup, the shoes and the sweat test, for the iPhone and Android
// (NoopCoreJNI `CoreRace`). Plain words only: no method names, no training jargon (G24, G30).
//
// Analysis migration required: no.

/// Numbers with their units, as the wearer set them.
enum RaceUnits {
    static var distanceSystem: UnitSystem {
        UnitPrefs.resolveDistance(system: UnitPrefs.bodySystem,
                                  override: UserDefaults.standard.string(forKey: UnitPrefs.distanceSystemKey) ?? "")
    }
    static var temperatureUnit: TemperatureUnit {
        UnitPrefs.resolveTemperature(system: UnitPrefs.bodySystem,
                                     override: UserDefaults.standard.string(forKey: UnitPrefs.temperatureKey) ?? "")
    }
    static var imperial: Bool { distanceSystem == .imperial }
    /// Metres of one kilometre or mile.
    static var unitM: Double { imperial ? 1_609.344 : 1_000 }

    static func distance(_ m: Double) -> String { UnitFormatter.distanceFromMeters(m, system: distanceSystem) }
    static func height(_ m: Double) -> String { UnitFormatter.elevationFromMeters(m, system: distanceSystem) }
    static func temperature(_ c: Double) -> String { UnitFormatter.temperatureFromCelsius(c, unit: temperatureUnit, decimals: 0) }
    static func pace(_ secondsPerKm: Double) -> String { UnitFormatter.paceFromSecPerKm(secondsPerKm, system: distanceSystem) }
    static func speed(_ mps: Double) -> String { UnitFormatter.speedFromKilometersPerHour(mps * 3.6, system: distanceSystem) ?? "" }
    static func weight(_ kg: Double) -> String { UnitFormatter.massFromKilograms(kg, system: UnitPrefs.bodySystem) }
    static func drink(_ ml: Double) -> String {
        UnitPrefs.bodySystem == .imperial ? String(localized: "\(Int((ml / 29.5735).rounded())) fl oz")
                                          : String(localized: "\(Int((ml / 10).rounded()) * 10) ml")
    }
    static func drink(_ r: ClosedRange<Int>) -> String { String(localized: "\(drink(Double(r.lowerBound))) to \(drink(Double(r.upperBound)))") }

    /// "3:45:10", or "48:12" under an hour.
    static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        return s >= 3_600 ? String(format: "%d:%02d:%02d", s / 3_600, s % 3_600 / 60, s % 60)
                          : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// Hours and minutes from an hour on ("3:45"), else minutes and seconds ("48:12").
    static func short(_ seconds: Double) -> String {
        guard seconds >= 3_600 else { return clock(seconds) }
        let m = Int((seconds / 60).rounded())
        return String(format: "%d:%02d", m / 60, m % 60)
    }

    static func range(_ t: TimeRange) -> String {
        let long = t.lowS >= 3_600
        let low = long ? short(t.lowS) : clock(t.lowS), high = t.highS >= 3_600 && !long ? clock(t.highS) : short(t.highS)
        return String(localized: "\(low) to \(high)") + (long ? " h" : (t.highS < 3_600 ? " min" : ""))
    }

    /// A time of day as the phone writes it ("09:00", "9:00 AM").
    static func timeOfDay(_ minute: Int) -> String {
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = AppLanguage.activeLocale
        f.dateStyle = .none
        f.timeStyle = .short
        let day = ((minute % 1_440) + 1_440) % 1_440
        return f.string(from: Date(timeIntervalSince1970: Double(day * 60)))
    }

    static func difference(_ seconds: Double) -> String {
        let sign = seconds < 0 ? "−" : "+"
        return sign + (abs(seconds) >= 3_600 ? short(abs(seconds)) + " h" : clock(abs(seconds)) + " min")
    }
}

enum RaceText {
    static func strategy(_ s: PaceStrategy) -> String {
        switch s {
        case .safe: return String(localized: "Safe")
        case .steady: return String(localized: "Steady")
        case .allOut: return String(localized: "All out")
        }
    }

    static func strategyLine(_ s: PaceStrategy) -> String {
        switch s {
        case .safe: return String(localized: "Plenty in reserve. Right for a first time over this distance or a hot day.")
        case .steady: return String(localized: "Hard but controlled, with a little left for the last part.")
        case .allOut: return String(localized: "Everything you have. A small mistake early costs a lot later.")
        }
    }

    static func problem(_ p: RaceSnapshot.Problem) -> (title: String, text: String) {
        switch p {
        case .stopped:
            return (String(localized: "See a doctor first"),
                    String(localized: "You reported a warning sign in your health settings. NOOP plans no race until it is cleared."))
        case .noSpeed:
            return (String(localized: "How fast do you run?"),
                    String(localized: "Name one recent result, or record a few faster runs. Then your time shows here."))
        case .noPower:
            return (String(localized: "Your threshold power is missing"),
                    String(localized: "Enter the power you can hold for about an hour. Then your time shows here."))
        case .noWeight:
            return (String(localized: "Your weight is missing"),
                    String(localized: "On a bike weight decides every climb. Log your weight once and the time shows here."))
        case .noHeights:
            return (String(localized: "This file has no heights"),
                    String(localized: "A ride needs them. Export the course again with elevation, or plan it as a flat distance."))
        case .noDistance:
            return (String(localized: "How long is the race?"), String(localized: "Add your GPX file or set a distance."))
        case .courseLost:
            return (String(localized: "The course is gone"), String(localized: "Add the GPX file again. Your other answers are still here."))
        case .otherSport:
            return (String(localized: "No race page for this sport yet"),
                    String(localized: "Running, cycling, triathlon and duathlon have one. Your plan still trains for the day."))
        }
    }

    /// What a triathlon or duathlon still needs for its time.
    static func missing(_ m: MultisportRacePlan.Missing) -> (title: String, text: String) {
        switch m {
        case .swimThreshold:
            return (String(localized: "Your swim pace is missing"),
                    String(localized: "Enter the pace you can hold for about half an hour, or record a few faster swims in the pool."))
        case .rideThreshold: return problem(.noPower)
        case .bodyWeight: return problem(.noWeight)
        case .runThreshold: return problem(.noSpeed)
        }
    }

    static func note(_ n: CoursePlan.Note) -> String? {
        switch n {
        case .assumesFlat: return String(localized: "The file has no heights, so the time is for flat ground.")
        case .terrainNotRated: return String(localized: "You rated no ground yet. Rough sections take longer.")
        case .everydayGradient: return nil
        case .noWeather, .usualWeather: return nil
        case .pushing: return String(localized: "Some parts are too steep to ride. The time counts pushing there.")
        case .extremeGradient: return String(localized: "Very steep parts are a rough guess.")
        case .dangerousHeat: return String(localized: "Dangerous heat is forecast. Slow down, or skip the race.")
        case .highAltitude: return String(localized: "The course is high up. Thin air slows you, which is counted in.")
        }
    }

    // MARK: Sections

    static func section(_ s: CourseSection) -> String {
        switch s.kind {
        case .climb: return String(localized: "Climb")
        case .descent: return String(localized: "Downhill")
        case .rolling: return abs(s.gradient) < 0.01 ? String(localized: "Flat") : String(localized: "Rolling")
        }
    }

    static func symbol(_ k: CourseSection.Kind) -> String {
        switch k {
        case .climb: return "arrow.up.right"
        case .descent: return "arrow.down.right"
        case .rolling: return "arrow.right"
        }
    }

    static func terrain(_ t: TerrainDifficulty) -> String {
        switch t {
        case .easy: return String(localized: "Smooth path")
        case .uneven: return String(localized: "Uneven")
        case .technical: return String(localized: "Rough, watch your feet")
        case .veryTechnical: return String(localized: "Very rough, hands needed")
        }
    }

    /// What to hold in a section: watts on the bike, a pace on foot, walking where that is as fast.
    static func target(_ s: SectionPlan) -> String {
        if let w = s.watts { return String(localized: "\(w.lowerBound) to \(w.upperBound) W") }
        if s.walk { return String(localized: "Walk") }
        return s.secondsPerKm.map(RaceUnits.pace) ?? ""
    }

    // MARK: Food

    static func food(_ n: FuelNote) -> String {
        switch n {
        case .practiseFirst: return String(localized: "Try this amount in long sessions first.")
        case .drinkToThirst: return String(localized: "Drink when you are thirsty. More is not better.")
        case .hyponatremiaSigns: return String(localized: "Headache, nausea or swollen fingers late in the race can mean you drank too much. Stop drinking and find first aid.")
        case .mixedSugars: return String(localized: "Above 60 g an hour choose products that mix glucose and fructose.")
        case .sweetSip: return String(localized: "Under 75 minutes a sweet sip or a mouth rinse is enough.")
        case .askDoctor: return String(localized: "Ask your doctor about eating and drinking for a race this long.")
        case .noCaffeine: return String(localized: "Leave caffeine out.")
        case .caffeineCostsSleep: return String(localized: "Caffeine this late will cost you sleep.")
        case .sodiumNotAgainstCramps: return String(localized: "Salt replaces what you sweat out. It does not stop cramps.")
        case .weightCapped: return String(localized: "Amounts are worked out from a lower weight than yours, because muscles do not need more.")
        case .loadingAddsWeight: return String(localized: "You may weigh a little more on the day. That is water stored with the carbohydrate.")
        }
    }

    // MARK: Race week and day

    static func week(_ k: RaceWeekItem.Kind) -> (text: String, symbol: String) {
        switch k {
        case .lastRacePace: return (String(localized: "One short session at race effort, the last hard one"), "flame.fill")
        case .easyOnly: return (String(localized: "Only easy sessions from now on"), "leaf")
        case .restDay: return (String(localized: "Rest day"), "bed.double.fill")
        case .looseningUp: return (String(localized: "20 easy minutes with a few short pickups"), "figure.run")
        case .checkForecast: return (String(localized: "Look at the forecast and decide what to wear"), "cloud.sun.fill")
        case .checkKit: return (String(localized: "Check shoes, clothes or bike. Nothing new on race day"), "checklist")
        case .testLamp: return (String(localized: "Charge and test your lamp"), "flashlight.on.fill")
        case .readRules: return (String(localized: "Read the race rules: start, required kit, time limits"), "doc.text")
        case .familiarFoodOnly: return (String(localized: "Eat only what you know"), "fork.knife")
        case .loadCarbs: return (String(localized: "More rice, pasta, bread and potatoes, less fat and fibre"), "fork.knife")
        case .packBag: return (String(localized: "Pack your bag and pin on your number"), "bag.fill")
        case .sleepWell: return (String(localized: "Go to bed early. This night counts more than the last one"), "moon.fill")
        case .practiseChanges: return (String(localized: "Practise both changes once, with everything you will wear"), "arrow.left.arrow.right")
        }
    }

    static func day(_ k: RaceDayItem.Kind) -> (text: String, symbol: String) {
        switch k {
        case .wake: return (String(localized: "Get up"), "alarm")
        case .breakfast: return (String(localized: "Breakfast you know"), "fork.knife")
        case .drinkBefore: return (String(localized: "Drink"), "drop.fill")
        case .leave: return (String(localized: "Leave"), "car.fill")
        case .caffeine: return (String(localized: "Coffee or caffeine"), "cup.and.saucer.fill")
        case .toiletAndBag: return (String(localized: "Toilet and bag drop"), "bag.fill")
        case .warmUp: return (String(localized: "Warm up"), "figure.run")
        case .lineUp: return (String(localized: "Line up"), "person.3.fill")
        case .start: return (String(localized: "Start"), "flag.fill")
        case .setUpPlace: return (String(localized: "Set up your place: bike, helmet and shoes"), "figure.outdoor.cycle")
        case .finish: return (String(localized: "race.day.finish", defaultValue: "Finish"), "flag.checkered")
        }
    }

    static func daysBefore(_ n: Int) -> String {
        switch n {
        case 0: return String(localized: "Race day")
        case 1: return String(localized: "The day before")
        default: return String(localized: "\(n) days before")
        }
    }

    static func countdown(_ days: Int) -> String {
        switch days {
        case 0: return String(localized: "Today")
        case 1: return String(localized: "Tomorrow")
        case ..<0: return String(localized: "\(-days) days ago")
        default: return String(localized: "in \(days) days")
        }
    }

    // MARK: Recovery, form, practice

    static func phase(_ p: RaceRecovery.Phase) -> String {
        switch p {
        case .rest: return String(localized: "Rest")
        case .easy: return String(localized: "race.recovery.easy", defaultValue: "Easy")
        case .returning: return String(localized: "Build up")
        case .done: return String(localized: "Recovered")
        }
    }

    static func phaseLine(_ p: RaceRecovery.Phase) -> String {
        switch p {
        case .rest: return String(localized: "No training. Walk, eat well and sleep.")
        case .easy: return String(localized: "Short and easy, only while nothing hurts.")
        case .returning: return String(localized: "Longer again, but still nothing hard.")
        case .done: return String(localized: "Hard sessions are fine again.")
        }
    }

    static func form(_ f: RaceDayForm) -> String {
        switch f.freshness {
        case .tired: return String(localized: "With this plan you would start tired.")
        case .usual: return String(localized: "With this plan you start about as fresh as usual.")
        case .fresh: return String(localized: "With this plan you start fresh.")
        case .veryFresh: return String(localized: "With this plan you start very fresh.")
        }
    }

    static func practice(_ p: EnduranceRace.Practice) -> String {
        switch p {
        case .longClimbs: return String(localized: "long climbs")
        case .downhill: return String(localized: "running downhill")
        case .steepWalking: return String(localized: "fast walking uphill")
        case .roughGround: return String(localized: "rough ground")
        case .inTheDark: return String(localized: "moving in the dark")
        case .heat: return String(localized: "training in the warm")
        case .eatingAndDrinking: return String(localized: "eating and drinking on the move")
        }
    }

    // MARK: Weather

    static func heat(_ h: HeatClass) -> String? {
        switch h {
        case .cool, .neutral: return nil
        case .warm: return String(localized: "Warm: the time above is a little slower for it.")
        case .hot: return String(localized: "Hot: go by effort, not by pace. The time above counts it in.")
        case .extreme: return String(localized: "Dangerously hot. Slow down a lot, or do not start.")
        }
    }

    static func symbol(_ c: RaceConditions) -> String {
        if c.rainMm >= 0.2 { return "cloud.rain.fill" }
        if c.windMps >= 9 { return "wind" }
        return c.temperatureC >= 22 ? "sun.max.fill" : "cloud.sun.fill"
    }

    // MARK: Shoes

    static func shoeKind(_ k: ShoeMileage.Kind) -> String {
        switch k {
        case .daily: return String(localized: "Everyday")
        case .trail: return String(localized: "Trail")
        case .race: return String(localized: "race.shoe.race", defaultValue: "Race")
        }
    }

    static func shoeState(_ s: ShoeMileage.State) -> String {
        switch s {
        case .new: return String(localized: "New: run in easily first")
        case .good: return String(localized: "Good")
        case .ageing: return String(localized: "Getting old: look at the sole")
        case .worn: return String(localized: "Worn: time for a new pair")
        }
    }

    static func sweat(_ p: SweatTest.Problem) -> String {
        switch p {
        case .tooShort: return String(localized: "Train for at least 30 minutes, better an hour.")
        case .unreadable: return String(localized: "These numbers do not fit together. Check the two weights.")
        case .implausible: return String(localized: "That would be more sweat than a body makes. Check the two weights.")
        }
    }

    static func file(_ e: CourseFileError) -> String {
        switch e {
        case .unreadable: return String(localized: "This file holds no course. Export it as GPX with a track or route.")
        case .tooShort: return String(localized: "This course is too short.")
        case .tooLong: return String(localized: "This course is longer than 1000 km.")
        }
    }

    /// The line under every weather reading. Open-Meteo asks to be named (CC BY 4.0).
    static var source: String { String(localized: "Weather: Open-Meteo") }
}
