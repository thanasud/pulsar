#if os(iOS)
import Foundation
import WidgetKit

/// The app's half of the Control Center controls (Forge wave 2): installs the handlers the control intents call
/// (`StrapControlActions`) and keeps the live heart rate control's state in the App Group.
///
/// "Sync strap" runs exactly the Sync Strap shortcut's path (`AppModel.startStrapSyncFromShortcut`), which starts the
/// strap-sync Live Activity and parks the sync until the link is up. "Live heart rate" holds the realtime stream the
/// way a screen showing live heart rate does (`LiveHeartRateHold` over the ref-counted `startRealtimeHR` /
/// `stopRealtimeHR`), so switching the control off never takes away the Live screen's or a workout's hold.
@MainActor
enum ControlCenterBridge {
    private static var hold = LiveHeartRateHold()
    private static weak var model: AppModel?

    /// Called once at launch, before iOS may run a control's intent in a background-launched process.
    static func install(model: AppModel) {
        self.model = model
        // A hold lives in this process only: a new launch starts with the control off.
        ControlCenterState.setLiveHeartRateOn(false)
        reload()
        StrapControlActions.syncStrap = {
            _ = await AppModel.startStrapSyncFromShortcut()
        }
        StrapControlActions.setLiveHeartRate = { on in
            setLiveHeartRate(on)
        }
    }

    /// Takes or gives back the control's hold. The stream itself is armed by the strap link once it is up.
    static func setLiveHeartRate(_ on: Bool) {
        guard let model else { return }
        if on {
            let isWhoop = LiveConsoleReadout.activeIsWhoop(devices: model.deviceRegistry?.devices ?? [],
                                                           activeId: model.deviceRegistry?.activeDeviceId)
            if hold.take(isWhoop: isWhoop) { model.startRealtimeHR() }
        } else if hold.release() {
            model.stopRealtimeHR()
        }
        ControlCenterState.setLiveHeartRateOn(hold.isHeld)
        reload()
    }

    private static func reload() {
        if #available(iOS 18.0, *) {
            ControlCenter.shared.reloadControls(ofKind: ControlCenterState.liveHeartRateKind)
        }
    }
}
#endif
