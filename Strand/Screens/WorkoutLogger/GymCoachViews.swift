import SwiftUI
import StrandCore
import StrandDesign
import StrandTraining
import WhoopProtocol

// MARK: - Coaching in the gym (W2-1): the ready cue and the lighter-day card
//
// The rules are the core's (`GymCoach`); the words are shared with Android (`GymCoachText`). These views only show
// them, with the existing logger cards' parts, and say each time that it is a rule of thumb.

/// The ready cue of the running rest, read once a second from the live heart rate while the logger is open.
///
/// Live readings are kept for the whole sitting so the set's peak is known; the session's low level also reads the
/// stored heart rate of the session (`StrengthLiveEffort.trace`), so reopening the logger does not start it again.
/// Without live heart rate, with the gym coach switched off, or outside a rest, the cue is `.none` and the rest timer
/// shows only its time. No sound and no notification of its own.
@MainActor
final class GymRestReadiness: ObservableObject {
    @Published private(set) var cue: GymCoach.RestCue = .none
    private var samples: [GymCoach.HeartSample] = []
    private var floor: Int?
    private var floorAt = 0
    private var task: Task<Void, Never>?
    /// About three hours of readings at one a second; older ones no longer decide a peak or a level.
    static let keptSamples = 10_800
    /// The session's level is read again this often.
    static let floorSeconds = 15

    func start(bpm: @escaping @MainActor () -> Int?, timer: @escaping @MainActor () -> WorkoutTimerState?,
               stored: @escaping @MainActor () -> [HRSample], allowed: @escaping @MainActor () -> Bool) {
        task?.cancel()
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick(bpm: bpm(), timer: timer(), stored: stored, allowed: allowed())
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        cue = .none
    }

    private func tick(bpm: Int?, timer: WorkoutTimerState?, stored: () -> [HRSample], allowed: Bool) {
        let now = Int(Date().timeIntervalSince1970)
        if let bpm, bpm > 0, samples.last?.ts != now {
            samples.append(.init(ts: now, bpm: bpm))
            if samples.count > Self.keptSamples { samples.removeFirst(samples.count - Self.keptSamples) }
        }
        guard allowed, let timer, timer.kind != .timedSet, timer.pausedRemainingSeconds == nil else {
            if cue != .none { cue = .none }
            return
        }
        if floor == nil || now - floorAt >= Self.floorSeconds {
            floor = GymCoach.sessionFloor(stored().map(\.bpm) + samples.map(\.bpm))
            floorAt = now
        }
        let next = GymCoach.restCue(samples: samples, restStartedAt: timer.startedAtTs, now: now, floor: floor)
        if next != cue { cue = next }
    }
}

/// The rest dock's caption: "Ready" once the heart rate is back most of the way, otherwise the timer's own word.
struct GymRestCaption: View {
    @ObservedObject var readiness: GymRestReadiness
    let fallback: LocalizedStringKey

    var body: some View {
        if readiness.cue.state == .ready {
            Label(GymCoachText.ready, systemImage: "checkmark")
                .labelStyle(.titleAndIcon)
                .font(StrandFont.caption.weight(.semibold))
                .foregroundStyle(StrandPalette.accent)
                .accessibilityLabel(Text(GymCoachText.ready))
        } else {
            Text(fallback).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
        }
    }
}

/// The rest page's line under the heart rate: settling or ready, and that it is a rule of thumb. Nothing without a cue.
struct GymRestReadyLine: View {
    @ObservedObject var readiness: GymRestReadiness

    var body: some View {
        if let line = GymCoachText.restLine(readiness.cue) {
            VStack(alignment: .leading, spacing: 2) {
                if readiness.cue.state == .ready {
                    Label(GymCoachText.ready, systemImage: "checkmark")
                        .font(StrandFont.subhead.weight(.semibold))
                        .foregroundStyle(StrandPalette.accent)
                }
                Text(line).font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(GymCoachText.restBasis).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
}

/// The lighter-day card at the start of a session: the reason in one sentence, what taking it does, and that it is a
/// rule of thumb. One tap takes it, the cross leaves the session as planned.
struct GymLighterDayCard: View {
    let day: GymCoach.LighterDay
    /// Taken in the way the wearer chose; fewer sets come first, as the suggestion.
    let onTake: (StrengthAdjustments.DayChoice) -> Void
    let onDismiss: () -> Void

    var body: some View {
        NoopCard(tint: StrandPalette.accent) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(StrandPalette.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(GymCoachText.lighterTitle).font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        Text(GymCoachText.lighterReason(day, chargeName: DomainTheme.charge.productName) + " "
                             + GymCoachText.lighterProposal(day))
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(GymCoachText.lighterBasis)
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button { onDismiss() } label: {
                        Image(systemName: "xmark").foregroundStyle(StrandPalette.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel(Text("Dismiss"))
                }
                NoopButton("Fewer sets", kind: .primary, fullWidth: true) { onTake(.fewerSets) }
                HStack(spacing: 8) {
                    NoopButton("Lighter weights", kind: .secondary, fullWidth: true) { onTake(.lighterWeight) }
                    NoopButton("Both", kind: .secondary, fullWidth: true) { onTake(.both) }
                }
            }
        }
    }
}
