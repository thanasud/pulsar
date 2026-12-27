import Foundation
import StrandCore
import StrandTraining
import WhoopStore

// The race setup, the shoes and the sweat test as forms in words (G35, G38). Both phones draw the same few kinds of
// row; a tap sends the row's id with a value back to `apply`, so every rule and every range lives here once.
//
// Analysis migration required: no.

struct RaceFormField: Codable, Equatable, Identifiable {
    enum Kind: String, Codable {
        /// One of `options`, as a menu.
        case choice
        /// One of `options`, large and side by side.
        case tiles
        /// Any of `options`.
        case chips
        case toggle
        /// `up` and `down` are the values of the two buttons, nil at the end of the range.
        case stepper
        /// `value` is minutes after midnight.
        case time
        case text
        /// Opens or does something: `courseFile` opens the file picker, everything else goes to `apply`.
        case button
        case danger
    }
    struct Option: Codable, Equatable, Identifiable { var id: String; var title: String; var on: Bool }

    var id: String
    var kind: Kind
    var title: String
    var detail: String? = nil
    /// What stands at the end of the row; for `text` and `time` the value itself.
    var value: String = ""
    var on = false
    var options: [Option] = []
    var up: String? = nil
    var down: String? = nil
    var symbol: String? = nil
}

struct RaceFormSection: Codable, Equatable, Identifiable {
    var id: String
    var title: String? = nil
    var footer: String? = nil
    var fields: [RaceFormField]
}

struct RaceFormPage: Codable, Equatable {
    struct Preview: Codable, Equatable { var title: String; var value: String; var detail: String? = nil }
    var title: String
    var lead: String?
    var sections: [RaceFormSection]
    /// Stays in view while the wearer answers.
    var preview: Preview?
    var step = 0
    var steps = 1
    /// The one filled button; nil on a page that saves by itself.
    var done: String?
    var error: String? = nil
}

private extension RaceFormField {
    static func choice(_ id: String, _ title: String, _ options: [(String, String)], _ selected: String, detail: String? = nil,
                       kind: Kind = .choice) -> RaceFormField {
        RaceFormField(id: id, kind: kind, title: title, detail: detail, value: options.first { $0.0 == selected }?.1 ?? "",
                      options: options.map { Option(id: $0.0, title: $0.1, on: $0.0 == selected) })
    }
    static func toggle(_ id: String, _ title: String, _ on: Bool, detail: String? = nil) -> RaceFormField {
        RaceFormField(id: id, kind: .toggle, title: title, detail: detail, on: on)
    }
    static func stepper(_ id: String, _ title: String, _ value: String, _ number: Double, _ range: ClosedRange<Double>,
                        by step: Double, detail: String? = nil) -> RaceFormField {
        RaceFormField(id: id, kind: .stepper, title: title, detail: detail, value: value,
                      up: number + step <= range.upperBound + step * 0.01 ? "\(number + step)" : nil,
                      down: number - step >= range.lowerBound - step * 0.01 ? "\(max(range.lowerBound, number - step))" : nil)
    }
}

// MARK: - The race setup

enum RaceSetupStep: Int, CaseIterable, Codable {
    case course, day, you, way, food

    /// The steps of a goal's race. A race of several sports has no aid stations or ground to name here.
    static func steps(_ goal: StudioGoal) -> [RaceSetupStep] {
        goal.multisport == nil ? allCases : [.course, .day, .you, .food]
    }

    func title(_ goal: StudioGoal) -> String {
        switch self {
        case .course: return goal.multisport == nil ? String(localized: "The course") : String(localized: "The race")
        case .day: return String(localized: "Day and start")
        case .you: return String(localized: "You")
        case .way: return String(localized: "On the way")
        case .food: return String(localized: "Eating and habits")
        }
    }
}

/// One open race setup: the goal with its answers so far, over the sources read when it opened.
struct RaceSetupDraft: Sendable {
    var sources: RaceSources
    /// The threshold power the wearer states, a part of the plan's own setup.
    var powerW: Int?
    /// The plan already runs: its day, sport and distance stay as they were planned.
    var followed: Bool
    var step = RaceSetupStep.course
    /// The station whose rows are open.
    var openStation: Int?
    var error: String?
    /// The profile without the stated power, so taking the power back restores the measured value.
    private let measured: AthleteProfile

    var goal: StudioGoal { get { sources.goal } set { sources.goal = newValue } }
    var setup: RaceSetup { get { goal.race ?? RaceSetup() } set { goal.race = newValue } }

    init(sources: RaceSources, measured: AthleteProfile, powerW: Int?, followed: Bool, step: RaceSetupStep = .course) {
        self.sources = sources; self.measured = measured; self.powerW = powerW; self.followed = followed
        self.step = RaceSetupStep.steps(sources.goal).contains(step) ? step : .course
        if goal.race == nil { goal.race = RaceSetup() }
    }

