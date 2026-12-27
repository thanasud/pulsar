import Foundation

/// The dumbbells, kettlebells or fixed barbells someone actually has (plan S5.6). With a list, a target is always a
/// weight that exists; without one nothing changes and the equipment's step rules (`WeightIncrement`).
///
/// Per place, like the equipment itself (`EquipmentProfiles`): the pair at home says nothing about the gym.
///
/// Analysis migration required: no. A setting, in the backup; weights are kilograms whatever unit they are entered in.
public struct OwnedWeights: Codable, Equatable, Sendable {
    public static let settingsKey = "training.ownedWeights"
    /// The list that counts when no other place was chosen for today.
    public static let usual = "usual"
    /// The kinds of equipment that can carry a list, as the catalogue spells them.
    public static let kinds = ["dumbbell", "kettlebell", "barbell"]

    /// Place, then equipment, then weights in kg.
    public var places: [String: [String: [Double]]]

    public init(places: [String: [String: [Double]]] = [:]) { self.places = places }

    public static func decode(_ raw: String?) -> OwnedWeights {
        raw.flatMap { $0.data(using: .utf8) }.flatMap { try? JSONDecoder().decode(OwnedWeights.self, from: $0) }
            ?? OwnedWeights()
    }

    public func encode() -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// The list with one kind set for a place; an empty list removes it.
    public func setting(_ weights: [Double], kind: String, place: EquipmentProfiles.Place?) -> OwnedWeights {
        var copy = self
        let key = place?.rawValue ?? Self.usual
        let tidy = Array(Set(weights.filter { $0.isFinite && $0 > 0 }.map { ($0 * 100).rounded() / 100 })).sorted()
        copy.places[key, default: [:]][kind] = tidy.isEmpty ? nil : tidy
        if copy.places[key]?.isEmpty == true { copy.places[key] = nil }
        return copy
    }

    /// The weights that exist for an exercise at a place, lightest first; nil when no list applies.
    public func loads(equipmentIds: [String], place: EquipmentProfiles.Place?) -> [Double]? {
        guard let kind = Self.kinds.first(where: equipmentIds.contains),
              let list = places[place?.rawValue ?? Self.usual]?[kind] else { return nil }
        let loads = list.filter { $0.isFinite && $0 > 0 }.sorted()
        return loads.isEmpty ? nil : loads
    }

    /// The existing weight nearest to `target`, the lighter one when two are equally near.
    public static func nearest(_ target: Double, in loads: [Double]) -> Double? {
        loads.min { (abs($0 - target), $0) < (abs($1 - target), $1) }
    }
}

extension TrainingProgressionEngine {
    /// The prescription with weights that exist. A step up goes to the next heavier one, whatever the usual step says;
    /// with none heavier the weight stays and one repetition more is the step. A step down takes the heaviest that is
    /// not above it.
    public static func fitted(_ p: ProgressionPrescription, loads: [Double]?, currentWeightKg: Double?,
                              lastReps: Int?) -> ProgressionPrescription {
        guard let loads, let wanted = p.weightKg, let lightest = loads.min() else { return p }
        func with(_ weight: Double, reps: Int?, reason: ProgressionReason) -> ProgressionPrescription {
            ProgressionPrescription(weightKg: weight, reps: reps, setCount: p.setCount, durationS: p.durationS, reason: reason)
        }
        guard let current = currentWeightKg else {
            return with(OwnedWeights.nearest(wanted, in: loads) ?? wanted, reps: p.reps, reason: p.reason)
        }
        if wanted > current + 0.01 {
            if let next = loads.filter({ $0 > current + 0.01 }).min() { return with(next, reps: p.reps, reason: p.reason) }
            return with(current, reps: lastReps.map { $0 + 1 } ?? p.reps, reason: .addRepetition)
        }
        if wanted < current - 0.01 {
            return with(loads.filter { $0 <= wanted + 0.01 }.max() ?? lightest, reps: p.reps, reason: p.reason)
        }
        return p
    }
}
