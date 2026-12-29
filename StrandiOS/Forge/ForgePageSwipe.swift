#if os(iOS)
import SwiftUI
import StrandDesign

/// Where each page of a tab with a page picker was scrolled to. A plain object: it is written while scrolling and must
/// not draw the page again.
@MainActor
final class ForgePagerScroll {
    /// When a swipe last turned a page and which one is open, for the gesture that switches tabs from anywhere
    /// (`RootTabView`): one swipe turns the page or the tab, never both.
    private(set) static var turnedAt = Date.distantPast
    static func turned() { turnedAt = Date() }
    static var trainingPage = 0

    /// How far down each page stood, as a share of its own scrollable length.
    private var shares: [Int: Double] = [:]
    private var rest: CGFloat?
    private(set) var current = 0.0

    func moved(top: CGFloat, height: CGFloat, visible: CGFloat) {
        let rest = self.rest ?? top
        self.rest = rest
        current = height > visible ? min(max(Double((rest - top) / (height - visible)), 0), 1) : 0
    }

    func leave(_ page: Int) { shares[page] = current }
    /// Nil for a page not opened yet: it starts at the top.
    func share(of page: Int) -> Double { shares[page] ?? 0 }
}

/// Where on the screen the rows are that scroll sideways themselves: a drag that starts on one is theirs, not a page
/// turn. SwiftUI lets the page's gesture run beside a child's scroll, so the page has to ask.
@MainActor
enum ForgeSideSwipeKeepers {
    /// One row's place. Held weakly: it goes with its row, and stays while a page is pushed over it.
    fileprivate final class Row {
        var frame = CGRect.null
        var on = true
    }
    private struct Weak { weak var row: Row? }
    private static var rows: [Weak] = []

    fileprivate static func note(_ row: Row, _ frame: CGRect) {
        if row.frame.isNull {
            rows.removeAll { $0.row == nil }
            rows.append(Weak(row: row))
        }
        row.frame = frame
    }

    static func keep(_ point: CGPoint) -> Bool { rows.contains { $0.row.map { $0.on && $0.frame.contains(point) } == true } }
}

private struct ForgeKeepsSideSwipe: ViewModifier {
    let on: Bool
    @State private var row = ForgeSideSwipeKeepers.Row()

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { ForgeSideSwipeKeepers.note(row, $0) }
            .onChange(of: on, initial: true) { _, on in row.on = on }
    }
}

extension View {
    /// For a row that scrolls sideways, or a chart that is dragged, on a page that turns by swiping.
    /// `on` is false while the graph is not pinched and so leaves the swipe to the page.
    func forgeKeepsSideSwipe(_ on: Bool = true) -> some View { modifier(ForgeKeepsSideSwipe(on: on)) }
}

/// Follows how far the content is scrolled, without drawing anything again.
struct ForgePagerScrollReader: ViewModifier {
    let scroll: ForgePagerScroll

    private struct Reading: Equatable { var top: CGFloat, height: CGFloat, visible: CGFloat }

    func body(content: Content) -> some View {
        content.onGeometryChange(for: Reading.self) { geometry in
            Reading(top: geometry.frame(in: .scrollView).minY, height: geometry.size.height,
                    visible: geometry.bounds(of: .scrollView)?.height ?? geometry.size.height)
        } action: { reading in
            scroll.moved(top: reading.top, height: reading.height, visible: reading.visible)
        }
    }
}
#endif
