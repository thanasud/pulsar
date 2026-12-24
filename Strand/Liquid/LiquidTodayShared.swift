import StrandDesign
import SwiftUI

// Used by the old Liquid Today (Mac) and by the iPhone's own pages, which build without it.

/// Pure sizing for the hero's three organic rings. Each ring owns a third of the hero row; the drawn ring
/// is a little larger than its slot, because the principal contour sits at only 0.37 of the diameter and the
/// glow and echoes outside it may overlap a neighbour's. Tap targets stay inside the slot.
/// Analysis migration required: no. Layout only.
enum LiquidHeroRingLayout {
    /// Gap between the three slots and the card's inner horizontal padding.
    static let slotSpacing: CGFloat = 0
    static let horizontalPadding: CGFloat = NoopMetrics.space2
    /// Above and below the rings, so their glow and echoes do not crowd the card's top and bottom edge.
    static let verticalPadding: CGFloat = NoopMetrics.space6
    /// How much larger the drawn ring is than its slot.
    static let overdraw: CGFloat = 1.08
    /// The size before the row is first measured, and the floor/ceiling for any width.
    static let fallbackDiameter: CGFloat = 108
    static let minDiameter: CGFloat = 100
    static let maxDiameter: CGFloat = 150

    /// One slot's width for a measured row width (the row inside the card's padding).
    static func slotWidth(rowWidth: CGFloat) -> CGFloat {
        max(0, (rowWidth - slotSpacing * 2) / 3)
    }

    /// The drawn ring diameter for a measured row width: grows with the phone, clamped so a narrow phone
    /// keeps readable rings and an iPad or Mac window does not inflate them.
    static func diameter(rowWidth: CGFloat) -> CGFloat {
        guard rowWidth > 0 else { return fallbackDiameter }
        return min(maxDiameter, max(minDiameter, slotWidth(rowWidth: rowWidth) * overdraw))
    }

    /// The tap target: the slot, never wider than the drawn ring, so neighbouring rings never share a tap.
    static func hitDiameter(rowWidth: CGFloat) -> CGFloat {
        guard rowWidth > 0 else { return fallbackDiameter }
        return min(diameter(rowWidth: rowWidth), slotWidth(rowWidth: rowWidth))
    }
}

enum WorkoutDayText {
    /// "Today" / "Yesterday" / weekday within the week / short date beyond it, in the app language.
    static func text(_ start: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(start, inSameDayAs: now) { return String(localized: "Today") }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(start, inSameDayAs: yesterday) { return String(localized: "Yesterday") }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: start),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        let style: Date.FormatStyle = days < 7
            ? .dateTime.weekday(.abbreviated)
            : .dateTime.day().month(.abbreviated)
        return start.formatted(style.locale(AppLanguage.activeLocale))
    }
}

// Not fileprivate like the chrome helpers above: the iOS tab shell (`RootTabView`) presents the guardian
// now that its entry lives in the quick-action menu, and the macOS Today row presents it from here — one
// helper, one presentation style per platform, two call sites.
extension View {
    /// Present the Live Session screen: fullScreenCover on iOS (the guardian owns the display mid-
    /// workout), a plain sheet on macOS where fullScreenCover doesn't exist. The session view calls
    /// `onClose` itself once the summary is dismissed.
    @ViewBuilder func liveSessionCover(isPresented: Binding<Bool>) -> some View {
        #if os(iOS)
        self.fullScreenCover(isPresented: isPresented) {
            LiveSessionView(onClose: { isPresented.wrappedValue = false })
        }
        #else
        self.sheet(isPresented: isPresented) {
            LiveSessionView(onClose: { isPresented.wrappedValue = false })
        }
        #endif
    }
}

/// The ONE debounce for the raw "a sync is happening" signal, for any surface that reflects it.
///
/// `live.backfilling` toggles false→true between EVERY offload chunk (`exitBackfilling` at each
/// HISTORY_END → auto-continue re-kick → `beginBackfill`), with a real BLE round-trip gap in between, and
/// a deep backlog is up to ~24 chunks in ONE connection (#594 raised the auto-continue cap 6→24). Bound
/// straight to that signal, an indicator strobes in and out on every chunk boundary. (The MenuBar header
/// pins a constant height for the same reason — see MenuBarContent.)
///
/// Rises INSTANTLY, and falls only after riding out `syncIndicatorSignalDebounceNanoseconds` with no new
/// chunk. Written once on purpose: this existed as two hand-rolled copies with the delay spelled two
/// different ways, and the failure mode of letting them drift — an indicator that flickers only against a
/// strap carrying hours of history — is not reproducible at a desk.
struct DebouncedSyncSignal: ViewModifier {
    let raw: Bool
    @Binding var debounced: Bool
    @State private var hideTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onAppear { apply(raw) }
            .onChangeCompat(of: raw) { apply($0) }
            .onDisappear { hideTask?.cancel() }
    }

    private func apply(_ raw: Bool) {
        hideTask?.cancel()
        guard !raw else {
            debounced = true                        // a sync is active — show at once
            return
        }
        guard debounced else { return }
        // Might just be the gap between two chunks — wait it out; a new chunk cancels this.
        hideTask = Task { @MainActor in
            try? await Task.sleep(
                nanoseconds: StrandMotion.syncIndicatorSignalDebounceNanoseconds
            )
            guard !Task.isCancelled else { return }
            debounced = false
        }
    }
}

extension View {
    /// Drive `debounced` from the raw sync signal through the shared debounce above.
    func debouncedSyncSignal(_ raw: Bool, into debounced: Binding<Bool>) -> some View {
        modifier(DebouncedSyncSignal(raw: raw, debounced: debounced))
    }
}
