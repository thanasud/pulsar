//  CoachStreamingText.swift
//  NOOP · The coach's reply as it arrives — words settling in instead of text jumping onto the screen.
//
//  A streamed reply used to grow by re-laying-out a longer and longer string, which reads as flicker
//  rather than as someone writing. This renders the in-flight text so each word fades up from a blur as it
//  lands, then holds still.
//
//  Two deliberate limits, both structural rather than stylistic:
//
//  • It runs on plain `Text`. The finished reply is rendered by MarkdownUI (`Markdown(...)`), and a
//    `TextRenderer` only attaches to `Text` — so the CHAT shows this while `sending`, then swaps to the
//    real Markdown view (lists, bold, headings) the moment the reply completes. The swap is invisible
//    because both use the same font and insets.
//  • `TextRenderer` is iOS 18 / macOS 15. Below that — and whenever Reduce Motion is on — `CoachStreamingText`
//    simply renders the text, no effect. Nothing is load-bearing: the words are all there either way.

import SwiftUI
import StrandDesign

/// The in-flight assistant text. Applies the per-word settle where the OS supports it and the user hasn't
/// asked for less motion; otherwise it is a plain `Text` with the same typography.
struct CoachStreamingText: View {
    let text: String
    /// Reduce Motion is passed in rather than read here so the parent's single environment read governs the
    /// whole chat's motion policy.
    var animated: Bool = true

    var body: some View {
        if #available(iOS 18.0, macOS 15.0, *), animated {
            Text(text)
                .font(StrandFont.body)
                .foregroundStyle(StrandPalette.textPrimary)
                .textRenderer(CoachStreamRenderer(head: Double(text.count), total: Double(text.count)))
                .animation(.easeOut(duration: 0.45), value: text.count)
        } else {
            Text(text)
                .font(StrandFont.body)
                .foregroundStyle(StrandPalette.textPrimary)
        }
    }
}

/// Writes the reply out behind a moving head. What the head has passed is drawn plainly, with no copy and no
/// blur; only the few glyphs in front of it fade in. The head follows the text with one continuous animation, so
/// words that arrive every few hundredths of a second join the movement instead of restarting it.
@available(iOS 18.0, macOS 15.0, *)
private struct CoachStreamRenderer: TextRenderer, Animatable {
    /// How far the reply is written out, in characters. Animated towards `total`.
    var head: Double
    /// Characters in the text now.
    let total: Double

    /// Glyphs that are fading in at once.
    private static let window = 12.0

    var animatableData: Double {
        get { head }
        set { head = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        let glyphs = Array(layout.flatMap { $0 }.flatMap { $0 })
        guard !glyphs.isEmpty else { return }
        // Glyphs and characters are not one to one (Thai marks), so the head is a share of the text.
        let edge = Double(glyphs.count) * min(1, head / max(1, total))
        // The fading part shrinks to nothing at the end, so a finished text is fully drawn.
        let window = min(Self.window, Double(glyphs.count) - edge)

        for (index, glyph) in glyphs.enumerated() {
            let ahead = Double(index) - edge
            if ahead < 0 || window <= 0 {
                context.draw(glyph)
                continue
            }
            let progress = 1 - ahead / window
            guard progress > 0 else { break }
            var copy = context
            copy.opacity = progress
            copy.addFilter(.blur(radius: (1 - progress) * 3))
            copy.translateBy(x: 0, y: (1 - progress) * 4)
            copy.draw(glyph)
        }
    }
}

/// The write head: a slim caret that blinks at the end of an in-flight reply. Shown alongside the streaming
/// text on systems without `TextRenderer`, where it is the only "still writing" cue the bubble has.
struct CoachStreamCaret: View {
    var animated: Bool = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var motion = NoopMotionState.shared

    /// Half a blink: the caret goes dim and bright again over twice this.
    private static let blinkPeriod: Double = 0.6

    private var shouldAnimate: Bool { animated && !motion.poseStill(reduceMotion) }

    var body: some View {
        // Taken from the CLOCK, like the sync pulse (#48): a `repeatForever` blink has to be started by a
        // state change and is dropped when the view leaves the render tree, so a caret that says "still
        // writing" could freeze while the reply went on arriving — the one cue the bubble has, stuck.
        if shouldAnimate {
            TimelineView(.animation(minimumInterval: StrandMotion.clockFrameInterval)) { context in
                caret(opacity: 0.15 + 0.85 * StrandMotion.breathPhase(at: context.date,
                                                                      period: Self.blinkPeriod))
            }
        } else {
            caret(opacity: 1)
        }
    }

    private func caret(opacity: Double) -> some View {
        RoundedRectangle(cornerRadius: 1, style: .continuous)
            .fill(StrandPalette.accent)
            .frame(width: 2, height: 15)
            .opacity(opacity)
            .accessibilityHidden(true)
    }
}