    // MARK: Moving

    mutating func go(_ by: Int) {
        error = nil
        let next = at + by
        if steps.indices.contains(next) { step = steps[next] }
    }

    /// Takes a read course in, or says why there is none.
    mutating func attach(_ course: StoredCourse?) {
        error = nil
        RaceLibrary.attach(course, to: &sources.goal)
        sources.course = course
    }

    private var steps: [RaceSetupStep] { RaceSetupStep.steps(goal) }
    private var at: Int { steps.firstIndex(of: step) ?? 0 }
    private var format: StudioMultisport.Format? { goal.multisport?.format }

    // MARK: The rows

    func page() -> RaceFormPage {
        let s = RaceWork.snapshot(sources)
        var page = RaceFormPage(title: step.title(goal), lead: lead, sections: sections(s), preview: preview(s), step: at,
                                steps: steps.count,
                                done: at == steps.count - 1 ? String(localized: "Done") : String(localized: "Next"))
        page.error = error
        return page
    }

    private var lead: String {
        switch step {
        case .course where format != nil:
            return format?.isTriathlon == true ? String(localized: "Where you swim, and how long your two changes take.")
                                               : String(localized: "How long your two changes take.")
        case .you where format != nil: return String(localized: "One value for each sport. What your training has shown is already filled in.")
        case .course: return String(localized: "Your own GPX file makes the time and the pacing right for its hills.")
        case .day: return String(localized: "The start time decides heat, darkness and when you get up.")
        case .you: return ride ? String(localized: "What you can hold and how you sit on the bike.")
                               : String(localized: "One recent result tells more than anything else.")
        case .way: return String(localized: "Aid stations and time limits. Leave this empty if there are none.")
        case .food: return String(localized: "Your body only takes in what it has practised.")
        }
    }

    private var ride: Bool { goal.family == .cycling }

    private func preview(_ s: RaceSnapshot) -> RaceFormPage.Preview {
        if let f = s.basics?.finish {
            let hills = !s.flat && s.route?.hasElevation == true
            return .init(title: String(localized: "Your finishing time"), value: RaceUnits.range(f),
                         detail: hills ? String(localized: "with \(RaceUnits.height(s.route?.ascentM ?? 0)) uphill") : nil)
        }
        let p = s.problem.map(RaceText.problem) ?? s.multisport?.missing.first.map(RaceText.missing)
        return .init(title: String(localized: "Your finishing time"), value: "–", detail: p?.title)
    }

    private func sections(_ s: RaceSnapshot) -> [RaceFormSection] {
        switch step {
        case .course: return format.map(multisportSections) ?? courseSections(s)
        case .day: return daySections
        case .you where format != nil: return youSections
        case .you: return ride ? rideSections : runSections
        case .way: return waySections(s)
        case .food: return foodSections
        }
    }

    /// Where the swim is and how long the changes take: all a race of several sports asks about its course.
    private func multisportSections(_ f: StudioMultisport.Format) -> [RaceFormSection] {
        var out: [RaceFormSection] = []
        if f.isTriathlon {
            var swim: [RaceFormField] = [
                .choice("poolSwim", String(localized: "Where you swim"), [("false", String(localized: "Open water")), ("true", String(localized: "Pool"))],
                        setup.poolSwim ? "true" : "false", kind: .tiles),
            ]
            if !setup.poolSwim {
                swim.append(.toggle("wetsuit", String(localized: "I will wear a wetsuit"), setup.wetsuit,
                                    detail: String(localized: "It makes most swimmers a little faster. Your race decides on the day whether it is allowed.")))
            }
            out.append(RaceFormSection(id: "swim", fields: swim))
        }
        let usual = MultisportRace.usualChange(f)
        func change(_ id: String, _ title: String, _ own: Int?, _ detail: String) -> RaceFormField {
            let s = own.map(Double.init) ?? usual
            return .stepper(id, title, RaceUnits.clock(s) + " min", s, Self.changeRange, by: 15, detail: detail)
        }
        out.append(RaceFormSection(id: "changes", title: String(localized: "Your changes"),
                                   footer: String(localized: "It starts at what is usual for this distance. From the end of one part until you are moving again."), fields: [
            change("change1", String(localized: "Change to the bike"), setup.firstChangeS, String(localized: "Shoes, helmet, number")),
            change("change2", String(localized: "Change to the run"), setup.secondChangeS, String(localized: "Put the bike back, change shoes")),
        ]))
        return out
    }

    static let changeRange = 15.0...1_800

