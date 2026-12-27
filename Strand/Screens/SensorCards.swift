import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining

// What sensors measured, in words: the analysis card of a workout, the offer of a learned threshold and the radar of a
// race (training overhaul, stage 3). Every sentence, number and unit is made here once; the iPhone draws these values
// and Android draws the same ones through the core (`cards.*`). At most two sentences a card, the rest behind its info.
//
// Analysis migration required: no.

/// A small label with its value.
struct SensorFact: Codable, Equatable, Identifiable {
    var label: String
    var value: String
    var id: String { label }
}

// MARK: - The workout page

struct WorkoutMeasuresCard: Codable, Equatable {
    /// What stands out, in one sentence; a second one when it adds something.
    var headline: String
    var detail: String?
    var facts: [SensorFact]
    /// The line of the main value over the workout, nil where nothing was measured.
    var chart: Chart?
    /// How the running looked. No judgement in it.
    var form: Section?
    var route: Section?
    var swim: Swim?
    /// Where the values came from.
    var source: String
    /// Behind the info symbol.
    var info: [String]

    struct Chart: Codable, Equatable {
        var title: String
        var unit: String
        var points: [Double?]
        var highest: String
        var lowest: String
    }
    struct Section: Codable, Equatable {
        var headline: String
        var detail: String?
        var facts: [SensorFact]
    }
    struct Swim: Codable, Equatable {
        var facts: [SensorFact]
        var lengths: [Length]
        struct Length: Codable, Equatable, Identifiable {
            var number: Int
            var style: String
            var time: String
            var strokes: String?
            var id: Int { number }
        }
    }

    /// nil when no sensor measured anything and the route was done for the first time: then the page has no card.
    static func make(_ a: SessionAnalysis?, route comparison: RouteComparison?, units: UnitSystem) -> WorkoutMeasuresCard? {
        let route = comparison.flatMap { SensorCardText.route($0, units: units) }
        guard let a, !a.series.isEmpty || a.swim != nil else {
            guard let route else { return nil }
            return WorkoutMeasuresCard(headline: route.headline, detail: route.detail, facts: route.facts, source: "",
                                       info: [SensorCardText.routeInfo])
        }
        var info: [String] = []
        let steady = SensorCardText.steady(a, info: &info)
        let form = a.form?.value.flatMap { SensorCardText.form($0, units: units, info: &info) }
        let swim = a.swim.map { SensorCardText.swim($0, a.lengths, units: units, info: &info) }
        if route != nil { info.append(SensorCardText.routeInfo) }
        if let climb = a.longRun?.value?.onsetM {
            info.append(String(localized: "Your heart rate began to climb for the same pace after \(UnitFormatter.distanceFromMeters(climb, system: units))."))
        }
        let main = a.series.first { [.power, .runningPower].contains($0.kind) } ?? a.series.first { $0.kind == .cadence }
        return WorkoutMeasuresCard(
            headline: steady.headline, detail: steady.detail, facts: SensorCardText.facts(a), chart: main.flatMap(SensorCardText.chart),
            form: form, route: route, swim: swim, source: SensorCardText.sources(a), info: info)
    }
}

enum SensorCardText {
    static var routeInfo: String {
        String(localized: "Two workouts count as the same route when their lines match from start to end. Heat, wind and sleep change the time as well.")
    }

    // MARK: Steady or fading

    /// Up to 5 percent less for each heartbeat counts as steady: a rule of thumb from coaching, not a measured limit.
    static func steady(_ a: SessionAnalysis, info: inout [String]) -> (headline: String, detail: String?) {
        if let d = a.decoupling.value {
            info.append(String(localized: "NOOP compares both halves: how much power or pace each heartbeat gave. Up to 5 percent less counts as steady, a rule of thumb from coaching."))
            let percent = Int(abs(d.percent).rounded())
            let hearts = String(localized: "Heart rate \(Int(d.firstHeartRate.rounded())) in the first half, \(Int(d.secondHeartRate.rounded())) in the second.")
            if d.percent > 5 {
                return (d.output == .speed
                    ? String(localized: "You faded: each heartbeat gave \(percent) percent less pace in the second half.")
                    : String(localized: "You faded: each heartbeat gave \(percent) percent less power in the second half."), hearts)
            }
            if d.percent < -5 { return (String(localized: "You got stronger: the second half cost your heart less."), hearts) }
            return (String(localized: "You held steady from start to end."), hearts)
        }
        if let swim = a.swim {
            return (String(localized: "\(swim.lengths) lengths in the water"), nil)
        }
        return (String(localized: "What your sensors measured"), a.decoupling.reason.flatMap(refusal))
    }

