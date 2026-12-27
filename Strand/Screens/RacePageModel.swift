import Foundation
import StrandCore
import StrandTraining

// The race page in words (G36): which cards stand in which order, and every number with its unit. The iPhone draws it
// with SwiftUI, Android gets it as JSON through `studio.race.page`. The numbers are `RaceWork`'s.
//
// Analysis migration required: no.

struct RaceLine: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var detail: String? = nil
    var value: String? = nil
    var symbol: String? = nil
    /// 0 to 1, how hard this part is, drawn as a bar; nil without one.
    var share: Double? = nil
    /// Today, or the phase the wearer is in.
    var current = false
    /// Behind the wearer.
    var past = false
}

struct RaceChoiceItem: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var detail: String
    var selected: Bool
}

struct RaceAction: Codable, Equatable, Identifiable {
    /// What a button of the page does.
    enum Kind: String, Codable { case setup, allowWeather, denyWeather, fetchWeather, trainingPlace, share, shoes, sweat }
    var kind: Kind
    var title: String
    var prominent = false
    /// The setup step to open on.
    var step: Int? = nil
    var id: String { kind.rawValue }
}

/// The finishing time as a band, with today's time and the wearer's target on the same scale (0 to 1).
struct RaceBand: Codable, Equatable {
    struct Mark: Codable, Equatable { var at: Double; var label: String }
    var low: Double, value: Double, high: Double
    var marks: [Mark]
}

/// The course's heights: points in 0 to 1 on both axes, climbs as spans.
struct RaceProfileChart: Codable, Equatable {
    struct Point: Codable, Equatable { var x: Double; var y: Double }
    struct Span: Codable, Equatable { var from: Double; var to: Double; var label: String }
    struct Tick: Codable, Equatable { var at: Double; var label: String }
    var points: [Point]
    var climbs: [Span]
    var stations: [Double]
    var xTicks: [Tick]
    var yTicks: [Tick]
    var spoken: String
}

struct RaceCardModel: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case missing, time, weather, course, pacing, food, radar, week, day, sheet, recovery, shoes }
    var kind: Kind
    var title: String
    var headline: String? = nil
    var sub: String? = nil
    var note: String? = nil
    /// Behind the info symbol.
    var info: String? = nil
    var band: RaceBand? = nil
    var chart: RaceProfileChart? = nil
    var choices: [RaceChoiceItem] = []
    var lines: [RaceLine] = []
    /// Lines shown before "Show all".
    var shown = 6
    var actions: [RaceAction] = []
    /// "Weather: Open-Meteo".
    var source: String? = nil
    var id: String { kind.rawValue }
}

/// The run card or handlebar strip as it is printed.
struct RaceSheetModel: Codable, Equatable {
    struct Row: Codable, Equatable { var place: String; var target: String; var clock: String; var note: String }
    var title: String
    var subtitle: String
    var columns: [String]
    var rows: [Row]
    var foot: [String]
    /// A narrow strip for the handlebar instead of a card.
    var strip: Bool
}

struct RacePageModel: Codable, Equatable {
    var goalId: String
    var title: String
    var subtitle: String
    var photo: String
    var figures: [Figure]
    var cards: [RaceCardModel]
    var sheet: RaceSheetModel?
    var editTitle: String
    struct Figure: Codable, Equatable { var value: String; var label: String }
}

enum RacePage {
    static func photo(_ goal: StudioGoal) -> String {
        if goal.multisport != nil { return "studioPhoto_quick" }
        return goal.family == .cycling ? "goalPhoto_ride" : "studioPhoto_race"
    }

    /// `others` are the finishing times of the other strategies, for their difference.
    static func model(_ s: RaceSnapshot, others: [PaceStrategy: Double] = [:], weatherBusy: Bool = false) -> RacePageModel {
        let goal = s.goal, day = goal.dueDay
        var title = StudioGoalText.title(goal)
        if let name = s.courseName, !name.isEmpty { title = name }
        var subtitle = day.map { StudioDateText.weekday($0) + " " + StudioDateText.dayOfMonth($0) } ?? ""
        if let start = s.setup.startMinute { subtitle += (subtitle.isEmpty ? "" : ", ") + RaceUnits.timeOfDay(start) }
        var figures: [RacePageModel.Figure] = []
        if let left = s.daysLeft {
            figures.append(.init(value: left > 1 ? "\(left)" : RaceText.countdown(left),
                                 label: left > 1 ? String(localized: "Days to go") : String(localized: "Race day")))
        }
        if let route = s.route {
            figures.append(.init(value: RaceUnits.distance(route.lengthM), label: String(localized: "Distance")))
            if !s.flat, route.hasElevation {
                figures.append(.init(value: RaceUnits.height(route.ascentM), label: String(localized: "Uphill")))
            }
        } else if let m = s.multisport {
            figures.append(.init(value: RaceUnits.distance(m.format.distanceM), label: String(localized: "Distance")))
        }
        return RacePageModel(goalId: goal.id, title: title, subtitle: subtitle, photo: photo(goal), figures: figures,
                             cards: cards(s, others: others, busy: weatherBusy), sheet: sheet(s, title: title),
                             editTitle: String(localized: "Change race details"))
    }

