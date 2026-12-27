import Foundation

// MARK: - Eating and drinking for a race (S1.7, science.md topic 20)
//
// Main source: the joint position of the Academy of Nutrition and Dietetics, Dietitians of Canada and the American
// College of Sports Medicine (Thomas, Erdman & Burke 2016, Med Sci Sports Exerc 48:543-568,
// doi:10.1249/mss.0000000000000852; the numbers were read in the Dietitians of Canada edition). Where a number could do
// harm the plan takes the cautious end: drinking never replaces more than is sweated out, caffeine stays inside what
// the European Food Safety Authority calls safe, and people with a known condition get no loading, sodium or caffeine
// numbers at all but the advice to ask their doctor.
//
// Analysis migration required: no

/// Texts are the app's; the core says which ones belong on the page.
public enum FuelNote: String, Codable, CaseIterable, Sendable {
    /// Try everything in training first.
    case practiseFirst
    /// Drink when thirsty, not ahead of it; drinking more than is sweated out is dangerous.
    case drinkToThirst
    /// Weight gain, bloating, headache or confusion during the race: stop drinking and get medical help.
    case hyponatremiaSigns
    /// Above 60 g an hour only a mix of glucose and fructose is absorbed.
    case mixedSugars
    /// Too short to need food; a sip of something sweet is enough.
    case sweetSip
    /// Known condition or medication: no numbers here, ask the doctor.
    case askDoctor
    /// No caffeine suggested (pregnancy, age, condition or medication).
    case noCaffeine
    /// The caffeine lands late in the day and will cost sleep.
    case caffeineCostsSleep
    /// Sodium replaces what is sweated out; it does not prevent cramps.
    case sodiumNotAgainstCramps
    /// Amounts per kg were worked out for a lighter body weight than the real one.
    case weightCapped
    /// Loading weighs: one to two kilograms of stored water are normal.
    case loadingAddsWeight
}

/// Sweat lost in one training session, from the scales.
public struct SweatTest: Codable, Equatable, Hashable, Sendable {
    public var beforeKg: Double
    public var afterKg: Double
    public var drunkMl: Double
    public var urineMl: Double
    public var minutes: Double

    public init(beforeKg: Double, afterKg: Double, drunkMl: Double = 0, urineMl: Double = 0, minutes: Double) {
        self.beforeKg = beforeKg; self.afterKg = afterKg; self.drunkMl = drunkMl; self.urineMl = urineMl
        self.minutes = minutes
    }

    public enum Problem: String, Error, Codable, CaseIterable, Sendable {
        /// Under 30 minutes a scale's error is as big as the result.
        case tooShort
        /// Missing, negative or impossible entries.
        case unreadable
        /// More than 3.5 litres an hour or less than nothing: a slip of the pen or wet clothes.
        case implausible
    }

    public struct Result: Codable, Equatable, Hashable, Sendable {
        public var litresPerHour: Double
        /// Body weight lost, a fraction. Above 0.02 performance starts to suffer (Sawka et al. 2007).
        public var weightLost: Double
        /// More was drunk than sweated out.
        public var drankTooMuch: Bool
    }

    /// A lost kilogram is a litre: weight change plus drink minus urine, over the time (Sawka et al. 2007, Med Sci Sports
    /// Exerc 39:377-390, doi:10.1249/mss.0b013e31802ca597; Thomas 2016).
    public func result() throws -> Result {
        guard [beforeKg, afterKg, drunkMl, urineMl, minutes].allSatisfy(\.isFinite), beforeKg >= 25, afterKg >= 25,
              beforeKg <= 400, afterKg <= 400, drunkMl >= 0, urineMl >= 0 else { throw Problem.unreadable }
        guard minutes >= 30 else { throw Problem.tooShort }
        let litres = beforeKg - afterKg + (drunkMl - urineMl) / 1_000, rate = litres / (minutes / 60)
        guard (0...3.5).contains(rate) else { throw Problem.implausible }
        return Result(litresPerHour: rate, weightLost: (beforeKg - afterKg) / beforeKg,
                      drankTooMuch: drunkMl / 1_000 > litres)
    }
}

