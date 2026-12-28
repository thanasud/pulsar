import Foundation
@preconcurrency import UserNotifications
import StrandDesign

// MARK: - Target-strain notification (#593)
//
// A single opt-in, default-OFF celebratory nudge: once per day, when the day's Effort (strain) reaches the
// LOW end of today's recovery-derived OPTIMAL strain band (the #43 coupled read), post an "optimal strain
// reached" notification. Twin of the Android `StrainTargetNotifier`/`StrainTargetPolicy` — the pure policy
// must stay byte-identical (feature-level parity).
//
// CLEAN-ROOM: this reimplements the BEHAVIOUR only. The copy is NOOP's own — NOT WHOOP's decompiled
// strings — and the target is NOOP's own recovery→strain band (#43), not a value read off another app.
//
// The gate runs on the 0-21 coupled axis: the day's stored Effort (0-100) is converted with the shipped
// UnitFormatter.effortValue(_, .whoop) at the call site, and the target is the optimal band's lowerBound
// (already 0-21). It is NOT "the instant" you cross the target — day strain is a per-analytics-pass
// rollup, so it fires on the first pass at/after the crossing. Once-per-day dedupe via a persisted day
// string, the same crossing-dedupe idiom as BatteryNotifier / the Android ScheduledReportPolicy.
enum StrainTargetNotifier {
    private static let lastDayKey = "behavior.strainTargetLastDay"

    /// Pure, testable policy + copy — no notification/UserDefaults runtime, so the decision logic is
    /// pinned by StrainTargetPolicyTests. Byte-identical twin of the Android `StrainTargetPolicy`.
    enum StrainTargetPolicy {
        /// Fire at most once per day: only when enabled, BOTH the day strain and the target are known,
        /// the day strain has reached the target, and we haven't already posted for `today`. `dayStrain`
        /// and `target` must be on the SAME axis (the 0-21 coupled axis, per the call site). A nil
        /// `target` means recovery is unknown (calibrating / unscored) ⇒ no target ⇒ never fires
        /// (never guess a target).
        static func shouldNotify(enabled: Bool,
                                 dayStrain: Double?,
                                 target: Double?,
                                 lastNotifiedDay: String?,
                                 today: String) -> Bool {
            guard enabled, let dayStrain, let target else { return false }
            return dayStrain >= target && lastNotifiedDay != today
        }

        /// Title + body for the nudge. `target` is the number to print, already on the wearer's scale.
        /// The gate stays on the 0-21 axis; `onDayUpdate` converts before it calls this.
        /// NOOP's own wording, with the score's name the wearer chose (`DomainTheme.productName`), as Today says it.
        static func copy(target: Int, effortName: String = DomainTheme.effort.productName) -> (title: String, body: String) {
            (String(localized: "\(effortName) target reached"),
             String(localized: "You reached today's \(effortName) target of \(target)."))
        }
    }

    /// Run the policy against the resolved today-row's values and post at most one notification per day.
    /// `dayStrain21`/`target21` are on the 0-21 coupled axis (the caller converts the stored 0-100 Effort
    /// via UnitFormatter and reads the target off the #43 optimal band). No-op on every path that fails
    /// the policy, so the caller can fire it freely each time the day history republishes. The persisted
    /// day marker advances only after an authorized post, so a notifications-denied day still notifies
    /// once they're re-enabled while the same day still shows the reached target (Android twin behaviour).
    static func onDayUpdate(day: String, dayStrain21: Double?, target21: Int?, enabled: Bool) {
        let d = UserDefaults.standard
        guard StrainTargetPolicy.shouldNotify(enabled: enabled,
                                              dayStrain: dayStrain21,
                                              target: target21.map(Double.init),
                                              lastNotifiedDay: d.string(forKey: lastDayKey),
                                              today: day) else { return }
        // The night and the mode decide when (`TrainingNotificationPolicy`). A nudge the mode ruled out is not asked
        // again today; one the wind-down, the night or the quiet hours held back is asked again on the next pass, when
        // that rest time is over (`Decision.settles`).
        let id = "strain-target-\(day)"
        let gate = TrainingNotificationGate.decide(.strainTarget, id: id)
        guard gate.sends else {
            if gate.settles { d.set(day, forKey: lastDayKey) }
            return
        }
        // Non-nil: shouldNotify above required a non-nil target before returning true.
        // Print the chosen scale. 10 on the 0-21 axis is about 48 on the default 0-100 scale,
        // the same rounding Today uses (`ForgeToday.targetText`).
        let copy = StrainTargetPolicy.copy(target: displayedTarget(target21!))
        Task { @MainActor in
            // The dial and the day's one budget across every voice decide (decision 3): a target reached on a day the
            // wearer asked for quiet is not said, and not asked again that day.
            guard await VoiceGate.ask(.strainTarget, id: id) else {
                UserDefaults.standard.set(day, forKey: lastDayKey)
                return
            }
            let center = UNUserNotificationCenter.current()
            // The switch asked for the permission (`NotificationAccess`); here we
            // only check status (no second system prompt) — the BatteryNotifier idiom.
            center.getNotificationSettings { settings in
                guard settings.authorizationStatus == .authorized else { return }
                let content = UNMutableNotificationContent()
                content.title = copy.title
                content.body = copy.body
                content.userInfo = [TrainingNotificationGate.userInfoKey: id]
                VoiceGate.dress(content, .strainTarget)
                center.add(UNNotificationRequest(identifier: "strain-target", content: content, trigger: nil))
                UserDefaults.standard.set(day, forKey: lastDayKey)
                TrainingNotificationGate.recordSent(.strainTarget, id: id)
            }
        }
    }

    /// The 0-21 band edge, printed on the scale Settings stores. Stored effort is 0-100, so the
    /// edge is carried across with ×100/21 and then through `UnitFormatter.effortValue`, the same
    /// path `ForgeToday.targetText` uses. On the 0-21 scale the printed number stays the edge.
    static func displayedTarget(_ target21: Int) -> Int {
        let stored = Double(target21) * 100 / 21
        let shown = UnitFormatter.effortValue(stored, scale: UnitPrefs.currentEffortScale())
        return Int(shown.rounded())
    }
}
