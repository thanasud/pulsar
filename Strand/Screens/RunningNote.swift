import SwiftUI
import StrandDesign

/// The line under a button whose work takes a while: how long it has run, and what may be done meanwhile.
struct RunningNote: View {
    let text: LocalizedStringKey
    let since: Date

    init(_ text: LocalizedStringKey, since: Date) {
        self.text = text
        self.since = since
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space2) {
            Text(since, style: .timer).monospacedDigit()
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(StrandFont.footnote)
        .foregroundStyle(StrandPalette.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