    // MARK: The order

    private static func cards(_ s: RaceSnapshot, others: [PaceStrategy: Double], busy: Bool) -> [RaceCardModel] {
        if let p = s.problem {
            // Without a plan the page says what is missing first; what does not need one still stands.
            var out = [missing(p)]
            if p != .stopped, p != .otherSport {
                if let c = course(s) { out.append(c) }
                if let w = weather(s, busy: busy) { out.append(w) }
                if let c = shoes(s) { out.append(c) }
            }
            return out
        }
        guard let b = s.basics else {
            // A race of several sports shows the parts it knows while another still lacks its value.
            return s.multisport.map { [missing($0), weather(s, busy: busy), MultisportCards.pacing($0), shoes(s)].compactMap { $0 } } ?? []
        }
        let after = (s.daysLeft ?? 1) < 0
        if after { return [recovery(s, b), time(s, b), course(s), shoes(s)].compactMap { $0 } }
        let near = s.daysLeft.map { $0 <= 7 } ?? false
        let calendar = [week(s, b), day(s, b)]
        let pace = s.plan.map { pacing(s, $0, others: others) } ?? s.multisport.map(MultisportCards.pacing)
        // The radar reads swim, ride and run together; a duathlon has no swim.
        let radar = s.multisport?.format.isTriathlon == false ? nil : RaceCardModel(kind: .radar, title: "")
        let body: [RaceCardModel?] = [course(s), pace, food(s, b), radar, sheetCard(s)]
        return ([time(s, b), weather(s, busy: busy)] + (near ? calendar + body : body + calendar)
            + [recovery(s, b), shoes(s)]).compactMap { $0 }
    }

    /// What a race of several sports still needs, all of it at once.
    private static func missing(_ m: MultisportRacePlan) -> RaceCardModel {
        let all = m.missing.map { (id: $0.rawValue, symbol: MultisportCards.symbol($0), words: RaceText.missing($0)) }
        var card = RaceCardModel(kind: .missing, title: all.first?.words.title ?? "", sub: all.first?.words.text)
        if all.count > 1 {
            card.title = String(localized: "Still missing for your time")
            card.sub = nil
            card.lines = all.map { RaceLine(id: $0.id, title: $0.words.title, detail: $0.words.text, symbol: $0.symbol) }
        }
        if m.missing.contains(where: { $0 != .bodyWeight }) {
            card.actions = [RaceAction(kind: .setup, title: String(localized: "Enter it"), prominent: true, step: RaceSetupStep.you.rawValue)]
        }
        return card
    }

    private static func missing(_ p: RaceSnapshot.Problem) -> RaceCardModel {
        let words = RaceText.problem(p)
        var card = RaceCardModel(kind: .missing, title: words.title, sub: words.text)
        switch p {
        case .noSpeed, .noPower:
            card.actions = [RaceAction(kind: .setup, title: String(localized: "Enter it"), prominent: true, step: RaceSetupStep.you.rawValue)]
        case .noHeights, .noDistance, .courseLost:
            card.actions = [RaceAction(kind: .setup, title: String(localized: "Set the course"), prominent: true, step: RaceSetupStep.course.rawValue)]
        case .stopped, .noWeight, .otherSport: break
        }
        return card
    }

    // MARK: Time

    private static func time(_ s: RaceSnapshot, _ b: RaceBasics) -> RaceCardModel {
        let f = b.finish
        var card = RaceCardModel(kind: .time, title: String(localized: "Your finishing time"), headline: RaceUnits.range(f))
        var values = [f.lowS, f.highS]
        if let t = s.ifToday { values.append(t.valueS) }
        if let t = s.goal.targetTimeS { values.append(Double(t)) }
        let low = values.min() ?? 0, span = max((values.max() ?? 1) - low, 1)
        // A tenth of room at both ends, so a mark never sits on the edge.
        func at(_ x: Double) -> Double { 0.1 + (x - low) / span * 0.8 }
        var marks: [RaceBand.Mark] = []
        if let t = s.goal.targetTimeS {
            marks.append(.init(at: at(Double(t)), label: String(localized: "Your target \(RaceUnits.short(Double(t)))")))
        }
        if let t = s.ifToday, abs(t.valueS - f.valueS) >= 30 {
            marks.append(.init(at: at(t.valueS), label: String(localized: "If it were today \(RaceUnits.short(t.valueS))")))
        }
        card.band = RaceBand(low: at(f.lowS), value: at(f.valueS), high: at(f.highS), marks: marks)
        card.sub = String(localized: "Estimate")
        var why: [String] = []
        if let form = s.form { why.append(RaceText.form(form)) }
        why += (s.plan?.course.notes ?? []).compactMap(RaceText.note)
        card.note = why.isEmpty ? nil : why.prefix(2).joined(separator: " ")
        if let m = s.multisport {
            card.lines = MultisportCards.times(m)
            card.info = String(localized: "Worked out from your pace or power in each sport, for a flat course without wind. Heat counts on the run. It does not count training still to come.")
            return card
        }
        card.info = s.setup.known == nil && s.sport != .cycling
            ? String(localized: "Worked out from your fastest recorded runs, the course and the weather. It does not count training still to come. A recent race result makes it more exact.")
            : String(localized: "Worked out from the value you entered or trained, the course and the weather. It does not count training still to come.")
        return card
    }

