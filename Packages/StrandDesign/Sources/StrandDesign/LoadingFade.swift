import SwiftUI

/// Swaps a loading placeholder for its content with a one-way opacity fade.
///
/// The content fades in when `loaded` turns true; the placeholder comes and goes
/// at once, and so does content that is removed, so two states never cross-fade
/// over each other. Respects Reduce Motion via
/// `NoopMotion.gated(StrandMotion.fade, reduced:)`.
public struct LoadingFade<Placeholder: View, Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let loaded: Bool
    private let placeholder: () -> Placeholder
    private let content: () -> Content

    public init(
        loaded: Bool,
        @ViewBuilder placeholder: @escaping () -> Placeholder,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.loaded = loaded
        self.placeholder = placeholder
        self.content = content
    }

    public var body: some View {
        ZStack(alignment: .top) {
            if loaded {
                content()
                    .transition(.fadeIn)
            } else {
                // Without a transition of its own it would get the default fade in both directions.
                placeholder()
                    .transition(.identity)
            }
        }
        .animation(NoopMotion.gated(StrandMotion.fade, reduced: reduceMotion), value: loaded)
    }
}

public extension AnyTransition {
    /// What replaces something fades in over its place, and what it replaces is gone at once. For states that
    /// take turns in one `ZStack(alignment: .top)`, such as the pages of a segmented switch.
    static var fadeIn: AnyTransition { .asymmetric(insertion: .opacity, removal: .identity) }
}
