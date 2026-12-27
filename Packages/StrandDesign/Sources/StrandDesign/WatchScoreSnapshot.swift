import Foundation

/// The phone to watch payload. The iPhone is the brain (M1 computes Charge / Effort / Rest with
/// confidence + provenance); this is the small, honest snapshot it pushes over WatchConnectivity for
/// the watch app + its complication to DISPLAY. The watch never recomputes a score, it only renders
/// what arrived here.
///
/// It lives in StrandDesign so BOTH sides import one definition: the iOS `WatchSessionBridge` encodes
/// it, the watchOS app + complication decode it (read from the shared app group's UserDefaults under
/// `latestWatchSnapshot`). One type, one wire shape, so the glance and the complication can never
/// disagree about what the phone said.
///
/// The honesty rule carries through: a calibrating score is the number being `nil` AND the matching
/// `Calibrating` flag set true. The watch UI must render that as "needs more data" (a dash + a small
/// cal marker), NEVER a fabricated number. A score that simply has not been computed yet is also `nil`
/// but with its flag false (missing data, not mid-calibration) and reads as a plain dash.
public struct WatchScoreSnapshot: Codable, Equatable, Sendable {
    // MARK: - WatchConnectivity contract

    /// Dictionary key carrying the encoded snapshot in application-context and message replies.
    /// Both companion apps use this shared constant so the wire contract cannot drift.
    public static let contextKey = "snapshot"
    /// Dictionary key the watch sends when it needs the latest phone snapshot immediately.
    public static let requestLatestKey = "requestLatest"
    /// Whether the phone shows the redesign preview ("New design"). Rides the application context beside the
    /// snapshot and is mirrored into the app group, so the watch and the Live Activity follow the phone's
    /// switch and stay in the shipped look while it is off.
    public static let forgeDesignKey = "forgeDesign"

    /// Charge (recovery), 0 to 100. `nil` when there is no earned number for the day.
    public var charge: Double?
    /// True when Charge is still calibrating (the baseline is not usable yet). When true, `charge` is
    /// `nil` and the watch shows a cal marker rather than a number.
    public var chargeCalibrating: Bool

    /// Effort (strain) on NOOP's 0 to 100 axis. `nil` when there is no usable HR window for the day.
    public var effort: Double?
    /// True when Effort is still calibrating. `effort` is `nil` while this is true.
    public var effortCalibrating: Bool
    /// Effort as the phone shows it on the wearer's chosen axis ("13.9" on 0 to 21), since the watch
    /// cannot read the phone's `effort.scale` setting. nil (older payloads, or 0 to 100) prints `effort`.
    /// Ring fills always stay `effort / 100`.
    public var effortShown: String?

    /// Rest (sleep) composite, 0 to 100. `nil` when there is no matched in-bed session for the day.
    public var rest: Double?
    /// True when Rest is still calibrating. `rest` is `nil` while this is true.
    public var restCalibrating: Bool

    /// Most recent heart rate the phone knows about (bpm). The watch shows its OWN live HR off its
    /// sensor; this is just the last value the phone had, used as a fallback / sync indicator.
    public var hr: Int?

    /// A one line sleep summary for the glance (e.g. "7h 12m · 81% efficiency"), already formatted by
    /// the phone. Empty string when there is nothing to show.
    public var sleepSummary: String

    /// When the phone built this snapshot. The watch shows its age ("as of 2h ago") rather than
    /// implying the numbers are live.
    public var asOf: Date

    /// The anchor day these scores describe, as a "YYYY-MM-DD" local day key (nil when unknown). This is
    /// the day the numbers are ABOUT, which is not the same as `asOf` (when the phone built the snapshot):
    /// you can build a snapshot at 9am that still describes yesterday's scores until today's are computed.
    /// The watch prefers this for its recency label so it reads honestly ("Yesterday") even when the build
    /// is recent. Optional + decodes as nil when absent so older payloads on the wire stay compatible.
    public var scoreDay: String?

    /// One weekly goal for the goal complication, worded by the phone (goals plan §13).
    public struct Goal: Codable, Equatable, Sendable {
        public var name: String
        public var symbol: String
        /// "2/4".
        public var progress: String
        /// "2 to go".
        public var headline: String
        /// The state word, localized by the phone.
        public var stateWord: String
        public var fraction: Double
        public init(name: String, symbol: String, progress: String, headline: String, stateWord: String,
                    fraction: Double) {
            self.name = name
            self.symbol = symbol
            self.progress = progress
            self.headline = headline
            self.stateWord = stateWord
            self.fraction = fraction
        }
    }

