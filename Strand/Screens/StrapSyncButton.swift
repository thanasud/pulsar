import SwiftUI
import StrandDesign

/// "Sync now" beside the words that say a night or the strap's history is missing. It asks for the stored history
/// through the gate every manual sync takes (`BLEManager.syncNow`), and while it cannot run its own label says why.
/// Its own view, so the link's state redraws this button and not the page.
struct StrapSyncButton: View {
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var model: AppModel

    private var title: LocalizedStringKey {
        if live.backfilling { return "Syncing…" }
        if live.strapReady { return "Sync now" }
        return live.connected ? "Pairing…" : "Strap not connected"
    }

    var body: some View {
        NoopButton(title, systemImage: "arrow.triangle.2.circlepath", kind: .secondary, fullWidth: true) {
            model.ble.syncNow()
        }
        .disabled(!live.strapReady || live.backfilling)
    }
}
