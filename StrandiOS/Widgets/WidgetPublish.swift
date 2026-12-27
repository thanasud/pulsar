#if os(iOS)
import Foundation
import StrandCore
import WidgetKit

extension WidgetSnapshot {
    /// The ACTIVE device's charge for the widget (#2075).
    ///
    /// `LiveState.batteryPct` is the WHOOP's, and `LiveState` is one object every live source writes
    /// into, so publishing it unconditionally put the strap's charge on the widget while a ring was the
    /// active device. Same rule as the Live Console, through the same seam.
    ///
    /// `@MainActor` like both publishers that call it: `AppModel.deviceRegistry` and `LiveState` are
    /// main-actor isolated, so a nonisolated helper cannot read them.
    @MainActor
    static func activeBatteryPct(from model: AppModel) -> Int? {
        LiveConsoleReadout.batteryPercent(
            activeIsWhoop: LiveConsoleReadout.activeIsWhoop(
                devices: model.deviceRegistry?.devices ?? [],
                activeId: model.deviceRegistry?.activeDeviceId,
            ),
            whoopPct: model.live.batteryPct,
            ringPct: model.live.ouraBatteryPct,
        )
    }

    /// Build a glance snapshot from the live app state and publish it to the shared App Group, then
    /// ask WidgetKit to refresh. Called when the app becomes active and after a Health sync.
    ///
    /// `async` because the Rest score (#446) may come from a computed metric series, not a `DailyMetric`
    /// column, so it needs an `exploreSeries` read. The sole caller already runs inside a `Task`, so it
    /// just gains an `await`. Charge, Rest and Effort are Today's rings (`TodaySnapshot`); HRV and resting HR
    /// read off the recovery row, the night Charge describes.
    ///
    /// #911: rows are resolved the way Today resolves them (current LOGICAL local day, `Date()` read here
    /// so the day rolls live as the extension republishes), NOT "the most recent day with any recovery
    /// score". The old anchor drifted around the day rollover: the new logical day exists but isn't scored
    /// yet, so `days.last(where: recovery != nil)` still pointed at yesterday's scored row. Charge may
    /// carry that prior score (Today labels it "Last night"); Rest / Effort may not.
    @MainActor
    static func publish(from model: AppModel) async {
        await refreshWidgetPresence()
        let now = Date()
        // The rings from the block Today builds them from (`TodaySnapshot`), one clock and one read of the days:
        // Charge, Rest and Effort are Today's three rings, so the widget cannot show other figures than the app.
        // HRV and resting heart rate describe the snapshot's recovery row, the night Charge is about (#911).
        let rings = await TodaySnapshot.read(repo: model.repo, now: now)
        let recoveryRow = rings.recoveryRow
        // Today's own Rest, so the widget's ring says what Today's says: a corrected or imported night
        // wins over the stored series, which only moves with the daily pass.
        let restScore = rings.rest
        // #313: honour the user's Effort scale at publish time. The widget extension cannot read the
        // app's plain `@AppStorage(UnitPrefs.effortScaleKey)` (it is not in the App Group), so we
        // pre-format the display string here and keep the 0–100 int for the ring fill (the fill
        // fraction is scale-independent: 38/100 == 8.0/21).
        let effortScale = UnitPrefs.resolveEffortScale(
            UserDefaults.standard.string(forKey: UnitPrefs.effortScaleKey) ?? ""
        )
        // Today's Effort ring itself: the live score floored at today's stored row, through the snapshot's one rule.
        // The publish runs in the app's process, so the live figure is at hand here as it is on Today. Reading it
        // over `metricRow` instead gave no live figure before 04:00 once the calendar day had a banked night.
        let strain = rings.effort(live: await LiveEffort.today(repo: model.repo, profile: model.profile, now: now))
        let effortDisplay: String? = strain.map { stored in
            if effortScale == .whoop {
                return String(format: "%.1f", UnitFormatter.effortValue(stored, scale: .whoop))
            }
            return "\(Int(stored.rounded()))"
        }
        let energySummary = await model.repo.todayEnergy(
            profile: Repository.analyticsProfile(model.profile))
        let energy = energySummary.map { summary in
            WidgetEnergySnapshot(
                day: summary.day,
                totalKcal: summary.totalBurnedSoFar.map { Int($0.rounded()) },
                activeKcal: summary.activeBurnedSoFar.map { Int($0.rounded()) },
                basalKcal: summary.basalBurnedSoFar.map { Int($0.rounded()) },
                projectedKcal: summary.projectedTotalBurn.map { Int($0.rounded()) },
                source: summary.source.rawValue,
                confidence: summary.confidence.rawValue,
                rawWhoopKcal: summary.rawWhoopTotalKcal.map { Int($0.rounded()) },
                uncertaintyPercent: summary.uncertaintyFraction.map { Int(($0 * 100).rounded()) },
                calibrationFactorPermille: summary.appliedCalibrationFactor.map {
                    Int(($0 * 1_000).rounded())
                },
                asOf: now,
                everydayKcal: summary.everydayBurnedSoFar.map { Int($0.rounded()) })
        }
        // #2040: today's stress curve. Self-gating on a cheap heart-rate fingerprint, so a publish that
        // changed nothing costs one indexed COUNT and no rows. Only the FULL path scores it; the live
        // fast path below reuses the previous snapshot and so carries the curve forward untouched.
        let stress = await StressDayCurve.today(repo: model.repo)
        // The widget's own point type is built HERE, at the one place that needs it: `StressPoint`
        // lives in the iOS/widget shared sources, and the producer is now also read by the Today card,
        // which is compiled for macOS too.
        let stressPoints: [StressPoint]? = stress.map { scored in
            scored.result.timeline.map {
                // `startTs` is the wall-clock bucket start with the local shift already undone, so it
                // is a true instant and formats correctly against the device's zone.
                StressPoint(ts: Int64($0.startTs), level: $0.level, moving: $0.maskedForActivity)
            }
        }
        // Loaded ONCE for the carry-forward below. Reaching for `load()` in each of the two arguments
        // would decode the App Group blob twice on any publish that could not score, and this file
        // already went to the trouble of removing one such decode from the live path.
        let storedStress: WidgetSnapshot? = stress == nil ? load() : nil
        let snap = WidgetSnapshot(
            // Today's Charge ring: a carried night only by Today's own rule, never one from before a
            // recalibration, and an empty ring while the baseline is calibrating, as the widget shows no data.
            recovery: rings.charge.pct.map { Int($0.rounded()) },
            // The one live resolver (`LiveHeartRateHub`): a strap or a streaming watch, never an old Health figure.
            bpm: model.liveHeartRate.live?.bpm,
            batteryPct: activeBatteryPct(from: model),
            bonded: model.live.bonded,
            updated: Date(),
            // Stored 0–100 axis for ring fill; display string carries the #313 scale.
            effort: strain.map { Int($0.rounded()) },
            rest: restScore.map { Int($0.rounded()) },
            hrv: recoveryRow?.avgHrv.map { Int($0.rounded()) },
            restingHr: recoveryRow?.restingHr,
            effortDisplay: effortDisplay,
            effortWhoop: effortScale == .whoop,
            energy: energy,
            // nil when the curve could not be scored at all, which must not blank a widget that already
            // has one: carry the stored values forward instead of publishing an absence.
            stressSeries: stressPoints ?? storedStress?.stressSeries,
            stressDay: stress?.day ?? storedStress?.stressDay,
            // The days the rings describe, so a widget names a score's age the way the watch does (`ScoreFreshness`):
            // the day of the rings as the watch's `scoreDay`, a carried night's, and Rest's when today has no row.
            scoreDay: rings.metricRow != nil ? (rings.todayRow?.day ?? rings.logicalKey) : nil,
            chargeDay: { if case .carried(_, let day, _) = rings.charge { return day } else { return nil } }(),
            restDay: rings.todayRow == nil ? rings.recoveryRow?.day : nil,
            chargeNightsLeft: rings.charge.nightsLeft
        )
        saveAndReloadIfChanged(snap)
        TonightWidgetPublisher.publish(from: model, now: now)
        // The ten fitness widgets read their own payload, built from the same moment's data.
        await FitnessWidgetPublisher.publish(from: model, now: now)
    }

