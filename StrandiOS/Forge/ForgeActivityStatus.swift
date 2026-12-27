#if os(iOS)
import SwiftUI
import StrandDesign

// The wearer's own day status in the new design. The status itself (`ActivityStatus`, four states with a
// validity window and a silent reset) and its sheet (`SharedActivityStatusSheet`) both already existed and
// are unchanged here; what was missing was any way to reach them. The old Today carried a chip, the new one
// carried nothing, so from the redesign onwards nobody could say "I am ill" and the app kept proposing
// training (owner, 2026-11-20).
//
// Analysis migration required: no. This sets an input the app already read; no stored derived value changes.

/// The Log sheet's "Status" entry: the shared sheet, with the stored status loaded into it.
struct ActivityStatusQuickSheet: View {
    @State private var status = ActivityStatusStore.load()

    var body: some View {
        SharedActivityStatusSheet(status: $status)
            .background(StrandPalette.surfaceBase.ignoresSafeArea())
    }
}

/// The wearer's status under Today's title (owner 2026-11-28), always there so it can be found: a quiet "Active", or
/// the status in the effort colour with how long it holds ("Sick · Until Mon 1 Dec"). A tap opens the status sheet,
/// where it is set or ended. Replaces the line that stood at the head of Today only while a status held.
///
/// A status nobody can see is a status nobody remembers setting, and it quietly suppresses the training suggestions.
struct ForgeStatusChip: View {
    /// Observed, not read once: the sheet and the "Unwell" chip both write this key.
    @AppStorage(ActivityStatusStore.key) private var stored: Data?
    @State private var editing = false
    private var status: ActivityStatus { ActivityStatusStore.decode(stored) }

    var body: some View {
        let active = status.state == .active
        Button { editing = true } label: {
            HStack(spacing: 4) {
                Image(systemName: status.state.symbolName).font(.system(size: 11, weight: .semibold))
                Text(active ? status.state.displayName : status.state.displayName + " · " + Self.holdsUntil(status))
                    .lineLimit(1)
            }
            .font(.system(.caption, design: .rounded, weight: .semibold))
            .foregroundStyle(active ? ForgeColor.text.opacity(0.75) : ForgeColor.onAccent)
            .padding(.horizontal, 8)
            .frame(minHeight: 22)
            .background(Capsule().fill(active ? ForgeColor.fill : ForgeColor.effort))
            .frame(minHeight: 32)
            .tapArea(6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(status.state.displayName))
        .accessibilityHint(Text("Change your status"))
        .sheet(isPresented: $editing) {
            ActivityStatusQuickSheet()
                .presentationDetents([.medium, .large])
                .solidSheet()
                .presentationDragIndicator(.visible)
        }
    }

    /// How long the status holds, in the reader's words. A status set for "today" stores the START of
    /// tomorrow, which printed as a date would name a day the wearer never chose.
    static func holdsUntil(_ status: ActivityStatus, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let until = status.validUntil else { return String(localized: "Until you change it") }
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
        if let endOfToday, until <= endOfToday { return String(localized: "For today") }
        return String(localized: "Until \(until.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(AppLanguage.activeLocale)))")
    }
}
#endif

#if os(iOS)
/// The bell in Today's header (owner 2026-11-28): the notifications page (`UpdatesInboxView`) had no way in from the new
/// design at all. It glows while something is unread.
struct ForgeBellButton: View {
    @EnvironmentObject private var updates: UpdateStore
    @EnvironmentObject private var router: NavRouter
    @State private var open = false

    var body: some View {
        let unread = updates.unreadCount
        // Shown only while something is new (owner, 2026-12-18); the inbox stays reachable from search, and the
        // sheet below stays attached, so a help topic's "Show me" still opens it.
        Button { HelpTour.mark(.bell, coachAvailable: CoachFeaturePrefs.isEnabled); open = true } label: {
            if unread > 0 {
                ForgeHeaderIcon(symbol: "bell.fill", glowing: true)
            } else {
                Color.clear.frame(width: 0, height: 0)
            }
        }
        .buttonStyle(.plain)
        .disabled(unread == 0)
        .accessibilityHidden(unread == 0)
        .accessibilityLabel(Text("Inbox"))
        .accessibilityValue(unread > 0 ? Text("\(unread) unread") : Text(""))
        .sheet(isPresented: $open) { UpdatesInboxView(onClose: { open = false }) }
        // A help topic's "Show me" for the bell, or a tapped notification, which may have asked before Today was up.
        .onChange(of: router.presentUpdatesInbox, initial: true) { _, asked in
            guard asked else { return }
            router.presentUpdatesInbox = false
            open = true
        }
    }
}
#endif
