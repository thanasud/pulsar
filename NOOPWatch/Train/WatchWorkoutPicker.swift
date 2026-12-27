import SwiftUI
import StrandDesign
import StrandTraining

// MARK: - The workout picker's pages

/// One workout the picker offers.
struct WatchPickerItem: Identifiable {
    enum Kind {
        case cardio(WatchCardioSport)
        case routine(TrainingRoutine)
        /// A Studio endurance session, guided step by step.
        case guided(StudioSession)
        case free
        /// The last page: add a sport to the list.
        case add
        /// Planned today but only the phone can start it.
        case unavailable
    }

    var id: String
    var title: String
    var subtitle: String?
    var symbol: String
    var color: Color
    var kind: Kind
}

/// A workout as a row of the moving list: the symbol on black, the name small below, both centred. The row
/// nearest the middle of the screen is drawn a little larger, the others shrink and fade towards the edges, so
/// the one that will open is always the biggest.
struct WatchPickerRow: View {
    static let height: CGFloat = 80

    let item: WatchPickerItem

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: item.symbol)
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(item.color)
                .frame(height: 50)
            Text(item.title)
                .font(.system(.footnote, design: .rounded, weight: .semibold))
                .foregroundStyle(ForgeWatchPalette.primaryText)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .visualEffect { content, proxy in
            let frame = proxy.frame(in: .scrollView(axis: .vertical))
            let height = proxy.bounds(of: .scrollView(axis: .vertical))?.height ?? frame.height * 3
            // 0 in the middle of the screen, 1 a row and a half away.
            let distance = min(1, abs(frame.midY - height / 2) / (frame.height * 1.5))
            return content
                .scaleEffect(1.12 - 0.3 * distance)
                .opacity(1 - 0.55 * distance)
        }
    }
}

/// A workout filling the screen, as on watchOS 26: the symbol large in its colour, the name below, a glow
/// rising from the bottom and the Start button in the middle of the bottom row. It lies over the list, so
/// everything but its buttons lets a finger through to the rows.
struct WatchPickerPage<Leading: View, Trailing: View>: View {
    let item: WatchPickerItem
    /// The height of the time and the buttons above the page, kept clear.
    var topInset: CGFloat = 0
    let start: () -> Void
    /// By so many workouts, forwards or back: VoiceOver, and a swipe that starts on the buttons.
    let move: (Int) -> Void
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    private var isAdd: Bool {
        if case .add = item.kind { return true }
        return false
    }

    private var canStart: Bool {
        if case .unavailable = item.kind { return false }
        return true
    }

    var body: some View {
        VStack(spacing: 4) {
            title.allowsHitTesting(false)
            HStack {
                leading()
                Spacer()
                Button(action: start) {
                    Image(systemName: isAdd ? "plus" : "play.fill")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 64, height: 64)
                        .background(canStart ? item.color : ForgeWatchPalette.tileRaised, in: Circle())
                }
                .buttonStyle(.watchPress)
                .disabled(!canStart)
                .accessibilityLabel(isAdd ? Text("Add workout") : Text("Start \(item.title)"))
                Spacer()
                trailing()
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 18)
            // The buttons lie over the list and keep a finger that starts on them, so their row turns the page.
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 12).onEnded(swiped))
        }
        .padding(.horizontal, 8)
        .background {
            // Black underneath: the rows must not show through the page.
            LinearGradient(colors: [.clear, .clear, item.color.opacity(0.45)], startPoint: .top, endPoint: .bottom)
                .background(.black)
                .allowsHitTesting(false)
        }
    }

    /// As far as the finger's own swing would have carried the rows, at least one and at most three.
    private func swiped(_ drag: DragGesture.Value) {
        guard abs(drag.translation.height) > abs(drag.translation.width) else { return }
        let rows = (abs(drag.predictedEndTranslation.height) / WatchPickerRow.height).rounded()
        let step = min(3, max(1, Int(rows)))
        move(drag.translation.height < 0 ? step : -step)
    }

    private var title: some View {
        VStack(spacing: 4) {
            Color.clear.frame(height: topInset)
            Spacer(minLength: 0)
            Image(systemName: item.symbol)
                .font(.system(size: 50, weight: .semibold))
                .foregroundStyle(item.color)
                .frame(height: 58)
                .accessibilityHidden(true)
            Text(item.title)
                .font(.system(.title3, design: .rounded, weight: .bold))
                .foregroundStyle(ForgeWatchPalette.primaryText)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            if let subtitle = item.subtitle {
                Text(subtitle)
                    .font(ForgeWatchPalette.Font.caption)
                    .foregroundStyle(ForgeWatchPalette.secondaryText)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityAdjustableAction { direction in move(direction == .increment ? 1 : -1) }
    }
}

/// A round button beside Start.
struct WatchPickerSideButton: View {
    static let size: CGFloat = 44
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.body.weight(.semibold))
            .foregroundStyle(ForgeWatchPalette.primaryText)
            .frame(width: Self.size, height: Self.size)
            .background(ForgeWatchPalette.tileRaised, in: Circle())
    }
}

/// Rows while the list moves, the page once it rests (watchOS 11 reports the scroll phase; on 10 the page
/// stays and changes with the row in the middle).
struct WatchPickerCompactOnScroll: ViewModifier {
    @Binding var compact: Bool
    @State private var settling: Task<Void, Never>?

    /// The crown rests between two clicks of one turn. Only a real stop opens the page.
    private static let rest = Duration.milliseconds(400)

    func body(content: Content) -> some View {
        if #available(watchOS 11.0, *) {
            content.onScrollPhaseChange { _, phase in
                settling?.cancel()
                if phase == .idle {
                    settling = Task { @MainActor in
                        try? await Task.sleep(for: Self.rest)
                        if !Task.isCancelled { set(false) }
                    }
                } else {
                    set(true)
                }
            }
        } else {
            content
        }
    }

    private func set(_ moving: Bool) {
        guard moving != compact else { return }
        withAnimation(.snappy(duration: 0.3)) { compact = moving }
    }
}