    /// Publish fields that come directly from the live BLE state without re-reading the Rest metric
    /// series. HR is admitted once a minute and battery arrives about every eight minutes; routing those
    /// hooks through the full `publish` path used to query up to 4,000 days of Rest history every time even
    /// though none of the score fields could have changed. Reusing the last full snapshot keeps every score
    /// byte-identical and changes only the three live fields. A cold start with no snapshot falls back to a
    /// full build so this fast path can never publish an incomplete first glance. The first live update
    /// after a local-day rollover also takes the full path so the score anchor advances with Today.
    @MainActor
    static func publishLive(from model: AppModel) async {
        let now = Date()
        guard var snap = load(), !liveUpdateRequiresFullBuild(previous: snap, now: now) else {
            await publish(from: model)
            return
        }
        // The loaded value IS the current on-disk state (this runs on the main actor, so nothing else
        // rewrote it between here and the save); hand it to the dedup so the live path reads the App Group
        // ONCE per tick instead of loading it again inside saveAndReloadIfChanged.
        let previous = snap
        snap.bpm = model.liveHeartRate.live?.bpm
        snap.batteryPct = Self.activeBatteryPct(from: model)
        snap.bonded = model.live.bonded
        snap.updated = now
        saveAndReloadIfChanged(snap, previous: previous)
    }

