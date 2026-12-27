#if os(iOS)
import SwiftUI
import StrandDesign

/// A goal on Today: its symbol and name with the state as a quiet word, where it stands with what is left, and under it
/// the goal in its own shape over the full width with both ends named (review 2026-12-23). A weight on its way from 210
/// to 190 kg is not a share of a circle, so no goal is drawn as a ring any more. What is drawn and said comes from
/// `GoalTodayShape`, which Android's card reads too.
struct ForgeGoalShapeRow: View {
    let icon: String
    let tint: Color
    /// The colour of what is done; quieter than `tint` where the period can no longer be reached.
    let fill: Color
    let title: String
    let style: GoalStatusStyle
    /// Nil for a goal that only has a next step to say.
    let shape: GoalTodayShape?
    let caption: String?

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) { name; state }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    name
                    Spacer(minLength: 4)
                    state
                }
            }
            if shape?.figure != nil || caption != nil {
                VStack(alignment: .leading, spacing: 2) {
                    if let figure = shape?.figure {
                        Text(verbatim: figure)
                            .font(ForgeFont.figure(22))
                            .foregroundStyle(ForgeColor.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let caption {
                        Text(verbatim: caption)
                            .font(ForgeFont.caption)
                            .foregroundStyle(ForgeColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let shape { ForgeGoalPicture(shape: shape, tint: fill) }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var name: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon)
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(tint)
                .frame(minWidth: 22)
                .accessibilityHidden(true)
            Text(verbatim: title)
                .font(ForgeFont.rowLabel)
                .foregroundStyle(ForgeColor.text)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
    }

    private var state: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: style.symbol)
                .font(.system(.caption2, weight: .bold))
                .foregroundStyle(style.foreground)
                .accessibilityHidden(true)
            Text(verbatim: style.wordText)
                .font(ForgeFont.caption)
                .foregroundStyle(ForgeColor.secondary)
        }
        .layoutPriority(1)
    }
}

/// A goal's own shape with the words that stand at its ends. Drawn for the eye; the row says the same in words.
struct ForgeGoalPicture: View {
    let shape: GoalTodayShape
    let tint: Color