    // MARK: Weather

    private static func weather(_ s: RaceSnapshot, busy: Bool) -> RaceCardModel? {
        guard let left = s.daysLeft, left >= 0 else { return nil }
        var card = RaceCardModel(kind: .weather, title: String(localized: "Weather on the day"))
        if s.sources.weatherConsent == nil {
            card.sub = s.multisport == nil ? String(localized: "NOOP can read the forecast for your race and count heat and wind into your time.")
                                           : String(localized: "NOOP can read the forecast for your race and count the heat into your run.")
            card.info = consentInfo
            card.actions = [RaceAction(kind: .allowWeather, title: String(localized: "Turn weather on")),
                            RaceAction(kind: .denyWeather, title: String(localized: "Not now"))]
            return card
        }
        if s.sources.weatherConsent == false {
            card.sub = String(localized: "Weather is off, so your time is for a cool, calm day.")
            card.info = consentInfo
            card.actions = [RaceAction(kind: .allowWeather, title: String(localized: "Turn weather on"))]
            return card
        }
        guard s.setup.lat != nil else {
            card.sub = s.multisport == nil ? String(localized: "Where is the race? A GPX file tells it, or take the place where you train.")
                                           : String(localized: "Where is the race? Take the place where you train if it is close by.")
            card.actions = [RaceAction(kind: .trainingPlace, title: String(localized: "Near where I train"))]
            return card
        }
        guard let w = s.weather, let first = w.hours.first else {
            card.sub = busy ? String(localized: "Reading the weather…")
                : (s.sources.weather?.failed == true ? String(localized: "The weather could not be read. Your time is for a cool, calm day.")
                                                     : String(localized: "No weather yet. Your time is for a cool, calm day."))
            if !busy { card.actions = [RaceAction(kind: .fetchWeather, title: String(localized: "Try again"))] }
            return card
        }
        let hours = min(w.hours.count, max(1, Int((s.basics?.finish.valueS ?? 7_200) / 3_600) + 1))
        let during = w.hours.prefix(hours)
        let low = during.map(\.temperatureC).min() ?? first.temperatureC, high = during.map(\.temperatureC).max() ?? first.temperatureC
        if w.kind == .usual {
            let r = w.usualRangeC ?? low...high
            card.headline = String(localized: "\(RaceUnits.temperature(r.lowerBound)) to \(RaceUnits.temperature(r.upperBound))")
            card.sub = String(localized: "What this day was like in the last \(w.years) years. The real forecast comes about two weeks before.")
        } else {
            card.headline = RaceUnits.temperature(low) == RaceUnits.temperature(high) ? RaceUnits.temperature(low)
                : String(localized: "\(RaceUnits.temperature(low)) to \(RaceUnits.temperature(high))")
            let start = s.setup.startMinute ?? RaceWork.usualStart
            let step = max(1, Int((Double(hours) / 6).rounded(.up)))
            card.lines = during.enumerated().filter { $0.offset % step == 0 }.map { i, c in
                var parts = [String(localized: "Wind \(RaceUnits.speed(c.windMps))")]
                if c.rainMm >= 0.2 { parts.append(String(localized: "Rain")) }
                return RaceLine(id: "h\(i)", title: RaceUnits.timeOfDay(start / 60 * 60 + i * 60), detail: parts.joined(separator: ", "),
                                value: RaceUnits.temperature(c.temperatureC), symbol: RaceText.symbol(c))
            }
        }
        card.note = s.basics?.heat.flatMap(RaceText.heat)
        card.source = RaceText.source
        return card
    }

    static var consentInfo: String {
        String(localized: "NOOP asks Open-Meteo, a free weather service. It sends the place rounded to about 10 km and the dates, nothing about you. You can switch it off in Settings under Your data.")
    }

    // MARK: Course

