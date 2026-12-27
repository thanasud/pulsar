import SwiftUI
import StrandDesign
import StrandTraining
import StrandWatchLink

// MARK: - The guided Studio session's screens
//
// The live cover of a guided session is the cardio session's own deck with the guide in the middle: the controls on
// the left (End, Pause, Lock), the guide, then the cardio numbers, then Now Playing. The guide shows what the phone's
// guided screen shows, sized for the wrist: the step, a big countdown, the target in plain words, the live pulse
// against the step's band and what comes next, with Pause, Skip and the voice switch underneath.
//
// Analysis migration required: no.

/// The running guided session: the cardio deck with the guide as its main page.
struct WatchGuidedLiveView: View {
    @Environment(WatchWorkoutSession.self) private var workout
    @State private var page = 1

    var body: some View {
        switch workout.phase {
        case .denied, .unavailable:
            WatchHealthAccessView()
        case .requesting, .idle:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .watchCanvas()
        default:
            TabView(selection: $page) {
                WatchCardioControlsPage(onAction: { page = 1 }).tag(0)
                WatchGuidedSessionView().tag(1)
                WatchCardioViewsPage().tag(2)
                if workout.options.showsMedia { WatchNowPlayingPage().tag(3) }
            }
            .tabViewStyle(.page)
            .toolbar(.hidden, for: .navigationBar)
            .watchCanvas()
        }
    }
}

/// The guide: step, countdown, target, pulse against the band, next step, and the controls.
struct WatchGuidedSessionView: View {
    @Environment(WatchWorkoutSession.self) private var workout
    @State private var speaks = WatchVoiceCoach.shared.isEnabled

    private var model: WatchGuidedSessionModel { .shared }

