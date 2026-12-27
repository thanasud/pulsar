#if os(iOS)
import StrandAnalytics
import StrandCore
import StrandDesign
import StrandTraining
import SwiftUI

/// What is still missing for the wearer's own race, on five axes. Reusable: give it a `RadarCard`, or read one with
/// `TrainingRadarCard.read`. The page keeps the value, since a view without content never starts its own read.
///
/// An axis without enough data stays empty and grey, never at zero. A need that is an assumption and a value that is
/// worked out say so in the list, not only in the picture.
///
/// Analysis migration required: no.
struct TrainingRadarCard: View {
    let card: RadarCard

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: card.headline)
                        .font(ForgeFont.headerTitle).foregroundStyle(ForgeColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    SettingsInfoButton(title: Text("What your race asks for"), text: Text(verbatim: card.info.paragraphs))
                }
                if let detail = card.detail {
                    Text(verbatim: detail).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            RadarShape(axes: card.axes)
                .frame(maxWidth: 260).aspectRatio(1.1, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true) // the list below says the same in words
            VStack(spacing: 12) { ForEach(card.axes) { row($0) } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard()
    }

    private func row(_ a: RadarCard.Axis) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) { name(a); Spacer(minLength: 12); value(a) }
                VStack(alignment: .leading, spacing: 2) { name(a); value(a) }
            }
            if let missing = a.missing {
                Text(verbatim: missing).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if a.estimate || a.assumedNeed {
                Text(verbatim: [a.estimate ? String(localized: "Your value is an estimate") : nil,
                                a.assumedNeed ? String(localized: "What the race needs is an assumption") : nil]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func name(_ a: RadarCard.Axis) -> some View {
        HStack(spacing: 6) {
            Circle().fill(a.isFocus ? ForgeColor.trainingAccent : a.ratio == nil ? ForgeColor.secondary.opacity(0.3) : ForgeColor.secondary)
                .frame(width: 8, height: 8).accessibilityHidden(true)
            Text(verbatim: a.name).font(ForgeFont.rowLabel).foregroundStyle(ForgeColor.text)
        }
    }

    @ViewBuilder private func value(_ a: RadarCard.Axis) -> some View {
        if let value = a.value { Text(verbatim: value).font(ForgeFont.body).foregroundStyle(ForgeColor.text) }
    }

    /// The radar of the plan's next race, or of `goalId`; nil when no race has a distance and a target time.
    @MainActor static func read(plan: StudioPlan, goalId: String? = nil, today: String, repo: Repository, maxHeartRate: Double, weightKg: Double?,
                                units: UnitSystem) async -> RadarCard? {
        guard let next = RadarRace.next(in: plan.goals, today: today, goalId: goalId), let store = await repo.storeHandle() else { return nil }
        let reader = repo.storeReader(store)
        return await Task.detached(priority: .userInitiated) {
            let picture = await SessionMeasures.radar(next.race, reader: reader, maxHeartRate: maxHeartRate, weightKg: weightKg,
                                                      setup: plan.setup, weeksLeft: next.weeksLeft)
            return RadarCard.make(picture, race: next.race, units: units)
        }.value
    }
}

/// Five spokes; the ring is what the race asks for. Two neighbours with a value are joined, an empty one leaves a gap.
private struct RadarShape: View {
    let axes: [RadarCard.Axis]

    var body: some View {
        Canvas { context, size in
            guard axes.count > 2 else { return }
            let center = CGPoint(x: size.width / 2, y: size.height * 0.53)
            // 1.25 is the farthest a value is drawn, so nothing leaves the picture.
            let unit = min(size.width, size.height) / 2 / 1.3
            func point(_ i: Int, _ r: Double) -> CGPoint {
                let angle = 2 * Double.pi * Double(i) / Double(axes.count) - .pi / 2
                return CGPoint(x: center.x + cos(angle) * unit * r, y: center.y + sin(angle) * unit * r)
            }
            func ring(_ r: Double) -> Path {
                var p = Path()
                p.addLines(axes.indices.map { point($0, r) }); p.closeSubpath()
                return p
            }
            for (i, axis) in axes.enumerated() {
                var spoke = Path(); spoke.move(to: center); spoke.addLine(to: point(i, 1))
                context.stroke(spoke, with: .color(ForgeColor.secondary.opacity(axis.ratio == nil ? 0.15 : 0.3)),
                               style: StrokeStyle(lineWidth: 1, dash: axis.ratio == nil ? [3, 3] : []))
            }
            context.stroke(ring(0.5), with: .color(ForgeColor.secondary.opacity(0.15)), lineWidth: 1)
            context.stroke(ring(1), with: .color(ForgeColor.secondary.opacity(0.6)), lineWidth: 1.5)

            func joined(_ ratio: (RadarCard.Axis) -> Double?) -> Path {
                var p = Path()
                for i in axes.indices {
                    let j = (i + 1) % axes.count
                    guard let a = ratio(axes[i]), let b = ratio(axes[j]) else { continue }
                    p.move(to: point(i, a)); p.addLine(to: point(j, b))
                }
                return p
            }
            if axes.allSatisfy({ $0.ratio != nil }) {
                var area = Path()
                area.addLines(axes.enumerated().map { point($0.offset, $0.element.ratio ?? 0) }); area.closeSubpath()
                context.fill(area, with: .color(ForgeColor.trainingAccent.opacity(0.14)))
            }
            context.stroke(joined { $0.before }, with: .color(ForgeColor.secondary), lineWidth: 1)
            context.stroke(joined { $0.ratio }, with: .color(ForgeColor.trainingAccent),
                           style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            for (i, axis) in axes.enumerated() {
                guard let r = axis.ratio else { continue }
                let c = point(i, r), s: CGFloat = axis.isFocus ? 7 : 4
                context.fill(Path(ellipseIn: CGRect(x: c.x - s, y: c.y - s, width: 2 * s, height: 2 * s)),
                             with: .color(ForgeColor.trainingAccent))
            }
        }
    }
}
#endif
