import SwiftUI
import StrandDesign
import StrandAnalytics

// The Forge "All" board of My Goals (design round 2026-12-05). Restraint is the point: one lit centrepiece
// (the week's rings on an ember glow), small spaced section heads, quiet neutral tiles where colour is only
// the goal's mark and its progress, and the long-term goals as photographs. The first pass had a card per
// block, bold titles, coloured washes and an add row under every section; it read as
// busy and cheap, so everything that was not a number or a picture was taken down a step.

/// A section head: small, spaced capitals, the detail quiet beside it and "All" as a plain chevron.
struct BoardSectionHead<Destination: Hashable>: View {
    let title: String
    var detail: String?
    var route: Destination?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space2) {
            Text(title.uppercased())
                .font(StrandFont.caption.weight(.semibold))
                .tracking(1.4)
                .foregroundStyle(StrandPalette.textSecondary)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
            }
            Spacer(minLength: NoopMetrics.space2)
            if let route {
                NavigationLink(value: route) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(StrandPalette.textTertiary)
                        .frame(width: 32, height: 24, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("All"))
            }
        }
        .padding(.horizontal, NoopMetrics.space1)
    }
}

/// The week's goals as nested rings on a warm glow, the count of reached goals large in their centre and a
/// quiet key beneath. No card: the light is the frame.
struct GoalsWeekHero: View {
    let snapshots: [PeriodGoalSnapshot]
    /// Calendar days left in the week, today included.
    let daysLeft: Int

    private var shown: [PeriodGoalSnapshot] { Array(snapshots.prefix(4)) }
    private var reached: Int { snapshots.filter { $0.state == .achieved }.count }

