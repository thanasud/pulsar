import SwiftUI
import StrandCore
import StrandDesign

/// `StrapHistoryAccess` from the live link, the one resolver behind the pairing step, the Devices card and Today. Its
/// words are in `StrapHistoryAccessWords.swift`.
extension StrapHistoryAccess {
    /// Resolves the access state from the live link, so every screen reads it the same way.
    @MainActor static func current(_ live: LiveState, isWhoop5: Bool) -> StrapHistoryAccess {
        guard live.connected || live.strapLockState != nil else { return .open }
        return assess(isWhoop5: isWhoop5, lockState: live.strapLockState,
                      historyEmpty: live.historySyncExperimental, firmware: live.strapFirmware)
    }
}

/// A calm note with the title, the paragraph and the link to the firmware page. Draws nothing when the
/// strap gives its history.
struct StrapHistoryAccessNote: View {
    let access: StrapHistoryAccess

    var body: some View {
        if let title = access.title, let detail = access.detail {
            VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                Label(title, systemImage: access == .locked ? "lock.fill" : access == .heldBack ? "exclamationmark.triangle.fill" : "info.circle.fill")
                    .font(StrandFont.subhead.weight(.semibold))
                    .foregroundStyle(access == .mayLock ? StrandPalette.textPrimary : StrandPalette.statusWarningForeground)
                Text(access == .locked ? detail + " " + String(localized: "Strap Lab (straplab.org) can unlock it.") : detail)
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Link(String(localized: "What you can do"), destination: StrapHistoryAccess.helpURL)
                    .font(StrandFont.footnote.weight(.semibold))
            }
            .accessibilityElement(children: .combine)
        }
    }
}