    /// The most important weekly goals, first one first. Optional: older payloads decode with nil.
    public var goals: [Goal]?

    public init(charge: Double?, chargeCalibrating: Bool,
                effort: Double?, effortCalibrating: Bool,
                rest: Double?, restCalibrating: Bool,
                hr: Int?, sleepSummary: String, asOf: Date,
                scoreDay: String? = nil, goals: [Goal]? = nil, effortShown: String? = nil) {
        self.charge = charge
        self.chargeCalibrating = chargeCalibrating
        self.effort = effort
        self.effortCalibrating = effortCalibrating
        self.rest = rest
        self.restCalibrating = restCalibrating
        self.hr = hr
        self.sleepSummary = sleepSummary
        self.asOf = asOf
        self.scoreDay = scoreDay
        self.goals = goals
        self.effortShown = effortShown
    }

    // MARK: - Shared app group transport
    //
    // The watch app + its complication read the latest snapshot from their watch-side shared app group.
    // The phone keeps its own cache under the same key so it can answer a watch request immediately;
    // WatchConnectivity, not the app group, crosses the physical device boundary.

    /// The shared app group both the watch app and its complication read the snapshot from, and the
    /// phone-side widgets read the Forge design flag from. Resolved by `AppGroupResolver.current`, the
    /// same resolver behind `WidgetSnapshot.suiteName`, so a re-signed install (AltStore, SideStore, a
    /// certificate signer) reads the group its signature grants rather than the build-time name.
    public static let appGroupId: String = AppGroupResolver.current
    /// The UserDefaults key the latest snapshot is stored under in the shared app group.
    public static let storageKey = "latestWatchSnapshot"

    /// A neutral placeholder for previews / a not-yet-synced watch. Everything calibrating + empty so
    /// nothing fake is ever drawn.
    public static var placeholder: WatchScoreSnapshot {
        WatchScoreSnapshot(charge: nil, chargeCalibrating: true,
                           effort: nil, effortCalibrating: true,
                           rest: nil, restCalibrating: true,
                           hr: nil, sleepSummary: "", asOf: Date(timeIntervalSince1970: 0))
    }

    // MARK: - Freshness
    //
    // The phone is the only thing that computes scores; the watch just renders the last snapshot it has.
    // If the wrist hasn't seen the phone for a long stretch (off the charger, phone dead, app not opened),
    // the numbers it's holding can quietly go stale. These two helpers let the watch UI stay honest about
    // that: degrade a too-old snapshot to a dash, and always show a short recency label next to the rings.

    /// True when this snapshot is too old to present as current. Callers degrade the rings + number to a
    /// dash (and lean on `freshnessText` to explain why) rather than drawing a confidently wrong figure.
    /// The placeholder (asOf at the epoch) always reads stale, which is what we want for a never-synced watch.
    /// The rule is `ScoreFreshness`, which the phone's widgets read too.
    public func isStale(now: Date = Date()) -> Bool {
        ScoreFreshness.isStale(asOf: asOf, now: now)
    }

    /// A short, honest recency label for the glance + complication ("Today" / "Yesterday" / "2h ago").
    public func freshnessText(now: Date = Date()) -> String {
        ScoreFreshness.text(scoreDay: scoreDay, asOf: asOf, now: now)
    }

    /// True when the scores read as CURRENT (`ScoreFreshness.isFreshToday`).
    public func isFreshToday(now: Date = Date()) -> Bool {
        ScoreFreshness.isFreshToday(scoreDay: scoreDay, asOf: asOf, now: now)
    }

    /// Decode the last snapshot the phone wrote into the shared app group, if any.
    public static func load(from defaults: UserDefaults? = UserDefaults(suiteName: appGroupId)) -> WatchScoreSnapshot? {
        guard let defaults,
              let data = defaults.data(forKey: storageKey),
              let snap = try? JSONDecoder().decode(WatchScoreSnapshot.self, from: data) else { return nil }
        return snap
    }

    /// Persist this snapshot into the shared app group so the watch app + complication can read it.
    public func save(to defaults: UserDefaults? = UserDefaults(suiteName: WatchScoreSnapshot.appGroupId)) {
        guard let defaults, let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: WatchScoreSnapshot.storageKey)
    }
}