    /// One value for each sport, the bicycle, and nothing about how to race it: the shares of a race of several sports
    /// follow from its length.
    private var youSections: [RaceFormSection] {
        var out: [RaceFormSection] = []
        if format?.isTriathlon == true {
            let title = String(localized: "Swim pace for half an hour")
            let field: RaceFormField = sources.profile.criticalSwimSpeed.map {
                RaceFormField(id: "swimShown", kind: .button, title: title, detail: String(localized: "From your swims or your swim test"),
                              value: Self.swimPace(Int((100 / max(0.1, $0.value)).rounded())))
            } ?? .choice("swimPace", title, [("", String(localized: "Not sure"))] + Self.swimPaces.map { ("\($0)", Self.swimPace($0)) },
                         setup.swimPace100S.map(String.init) ?? "")
            out.append(RaceFormSection(id: "swimPace", fields: [field]))
        }
        return out + rideSections.filter { $0.id != "strategy" } + runSections.filter { $0.id == "known" }
    }

    static let swimPaces = Array(stride(from: 70, through: 240, by: 5))
    static func swimPace(_ s: Int) -> String { RaceUnits.clock(Double(s)) + " /100 m" }

    private func courseSections(_ s: RaceSnapshot) -> [RaceFormSection] {
        var out: [RaceFormSection] = []
        if let course = sources.course, setup.courseId != nil {
            let route = course.route
            out.append(RaceFormSection(id: "file", title: course.name.isEmpty ? String(localized: "Your GPX file") : course.name, fields: [
                RaceFormField(id: "length", kind: .button, title: String(localized: "Distance"), value: RaceUnits.distance(route?.lengthM ?? 0)),
                RaceFormField(id: "ascent", kind: .button, title: String(localized: "Uphill"),
                              value: route?.hasElevation == true ? RaceUnits.height(route?.ascentM ?? 0) : String(localized: "not in the file")),
                RaceFormField(id: "courseFile", kind: .button, title: String(localized: "Choose another file"), symbol: "doc.badge.plus"),
                RaceFormField(id: "courseOff", kind: .danger, title: String(localized: "Use a flat distance instead"), symbol: "xmark"),
            ]))
        } else {
            out.append(RaceFormSection(id: "file", footer: String(localized: "Many races offer the file on their website. It stays on this phone."), fields: [
                RaceFormField(id: "courseFile", kind: .button, title: String(localized: "Add a GPX file"), symbol: "doc.badge.plus"),
            ]))
            if !followed { out.append(distanceSection) }
        }
        var sport: [RaceFormField] = []
        if !followed {
            sport.append(.choice("family", String(localized: "Sport"), [PlannedDay.Family.running, .cycling].map { ($0.rawValue, StudioKind.name($0)) },
                                 (goal.family ?? .running).rawValue, kind: .tiles))
        }
        if !ride {
            sport.append(.toggle("trail", String(localized: "Off the road"), setup.trail,
                                 detail: String(localized: "Paths and trails. Then you can rate how rough each part is.")))
        }
        if !sport.isEmpty { out.append(RaceFormSection(id: "sport", fields: sport)) }
        return out
    }

    private var distanceSection: RaceFormSection {
        let d = goal.distanceM ?? 10_000
        var presets: [(String, Double)] = ride ? [("50 km", 50_000), ("100 km", 100_000), ("150 km", 150_000), ("200 km", 200_000)]
            : StudioGoalDetailLogic.distances + [("50 km", 50_000), ("100 km", 100_000), (String(localized: "100 miles"), 160_934)]
        if !presets.contains(where: { abs($0.1 - d) < 1 }) { presets.append((RaceUnits.distance(d), d)) }
        let unit = RaceUnits.unitM
        return RaceFormSection(id: "distance", title: String(localized: "Or a flat distance"), fields: [
            .choice("distance", String(localized: "Distance"), presets.map { ("\($0.1)", $0.0) },
                    "\(presets.first { abs($0.1 - d) < 1 }?.1 ?? d)"),
            .stepper("distance", String(localized: "Fine adjustment"), RaceUnits.distance(d), d, 1_000...(ride ? 400_000 : 170_000), by: unit),
        ])
    }

    private var daySections: [RaceFormSection] {
        var out: [RaceFormSection] = []
        out.append(RaceFormSection(id: "start", fields: [
            .toggle("hasStart", String(localized: "I know the start time"), setup.startMinute != nil),
        ] + (setup.startMinute.map { [RaceFormField(id: "start", kind: .time, title: String(localized: "Start time"), value: "\($0)")] } ?? [])
          + [.stepper("travel", String(localized: "Way to the start"), String(localized: "\(setup.travelMinutes) min"),
                      Double(setup.travelMinutes), 0...600, by: 15)]))
        var place: [RaceFormField] = []
        if let lat = setup.lat, let lon = setup.lon {
            place.append(RaceFormField(id: "placeShown", kind: .button, title: String(localized: "Place"),
                                       value: String(format: "%.1f°, %.1f°", lat, lon)))
            place.append(RaceFormField(id: "placeOff", kind: .danger, title: String(localized: "Remove the place"), symbol: "xmark"))
        } else {
            place.append(RaceFormField(id: "placeTraining", kind: .button, title: String(localized: "Near where I train"), symbol: "location.fill"))
        }
        out.append(RaceFormSection(id: "place", title: String(localized: "Where it starts"),
                                   footer: format != nil ? String(localized: "Rounded to about 10 km before it is stored.")
                                       : String(localized: "Rounded to about 10 km before it is stored. A GPX file sets it by itself."), fields: place))
        out.append(RaceFormSection(id: "weather", footer: RacePage.consentInfo, fields: [
            .toggle("weather", String(localized: "Read the weather for this race"), sources.weatherConsent == true),
        ]))
        out.append(RaceFormSection(id: "height", fields: heightFields))
        return out
    }

