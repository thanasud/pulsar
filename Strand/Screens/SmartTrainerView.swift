import StrandDesign
import SwiftUI
import WhoopProtocol

/// Holds a power on a smart trainer. NOOP writes to the machine only after Start, and Stop is always on the page while
/// it does. Leaving the page or the app ends the control; the hub sees to that, not this view.
///
/// Nobody has tried this with a trainer yet: "New, please test".
///
/// Analysis migration required: no.
struct SmartTrainerView: View {
    let sensor: TrainingSensorHub.Saved
    @ObservedObject private var hub = TrainingSensorHub.shared
    @State private var watts = 100
    @State private var refused: String?

    private var trainer: FTMSTrainerControl { hub.trainer }

    var body: some View {
        ScreenScaffold(title: "Smart trainer") {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionSpacing) {
                Text("New, please test. No one has tried this with a real trainer yet. Start low and stay ready to stop.")
                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                SensorRadioNote(radio: hub.radio)
                status
                if trainer.startBlocker == nil || trainer.isActive { power }
                if !trainer.log.isEmpty && !trainer.isActive {
                    ShareLink(item: trainer.logText) { Label("Share the log", systemImage: "square.and.arrow.up") }
                        .frame(minHeight: 44)
                }
            }
        }
        // Outside the scrolling part, so it is in reach wherever the page stands.
        .safeAreaInset(edge: .bottom) { actionBar }
        .onAppear { hub.openTrainer(sensor.id) }
        .onDisappear { hub.closeTrainer(sensor.id) }
        .onChange(of: trainer.phase) { phase in if phase == .ready { watts = trainer.powerRange?.clamp(watts) ?? watts } }
    }

    private var status: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: sensor.name).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                Text(verbatim: SensorWords.phase(trainer)).font(StrandFont.rounded(28, weight: .bold))
                    .foregroundStyle(StrandPalette.textPrimary).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
                ForEach([refused, trainer.startBlocker.flatMap(SensorWords.blocker), SensorWords.refusal(trainer), SensorWords.ended(trainer)]
                    .compactMap { $0 }, id: \.self) {
                    Text(verbatim: $0).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let now = hub.links[sensor.id].map({ SensorWords.last($0.diagnosis, units: .metric) }),
                   let power = now.first(where: { $0.value.hasSuffix(" W") }) {
                    Text("You: \(power.value)").font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// In steps of ten, or of what the trainer knows; each press is sent once: a slider would send a stream of loads to
    /// the machine.
    private var power: some View {
        let press = trainer.powerRange?.press ?? 10
        return NoopCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("Power to hold").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                HStack {
                    step("minus", -press, String(localized: "\(press) W less"))
                    Spacer()
                    Text(verbatim: "\(trainer.isActive ? trainer.targetWatts ?? watts : watts) W")
                        .font(StrandFont.rounded(40, weight: .bold)).monospacedDigit().foregroundStyle(StrandPalette.textPrimary)
                    Spacer()
                    step("plus", press, String(localized: "\(press) W more"))
                }
                if let r = trainer.powerRange {
                    Text("This trainer holds \(r.minimum) to \(r.maximum) W.").font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
            }
        }
    }

    private func step(_ symbol: String, _ by: Int, _ label: String) -> some View {
        Button {
            let from = trainer.isActive ? trainer.targetWatts ?? watts : watts
            watts = trainer.powerRange?.clamp(from + by) ?? max(0, from + by)
            if trainer.isActive { hub.setTrainer(watts: watts) }
        } label: {
            Image(systemName: symbol).font(StrandFont.rounded(22, weight: .bold)).frame(width: 56, height: 56)
                .background(Circle().fill(StrandPalette.surfaceInset)).contentShape(Circle())
        }
        .buttonStyle(.plain).foregroundStyle(StrandPalette.textPrimary)
        .accessibilityLabel(Text(verbatim: label))
    }

    @ViewBuilder private var actionBar: some View {
        if trainer.isActive || trainer.startBlocker == nil {
            HStack(spacing: 12) {
                if trainer.isActive {
                    if trainer.phase == .paused {
                        Button("Resume") { hub.resumeTrainer() }.buttonStyle(.bordered)
                    } else {
                        Button("Pause") { hub.pauseTrainer() }.buttonStyle(.bordered).disabled(trainer.phase != .holding)
                    }
                    Button { hub.stopTrainer() } label: { Text("Stop").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).tint(StrandPalette.statusCritical)
                } else {
                    Button { refused = hub.startTrainer(watts: watts).flatMap(SensorWords.blocker) } label: {
                        Text("Start at \(watts) W").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .controlSize(.large)
            .padding(16)
            .background(.regularMaterial)
        }
    }
}
