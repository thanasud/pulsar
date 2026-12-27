import SwiftUI
import StrandDesign
import StrandCore

/// Reads the warning every minute and whenever the link changes. It stands behind a view that is always there: a task
/// on the card itself never ran, because a card with nothing to show is no view that could carry one.
struct StrapSyncWarningWatch: View {
    @Binding var warning: StrapSyncWarning?
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var live: LiveState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Color.clear.task(id: live.connected) {
            while !Task.isCancelled {
                let next = await repo.strapSyncWarning(facts: model.ble.strapLinkFacts)
                if next != warning {
                    withAnimation(NoopMotion.gated(NoopMotion.card, reduced: reduceMotion)) { warning = next }
                }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }
}

/// Today's warning when the strap's data stops arriving (`StrapSyncHealth`, shared with Android).
///
/// 2026-12-09: a WHOOP MG sent only live heart rate for two days after its handshake was switched off, and the
/// only words about it sat on the Devices page. Sleep, steps and recovery quietly went thin. This card says it
<<<<<<< HEAD
/// where the wearer looks, names the cause the link knows, and offers the one step that helps. Its own leaf, so
/// the live stream does not re-render Today; `StrapSyncWarningWatch` decides whether it stands there.
=======
/// where the wearer looks, names the cause the link knows, and offers the one step that helps. Its reading comes
/// from `ForgeStrapClockTicker`, which stands behind Today whether or not there is a warning.
>>>>>>> v13.2.0-dx
struct StrapSyncWarningCard: View {
    let warning: StrapSyncWarning
    @EnvironmentObject private var model: AppModel
<<<<<<< HEAD
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var router: NavRouter
    /// When "Reconnect strap" was tapped, while it is still trying.
    @State private var tryingSince: Date?
    @State private var couldNotConnect = false

    /// How long a reconnect is given before the card says that it did not work.
    private static let patience: Duration = .seconds(20)

    var body: some View {
        NoopCard(padding: 14, tint: StrandPalette.statusWarning, kind: .state) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: warning.kind == .outOfRange ? "antenna.radiowaves.left.and.right.slash"
                                                                   : "exclamationmark.triangle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(StrandPalette.statusWarningForeground)
                        .frame(width: 30, height: 30)
                        .background(StrandPalette.statusWarning.opacity(0.16), in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Self.title(warning))
                            .font(StrandFont.headline)
                            .foregroundStyle(StrandPalette.textPrimary)
                        Text(Self.detail(warning))
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
=======
    @EnvironmentObject private var router: NavRouter
    @ObservedObject private var clock = ForgeStrapClock.shared
    private var warning: StrapSyncWarning? { clock.reading?.warning }

    var body: some View {
        Group {
            if let warning {
                NoopCard(padding: 14, tint: StrandPalette.statusWarning, kind: .state) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: warning.kind == .noHistory ? "exclamationmark.triangle.fill"
                                                                          : "antenna.radiowaves.left.and.right.slash")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(StrandPalette.statusWarningForeground)
                                .frame(width: 30, height: 30)
                                .background(StrandPalette.statusWarning.opacity(0.16), in: Circle())
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(StrapSyncWarningText.title(warning))
                                    .font(StrandFont.headline)
                                    .foregroundStyle(StrandPalette.textPrimary)
                                Text(StrapSyncWarningText.detail(warning))
                                    .font(StrandFont.subhead)
                                    .foregroundStyle(StrandPalette.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        action(warning)
>>>>>>> v13.2.0-dx
                    }
                    Spacer(minLength: 0)
                }
                action(warning)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
<<<<<<< HEAD
        .softCardTransition()
        .task(id: tryingSince) {
            guard tryingSince != nil else { return }
            try? await Task.sleep(for: Self.patience)
            guard !Task.isCancelled else { return }
            tryingSince = nil
            couldNotConnect = !live.strapReady
        }
        .onChange(of: live.strapReady) { _, ready in
            if ready { tryingSince = nil; couldNotConnect = false }
        }
=======
        .animation(.snappy, value: warning)
>>>>>>> v13.2.0-dx
    }

    @ViewBuilder
    private func action(_ warning: StrapSyncWarning) -> some View {
<<<<<<< HEAD
        if warning.kind == .noHistory, warning.cause != .pairingRefused {
            if couldNotConnect {
                Text("Could not connect. Keep the strap close and try again.")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.statusWarningForeground)
                    .fixedSize(horizontal: false, vertical: true)
            }
=======
        if let radio = warning.radio {
            StrapRadioButton(radio: radio).tint(StrandPalette.statusWarning)
        } else if warning.cause == .locked {
            // Reconnecting does not help a locked strap; the firmware page says what does.
            Link(destination: StrapHistoryAccess.helpURL) {
                Label(String(localized: "What you can do"), systemImage: "arrow.up.right.square")
            }
            .buttonStyle(.bordered)
            .tint(StrandPalette.statusWarning)
        } else if warning.kind == .noHistory, warning.cause != .pairingRefused {
>>>>>>> v13.2.0-dx
            Button {
                // An explicit Connect: one fresh handshake even while it is switched off (`BLEManager.connect`).
                model.ble.connect()
                couldNotConnect = false
                tryingSince = Date()
            } label: {
                Label(tryingSince == nil ? String(localized: "Reconnect strap") : String(localized: "Trying to connect…"),
                      systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.borderedProminent)
            .tint(StrandPalette.statusWarning)
            .disabled(tryingSince != nil)
        } else {
            Button {
                router.openDevices()
            } label: {
                Label(String(localized: "Open Devices"), systemImage: "sensor.tag.radiowaves.forward")
            }
            .buttonStyle(.bordered)
            .tint(StrandPalette.statusWarning)
        }
    }
}

/// Keeps `ForgeStrapClock` going while Today is on screen: every minute and whenever the link or Bluetooth changes. A leaf of its
/// own, so the live stream does not re-render Today. It goes in Today's background and not on the warning card: the card
/// draws nothing until there is a reading, and SwiftUI never runs a task on nothing, so from 2026-12-09 to 2026-12-22
/// the warning could not appear.
struct ForgeStrapClockTicker: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var live: LiveState

    /// What a new reading is due for at once.
    private struct LinkState: Equatable {
        let connected: Bool
        let radio: StrapRadioState
    }

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: LinkState(connected: live.connected, radio: live.strapRadio)) {
                while !Task.isCancelled {
                    await ForgeStrapClock.shared.tick(repo: repo, facts: model.ble.strapLinkFacts)
                    try? await Task.sleep(for: .seconds(60))
                }
            }
    }
}

/// The strap's reading on one clock (Forge round 2026-12-17, item 4): the warning card above and the line under
/// Today's rings read the same `TodayStateLine.StrapReading`, taken every minute and whenever the link changes, so
/// "No data from your strap since" can never stand beside a card that says otherwise, nor lag a reconnect.
@MainActor
final class ForgeStrapClock: ObservableObject {
    static let shared = ForgeStrapClock()
    @Published private(set) var reading: TodayStateLine.StrapReading?
    /// The link facts the reading was taken under; part of what Today refreshes its line on.
    @Published private(set) var connected = false

    func tick(repo: Repository, facts: StrapLinkFacts, now: Date = Date()) async {
        guard let store = await repo.storeHandle() else { return }
        let next = await TodayStateLine.strapReading(store: store, deviceId: repo.deviceId, facts: facts, now: now)
        if next != reading { reading = next }
        if facts.connected != connected { connected = facts.connected }
    }
}