    private var heightFields: [RaceFormField] {
        let unit = RaceUnits.imperial ? 304.8 : 100.0
        let heat = RaceFormField.toggle("heat", String(localized: "I have trained in the heat"), setup.usedToHeat,
                                        detail: String(localized: "On most days of the two weeks before the race."))
        // Without a course there is no height to compare with.
        guard format == nil else { return [heat] }
        return [.stepper("lives", String(localized: "How high you live"), RaceUnits.height(setup.livesAtM), setup.livesAtM, 0...4_000, by: unit), heat]
    }

    private var runSections: [RaceFormSection] {
        let k = setup.known
        var fields: [RaceFormField] = [
            .toggle("known", String(localized: "I have a recent race result"), k != nil,
                    detail: sources.profile.criticalSpeed == nil ? nil : String(localized: "Without one NOOP reads your speed from your recorded runs.")),
        ]
        if let k {
            let presets = StudioGoalDetailLogic.distances
            fields.append(.choice("knownDistance", String(localized: "Distance"), presets.map { ("\($0.1)", $0.0) },
                                  "\(presets.min { abs($0.1 - k.distanceM) < abs($1.1 - k.distanceM) }?.1 ?? 10_000)"))
            let s = Int(k.seconds.rounded())
            fields.append(.choice("knownHours", String(localized: "Hours"), (0...9).map { ("\($0)", "\($0)") }, "\(s / 3_600)"))
            fields.append(.choice("knownMinutes", String(localized: "Minutes"), (0...59).map { ("\($0)", "\($0)") }, "\(s % 3_600 / 60)"))
            fields.append(.choice("knownSeconds", String(localized: "Seconds"), (0...59).map { ("\($0)", "\($0)") }, "\(s % 60)"))
        }
        return [RaceFormSection(id: "known", footer: String(localized: "From the last three months, run as fast as you could."), fields: fields)]
            + [strategySection]
            + [RaceFormSection(id: "shape", fields: [
                .choice("shape", String(localized: "Second half"), [(SplitShape.even.rawValue, String(localized: "Same effort")),
                                                                    (SplitShape.secondHalfFaster.rawValue, String(localized: "A little faster"))], setup.shape.rawValue)])]
    }

    private var strategySection: RaceFormSection {
        let allowed = sources.safety.strategies
        let now = allowed.contains(setup.strategy) ? setup.strategy : (allowed.last ?? .steady)
        return RaceFormSection(id: "strategy", title: String(localized: "How do you want to race?"), footer: RaceText.strategyLine(now), fields: [
            .choice("strategy", String(localized: "How do you want to race?"), allowed.map { ($0.rawValue, RaceText.strategy($0)) }, now.rawValue, kind: .tiles),
        ])
    }

    private var rideSections: [RaceFormSection] {
        // A power read from recorded rides goes before a stated one, as everywhere in the Studio.
        let power: RaceFormField = measured.criticalPower.map {
            RaceFormField(id: "powerShown", kind: .button, title: String(localized: "Threshold power"),
                          detail: String(localized: "Read from your rides"), value: String(localized: "\(Int($0.value.rounded())) W"))
        } ?? .choice("power", String(localized: "Threshold power"),
                     [("", String(localized: "Not sure"))] + StudioBuilderState.powerOptions.map { ("\($0)", String(localized: "\($0) W")) },
                     powerW.map(String.init) ?? "")
        return [
            RaceFormSection(id: "power", footer: String(localized: "The power you can hold for about an hour."), fields: [power]),
            strategySection,
            RaceFormSection(id: "bike", title: String(localized: "Your bike"), fields: [
                .choice("position", String(localized: "How you sit"), RidePosition.allCases.map { ($0.rawValue, Self.position($0)) }, setup.position.rawValue),
                .choice("surface", String(localized: "Road"), RideSurface.allCases.map { ($0.rawValue, Self.surface($0)) }, setup.surface.rawValue),
                .stepper("gear", String(localized: "Bike and luggage"), RaceUnits.weight(setup.gearKg), setup.gearKg, 5...40,
                         by: UnitPrefs.bodySystem == .imperial ? 0.453_592_37 : 0.5)]),
        ]
    }

