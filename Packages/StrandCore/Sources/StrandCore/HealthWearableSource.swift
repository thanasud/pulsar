import Foundation
import WhoopStore

/// Which wearable's readings stand in for a strap when they come through a health platform (Apple Health,
/// Health Connect). Only one source is read at a time: two wearables written into one device would count a
/// night twice and mix two sensors into one baseline. The wearer picks one, or NOOP takes the one that
/// measured the most nights. The same rule on both platforms; the hosts only label their readings.
public enum HealthWearableSource {
    /// What wrote the readings. A phone measures no heart rate at night, so it is never a candidate.
    public enum Kind: String, Codable, Sendable, CaseIterable {
        // Android names these from Health Connect's `Device.TYPE_*`; Apple from the source (`appleSource`).
        case watch, ring, band, phone, other

        /// Order among sources that measured equally many nights: a watch first, then a ring, a band, the rest.
        var rank: Int {
            switch self {
            case .watch: return 0
            case .ring: return 1
            case .band: return 2
            case .other: return 3
            case .phone: return 4
            }
        }
    }

    /// One source as the host found it in the read window.
    public struct Candidate: Equatable, Codable, Sendable {
        /// Stable across reads: `appleWatchKey` for every Apple Watch, otherwise the writing app's id.
        public let key: String
        /// What the wearer reads in the picker ("Apple Watch", "Oura", "Garmin Connect").
        public let name: String
        public let kind: Kind
        /// Nights (wake days) with at least one heart-rate reading from this source between 00:00 and 06:00.
        public let heartRateNights: Int
        /// Nights this source wrote sleep for.
        public let sleepNights: Int

        public init(key: String, name: String, kind: Kind, heartRateNights: Int, sleepNights: Int) {
            self.key = key; self.name = name; self.kind = kind
            self.heartRateNights = heartRateNights; self.sleepNights = sleepNights
        }
    }

    /// The setting's value when the wearer leaves the choice to NOOP.
    public static let automatic = "auto"
    /// Every Apple Watch the wearer has owned is one source, whatever HealthKit's per-device bundle id says.
    public static let appleWatchKey = "apple-watch"

    /// The strap NOOP reads itself, handed to the health platform by its maker's app: the same sensor a second
    /// time, never a second wearable.
    static func mirrorsStrap(_ key: String) -> Bool { key.lowercased().hasPrefix("com.whoop.") }

    /// Whether NOOP reads a WHOOP itself: one is paired and has been connected.
    public static func readsStrapItself(_ devices: [PairedDevice]) -> Bool {
        devices.contains {
            $0.brand.caseInsensitiveCompare("WHOOP") == .orderedSame && $0.status != .archived
                && $0.peripheralId?.isEmpty == false
        }
    }

    /// The source to read: the wearer's pick when it delivered anything in the window; otherwise the source read
    /// last time while it still delivers (so the automatic choice never flips back and forth between two
    /// wearables worn on alternate nights); otherwise the one with the most nights of heart rate and sleep (ties
    /// go to a watch, then a ring, then a band, then by key). Nil when no source measured anything at night. A
    /// phone is never chosen, not even when picked. With `strapRead`, the strap's own copy in the health platform
    /// is left out of the automatic choice while another wearable measured something: it stood in for the wearer's
    /// watch and the device list then showed the strap a second time.
    public static func choose(_ candidates: [Candidate], preferred: String?, previous: String? = nil,
                              strapRead: Bool = false) -> Candidate? {
        let usable = candidates.filter { $0.kind != .phone && ($0.heartRateNights > 0 || $0.sleepNights > 0) }
        if let preferred, preferred != automatic, let picked = usable.first(where: { $0.key == preferred }) {
            return picked
        }
        let others = strapRead ? usable.filter { !mirrorsStrap($0.key) } : usable
        let pool = others.isEmpty ? usable : others
        if let previous, let kept = pool.first(where: { $0.key == previous }) { return kept }
        return pool.min { a, b in
            let sa = a.heartRateNights + a.sleepNights, sb = b.heartRateNights + b.sleepNights
            if sa != sb { return sa > sb }
            if a.kind.rank != b.kind.rank { return a.kind.rank < b.kind.rank }
            return a.key < b.key
        }
    }

