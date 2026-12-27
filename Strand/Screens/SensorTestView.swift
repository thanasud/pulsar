import StrandDesign
import SwiftUI
import WhoopProtocol

/// Test Centre: tries one sensor, says what NOOP reads from it and makes a log to share. It only listens.
///
/// The log holds what the sensor sent and the codes of failed steps, not its name or address.
///
/// Analysis migration required: no.
struct SensorTestView: View {
    @ObservedObject private var hub = TrainingSensorHub.shared
    @State private var device = SensorDiagnosis.Device.powerMeter
    @State private var chosen: TrainingSensorHub.Found?
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceSystemRaw = ""

    private var units: UnitSystem {
        UnitPrefs.resolveDistance(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric, override: distanceSystemRaw)
    }

    var body: some View {
        ScreenScaffold(title: "Test a sensor") {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionSpacing) {
                Text("New, please test. No one has tried these sensors with NOOP yet, so your result helps.")
                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                SensorRadioNote(radio: hub.radio)
                kind
                guide
                if let chosen { result(chosen) } else { search }
            }
        }
        .onAppear { hub.need(.test) }
        .onDisappear { hub.stopSearch(); hub.endTest(); hub.done(.test) }
    }

    private var kind: some View {
        SettingsSubGroup {
            Picker("What do you want to test?", selection: $device) {
                ForEach(SensorDiagnosis.Device.allCases, id: \.self) { Text(verbatim: SensorWords.name($0)).tag($0) }
            }
            .frame(minHeight: 44)
            .onChange(of: device) { picked in if let chosen { hub.test(chosen, as: picked) } }
        }
    }

    private var guide: some View {
        SettingsSubGroup(title: "How to test") {
            ForEach(Array(SensorWords.guide(device).enumerated()), id: \.offset) { i, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: "\(i + 1).").foregroundStyle(StrandPalette.textTertiary).monospacedDigit()
                    Text(verbatim: step).foregroundStyle(StrandPalette.textPrimary).fixedSize(horizontal: false, vertical: true)
                }
                .font(StrandFont.subhead)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var search: some View {
        SettingsSubGroup(title: "Choose the sensor") {
            ForEach(found) { f in
                Button {
                    hub.stopSearch(); chosen = f; hub.test(f, as: device)
                } label: { SensorRow(symbol: SensorWords.symbol(f.device), name: f.name, kind: SensorWords.name(f.device), state: nil, opens: true) }
                .buttonStyle(.plain)
            }
            SettingsSubAction(title: hub.searching ? "Stop searching" : "Search") {
                hub.searching ? hub.stopSearch() : hub.search()
            }
        }
    }

    /// The added ones too: a search does not list them.
    private var found: [TrainingSensorHub.Found] {
        hub.saved.map { .init(id: $0.id, name: $0.name, device: $0.device, rssi: 0) } + hub.found
    }

    @ViewBuilder private func result(_ f: TrainingSensorHub.Found) -> some View {
        if let link = hub.links[f.id] {
            let check = SensorCheck.make(link.diagnosis, units: units)
            NoopCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text(verbatim: check.result).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    if let detail = check.detail {
                        Text(verbatim: detail).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !check.facts.isEmpty { SensorFactGrid(facts: check.facts) }
                    ForEach(check.problems, id: \.self) {
                        Text(verbatim: $0).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ShareLink(item: check.report) { Label("Share the log", systemImage: "square.and.arrow.up") }
                        .buttonStyle(.borderedProminent)
                    Text("It holds what the sensor sent, not its name and nothing about you.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Test another sensor") { hub.endTest(); chosen = nil }.frame(minHeight: 44)
                }
            }
        }
    }
}
