import CoreBluetooth
import StrandDesign
import SwiftUI
import WhoopProtocol

/// The sensors beside the strap: add, watch, remove. While this page is open the added ones are connected, so a value
/// that moves here is a value a workout will keep.
///
/// Analysis migration required: no.
struct TrainingSensorsView: View {
    @ObservedObject private var hub = TrainingSensorHub.shared
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceSystemRaw = ""

    private var units: UnitSystem {
        UnitPrefs.resolveDistance(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric, override: distanceSystemRaw)
    }

    var body: some View {
        ScreenScaffold(title: "Training sensors") {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionSpacing) {
                Text("What they measure is saved with every workout you start in NOOP.")
                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                SensorRadioNote(radio: hub.radio)
                if !hub.saved.isEmpty { mine }
                add
                #if os(iOS)
                HealthMeasuresSetting()
                #endif
                SettingsSubGroup {
                    SettingsSubLink(title: "Test a sensor", hint: Text("A short test and a log you can share")) { SensorTestView() }
                }
            }
        }
        .onAppear { hub.need(.page) }
        .onDisappear { hub.stopSearch(); hub.done(.page) }
    }

    private var mine: some View {
        SettingsSubGroup(title: "Your sensors") {
            ForEach(hub.saved) { s in
                HStack(spacing: 12) {
                    if s.device == .trainer {
                        NavigationLink { SmartTrainerView(sensor: s) } label: { row(s, opens: true) }.buttonStyle(.plain)
                    } else {
                        row(s, opens: false)
                    }
                    Menu {
                        Button("Remove", role: .destructive) { hub.remove(s.id) }
                    } label: {
                        Image(systemName: "ellipsis").foregroundStyle(StrandPalette.textSecondary)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(Text("More about \(s.name)"))
                }
            }
        }
    }

    private func row(_ s: TrainingSensorHub.Saved, opens: Bool) -> some View {
        let link = hub.links[s.id]
        let check = link.map { SensorCheck.make($0.diagnosis, units: units) }
        let state = link?.connected == true ? check?.now ?? String(localized: "Connected") : String(localized: "Waiting for the sensor")
        return SensorRow(symbol: SensorWords.symbol(s.device), name: s.name, kind: SensorWords.name(s.device), state: state, opens: opens)
    }

    private var add: some View {
        SettingsSubGroup(title: "Add a sensor", note: Text("Wake it up first: turn the pedals, walk a few steps or start the machine.")) {
            // A heart rate strap is paired under Devices, where its heart rate reaches every score.
            ForEach(hub.found.filter { $0.device != .heartRate }) { f in
                HStack(spacing: 12) {
                    SensorRow(symbol: SensorWords.symbol(f.device), name: f.name, kind: SensorWords.name(f.device), state: nil, opens: false)
                    Button("Add") { hub.add(f) }.buttonStyle(.bordered).accessibilityLabel(Text("Add \(f.name)"))
                }
            }
            Button { hub.searching ? hub.stopSearch() : hub.search() } label: {
                HStack(spacing: 10) {
                    if hub.searching { ProgressView().controlSize(.small) }
                    Text(hub.searching ? String(localized: "Stop searching") : String(localized: "Search"))
                        .foregroundStyle(StrandPalette.accent)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// One sensor in a list: what it is and what it says now.
struct SensorRow: View {
    let symbol: String
    let name: String
    let kind: String
    let state: String?
    let opens: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(StrandPalette.textSecondary).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name).font(StrandFont.body.weight(.semibold)).foregroundStyle(StrandPalette.textPrimary)
                Text(verbatim: [kind == name ? nil : kind, state].compactMap { $0 }.joined(separator: " · "))
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if opens {
                Image(systemName: "chevron.right").font(StrandFont.footnote.weight(.semibold))
                    .foregroundStyle(StrandPalette.textTertiary).accessibilityHidden(true)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Why nothing can be found, when that is Bluetooth itself.
struct SensorRadioNote: View {
    let radio: CBManagerState?

    var body: some View {
        if let text {
            Label { Text(verbatim: text) } icon: { Image(systemName: "exclamationmark.triangle") }
                .font(StrandFont.subhead).foregroundStyle(StrandPalette.statusWarningForeground)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var text: String? {
        switch radio {
        case .poweredOff?: return String(localized: "Bluetooth is off. Turn it on to use sensors.")
        case .unauthorized?: return String(localized: "NOOP may not use Bluetooth. Allow it in the system settings.")
        case .unsupported?: return String(localized: "This device has no Bluetooth for sensors.")
        default: return nil
        }
    }
}