    private static func course(_ s: RaceSnapshot) -> RaceCardModel? {
        guard let route = s.route else { return nil }
        var card = RaceCardModel(kind: .course, title: String(localized: "The course"))
        if s.flat {
            card.sub = String(localized: "Flat, over the distance alone. With your GPX file the hills count and every section gets its own pace.")
            card.actions = [RaceAction(kind: .setup, title: String(localized: "Add a GPX file"), step: RaceSetupStep.course.rawValue)]
            return card
        }
        card.chart = chart(route, climbs: s.climbs, stations: s.setup.stations)
        let climbs = s.climbs
        card.sub = !route.hasElevation ? String(localized: "The file has no heights.")
            : (climbs.isEmpty ? String(localized: "No long climbs.") : String(localized: "\(climbs.count) climbs"))
        card.shown = 3
        card.lines = climbs.enumerated().map { i, c in
            RaceLine(id: "c\(i)", title: String(localized: "Climb at \(RaceUnits.distance(c.startM))"),
                     detail: String(localized: "\(RaceUnits.distance(c.lengthM)) long, \(UnitFormatter.gradePercent(c.gradient)) on average"),
                     value: "+" + RaceUnits.height(c.gainM), symbol: "arrow.up.right", share: min(1, c.gradient / 0.15))
        }
        if let d = s.demand, !d.practise.isEmpty {
            card.note = String(localized: "Worth training for it: \(d.practise.prefix(3).map(RaceText.practice).joined(separator: ", ")).")
        }
        return card
    }

    static func chart(_ route: CourseRoute, climbs: [CourseClimb], stations: [AidStation]) -> RaceProfileChart {
        let n = route.samples.count, step = max(1, n / 180)
        var picked = stride(from: 0, to: n, by: step).map { route.samples[$0] }
        if let last = route.samples.last, picked.last?.distanceM != last.distanceM { picked.append(last) }
        let low = route.lowestM ?? 0, high = max(route.highestM ?? 0, low + 20)
        // A flat course stays low in the picture instead of being stretched into mountains.
        let span = max(high - low, 60), length = max(route.lengthM, 1)
        let unit = RaceUnits.unitM, units = route.lengthM / unit
        let every = [1.0, 2, 5, 10, 20, 25, 50, 100, 200, 250].first { units / $0 <= 5 } ?? 500
        let xs = stride(from: 0.0, through: units, by: every).map {
            RaceProfileChart.Tick(at: $0 * unit / length, label: $0 == 0 ? "0" : "\(Int($0)) \(UnitFormatter.distanceUnit(RaceUnits.distanceSystem))")
        }
        return RaceProfileChart(
            points: picked.map { .init(x: $0.distanceM / length, y: ($0.elevationM - low) / span) },
            climbs: climbs.map { .init(from: $0.startM / length, to: $0.endM / length, label: UnitFormatter.gradePercent($0.gradient)) },
            stations: stations.map { min(1, $0.distanceM / length) }, xTicks: xs,
            yTicks: route.hasElevation ? [.init(at: 0, label: RaceUnits.height(low)), .init(at: (high - low) / span, label: RaceUnits.height(high))] : [],
            spoken: String(localized: "Course over \(RaceUnits.distance(route.lengthM)), \(RaceUnits.height(route.ascentM)) uphill, between \(RaceUnits.height(low)) and \(RaceUnits.height(high)) high, long climbs: \(climbs.count)."))
    }

    // MARK: Pacing

    private static func pacing(_ s: RaceSnapshot, _ plan: EnduranceRacePlan, others: [PaceStrategy: Double]) -> RaceCardModel {
        let c = plan.course
        var card = RaceCardModel(kind: .pacing, title: String(localized: "How to pace it"))
        card.choices = plan.strategies.map { k in
            RaceChoiceItem(id: k.rawValue, title: RaceText.strategy(k),
                           detail: k == c.strategy ? "" : (others[k].map { RaceUnits.difference($0 - c.finish.valueS) } ?? ""),
                           selected: k == c.strategy)
        }
        card.sub = RaceText.strategyLine(c.strategy)
        card.info = plan.strategies.count < PaceStrategy.allCases.count
            ? String(localized: "All out is not offered because of your health settings or your age.")
            : String(localized: "The effort stays even, so the pace drops uphill and rises downhill. The time is when you arrive at the end of the part.")
        if s.flat {
            let splits = RaceSplits.course(c, route: s.route!, everyM: splitStep(s), shape: s.setup.shape)
            card.lines = splits.enumerated().map { i, x in
                RaceLine(id: "k\(i)", title: RaceUnits.distance(x.distanceM),
                         detail: s.sport == .cycling ? c.sections.first.map(RaceText.target) : nil, value: RaceUnits.clock(x.clockS),
                         symbol: "flag")
            }
            if s.sport != .cycling, let pace = c.sections.first?.secondsPerKm { card.headline = RaceUnits.pace(pace) }
        } else {
            let hardest = c.sections.map { abs($0.section.gradient) }.max() ?? 0
            card.lines = c.sections.map { x in
                var detail = RaceUnits.distance(x.section.startM) + ", " + String(localized: "\(RaceUnits.distance(x.section.lengthM)) long")
                if abs(x.section.gradient) >= 0.01 { detail += ", " + UnitFormatter.gradePercent(x.section.gradient) }
                if x.dark == true { detail += ", " + String(localized: "in the dark") }
                return RaceLine(id: "s\(x.id)", title: RaceText.target(x), detail: RaceText.section(x.section) + " · " + detail,
                                value: RaceUnits.clock(x.arrival.valueS), symbol: RaceText.symbol(x.section.kind),
                                share: hardest > 0 ? abs(x.section.gradient) / hardest : nil)
            }
        }
        let limits = plan.stations.filter { $0.limit == .tight || $0.limit == .missed }
        if let worst = limits.min(by: { ($0.spareS ?? 0) < ($1.spareS ?? 0) }) {
            card.note = worst.limit == .missed
                ? String(localized: "At this pace you miss the time limit at \(RaceUnits.distance(worst.station.distanceM)).")
                : String(localized: "The time limit at \(RaceUnits.distance(worst.station.distanceM)) is close: \(Int((worst.spareS ?? 0) / 60)) min to spare.")
        }
        return card
    }

