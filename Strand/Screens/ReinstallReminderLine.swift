import SwiftUI
import StrandDesign
import StrandCore

// Analysis migration required: no. A line of text; no stored or derived value changes.

/// The quiet reminder to back up before a sideloaded build is installed again (package E): shown on Your data and
/// on Backup in the last days before the build's signing runs out (`ReinstallReminder`). Nothing on the Mac or on a
/// build from the App Store or TestFlight, where the diagnostics read no expiry.
struct ReinstallReminderLine: View {
    private let days: Int?

    init(diagnostics: IOSDiagnostics = .capture()) {
        days = ReinstallReminder.daysToShow(isSideloaded: diagnostics.isSideloaded == true,
                                            daysRemaining: diagnostics.expiryDaysRemaining())
    }

    var body: some View {
        if let days {
            Label {
                Text(message(days))
                    .settingsCaption()
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "clock.arrow.circlepath")
                    .foregroundStyle(StrandPalette.textSecondary)
                    .accessibilityHidden(true)
            }
        }
    }

    private func message(_ days: Int) -> String {
        switch days {
        case 0:
            return String(localized: "This copy of NOOP needs signing again today. Make a backup before you install it again, in case the new install starts empty.")
        case 1:
            return String(localized: "This copy of NOOP needs signing again tomorrow. Make a backup before you install it again, in case the new install starts empty.")
        default:
            return String(localized: "This copy of NOOP needs signing again in \(days) days. Make a backup before you install it again, in case the new install starts empty.")
        }
    }
}