    static func position(_ p: RidePosition) -> String {
        switch p {
        case .upright: return String(localized: "Upright")
        case .hoods: return String(localized: "Hands on the hoods")
        case .drops: return String(localized: "Low, in the drops")
        case .aeroBars: return String(localized: "Aero bars")
        }
    }

    static func surface(_ s: RideSurface) -> String {
        switch s {
        case .asphalt: return String(localized: "Smooth asphalt")
        case .roughAsphalt: return String(localized: "Normal asphalt")
        case .gravel: return String(localized: "Gravel")
        case .trail: return String(localized: "Trail")
        }
    }

    // MARK: Stations and ground

    static func offer(_ o: AidStation.Offer) -> String {
        switch o {
        case .water: return String(localized: "Water")
        case .sportsDrink: return String(localized: "Sports drink")
        case .food: return String(localized: "Food")
        case .dropBag: return String(localized: "Own bag")
        case .crew: return String(localized: "Your crew")
        }
    }

    private func waySections(_ s: RaceSnapshot) -> [RaceFormSection] {
        let length = s.route?.lengthM ?? goal.distanceM ?? 0
        var out = setup.stations.enumerated().map { i, st -> RaceFormSection in
            let open = openStation == i
            var fields = [RaceFormField(id: "station.\(i)", kind: .button, title: String(localized: "Aid station \(i + 1)"),
                                        detail: st.offers.map(Self.offer).joined(separator: ", "), value: RaceUnits.distance(st.distanceM),
                                        symbol: open ? "chevron.up" : "chevron.down")]
            guard open else { return RaceFormSection(id: "station\(i)", fields: fields) }
            fields += [
                .stepper("station.\(i).at", String(localized: "At"), RaceUnits.distance(st.distanceM), st.distanceM, 0...max(length, 1), by: RaceUnits.unitM / 2),
                RaceFormField(id: "station.\(i).offers", kind: .chips, title: String(localized: "What you get there"),
                              options: AidStation.Offer.allCases.map { .init(id: $0.rawValue, title: Self.offer($0), on: st.offers.contains($0)) }),
                .stepper("station.\(i).stop", String(localized: "Stop"), String(localized: "\(Int(st.stopS / 60)) min"), st.stopS / 60, 0...60, by: 1),
                .stepper("station.\(i).cutoff", String(localized: "Time limit after the start"),
                         st.cutoffS.map { RaceUnits.short(max($0, 3_600)) + " h" } ?? String(localized: "None"), (st.cutoffS ?? 0) / 60, 0...(48 * 60), by: 15),
                RaceFormField(id: "station.\(i).remove", kind: .danger, title: String(localized: "Remove this station"), symbol: "trash"),
            ]
            return RaceFormSection(id: "station\(i)", fields: fields)
        }
        out.append(RaceFormSection(id: "add", fields: [RaceFormField(id: "stationAdd", kind: .button, title: String(localized: "Add an aid station"), symbol: "plus")]))
        if s.sport == .trail, !s.flat, let route = s.route {
            let sections = CourseSections.sections(route, sport: .trail, terrain: setup.terrain)
            let none = [("", String(localized: "Not rated"))]
            out.append(RaceFormSection(id: "ground", title: String(localized: "How rough is the ground?"),
                                       footer: String(localized: "Only rate what you know. Rough ground adds time."),
                                       fields: sections.map { x in
                .choice("ground.\(Int(x.startM)).\(Int(x.endM))", "\(RaceText.section(x)), \(RaceUnits.distance(x.startM))",
                        none + TerrainDifficulty.allCases.map { ($0.rawValue, RaceText.terrain($0)) }, x.terrain?.rawValue ?? "",
                        detail: String(localized: "\(RaceUnits.distance(x.lengthM)) long"))
            }))
        }
        return out
    }

    private var foodSections: [RaceFormSection] {
        let carbs = [0, 30, 45, 60, 75, 90, 105, 120]
        var out = [RaceFormSection(id: "food", footer: String(localized: "A gel has about 25 g, half a litre of sports drink about 30 g."), fields: [
            .choice("carbs", String(localized: "Carbohydrate an hour in long sessions"),
                    [("", String(localized: "Never tried"))] + carbs.dropFirst().map { ("\($0)", "\($0) g") }, setup.trainedCarbs.map { "\(Int($0))" } ?? ""),
            .toggle("caffeine", String(localized: "I use caffeine in training"), setup.usedToCaffeine),
        ])]
        let pairs = sources.shoes.filter { !$0.retired }
        if !ride, !pairs.isEmpty {
            out.append(RaceFormSection(id: "shoes", fields: [
                .choice("shoe", String(localized: "Race shoes"), [("", String(localized: "Not decided"))] + pairs.map { ($0.id, $0.name) }, setup.shoeId ?? ""),
            ]))
        }
        return out
    }

