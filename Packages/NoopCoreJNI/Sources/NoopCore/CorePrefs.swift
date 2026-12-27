import Foundation
import StrandCore
import StrandTraining
import WhoopStore

/// The settings the Android Settings pages read and write through `prefs.read` and `prefs.write` (Android parity plan
/// 2.3): goal limits, rest days and the step goal that goals and Momentum read, and the training defaults a new
/// session takes. Only these keys can be read or written, each with the type and range Apple's settings screens allow.
///
/// Each key lives where the shared code reads it. Apple keeps all of them in UserDefaults, which is also its goal
/// preferences (`GoalPreferences.standard`). On Android the goal code reads its keys (`goalKeys`) from the persisted
/// goal image (`CoreGoalState`), so they live there and nowhere else; the training and unit keys stay in the core's
/// UserDefaults, where their readers look.
enum CorePrefs {
    /// `json`: a setting the core stores as one JSON string; the closure answers whether it reads it.
    private enum Kind { case int(ClosedRange<Int>), bool, weekdays, string(Set<String>), json(@Sendable (Data) -> Bool) }

    private static func reads<T: Decodable>(_ type: T.Type) -> @Sendable (Data) -> Bool {
        { (try? JSONDecoder().decode(T.self, from: $0)) != nil }
    }

    /// The strength settings the core keeps in its own UserDefaults and writes itself (an accepted offer changes one),
    /// so the backup takes them from here and a restore puts them back here (`CoreBackup`). Apple keeps the same keys.
    static let strengthKeys = [WarmupSteps.settingsKey, RestTimerRules.settingsKey, OwnedWeights.settingsKey,
                               StrengthAdjustments.settingsKey]

    private static let keys: [String: Kind] = [
        "goals.limit.longTerm": .int(1...10),
        "goals.limit.period": .int(1...12),
        "training.restWeekdays": .weekdays,
        "momentum.stepGoal": .int(0...30_000),
        "goals.motivation.enabled": .bool,
        "goals.todayInviteDismissed": .bool,
        "goals.introSeen": .bool,
        "training.newExerciseSets": .int(1...6),
        "training.defaultRestSeconds": .int(0...600),
        "training.warmupRestSeconds": .int(0...300),
        "training.weightUnit": .string(["kilograms", "pounds"]),
        // The body-measurement unit, read by the goal pages to show weight in kg or lb (`LongTermFormat.pounds`).
        "units.system": .string(["metric", "imperial"]),
        "training.effortScale": .string(["off", "rir", "rpe"]),
        StepsSource.defaultsKey: .string(Set(StepsSource.allCases.map(\.rawValue))),
        WarmupSteps.settingsKey: .json(reads([WarmupStep].self)),
        RestTimerRules.settingsKey: .json(reads(RestTimerRules.self)),
        OwnedWeights.settingsKey: .json(reads(OwnedWeights.self)),
        StrengthAdjustments.settingsKey: .json(reads(StrengthAdjustments.self)),
    ]

    /// The goal settings: what the goal code reads through `GoalPreferences.standard`, and the goal pages' hints
    /// Apple keeps beside them, by the readers' own names where the core compiles them. `momentum.stepGoal` is the key
    /// `GoalActionStore.syncStepGoal` keeps and `MeasureFacts.storedTarget` reads; `goals.todayInviteDismissed` is
    /// Apple's `GoalsTodaySection.inviteDismissedKey`, a screen file the core does not compile. All of them travel in
    /// the goal backup (`GoalBackupBundle`), so a restore puts them in the image as well.
    static let goalKeys: Set<String> = [
        GoalPrefs.longTermLimitKey, GoalPrefs.periodLimitKey, TrainingPreferences.restWeekdaysKey,
        "momentum.stepGoal", GoalPrefs.motivationEnabledKey, "goals.todayInviteDismissed", GoalPrefs.introSeenKey,
    ]

    /// The stored values of the known keys; a key never set is left out, so the caller keeps its default. Goal keys
    /// come from `store`'s goal image (left out without a store), the others from UserDefaults.
    static func read(store: WhoopStore?) async -> [String: Any] {
        var out: [String: Any] = [:]
        for key in keys.keys where !goalKeys.contains(key) {
            if let value = UserDefaults.standard.object(forKey: key) { out[key] = value }
        }
        guard let store else { return out }
        await adoptLegacyDefaults(into: store)
        guard let image = try? await CoreGoalState.preferences(store: store) else { return out }
        for key in goalKeys {
            if let kind = keys[key], let value = wire(image.object(forKey: key), kind) { out[key] = value }
        }
        return out
    }