    /// Persist and ask WidgetKit for a new timeline only when a rendered field changed. The snapshot's
    /// timestamp is metadata only (no widget family displays it), so an otherwise-identical publish is a
    /// true no-op rather than an App-Group write plus an extension reload.
    /// `previous` lets the live fast path pass the snapshot it already loaded (it runs on the main actor,
    /// so that value is still current); the full publish path omits it and this loads once for the dedup.
    @MainActor
    private static func saveAndReloadIfChanged(_ snap: WidgetSnapshot, previous: WidgetSnapshot? = nil) {
        let previous = previous ?? load()
        // Per-KIND reloads, not `reloadAllTimelines()`: a battery tick moves the glance widget and
        // nothing else, and rebuilding the rings/energy/heart-rate timelines for it is exactly the cost
        // the dedup exists to avoid. Upstream reloads everything because it dedups on one combined
        // predicate; this fork already has the per-widget predicates, so it spends the reloads it owes.
        let glanceChanged = glanceContentChanged(from: previous, to: snap)
        let ringsChanged = ringsContentChanged(from: previous, to: snap)
        let energyChanged = energyContentChanged(from: previous, to: snap)
        // The heart-rate widget (#1957) renders the CURRENT bpm and the trace behind it, so it reloads
        // when either moves — a new trace bucket is a visible change there even when the number is not.
        let tracePoint = WidgetSnapshot.traceNeedsPoint(previous: previous, bpm: snap.bpm, now: snap.updated)
        let heartRateChanged = previous?.bpm != snap.bpm || tracePoint
        if glanceChanged || ringsChanged || energyChanged || heartRateChanged {
            snap.save(previousSeries: previous?.hrSeries ?? [])
            if glanceChanged { WidgetCenter.shared.reloadTimelines(ofKind: "NOOPWidget") }
            if ringsChanged {
                WidgetCenter.shared.reloadTimelines(ofKind: "NOOPRingsWidget")
                // Forge Today draws the same three rings; it was left to WidgetKit's own schedule.
                WidgetCenter.shared.reloadTimelines(ofKind: "ForgeTodayWidget")
            }
            if energyChanged { WidgetCenter.shared.reloadTimelines(ofKind: "NOOPEnergyWidget") }
            // A trace point alone is deliberately NOT a reload: it is for the next timeline WidgetKit
            // builds anyway, and spending one a minute at rest is what the dedup is here to prevent.
            if previous?.bpm != snap.bpm { WidgetCenter.shared.reloadTimelines(ofKind: "HeartRateWidget") }
            // WidgetKit offers no synchronous way to know whether a widget is placed, so the reload
            // still goes out and the outcome is instead recorded honestly. Counting it as a reload
            // would make a widget-removed export read exactly like a widget-installed one, which is
            // half the comparison the counters exist for.
            if !(glanceChanged || ringsChanged || energyChanged || previous?.bpm != snap.bpm) {
                WidgetTelemetry.noteDeclined()   // trace-only write: persisted, nothing reloaded
            } else if WidgetTelemetry.widgetsInstalled {
                WidgetTelemetry.noteReloaded()
            } else {
                WidgetTelemetry.noteNoWidget()
            }
        } else if liveUpdateRequiresFullBuild(previous: previous, now: snap.updated) {
            // The rollover's visible values can legitimately match yesterday's. Persist the fresh day
            // stamp once without spending a redundant WidgetKit reload, so later live ticks stay fast.
            snap.save(previousSeries: previous?.hrSeries ?? [])
            WidgetTelemetry.noteDeclined()
        } else {
            // Nothing at all to do. Counted rather than left as a silent fall-through: an outcome that
            // records nothing is exactly how the Android counters came to report publishes that never
            // went anywhere as if they had.
            WidgetTelemetry.noteDeclined()
        }
    }