    /// Why the halves are not compared; nil when saying so would help nobody.
    static func refusal(_ r: InsightRefusal) -> String? {
        switch r {
        case .tooShort: return String(localized: "From 40 minutes on, NOOP also tells you whether you held steady.")
        case .noHeartRate: return String(localized: "Without a heart rate for the whole workout, NOOP cannot say whether you held steady.")
        case .uneven: return String(localized: "Your effort changed too much to compare the two halves. That is normal for intervals.")
        case .tooHard: return String(localized: "This was too hard to compare the two halves. Easy and steady workouts show it best.")
        case .hilly: return String(localized: "Too hilly to compare the two halves by pace.")
        case .noMeasurement, .noLateEffort: return nil
        }
    }

    // MARK: Values

    static func facts(_ a: SessionAnalysis) -> [SensorFact] {
        var out: [SensorFact] = []
        for s in a.series {
            switch s.kind {
            case .power: out.append(.init(label: String(localized: "Average power"), value: watts(s.mean)))
            case .runningPower: out.append(.init(label: String(localized: "Running power"), value: watts(s.mean)))
            case .cadence where a.family == .cycling:
                // Coasting is part of the ride and part of the mean.
                out.append(.init(label: String(localized: "Pedalling"), value: perMinute(s.mean)))
            default: break
            }
        }
        if a.bestEffortsOf == .power {
            for (seconds, label) in [(300, String(localized: "Best 5 minutes")), (1_200, String(localized: "Best 20 minutes"))] {
                if let e = a.bestEfforts.first(where: { $0.seconds == seconds }) { out.append(.init(label: label, value: watts(e.value))) }
            }
        }
        return out
    }

    static func watts(_ w: Double) -> String { String(localized: "\(Int(w.rounded())) W") }
    static func perMinute(_ v: Double) -> String { String(localized: "\(Int(v.rounded())) / min") }

    static func chart(_ s: SessionAnalysis.Series) -> WorkoutMeasuresCard.Chart? {
        let values = s.points.compactMap { $0 }
        guard values.count > 5, let high = values.max(), let low = values.min() else { return nil }
        let power = s.kind != .cadence
        return .init(title: power ? String(localized: "Power") : String(localized: "Pedalling"), unit: power ? "W" : "/ min",
                     points: s.points, highest: power ? watts(high) : perMinute(high), lowest: power ? watts(low) : perMinute(low))
    }

    static func source(_ s: MeasureSource) -> String {
        switch s {
        case .bluetooth: return String(localized: "Your sensor")
        case .file: return String(localized: "Imported file")
        case .appleHealth: return "Apple Health"
        case .healthConnect: return "Health Connect"
        }
    }

    static func sources(_ a: SessionAnalysis) -> String {
        var seen: [String] = []
        for s in a.series.map({ source($0.source) }) where !seen.contains(s) { seen.append(s) }
        return seen.joined(separator: " · ")
    }

    // MARK: Running form

