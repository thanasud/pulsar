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
import StrandCore
import StrandDesign

/// Tracks the running head's character count so hiding half-arrived Markdown marks never moves the head backwards.
private final class CoachStreamHeadTracker {
    var head: Int = 0
    var lastRawLength: Int = 0

    func next(rawLength: Int, shownCount: Int) -> Int {
        if rawLength < lastRawLength {
            head = shownCount
        } else {
            head = max(head, shownCount)
        }
        lastRawLength = rawLength
        return head
    }
}

/// The in-flight assistant text. Parses streaming Markdown into plain styled runs and applies the per-word
/// settle where the OS supports it and the user hasn't asked for less motion.
struct CoachStreamingText: View {
    let text: String
    /// Reduce Motion is passed in rather than read here so the parent's single environment read governs the
    /// whole chat's motion policy.
    var animated: Bool = true

    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 17
    @State private var headTracker = CoachStreamHeadTracker()

    var body: some View {
        let lines = CoachReplyText.live(text)
        let rendered = buildText(from: lines)
        let shownCount = lines.reduce(0) { sum, line in
            sum + line.runs.reduce(0) { $0 + $1.string.count }
        } + max(0, lines.count - 1)
        let headCount = headTracker.next(rawLength: text.count, shownCount: shownCount)

        if #available(iOS 18.0, macOS 15.0, *), animated {
            rendered
                .lineSpacing(bodySize * 0.35)
                .foregroundStyle(StrandPalette.textPrimary)
                .textRenderer(CoachStreamRenderer(head: Double(headCount), total: Double(max(1, shownCount))))
                .animation(.easeOut(duration: 0.45), value: headCount)
        } else {
            rendered
                .lineSpacing(bodySize * 0.35)
                .foregroundStyle(StrandPalette.textPrimary)
        }
    }

    private func buildText(from lines: [CoachReplyText.Line]) -> Text {
        let baseFont = Font.system(size: bodySize, weight: .regular)
        let boldFont = Font.system(size: bodySize, weight: .semibold)
        // Verbatim: an empty key is looked up in the whole text table every time the line is measured.
        var combined = Text(verbatim: "")
        for (lineIdx, line) in lines.enumerated() {
            if lineIdx > 0 {
                // An empty line is only as high as the finished reply's gap between paragraphs, so nothing moves
                // when the last word is in.
                let size: CGFloat = lines[lineIdx - 1].runs.isEmpty ? 4 : bodySize
                combined = combined + Text(verbatim: "\n").font(.system(size: size))
            }
            for run in line.runs {
                let font = (run.style == .bold || run.style == .heading) ? boldFont : baseFont
                combined = combined + Text(run.string).font(font)
            }
        }
        return combined
    }
}

/// Writes the reply out behind a moving head. What the head has passed is drawn plainly, with no copy and no
/// blur; only the few glyphs in front of it fade in. The head follows the text with one continuous animation, so
/// words that arrive every few hundredths of a second join the movement instead of restarting it.
@available(iOS 18.0, macOS 15.0, *)
private struct CoachStreamRenderer: TextRenderer, Animatable {
    /// How far the reply is written out, in shown characters. Animated towards `total`.
    var head: Double
    /// Shown characters in the text now.
    let total: Double

    /// The most glyphs that may still wait for the head.
    private static let longestTrail: Double = 90
    /// Glyphs that are fading in at once.
    private static let window = 12.0

    var animatableData: Double {
        get { head }
        set { head = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        var glyphCount = 0
        for line in layout {
            for run in line {
                glyphCount += run.count
            }
        }
        guard glyphCount > 0 else { return }
        // Glyphs and characters are not one to one (Thai marks), so the head is a share of the text.
        // A fast reply outruns the head; it never trails by more than about two lines, or the page would stand empty.
        let edge = max(Double(glyphCount) * min(1, head / max(1, total)), Double(glyphCount) - Self.longestTrail)
        // The fading part shrinks to nothing at the end, so a finished text is fully drawn.
        let window = min(Self.window, Double(glyphCount) - edge)

        var index = 0
        for line in layout {
            for run in line {
                for glyph in run {
                    let ahead = Double(index) - edge
                    index += 1
                    if ahead < 0 || window <= 0 {
                        context.draw(glyph)
                        continue
                    }
                    let progress = 1 - ahead / window
                    guard progress > 0 else { return }
                    var copy = context
                    copy.opacity = progress
                    copy.translateBy(x: 0, y: (1 - progress) * 4)
                    copy.draw(glyph)
                }
            }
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
