import WatchKit
import HealthKit

/// App-level hooks: crash recovery of a running workout and "start on the watch" from the phone.
/// Owned by the training area; the session itself is `WatchWorkoutSession.shared`.
final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    /// watchOS relaunched the app while a workout was running (a crash, or the system ended the process):
    /// take the HKWorkoutSession back. A strength session logged on the watch restores its own draft from
    /// disk when its model is first used; touching it here makes that happen at launch.
    func handleActiveWorkoutRecovery() {
        _ = WatchStrengthSessionModel.shared
        WatchWorkoutSession.shared.recoverActiveWorkout()
    }

    /// A strength session that came back without its recording (a flat battery, a restart) gets one again.
    func applicationDidBecomeActive() {
        WatchStrengthSessionModel.shared.continueRecording()
    }

    /// The phone started a workout on the watch (`HKHealthStore.startWatchApp(with:)`).
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        DispatchQueue.main.async {
            WatchWorkoutSession.shared.startFromPhone(workoutConfiguration)
            WatchTrainingLauncher.shared.wantsTrainingPage = true
        }
    }
}