    static func form(_ f: SessionInsights.RunningForm, units: UnitSystem, info: inout [String]) -> WorkoutMeasuresCard.Section? {
        var facts: [SensorFact] = []
        if let c = f.cadence { facts.append(.init(label: String(localized: "Steps"), value: perMinute(c))) }
        if let l = f.stepLengthM {
            facts.append(.init(label: String(localized: "Step length"), value: units == .imperial
                ? UnitFormatter.localizedMark(String(format: "%.1f ft", l * UnitFormatter.feetPerMeter))
                : UnitFormatter.localizedMark(String(format: "%.2f m", l))))
        }
        if let g = f.groundContactMs {
            facts.append(.init(label: String(localized: "Foot on the ground"), value: String(localized: "\(Int(g.rounded())) ms")))
        }
        if let o = f.oscillationCm {
            facts.append(.init(label: String(localized: "Bounce"), value: units == .imperial
                ? UnitFormatter.localizedMark(String(format: "%.1f in", UnitFormatter.cmToInches(o)))
                : UnitFormatter.localizedMark(String(format: "%.1f cm", o))))
        }
        guard !facts.isEmpty else { return nil }
        info.append(String(localized: "What is good running form depends on your height, your pace and your habits. No value here is known to prevent injuries."))
        return .init(headline: String(localized: "Running form"), detail: late(f), facts: facts)
    }

    /// The one thing that changed most towards the end, from 3 percent (assumption); measured at the same pace.
    static func late(_ f: SessionInsights.RunningForm) -> String? {
        guard let late = f.late else { return nil }
        let told: [(key: String, more: (Int) -> String, less: (Int) -> String)] = [
            (MeasuredKind.groundContact.rawValue,
             { String(localized: "Near the end your feet stayed on the ground \($0) percent longer at the same pace.") },
             { String(localized: "Near the end your feet stayed on the ground \($0) percent shorter at the same pace.") }),
            (MeasuredKind.stepLength.rawValue,
             { String(localized: "Near the end your steps were \($0) percent longer at the same pace.") },
             { String(localized: "Near the end your steps were \($0) percent shorter at the same pace.") }),
            (MeasuredKind.verticalOscillation.rawValue,
             { String(localized: "Near the end you bounced \($0) percent more at the same pace.") },
             { String(localized: "Near the end you bounced \($0) percent less at the same pace.") }),
        ]
        let changed = told.compactMap { t in late[t.key].map { (t, $0) } }.filter { abs($0.1) >= 3 }
        guard let (what, change) = changed.max(by: { abs($0.1) < abs($1.1) }) else {
            return String(localized: "It stayed the same to the end.")
        }
        let percent = Int(abs(change).rounded())
        return change > 0 ? what.more(percent) : what.less(percent)
    }

    // MARK: The same route

    static func route(_ r: RouteComparison, units: UnitSystem) -> WorkoutMeasuresCard.Section? {
        let count = r.attempts.count
        guard count > 1 else { return nil }
        let headline = r.rank == 1
            ? String(localized: "Your fastest of \(count) times on this route")
            : String(localized: "Number \(r.rank) of \(count) times on this route")
        var detail: String?
        if let d = r.secondsToPrevious, let before = r.previous {
            let when = StudioDateText.dayOfMonth(before.day)
            let time = clock(abs(d))
            if abs(d) < 5 { detail = String(localized: "As fast as last time (\(when)).") }
            else if d < 0 { detail = String(localized: "\(time) faster than last time (\(when)).") }
            else { detail = String(localized: "\(time) slower than last time (\(when)).") }
        }
        var facts = [SensorFact(label: String(localized: "Fastest"), value: clock(r.fastestSeconds))]
        if let beats = r.heartRateToPrevious, abs(beats) >= 1 {
            let n = Int(abs(beats).rounded())
            facts.append(.init(label: String(localized: "Heart rate to last time"),
                               value: beats > 0 ? String(localized: "\(n) higher") : String(localized: "\(n) lower")))
        }
        return .init(headline: headline, detail: detail, facts: facts)
    }