public struct FuelInput: Codable, Equatable, Sendable {
    /// Expected race time.
    public var seconds: Double
    public var sport: CourseSport
    public var weightKg: Double
    public var heightCm: Double?
    /// What the stomach is used to in long sessions, grams of carbohydrate an hour.
    public var trainedCarbsPerHour: Double?
    public var sweatLitresPerHour: Double?
    /// From a laboratory sweat test, mmol per litre.
    public var sweatSodiumMmol: Double?
    public var heat: HeatClass
    public var startMinute: Int?
    /// Drinks coffee or tea most days. Someone who does not gets no caffeine suggestion.
    public var usedToCaffeine: Bool
    public var safety: EnduranceSafety

    public init(seconds: Double, sport: CourseSport, weightKg: Double, heightCm: Double? = nil,
                trainedCarbsPerHour: Double? = nil, sweatLitresPerHour: Double? = nil, sweatSodiumMmol: Double? = nil,
                heat: HeatClass = .neutral, startMinute: Int? = nil, usedToCaffeine: Bool = false,
                safety: EnduranceSafety = EnduranceSafety()) {
        self.seconds = seconds; self.sport = sport; self.weightKg = weightKg; self.heightCm = heightCm
        self.trainedCarbsPerHour = trainedCarbsPerHour; self.sweatLitresPerHour = sweatLitresPerHour
        self.sweatSodiumMmol = sweatSodiumMmol; self.heat = heat; self.startMinute = startMinute
        self.usedToCaffeine = usedToCaffeine; self.safety = safety
    }
}

public struct FuelPlan: Codable, Equatable, Sendable {
    public struct Loading: Codable, Equatable, Hashable, Sendable {
        /// Days before the race, the race day not counted.
        public var days: Int
        public var gramsPerDay: ClosedRange<Int>
    }

    public struct Caffeine: Codable, Equatable, Hashable, Sendable {
        /// Seconds from the start; negative is before it.
        public var atS: Double
        public var mg: Int
    }

    /// Grams of carbohydrate an hour. 0...0 when the race is too short to need any.
    public var carbsPerHour: ClosedRange<Int>
    public var drinkMlPerHour: ClosedRange<Int>
    /// nil when it is not needed or a doctor should decide.
    public var sodiumMgPerHour: ClosedRange<Int>?
    public var loading: Loading?
    /// Carbohydrate in the last meal, three hours before the start.
    public var breakfastGrams: ClosedRange<Int>?
    /// Drink in the two to four hours before the start.
    public var drinkBeforeMl: ClosedRange<Int>
    public var caffeine: [Caffeine]
    public var notes: [FuelNote]
}

/// What to carry from one place to the next.
public struct FuelLeg: Codable, Equatable, Hashable, Sendable {
    public var fromM: Double
    public var toM: Double
    public var seconds: Double
    public var carbsG: Int
    public var drinkMl: Int
}

public enum RaceFuel {

    /// Amounts per kg were studied in lean athletes. Fat stores no glycogen and does not need its share, so the weight
    /// is capped at a body-mass index of 25, or at 90 kg when the height is unknown (assumption).
    static func referenceWeight(_ kg: Double, heightCm: Double?) -> Double {
        let w = max(30, kg.isFinite ? kg : 70)
        guard let h = heightCm, h >= 120, h <= 230 else { return min(w, 90) }
        return min(w, 25 * (h / 100) * (h / 100))
    }

    /// Never above this, whatever the stomach has been trained to (Thomas 2016; Jeukendrup 2014, Sports Med 44 Suppl
    /// 1:S25-33, doi:10.1007/s40279-014-0148-z).
    static let carbsCeiling = 90.0
    /// Highest hourly drink the plan will name, ml (Thomas 2016: 0.4 to 0.8 l an hour suits most).
    static let drinkCeiling = 800.0
    /// In races over six hours the ceiling is lower, 450 to 750 ml an hour (Tiller et al. 2019, J Int Soc Sports Nutr
    /// 16:50, doi:10.1186/s12970-019-0312-9).
    static let ultraDrinkCeiling = 750.0
    /// Single dose and daily total of caffeine without safety concerns for healthy adults (EFSA 2015, EFSA Journal
    /// 13(5):4102, doi:10.2903/j.efsa.2015.4102): 200 mg, also within two hours before hard exercise, and 400 mg.
    static let caffeineDose = 200.0, caffeineDay = 400.0, caffeineBreastfeeding = 200.0
    static let sodiumMgPerMmol = 22.99

