import Foundation
import StrandDesign

/// Energy payload prepared by the app. Kept independent of StrandAnalytics so the widget extension
/// remains a tiny App-Group reader and never opens the database or links the analytics package.
public struct WidgetEnergySnapshot: Codable, Equatable {
    public var day: String
    public var totalKcal: Int?
    public var activeKcal: Int?
    public var basalKcal: Int?
    /// Everyday burn (sitting, standing, small things above resting). Optional so older snapshots decode.
    public var everydayKcal: Int?
    public var projectedKcal: Int?
    public var source: String
    public var confidence: String
    public var rawWhoopKcal: Int?
    public var uncertaintyPercent: Int?
    /// Multiplier ×1000, e.g. 1080 = ×1.080. Integer keeps rendered-content comparisons stable.
    public var calibrationFactorPermille: Int?
    public var asOf: Date

    public init(day: String, totalKcal: Int?, activeKcal: Int?, basalKcal: Int?,
                projectedKcal: Int?, source: String, confidence: String,
                rawWhoopKcal: Int? = nil, uncertaintyPercent: Int? = nil,
                calibrationFactorPermille: Int? = nil, asOf: Date, everydayKcal: Int? = nil) {
        self.day = day
        self.everydayKcal = everydayKcal
        self.totalKcal = totalKcal
        self.activeKcal = activeKcal
        self.basalKcal = basalKcal
        self.projectedKcal = projectedKcal
        self.source = source
        self.confidence = confidence
        self.rawWhoopKcal = rawWhoopKcal
        self.uncertaintyPercent = uncertaintyPercent
        self.calibrationFactorPermille = calibrationFactorPermille
        self.asOf = asOf
    }
}

/// Small, Codable glance snapshot shared between the iOS app and its widget/Live-Activity extension
/// via an App Group. The app writes it; the widget reads it. Keeping it tiny avoids any cross-process
/// database access — the widget never opens SQLite.
public struct WidgetSnapshot: Codable, Equatable {
    public var recovery: Int?    // Charge (0–100)
    public var bpm: Int?
    public var batteryPct: Int?
    public var bonded: Bool
    public var updated: Date
    // Richer glance fields (#446). All OPTIONAL with nil defaults so a snapshot written by an OLDER app
    // build (which never encoded these keys) still decodes — Codable fills a missing optional with nil.
    public var effort: Int?      // Effort / strain on NOOP's 0–100 axis (ring fill is always this / 100)
    public var rest: Int?        // Rest (sleep_performance) score, 0–100
    public var hrv: Int?         // HRV (ms), whole-number for the glance
    public var restingHr: Int?   // Resting heart rate (bpm)
    // #313 Effort scale for the glance. Pre-formatted at publish time because the widget extension
    // cannot read the app's plain UserDefaults `effort.scale` key (it lives outside the App Group).
    // When nil (older snapshot), the widget falls back to whole-number `effort` on the 0–100 axis.
    public var effortDisplay: String?
    /// True when `effortDisplay` is on WHOOP's 0–21 axis; false/nil means 0–100. Accessibility only.
    public var effortWhoop: Bool?
    /// Today's energy expenditure. Optional so every snapshot written by an older app still decodes.
    public var energy: WidgetEnergySnapshot?
    /// The last `HrTrace.windowSec` of heart rate, one point per minute, for the trace widget (#1957).
    ///
    /// Folded in by `save()` rather than by the callers that build a snapshot, which is the twin of the
    /// Android store owning it: nothing that publishes had to learn the retention rule. Optional so a
    /// snapshot written by an older build still decodes.
    public var hrSeries: [HrPoint]?
    /// Today's hourly stress curve for the stress widget (#2040), earliest to latest.
    ///
    /// Unlike `hrSeries` this is NOT folded by `save()`. It arrives complete from the publish that
    /// scored the day, so a publish either carries a whole day or says nothing about stress at all, and
    /// the live fast path simply carries the loaded value forward untouched. Optional so a snapshot
    /// written by an older build still decodes.
    public var stressSeries: [StressPoint]?
    /// Local day number `stressSeries` was scored for, or nil when no curve has been published.
    ///
    /// Read back as the staleness check: a curve from any day but today is dropped rather than drawn,
    /// so the widget cannot show yesterday's afternoon under today's date while waiting for the first
    /// scorable hour after midnight.
    public var stressDay: Int?
    /// The day the rings describe (`yyyy-MM-dd`), the one the watch labels its recency by (`scoreDay`). Optional so
    /// an older snapshot still decodes; without it no widget claims an age.
    public var scoreDay: String?
    /// The night a carried Charge comes from, when Charge is not today's own (Today's "Last night").
    public var chargeDay: String?
    /// The day Rest is read from when today has no row yet.
    public var restDay: String?
    /// While Charge is still learning its baseline, the nights it needs before the first one, so a widget says when
    /// instead of an empty ring. Nil in every other state and in a snapshot written by an older build.
    public var chargeNightsLeft: Int?