    /// Every kilometre or mile up to 10, every 5 up to an ultra, then every 10.
    static func splitStep(_ s: RaceSnapshot) -> Double {
        let units = (s.route?.lengthM ?? 0) / RaceUnits.unitM
        return (units <= 12 ? 1 : (units <= 60 ? 5 : 10)) * RaceUnits.unitM
    }

    // MARK: Food

    private static func food(_ s: RaceSnapshot, _ b: RaceBasics) -> RaceCardModel {
        var card = RaceCardModel(kind: .food, title: String(localized: "Eating and drinking"))
        guard let f = b.fuel else {
            card.sub = s.sources.weightKg == nil ? String(localized: "Log your weight once, then the amounts show here.")
                                                 : RaceText.food(.askDoctor)
            return card
        }
        if f.carbsPerHour.upperBound > 0 {
            card.headline = String(localized: "\(f.carbsPerHour.lowerBound) to \(f.carbsPerHour.upperBound) g an hour")
            card.sub = String(localized: "Carbohydrate from gels, drinks or food. A gel has about 25 g.")
        } else {
            card.sub = RaceText.food(.sweetSip)
        }
        var lines: [RaceLine] = []
        if let l = f.loading {
            lines.append(RaceLine(id: "load", title: String(localized: "Before the race"),
                                  detail: String(localized: "Carbohydrate a day, for \(l.days) days"),
                                  value: span(l.gramsPerDay, "g"), symbol: "fork.knife"))
        }
        if let b = f.breakfastGrams {
            lines.append(RaceLine(id: "breakfast", title: String(localized: "Breakfast"), detail: String(localized: "Carbohydrate, about 3 hours before"),
                                  value: span(b, "g"), symbol: "sunrise.fill"))
        }
        lines.append(RaceLine(id: "drink", title: String(localized: "Drink"), detail: s.sources.sweat == nil
                                ? String(localized: "An hour, when you are thirsty") : String(localized: "An hour, from your sweat test"),
                              value: RaceUnits.drink(f.drinkMlPerHour), symbol: "drop.fill"))
        if let salt = f.sodiumMgPerHour {
            lines.append(RaceLine(id: "salt", title: String(localized: "Sodium"), detail: String(localized: "An hour, from drink or food"),
                                  value: span(salt, "mg"), symbol: "circle.grid.3x3.fill"))
        }
        lines += f.caffeine.enumerated().map { i, c in
            RaceLine(id: "caf\(i)", title: String(localized: "Caffeine"), detail: c.atS <= 0
                        ? String(localized: "\(Int(-c.atS / 60)) min before the start") : String(localized: "After \(RaceUnits.short(c.atS)) h"),
                     value: "\(c.mg) mg", symbol: "cup.and.saucer.fill")
        }
        // What to take from one station to the next; without stations one leg says the same as the hour above.
        if let m = s.multisport { lines = MultisportCards.food(m) + lines }
        if b.legs.count > 1 {
            lines += b.legs.enumerated().map { i, l in
                RaceLine(id: "leg\(i)", title: String(localized: "To \(RaceUnits.distance(l.toM))"), detail: RaceUnits.drink(Double(l.drinkMl)),
                         value: "\(l.carbsG) g", symbol: "mappin")
            }
        }
        card.lines = lines; card.shown = 5
        let first: [FuelNote] = [.hyponatremiaSigns, .askDoctor, .noCaffeine, .caffeineCostsSleep, .practiseFirst]
        card.note = first.first(where: f.notes.contains).map(RaceText.food)
        let rest = f.notes.filter { n in RaceText.food(n) != card.note && n != .sweetSip }
        card.info = rest.isEmpty ? nil : rest.map(RaceText.food).joined(separator: " ")
        if s.sources.sweat == nil {
            card.actions = [RaceAction(kind: .sweat, title: String(localized: "Measure how much you sweat"))]
        }
        return card
    }

