import Foundation

/// How far the app reaches the strap in the night before an alarm, and nothing more: it wakes nobody.
///
/// Waking in light sleep needs a live heart rate in the last half hour while the app sleeps in the background. iOS
/// decides whether that arrives, so the wearer can measure it first (Alarm, "Night test"). Minutes are counted
/// back from the alarm: minute 1 is the last one before it.
struct NightReach: Codable, Equatable, Identifiable {
    /// The last hour is when the heart rate stream is held open.
    static let heldMinutes = 60
    static let watchedMinutes = 8 * 60
    /// The window in which a light-sleep alarm could ring early.
    static let windowMinutes = 30
    static let keptNights = 14

    let alarmTs: Int
    /// Minutes with any packet from the strap, and with a heart rate in one.
    var packets: Set<Int> = []
    var heartRates: Set<Int> = []
    /// When the stream was first held open, in minutes before the alarm; nil when it never was.
    var heldFrom: Int?
    var batteryAtHold: Double?
    var batteryAtEnd: Double?
    /// How often the app was started in these hours: once more than once means iOS ended it.
    var launches = 0

    var id: Int { alarmTs }

    /// Minutes before the alarm, or nil outside the watched hours.
    static func minute(of now: Date, before alarmTs: Int) -> Int? {
        let left = Double(alarmTs) - now.timeIntervalSince1970
        guard left > 0, left <= Double(watchedMinutes * 60) else { return nil }
        return Int((left / 60).rounded(.up))
    }

    static func holds(_ now: Date, before alarmTs: Int) -> Bool {
        minute(of: now, before: alarmTs).map { $0 <= heldMinutes } ?? false
    }

    func reached(within minutes: Int) -> Int { heartRates.filter { $0 <= minutes }.count }

    /// Whether `LightSleepRule` had enough to go on. Without it, silence says nothing about the wearer's sleep.
    var couldTell: Bool { heartRates.count >= LightSleepRule.minReadings && reached(within: Self.windowMinutes) > 0 }

    /// The longest run of minutes without a heart rate in the last `minutes` before the alarm.
    func longestGap(within minutes: Int) -> Int {
        var longest = 0, run = 0
        for minute in 1...minutes {
            run = heartRates.contains(minute) ? 0 : run + 1
            longest = max(longest, run)
        }
        return longest
    }

    /// Strap battery used in the last hour, in points; nil while charging or without two readings.
    var batteryUsed: Double? {
        guard let batteryAtHold, let batteryAtEnd, batteryAtEnd <= batteryAtHold else { return nil }
        return batteryAtHold - batteryAtEnd
    }
}

/// When a light-sleep alarm would have rung, worked out afterwards from the stored heart rate. The rule is the one Android
/// uses live (`SleepWindowWatcher`): a rise of 6 bpm over the lowest value of the night so far, on minute averages here.
enum LightSleepRule {
    static let riseBpm = 6.0
    static let minReadings = 30
    static let lowCeilingBpm = 90.0

    /// `minutes` is the night's heart rate by the minute, oldest first. Only a minute for which `reached` says yes counts,
    /// for the low as well: a live alarm would not have known the others.
    static func firstRise(in minutes: [(ts: Int, bpm: Double)], windowStart: Int, alarm: Int,
                          reached: (Int) -> Bool = { _ in true }) -> Int? {
        var low: Double?, readings = 0
        for minute in minutes where minute.bpm > 0 && minute.ts < alarm && reached(minute.ts) {
            readings += 1
            if minute.bpm <= lowCeilingBpm { low = min(low ?? minute.bpm, minute.bpm) }
            guard minute.ts >= windowStart, readings >= minReadings, let low else { continue }
            if minute.bpm >= low + riseBpm { return minute.ts }
        }
        return nil
    }
}

