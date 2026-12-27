#if os(iOS)
import SwiftUI
import StrandCore
import StrandDesign
import StrandTraining

// The guided session (ui-brief.md §6): full screen and dark, the current step huge (time left or distance), the target
// band as a gauge with the live strap pulse, the session profile underneath with the current step lit, and the next
// step previewed. The core's `GuidedPlayer` decides every step change and cue; this view only feeds it a one-second
// tick and the strap's heart rate, then shows, buzzes and (into headphones) speaks what it returns.
//
// Analysis migration required: no.

/// The running session on the iPhone: the shared `StudioGuidedRun` (StudioSessionLogic.swift, which Android's core runs
/// too) published for the view, plus the iPhone's own voice.
@MainActor
final class StudioGuidedModel: ObservableObject {
    @Published private(set) var run: StudioGuidedRun
    @Published var speaks = true
    private let speaker = WorkoutSpeaker()

    init(session: StudioSession, profile: AthleteProfile?) {
        run = StudioGuidedRun(session: session, profile: profile)
    }

    var player: GuidedPlayer { run.player }
    var lastCue: GuidedStep.Cue? { run.lastCue }
    var session: StudioSession { run.session }
    var bars: [StudioProfileBar] { run.bars }
    var currentBar: Int? { run.currentBar }

    func tick(heartRate: Int?) {
        var copy = run
        let events = copy.tick(heartRate: heartRate, sensors: SensorRecording.shared.live(at: Date().timeIntervalSince1970))
        run = copy
        say(events)
    }

    func next() {
        var copy = run
        let events = copy.next()
        run = copy
        say(events)
    }

    /// How the session ended, for the caller that records it.
    func finish(_ answers: StudioCompletionAnswers = StudioCompletionAnswers()) -> StudioGuidedFinish {
        handedOver = true
        return run.finish(answers)
    }

    /// The caller saves the session, so its sensor values are no longer this model's to drop.
    private var handedOver = false

    func begin() {
        TrainingSensorHub.shared.need(.guided)
        guard !handedOver else { return }
        var copy = run
        copy.recordSensors()
        run = copy
    }

    func leave() {
        TrainingSensorHub.shared.done(.guided)
        if !handedOver { run.dropSensors() }
    }

    func togglePause() {
        var copy = run
        copy.togglePause()
        run = copy
    }

    private func say(_ events: [GuidedPlayer.Event]) {
        if speaks, let text = run.spoken(events) { speaker.speak(text, locale: .current) }
    }
}

struct StudioGuidedSessionView: View {
    @StateObject private var model: StudioGuidedModel
    /// The live strap pulse, read by the caller from the one live source.
    let heartRate: () -> Int?
    /// What the screen after the session says, read once the session is over (nil without a plan).
    var recap: (GuidedPlayer) async -> StudioSessionRecap? = { _ in nil }
    var onFinish: (StudioGuidedFinish) -> Void = { _ in }
    var exerciseName: (String) -> String = { $0 }
    @State private var finishedRecap: StudioSessionRecap?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(session: StudioSession, profile: AthleteProfile?, heartRate: @escaping () -> Int?,
         recap: @escaping (GuidedPlayer) async -> StudioSessionRecap? = { _ in nil },
         onFinish: @escaping (StudioGuidedFinish) -> Void = { _ in },
         exerciseName: @escaping (String) -> String = { $0 }) {
        _model = StateObject(wrappedValue: StudioGuidedModel(session: session, profile: profile))
        self.heartRate = heartRate
        self.recap = recap
        self.onFinish = onFinish
        self.exerciseName = exerciseName
    }

    private var tint: Color { StudioKind.tint(model.session.family).color }

    var body: some View {
        content.onAppear { model.begin() }.onDisappear { model.leave() }
    }

    @ViewBuilder private var content: some View {
        let player = model.player
        if player.isFinished {
            StudioCompletionView(session: model.session, seconds: player.totalSeconds, recap: finishedRecap, tint: tint,
                                 onSave: { answers in
                                     onFinish(model.finish(answers))
                                     dismiss()
                                 },
                                 onNotNow: {
                                     onFinish(model.finish())
                                     dismiss()
                                 },
                                 exerciseName: exerciseName)
                .padding(24)
                .background(ForgeColor.guidedStage.ignoresSafeArea())
                .environment(\.colorScheme, .dark)
                .task { finishedRecap = await recap(player) }
                .onAppear { UIApplication.shared.isIdleTimerDisabled = false }
        } else {
            running(player)
        }
    }

