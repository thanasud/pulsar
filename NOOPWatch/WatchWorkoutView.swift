import SwiftUI
import StrandDesign

// MARK: - WatchWorkoutView — the companion of the phone's strength logger
//
// While the iPhone runs its own native strength session, the phone stays the set-log authority and the
// watch records the physiology beside it: a real HKWorkoutSession (`WatchWorkoutSession`) for the
// higher-fidelity in-workout heart rate and the wrist's own active energy, with "set done", pause and end
// sent to the phone. The session's id is stamped on the saved HealthKit workout so the phone attaches it
// to the logger's canonical session.
//
// A workout run on the watch alone (cardio, or strength logged on the wrist) lives in Train/; this screen
// is only the companion. The recording runs under `WatchWorkoutSession.shared`, so it survives this page
// being rebuilt by the page deck.
struct WatchWorkoutView: View {
    @Environment(WatchLink.self) private var companion
    @Environment(WatchWorkoutSession.self) private var workout
    @State private var confirmingFinish = false

    var body: some View {
        // One screen, no scrolling: a GeometryReader hands the recording layout the real space it has, so
        // the controls never fall below the fold on any watch size.
        GeometryReader { geo in
            Group {
                switch workout.phase {
                case .unavailable, .denied:
                    grantAccess
                case .idle:
                    idle
                case .requesting:
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .active, .paused, .ending:
                    recording(in: geo.size)
                case .saved:
                    saved
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .padding(.horizontal, 4)
        }
        .watchCanvas()
        .onAppear { workout.follow(companion.strengthWorkout, mayStart: true) }
        .onChange(of: companion.strengthWorkout) { _, state in workout.follow(state, mayStart: true) }
        // The recap of one session gives way to the phone's next one.
        .onChange(of: workout.phase) { _, phase in
            if phase == .saved { workout.follow(companion.strengthWorkout, mayStart: true) }
        }
        .alert("End workout", isPresented: $confirmingFinish) {
            Button("End", role: .destructive) {
                if companion.strengthWorkout?.isRunning == true {
                    companion.send(.finish)
                } else {
                    workout.end()
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Pre-flight states

    private var grantAccess: some View {
        VStack(spacing: ForgeWatchPalette.Metrics.spacing) {
            Image(systemName: "heart.text.square")
                .font(.title2)
                .foregroundStyle(ForgeWatchPalette.tertiaryText)
            Text("Grant Health access")
                .font(ForgeWatchPalette.Font.label)
                .foregroundStyle(ForgeWatchPalette.primaryText)
            Text("Live heart rate and energy, recorded on your wrist. Stays on device.")
                .font(ForgeWatchPalette.Font.caption)
                .foregroundStyle(ForgeWatchPalette.secondaryText)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.8)
            Button("Allow access") { workout.requestAuthorization() }
                .font(ForgeWatchPalette.Font.label)
                .tint(ForgeWatchPalette.effort)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 8)
    }

    /// The phone's session has not started the recording yet.
    private var idle: some View {
        VStack(spacing: 12) {
            Image(systemName: "figure.strengthtraining.functional")
                .font(.largeTitle)
                .foregroundStyle(ForgeWatchPalette.effort)
            Text("Functional strength")
                .font(ForgeWatchPalette.Font.label)
                .foregroundStyle(ForgeWatchPalette.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                workout.start(strengthSessionId: companion.strengthWorkout?.sessionId)
            } label: {
                Label("Start", systemImage: "play.fill")
                    .font(ForgeWatchPalette.Font.label)
                    .frame(maxWidth: .infinity)
            }
            .tint(ForgeWatchPalette.effort)
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Recording

    /// Fixed heights for the header, the stats row and the control row; the heart-rate hero takes what
    /// is left, so End is always on screen.
    private func recording(in size: CGSize) -> some View {
        let spacing: CGFloat = 6
        let headerH: CGFloat = 22
        let statsH: CGFloat = 50
        let controlsH: CGFloat = 40
        let reserved = headerH + statsH + controlsH + spacing * 4
        let heroH = max(56, size.height - reserved)

        return VStack(spacing: spacing) {
            header.frame(height: headerH)
            heroHeartRate.frame(maxHeight: heroH)
            statsRow.frame(height: statsH).watchDimmable(hides: true)
            controls.frame(height: controlsH).watchDimmable(hides: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        HStack {
            Circle()
                .fill(workout.phase == .paused ? ForgeWatchPalette.caution : ForgeWatchPalette.negative)
                .frame(width: 7, height: 7)
            (workout.phase == .paused ? Text("PAUSED") : Text("RECORDING"))
                .font(ForgeWatchPalette.Font.caption)
                .foregroundStyle(workout.phase == .paused ? ForgeWatchPalette.caution : ForgeWatchPalette.heart)
            Spacer()
            // A warm-up or a drop segment has no set number; the exercise alone still says what is next.
            if let state = companion.strengthWorkout, state.isRunning, let exercise = state.exerciseTitle {
                Text(verbatim: state.setNumber.map { "\(exercise) · \($0)" } ?? exercise)
                    .font(ForgeWatchPalette.Font.caption)
                    .foregroundStyle(ForgeWatchPalette.secondaryText)
                    .lineLimit(1)
            }
            elapsed
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var elapsed: some View {
        if workout.phase == .paused {
            Text(WatchTrainFormat.clock(workout.liveElapsed()))
                .font(ForgeWatchPalette.Font.label)
                .monospacedDigit()
                .foregroundStyle(ForgeWatchPalette.primaryText)
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(WatchTrainFormat.clock(workout.liveElapsed()))
                    .font(ForgeWatchPalette.Font.label)
                    .monospacedDigit()
                    .foregroundStyle(ForgeWatchPalette.primaryText)
            }
        }
    }

    /// The live wrist heart rate; a dash until the first in-session sample lands.
    private var heroHeartRate: some View {
        VStack(spacing: 1) {
            (companion.companionNotice.map { Text(verbatim: $0) } ?? Text("HEART RATE"))
                .font(ForgeWatchPalette.Font.caption)
                .foregroundStyle(companion.companionNotice == nil ? ForgeWatchPalette.secondaryText
                                 : ForgeWatchPalette.caution)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                WatchBeatingHeart(bpm: workout.bpm)
                    .font(ForgeWatchPalette.Font.unit)
                Text(workout.bpm.map(String.init) ?? "–")
                    .font(ForgeWatchPalette.Font.hero)
                    .foregroundStyle(ForgeWatchPalette.primaryText)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
            }
            HStack(spacing: 4) {
                Text("bpm")
                if let zone = companion.strengthWorkout?.heartRateZone {
                    Text(verbatim: "·")
                    Text("Zone \(zone)")
                        .foregroundStyle(ForgeWatchPalette.zone(zone))
                }
                if let restEndsAtTs = companion.strengthWorkout?.restEndsAtTs {
                    Text(verbatim: "·")
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let remaining = max(0, TimeInterval(restEndsAtTs) - context.date.timeIntervalSince1970)
                        Text("Rest \(WatchTrainFormat.clock(remaining))")
                    }
                }
            }
            .font(ForgeWatchPalette.Font.caption)
            .foregroundStyle(ForgeWatchPalette.tertiaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ForgeWatchPalette.tile, in: RoundedRectangle(cornerRadius: ForgeWatchPalette.Metrics.tileCorner))
    }

    /// The wrist's own active energy and average heart rate, never a fabricated number.
    private var statsRow: some View {
        HStack(spacing: 6) {
            stat(String(localized: "ENERGY"), workout.activeKcal.map { "\($0)" } ?? "–",
                 unit: String(localized: "kcal"), tint: ForgeWatchPalette.effort)
            stat(String(localized: "AVG HR"), workout.avgBpm.map(String.init) ?? "–",
                 unit: String(localized: "bpm"), tint: ForgeWatchPalette.heart)
        }
    }

    private func stat(_ title: String, _ value: String, unit: String, tint: Color) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(ForgeWatchPalette.Font.caption)
                .foregroundStyle(ForgeWatchPalette.tertiaryText)
            Text(value)
                .font(ForgeWatchPalette.Font.value)
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(unit)
                .font(ForgeWatchPalette.Font.caption)
                .foregroundStyle(ForgeWatchPalette.tertiaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ForgeWatchPalette.tile, in: RoundedRectangle(cornerRadius: ForgeWatchPalette.Metrics.tileCorner))
    }

    /// Set done (to the phone), pause/resume and End, side by side so all are always on screen.
    private var controls: some View {
        HStack(spacing: 8) {
            if companion.strengthWorkout?.isRunning == true {
                Button {
                    companion.send(.completeSet)
                } label: {
                    Label("Done", systemImage: "checkmark")
                        .labelStyle(.iconOnly)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .tint(ForgeWatchPalette.training)
                .buttonStyle(.borderedProminent)
                .watchPrimaryHandGesture()
            }
            if workout.phase == .paused {
                Button {
                    workout.resume()
                    companion.send(.resume)
                } label: {
                    Label("Resume", systemImage: "play.fill")
                        .labelStyle(.iconOnly)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .tint(ForgeWatchPalette.effort)
                .buttonStyle(.borderedProminent)
            } else {
                Button {
                    workout.pause()
                    companion.send(.pause)
                } label: {
                    Label("Pause", systemImage: "pause.fill")
                        .labelStyle(.iconOnly)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .tint(ForgeWatchPalette.tileRaised)
                .buttonStyle(.bordered)
            }
            Button(role: .destructive) {
                confirmingFinish = true
            } label: {
                Label("End", systemImage: "stop.fill")
                    .labelStyle(.iconOnly)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .accessibilityLabel(Text("End workout"))
            .tint(ForgeWatchPalette.negative)
            .buttonStyle(.borderedProminent)
            .disabled(workout.phase == .ending)
        }
    }

    // MARK: Saved

    private var saved: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title)
                .foregroundStyle(ForgeWatchPalette.positive)
            Text("Workout saved")
                .font(ForgeWatchPalette.Font.value)
                .foregroundStyle(ForgeWatchPalette.primaryText)
            Text(workout.activeKcal.map { String(localized: "\(WatchTrainFormat.clock(workout.elapsed)) · \($0) kcal") }
                 ?? WatchTrainFormat.clock(workout.elapsed))
                .font(ForgeWatchPalette.Font.caption)
                .foregroundStyle(ForgeWatchPalette.secondaryText)
            Button("Done") { workout.reset() }
                .font(ForgeWatchPalette.Font.label)
                .tint(ForgeWatchPalette.effort)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// m:ss, or h:mm:ss past the hour; `WatchTrainFormat.clock` is the one rule.
    static func clock(_ seconds: TimeInterval) -> String { WatchTrainFormat.clock(seconds) }
}
