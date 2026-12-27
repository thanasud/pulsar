#if os(iOS)
import SwiftUI
import StrandAnalytics
import StrandDesign
import WhoopStore

/// The small picture at the foot of a Today tile, in the place of the thirty-day line: what the figure over it is
/// measured against. Android's twin is `ForgeTileFoot.kt`; both draw the same shapes from the same values.
enum ForgeTileFoot {
    /// The day against its goal, 0 to 1. Only for a tile that has a goal.
    case share(Double)
    /// The day's burn in its parts, against a usual day where one is known.
    case energy(ForgeEnergyParts)
    /// A session's time in the heart-rate zones, percent per zone, light to hard.
    case zones([Double])
    /// Seven days, oldest first, with the goal as a line where there is one.
    case days([Double?], goal: Double?)
}

/// The parts of a day's burn, in the order every energy picture draws them.
struct ForgeEnergyParts {
    let resting: Double
    let everyday: Double
    let active: Double
    let usual: Double?

    /// Nil until the day has both parts; a bar of one part would claim the other is nothing.
    init?(_ summary: DailyEnergySummary?, usual: Double?) {
        guard let summary, let resting = summary.basalBurnedSoFar, let active = summary.activeBurnedSoFar,
              resting + active > 0 else { return nil }
        self.resting = resting
        everyday = max(0, summary.everydayBurnedSoFar ?? 0)
        self.active = active
        self.usual = usual.flatMap { $0 > 0 ? $0 : nil }
    }

    var total: Double { resting + everyday + active }
    /// What the whole width stands for: a usual day, or today once it has passed one.
    var scale: Double { max(total, usual ?? 0) }
}

extension ForgeTileFoot {
    /// Drawn at the height the tile keeps for its line.
    @ViewBuilder func view(tint: Color, height: CGFloat) -> some View {
        switch self {
        case .share(let share): ForgeTileShareBar(share: share, tint: tint, height: 6)
        case .energy(let parts): ForgeEnergyBar(parts: parts, height: 8)
        case .zones(let percents): ForgeZoneStrip(percents: percents, height: 6)
        case .days(let values, let goal): ForgeSmallDayBars(values: values, goal: goal, tint: tint, height: height)
        }
    }
}

/// A flat bar filled to a share of its width.
struct ForgeTileShareBar: View {
    let share: Double
    let tint: Color
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            let part = min(1, max(0, share.isFinite ? share : 0))
            ZStack(alignment: .leading) {
                Capsule().fill(ForgeColor.fill)
                if part > 0 { Capsule().fill(tint).frame(width: max(height, geo.size.width * part)) }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Resting, everyday and active burn end to end. The whole width is a usual day, so how far the day has come is seen
/// from the bar alone; past a usual day the bar is full and a mark shows where that day ended.
struct ForgeEnergyBar: View {
    let parts: ForgeEnergyParts
    var height: CGFloat = 10

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, scale = max(parts.scale, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(ForgeColor.fill)
                HStack(spacing: 0) {
                    Rectangle().fill(StrandPalette.forgeEnergyResting).frame(width: w * parts.resting / scale)
                    if parts.everyday > 0 {
                        Rectangle().fill(StrandPalette.forgeEnergyEveryday).frame(width: w * parts.everyday / scale)
                    }
                    Rectangle().fill(StrandPalette.forgeEnergyActive).frame(width: w * parts.active / scale)
                }
                .clipShape(Capsule())
                if let usual = parts.usual, parts.total > usual {
                    Rectangle().fill(ForgeColor.text).frame(width: 2, height: height + 6)
                        .offset(x: w * usual / scale - 1)
                }
            }
            .frame(height: height)
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A session's zones as one strip, without names: the full card carries those.
struct ForgeZoneStrip: View {
    let percents: [Double]
    var height: CGFloat = 6

    var body: some View {
        let shown = percents.enumerated().filter { $0.element > 0 }
        let total = max(shown.map(\.element).reduce(0, +), 1)
        GeometryReader { geo in
            let w = max(0, geo.size.width - 2 * CGFloat(max(shown.count - 1, 0)))
            HStack(spacing: 2) {
                ForEach(shown, id: \.offset) { zone in
                    Capsule().fill(StrandPalette.hrZoneColor(zone.offset + 1)).frame(width: max(2, w * zone.element / total))
                }
            }
        }
        .frame(height: height)
        .clipped()
        .accessibilityHidden(true)
    }
}

/// Seven small bars, today solid, with a dashed goal line. A day without a value keeps its place as a flat mark.
struct ForgeSmallDayBars: View {
    let values: [Double?]
    let goal: Double?
    let tint: Color
    let height: CGFloat

    var body: some View {
        let top = max(values.compactMap { $0 }.max() ?? 0, goal ?? 0)
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(Array(values.enumerated()), id: \.offset) { i, value in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill((value ?? 0) > 0 ? tint.opacity(i == values.count - 1 ? 1 : 0.45) : ForgeColor.fill)
                    .frame(height: top > 0 ? max(2, height * min(1, (value ?? 0) / top)) : 2)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: height, alignment: .bottom)
        .overlay(alignment: .bottom) {
            if let goal, goal > 0, top > 0 { ForgeGoalRule().offset(y: -height * goal / top) }
        }
        .accessibilityHidden(true)
    }
}

/// The dashed line a goal is drawn as.
struct ForgeGoalRule: View {
    var body: some View {
        GeometryReader { geo in
            Path { p in
                p.move(to: CGPoint(x: 0, y: 0.5))
                p.addLine(to: CGPoint(x: geo.size.width, y: 0.5))
            }
            .stroke(ForgeColor.secondary, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
        .frame(height: 1)
    }
}
#endif