    public init(recovery: Int?, bpm: Int?, batteryPct: Int?, bonded: Bool, updated: Date,
                effort: Int? = nil, rest: Int? = nil, hrv: Int? = nil, restingHr: Int? = nil,
                effortDisplay: String? = nil, effortWhoop: Bool? = nil,
                energy: WidgetEnergySnapshot? = nil,
                hrSeries: [HrPoint]? = nil, stressSeries: [StressPoint]? = nil,
                stressDay: Int? = nil, scoreDay: String? = nil, chargeDay: String? = nil, restDay: String? = nil,
                chargeNightsLeft: Int? = nil) {
        self.chargeNightsLeft = chargeNightsLeft
        self.scoreDay = scoreDay
        self.chargeDay = chargeDay
        self.restDay = restDay
        self.recovery = recovery
        self.bpm = bpm
        self.batteryPct = batteryPct
        self.bonded = bonded
        self.updated = updated
        self.effort = effort
        self.rest = rest
        self.hrv = hrv
        self.restingHr = restingHr
        self.effortDisplay = effortDisplay
        self.effortWhoop = effortWhoop
        self.energy = energy
        self.hrSeries = hrSeries
        self.stressSeries = stressSeries
        self.stressDay = stressDay
    }

    /// The curve to DRAW: what was published, unless it belongs to a day that is over.
    ///
    /// Resolved on read rather than cleared on write, the same discipline `HrTrace.prune` applies to
    /// age: nothing runs at midnight to tidy the App Group, so the check has to happen where the value
    /// is used. Calendar is injectable so a test can cross a rollover without waiting for one.
    public func stressCurve(now: Date = Date(), calendar: Calendar = .current) -> [StressPoint] {
        guard let stressDay, let stressSeries,
              stressDay == WidgetSnapshot.localDayNumber(now, calendar: calendar) else { return [] }
        return stressSeries
    }

    /// Days since the epoch on the LOCAL calendar, corresponding to Kotlin's
    /// `LocalDate.toEpochDay()` built-in.
    ///
    /// Counted by the calendar rather than by dividing the day's start by 86 400. That arithmetic is
    /// wrong on a DST day and measurably so: walking a year of local noons, `Europe/London` produces
    /// ONE day whose number equals the previous day's, because its winter offset is UTC and a
    /// 23-hour day then lands inside the same 86 400-second bucket. On that day the widget would have
    /// read yesterday's curve as today's and drawn it, which is the one thing this number exists to
    /// prevent. The calendar knows how long each local day actually was.
    public static func localDayNumber(_ date: Date, calendar: Calendar = .current) -> Int {
        let epoch = calendar.startOfDay(for: Date(timeIntervalSince1970: 0))
        return calendar.dateComponents([.day], from: epoch,
                                       to: calendar.startOfDay(for: date)).day ?? 0
    }

