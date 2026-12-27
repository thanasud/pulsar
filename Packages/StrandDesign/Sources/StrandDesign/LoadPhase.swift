import SwiftUI

/// Whether a figure on screen is still being read, was read and is empty, or has a value (W2-7, 2026-12-18).
///
/// Loading is not empty. Before this rule a tile whose read had not come back yet said "No data yet", and a
/// moment later showed its figure: the first picture after launch was three empty rings and six tiles that
/// claimed there was nothing, on a phone full of history. A tile asks this one rule which of the three it is
/// in, and only `.empty` may say so in words. `.loading` draws calm placeholders in the shapes of the figure
/// and its line (`LoadingBar`), never a spinner and never a sentence.
///
/// The Android twin is `ForgeLoadPhase` (`com.noop.ui.forge`), with the same three cases and the same rule.
public enum LoadPhase: Equatable, Sendable {
    /// The first read has not finished: nothing is known yet.
    case loading
    /// The read finished and found nothing to show.
    case empty
    /// There is a figure to show (read now, or the last known one kept while a new read runs).
    case ready

    /// The one rule: a value shows whenever there is one, even while a fresh read runs behind it; without a
    /// value, "empty" only once a read has actually finished.
    public static func of(read: Bool, hasValue: Bool) -> LoadPhase {
        if hasValue { return .ready }
        return read ? .empty : .loading
    }
}

/// A calm stand-in for a figure or a line that is still being read: a soft rounded bar in the inset colour,
/// as tall as the text it stands for. No motion, so a slow read never becomes a flickering wall.
public struct LoadingBar: View {
    private let width: CGFloat
    private let height: CGFloat

    public init(width: CGFloat, height: CGFloat) {
        self.width = width
        self.height = height
    }

    public var body: some View {
        Capsule(style: .continuous)
            .fill(StrandPalette.surfaceInset)
            .frame(width: width, height: height)
            .accessibilityHidden(true)
    }
}
