#if os(iOS)
import SwiftUI
import StrandAnalytics
import StrandDesign

/// The badges earned since the wearer last looked, in one window when the app opens (`SelfOpeningWindows`).
struct NewBadges: Identifiable {
    /// The newest first.
    let badges: [GoalMotivation.Badge]
    var id: String { badges.map(\.id).joined(separator: ",") }
}

/// One badge stands large with what earned it and the next one ahead; several share the window.
struct ForgeBadgeCelebration: View {
    let new: NewBadges
    let seeAll: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var shown = false

    /// The medals one window has room for; the rest is a number.
    private static let most = 9

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 20) {
                    Text(new.badges.count == 1 ? String(localized: "New badge") : String(localized: "\(new.badges.count) new badges"))
                        .font(ForgeFont.headerTitle).foregroundStyle(ForgeColor.text)
                        .accessibilityAddTraits(.isHeader)
                    if new.badges.count == 1, let badge = new.badges.first { single(badge) } else { several }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.top, 28)
                .padding(.bottom, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 4) {
                Button { dismiss() } label: {
                    Text("Nice").font(.headline).foregroundStyle(ForgeColor.onAccent)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(ForgeColor.accent, in: .capsule)
                }
                Button(action: seeAll) {
                    Text("See all badges").font(.subheadline.weight(.semibold)).foregroundStyle(ForgeColor.text)
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
        }
        .presentationDetents(new.badges.count > 3 || dynamicTypeSize.isAccessibilitySize ? [.large] : new.badges.count == 1 ? [.fraction(0.72), .large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .solidSheet()
        .sensoryFeedback(.success, trigger: shown)
        .onAppear { shown = true }
    }

    private func single(_ badge: GoalMotivation.Badge) -> some View {
        VStack(spacing: 14) {
            BadgeArrivalView(
                earnedName: badge.earnedArtName,
                aheadName: badge.aheadArtName,
                size: 190,
                tint: badge.family.tint(appleColors: true),
                label: badge.special == nil ? badge.shortValue : nil,
                plaqueY: badge.family.plaqueY
            )
            .padding(.vertical, 22)
            Text(badge.title).font(ForgeFont.section).foregroundStyle(ForgeColor.text).multilineTextAlignment(.center)
            if let rule = badge.special?.rule {
                Text(rule).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary).multilineTextAlignment(.center)
            }
            if let next = GoalTrackingStore.shared.motivation?.next(in: badge.family) {
                Text("Next: \(next.badge.title)").font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var several: some View {
        VStack(spacing: 18) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 3), spacing: 20) {
                ForEach(Array(new.badges.prefix(Self.most).enumerated()), id: \.element.id) { index, badge in
                    BadgeMedal(badge: badge, diameter: 96)
                        .scaleEffect(shown || reduceMotion ? 1 : 0.5)
                        .opacity(shown ? 1 : 0)
                        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.5, bounce: 0.4).delay(Double(index) * 0.07), value: shown)
                }
            }
            if new.badges.count > Self.most {
                Text("and \(new.badges.count - Self.most) more").font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
            }
        }
    }
}

/// One-shot celebration arrival shared by goal and food badges: transform and opacity only, with no looping timers.
struct BadgeArrivalView: View {
    let earnedName: String
    let aheadName: String
    let size: CGFloat
    let tint: Color
    var label: String? = nil
    var plaqueY: CGFloat = 191.0 / 240.0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var aheadIn = false
    @State private var earnedIn = false
    @State private var haloIn = false
    @State private var pressed = false
    @State private var tapTick = 0
    @State private var replayTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            BadgeHalo(size: size, tint: tint)
                .scaleEffect(haloIn || reduceMotion ? 1 : 0.88)
                .opacity(haloIn || reduceMotion ? 0.9 : 0)
            ZStack {
                if !reduceMotion {
                    ForgeBadgeArt(name: aheadName, size: size, label: label, earned: false, plaqueY: plaqueY)
                        .opacity(aheadIn ? 1 : 0)
                }
                ForgeBadgeArt(name: earnedName, size: size, label: label, earned: true, plaqueY: plaqueY)
                    .opacity(earnedIn ? 1 : 0)
            }
            .scaleEffect(aheadIn || reduceMotion ? 1 : 0.84)
            .offset(y: aheadIn || reduceMotion ? 0 : 18)
            .scaleEffect(pressed && !reduceMotion ? 0.96 : 1)
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .onTapGesture(perform: replay)
        .sensoryFeedback(.impact(weight: .light), trigger: tapTick)
        .onAppear(perform: playArrival)
        .onDisappear { replayTask?.cancel() }
        .accessibilityHidden(true)
    }

    private func playArrival() {
        if reduceMotion {
            aheadIn = true
            haloIn = true
            earnedIn = false
            withAnimation(.easeOut(duration: 0.22)) { earnedIn = true }
            return
        }
        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) {
            aheadIn = false
            earnedIn = false
            haloIn = false
        }
        replayTask?.cancel()
        replayTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled else { return }
            withAnimation(.spring(duration: 0.55, bounce: 0.25)) { aheadIn = true }
            withAnimation(.easeOut(duration: 0.4).delay(0.3)) { earnedIn = true }
            withAnimation(.easeOut(duration: 0.7)) { haloIn = true }
        }
    }

    private func replay() {
        tapTick += 1
        replayTask?.cancel()
        if reduceMotion {
            playArrival()
            return
        }
        withAnimation(.easeOut(duration: 0.12)) { pressed = true }
        replayTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.spring(duration: 0.3, bounce: 0.3)) { pressed = false }
            playArrival()
        }
    }
}

/// Thin arcs and small four-pointed glints that open once behind the medal and stay.
private struct BadgeHalo: View {
    let size: CGFloat
    let tint: Color

    private static let glints: [(x: CGFloat, y: CGFloat, s: CGFloat, opacity: Double)] = [
        (-0.46, -0.34, 0.065, 0.9),
        (0.45, -0.38, 0.055, 0.8),
        (0.56, 0.12, 0.045, 0.7),
        (-0.54, 0.26, 0.05, 0.75),
        (0.32, 0.50, 0.04, 0.65),
    ]

    var body: some View {
        ZStack {
            Circle().trim(from: 0.08, to: 0.44)
                .stroke(tint.opacity(0.45), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                .frame(width: size * 1.12, height: size * 1.12)
                .rotationEffect(.degrees(-130))
            Circle().trim(from: 0.04, to: 0.34)
                .stroke(tint.opacity(0.32), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                .frame(width: size * 1.26, height: size * 1.26)
                .rotationEffect(.degrees(18))
            Circle().trim(from: 0.0, to: 0.22)
                .stroke(tint.opacity(0.24), style: StrokeStyle(lineWidth: 1.0, lineCap: .round))
                .frame(width: size * 1.38, height: size * 1.38)
                .rotationEffect(.degrees(145))
            ForEach(Array(Self.glints.enumerated()), id: \.offset) { _, g in
                FourPointStar()
                    .fill(tint.opacity(g.opacity))
                    .frame(width: size * g.s, height: size * g.s)
                    .offset(x: size * g.x, y: size * g.y)
            }
        }
        .frame(width: size * 1.4, height: size * 1.4)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct FourPointStar: Shape {
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        let k = r * 0.22
        var path = Path()
        path.move(to: CGPoint(x: c.x, y: c.y - r))
        path.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + k, y: c.y - k))
        path.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x + k, y: c.y + k))
        path.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - k, y: c.y + k))
        path.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x - k, y: c.y - k))
        path.closeSubpath()
        return path
    }
}
#endif
