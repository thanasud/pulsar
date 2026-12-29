import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The part of its time axis a graph shows while it is pinched (owner, 2026-12-29). One place for the gestures and for
/// the rule when a window is the graph's own again, so no two graphs answer a pinch differently.
public enum ChartZoom {
    /// What to keep after a gesture: nil once the window is the graph's own (`home`) again. A window wider than `home` is
    /// kept as well: the full-day page dropped it on reaching its three days and jumped back to one.
    public static func kept(_ window: ClosedRange<Date>, home: ClosedRange<Date>) -> ClosedRange<Date>? {
        let slack = home.upperBound.timeIntervalSince(home.lowerBound) * 0.005
        let same = abs(window.lowerBound.timeIntervalSince(home.lowerBound)) <= slack
            && abs(window.upperBound.timeIntervalSince(home.upperBound)) <= slack
        return same ? nil : window
    }
}

public extension View {
    /// Pinch to zoom about the fingers, drag sideways to move once zoomed, double tap to go back.
    ///
    /// `window` is what the graph draws, nil for its own span `home`. `bounds` is how far it can be pinched out or moved
    /// (`home` when nil). `held` is true while a resting finger reads values, so the graph does not slide under it.
    func chartZoom(_ window: Binding<ClosedRange<Date>?>, home: ClosedRange<Date>, bounds: ClosedRange<Date>? = nil,
                   minSpan: TimeInterval, held: Bool = false, enabled: Bool = true) -> some View {
        modifier(ChartZoomModifier(window: window, home: home, bounds: bounds ?? home, minSpan: minSpan, held: held,
                                   enabled: enabled))
    }
}

#if os(iOS)
public extension View {
    /// A drag moves a pinched graph or scrolls the page, so a finger reads a value after resting on the graph for a moment.
    /// `at` gets the finger's x, nil when it lifts; `reading` tells `chartZoom` to hold still.
    func chartHoldToRead(_ enabled: Bool, reading: Binding<Bool>, at: @escaping (CGFloat?) -> Void) -> some View {
        modifier(ChartHoldModifier(on: enabled, reading: reading, at: at))
    }
}

private struct ChartHoldModifier: ViewModifier {
    let on: Bool
    @Binding var reading: Bool
    let at: (CGFloat?) -> Void
    @State private var down = false

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(HoldPress(on: on, moved: moved))
        } else {
            content.simultaneousGesture(hold, including: on ? .all : .subviews)
        }
    }

    private var hold: some Gesture {
        LongPressGesture(minimumDuration: 0.25, maximumDistance: 8)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
            .onChanged { value in
                if case .second(true, let drag?) = value { moved(drag.location.x) }
            }
            .onEnded { _ in moved(nil) }
    }

    private func moved(_ x: CGFloat?) {
        if down != (x != nil) {
            down = x != nil
            reading = down
            if down { StrandHaptic.selection.play() }
        }
        // Not animated: an animated step makes the value lag the finger and redraws the line (#104).
        var plain = Transaction()
        plain.disablesAnimations = true
        withTransaction(plain) { at(x) }
    }
}

/// From iOS 18 on SwiftUI's hold and drag keeps the page from scrolling even when the finger never rested.
@available(iOS 18.0, *)
private struct HoldPress: UIGestureRecognizerRepresentable {
    let on: Bool
    let moved: (CGFloat?) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            !(other is UIPanGestureRecognizer)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = 0.25
        press.allowableMovement = 8
        press.delegate = context.coordinator
        press.isEnabled = on
        return press
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        if recognizer.isEnabled != on { recognizer.isEnabled = on }
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed: moved(context.converter.localLocation.x)
        default: moved(nil)
        }
    }
}
#endif

private struct ChartZoomModifier: ViewModifier {
    @Binding var window: ClosedRange<Date>?
    let home: ClosedRange<Date>
    let bounds: ClosedRange<Date>
    let minSpan: TimeInterval
    let held: Bool
    let enabled: Bool