    // MARK: Answers

    /// One answer. The rows that need the store or the phone (`courseFile`, `courseOff`, `placeTraining`, `weather`)
    /// are answered by the controller.
    mutating func apply(_ id: String, _ value: String) {
        error = nil
        let on = value == "true", number = Double(value).flatMap { $0.isFinite ? $0 : nil }
        switch id {
        case "distance": if let number, !followed, format == nil { goal.distanceM = min(1_000_000, max(400, number)) }
        case "family":
            guard !followed, format == nil, let f = PlannedDay.Family(rawValue: value), f != goal.family else { return }
            goal.family = f
            if f == .cycling { setup.trail = false; goal.distanceM = setup.courseId == nil ? 100_000 : goal.distanceM }
            else if setup.courseId == nil { goal.distanceM = 10_000 }
        case "trail": setup.trail = on; if !on { setup.terrain = [] }
        case "hasStart": setup.startMinute = on ? RaceWork.usualStart : nil
        case "start": if let number { setup.startMinute = min(1_439, max(0, Int(number))) }
        case "travel": if let number { setup.travelMinutes = min(600, max(0, Int(number.rounded()))) }
        case "placeOff": setup.setPlace(lat: nil, lon: nil)
        case "lives": if let number { setup.livesAtM = min(4_000, max(0, number)) }
        case "heat": setup.usedToHeat = on
        case "known": setup.known = on ? RunReference(distanceM: 10_000, seconds: 3_300) : nil
        case "knownDistance", "knownHours", "knownMinutes", "knownSeconds": if let number { applyKnown(id, number) }
        case "strategy": if let s = PaceStrategy(rawValue: value), sources.safety.strategies.contains(s) { setup.strategy = s }
        case "shape": if let s = SplitShape(rawValue: value) { setup.shape = s }
        case "power":
            powerW = Int(value)
            var statement = StudioSetup(); statement.statedCriticalPowerW = powerW
            sources.profile.criticalPower = statement.effectiveProfile(measured).criticalPower
        case "position": if let p = RidePosition(rawValue: value) { setup.position = p }
        case "surface": if let s = RideSurface(rawValue: value) { setup.surface = s }
        case "gear": if let number { setup.gearKg = min(40, max(5, number)) }
        case "poolSwim": setup.poolSwim = on; if on { setup.wetsuit = false }
        case "wetsuit": setup.wetsuit = on
        case "change1": if let number { setup.firstChangeS = Self.change(number) }
        case "change2": if let number { setup.secondChangeS = Self.change(number) }
        case "swimPace": setup.swimPace100S = Int(value)
        case "carbs": setup.trainedCarbs = number
        case "caffeine": setup.usedToCaffeine = on
        case "shoe": setup.shoeId = value.isEmpty ? nil : value
        default: applyStation(id, value, number)
        }
    }

    private static func change(_ s: Double) -> Int { Int(min(changeRange.upperBound, max(changeRange.lowerBound, s)).rounded()) }

    private mutating func applyKnown(_ id: String, _ number: Double) {
        guard var k = setup.known else { return }
        var s = Int(k.seconds.rounded()), h = s / 3_600, m = s % 3_600 / 60, sec = s % 60
        switch id {
        case "knownDistance":
            // A first guess at the same speed, so the time that follows is near the wearer's own.
            let speed = k.distanceM / max(1, k.seconds)
            k = RunReference(distanceM: number, seconds: (number / speed / 60).rounded() * 60)
            setup.known = k
            return
        case "knownHours": h = Int(number)
        case "knownMinutes": m = Int(number)
        default: sec = Int(number)
        }
        s = h * 3_600 + m * 60 + sec
        setup.known = RunReference(distanceM: k.distanceM, seconds: Double(s))
    }