    static func readJSON(store: WhoopStore?) async -> String {
        let values = await read(store: store)
        guard let data = try? JSONSerialization.data(withJSONObject: values) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Writes one known key; anything else, or a value out of its range, is refused. A goal key is committed to
    /// `store`'s goal image (`CoreGoalState.change`, which the goal host follows), and refused without a store.
    static func write(key: String, value: Any?, store: WhoopStore?) async -> Bool {
        guard let kind = keys[key], let clean = validated(value, kind) else { return false }
        guard goalKeys.contains(key) else {
            UserDefaults.standard.set(clean, forKey: key)
            return true
        }
        guard let store else { return false }
        await adoptLegacyDefaults(into: store)
        return await commit(store: store) { $0.set(clean, forKey: key) }
    }

    /// The goal a measure tile counts toward when its screen hands none in (`MeasureFacts.storedTarget`), from the
    /// goal image: on Android the step goal's one store, the one Settings writes and the goal sync keeps. Nil without
    /// a store.
    static func storedTarget(forKey key: String, store: WhoopStore?) async -> Double? {
        guard let store else { return nil }
        await adoptLegacyDefaults(into: store)
        guard let image = try? await CoreGoalState.preferences(store: store) else { return nil }
        return MeasureFacts.storedTarget(forKey: key, defaults: image)
    }

    /// Moves the goal values an earlier build left in `defaults` into the goal image. From 2026-12-06 until this fix
    /// (unreleased 13.1.0 builds) the Settings pages wrote the goal keys to UserDefaults while the goal code read the
    /// image, so a limit, rest day, step goal or switch set there did nothing. A goal key still in `defaults` is
    /// copied into the image where the image holds none (where it does, the image wins: it is what the goal code has
    /// been using), then removed from `defaults`, where nothing on Android reads it any more. A value of the wrong
    /// type or out of range is dropped, as `write` would refuse it. Idempotent: once `defaults` holds no goal key it
    /// returns at once, which is every call after the first that succeeded.
    static func adoptLegacyDefaults(into store: WhoopStore, defaults: UserDefaults = .standard) async {
        let legacy = goalKeys.compactMap { key in defaults.object(forKey: key).map { (key, $0) } }
        guard !legacy.isEmpty, let image = try? await CoreGoalState.preferences(store: store) else { return }
        let adoptable: [(String, Any)] = legacy.compactMap { key, value in
            guard image.object(forKey: key) == nil, let kind = keys[key], let clean = validated(value, kind)
            else { return nil }
            return (key, clean)
        }
        if !adoptable.isEmpty {
            // Checked again inside the transaction: a value written since the read above is newer input and wins.
            let committed = await commit(store: store) { stored in
                for (key, value) in adoptable where stored.object(forKey: key) == nil { stored.set(value, forKey: key) }
            }
            guard committed else { return }
        }
        for (key, _) in legacy { defaults.removeObject(forKey: key) }
    }

    /// `value` as its key stores it, or nil when it is not of the key's type or lies outside its range.
    private static func validated(_ value: Any?, _ kind: Kind) -> Any? {
        switch kind {
        case .int(let range):
            guard let n = (value as? NSNumber)?.intValue, range.contains(n) else { return nil }
            return n
        case .bool:
            return (value as? Bool) ?? (value as? NSNumber)?.boolValue
        case .weekdays:
            guard let days = value as? [Any] else { return nil }
            return Set(days.compactMap { ($0 as? NSNumber)?.intValue }.filter { (1...7).contains($0) }).sorted()
        case .string(let allowed):
            guard let s = value as? String, allowed.contains(s) else { return nil }
            return s
        case .json(let reads):
            guard let s = value as? String, reads(Data(s.utf8)) else { return nil }
            return s
        }
    }

    /// A stored goal value as the JSON type its key has always crossed as, whichever form the image decoded it in
    /// (a property-list round trip can hand a Bool back as a number); nil for a value of another kind, which is then
    /// left out as an unset key is. Not range-checked: a read reports what is stored.
    private static func wire(_ value: Any?, _ kind: Kind) -> Any? {
        guard let value else { return nil }
        switch kind {
        case .int: return (value as? NSNumber)?.intValue
        case .bool: return (value as? Bool) ?? (value as? NSNumber)?.boolValue
        case .weekdays: return (value as? [Any])?.compactMap { ($0 as? NSNumber)?.intValue }
        case .string, .json: return value as? String
        }
    }

    /// Commits `change` to the goal image; `CoreGoalState.change` tries again when another writer was faster, so a tap
    /// is not lost to a refresh that saved a moment earlier. False when the store fails.
    @MainActor
    private static func commit(store: WhoopStore, _ change: (GoalPreferenceImage) -> Void) async -> Bool {
        do {
            try await CoreGoalState.change(store: store) { change($0.preferences) }
            return true
        } catch {
            return false
        }
    }
}
