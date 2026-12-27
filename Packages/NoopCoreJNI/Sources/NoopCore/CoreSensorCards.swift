import Foundation
import StrandCore
import StrandTraining
import WhoopStore

/// The sensor cards in words (`SensorCards.swift`), the same values the iPhone draws: `measures.card` for a workout,
/// `thresholds.cards` for the learned thresholds and `radar.card` for the plan's next race or a given one.
/// `imperial`: the wearer's distance units.
///
/// Analysis migration required: no.
enum CoreSensorCards {
    static func run(_ op: String, _ args: [String: Any], reader: StoreReader) async -> String? {
        func number(_ k: String) -> Double? { (args[k] as? NSNumber)?.doubleValue }
        let units: UnitSystem = args["imperial"] as? Bool == true ? .imperial : .metric
        let now = number("now").map { Date(timeIntervalSince1970: $0) } ?? Date()
        switch op {
        case "measures.card":
            // `startTs` of the shown session, `sport` when known, `maxHR`.
            guard let start = number("startTs"),
                  let key = await SessionMeasures.key(startTs: Int(start), sport: args["sport"] as? String, store: reader.store)
            else { return "null" }
            let analysis = await SessionMeasures.analysis(for: key, reader: reader, maxHeartRate: number("maxHR"))
            let route = await SessionMeasures.sameRoute(key, store: reader.store)
            guard let card = WorkoutMeasuresCard.make(analysis, route: route, units: units) else { return "null" }
            return CoreRead.json(card)
        case "thresholds.cards":
            // `setup` of the plan (or `statedPowerW`, `statedSwimSpeed`): what the wearer typed in is not offered back.
            let setup: StudioSetup? = CoreMeasures.decode(args["setup"])
            var stated = setup?.statedThresholds ?? [:]
            if let w = number("statedPowerW") { stated[.cyclingPower] = w }
            if let v = number("statedSwimSpeed") { stated[.swimSpeed] = v }
            let learned = await SessionMeasures.learn(reader: reader, maxHeartRate: number("maxHR"), weightKg: number("weightKg"),
                                                      stated: stated, now: now)
            return CoreTrainerExport.object(["cards": learned.map { l -> [String: Any] in
                var out: [String: Any] = ["kind": l.kind.rawValue, "name": ThresholdCardText.name(l.kind)]
                if let card = ThresholdCard.make(l) { out["card"] = CoreTrainerExport.encode(card) }
                if let offer = l.offer { out["offer"] = CoreTrainerExport.encode(offer) }
                if let why = l.refusal { out["missing"] = ThresholdCardText.refusal(why, l.kind) }
                return out
            }])
        case "radar.card":
            // `race` as a RadarRace with `weeksLeft`, or the `goals` of a plan, with `goalId` for one of them. null: no race with a target time.
            var weeks = number("weeksLeft")
            var race: RadarRace? = CoreMeasures.decode(args["race"])
            if race == nil, let goals: StudioGoalStack = CoreMeasures.decode(args["goals"]),
               let next = RadarRace.next(in: goals, today: StoreReader.localDayKey(now), goalId: args["goalId"] as? String) {
                race = next.race; weeks = next.weeksLeft
            }
            guard let race else { return "null" }
            let picture = await SessionMeasures.radar(race, reader: reader, maxHeartRate: number("maxHR"), weightKg: number("weightKg"),
                                                      setup: CoreMeasures.decode(args["setup"]), weeksLeft: weeks, now: now)
            return CoreRead.json(RadarCard.make(picture, race: race, units: units))
        default: return nil
        }
    }
}