    /// nil for a race without a length or an open warning sign.
    public static func plan(_ x: FuelInput) -> FuelPlan? {
        guard x.seconds.isFinite, x.seconds > 0, !x.safety.stop else { return nil }
        let hours = x.seconds / 3_600, ultra = hours > 6
        let medical = x.safety.knownCondition
        let ref = referenceWeight(x.weightKg, heightCm: x.heightCm)
        var notes: [FuelNote] = []

        // Carbohydrate: none below 45 minutes, a sweet sip to 75, 30 to 60 g an hour to two and a half hours, then up to
        // 90 (Thomas 2016). An untrained stomach stays at 60. Above six hours 30 to 50 g is what ultra runners manage
        // (Tiller 2019), more only for someone who has practised it.
        let carbs: ClosedRange<Double>
        switch hours {
        case ..<1.25: carbs = 0...0
        case ..<2.5: carbs = 30...60
        default:
            if let t = x.trainedCarbsPerHour, t.isFinite, t > 0 {
                let top = min(carbsCeiling, max(30, t))
                carbs = max(30, top - 15)...top
            } else { carbs = ultra && x.sport != .cycling ? 30...50 : 45...60 }
        }
        if carbs.upperBound == 0 { if hours >= 0.75 { notes.append(.sweetSip) } } else {
            notes.append(.practiseFirst)
            if carbs.upperBound > 60 { notes.append(.mixedSugars) }
        }

        // Drink. With a sweat test: half to four fifths of the loss, so the race ends slightly lighter, as it should.
        // Without: steps by heat inside 0.4 to 0.8 l (the steps are assumptions), less for a light person.
        var drink: ClosedRange<Double>
        if let sweat = x.sweatLitresPerHour, sweat.isFinite, (0...3.5).contains(sweat) {
            drink = sweat * 500...sweat * 800
        } else {
            switch x.heat {
            case .cool: drink = 300...500
            case .neutral: drink = 400...600
            case .warm: drink = 400...700
            case .hot, .extreme: drink = 500...800
            }
            let size = min(1, max(0.6, x.weightKg.isFinite ? x.weightKg / 70 : 1))
            drink = drink.lowerBound * size...drink.upperBound * size
        }
        let ceiling = ultra ? ultraDrinkCeiling : drinkCeiling
        drink = min(drink.lowerBound, ceiling * 0.75)...min(drink.upperBound, ceiling)
        if hours >= 1 { notes.append(.drinkToThirst) }
        if hours >= 3 { notes.append(.hyponatremiaSigns) }

        // Sodium only beyond two hours or for a heavy sweater (Thomas 2016). Half to all of what the drink replaces, at
        // the runner's own or the average concentration of 35.9 mmol/l (Baker et al. 2016, J Sports Sci 34:358-368,
        // doi:10.1080/02640414.2015.1055291), at most 1 g an hour (assumption). It does not prevent cramps or nausea
        // (Hoffman et al. 2015, Sports Med Open 1:39, doi:10.1186/s40798-015-0040-x).
        var sodium: ClosedRange<Int>?
        if !medical, !x.safety.pregnant, hours > 2 || (hours > 1 && (x.sweatLitresPerHour ?? 0) > 1.2) {
            let mmol = min(90, max(10, x.sweatSodiumMmol ?? 35.9))
            let perLitre = mmol * sodiumMgPerMmol, litres = drink.upperBound / 1_000
            sodium = round(min(500, perLitre * litres * 0.5)...min(1_000, perLitre * litres), to: 50)
            notes.append(.sodiumNotAgainstCramps)
        }

        // Loading above 90 minutes: 10 to 12 g per kg a day for 36 to 48 hours (Thomas 2016); 10 g per kg filled the
        // stores in a single day (Bussau et al. 2002, Eur J Appl Physiol 87:290-295, doi:10.1007/s00421-002-0621-5). The
        // plan asks for 8 to 10 (assumption: the higher end upsets many stomachs), for two days from three hours up.
        var loading: FuelPlan.Loading?
        if hours > 1.5, !medical, !x.safety.pregnant, !x.safety.isMinor {
            loading = FuelPlan.Loading(days: hours > 3 ? 2 : 1, gramsPerDay: round(8 * ref...10 * ref, to: 10))
            notes.append(.loadingAddsWeight)
        }
        // The last meal: 1 to 4 g per kg one to four hours before (Thomas 2016); three hours before means the middle.
        let breakfast = hours > 1 && !medical ? round(1 * ref...min(2.5 * ref, 200), to: 5) : nil
        let before = round(5 * ref...min(10 * ref, 700), to: 50)       // 5 to 10 ml per kg, Thomas 2016
        if ref < x.weightKg - 1 { notes.append(.weightCapped) }

        // Caffeine 60 minutes before: 3 mg per kg, the lowest dose with consistent benefit (Guest et al. 2021, J Int Soc
        // Sports Nutr 18:1, doi:10.1186/s12970-020-00383-4), inside EFSA's limits. In races over four hours small
        // top-ups follow (assumption).
        var caffeine: [FuelPlan.Caffeine] = []
        let refused = medical || x.safety.pulseMedication || x.safety.pregnant || x.safety.isMinor
        if refused { notes.append(.noCaffeine) } else if x.usedToCaffeine, hours > 0.5 {
            var left = x.safety.postpartum ? caffeineBreastfeeding : caffeineDay
            left = min(left, 6 * ref)
            let first = min(caffeineDose, left, 3 * ref)
            caffeine.append(FuelPlan.Caffeine(atS: -3_600, mg: Int((first / 10).rounded(.down)) * 10))
            left -= first
            var at = 3 * 3_600.0
            while x.seconds > 4 * 3_600, at < x.seconds - 1_800, left >= 50 {
                caffeine.append(FuelPlan.Caffeine(atS: at, mg: 50)); left -= 50; at += 2 * 3_600
            }
            // Six hours before a usual bedtime of 22:00 (assumption).
            if let start = x.startMinute, let last = caffeine.last,
               (Double(start) + last.atS / 60).truncatingRemainder(dividingBy: 1_440) > 16 * 60 {
                notes.append(.caffeineCostsSleep)
            }
        }
        if medical || x.safety.pregnant || x.safety.pulseMedication { notes.append(.askDoctor) }
        return FuelPlan(carbsPerHour: round(carbs, to: 5), drinkMlPerHour: round(drink, to: 50),
                        sodiumMgPerHour: sodium, loading: loading, breakfastGrams: breakfast, drinkBeforeMl: before,
                        caffeine: caffeine, notes: notes)
    }

