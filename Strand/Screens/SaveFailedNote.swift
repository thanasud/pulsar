import SwiftUI
import StrandDesign

/// The one line for a save that did not work. The page it stands on stays open with everything typed in it.
struct SaveFailedNote: View {
    var body: some View {
        Label("Could not save. Try again.", systemImage: "exclamationmark.triangle.fill")
            .font(StrandFont.footnote)
            .foregroundStyle(StrandPalette.statusWarningForeground)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