    var body: some View {
        VStack(spacing: NoopMetrics.space4) {
            ZStack {
                // The forge's light: a soft ember bloom behind the rings, the page's one glow.
                RadialGradient(colors: [StrandPalette.forgeEmber.opacity(0.22), StrandPalette.forgeEmber.opacity(0.0)],
                               center: .center, startRadius: 20, endRadius: 170)
                    .frame(width: 340, height: 300)
                    .blur(radius: 8)
                GoalRingStack(rings: shown.map { .init(id: $0.id.uuidString, fraction: $0.result.fraction,
                                                       tint: $0.identityColor, glows: $0.state == .achieved) },
                              maxWidth: 15, core: 46)
                    .frame(width: 236, height: 236)
                VStack(spacing: 0) {
                    Text(reached.formatted())
                        .font(StrandFont.rounded(46, weight: .ultraLight)).monospacedDigit()
                        .foregroundStyle(StrandPalette.textPrimary)
                    Text("of \(snapshots.count)")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                }
            }
            .frame(height: 230)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(String(localized: "\(reached) of \(snapshots.count) reached")))

            VStack(spacing: NoopMetrics.space1) {
                Text("Weekly goals reached")
                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                Text(daysLeft == 1 ? String(localized: "ends today") : String(localized: "\(daysLeft) days left"))
                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: NoopMetrics.space4),
                                GridItem(.flexible(), spacing: NoopMetrics.space4)],
                      alignment: .leading, spacing: NoopMetrics.space2) {
                ForEach(shown) { s in keyItem(s) }
            }
            .padding(.horizontal, NoopMetrics.space2)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, NoopMetrics.space2)
    }

    private func keyItem(_ s: PeriodGoalSnapshot) -> some View {
        HStack(spacing: NoopMetrics.space2) {
            Circle().fill(s.identityColor).frame(width: 7, height: 7)
            Text(GoalFormat.shortName(s.goal))
                .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 2)
            Text(GoalFormat.progress(s))
                .font(StrandFont.caption).monospacedDigit()
                .foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Concentric progress rings, outermost first. A reached ring closes and glows in its colour.
struct GoalRingStack: View {
    struct Ring: Identifiable {
        let id: String
        let fraction: Double
        let tint: Color
        var glows = false
    }

    let rings: [Ring]
    var maxWidth: CGFloat = 18
    /// The radius kept free in the middle, for a number set inside the rings.
    var core: CGFloat = 18

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let count = max(1, rings.count)
            let gap: CGFloat = 4
            // Thick rings when there are few, thinner when four share the space.
            let width = min(maxWidth, (side / 2 - core) / CGFloat(count) - gap)
            ZStack {
                ForEach(Array(rings.enumerated()), id: \.element.id) { index, ring in
                    let inset = CGFloat(index) * (width + gap) + width / 2
                    ZStack {
                        Circle().stroke(ring.tint.opacity(0.13), lineWidth: width)
                        // Nothing yet draws no cap: a lone dot at the top read as a start already made.
                        Circle()
                            .trim(from: 0, to: ring.fraction < 0.01 ? 0 : min(1, ring.fraction))
                            .stroke(ring.tint, style: StrokeStyle(lineWidth: width, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .shadow(color: ring.glows ? ring.tint.opacity(0.5) : .clear, radius: 7)
                    }
                    .padding(inset)
                }
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Today's daily goals as small rings with their symbol inside, scrolling sideways when there are many.
struct DailyGoalRingStrip: View {
    let occurrences: [GoalActionOccurrence]
    var onToggleManual: ((GoalActionOccurrence) -> Void)?

    @AppStorage(AppleInspiredColorsPrefs.enabledKey)
    private var appleColors = AppleInspiredColorsPrefs.defaultEnabled

    private var ordered: [GoalActionOccurrence] {
        let spot = GoalSpotlight.make(todayActions: occurrences, periodSnapshots: [], longTerm: [], pinnedLongTerm: [])
        return spot.rings + spot.checks
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: NoopMetrics.space5) {
                ForEach(ordered) { occurrence in
                    if onToggleManual != nil, isTick(occurrence) {
                        Button { onToggleManual?(occurrence) } label: { tile(occurrence) }
                            .buttonStyle(.plain)
                            .accessibilityHint(occurrence.isCompleted ? Text("Marks it not done") : Text("Marks it done"))
                    } else {
                        tile(occurrence)
                    }
                }
            }
            .padding(.horizontal, NoopMetrics.space1)
        }
    }

    private func isTick(_ occurrence: GoalActionOccurrence) -> Bool {
        if case .manual = occurrence.action.requirement { return true }
        return false
    }

    private func tile(_ occurrence: GoalActionOccurrence) -> some View {
        let tint = occurrence.identityColor(appleColors: appleColors)
        let done = occurrence.isCompleted
        let fraction = done ? 1 : (occurrence.fraction ?? 0)
        return VStack(spacing: NoopMetrics.space2) {
            ZStack {
                GoalRingStack(rings: [.init(id: occurrence.id, fraction: fraction, tint: tint, glows: done)], maxWidth: 6)
                Image(systemName: done ? "checkmark" : (isTick(occurrence) ? "circle.dashed" : occurrence.ringSymbol))
                    .font(.system(size: 17, weight: done ? .bold : .regular))
                    .foregroundStyle(done ? tint : StrandPalette.textSecondary)
            }
            .frame(width: 58, height: 58)
            Text(occurrence.action.title)
                .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(width: 80)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(occurrence.action.title). \(occurrence.detailLine)"))
    }
}

/// A weekly or monthly goal as a quiet tile: its mark in the goal's colour, the name, the count set large
/// and light, and a hairline of progress. Colour stays in the mark and the line.
struct GoalPeriodTile: View {
    let snapshot: PeriodGoalSnapshot
    /// A tile alone in its row sizes to its content; in a pair both share one height.
    var wide = false

    var body: some View {
        let s = snapshot
        let tint = s.identityColor
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: NoopMetrics.space2) {
                Image(systemName: s.goal.metric.icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                Text(GoalFormat.shortName(s.goal))
                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if s.state == .achieved {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold)).foregroundStyle(tint)
                        .accessibilityHidden(true)
                }
            }
            Spacer(minLength: NoopMetrics.space4)
            count(s)
            if let note = note(s) {
                Text(note)
                    .font(StrandFont.caption).foregroundStyle(s.style.foreground)
                    .lineLimit(1)
                    .padding(.top, 2)
            }
            footer(s, tint)
                .padding(.top, NoopMetrics.space3)
        }
        .padding(NoopMetrics.space4)
        .frame(maxWidth: .infinity, minHeight: wide ? nil : 148, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(StrandPalette.surfaceRaised.opacity(0.72)))
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(GoalFormat.accessibility(s)))
    }

    /// Only a state that asks for a look gets words; the rest is said by the line and the tick.
    private func note(_ s: PeriodGoalSnapshot) -> String? {
        GoalStatusStyle.needsAttention(s.state) ? s.style.wordText : nil
    }

    /// "4/6": the count large and light, the target small beside it.
    @ViewBuilder
    private func count(_ s: PeriodGoalSnapshot) -> some View {
        if s.goal.metric.aggregation == .average {
            Text(GoalFormat.amount(s.result.current, s.goal.metric))
                .font(StrandFont.rounded(30, weight: .light)).monospacedDigit()
                .foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.6)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(GoalFormat.number(s.result.current, s.goal.metric))
                    .font(StrandFont.rounded(38, weight: .ultraLight)).monospacedDigit()
                    .foregroundStyle(StrandPalette.textPrimary)
                Text("/ \(s.goal.metric.aggregation == .sum ? GoalFormat.amount(s.result.target, s.goal.metric) : GoalFormat.number(s.result.target, s.goal.metric))")
                    .font(StrandFont.caption).monospacedDigit()
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            .lineLimit(1).minimumScaleFactor(0.6)
        }
    }

    @ViewBuilder
    private func footer(_ s: PeriodGoalSnapshot, _ tint: Color) -> some View {
        if s.goal.metric.aggregation == .hitDays, s.goal.period == .week {
            // One short dash per day: filled where the day counted, faint where it did not or is still to come.
            HStack(spacing: 3) {
                ForEach(s.dayDots(diameter: 6)) { day in
                    Capsule()
                        .fill(fill(day.state, tint))
                        .frame(height: 3)
                }
            }
        } else {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(tint.opacity(0.15))
                    Capsule().fill(tint)
                        .frame(width: proxy.size.width * min(1, max(0.015, s.result.fraction)))
                }
            }
            .frame(height: 3)
        }
    }

    private func fill(_ state: DayDotStrip.DayState, _ tint: Color) -> Color {
        switch state {
        case .met, .todayMet: return tint
        case .today: return tint.opacity(0.35)
        default: return tint.opacity(0.13)
        }
    }
}