    /// App Group suite the app, the widgets and the Live Activity share. Resolved by
    /// `AppGroupResolver.current` (StrandDesign), the same resolver `WatchScoreSnapshot.appGroupId`
    /// uses, so every reader lands on the group the signature actually grants: the configured
    /// `$(APP_GROUP_ID)` under Xcode, the team-suffixed `ALTAppGroups` entry under AltStore / SideStore,
    /// or a group from the signing profile under a certificate signer. If none is granted,
    /// `UserDefaults(suiteName:)` still returns a store but a private one, and every consumer
    /// (PendingIntents, WidgetSnapshot.publish, Live Activity) writes where no other process reads.
    public static let suiteName: String = AppGroupResolver.current
    public static let storageKey = "noop.widget.snapshot"
    public static let lastReadAtKey = "noop.widget.lastReadAt"
    public static let lastReadFoundKey = "noop.widget.lastReadFound"

    /// The build-time part of the resolution, over one Info.plist: kept for the tests that pin how an
    /// AltStore / SideStore `ALTAppGroups` list is read.
    static func resolveSuiteName(infoDictionary: [String: Any]) -> String {
        AppGroupResolver.resolve(info: infoDictionary)
    }

    /// Whether this process's signature actually grants the App Group. A signature without any App Group
    /// (a plain wildcard profile, Sideloadly with a free Apple ID) leaves `UserDefaults(suiteName:)`
    /// returning a private store, so this container lookup is the test that tells the two apart.
    public static var groupContainerAvailable: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: suiteName) != nil
    }

    /// Debug-only canary: trips on the first run after a misprovisioning so the silent no-op gets
    /// caught immediately rather than masquerading as "widget shows nothing yet." Release builds do
    /// nothing — App Store apps can't crash on a missing entitlement.
    public static func assertGroupProvisioned() {
        assert(UserDefaults(suiteName: suiteName) != nil,
               "App Group '\(suiteName)' not provisioned on this target — check the entitlement.")
    }

    public static var placeholder: WidgetSnapshot {
        // Gallery / pre-publish stand-in: realistic Charge · Effort · Rest on the 0–100 axis so the
        // three-ring Home Screen layouts (and the large grid) preview with filled arcs, not dashes.
        WidgetSnapshot(recovery: 72, bpm: 58, batteryPct: 84, bonded: true, updated: Date(),
                       effort: 38, rest: 81, hrv: 64, restingHr: 52,
                       effortDisplay: "38", effortWhoop: false,
                       energy: WidgetEnergySnapshot(day: Self.localDayKey(Date()), totalKcal: 1_420,
                                                    activeKcal: 430, basalKcal: 990,
                                                    projectedKcal: 2_380, source: "appleSplit",
                                                    confidence: "solid", asOf: Date()))
    }

    /// Honest runtime state when the app has not published a readable snapshot yet. Unlike
    /// `placeholder`, this is user-visible and must never imply that sample data is real.
    static var unavailable: WidgetSnapshot {
        WidgetSnapshot(recovery: nil, bpm: nil, batteryPct: nil, bonded: false, updated: .distantPast)
    }

    private static func loadSnapshot(from defaults: UserDefaults?) -> WidgetSnapshot? {
        guard let defaults,
              let data = defaults.data(forKey: storageKey),
              let snap = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else { return nil }
        return snap
    }

    /// Record when a widget extension read the shared suite and whether a snapshot was found.
    /// Stored in separate keys so the snapshot payload (`storageKey`) itself is never mutated.
    public static func recordWidgetRead(found: Bool,
                                        defaults: UserDefaults? = nil,
                                        now: Date = Date()) {
        guard let store = defaults ?? UserDefaults(suiteName: suiteName) else { return }
        store.set(now.timeIntervalSince1970, forKey: lastReadAtKey)
        store.set(found, forKey: lastReadFoundKey)
    }

    /// Read the last-published snapshot from the shared suite, if any.
    /// When called inside an app extension (`.appex`), records the read timestamp and outcome.
    public static func load() -> WidgetSnapshot? {
        let defaults = UserDefaults(suiteName: suiteName)
        let snap = loadSnapshot(from: defaults)
        if Bundle.main.bundleURL.pathExtension == "appex" {
            recordWidgetRead(found: snap != nil, defaults: defaults)
        }
        return snap
    }

    /// Mask any team ID or foreign certificate-profile suffix on an App Group identifier.
    ///
    /// AltStore / SideStore append `.<TEAMID>` to `configuredGroup`, so keeping `configuredGroup`
    /// and replacing the trailing suffix with `.…` hides the Team ID while keeping the group name
    /// legible (unlike `IOSDiagnostics.maskedIdentifier`, which keeps only the last segment).
    public static func maskedGroupName(_ group: String, configuredGroup: String?) -> String {
        let trimmedGroup = group.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedGroup.isEmpty else { return "?" }
        let configured = configuredGroup?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !configured.isEmpty {
            if trimmedGroup == configured { return trimmedGroup }
            if trimmedGroup.hasPrefix(configured + ".") { return "\(configured).…" }
            return "group.…"
        }
        if trimmedGroup == AppGroupResolver.fallbackGroup { return trimmedGroup }
        return "group.…"
    }

    /// Pure formatter for the iOS diagnostics widget status line.
    public static func diagnosticLine(groupName: String,
                                      configuredGroup: String?,
                                      groupGranted: Bool,
                                      lastPublished: Date?,
                                      lastRead: Date?,
                                      lastReadFound: Bool?) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        iso.timeZone = TimeZone(secondsFromGMT: 0)

        let masked = maskedGroupName(groupName, configuredGroup: configuredGroup)
        let grantedText = groupGranted ? "yes" : "no"
        let publishedText = lastPublished.map { iso.string(from: $0) } ?? "never"
        let readText: String = {
            guard let lastRead else { return "never" }
            let stamp = iso.string(from: lastRead)
            let outcome: String
            switch lastReadFound {
            case true?: outcome = "found data"
            case false?: outcome = "no data"
            case nil: outcome = "unknown"
            }
            return "\(stamp) (\(outcome))"
        }()
        return "Widget snapshot: group \(masked), granted \(grantedText), published \(publishedText), last read \(readText)"
    }

    /// Diagnostics summary line for the current process's App Group and stored publish/read state.
    public static func currentDiagnosticLine(defaults: UserDefaults? = nil,
                                             configuredGroup: String? = Bundle.main.infoDictionary?["AppGroupIdentifier"] as? String,
                                             groupName: String = suiteName,
                                             groupGranted: Bool = groupContainerAvailable) -> String {
        let store = defaults ?? UserDefaults(suiteName: groupName)
        let lastPublished = loadSnapshot(from: store)?.updated
        let lastRead = (store?.object(forKey: lastReadAtKey) as? Double).map { Date(timeIntervalSince1970: $0) }
        let lastReadFound = store?.object(forKey: lastReadFoundKey) as? Bool
        return diagnosticLine(
            groupName: groupName,
            configuredGroup: configuredGroup,
            groupGranted: groupGranted,
            lastPublished: lastPublished,
            lastRead: lastRead,
            lastReadFound: lastReadFound
        )
    }

    /// What a widget may DRAW now: Effort belongs to one day (it rolls at 04:00, as Today's does), so a snapshot
    /// left from yesterday keeps its carried Charge and Rest but no longer states an Effort.
    /// A snapshot older than the watch's staleness rule (`ScoreFreshness.isStale`, about a day and a half: the app has
    /// not run) states no score at all; each widget names the age instead (`chargeAge`, `restAge`), as the watch does.
    public func forDisplay(now: Date = Date(), calendar: Calendar = .current) -> WidgetSnapshot {
        let stale = scoresStale(now: now)
        guard stale || WidgetDay.key(updated, calendar: calendar) != WidgetDay.key(now, calendar: calendar) else { return self }
        var copy = self
        copy.effort = nil
        copy.effortDisplay = nil
        // Counted for the day the app last looked: a night may have passed since.
        copy.chargeNightsLeft = nil
        if stale {
            copy.recovery = nil
            copy.rest = nil
            copy.hrv = nil
            copy.restingHr = nil
        }
        return copy
    }

    /// When the scores were last brought up to date is older than the staleness rule.
    public func scoresStale(now: Date = Date()) -> Bool { ScoreFreshness.isStale(asOf: updated, now: now) }

    /// The age of the Charge shown, nil when it is today's: "Yesterday" for a carried night, a weekday or "5 days ago"
    /// further back. The same words and the same rule as the watch (`ScoreFreshness`).
    public func chargeAge(now: Date = Date()) -> String? { age(of: chargeDay ?? scoreDay, now: now) }

    /// The age of the Rest shown, nil when it is today's.
    public func restAge(now: Date = Date()) -> String? { age(of: restDay ?? scoreDay, now: now) }

    /// The age of the rings together: the oldest of Charge and Rest that is not today's, nil when both are.
    public func scoresAge(now: Date = Date()) -> String? { chargeAge(now: now) ?? restAge(now: now) }

    /// One rule with Android's widgets (`widgets.scoreAge` reads the same `ScoreFreshness.ageKind`).
    private func age(of day: String?, now: Date) -> String? {
        ScoreFreshness.ageText(of: day, asOf: updated, now: now)
    }

    /// Persist this snapshot into the shared suite, folding the live bpm into the trace on the way.
    ///
    /// The fold happens HERE, not in the callers that build a snapshot, so nothing that publishes has to
    /// know the retention rule — the twin of the Android store owning it. A snapshot with no bpm leaves
    /// the stored trace alone rather than truncating it, so a quiet strap does not erase the history the
    /// widget is drawing.
    public func save() {
        save(previousSeries: WidgetSnapshot.load()?.hrSeries ?? [])
    }

    /// As `save()`, for a caller that already holds the stored snapshot.
    ///
    /// The publish path loads `previous` to decide whether anything changed, and `save()` was then
    /// decoding the same App Group blob a second time just to reach the trace. Handing the series in
    /// costs the caller nothing and removes a full JSON decode from every publish.
    public func save(previousSeries: [HrPoint]) {
        guard let defaults = UserDefaults(suiteName: WidgetSnapshot.suiteName) else { return }
        var toStore = self
        let previous = previousSeries
        let nowSec = Int64(updated.timeIntervalSince1970)
        toStore.hrSeries = bpm.map { HrTrace.append(previous, ts: nowSec, bpm: $0, nowSec: nowSec) }
            ?? HrTrace.prune(previous, nowSec: nowSec)
        guard let data = try? JSONEncoder().encode(toStore) else { return }
        defaults.set(data, forKey: WidgetSnapshot.storageKey)
    }

    /// Does the TRACE need a point, even though nothing the header renders has changed?
    ///
    /// `renderedContentChanged` compares bpm, not history, so a steady heart — the ordinary case at rest
    /// — produced no publish and therefore no new trace point. The trace would stop advancing while the
    /// strap streamed happily, and pruning would eventually empty it. Android does not have this problem
    /// because its PushGate re-admits an unchanged key once a minute; this is that rule.
    ///
    /// Keyed on the BUCKET rather than elapsed seconds, so it asks for a write exactly when
    /// `HrTrace.append` would actually record one, and never more often.
    static func traceNeedsPoint(previous: WidgetSnapshot?, bpm: Int?, now: Date) -> Bool {
        guard let bpm, bpm > 0 else { return false }
        guard let last = previous?.hrSeries?.last else { return true }
        return Int64(now.timeIntervalSince1970) / HrTrace.bucketSec > last.ts / HrTrace.bucketSec
    }

    /// Whether publishing `next` would change anything the widget actually renders. `updated` is
    /// deliberately excluded: no widget family displays it, and treating a fresh timestamp as content
    /// would defeat deduplication because every otherwise-identical build creates a new date.
    ///
    /// Shared by the full score publish and the live-only fast path so a redundant foreground, repository,
    /// battery, or connection signal does not rewrite App-Group defaults and ask WidgetKit to rebuild an
    /// identical timeline. nil means the app has never published, so the first snapshot always writes.
    static func renderedContentChanged(from previous: WidgetSnapshot?, to next: WidgetSnapshot) -> Bool {
        glanceContentChanged(from: previous, to: next)
            || energyContentChanged(from: previous, to: next)
    }

    static func glanceContentChanged(from previous: WidgetSnapshot?, to next: WidgetSnapshot) -> Bool {
        guard let previous else { return true }
        return previous.recovery != next.recovery || previous.bpm != next.bpm
            || previous.batteryPct != next.batteryPct || previous.bonded != next.bonded
            || previous.effort != next.effort || previous.rest != next.rest
            || previous.hrv != next.hrv || previous.restingHr != next.restingHr
            || previous.effortDisplay != next.effortDisplay
            || previous.effortWhoop != next.effortWhoop
            // The curve joins the comparison (#2040): a publish that scored a fresh hour and changed
            // nothing else would otherwise be deduped away, and the widget would sit an hour behind
            // until some unrelated field moved. The DAY joins it too, so the first publish after
            // midnight still reaches WidgetKit even when the new day has no scored hour yet.
            || previous.stressSeries != next.stressSeries
            || previous.stressDay != next.stressDay
            // The days the scores describe are rendered as their age, so a new day with the same figures publishes.
            || previous.scoreDay != next.scoreDay || previous.chargeDay != next.chargeDay
            || previous.restDay != next.restDay
            || previous.chargeNightsLeft != next.chargeNightsLeft
    }

    static func ringsContentChanged(from previous: WidgetSnapshot?, to next: WidgetSnapshot) -> Bool {
        guard let previous else { return true }
        return previous.recovery != next.recovery || previous.effort != next.effort
            || previous.rest != next.rest || previous.effortDisplay != next.effortDisplay
            || previous.effortWhoop != next.effortWhoop
            || previous.chargeNightsLeft != next.chargeNightsLeft
    }

    static func energyContentChanged(from previous: WidgetSnapshot?, to next: WidgetSnapshot) -> Bool {
        guard let previous else { return true }
        switch (previous.energy, next.energy) {
        case (nil, nil): return false
        case (nil, _), (_, nil): return true
        case let (a?, b?):
            // `asOf` is freshness metadata, not a reason to rebuild an otherwise identical widget.
            // It advances only when one of the values the Energy widget renders changes.
            return a.day != b.day || a.totalKcal != b.totalKcal || a.activeKcal != b.activeKcal
                || a.basalKcal != b.basalKcal || a.everydayKcal != b.everydayKcal
                || a.projectedKcal != b.projectedKcal
                || a.source != b.source || a.confidence != b.confidence
                || a.rawWhoopKcal != b.rawWhoopKcal
                || a.uncertaintyPercent != b.uncertaintyPercent
                || a.calibrationFactorPermille != b.calibrationFactorPermille
        }
    }

    /// Locale-safe yyyy-MM-dd key shared with the widget's midnight stale-data guard.
    public static func localDayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = dayKeyCalendar(calendar).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// `calendar` on the Gregorian calendar, in its time zone: the one every stored day key is written in. The
    /// widget extension has no WhoopStore, so this is its copy of `Calendar.gregorianForDayKeys`; a Thai
    /// iPhone's default Buddhist calendar would otherwise key today as 2569.
    public static func dayKeyCalendar(_ calendar: Calendar) -> Calendar {
        if calendar.identifier == .gregorian { return calendar }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        gregorian.locale = calendar.locale
        gregorian.firstWeekday = calendar.firstWeekday
        gregorian.minimumDaysInFirstWeek = calendar.minimumDaysInFirstWeek
        return gregorian
    }

    /// A live-only update may reuse score fields only within the same local calendar day and the same app day, which
    /// rolls at 04:00: a strap streaming all night otherwise kept yesterday's Effort past 04:00. At rollover,
    /// the full publisher must resolve `Repository.widgetAnchor` again so yesterday's Charge/Rest cannot
    /// be carried forward indefinitely by a stream of HR updates. Calendar is injectable for deterministic
    /// tests; production uses the user's current calendar and time zone.
    static func liveUpdateRequiresFullBuild(previous: WidgetSnapshot?, now: Date,
                                            calendar: Calendar = .current) -> Bool {
        guard let previous else { return true }
        return !calendar.isDate(previous.updated, inSameDayAs: now)
            || WidgetDay.key(previous.updated, calendar: calendar) != WidgetDay.key(now, calendar: calendar)
    }
}