    static func clock(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return s >= 3_600 ? String(format: "%d:%02d:%02d", s / 3_600, s % 3_600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: Pool

    static func swim(_ p: PoolSwim, _ lengths: [SessionAnalysis.Length], units: UnitSystem, info: inout [String]) -> WorkoutMeasuresCard.Swim {
        var facts: [SensorFact] = []
        if let pool = p.poolMeters { facts.append(.init(label: String(localized: "Pool"), value: poolLength(pool))) }
        facts.append(.init(label: String(localized: "Pace per 100 m"), value: clock(p.secondsPer100)))
        if let strokes = p.strokes {
            facts.append(.init(label: String(localized: "Strokes a length"), value: "\(Int((Double(strokes) / Double(max(1, p.lengths))).rounded()))"))
        }
        facts.append(.init(label: String(localized: "Rest at the wall"), value: clock(p.restSeconds)))
        if let s = p.swolf {
            info.append(String(localized: "Seconds and strokes of a length added up are your SWOLF: \(Int(s.rounded())) here. Compare it only in the same pool and the same stroke."))
        }
        return .init(facts: facts, lengths: lengths.enumerated().map { i, l in
            .init(number: i + 1, style: style(l.style), time: clock(l.seconds),
                  strokes: l.strokes.map { String(localized: "\($0) strokes") })
        })
    }

    /// Pools are built in metres or yards; a yard pool stays one whatever the wearer's units are.
    static func poolLength(_ meters: Double) -> String {
        let yards = meters / 0.9144
        if abs(meters.rounded() - meters) > 0.02, abs(yards.rounded() - yards) < 0.02 { return "\(Int(yards.rounded())) yd" }
        return UnitFormatter.localizedMark(meters == meters.rounded() ? "\(Int(meters))" : String(format: "%.1f", meters)) + " m"
    }

    static func style(_ s: SwimStyle?) -> String {
        switch s {
        case .freestyle: return String(localized: "Crawl")
        case .backstroke: return String(localized: "Backstroke")
        case .breaststroke: return String(localized: "Breaststroke")
        case .butterfly: return String(localized: "Butterfly")
        case .drill: return String(localized: "Drill")
        case .kickboard: return String(localized: "Kickboard")
        case .mixed, .none: return String(localized: "Swim")
        }
    }
}

// MARK: - A learned threshold

struct ThresholdCard: Codable, Equatable, Identifiable {
    var kind: String
    var title: String
    var value: String
    var detail: String
    /// Worked out from climbs, not measured.
    var estimate: Bool
    /// "Use 245 W"; nil when there is nothing to accept.
    var accept: String?
    /// "Keep 230 W" or "Not now".
    var decline: String?
    /// "Take it back" for an accepted value.
    var clear: String?
    var info: [String]
    var id: String { kind }

    /// The offer, else the value in use, else nil. `reason` is what the profile page may say instead.
    static func make(_ l: SessionMeasures.Learned) -> ThresholdCard? {
        let name = ThresholdCardText.name(l.kind)
        if let offer = l.offer {
            let new = ThresholdCardText.value(offer.learned.value, l.kind)
            var info = [ThresholdCardText.method(offer.learned.method)]
            info.append(String(localized: "Likely between \(ThresholdCardText.value(offer.learned.low, l.kind)) and \(ThresholdCardText.value(offer.learned.high, l.kind))."))
            if offer.learned.atLeast {
                info.append(String(localized: "Nothing shows that you went all out, so the real value may be higher."))
            }
            info.append(String(localized: "Only your yes changes the plan. You can take it back at any time."))
            return ThresholdCard(
                kind: l.kind.rawValue, title: name, value: new,
                detail: offer.current.map { String(localized: "Your training suggests a new value. The plan uses \(ThresholdCardText.value($0, l.kind)) now.") }
                    ?? String(localized: "Learned from your training. The plan has no value yet."),
                estimate: offer.learned.method == .climbs, accept: String(localized: "Use \(new)"),
                decline: offer.current.map { String(localized: "Keep \(ThresholdCardText.value($0, l.kind))") } ?? String(localized: "Not now"),
                clear: nil, info: info)
        }
        guard let accepted = l.accepted else { return nil }
        return ThresholdCard(
            kind: l.kind.rawValue, title: name, value: ThresholdCardText.value(accepted.value, l.kind),
            detail: String(localized: "Learned from your training and used by the plan."), estimate: accepted.method == .climbs,
            accept: nil, decline: nil, clear: String(localized: "Take it back"), info: [ThresholdCardText.method(accepted.method)])
    }
}

enum ThresholdCardText {
    static func name(_ k: ThresholdKind) -> String {
        k == .cyclingPower ? String(localized: "Threshold power") : String(localized: "Swim threshold pace")
    }

    static func value(_ v: Double, _ k: ThresholdKind) -> String {
        guard k == .swimSpeed else { return SensorCardText.watts(v) }
        return v > 0 ? SensorCardText.clock(100 / v) + " /100 m" : "–"
    }

    static func method(_ m: ThresholdMethod) -> String {
        switch m {
        case .powerMeter: return String(localized: "From your hardest rides with a power meter in the last \(ThresholdLearning.windowDays / 7) weeks.")
        case .climbs: return String(localized: "Estimate from your climbs: height, speed, your weight and a typical bicycle. Wind and road surface are not known.")
        case .poolLengths: return String(localized: "From your fastest unbroken lengths in the last \(ThresholdLearning.windowDays / 7) weeks.")
        }
    }

    /// Why there is no value yet, for the page about the wearer's training.
    static func refusal(_ r: ThresholdRefusal, _ k: ThresholdKind) -> String {
        switch r {
        case .noSessions: return k == .cyclingPower
            ? String(localized: "Appears after hard rides with a power meter or long climbs.")
            : String(localized: "Appears after pool swims with counted lengths.")
        case .noHeartRate: return String(localized: "Needs rides with a heart rate.")
        case .noWeight: return String(localized: "Needs your weight, to work out the power of a climb.")
        case .tooFewEfforts, .effortsTooSimilar, .poorFit:
            return String(localized: "Needs a few hard efforts of different lengths, from 3 to 20 minutes.")
        }
    }
}

// MARK: - The radar

struct RadarCard: Codable, Equatable {
    var headline: String
    var detail: String?
    var axes: [Axis]
    var info: [String]

    struct Axis: Codable, Equatable, Identifiable {
        var id: String
        var name: String
        /// Measured against needed, 0 to 1.25 for drawing. nil: nothing valid, the axis stays empty.
        var ratio: Double?
        /// The same four weeks ago.
        var before: Double?
        /// "245 W of 260 W".
        var value: String?
        /// Why there is no value.
        var missing: String?
        /// The wearer's value is worked out, not measured.
        var estimate: Bool
        /// What the race asks for on this axis is NOOP's assumption.
        var assumedNeed: Bool
        var isFocus: Bool
    }

    static func make(_ p: RadarPicture, race: RadarRace, units: UnitSystem) -> RadarCard {
        let axes = p.axes.map { r -> Axis in
            let value: String? = r.ratio == nil ? nil : r.measured.flatMap { m in r.need.map { need in
                String(localized: "\(RadarCardText.value(m.value, r.axis, race.sport, units)) of \(RadarCardText.value(need, r.axis, race.sport, units))")
            } }
            return Axis(id: r.axis.rawValue, name: RadarCardText.name(r.axis, race.sport), ratio: r.ratio.map { min(1.25, max(0, $0)) },
                        before: r.before.map { min(1.25, max(0, $0)) }, value: value,
                        missing: r.gap.map { RadarCardText.gap($0, r.axis, race.sport) }, estimate: r.measured?.estimated == true,
                        assumedNeed: r.need != nil && RadarCardText.needIsAssumed(r.axis, race), isFocus: p.focus == r.axis)
        }
        let relevant = p.axes.filter { $0.gap != .notForThisRace }
        let known = relevant.filter { $0.ratio != nil }.count
        let headline: String
        if let focus = p.focus { headline = String(localized: "Biggest gap: \(RadarCardText.name(focus, race.sport))") }
        else if known == 0 { headline = String(localized: "Nothing to compare with your race yet") }
        else { headline = String(localized: "No clear gap in what was measured") }
        let detail: String?
        if let focus = p.focus { detail = RadarCardText.meaning(focus) }
        else if known < relevant.count { detail = String(localized: "\(known) of \(relevant.count) have enough data so far.") }
        else { detail = nil }
        return RadarCard(headline: headline, detail: detail, axes: axes, info: [
            String(localized: "The ring is what your race asks for. Each spoke is what your training of the last weeks showed. A spoke without enough data stays empty."),
            String(localized: "Needs marked as an assumption come from coaching practice, not from a study."),
            String(localized: "The thin line shows where you were four weeks ago, only where the change is more than measuring noise."),
        ])
    }
}

enum RadarCardText {
    static func name(_ a: RadarAxis, _ sport: RadarSport) -> String {
        switch a {
        case .threshold: return sport == .triathlon ? String(localized: "Run threshold") : String(localized: "Threshold")
        case .ceiling: return String(localized: "Best 5 minutes")
        case .longest: return String(localized: "Longest session")
        case .durability: return String(localized: "Staying strong late")
        case .volume: return String(localized: "Hours a week")
        case .climbing: return String(localized: "Climbing")
        case .descending: return String(localized: "Descending")
        case .sprint: return String(localized: "Fastest 50 m")
        case .efficiency: return String(localized: "Distance per stroke")
        case .swimThreshold: return String(localized: "Swim threshold")
        case .bikeThreshold: return String(localized: "Bike threshold")
        case .runOffBike: return String(localized: "Running after the ride")
        }
    }

    static func meaning(_ a: RadarAxis) -> String {
        switch a {
        case .threshold, .swimThreshold, .bikeThreshold: return String(localized: "The effort you can hold for about half an hour is where training helps this race most.")
        case .ceiling: return String(localized: "Short hard intervals raise it.")
        case .longest: return String(localized: "Your longest session is still far from what this race asks for.")
        case .durability: return String(localized: "Long sessions with a steady finish train it.")
        case .volume: return String(localized: "More easy time each week helps this race most.")
        case .climbing: return String(localized: "More metres uphill help this race most.")
        case .descending: return String(localized: "Practise long descents, a little at a time.")
        case .sprint: return String(localized: "Short fast lengths with full rests train it.")
        case .efficiency: return String(localized: "You get less far with each stroke than in the weeks before.")
        case .runOffBike: return String(localized: "Short runs straight after a ride train it.")
        }
    }

    static func gap(_ g: RadarGap, _ a: RadarAxis, _ sport: RadarSport) -> String {
        switch g {
        case .notMeasured: return String(localized: "Not measured yet")
        case .tooLittle: return String(localized: "Too little data so far")
        case .needUnknown: return String(localized: "The race does not say what it asks for")
        case .notForThisRace: return String(localized: "Does not matter for this race")
        }
    }

    /// Only the running threshold of races up to six hours rests on measured races (`RaceRadar.raceShare`), and running
    /// after the ride is the wearer's own target pace. Everything else is an assumption.
    static func needIsAssumed(_ a: RadarAxis, _ race: RadarRace) -> Bool {
        if a == .runOffBike { return false }
        return !(a == .threshold && race.sport == .running && race.seconds <= 21_600)
    }

    static func value(_ v: Double, _ a: RadarAxis, _ sport: RadarSport, _ units: UnitSystem) -> String {
        switch a {
        case .longest, .volume: return StudioUnitText.hoursMinutes(seconds: v)
        case .durability, .efficiency: return UnitFormatter.percent(v * 100)
        case .climbing, .descending: return UnitFormatter.elevationFromMeters(v, system: units) + " / h"
        case .swimThreshold, .sprint: return ThresholdCardText.value(v, .swimSpeed)
        case .bikeThreshold: return SensorCardText.watts(v)
        case .runOffBike: return UnitFormatter.paceFromSecPerKm(v > 0 ? 1_000 / v : nil, system: units)
        case .threshold, .ceiling:
            if sport == .cycling { return SensorCardText.watts(v) }
            if sport == .swimming { return ThresholdCardText.value(v, .swimSpeed) }
            return UnitFormatter.paceFromSecPerKm(v > 0 ? 1_000 / v : nil, system: units)
        }
    }
}

extension [String] {
    /// The sentences of an explanation, one paragraph each.
    var paragraphs: String { joined(separator: "\n\n") }
}