    /// True when the wearer picked another wearable than the one read before, and the pick is read now: the
    /// read window is then cleared and read again from the new one. The automatic choice never counts as a
    /// switch: it may read an older stretch from another wearable (a watch worn last year, a ring now), and
    /// those stretches do not overlap. The one exception is leaving the strap's own copy (`mirrorsStrap`), which
    /// covers the same nights as the wearable read instead. Nothing read before (`previous` nil) is no switch either.
    public static func switched(from previous: String?, to now: String?, preferred: String?,
                                strapRead: Bool = false) -> Bool {
        if strapRead, let previous, let now, previous != now, mirrorsStrap(previous) { return true }
        guard let previous, let now, let preferred, preferred != automatic else { return false }
        return now == preferred && previous != now
    }

    /// Counts nights per source from labelled readings. `hr` are (source, epoch second) of heart-rate readings,
    /// `sleep` (source, end epoch second) of sleep samples; a night is the local day a reading's 00:00 to 06:00
    /// falls in, or the day a sleep sample ends on. `info` names and kinds each source key.
    public static func candidates(hr: [(source: String, ts: Int)], sleep: [(source: String, end: Int)],
                                  info: [String: (name: String, kind: Kind)],
                                  calendar: Calendar = .current) -> [Candidate] {
        var hrNights: [String: Set<Int>] = [:]
        for r in hr {
            let date = Date(timeIntervalSince1970: TimeInterval(r.ts))
            guard calendar.component(.hour, from: date) < 6 else { continue }
            hrNights[r.source, default: []].insert(dayKey(date, calendar))
        }
        var sleepNights: [String: Set<Int>] = [:]
        for s in sleep {
            sleepNights[s.source, default: []].insert(dayKey(Date(timeIntervalSince1970: TimeInterval(s.end)), calendar))
        }
        let keys = Set(hrNights.keys).union(sleepNights.keys)
        return keys.sorted().map { key in
            let meta = info[key] ?? (name: key, kind: .other)
            return Candidate(key: key, name: meta.name, kind: meta.kind,
                             heartRateNights: hrNights[key]?.count ?? 0, sleepNights: sleepNights[key]?.count ?? 0)
        }
    }

    /// The key and kind for a sample read from Apple Health. `bundleId` is the writing source's bundle id,
    /// `productType` the hardware it ran on ("Watch6,1", "iPhone14,2"), `deviceModel` HealthKit's device model.
    /// Any Apple Watch is one source; Apple's own iPhone readings are the phone; an app is its bundle id, a
    /// ring or band when its name or device says so.
    public static func appleSource(bundleId: String, name: String, productType: String?,
                                   deviceModel: String?) -> (key: String, kind: Kind) {
        let product = (productType ?? "").lowercased()
        let model = (deviceModel ?? "").lowercased()
        if product.hasPrefix("watch") || model == "watch" { return (appleWatchKey, .watch) }
        if bundleId.hasPrefix("com.apple.health") { return (bundleId, .phone) }
        return (bundleId, kind(named: name + " " + model + " " + bundleId))
    }

    /// A ring or a band recognised by name, for sources that do not say what they are.
    static func kind(named text: String) -> Kind {
        let t = text.lowercased()
        if t.contains("ring") || t.contains("oura") || t.contains("ultrahuman") || t.contains("circular") { return .ring }
        if t.contains("garmin") || t.contains("coros") || t.contains("suunto") || t.contains("watch") { return .watch }
        if t.contains("band") || t.contains("fitbit") || t.contains("polar") || t.contains("amazfit")
            || t.contains("zepp") || t.contains("withings") { return .band }
        return .other
    }

    private static func dayKey(_ date: Date, _ calendar: Calendar) -> Int {
        let c = calendar.gregorianForDayKeys.dateComponents([.year, .month, .day], from: date)
        return (c.year ?? 0) * 10_000 + (c.month ?? 0) * 100 + (c.day ?? 0)
    }
}
