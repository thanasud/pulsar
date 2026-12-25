#if os(iOS)
import SwiftUI
import StrandCore
import StrandDesign

/// The dot on the header's coach button: pulses while a reply runs, filled when an answer or an unprompted
/// message is waiting to be seen. Its own leaf so only this dot follows `coach` while a reply streams.
struct ForgeCoachUnseenDot: View {
    @EnvironmentObject private var coach: AICoachEngine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        if coach.sending {
            Circle()
                .fill(ForgeColor.accent)
                .frame(width: 9, height: 9)
                .opacity(reduceMotion ? 1 : (pulse ? 0.35 : 1))
                .overlay(Circle().strokeBorder(ForgeColor.canvas, lineWidth: 1.5))
                .offset(x: -2, y: 2)
                .onAppear {
                    guard !reduceMotion else { return }
                    withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
                }
                .onDisappear { pulse = false }
                .accessibilityLabel(Text(LocalizedStringKey(CoachTurn.label(phase: coach.phase, asked: coach.liveTurnAsked, elapsed: 0))))
        } else if coach.readyConversationId != nil {
            Circle()
                .fill(ForgeColor.accent)
                .frame(width: 9, height: 9)
                .overlay(Circle().strokeBorder(ForgeColor.canvas, lineWidth: 1.5))
                .offset(x: -2, y: 2)
                .accessibilityLabel(Text("Your answer is ready"))
        } else if coach.hasUnseenCoachMessage {
            Circle()
                .fill(ForgeColor.accent)
                .frame(width: 9, height: 9)
                .overlay(Circle().strokeBorder(ForgeColor.canvas, lineWidth: 1.5))
                .offset(x: -2, y: 2)
                .accessibilityLabel(Text("New message from the coach"))
        }
    }
}
#endif