    /// Ask WidgetKit whether any widget is actually installed, and remember the answer.
    ///
    /// Only on the full publish path: it is already `async`, and the once-a-minute live path has no
    /// `await` to spend on an XPC round trip it does not need. The answer changes when a user adds or
    /// removes a widget, which is exactly when the app is being foregrounded anyway, so a value from
    /// the last full publish is fresh enough for a diagnostic.
    ///
    /// A failure leaves the previous answer in place rather than guessing, and "never asked" counts as
    /// installed — over-reporting reloads is the safe direction for a figure meant to show a cost.
    @MainActor
    private static func refreshWidgetPresence() async {
        let installed: Bool? = await withCheckedContinuation { continuation in
            WidgetCenter.shared.getCurrentConfigurations { result in
                switch result {
                case .success(let widgets): continuation.resume(returning: !widgets.isEmpty)
                case .failure: continuation.resume(returning: nil)
                }
            }
        }
        if let installed { WidgetTelemetry.noteWidgetsInstalled(installed) }
    }

    /// #114/#169: HR is the ONE high-frequency widget-publish trigger — `model.bpm` moves every few
    /// seconds during activity, unlike battery (~8 min) or connection flips (rare). Left ungated, the
    /// `model.$bpm` hook rewrote the shared snapshot + called `reloadAllTimelines()` on every tick (and,
    /// before the live-only fast path, also re-read the full Rest series). This caps HR-DRIVEN publishes
    /// to one per `interval`, mirroring Android's `PushGate` 60 s `HR_REFRESH_MS` cadence. Only the bpm
    /// hook consults it; the low-frequency score/battery/connection/scenePhase publish sites stay ungated,
    /// exactly as before. `@MainActor` (the hook already runs there), so the timestamp needs no locking.
    @MainActor
    enum HRPublishThrottle {
        static let interval: TimeInterval = 60
        private static var lastPublishedAt: Date = .distantPast
        /// True (and stamps `now`) when at least `interval` has elapsed since the last HR-driven publish;
        /// false to skip this HR change. The first call always admits (`.distantPast`).
        static func admit(now: Date = Date()) -> Bool {
            guard now.timeIntervalSince(lastPublishedAt) >= interval else {
                WidgetTelemetry.noteGated(now: now)
                return false
            }
            lastPublishedAt = now
            WidgetTelemetry.noteAdmitted(now: now)
            return true
        }
    }
}
#endif