    private mutating func applyStation(_ id: String, _ value: String, _ number: Double?) {
        let length = sources.course?.route?.lengthM ?? goal.distanceM ?? 0
        if id == "stationAdd" {
            let last = setup.stations.map(\.distanceM).max() ?? 0
            setup.stations.append(AidStation(distanceM: min(length, last + (ride ? 30_000 : 10_000))))
            openStation = setup.stations.count - 1
            return
        }
        let parts = id.split(separator: ".").map(String.init)
        if parts.count == 3, parts[0] == "ground", let a = Double(parts[1]), let b = Double(parts[2]) {
            setup.terrain.removeAll { $0.startM < b - 1 && $0.endM > a + 1 }
            if let d = TerrainDifficulty(rawValue: value) { setup.terrain.append(TerrainMark(startM: a, endM: b, difficulty: d)) }
            setup.terrain.sort { $0.startM < $1.startM }
            return
        }
        guard parts.first == "station", parts.count >= 2, let i = Int(parts[1]), setup.stations.indices.contains(i) else { return }
        guard parts.count == 3 else { openStation = openStation == i ? nil : i; return }
        switch parts[2] {
        case "at": if let number { setup.stations[i].distanceM = min(length, max(0, number)) }
        case "stop": if let number { setup.stations[i].stopS = min(3_600, max(0, number * 60)) }
        case "cutoff":
            guard let number else { return }
            // The first step up is one hour, so the step down from there is none.
            setup.stations[i].cutoffS = number < 1 || (number < 60 && setup.stations[i].cutoffS != nil) ? nil : max(3_600, number * 60)
        case "offers":
            guard let o = AidStation.Offer(rawValue: value) else { return }
            if let at = setup.stations[i].offers.firstIndex(of: o) { setup.stations[i].offers.remove(at: at) }
            else { setup.stations[i].offers.append(o) }
        case "remove": setup.stations.remove(at: i); openStation = nil
        default: break
        }
    }

    /// The goal as it is kept: stations in the order of the course.
    var finished: StudioGoal {
        var g = goal
        g.race?.stations.sort { $0.distanceM < $1.distanceM }
        return g
    }
}

// MARK: - Shoes

/// The shoe page. Every change is stored at once.
struct RaceShoesForm {
    var shoes: [RaceShoe]
    var metres: [String: Double]
    var uses: [Int: String]
    /// Newest first.
    var runs: [ShoeRun]
    var open: String?

    func page() -> RaceFormPage {
        var sections = shoes.filter { !$0.retired }.map(section)
        sections.append(RaceFormSection(id: "add", fields: [RaceFormField(id: "add", kind: .button, title: String(localized: "Add shoes"), symbol: "plus")]))
        let active = shoes.filter { !$0.retired }
        if !active.isEmpty, !runs.isEmpty {
            sections.append(RaceFormSection(id: "runs", title: String(localized: "Your last runs"),
                                            footer: String(localized: "Change a run here if you wore another pair."),
                                            fields: runs.prefix(10).map { run in
                .choice("run.\(run.startTs)", StudioDateText.dayOfMonth(StoreReader.localDayKey(Date(timeIntervalSince1970: Double(run.startTs)))),
                        [("", String(localized: "None"))] + active.map { ($0.id, $0.name) },
                        RaceLibrary.shoe(of: run, shoes: shoes, uses: uses) ?? "", detail: RaceUnits.distance(run.distanceM))
            }))
        }
        let old = shoes.filter(\.retired)
        if !old.isEmpty {
            sections.append(RaceFormSection(id: "old", title: String(localized: "Put away"), fields: old.map {
                RaceFormField(id: "back.\($0.id)", kind: .button, title: $0.name, detail: String(localized: "Tap to use them again"),
                              value: RaceUnits.distance(metres[$0.id] ?? $0.startM))
            }))
        }
        return RaceFormPage(title: String(localized: "Your shoes"),
                            lead: shoes.isEmpty ? String(localized: "Shoes lose their cushioning over the distance. NOOP counts it from your runs and tells you when to look at the sole.") : nil,
                            sections: sections, preview: nil, done: nil)
    }

    private func section(_ s: RaceShoe) -> RaceFormSection {
        let used = metres[s.id] ?? s.startM, isOpen = open == s.id
        var fields = [RaceFormField(id: "open.\(s.id)", kind: .button, title: s.name, detail: RaceText.shoeState(ShoeMileage.state(usedM: used, kind: s.kind)),
                                    value: RaceUnits.distance(used), symbol: isOpen ? "chevron.up" : "chevron.down")]
        if isOpen {
            fields += [
                RaceFormField(id: "name.\(s.id)", kind: .text, title: String(localized: "Name"), value: s.name),
                .choice("kind.\(s.id)", String(localized: "Used for"), ShoeMileage.Kind.allCases.map { ($0.rawValue, RaceText.shoeKind($0)) }, s.kind.rawValue),
                .stepper("start.\(s.id)", String(localized: "Distance before NOOP"), RaceUnits.distance(s.startM), s.startM, 0...2_000_000, by: RaceUnits.unitM * 10),
                .toggle("everyday.\(s.id)", String(localized: "Count new runs for this pair"), s.everydaySince != nil),
                RaceFormField(id: "retire.\(s.id)", kind: .button, title: String(localized: "Put away"), symbol: "archivebox"),
                RaceFormField(id: "delete.\(s.id)", kind: .danger, title: String(localized: "Delete"), symbol: "trash"),
            ]
        }
        return RaceFormSection(id: s.id, fields: fields)
    }