    private static func span(_ r: ClosedRange<Int>, _ unit: String) -> String {
        String(localized: "\("\(r.lowerBound)") to \("\(r.upperBound)")") + " " + unit
    }

    // MARK: Week, day, card

    private static func week(_ s: RaceSnapshot, _ b: RaceBasics) -> RaceCardModel {
        var card = RaceCardModel(kind: .week, title: String(localized: "Race week"))
        card.shown = s.daysLeft.map { $0 <= 7 } == true ? 20 : 4
        let left = s.daysLeft
        card.lines = b.week.sorted { $0.daysBefore > $1.daysBefore }.enumerated().map { i, x in
            let w = RaceText.week(x.kind)
            let day = s.goal.dueDay.map { StudioDay.add($0, -x.daysBefore) }
            return RaceLine(id: "w\(i)", title: w.text, detail: day.map { StudioDateText.weekday($0) + " " + StudioDateText.dayOfMonth($0) }
                                ?? RaceText.daysBefore(x.daysBefore),
                            symbol: w.symbol, current: left == x.daysBefore, past: left.map { $0 < x.daysBefore } ?? false)
        }
        return card
    }

    private static func day(_ s: RaceSnapshot, _ b: RaceBasics) -> RaceCardModel {
        var card = RaceCardModel(kind: .day, title: String(localized: "Race day"))
        guard !b.day.isEmpty else {
            card.sub = String(localized: "With the start time, NOOP lays out the morning for you.")
            card.actions = [RaceAction(kind: .setup, title: String(localized: "Set the start time"), step: RaceSetupStep.day.rawValue)]
            return card
        }
        card.shown = s.daysLeft.map { $0 <= 1 } == true ? 20 : 4
        card.lines = b.day.enumerated().map { i, x in
            let w = RaceText.day(x.kind)
            return RaceLine(id: "d\(i)", title: w.text, value: RaceUnits.timeOfDay(x.minute), symbol: w.symbol, current: x.kind == .start)
        }
        if case .rises(_, let set)? = s.sun, let start = s.setup.startMinute, let f = b.day.last(where: { $0.kind == .finish }),
           Double(start) < set, Double(start) + Double(f.offset) > set {
            card.note = String(localized: "The sun sets at \(RaceUnits.timeOfDay(Int(set))). Take a lamp.")
        }
        return card
    }

    private static func sheetCard(_ s: RaceSnapshot) -> RaceCardModel {
        let ride = s.sport == .cycling
        var card = RaceCardModel(kind: .sheet, title: ride ? String(localized: "Handlebar card") : String(localized: "Run card"))
        card.sub = ride ? String(localized: "Every section with its power, as a narrow strip for your handlebar.")
                        : String(localized: "Your times on one small page, to print or keep on your phone.")
        if s.multisport != nil {
            card.title = String(localized: "Race card")
            card.sub = String(localized: "Every part with its target, the clock and what to eat, on one small page.")
        }
        card.actions = [RaceAction(kind: .share, title: String(localized: "Share as PDF"))]
        return card
    }

    static func sheet(_ s: RaceSnapshot, title: String) -> RaceSheetModel? {
        if let m = s.multisport { return MultisportCards.sheet(m, title: title) }
        guard let plan = s.plan, let route = s.route else { return nil }
        let ride = s.sport == .cycling, c = plan.course
        var rows: [RaceSheetModel.Row]
        if ride, !s.flat {
            rows = c.sections.map { x in
                .init(place: RaceUnits.distance(x.section.startM), target: RaceText.target(x), clock: RaceUnits.clock(x.arrival.valueS),
                      note: RaceText.section(x.section) + (abs(x.section.gradient) >= 0.01 ? " " + UnitFormatter.gradePercent(x.section.gradient) : ""))
            }
        } else {
            let splits = RaceSplits.course(c, route: route, everyM: splitStep(s), shape: s.setup.shape)
            rows = splits.indices.map { i in
                let x = splits[i], metres = x.distanceM - (i == 0 ? 0 : splits[i - 1].distanceM)
                return .init(place: RaceUnits.distance(x.distanceM),
                             target: ride ? (c.sections.first.map(RaceText.target) ?? "") : RaceUnits.pace(x.seconds / max(metres, 1) * 1_000),
                             clock: RaceUnits.clock(x.clockS), note: "")
            }
        }
        for st in plan.stations where !rows.isEmpty {
            // A station's line goes to the first split at or after it.
            let place = rows.indices.first { i in
                ride && !s.flat ? c.sections[i].section.endM >= st.station.distanceM
                                : Double(i + 1) * splitStep(s) >= st.station.distanceM
            } ?? rows.count - 1
            let name = st.station.name ?? String(localized: "Aid station")
            rows[place].note += (rows[place].note.isEmpty ? "" : ", ") + name
        }
        var foot: [String] = []
        if let f = plan.fuel {
            if f.carbsPerHour.upperBound > 0 {
                foot.append(String(localized: "Eat \(f.carbsPerHour.lowerBound) to \(f.carbsPerHour.upperBound) g an hour"))
            }
            foot.append(String(localized: "Drink \(RaceUnits.drink(f.drinkMlPerHour)) an hour"))
        }
        let columns = [String(localized: "Distance"), ride ? String(localized: "Power") : String(localized: "Pace"),
                       String(localized: "Clock"), ""]
        return RaceSheetModel(title: title, subtitle: RaceUnits.range(c.finish) + " · " + RaceText.strategy(c.strategy), columns: columns,
                              rows: rows, foot: foot, strip: ride)
    }

