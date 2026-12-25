#if os(iOS)
import SwiftUI
import StrandDesign

/// The dot on the header's coach button: pulses while a reply runs, filled when an answer or an unprompted
/// message is waiting to be seen. Its own leaf so only this dot follows `coach` while a reply streams.
struct ForgeCoachUnseenDot: View {
    @EnvironmentObject private var coach: AICoachEngine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var motion = NoopMotionState.shared
    @State private var pulse = false

    var body: some View {
        if coach.sending {
            Circle()
                .fill(ForgeColor.accent)
                .frame(width: 9, height: 9)
                .opacity(motion.poseStill(reduceMotion) ? 1 : (pulse ? 0.35 : 1))
                .overlay(Circle().strokeBorder(ForgeColor.canvas, lineWidth: 1.5))
                .offset(x: -2, y: 2)
                .onAppear {
                    guard !motion.poseStill(reduceMotion) else { return }
                    withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
                }
                .onDisappear { pulse = false }
        } else if coach.readyConversationId != nil {
            Circle()
                .fill(ForgeColor.accent)
                .frame(width: 9, height: 9)
                .overlay(Circle().strokeBorder(ForgeColor.canvas, lineWidth: 1.5))
                .offset(x: -2, y: 2)
        } else if coach.hasUnseenCoachMessage {
            Circle()
                .fill(ForgeColor.accent)
                .frame(width: 9, height: 9)
                .overlay(Circle().strokeBorder(ForgeColor.canvas, lineWidth: 1.5))
                .offset(x: -2, y: 2)
        }
    }
}

/// What the dot shows, spoken as the coach button's value: the button's own label replaces the labels inside it. A
/// modifier, so the page header does not follow `coach` itself.
struct ForgeCoachStatusValue: ViewModifier {
    @EnvironmentObject private var coach: AICoachEngine

    func body(content: Content) -> some View {
        content.accessibilityValue(status)
    }

    private var status: Text {
        if coach.sending {
            return Text(CoachThinkingLine.localizedLabel(phase: coach.phase, tool: coach.activeTool, asked: coach.liveTurnAsked))
        }
        if coach.readyConversationId != nil { return Text("Your answer is ready") }
        if coach.hasUnseenCoachMessage { return Text("New message from the coach") }
        return Text(verbatim: "")
    }
}
#endif
