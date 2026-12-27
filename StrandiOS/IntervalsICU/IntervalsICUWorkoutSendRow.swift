#if os(iOS)
import SwiftUI
import StrandDesign
import StrandCore
import WhoopStore

/// "Send to intervals.icu" on a workout's page, shown while an account is connected and workout upload is on. It
/// says when the workout already went, why it cannot go, or sends it now whatever the upload mode
/// (`IntervalsICUSync.uploadWorkout`).
///
/// Analysis migration required: no.
struct IntervalsICUWorkoutSendRow: View {
    let row: WorkoutRow
    @EnvironmentObject private var repo: Repository
    @State private var state: IntervalsICUSync.WorkoutUploadState?
    @State private var sending = false
    @State private var problem: String?

    private var workoutID: String { IntervalsICUWorkoutExport.stableID(for: row) }

    var body: some View {
        Group {
            if let state, Self.shows(state) {
                content(state)
            }
        }
        .taskEvenWhileEmpty(id: workoutID) { await load() }
    }

    /// Nothing to say for a workout the core cannot find or while upload is off.
    private static func shows(_ state: IntervalsICUSync.WorkoutUploadState) -> Bool {
        switch state {
        case .unavailable(.notFound), .unavailable(.disabled): return false
        default: return true
        }
    }

    @ViewBuilder
    private func content(_ state: IntervalsICUSync.WorkoutUploadState) -> some View {
        switch state {
        case .notSent:
            Button { Task { await send() } } label: {
                label(title: String(localized: "Send to intervals.icu"),
                      line: sending ? String(localized: "Sending…") : problem,
                      warns: problem != nil && !sending, opens: true)
            }
            .buttonStyle(.plain)
            .disabled(sending)
        case .sent(let at, _):
            let when = Date(timeIntervalSince1970: TimeInterval(at)).formatted(date: .abbreviated, time: .shortened)
            label(title: String(localized: "Sent to intervals.icu"),
                  line: String(localized: "Sent on \(when)"), warns: false, opens: false)
        case .unavailable(let refusal):
            label(title: String(localized: "Send to intervals.icu"),
                  line: IntervalsICUText.refusal(refusal), warns: false, opens: false)
        }
    }

    /// The same calm row as the workout page's export button: a symbol on a neutral circle, a title and a line.
    private func label(title: String, line: String?, warns: Bool, opens: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.up.forward.app")
                .font(StrandFont.body.weight(.semibold))
                .foregroundStyle(StrandPalette.textSecondary)
                .frame(width: 32, height: 32)
                .background(Circle().fill(StrandPalette.surfaceInset))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).font(StrandFont.body.weight(.semibold)).foregroundStyle(StrandPalette.textPrimary)
                if let line {
                    Text(verbatim: line).font(StrandFont.footnote)
                        .foregroundStyle(warns ? StrandPalette.statusWarningForeground : StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if opens {
                Image(systemName: "chevron.right").font(StrandFont.footnote.weight(.semibold))
                    .foregroundStyle(StrandPalette.textTertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: NoopMetrics.cardRadius, style: .continuous)
            .fill(StrandPalette.surfaceRaised))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        let settings = IntervalsICUSettings.load()
        guard settings.isEnabled(.upload), IntervalsICUApp.isConnected,
              let sync = await IntervalsICUApp.makeSync(repo: repo, settings: settings) else {
            state = nil
            return
        }
        state = await sync.workoutUploadState(id: workoutID)
        // An upload of this workout already on its way (the automatic one after saving it): "Sending…" until it
        // lands, then what it left.
        if await IntervalsICUUploadFlight.shared.isInFlight(workoutID) {
            sending = true
            await IntervalsICUUploadFlight.shared.waitUntilLanded(workoutID)
            sending = false
            state = await sync.workoutUploadState(id: workoutID)
        }
    }

    private func send() async {
        guard !sending, let sync = await IntervalsICUApp.makeSync(repo: repo) else { return }
        sending = true
        problem = nil
        defer { sending = false }
        do {
            switch try await sync.uploadWorkout(id: workoutID) {
            case .sent, .alreadySent:
                state = await sync.workoutUploadState(id: workoutID)
            case .refused(let refusal):
                problem = IntervalsICUText.refusal(refusal)
            }
        } catch {
            problem = IntervalsICUText.error(error)
        }
        IntervalsICUStatus.saveChanges(await sync.statusChanges)
    }
}
#endif
