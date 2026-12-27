#if os(iOS)
import SwiftUI
import StrandCore
import StrandDesign
import UniformTypeIdentifiers

// Arranging Sleep, Training and Health by holding a card (memory coach plan 2026-12-12, package 9; Training since #96).
// The same gesture Today has: hold a section for half a second and the page turns into its sections as cards that
// wiggle; drag one over another to move it, the minus hides it, hidden ones wait at the bottom with a plus, Done ends.
// The rule is the core's `PageSectionLayout`; Android draws the same board (`ForgePageArrange.kt`).

/// One page's arrangement, kept per install in UserDefaults under the page's keys (the same keys Android keeps in its
/// preferences). Not in the backup, like every other layout preference.
@MainActor
final class ForgePageLayoutStore: ObservableObject {
    static let sleep = ForgePageLayoutStore(.sleep)
    static let training = ForgePageLayoutStore(.training)
    static let health = ForgePageLayoutStore(.health)

    let page: ArrangeablePage
    @Published private(set) var layout: PageSectionLayout
    @Published var arranging = false
    private let defaults: UserDefaults

    init(_ page: ArrangeablePage, defaults: UserDefaults = .standard) {
        self.page = page
        self.defaults = defaults
        layout = PageSectionLayout.resolve(page, order: defaults.stringArray(forKey: page.orderKey),
                                           hidden: defaults.stringArray(forKey: page.hiddenKey))
    }

    func update(_ change: (inout PageSectionLayout) -> Void) {
        var next = layout
        change(&next)
        guard next != layout else { return }
        layout = next
        if next.isDefault {
            defaults.removeObject(forKey: page.orderKey)
            defaults.removeObject(forKey: page.hiddenKey)
        } else {
            defaults.set(next.storedOrder, forKey: page.orderKey)
            defaults.set(next.storedHidden, forKey: page.hiddenKey)
        }
    }

    func start() {
        defaults.set(true, forKey: ArrangeablePage.hintSeenKey)
        withAnimation(.snappy) { arranging = true }
    }

    func finish() { withAnimation(.snappy) { arranging = false } }
}

/// A section's name and symbol on the board.
struct ForgePageSection {
    let title: String
    let symbol: String

    static func of(_ page: ArrangeablePage, _ id: String) -> ForgePageSection {
        switch (page, id) {
        case (.sleep, "week"): return .init(title: String(localized: "Your week"), symbol: "calendar.day.timeline.left")
        case (.sleep, "stages"): return .init(title: String(localized: "Stages"), symbol: "chart.bar.doc.horizontal")
        case (.sleep, "night"): return .init(title: String(localized: "Last night"), symbol: "moon.stars")
        case (.sleep, "details"): return .init(title: String(localized: "What shaped the night"), symbol: "chart.bar.xaxis")
        case (.sleep, "tonight"): return .init(title: String(localized: "Tonight"), symbol: "bed.double")
        case (.sleep, "history"): return .init(title: String(localized: "History"), symbol: "calendar")
        case (.training, "advice"): return .init(title: String(localized: "Today's advice"), symbol: "lightbulb")
        case (.training, "plans"): return .init(title: String(localized: "Your plans"), symbol: "calendar")
        case (.training, "library"): return .init(title: String(localized: "Plan and library"), symbol: "list.bullet")
        case (.training, "muscles"): return .init(title: String(localized: "Muscles"),
                                                  symbol: "figure.strengthtraining.traditional")
        case (.training, "body"): return .init(title: String(localized: "Your body"), symbol: "cross.case")
        case (.training, "week"): return .init(title: String(localized: "Your week"), symbol: "calendar.day.timeline.left")
        case (.health, "vitals"): return .init(title: String(localized: "Vitals"), symbol: "heart.text.square")
        case (.health, "cycle"): return .init(title: String(localized: "Cycle"), symbol: "drop")
        case (.health, "longTerm"): return .init(title: String(localized: "Long term"), symbol: "chart.line.uptrend.xyaxis")
        case (.health, "areas"): return .init(title: String(localized: "All in Health"), symbol: "list.bullet")
        default: return .init(title: id, symbol: "rectangle")
        }
    }
}

extension View {
    /// Holding this section for half a second starts arranging its page. Taps and scrolling go on working; the hold
    /// takes the touch, so the link or button under the finger does not fire on the lift (as Today's widget hold).
    /// VoiceOver gets the same as an action.
    func forgeArrangeHold(_ store: ForgePageLayoutStore) -> some View {
        highPriorityGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in store.start() })
            .accessibilityAction(named: Text("Arrange page")) { store.start() }
    }
}