    // MARK: Recovery and shoes

    private static func recovery(_ s: RaceSnapshot, _ b: RaceBasics) -> RaceCardModel {
        let r = b.recovery
        var card = RaceCardModel(kind: .recovery, title: String(localized: "After the race"))
        let after = (s.daysLeft ?? 1) < 0
        if after, let p = s.recovery {
            card.headline = RaceText.phase(p)
            card.sub = RaceText.phaseLine(p)
        } else {
            card.sub = String(localized: "The first hard session comes after \(r.firstHardDay - 1) days.")
        }
        var from = 1
        for (phase, days) in [(RaceRecovery.Phase.rest, r.restDays), (.easy, r.easyDays), (.returning, r.returnDays)] where days > 0 {
            let to = from + days - 1
            card.lines.append(RaceLine(id: phase.rawValue, title: RaceText.phase(phase), detail: after && s.recovery == phase ? nil : RaceText.phaseLine(phase),
                                       value: from == to ? String(localized: "Day \(from)") : String(localized: "Day \(from) to \(to)"),
                                       symbol: phase == .rest ? "bed.double.fill" : (phase == .easy ? "leaf" : "arrow.up.right"),
                                       share: Double(days) / Double(max(1, r.restDays + r.easyDays + r.returnDays)),
                                       current: after && s.recovery == phase))
            from = to + 1
        }
        return card
    }

    private static func shoes(_ s: RaceSnapshot) -> RaceCardModel? {
        guard s.multisport != nil || (s.sport != .cycling && s.sport != nil) else { return nil }
        var card = RaceCardModel(kind: .shoes, title: String(localized: "Race shoes"))
        let pairs = s.sources.shoes.filter { !$0.retired }
        guard let pair = pairs.first(where: { $0.id == s.setup.shoeId }) ?? pairs.first(where: { $0.everydaySince != nil }) ?? pairs.first else {
            card.sub = String(localized: "Add your shoes and NOOP counts their distance, so the race pair is worn in but not worn out.")
            card.actions = [RaceAction(kind: .shoes, title: String(localized: "Add shoes"))]
            return card
        }
        let used = s.sources.shoeMetres[pair.id] ?? pair.startM
        card.headline = pair.name
        card.sub = RaceUnits.distance(used)
        let raceM = s.multisport?.legs.filter { $0.family == .running }.reduce(0) { $0 + $1.distanceM } ?? s.route?.lengthM ?? 0
        let ready = ShoeMileage.readyForRace(usedM: used, plannedBeforeM: 0, raceM: raceM, kind: pair.kind)
        if ready { card.note = String(localized: "Worn in and good for the race.") }
        else if used < ShoeMileage.wornInM { card.note = String(localized: "Run at least \(RaceUnits.distance(ShoeMileage.wornInM)) in them before the race.") }
        else { card.note = String(localized: "They would be worn out by the finish. Think about a fresh pair, worn in before.") }
        card.actions = [RaceAction(kind: .shoes, title: String(localized: "Your shoes"))]
        return card
    }
}

// MARK: - Triathlon and duathlon

/// The parts of the race page only a race of several sports has: `MultisportRacePlan` in words.
private enum MultisportCards {
    static func title(_ leg: MultisportRacePlan.Leg) -> String {
        "\(StudioKind.name(leg.family)), \(RaceUnits.distance(leg.distanceM))"
    }

    /// The change after part `i`, named by where it leads.
    static func change(_ m: MultisportRacePlan, after i: Int) -> String {
        m.legs.indices.contains(i + 1) && m.legs[i + 1].family == .cycling ? String(localized: "Change to the bike")
                                                                           : String(localized: "Change to the run")
    }

    static let changeSymbol = "arrow.left.arrow.right"

    static func symbol(_ m: MultisportRacePlan.Missing) -> String {
        switch m {
        case .swimThreshold: return StudioKind.symbol(.swimming)
        case .rideThreshold: return StudioKind.symbol(.cycling)
        case .runThreshold: return StudioKind.symbol(.running)
        case .bodyWeight: return "scalemass"
        }
    }