/// Weekly or monthly goals as a two-column grid of tiles.
struct GoalPeriodTileGrid<Destination: Hashable, Menu: View>: View {
    let snapshots: [PeriodGoalSnapshot]
    let route: (PeriodGoalSnapshot) -> Destination
    /// The same long-press menu the rows had (edit, pause, end).
    @ViewBuilder let menu: (PeriodGoalSnapshot) -> Menu

    var body: some View {
        // One goal alone takes the whole width rather than leaving half the row empty.
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: NoopMetrics.space3),
                                 count: snapshots.count == 1 ? 1 : 2),
                  spacing: NoopMetrics.space3) {
            ForEach(snapshots) { s in
                NavigationLink(value: route(s)) { GoalPeriodTile(snapshot: s, wide: snapshots.count == 1) }
                    .buttonStyle(.plain)
                    .contextMenu { menu(s) }
            }
        }
    }
}

/// A long-term goal as its photograph: the picture full bleed, darkened toward the bottom, the name and
/// the figure in white over it, one line of state and a hairline of progress. Nothing else on the image.
struct GoalPhotoCard: View {
    let photo: String
    let title: String
    let value: String
    let caption: String?
    let stateWord: String
    let stateColor: Color
    let fraction: Double?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            GoalHeroImage(name: photo)
            LinearGradient(colors: [.black.opacity(0.0), .black.opacity(0.15), .black.opacity(0.72)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                HStack(spacing: NoopMetrics.space2) {
                    Circle().fill(stateColor).frame(width: 7, height: 7)
                    Text(stateWord.uppercased())
                        .font(StrandFont.caption.weight(.semibold)).tracking(1.2)
                        .foregroundStyle(StrandPalette.onDarkPrimary.opacity(0.85))
                }
                Text(title)
                    .font(StrandFont.headline).foregroundStyle(StrandPalette.onDarkPrimary)
                    .lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space2) {
                    Text(value)
                        .font(StrandFont.rounded(40, weight: .ultraLight)).monospacedDigit()
                        .foregroundStyle(StrandPalette.onDarkPrimary)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    if let caption {
                        Text(caption)
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.onDarkPrimary.opacity(0.75))
                            .lineLimit(2)
                    }
                }
                if let fraction {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(StrandPalette.onDarkPrimary.opacity(0.22))
                            Capsule().fill(StrandPalette.onDarkPrimary)
                                .frame(width: proxy.size.width * min(1, max(0.015, fraction)))
                        }
                    }
                    .frame(height: 3)
                    .padding(.top, NoopMetrics.space2)
                }
            }
            .padding(NoopMetrics.space5)
        }
        .frame(height: 236)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [title, stateWord, value, caption ?? ""].joined(separator: ". ")))
    }
}