/// The page while it is being arranged: its sections as cards in their order, the hidden ones under them.
struct ForgeArrangeBoard: View {
    @ObservedObject var store: ForgePageLayoutStore
    var tint: Color = ForgeColor.accent
    @State private var dragged: String?
    @State private var wiggle = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var motion = NoopMotionState.shared

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.rowSpacing) {
            HStack {
                Text("Arrange page").font(.headline).foregroundStyle(ForgeColor.text)
                Spacer()
                if !store.layout.isDefault {
                    Button(String(localized: "Reset")) {
                        store.update { $0 = .standard(store.page) }
                    }
                    .buttonStyle(.plain).foregroundStyle(ForgeColor.secondary)
                    .padding(.trailing, NoopMetrics.space2)
                }
                Button(String(localized: "Done")) { store.finish() }
                    .buttonStyle(.plain).font(.system(.body, weight: .semibold)).foregroundStyle(tint)
            }
            Text("Drag a card onto another to move it. The minus hides it.")
                .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            ForEach(Array(store.layout.visible.enumerated()), id: \.element) { index, id in
                row(id, hidden: false)
                    .rotationEffect(.degrees(wiggle && !motion.poseStill(reduceMotion) ? (index.isMultiple(of: 2) ? 0.8 : -0.8) : 0))
                    .opacity(dragged == id ? 0.4 : 1)
                    .onDrag {
                        dragged = id
                        return NSItemProvider(object: id as NSString)
                    }
                    .onDrop(of: [.text], delegate: ArrangeDropDelegate(target: id, dragged: $dragged, store: store))
                    .accessibilityAction(named: Text("Move earlier")) { store.update { $0.moveEarlier(id) } }
                    .accessibilityAction(named: Text("Move later")) { store.update { $0.moveLater(id) } }
            }
            if !store.layout.hiddenInOrder.isEmpty {
                Text("Hidden").font(.system(.footnote, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
                    .padding(.top, NoopMetrics.space2)
                ForEach(store.layout.hiddenInOrder, id: \.self) { id in row(id, hidden: true) }
            }
        }
        // A card let go anywhere but on another card is no longer carried.
        .onDrop(of: [.text], isTargeted: nil) { _ in
            dragged = nil
            return true
        }
        .sensoryFeedback(.impact, trigger: store.arranging)
        .sensoryFeedback(.selection, trigger: store.layout.order)
        .onAppear {
            guard !motion.poseStill(reduceMotion) else { return }
            withAnimation(.easeInOut(duration: 0.14).repeatForever(autoreverses: true)) { wiggle = true }
        }
        // Leaving the page ends arranging, as on Android.
        .onDisappear { if store.arranging { store.finish() } }
    }

    private func row(_ id: String, hidden: Bool) -> some View {
        let section = ForgePageSection.of(store.page, id)
        return HStack(spacing: NoopMetrics.space3) {
            Button {
                withAnimation(.snappy) { store.update { $0.setHidden(id, !hidden) } }
            } label: {
                Image(systemName: hidden ? "plus.circle.fill" : "minus.circle.fill")
                    .font(.title3)
                    .foregroundStyle(hidden ? tint : ForgeColor.destructive)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(hidden ? String(localized: "Show") : String(localized: "Hide")))
            Image(systemName: section.symbol).frame(width: 24)
                .foregroundStyle(hidden ? ForgeColor.tertiary : tint)
                .accessibilityHidden(true)
            Text(section.title).font(.system(.body, weight: .semibold))
                .foregroundStyle(hidden ? ForgeColor.secondary : ForgeColor.text)
            Spacer()
            if !hidden {
                Image(systemName: "line.3.horizontal").foregroundStyle(ForgeColor.tertiary).accessibilityHidden(true)
            }
        }
        .padding(.vertical, NoopMetrics.space2)
        .padding(.horizontal, NoopMetrics.rowSpacing)
        .forgeCard(padding: 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(hidden ? String(localized: "Hidden") : ""))
        .accessibilityAction(named: Text(hidden ? String(localized: "Show") : String(localized: "Hide"))) {
            store.update { $0.setHidden(id, !hidden) }
        }
    }
}

/// A card carried over another takes its place at once, as Today's tiles do.
private struct ArrangeDropDelegate: DropDelegate {
    let target: String
    @Binding var dragged: String?
    let store: ForgePageLayoutStore

    @MainActor func dropEntered(info: DropInfo) {
        guard let dragged, dragged != target else { return }
        withAnimation(.snappy) { store.update { $0.move(dragged, onto: target) } }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    @MainActor func performDrop(info: DropInfo) -> Bool {
        dragged = nil
        return true
    }
}

/// The quiet way in at the page's foot: works when nothing can be held (a hidden section, a night not recorded yet) and
/// is a plain button for VoiceOver.
struct ForgeArrangeFoot: View {
    @ObservedObject var store: ForgePageLayoutStore

    var body: some View {
        Button { store.start() } label: {
            Label(String(localized: "Arrange page"), systemImage: "square.grid.3x1.below.line.grid.1x2")
                .font(ForgeFont.caption)
                .foregroundStyle(ForgeColor.secondary)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.plain)
    }
}

/// The one hint that cards can be held, on every page that can be arranged, until it is closed or the wearer has
/// arranged a page.
struct ForgeArrangeHint: View {
    @AppStorage(ArrangeablePage.hintSeenKey) private var seen = false

    var body: some View {
        if !seen {
            HStack(alignment: .top, spacing: NoopMetrics.space3) {
                Image(systemName: "hand.tap").foregroundStyle(ForgeColor.accent).accessibilityHidden(true)
                Text("Hold any card to move or hide it. This works on Today, Sleep, Training and Health.")
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button { withAnimation(.snappy) { seen = true } } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(ForgeColor.tertiary)
                        .frame(width: 32, height: 32)
                        .tapArea(6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Close"))
            }
            .forgeCard(padding: 12)
        }
    }
}
#endif