    @State private var width: CGFloat = 1
    /// The window a gesture began on: every step is worked out from there instead of adding up.
    @State private var pinchFrom: ClosedRange<Date>?
    @State private var dragFrom: (window: ClosedRange<Date>, x: CGFloat)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var current: ClosedRange<Date> { window ?? home }
    private var canMove: Bool { window != nil || bounds.lowerBound < home.lowerBound || bounds.upperBound > home.upperBound }

    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            content
                .background(GeometryReader { geo in
                    Color.clear.onAppear { width = max(1, geo.size.width) }
                        .onChangeCompat(of: geo.size.width) { width = max(1, $0) }
                })
                #if !os(macOS)
                .simultaneousGesture(pinch)
                #endif
                .modifier(SidewaysDrag(on: canMove && !held, moved: { by, _ in moved(by) }, ended: { dragFrom = nil }))
                .highPriorityGesture(TapGesture(count: 2).onEnded {
                    withAnimation(NoopMotion.gated(StrandMotion.interactive, reduced: reduceMotion)) { window = nil }
                }, including: window != nil ? .all : .subviews)
        } else {
            content
        }
    }

    #if !os(macOS)
    private var pinch: some Gesture {
        magnification
            .onChanged { value in
                let from = pinchFrom ?? current
                if pinchFrom == nil { pinchFrom = from }
                window = ChartZoom.kept(OverviewHRChart.zoomed(from, scale: value.scale, anchorFraction: value.at,
                                                               bounds: bounds, minSpan: minSpan), home: home)
            }
            .onEnded { _ in
                pinchFrom = nil
                // The finger still down goes on from here, not from where it stood before the pinch.
                dragFrom = nil
            }
    }

    private struct Pinch: Equatable { let scale, at: Double }

    private var magnification: AnyGesture<Pinch> {
        #if os(iOS)
        if #available(iOS 17.0, *) {
            return AnyGesture(MagnifyGesture().map { Pinch(scale: Double($0.magnification), at: Double($0.startAnchor.x)) })
        }
        return AnyGesture(MagnificationGesture().map { Pinch(scale: Double($0), at: 0.5) })
        #else
        return AnyGesture(TapGesture().map { Pinch(scale: 1, at: 0.5) })
        #endif
    }
    #endif

    /// `x` is how far the finger went sideways since it touched down.
    private func moved(_ x: CGFloat) {
        guard pinchFrom == nil else { dragFrom = nil; return }
        let from = dragFrom ?? (current, x)
        if dragFrom == nil { dragFrom = from }
        let span = from.window.upperBound.timeIntervalSince(from.window.lowerBound)
        window = ChartZoom.kept(OverviewHRChart.panned(from.window, deltaSeconds: -Double((x - from.x) / width) * span,
                                                       bounds: bounds), home: home)
    }
}

/// A drag that sets off sideways, so the page still scrolls when a finger moves up or down over the graph. It begins 10 pt
/// in, past the 8 pt a finger may move while it is held to read.
struct SidewaysDrag: ViewModifier {
    let on: Bool
    /// How far the finger went since it touched down, and where it is.
    let moved: (_ by: CGFloat, _ x: CGFloat) -> Void
    let ended: () -> Void
    @State private var sideways = false

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *) {
            content.gesture(SidewaysPan(on: on, moved: moved, ended: ended))
        } else {
            content.simultaneousGesture(drag, including: on ? .all : .subviews)
        }
        #else
        content.simultaneousGesture(drag, including: on ? .all : .subviews)
        #endif
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                sideways = sideways || abs(value.translation.width) > abs(value.translation.height) * 1.2
                if sideways { moved(value.translation.width, value.location.x) }
            }
            .onEnded { _ in
                sideways = false
                ended()
            }
    }
}

#if os(iOS)
/// From iOS 18 on a SwiftUI drag takes the finger from the page whichever way it moves; UIKit's asks first.
@available(iOS 18.0, *)
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    let on: Bool
    let moved: (_ by: CGFloat, _ x: CGFloat) -> Void
    let ended: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.x) > abs(speed.y) * 1.2
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            !(other is UIPanGestureRecognizer) && !(other is UILongPressGestureRecognizer)
        }

        /// The swipe that leaves a page starts anywhere on it (iOS 26): on a graph that can move, the graph comes first.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && !(other.view is UIScrollView)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.isEnabled = on
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        if recognizer.isEnabled != on { recognizer.isEnabled = on }
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed: moved(recognizer.translation(in: recognizer.view).x, context.converter.localLocation.x)
        default: ended()
        }
    }
}
#endif
