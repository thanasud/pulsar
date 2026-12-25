import SwiftUI

/// Swaps a loading placeholder for its content with a one-way opacity fade.
///
/// The content fades in when `loaded` turns true; removal is instant so two
/// states never cross-fade over each other. Respects Reduce Motion via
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
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            } else {
                placeholder()
            }
        }
        .animation(NoopMotion.gated(StrandMotion.fade, reduced: reduceMotion), value: loaded)
    }
}