    var body: some View {
        let player = model.player
        Group {
            if player.isFinished {
                finished(player)
            } else if let step = player.step {
                current(step, player: player)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scenePadding(.horizontal)
        .watchCanvas()
    }

    private func current(_ step: GuidedStep, player: GuidedPlayer) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                Text(WatchGuidedText.title(step))
                    .foregroundStyle(ForgeWatchPalette.training)
                if workout.phase == .paused {
                    Text("Paused")
                        .foregroundStyle(ForgeWatchPalette.caution)
                }
                Spacer(minLength: 0)
                // The step counter, two numbers the same in every language.
                Text(verbatim: [min(player.current + 1, stepCount(player)), stepCount(player)]
                    .map(String.init).joined(separator: "/"))
                    .foregroundStyle(ForgeWatchPalette.tertiaryText)
                    .monospacedDigit()
            }
            .font(ForgeWatchPalette.Font.label)
            Text(WatchGuidedText.big(player))
                .font(ForgeWatchPalette.Font.hero)
                .foregroundStyle(ForgeWatchPalette.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy, value: player.stepSeconds)
                .frame(maxWidth: .infinity, alignment: .leading)
            // The pace line below says what to hold; while one is measured this line says how the plan stands.
            if let aim = WatchGuidedText.standing(model.pacing) ?? WatchGuidedText.aim(step) {
                Text(aim)
                    .font(ForgeWatchPalette.Font.label)
                    .foregroundStyle(ForgeWatchPalette.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let pace = WatchGuidedText.paceLine(step) {
                paceRow(pace)
            }
            pulse(step)
            if let next = player.next, next.startCue != .done {
                Text(String(localized: "Next: \(WatchGuidedText.title(next))"))
                    .font(ForgeWatchPalette.Font.caption)
                    .foregroundStyle(ForgeWatchPalette.tertiaryText)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .watchDimmable(hides: true)
            }
            Spacer(minLength: 2)
            controls
        }
        .accessibilityElement(children: .contain)
    }

    /// The pace now, coloured by where it sits in the step's range, then the range.
    private func paceRow(_ target: String) -> some View {
        let now = WatchGuidedText.paceNow(model.pacing)
        let color: Color = {
            switch model.pacing?.position {
            case .above: return ForgeWatchPalette.caution
            case .inside: return ForgeWatchPalette.positive
            default: return ForgeWatchPalette.secondaryText
            }
        }()
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            if let now {
                Text(now).font(ForgeWatchPalette.Font.label).foregroundStyle(color)
            }
            Text(target).font(ForgeWatchPalette.Font.caption).foregroundStyle(ForgeWatchPalette.tertiaryText)
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .watchDimmable(hides: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(now.map { Text("Pace now \($0), aim for \(target)") } ?? Text(target))
    }

    /// The live pulse, coloured by where it sits against the step's band, and the band itself.
    private func pulse(_ step: GuidedStep) -> some View {
        let bpm = workout.bpm
        let band = WatchGuidedText.pulseBand(step)
        let color: Color = {
            guard let bpm, let band else { return ForgeWatchPalette.primaryText }
            if bpm > band.upperBound { return ForgeWatchPalette.caution }
            if bpm < band.lowerBound { return ForgeWatchPalette.secondaryText }
            return ForgeWatchPalette.positive
        }()
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(bpm.map(String.init) ?? "–")
                .font(ForgeWatchPalette.Font.value)
                .foregroundStyle(color)
            WatchBeatingHeart(bpm: bpm)
                .font(ForgeWatchPalette.Font.unit)
            Spacer(minLength: 0)
            if let band {
                HStack(spacing: 2) {
                    Text(verbatim: "\(band.lowerBound)–\(band.upperBound)")
                    Text("bpm")
                }
                .font(ForgeWatchPalette.Font.caption)
                .foregroundStyle(ForgeWatchPalette.secondaryText)
                .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var controls: some View {
        HStack(spacing: 6) {
            Button { model.togglePause() } label: {
                Image(systemName: workout.phase == .paused ? "play.fill" : "pause.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.watchAction(ForgeWatchPalette.caution, filled: false))
            .accessibilityLabel(workout.phase == .paused ? Text("Resume") : Text("Pause"))
            Button { model.skip() } label: {
                Image(systemName: "forward.end.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.watchAction(ForgeWatchPalette.training))
            .accessibilityLabel(Text("Skip"))
            Button {
                speaks.toggle()
                WatchVoiceCoach.shared.isEnabled = speaks
            } label: {
                Image(systemName: speaks ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.watchAction(ForgeWatchPalette.secondaryText, filled: false))
            .accessibilityLabel(speaks ? Text("Mute cues") : Text("Speak cues"))
        }
        .disabled(workout.phase != .active && workout.phase != .paused)
        .watchDimmable(hides: true)
    }

    private func finished(_ player: GuidedPlayer) -> some View {
        VStack(spacing: ForgeWatchPalette.Metrics.spacing) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 34))
                .foregroundStyle(ForgeWatchPalette.training)
            Text("Done")
                .font(ForgeWatchPalette.Font.title)
                .foregroundStyle(ForgeWatchPalette.primaryText)
            Text(WatchTrainFormat.clock(TimeInterval(player.totalSeconds)))
                .font(ForgeWatchPalette.Font.value)
                .foregroundStyle(ForgeWatchPalette.secondaryText)
            Button {
                model.finish()
            } label: {
                Text("End and save")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.watchAction(ForgeWatchPalette.training))
            .disabled(workout.phase == .ending)
        }
    }

    /// Steps the wearer moves through; the closing "done" marker is not one.
    private func stepCount(_ player: GuidedPlayer) -> Int {
        max(1, player.steps.count - 1)
    }
}

/// A Studio session's steps before it starts, with Start at the top.
struct WatchGuidedStepsView: View {
    @Environment(WatchLink.self) private var link
    let session: StudioSession

    var body: some View {
        let steps = GuidedScript.make(session: session, profile: link.trainingPack?.athleteProfile)
            .filter { $0.startCue != .done }
        List {
            Button {
                WatchTrainingLauncher.shared.startGuided(session)
            } label: {
                Label("Start", systemImage: "play.fill")
                    .font(ForgeWatchPalette.Font.label)
                    .frame(maxWidth: .infinity)
            }
            .listRowBackground(ForgeWatchPalette.training.opacity(0.25))
            .foregroundStyle(ForgeWatchPalette.training)
            ForEach(steps, id: \.index) { step in
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(WatchGuidedText.title(step))
                            .foregroundStyle(ForgeWatchPalette.primaryText)
                        Spacer(minLength: 4)
                        Text(WatchGuidedText.length(step.length))
                            .foregroundStyle(ForgeWatchPalette.secondaryText)
                            .monospacedDigit()
                    }
                    .font(ForgeWatchPalette.Font.label)
                    if let aim = WatchGuidedText.aim(step) {
                        Text(aim)
                            .font(ForgeWatchPalette.Font.caption)
                            .foregroundStyle(ForgeWatchPalette.secondaryText)
                    }
                }
            }
        }
        .navigationTitle(WatchGuidedText.title(session))
        .watchCanvas()
    }
}