/// Fills tonight's `NightReach` from the strap's own packets. A suspended app has no timers, so everything hangs on
/// `note`, which the Bluetooth callback calls.
@MainActor
final class NightReachRecorder {
    static let shared = NightReachRecorder()
    static let enabledKey = "alarm.nightTest"
    private static let alarmKey = "alarm.nightTest.alarmTs"
    private static let holdingKey = "alarm.nightTest.holding"

    private let defaults: UserDefaults
    private let file: URL?
    private(set) var nights: [NightReach]
    private var countedLaunch: Int?
    private var lastMinute: Int?
    private let writes = DispatchQueue(label: "com.noop.night-reach", qos: .utility)

    init(defaults: UserDefaults = .standard, file: URL? = NightReachRecorder.defaultFile) {
        self.defaults = defaults
        self.file = file
        nights = file.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([NightReach].self, from: $0) } ?? []
    }

    nonisolated static var defaultFile: URL? {
        CoachBackup.applicationSupportDirectory()?.appendingPathComponent("night-reach.json")
    }

    var isOn: Bool { defaults.bool(forKey: Self.enabledKey) }

    /// The next strap alarm as `applySmartAlarm` armed it, kept so a start by iOS in the middle of the night knows it.
    var alarmTs: Int? {
        get { defaults.object(forKey: Self.alarmKey) as? Int }
        set {
            guard newValue != alarmTs else { return }
            defaults.set(newValue, forKey: Self.alarmKey)
            // An alarm that was moved before it rang leaves no half-counted night behind.
            let now = Int(Date().timeIntervalSince1970)
            nights.removeAll { $0.alarmTs > now && $0.alarmTs != newValue }
        }
    }

    /// Whether the test holds the strap's stream open.
    var holding: Bool {
        get { defaults.bool(forKey: Self.holdingKey) }
        set { defaults.set(newValue, forKey: Self.holdingKey) }
    }

    /// Writes down that the stream is open for tonight's alarm. True the first time for each alarm.
    func beginHold(now: Date = Date()) -> Bool {
        guard let alarmTs, let minute = NightReach.minute(of: now, before: alarmTs),
              let index = nights.firstIndex(where: { $0.alarmTs == alarmTs }), nights[index].heldFrom == nil
        else { return false }
        holding = true
        nights[index].heldFrom = minute
        save()
        return true
    }

    func wantsHeartRate(now: Date = Date()) -> Bool {
        guard isOn, let alarmTs else { return false }
        return NightReach.holds(now, before: alarmTs)
    }

    /// Counts one packet. True on the first one of a new minute.
    func note(heartRate: Bool, battery: Double?, now: Date = Date()) -> Bool {
        guard isOn, let alarmTs, let minute = NightReach.minute(of: now, before: alarmTs) else {
            return false
        }
        let isNewMinute = lastMinute != minute
        guard isNewMinute || heartRate else { return false }
        var index = nights.firstIndex { $0.alarmTs == alarmTs }
        if index == nil {
            nights.append(NightReach(alarmTs: alarmTs))
            nights = Array(nights.sorted { $0.alarmTs < $1.alarmTs }.suffix(NightReach.keptNights))
            index = nights.firstIndex { $0.alarmTs == alarmTs }
        }
        guard let index else { return false }
        var night = nights[index]
        night.packets.insert(minute)
        if heartRate { night.heartRates.insert(minute) }
        if countedLaunch != alarmTs { countedLaunch = alarmTs; night.launches += 1 }
        // The first reading after the hold began may be an old one, so it starts one minute in.
        if let heldFrom = night.heldFrom, minute < heldFrom, let battery {
            if night.batteryAtHold == nil { night.batteryAtHold = battery }
            night.batteryAtEnd = battery
        }
        lastMinute = minute
        if night != nights[index] {
            nights[index] = night
            save()
        }
        return isNewMinute
    }

    private func save() {
        guard let file else { return }
        writes.async { [nights] in try? JSONEncoder().encode(nights).write(to: file, options: .atomic) }
    }
}