    /// Stores one change and returns the pair whose rows stay open.
    static func apply(_ id: String, _ value: String, open: String?, store: WhoopStore, runs: [ShoeRun], now: Int) async -> String? {
        if id == "add" {
            let all = await RaceLibrary.shoes(store), first = all.allSatisfy(\.retired)
            let shoe = RaceShoe(name: String(localized: "New shoes"), addedAt: now, everydaySince: first ? now : nil)
            await RaceLibrary.save(shoe, store: store, now: now)
            return shoe.id
        }
        guard let dot = id.firstIndex(of: ".") else { return open }
        let what = String(id[..<dot]), target = String(id[id.index(after: dot)...])
        if what == "open" { return open == target ? nil : target }
        if what == "run" {
            if let ts = Int(target) { await RaceLibrary.use(value, forRun: ts, store: store, now: now) }
            return open
        }
        guard var s = await RaceLibrary.shoes(store).first(where: { $0.id == target }) else { return open }
        switch what {
        case "name":
            let name = String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
            if name.isEmpty { return open }
            s.name = name
        case "kind": s.kind = ShoeMileage.Kind(rawValue: value) ?? s.kind
        case "start": s.startM = min(5_000_000, max(0, Double(value) ?? s.startM))
        case "everyday":
            await RaceLibrary.setEveryday(value == "true" ? s.id : nil, store: store, runs: runs, now: now)
            return open
        case "retire", "back":
            if what == "retire", s.everydaySince != nil {
                await RaceLibrary.setEveryday(nil, store: store, runs: runs, now: now)
                s.everydaySince = nil
            }
            s.retired = what == "retire"
        case "delete":
            await RaceLibrary.deleteShoe(s.id, store: store)
            return nil
        default: return open
        }
        await RaceLibrary.save(s, store: store, now: now)
        return what == "retire" ? nil : open
    }
}

// MARK: - The sweat test

struct SweatForm: Codable, Equatable {
    var beforeKg: Double
    var afterKg: Double
    var drunkMl = 500.0
    var urineMl = 0.0
    var minutes = 60.0

    init(weightKg: Double?) {
        beforeKg = weightKg ?? 70
        afterKg = beforeKg - 0.5
    }

    var test: SweatTest { SweatTest(beforeKg: beforeKg, afterKg: afterKg, drunkMl: drunkMl, urineMl: urineMl, minutes: minutes) }

    func page(last: SavedSweatTest?) -> RaceFormPage {
        let step = UnitPrefs.bodySystem == .imperial ? 0.2 * 0.453_592_37 : 0.1
        let cup = UnitPrefs.bodySystem == .imperial ? 29.5735 * 2 : 50.0
        var page = RaceFormPage(
            title: String(localized: "How much do you sweat?"),
            lead: String(localized: "Weigh yourself without clothes before and after an hour at race effort. Dry off first."),
            sections: [
                RaceFormSection(id: "weight", fields: [
                    .stepper("before", String(localized: "Weight before"), RaceUnits.weight(beforeKg), beforeKg, 25...400, by: step),
                    .stepper("after", String(localized: "Weight after"), RaceUnits.weight(afterKg), afterKg, 25...400, by: step),
                ]),
                RaceFormSection(id: "drink", fields: [
                    .stepper("drunk", String(localized: "Drunk on the way"), RaceUnits.drink(drunkMl), drunkMl, 0...5_000, by: cup),
                    .stepper("urine", String(localized: "Toilet on the way"), RaceUnits.drink(urineMl), urineMl, 0...2_000, by: cup),
                    .stepper("minutes", String(localized: "Time"), String(localized: "\(Int(minutes)) min"), minutes, 15...360, by: 5),
                ]),
            ], preview: nil, done: String(localized: "Save"))
        do {
            let r = try test.result()
            page.preview = .init(title: String(localized: "You sweat about"), value: String(localized: "\(RaceUnits.drink(r.litresPerHour * 1_000)) an hour"),
                                 detail: r.drankTooMuch ? String(localized: "You drank more than you lost. Drink less next time.") : nil)
        } catch {
            page.preview = .init(title: String(localized: "You sweat about"), value: "–", detail: (error as? SweatTest.Problem).map(RaceText.sweat))
        }
        if let last {
            page.sections.append(RaceFormSection(id: "last", footer: String(localized: "Last test: \(StudioDateText.dayOfMonth(last.day))"), fields: [
                RaceFormField(id: "deleteLast", kind: .danger, title: String(localized: "Delete the last test"), symbol: "trash")]))
        }
        return page
    }

    mutating func apply(_ id: String, _ value: String) {
        guard let x = Double(value), x.isFinite else { return }
        switch id {
        case "before": beforeKg = min(400, max(25, x))
        case "after": afterKg = min(400, max(25, x))
        case "drunk": drunkMl = min(5_000, max(0, x))
        case "urine": urineMl = min(2_000, max(0, x))
        case "minutes": minutes = min(360, max(15, x))
        default: break
        }
    }
}
