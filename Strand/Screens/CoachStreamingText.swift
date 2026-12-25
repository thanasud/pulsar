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

    @State private var settledUTF16Length: Int = 0
    @State private var reveal: Double = 1

    var body: some View {
        if #available(iOS 18.0, macOS 15.0, *), animated {
            let total = max(1, text.utf16.count)
            let settledShare = min(1, max(0, Double(settledUTF16Length) / Double(total)))
            Text(text)
                .font(StrandFont.body)
                .foregroundStyle(StrandPalette.textPrimary)
                .textRenderer(CoachStreamRenderer(settledShare: settledShare, progress: reveal))
                .onChange(of: text) { oldValue, newValue in
                    if newValue.utf16.count > oldValue.utf16.count {
                        settledUTF16Length = oldValue.utf16.count
                        reveal = 0
                        withAnimation(.easeOut(duration: 0.45)) {
                            reveal = 1
                        }
                    } else {
                        settledUTF16Length = newValue.utf16.count
                        reveal = 1
                    }
                }
        } else {
            Text(text)
                .font(StrandFont.body)
                .foregroundStyle(StrandPalette.textPrimary)
        }
    }
}

/// Draws settled runs plainly with no copy or blur filter, and fades/lifts only the newly arrived slice.
@available(iOS 18.0, macOS 15.0, *)
private struct CoachStreamRenderer: TextRenderer, Animatable {
    /// Fraction of runs (0...1) already drawn before the last update.
    var settledShare: Double
    /// Animation progress (0...1) for the newly arrived slice.
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        let runs = Array(layout.flatMap { $0 }.flatMap { $0 })
        guard !runs.isEmpty else { return }
        let settledCount = Int((Double(runs.count) * settledShare).rounded(.down))
        let newCount = max(1, runs.count - settledCount)

        for (index, run) in runs.enumerated() {
            if index < settledCount || progress >= 1 {
                context.draw(run)
                continue
            }
            let offsetInNew = Double(index - settledCount) / Double(newCount)
            let localProgress = min(1, max(0, (progress - offsetInNew * 0.5) / 0.5))
            if localProgress >= 1 {
                context.draw(run)
                continue
            }
            var copy = context
            copy.opacity = localProgress
            copy.addFilter(.blur(radius: (1 - localProgress) * 3))
            copy.translateBy(x: 0, y: (1 - localProgress) * 4)
            copy.draw(run)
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
