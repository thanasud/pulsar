import SwiftUI
import StrandDesign
import StrandCore

/// Why no strap can be found when that is Bluetooth itself, with the step that helps: setup and the add-device
/// assistant show it in place of "Searching". It reads the state the system reported (`LiveState.strapRadio`), so it
/// goes away by itself once Bluetooth is on or allowed. Draws nothing while no cause is known.
struct StrapRadioNotice: View {
    let radio: StrapRadioState

    var body: some View {
        if let words = StrapRadioText.words(radio) {
            VStack(alignment: .leading, spacing: 12) {
                Label {
                    Text(verbatim: words.title).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(StrandPalette.statusWarningForeground)
                }
                Text(verbatim: words.detail)
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                StrapRadioButton(radio: radio).tint(StrandPalette.accent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .frostedCardSurface(cornerRadius: 14)
        }
    }
}

/// The one step for a Bluetooth cause: the system page that holds the switch. An app cannot switch Bluetooth on itself
/// on an iPhone or a Mac.
struct StrapRadioButton: View {
    let radio: StrapRadioState

    var body: some View {
        if let label = StrapRadioText.words(radio)?.button, let url = Self.settingsURL(radio) {
            Button { PlatformOpen.url(url) } label: { Label(label, systemImage: "gear") }
                .buttonStyle(.bordered)
        }
    }

    /// NOOP's own page in Settings on an iPhone, the only one iOS lets an app open; the matching pane on a Mac.
    private static func settingsURL(_ radio: StrapRadioState) -> URL? {
        #if os(macOS)
        return URL(string: radio == .notAllowed
            ? "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
            : "x-apple.systempreferences:com.apple.BluetoothSettings")
        #else
        return URL(string: UIApplication.openSettingsURLString)
        #endif
    }
}
