import SwiftUI
import StrandDesign

// MARK: - WatchPhoneHeartRateView — the session the phone asked for
//
// The phone started a workout session on the watch (`HKHealthStore.startWatchApp`) because its Live page or a
// cardio workout recorded on the phone wants the wrist's heart rate. This page says so, shows the figure being
// sent, and lets the wearer stop it here. The phone ends it itself when its screen closes or its workout ends.
struct WatchPhoneHeartRateView: View {
    @Environment(WatchWorkoutSession.self) private var workout

    var body: some View {
        VStack(spacing: ForgeWatchPalette.Metrics.spacing) {
            Text("Heart rate for iPhone")
                .font(ForgeWatchPalette.Font.caption)
                .foregroundStyle(ForgeWatchPalette.secondaryText)
                .multilineTextAlignment(.center)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                WatchBeatingHeart(bpm: workout.bpm)
                    .font(ForgeWatchPalette.Font.unit)
                Text(workout.bpm.map(String.init) ?? "–")
                    .font(ForgeWatchPalette.Font.hero)
                    .foregroundStyle(ForgeWatchPalette.primaryText)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                Text("bpm")
                    .font(ForgeWatchPalette.Font.caption)
                    .foregroundStyle(ForgeWatchPalette.tertiaryText)
            }
            Text("Your iPhone shows it live. It stops when you close the page there.")
                .font(ForgeWatchPalette.Font.caption)
                .foregroundStyle(ForgeWatchPalette.tertiaryText)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.8)
            Button(role: .destructive) {
                WatchLink.shared.phoneStoppedHeartRate()
            } label: {
                Label("Stop", systemImage: "stop.fill")
                    .font(ForgeWatchPalette.Font.label)
                    .frame(maxWidth: .infinity)
            }
            .tint(ForgeWatchPalette.negative)
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 6)
    }
}
