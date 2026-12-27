import WidgetKit
import SwiftUI
import StrandDesign

/// The widget extension entry point. Bundles the glanceable widget, the three-rings widget
/// (redesign §9), the energy widget, the live-HR Live Activity, the heart-rate trace widget (#1957),
/// the stress curve widget (#2040), the Coach brief widget, the strap-sync Live Activity, the fasting Live Activity,
/// the ten fitness widgets (`NOOPFitnessWidgets`), the Nutrition and Tonight widgets (`NOOPDayWidgets`), the Log widget (`NOOPLogWidget`) and, from iOS 18, the Control Center controls (`NOOPControlWidgets`).
///
/// The brief widget renders whatever `CoachBriefScheduler` last stored, and that store is now fed by
/// this fork's OWN brief (`AICoachEngine.generateBriefText`) rather than a second generation path — so
/// the widget, the notification and the Coach transcript quote one model run.
@main
struct NOOPWidgetBundle: WidgetBundle {
    /// The widgets follow the app's design choice, which the app mirrors into the App Group.
    init() {
        // The scores' translated names when the wearer chose them in the app, which mirrors the switch into the
        // App Group (`ScoreNaming`).
        if let group = UserDefaults(suiteName: WidgetSnapshot.suiteName) { ScoreNamesBundle.installIfChosen(group) }
        let on = UserDefaults(suiteName: WatchScoreSnapshot.appGroupId)?.bool(forKey: WatchScoreSnapshot.forgeDesignKey) ?? false
        NoopVisualStyle.skin = on ? .forge : .standard
        NoopVisualStyle.forgeProfile = NoopVisualStyle.ForgeColorProfile.resolve(
            UserDefaults(suiteName: WatchScoreSnapshot.appGroupId)?.string(forKey: NoopVisualStyle.ForgeColorProfile.storageKey))
    }

    var body: some Widget {
        NOOPWidget()
        NOOPRingsWidget()
        ForgeTodayWidget()
        NOOPEnergyWidget()
        NOOPDayWidgets().body
        NOOPLiveActivity()
        HeartRateWidget()
        StressWidget()
        CoachBriefWidget()
        NOOPGoalWidget()
        SyncLiveActivity()
        FastingLiveActivity()
        NOOPFitnessWidgets().body
        NOOPWeightWidgets().body
        NOOPLogWidget()
        // The Control Center controls exist from iOS 18 on; the app still runs on iOS 17.
        if #available(iOS 18.0, *) {
            NOOPControlWidgets().body
        }
    }
}