    /// One row for each part and each change, in the order of the race.
    static func times(_ m: MultisportRacePlan) -> [RaceLine] {
        var out: [RaceLine] = []
        for (i, leg) in m.legs.enumerated() {
            out.append(RaceLine(id: "part\(i)", title: title(leg), detail: leg.time.map(RaceUnits.range),
                                value: leg.time.map { RaceUnits.short($0.valueS) }, symbol: StudioKind.symbol(leg.family)))
            guard i < m.changes.count else { continue }
            out.append(RaceLine(id: "change\(i)", title: change(m, after: i), detail: RaceUnits.range(m.changes[i]),
                                value: RaceUnits.short(m.changes[i].valueS), symbol: changeSymbol))
        }
        return out
    }

    /// What to hold: watts on the bike, a pace in the water and on foot; how it feels while the value is unknown.
    static func target(_ leg: MultisportRacePlan.Leg) -> String {
        if let w = leg.watts { return String(localized: "\(w.lowerBound) to \(w.upperBound) W") }
        guard let p = leg.pace else { return StudioKind.effortWord(leg.effort) }
        if leg.family == .swimming {
            return String(localized: "\(RaceUnits.clock(Double(p.lowerBound))) to \(RaceUnits.clock(Double(p.upperBound)))") + " /100 m"
        }
        return RaceUnits.pace(Double(p.lowerBound + p.upperBound) / 2)
    }

    static func pacing(_ m: MultisportRacePlan) -> RaceCardModel {
        var card = RaceCardModel(kind: .pacing, title: String(localized: "How to pace it"))
        card.sub = String(localized: "Each part a little calmer than you could do it alone, so the next one still works.")
        card.lines = m.legs.enumerated().map { i, leg in
            var line = RaceLine(id: "pace\(i)", title: title(leg), value: target(leg), symbol: StudioKind.symbol(leg.family))
            switch leg.family {
            case .cycling:
                line.detail = leg.thresholdShare.map { String(localized: "Race effort on the bike: \(Int(($0 * 100).rounded())) % of your threshold power") }
            case .running where i == 0:
                line.detail = String(localized: "Held back a little for what follows")
            case .running:
                line.detail = leg.slowerAfterRide.map { String(localized: "About \(Int(($0.value * 100).rounded())) % slower than without the ride") }
            default:
                line.detail = String(localized: "Find a calm rhythm, do not chase the first group")
            }
            return line
        }
        card.info = String(localized: "The ride stays below what you could hold for its length, so your legs still run afterwards. The first minutes on foot feel heavy for almost everyone.")
        return card
    }

    /// What goes in on each part. The water has none.
    static func food(_ m: MultisportRacePlan) -> [RaceLine] {
        m.legs.enumerated().compactMap { i, leg in
            guard leg.family != .swimming, let carbs = leg.carbsG, let drink = leg.drinkMl, carbs + drink > 0 else { return nil }
            let title = leg.family == .cycling ? String(localized: "On the bike")
                : (i == 0 ? String(localized: "On the first run") : String(localized: "On the run"))
            return RaceLine(id: "eat\(i)", title: title, detail: carbs > 0 ? String(localized: "Carbohydrate, with \(RaceUnits.drink(Double(drink))) to drink") : nil,
                            value: carbs > 0 ? "\(carbs) g" : RaceUnits.drink(Double(drink)), symbol: StudioKind.symbol(leg.family))
        }
    }

    /// The race on one small page: each part and change with its target, the race clock at its end and the food.
    static func sheet(_ m: MultisportRacePlan, title: String) -> RaceSheetModel? {
        guard let finish = m.finish else { return nil }
        var rows: [RaceSheetModel.Row] = [], clock = 0.0
        for (i, leg) in m.legs.enumerated() {
            clock += leg.time?.valueS ?? 0
            var note: [String] = []
            if let g = leg.carbsG, g > 0 { note.append("\(g) g") }
            if let ml = leg.drinkMl, ml > 0 { note.append(RaceUnits.drink(Double(ml))) }
            rows.append(.init(place: MultisportCards.title(leg), target: target(leg), clock: RaceUnits.clock(clock), note: note.joined(separator: ", ")))
            guard i < m.changes.count else { continue }
            clock += m.changes[i].valueS
            rows.append(.init(place: change(m, after: i), target: RaceUnits.short(m.changes[i].valueS), clock: RaceUnits.clock(clock), note: ""))
        }
        var foot: [String] = []
        if let f = m.fuel {
            if f.carbsPerHour.upperBound > 0 {
                foot.append(String(localized: "Eat \(f.carbsPerHour.lowerBound) to \(f.carbsPerHour.upperBound) g an hour"))
            }
            foot.append(String(localized: "Drink \(RaceUnits.drink(f.drinkMlPerHour)) an hour"))
        }
        return RaceSheetModel(title: title, subtitle: RaceUnits.range(finish),
                              columns: [String(localized: "Part"), String(localized: "Target"), String(localized: "Clock"), ""],
                              rows: rows, foot: foot, strip: false)
    }
}
