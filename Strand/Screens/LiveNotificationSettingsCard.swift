#if os(iOS)
import SwiftUI
import StrandDesign

/// NOOP's live notifications — its Live Activities, on the Lock Screen and in the Dynamic Island — one
/// switch each: the live heart rate, a running workout and a strap sync. Upstream's third, the Lift Log
/// session, is left out because the Lift Log is dormant in this fork.
///
/// A switch only decides whether its notification is SHOWN: the heart rate is still measured, recorded
/// and scored, a session still runs and buzzes, a sync still runs, with any of them off. First card of
/// the Settings page "Notifications" since the 2026-10 reorganisation (it sat under Strap before).
struct LiveNotificationSettingsCard: View {
    // Live-HR Live Activity (#336). Default on.
    @AppStorage(UnitPrefs.liveActivityKey) private var liveActivityEnabled = true
    // Strap-sync Live Activity. Separate from the live-HR one on purpose. Default on.
    @AppStorage(UnitPrefs.syncLiveActivityKey) private var syncLiveActivityEnabled = true
    /// Unset follows the live-HR switch (`UnitPrefs.workoutLiveActivityEnabled`); the binding below shows that.
    @AppStorage(UnitPrefs.workoutLiveActivityKey) private var workoutLiveActivityStored: Bool?

    /// What the settings search last held, so a search for the Lock Screen lands on these switches.
    static var searched = ""
    static let switchesID = "liveNotificationSwitches"
    static var wasSought: Bool {
        let words = searched.lowercased()
        return ["lock", "live activ", "dynamic island"].contains { words.contains($0) }
    }

    var body: some View {
        SettingsSection(
            icon: "bell.badge",
            title: "Live notifications",
            blurb: "Shown on the Lock Screen and in the Dynamic Island. A switch only hides one: NOOP still measures and records everything.",
            forgeBlurbHidden: true
        ) {
            SettingsRowStack(spacing: NoopMetrics.rowSpacing) {
                if NoopVisualStyle.skin == .forge { previews }
                liveNotificationSwitch("Live heart rate", symbol: "heart.fill", isOn: $liveActivityEnabled,
                                       detail: "While the strap is connected.")
                    .id(Self.switchesID)
                divider
                liveNotificationSwitch("Workout", symbol: "figure.run", isOn: Binding(
                    get: { workoutLiveActivityStored ?? liveActivityEnabled },
                    set: { workoutLiveActivityStored = $0 }),
                                       detail: "Elapsed time, heart rate, sets and rest while a workout runs.")
                divider
                liveNotificationSwitch("Strap sync", symbol: "arrow.triangle.2.circlepath", isOn: $syncLiveActivityEnabled,
                                       detail: "Progress while NOOP pulls history from the strap.")
            }
        }
    }

    /// What each notification looks like on the Lock Screen; a switched-off one is faded.
    private var previews: some View {
        HStack(spacing: 10) {
            preview("heart.fill", .red, "74", on: liveActivityEnabled)
            preview("figure.run", .green, "12:34", on: workoutLiveActivityStored ?? liveActivityEnabled)
            preview("arrow.triangle.2.circlepath", .blue, "60 %", on: syncLiveActivityEnabled)
        }
        .padding(.vertical, 6)
        .accessibilityHidden(true)
    }

    private func preview(_ symbol: String, _ tint: Color, _ value: String, on: Bool) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(.title3, weight: .semibold)).foregroundStyle(tint)
            Text(verbatim: value).font(StrandFont.title2).monospacedDigit().foregroundStyle(StrandPalette.textPrimary)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 80)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(StrandPalette.surfaceBase))
        .opacity(on ? 1 : 0.3)
    }

    @ViewBuilder
    private var divider: some View {
        if NoopVisualStyle.skin != .forge {
            Rectangle()
                .fill(StrandPalette.hairline)
                .frame(height: 1)
                .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func liveNotificationSwitch(_ title: LocalizedStringKey, symbol: String, isOn: Binding<Bool>,
                                        detail: LocalizedStringKey) -> some View {
        if NoopVisualStyle.skin == .forge {
            SettingsToggleRow(icon: SettingsIcon(symbol), title: title, isOn: isOn)
        } else {
            VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                Toggle(isOn: isOn) {
                    Text(title)
                        .font(SettingsRowFont.value)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .appleInspiredTint("settings.controls")
                Text(detail)
                    .settingsCaption()
            }
        }
    }
}
#endif