    /// What to carry between stations: the upper end of drink and the middle of food for each leg. A leg starts at every
    /// station that offers something to drink; food is then restocked too.
    public static func legs(_ plan: FuelPlan, course: CoursePlan, route: CourseRoute, stations: [AidStation]) -> [FuelLeg] {
        let stops = stations.filter { $0.distanceM > 0 && $0.distanceM < route.lengthM * 0.99
            && !Set($0.offers).isDisjoint(with: [.water, .sportsDrink, .dropBag, .crew]) }
            .map(\.distanceM).sorted()
        let marks = [0] + stops + [route.lengthM]
        let carbs = Double(plan.carbsPerHour.lowerBound + plan.carbsPerHour.upperBound) / 2
        return zip(marks, marks.dropFirst()).filter { $1 > $0 }.map { a, b in
            let t = course.arrival(at: b, on: route).valueS - course.arrival(at: a, on: route).valueS
            return FuelLeg(fromM: a, toM: b, seconds: t, carbsG: Int((carbs * t / 3_600 / 5).rounded()) * 5,
                           drinkMl: Int((Double(plan.drinkMlPerHour.upperBound) * t / 3_600 / 50).rounded()) * 50)
        }
    }

    static func round(_ r: ClosedRange<Double>, to step: Double) -> ClosedRange<Int> {
        let a = Int((r.lowerBound / step).rounded() * step), b = Int((r.upperBound / step).rounded(.down) * step)
        return a...max(a, b)
    }
}