    private func running(_ player: GuidedPlayer) -> some View {
        VStack(spacing: 0) {
            // The session's photo melts into the dark stage (design round 2026-12-11, "big photos, bold").
            StudioPhotoHeader(photo: StudioKind.photo(model.session.family),
                              eyebrow: String(localized: "Step \(min(player.current + 1, player.stepCount)) of \(player.stepCount)"),
                              title: StudioSessionText.title(model.session),
                              height: 190, fadesInto: ForgeColor.guidedStage)
                .overlay(alignment: .top) { header.padding(.horizontal, 12) }
            VStack(spacing: 20) {
                Spacer(minLength: 0)
                current(player)
                Spacer(minLength: 0)
                if !model.bars.isEmpty {
                    StudioStepProfile(bars: model.bars, tint: tint, highlight: model.currentBar)
                        .frame(height: 56)
                }
                controls(player)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .ignoresSafeArea(edges: .top)
        .background(ForgeColor.guidedStage.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .sensoryFeedback(trigger: model.player.current) { _, _ in
            switch model.player.step?.haptic {
            case .long: return .impact(weight: .heavy)
            case .double: return .impact(weight: .medium)
            case .triple: return .success
            case .tap: return .impact(weight: .light)
            default: return nil
            }
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            model.tick(heartRate: heartRate())
        }
        .persistentSystemOverlays(.hidden)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var header: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(.body, weight: .semibold))
                    .frame(width: 44, height: 44)
            }
            .background(.black.opacity(0.35), in: Circle())
            .accessibilityLabel(String(localized: "End"))
            Spacer()
            Button { model.speaks.toggle() } label: {
                Image(systemName: model.speaks ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .frame(width: 44, height: 44)
            }
            .background(.black.opacity(0.35), in: Circle())
            .accessibilityLabel(model.speaks ? String(localized: "Mute cues") : String(localized: "Speak cues"))
        }
        .foregroundStyle(.white)
        .padding(.top, 54)
    }

    @ViewBuilder private func current(_ player: GuidedPlayer) -> some View {
        if let step = player.step {
            VStack(spacing: 10) {
                Text(StudioGuidedText.title(step))
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16).padding(.vertical, 6)
                    .background(StudioTileBackground(tint: tint, radius: 18))
                Text(StudioGuidedText.big(player))
                    .font(.system(size: 88, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .foregroundStyle(.white)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(reduceMotion ? nil : .snappy, value: player.stepSeconds)
                    .padding(.horizontal, 24)
                    .frame(width: ringSize, height: ringSize)
                    // A timed step fills its ring as it runs (round-2 plan B.4.8), so the time left reads at a glance.
                    .background { ring(progress(player)).id(player.current) }
                if let line = StudioGuidedText.aim(step) {
                    Text(line)
                        .font(.system(.title3, design: .rounded, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
                if let tip = StudioStepText.tip(step.cueKey) {
                    Text(tip)
                        .font(.system(.subheadline))
                        .foregroundStyle(.white.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let pacing = StudioPacingLine.make(model.run.pacing) { paceNow(pacing) }
                pulse(step)
                if let next = player.next, next.startCue != .done {
                    Text(String(localized: "Next: \(StudioGuidedText.title(next))"))
                        .font(.system(.footnote))
                        .foregroundStyle(.white.opacity(0.6))
                        .padding(.top, 6)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private let ringSize: CGFloat = 248

    /// The share of a timed step that has run; nil for a step that ends by distance or by hand.
    private func progress(_ player: GuidedPlayer) -> Double? { StudioGuidedRun.progress(player) }

    @ViewBuilder private func ring(_ share: Double?) -> some View {
        if let share {
            ZStack {
                Circle().stroke(.white.opacity(0.12), lineWidth: 8)
                Circle().trim(from: 0, to: share)
                    .stroke(tint, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .linear(duration: 1), value: share)
            }
            .padding(4)
            .accessibilityHidden(true)
        }
    }

    /// What the power meter or foot pod says against the step's range.
    private func paceNow(_ line: StudioPacingLine) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: "\(line.value) · \(line.advice)")
                .font(.system(.title3, design: .rounded, weight: .bold)).monospacedDigit()
                .foregroundStyle(.white)
            if let standing = line.standing {
                Text(verbatim: standing).font(.system(.footnote)).foregroundStyle(.white.opacity(0.7))
            }
        }
        .multilineTextAlignment(.center)
    }

    /// The live pulse against the step's band (or the recovery's target), as a short gauge.
    @ViewBuilder private func pulse(_ step: GuidedStep) -> some View {
        let bpm = heartRate()
        let band = StudioGuidedRun.band(step)
        HStack(spacing: 10) {
            Image(systemName: "heart.fill").foregroundStyle(ForgeColor.food)
            Text(bpm.map { "\($0)" } ?? "–")
                .font(.system(.title2, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
            if let band {
                Gauge(value: Double(min(max(bpm ?? band.lowerBound, band.lowerBound - 20), band.upperBound + 20)),
                      in: Double(band.lowerBound - 20)...Double(band.upperBound + 20)) { EmptyView() }
                    .gaugeStyle(.accessoryLinear)
                    .tint(Gradient(colors: [.white.opacity(0.4), tint, .white.opacity(0.4)]))
                    .frame(maxWidth: 160)
            }
        }
        .padding(.top, 8)
    }

    private func controls(_ player: GuidedPlayer) -> some View {
        HStack(spacing: 16) {
            Button { model.togglePause() } label: {
                Label(player.paused ? String(localized: "Resume") : String(localized: "Pause"),
                      systemImage: player.paused ? "play.fill" : "pause.fill")
                    .frame(maxWidth: .infinity, minHeight: 56)
            }
            // Pause and resume are the session's own action, so they take Training's orange; skipping a step is
            // the exception and stays a quiet white outline on the dark stage.
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(ForgeColor.trainingAccent)
            .foregroundStyle(ForgeColor.onTrainingAccent)
            Button { model.next() } label: {
                Label(String(localized: "Skip"), systemImage: "forward.end.fill")
                    .frame(maxWidth: .infinity, minHeight: 56)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(.white)
        }
        .font(.system(.headline, design: .rounded, weight: .bold))
        .disabled(player.isFinished)
        .opacity(player.isFinished ? 0 : 1)
    }
}

#endif