    private var quiet: Color { ForgeColor.tertiary.opacity(0.3) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            picture.accessibilityHidden(true)
            if shape.start != nil || shape.end != nil {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let start = shape.start { Text(verbatim: start) }
                    Spacer(minLength: 8)
                    if let end = shape.end { Text(verbatim: end).multilineTextAlignment(.trailing) }
                }
                .font(ForgeFont.axis.monospacedDigit())
                .foregroundStyle(ForgeColor.secondary)
            }
        }
    }

    @ViewBuilder
    private var picture: some View {
        switch shape.kind {
        case .track: track
        case .way: way
        case .days: days
        case .weeks: weeks
        case .columns: columns
        case .band: band
        }
    }

    private var track: some View {
        Canvas { context, size in
            let pieces = max(1, shape.segments ?? 1)
            let gap: CGFloat = 3
            let width = (size.width - gap * CGFloat(pieces - 1)) / CGFloat(pieces)
            let done = CGFloat(shape.fraction ?? 0) * CGFloat(pieces)
            for index in 0..<pieces {
                let rect = CGRect(x: CGFloat(index) * (width + gap), y: 0, width: width, height: size.height)
                let path = Path(roundedRect: rect, cornerRadius: size.height / 2)
                context.fill(path, with: .color(quiet))
                let share = min(1, max(0, done - CGFloat(index)))
                guard share > 0 else { continue }
                var clipped = context
                clipped.clip(to: path)
                clipped.fill(Path(CGRect(x: rect.minX, y: 0, width: width * share, height: size.height)), with: .color(tint))
            }
        }
        .frame(height: 8)
    }

    private var way: some View {
        Canvas { context, size in
            let mid = size.height / 2, left: CGFloat = 7, right = size.width - 7
            func at(_ share: Double) -> CGFloat { left + (right - left) * CGFloat(min(1, max(0, share))) }
            func line(_ from: CGFloat, _ to: CGFloat) -> Path {
                Path { $0.move(to: CGPoint(x: from, y: mid)); $0.addLine(to: CGPoint(x: to, y: mid)) }
            }
            let stroke = StrokeStyle(lineWidth: 4, lineCap: .round)
            context.stroke(line(left, right), with: .color(quiet), style: stroke)
            let here = at(shape.fraction ?? 0)
            if shape.fraction != nil { context.stroke(line(left, here), with: .color(tint), style: stroke) }
            for mark in shape.marks where at(mark) > here {
                context.fill(Path(ellipseIn: CGRect(x: at(mark) - 2, y: mid - 2, width: 4, height: 4)),
                             with: .color(ForgeColor.tertiary))
            }
            context.fill(Path(ellipseIn: CGRect(x: right - 5, y: mid - 5, width: 10, height: 10)), with: .color(ForgeColor.card))
            context.stroke(Path(ellipseIn: CGRect(x: right - 5, y: mid - 5, width: 10, height: 10)),
                           with: .color(ForgeColor.secondary), lineWidth: 1.5)
            if shape.fraction != nil {
                context.fill(Path(ellipseIn: CGRect(x: here - 6, y: mid - 6, width: 12, height: 12)), with: .color(tint))
            }
        }
        .frame(height: 16)
    }

    private var days: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(shape.states.enumerated()), id: \.offset) { index, raw in
                VStack(spacing: 3) {
                    dayDot(GoalDayState(rawValue: raw) ?? .noData).frame(width: 14, height: 14)
                    if index < shape.labels.count { dayLabel(shape.labels[index]) }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func dayLabel(_ text: String) -> some View {
        Text(verbatim: text).font(ForgeFont.axis).foregroundStyle(ForgeColor.secondary).lineLimit(1)
    }

    @ViewBuilder
    private func dayDot(_ state: GoalDayState) -> some View {
        switch state {
        case .met, .todayMet: Circle().fill(tint)
        case .today: Circle().strokeBorder(ForgeColor.text, lineWidth: 1.5)
        case .missed: Circle().strokeBorder(ForgeColor.tertiary, lineWidth: 1.5)
        case .rest: Capsule().fill(ForgeColor.tertiary).frame(width: 8, height: 2)
        case .future, .noData:
            Circle().strokeBorder(ForgeColor.tertiary.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
        }
    }

    private var weeks: some View {
        HStack(spacing: 6) {
            ForEach(Array(shape.states.enumerated()), id: \.offset) { _, raw in
                weekPart(raw).frame(maxWidth: .infinity).frame(height: 8)
            }
        }
    }

    @ViewBuilder
    private func weekPart(_ raw: String) -> some View {
        switch raw {
        case "achieved": Capsule().fill(tint)
        case "almost": Capsule().fill(tint.opacity(0.45))
        case "missed": Capsule().fill(quiet)
        default: Capsule().strokeBorder(ForgeColor.tertiary.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
        }
    }

    private var columns: some View {
        VStack(spacing: 4) {
            Canvas { context, size in
                let count = max(1, shape.columns.count)
                let gap: CGFloat = count > 14 ? 2 : 4
                // A handful of runs reads as columns, not as blocks across the card.
                let room = (size.width - gap * CGFloat(count - 1)) / CGFloat(count)
                let width = shape.labels.isEmpty ? min(24, room) : room
                for (index, share) in shape.columns.enumerated() {
                    let x = CGFloat(index) * (room + gap) + (room - width) / 2
                    let height = share.map { max(3, size.height * CGFloat($0)) } ?? 2
                    let rect = CGRect(x: x, y: size.height - height, width: width, height: height)
                    let met = index < shape.met.count && shape.met[index]
                    context.fill(Path(roundedRect: rect, cornerRadius: min(3, width / 2)),
                                 with: .color(share == nil ? quiet : met ? tint : tint.opacity(0.4)))
                }
                if let line = shape.line {
                    let y = size.height * CGFloat(1 - line)
                    context.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: size.width, y: y)) },
                                   with: .color(ForgeColor.secondary), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            .frame(height: 36)
            if !shape.labels.isEmpty {
                HStack(spacing: 4) {
                    ForEach(Array(shape.labels.enumerated()), id: \.offset) { _, label in
                        dayLabel(label).frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    private var band: some View {
        Canvas { context, size in
            let mid = size.height / 2
            func at(_ share: Double) -> CGFloat { 6 + (size.width - 12) * CGFloat(min(1, max(0, share))) }
            context.fill(Path(roundedRect: CGRect(x: 0, y: mid - 2, width: size.width, height: 4), cornerRadius: 2), with: .color(quiet))
            if let low = shape.bandLow, let high = shape.bandHigh {
                context.fill(Path(roundedRect: CGRect(x: at(low), y: mid - 4, width: at(high) - at(low), height: 8), cornerRadius: 4),
                             with: .color(tint.opacity(0.35)))
            }
            if let latest = shape.latest {
                context.fill(Path(ellipseIn: CGRect(x: at(latest) - 6, y: mid - 6, width: 12, height: 12)), with: .color(tint))
            }
        }
        .frame(height: 16)
    }
}

/// Today's daily goals on Today: how many are done in words, the goals as chips under it. The bar that repeated the
/// count is gone.
struct ForgeDailyGoalsHead: View {
    let done: Int
    let total: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Today").font(ForgeFont.rowLabel).foregroundStyle(ForgeColor.text)
            Text(String(localized: "\(done) of \(total) done"))
                .font(ForgeFont.caption.monospacedDigit()).foregroundStyle(ForgeColor.secondary)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}
#endif
