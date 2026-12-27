import Foundation
import StrandCore

/// Which wearable in Apple Health stands in for a strap (`HealthWearableSource` in the core decides; this keeps
/// the wearer's pick, the source read last and the sources seen, for the picker and the next read).
enum HealthWearableSourceSettings {
    /// The wearer's pick: `HealthWearableSource.automatic` or a source key.
    static let preferredKey = "health.wearableSource"
    /// The source the last read took (`HealthWearableSource.choose`'s `previous`).
    static let readKey = "health.wearableSourceRead"
    /// The sources the last read found, as JSON `[Candidate]`, for the picker.
    static let candidatesKey = "health.wearableSourceCandidates"

    static func preferred(_ defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: preferredKey) ?? HealthWearableSource.automatic
    }

    static func previous(_ defaults: UserDefaults = .standard) -> String? { defaults.string(forKey: readKey) }

    static func candidates(_ defaults: UserDefaults = .standard) -> [HealthWearableSource.Candidate] {
        guard let data = defaults.data(forKey: candidatesKey) else { return [] }
        return (try? JSONDecoder().decode([HealthWearableSource.Candidate].self, from: data)) ?? []
    }

    /// The source read now, nil when none, and what was found beside it.
    static func remember(read: HealthWearableSource.Candidate?, candidates: [HealthWearableSource.Candidate],
                         _ defaults: UserDefaults = .standard) {
        if let read { defaults.set(read.key, forKey: readKey) }
        if let data = try? JSONEncoder().encode(candidates) { defaults.set(data, forKey: candidatesKey) }
    }

    /// The name of the source read last, for the device row ("Oura"); nil before the first read.
    static func readName(_ defaults: UserDefaults = .standard) -> String? {
        guard let key = previous(defaults) else { return nil }
        return candidates(defaults).first { $0.key == key }?.name
    }

    /// The wearable's name for screen copy ("Apple Watch", "Oura"): the source read last, else the Apple Watch,
    /// so a ring read through Apple Health is never called a watch.
    static func displayName(_ defaults: UserDefaults = .standard) -> String {
        readName(defaults) ?? "Apple Watch"
    }
}
