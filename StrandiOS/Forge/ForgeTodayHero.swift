#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore

// The head of Today: the day's advice, the three rings (owner, 2026-12-29), the advice sheet, the list at the foot and
// the search field. Every figure is handed in by `ForgeTodayView`.
//
// Analysis migration required: no (display only).

/// The day's advice and the Strain range that fits, above the rings.
struct ForgeTodayAdvice: View {
    let line: TodayLine?
    let target: String?
    let onAdvice: () -> Void

    var body: some View {
        if line != nil || target != nil {
            VStack(alignment: .leading, spacing: 2) {
                if let line {
                    Button(action: onAdvice) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: line.text).font(.system(.title3, weight: .semibold)).foregroundStyle(ForgeColor.text)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            if let by = line.by {
                                Text("Quote of the day: \(by)").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                            }
                        }
                        .frame(minHeight: NoopButtonMetrics.minHitTarget, alignment: .bottomLeading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contentTransition(.opacity)
                    .animation(.easeOut(duration: 0.3), value: line)
                }
                if let target {
                    Text(verbatim: target).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Sleep, Recovery and Strain as three equal rings that fill with their score, in places that never change. Each opens
/// its page. The lines fill once per start of the app and move when a score changes; nothing repeats and nothing is
/// blurred.
struct ForgeTodayRings: View {
    let ready: Bool
    let charge: ChargeDisplay
    let chargeTint: Color
    let sleepScore: Double?
    /// The night the Sleep score describes, when it is stored.
    let night: ForgeRecentSleep.Night?
    /// Whose night a carried Sleep score is.
    let carried: String?
    /// Stored scale (0 to 100), as the target.
    let effort: Double?
    let target: ClosedRange<Double>?
    let scale: EffortScale
    /// Today's own Recovery, for the Strain page.
    let ownCharge: Double?

    @State private var width = UIScreen.main.bounds.width - 2 * NoopMetrics.todayMargin
    @State private var laid = ForgeTodayNightParts()
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let diameter = min(width, 420) * 0.285
        let stacked = typeSize.isAccessibilitySize
        let row = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 0))
        // The night both scores stand on is said once under the row, not twice in a narrow column.
        let shared = carried != nil && carried == charge.carriedCaption ? carried : nil
        VStack(spacing: 4) {
            row {
                cell(DomainTheme.rest.productName, value: sleepScore.map { "\(Int($0.rounded()))" }, diameter: diameter,
                     note: sleepNote, spoken: sleepWord == sleepNote ? nil : sleepWord, night: carried, showsNight: shared == nil,
                     route: ForgeRoute.rest(sleepScore, carriedCaption: carried)) {
                    ForgeTodayRing(state: state(sleepScore), tint: ForgeColor.rest,
                                   parts: laid.parts(for: night?.runs ?? []))
                }
                if !stacked { Spacer(minLength: 4) }
                cell(DomainTheme.charge.productName, value: charge.pct.map { "\(Int($0.rounded()))" },
                     diameter: diameter, note: chargeNote, spoken: nil,
                     night: charge.carriedCaption, showsNight: shared == nil, route: ForgeRoute.charge) {
                    ForgeTodayRing(state: state(charge.pct), tint: chargeTint,
                                   cuts: [MorningAdvice.lowCharge / 100, MorningAdvice.highCharge / 100])
                }
                if !stacked { Spacer(minLength: 4) }
                cell(DomainTheme.effort.productName, value: effort.map { ForgeToday.effortText($0, scale: scale) },
                     diameter: diameter, note: strainNote, spoken: targetWords, night: nil,
                     route: ForgeRoute.effort(stored: effort, charge: ownCharge)) {
                    let band = target.map { min(1, $0.lowerBound / 100)...min(1, $0.upperBound / 100) }
                    ForgeTodayRing(state: state(effort), tint: ForgeColor.effort,
                                   cuts: band.map { [$0.lowerBound, $0.upperBound] } ?? [], band: band)
                }
            }
            if let shared {
                Text(verbatim: shared).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func state(_ score: Double?) -> ForgeTodayRingState {
        guard ready else { return .loading }
        return score.map { .value($0 / 100) } ?? .empty
    }

    private func cell<Ring: View>(_ name: String, value: String?, diameter: CGFloat, note: String?, spoken: String?,
                                  night: String?, showsNight: Bool = true, route: ForgeRoute,
                                  @ViewBuilder ring: () -> Ring) -> some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 6))
        return NavigationLink(value: route) {
            layout {
                ring()
                    .frame(width: diameter, height: diameter)
                    .overlay {
                        VStack(spacing: 0) {
                            Text(verbatim: value ?? (ready ? "–" : " "))
                                .font(.system(size: diameter * 0.33, weight: .semibold, design: .rounded)).monospacedDigit()
                                .foregroundStyle(ForgeColor.text)
                                .lineLimit(1).minimumScaleFactor(0.6)
                            if !typeSize.isAccessibilitySize {
                                Text(verbatim: name).font(.system(size: max(12, diameter * 0.1), weight: .medium))
                                    .foregroundStyle(ForgeColor.secondary)
                                    .lineLimit(1).minimumScaleFactor(0.8)
                            }
                        }
                        .padding(.horizontal, diameter * 0.17)
                    }
                VStack(alignment: stacked ? .leading : .center, spacing: 0) {
                    if stacked {
                        Text(verbatim: name).font(ForgeFont.caption.weight(.semibold)).foregroundStyle(ForgeColor.text)
                    }
                    ForEach([note, showsNight ? night : nil].compactMap { $0 }, id: \.self) { line in
                        Text(verbatim: line).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    }
                }
                .multilineTextAlignment(stacked ? .leading : .center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: stacked ? nil : diameter)
                .frame(maxWidth: stacked ? .infinity : nil, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityValue(Text(verbatim: ready
            ? [value ?? String(localized: "no data yet"), note, spoken, night].compactMap { $0 }.joined(separator: ", ")
            : String(localized: "loading")))
        .accessibilityHint(Text("Opens the trend and readings"))
    }

    private var sleepWord: String? {
        sleepScore.map { ForgeToday.restWord($0).lowercased(with: AppLanguage.activeLocale) }
    }

    /// The hours slept, or the word for the score while the night itself is not stored.
    private var sleepNote: String? {
        guard sleepScore != nil else { return nil }
        guard let night else { return sleepWord }
        let total = Int(night.asleepMinutes.rounded())
        return String(localized: "\(total / 60) h \(total % 60) min")
    }

    private var chargeNote: String? {
        guard ready else { return nil }
        guard let pct = charge.pct else { return charge.emptyRingLines.map { "\($0.title), \($0.subtitle)" } }
        return ChargeBand.of(score: pct).word.lowercased(with: AppLanguage.activeLocale)
    }

    private var targetWords: String? {
        target.map { t in
            let text = ForgeToday.targetText(t, scale: scale)
            return String(localized: "\(DomainTheme.effort.productName) \(text.low) to \(text.high) fits")
        }
    }

    private var strainNote: String? {
        guard let effort, let target else { return nil }
        switch ForgeToday.position(effortStored: effort, target: target) {
        case .inside: return String(localized: "within target")
        case .above: return String(localized: "above target")
        case .below:
            // The difference of the two figures as they are printed.
            let low = Double(ForgeToday.targetText(target, scale: scale).low) ?? 0
            let now = UnitFormatter.effortValue(effort, scale: scale)
            let left = scale == .whoop
                ? String(format: "%.1f", locale: AppLanguage.activeLocale, max(0.1, low - now))
                : String(max(1, Int(low - now.rounded())))
            return String(localized: "\(left) to go")
        }
    }
}

/// What one ring has to draw: nothing read yet, no score, or a score as a part of the circle.
private enum ForgeTodayRingState: Equatable {
    case loading, empty, value(Double)
}

/// The night's stages as parts of the whole night, stretches under ten minutes joined to their neighbours. Kept for the
/// runs they were laid out from, so that happens once per change of the night.
private final class ForgeTodayNightParts {
    struct Part {
        let stage: String
        /// Where the stretch ends, as a part of the night.
        let end: Double
    }

    private var runs: [StageRunSmoothing.Run] = []
    private var parts: [Part] = []

    func parts(for new: [StageRunSmoothing.Run]) -> [Part] {
        guard new != runs else { return parts }
        runs = new
        let smooth = StageRunSmoothing.smooth(new, minDuration: 600)
        guard let start = smooth.first?.start, let end = smooth.map(\.end).max(), end > start else {
            parts = []
            return parts
        }
        parts = smooth.map { Part(stage: $0.stage, end: ($0.end - start) / (end - start)) }
        return parts
    }
}

/// One score's ring: fills from nothing the first time after the app starts, then moves from the old score to the new.
private struct ForgeTodayRing: View {
    let state: ForgeTodayRingState
    let tint: Color
    var parts: [ForgeTodayNightParts.Part] = []
    var cuts: [Double] = []
    var band: ClosedRange<Double>? = nil

    /// Nil when the score itself is drawn; 0 until the first fill.
    @State private var shown: Double? = ForgeTodayRingsCache.played ? nil : 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let value: Double? = if case .value(let v) = state { min(1, max(0, v)) } else { nil }
        let drawn = value.map { shown ?? $0 } ?? 0
        ForgeTodayRingLine(fraction: drawn, whole: value ?? 0, state: state, tint: tint, parts: parts, cuts: cuts,
                           band: band)
            .animation(value == nil || reduceMotion ? nil : .easeOut(duration: 0.8), value: drawn)
            // A score that arrives after loading or "no data" is a new drawing, so it does not fill a second time.
            .id(value != nil || !ForgeTodayRingsCache.played)
            .transition(.identity)
            .onChange(of: value, initial: true) { _, new in
                guard new != nil else { return }
                shown = nil
                ForgeTodayRingsCache.played = true
            }
            .accessibilityHidden(true)
    }
}

/// A line of one width on a track of the same width, cut by small gaps: the night into its stages, Recovery at its
/// bands, Strain at the ends of the range that fits.
private struct ForgeTodayRingLine: View, Animatable {
    var fraction: Double
    /// The score the line is moving to, which the night's stages are scaled to.
    let whole: Double
    let state: ForgeTodayRingState
    let tint: Color
    let parts: [ForgeTodayNightParts.Part]
    let cuts: [Double]
    let band: ClosedRange<Double>?

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let width = side * 0.086
            let radius = (side - width) / 2
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            let length = 2 * .pi * radius
            let gap = side * 0.019 / length
            /// How far a cut has to stay from a round end.
            let clear = width / 2 / length + gap / 2
            let value = fraction > 0.004 ? min(1, fraction) : 0
            let scored = state != .loading && state != .empty

            func angle(_ at: Double) -> Angle { .radians(at * 2 * .pi - .pi / 2) }
            /// From `a` to `b` of the circle, with a round end where asked.
            func piece(_ a: Double, _ b: Double, roundStart: Bool = false, roundEnd: Bool = false) -> Path {
                func point(_ at: Double) -> CGPoint {
                    CGPoint(x: centre.x + radius * cos(angle(at).radians), y: centre.y + radius * sin(angle(at).radians))
                }
                var path = Path()
                path.addArc(center: centre, radius: radius + width / 2, startAngle: angle(a), endAngle: angle(b), clockwise: false)
                if roundEnd {
                    path.addArc(center: point(b), radius: width / 2, startAngle: angle(b), endAngle: angle(b) + .degrees(180), clockwise: false)
                }
                path.addArc(center: centre, radius: radius - width / 2, startAngle: angle(b), endAngle: angle(a), clockwise: true)
                if roundStart {
                    path.addArc(center: point(a), radius: width / 2, startAngle: angle(a) - .degrees(180), endAngle: angle(a), clockwise: false)
                }
                path.closeSubpath()
                return path
            }

            // The track.
            let kept = scored ? cuts.filter { cut in
                cut > gap && cut < 1 - gap && (value == 0 || (cut > clear && abs(cut - value) > clear))
            } : []
            var spans: [(Double, Double)] = [(0, 1)]
            if let first = kept.first {
                spans = zip(kept, kept.dropFirst() + [first + 1]).map { ($0 + gap / 2, $1 - gap / 2) }
                for (a, b) in spans where b > a { context.fill(piece(a, b), with: .color(ForgeColor.fill)) }
            } else {
                let inset = width / 2
                context.stroke(Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: 2 * radius, height: 2 * radius)),
                               with: .color(ForgeColor.fill),
                               style: StrokeStyle(lineWidth: width, dash: state == .empty ? [inset * 0.5, inset] : []))
            }
            // The range that fits: the track's grey laid on twice more.
            if scored, let band {
                for (a, b) in spans {
                    for turn in [0.0, 1.0] {
                        let low = max(a, band.lowerBound + turn), high = min(b, band.upperBound + turn)
                        guard high > low else { continue }
                        for _ in 0..<2 { context.fill(piece(low, high), with: .color(ForgeColor.fill)) }
                    }
                }
            }

            // The score.
            guard value > 0 else { return }
            let borders = parts.isEmpty ? cuts : parts.dropLast().map { $0.end * whole }
            let edges = [0] + borders.filter { $0 > clear && $0 < value - clear } + [value]
            for i in 0..<(edges.count - 1) {
                let first = i == 0, last = i == edges.count - 2
                let a = edges[i] + (first ? 0 : gap / 2), b = edges[i + 1] - (last ? 0 : gap / 2)
                guard b > a else { continue }
                let middle = (edges[i] + edges[i + 1]) / 2
                let stage = parts.first { middle < $0.end * whole }?.stage ?? parts.last?.stage
                let path = piece(a, b, roundStart: first, roundEnd: last)
                for shade in shades(stage) { context.fill(path, with: .color(shade)) }
            }
        }
    }

    /// The line's colour; in the night, darker for deep sleep, lighter for REM and faint while awake.
    private func shades(_ stage: String?) -> [Color] {
        switch stage {
        case "deep": [tint, .black.opacity(0.38)]
        case "rem": [tint, .white.opacity(0.5)]
        case "awake", "wake": [tint.opacity(0.35)]
        default: [tint]
        }
    }
}

/// Everything the day's advice says, opened from its headline.
struct ForgeTodayAdviceSheet: View {
    /// A notice of the day that asks nothing.
    struct Hint: Identifiable {
        let id: String
        let symbol: String
        let tint: Color
        let title: String
        let open: (() -> Void)?
    }

    let symbol: String
    let tint: Color
    let headline: String
    /// Why, the day done, eating, and what it all stands on.
    let lines: [String]
    /// The coach's own words for this advice.
    let words: String?
    let hints: [Hint]
    let onWords: () -> Void
    let onCoach: (() -> Void)?
    let onHide: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                head
                if let words {
                    // The coach's explanation opens its note in the chat, where it can be answered.
                    Button(action: onWords) { Self.preview(words) }.buttonStyle(.plain)
                        .font(.system(.subheadline))
                }
                ForEach(lines, id: \.self) { line in
                    Text(verbatim: line).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(hints) { row($0) }
                if let onCoach {
                    ForgeChip(title: String(localized: "Ask the coach"), prominent: true, action: onCoach)
                }
                Button(action: onHide) {
                    Label("Hide this message for today", systemImage: "eye.slash")
                        .font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                        .frame(minHeight: NoopButtonMetrics.minHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .solidSheet()
    }

    private var head: some View {
        HStack(spacing: 12) {
            TrendsChangeSummary.categoryMark(symbol, tint: tint, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(TrainingGuidanceText.overline).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                Text(verbatim: headline).font(ForgeFont.cardTitle).foregroundStyle(ForgeColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func row(_ hint: Hint) -> some View {
        let label = HStack(spacing: 12) {
            TrendsChangeSummary.categoryMark(hint.symbol, tint: hint.tint, size: 32)
            Text(verbatim: hint.title).font(.system(.subheadline, weight: .medium)).foregroundStyle(ForgeColor.text)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if hint.open != nil {
                Image(systemName: "chevron.right").font(.system(.caption, weight: .semibold))
                    .foregroundStyle(ForgeColor.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: NoopButtonMetrics.minHitTarget)
        .contentShape(Rectangle())
        if let open = hint.open {
            Button(action: open) { label }.buttonStyle(.plain)
        } else {
            label.accessibilityElement(children: .combine)
        }
    }

    /// The first points of the coach's words, or their first sentence.
    private static func preview(_ text: String) -> some View {
        let bullets = text.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let marker = trimmed.range(of: #"^(?:[-*+]|\d+[.)])\s+"#, options: .regularExpression),
                  marker.upperBound < trimmed.endIndex else { return nil }
            return String(trimmed[marker.upperBound...])
        }.prefix(3)

        return VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            if bullets.isEmpty {
                Text(ForgeTodayView.markdown(ForgeTodayView.firstSentences(text, 1))).lineLimit(2)
            } else {
                ForEach(Array(bullets.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space1) {
                        Text(verbatim: "•")
                            .foregroundStyle(ForgeColor.secondary)
                            .frame(width: NoopMetrics.space2, alignment: .leading)
                            .accessibilityHidden(true)
                        Text(ForgeTodayView.markdown(item)).lineLimit(2)
                    }
                }
            }
            Text("Read more")
                .font(ForgeFont.caption.weight(.semibold))
                .foregroundStyle(ForgeColor.accent)
        }
        .foregroundStyle(ForgeColor.text)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// The foot of Today (menus 13.8.0): what the wearer writes down and works towards, each with where it stands, then the
/// way to arrange the page. The coach is in the header.
struct ForgeTodayLinks: View {
    let entries: Int
    /// Entries since the day log was last open.
    let new: Int
    let momentum: String
    /// The week's and month's goals that are on track, of all open ones; nil without any.
    let goals: (onTrack: Int, all: Int)?
    /// The badges earned, and those not looked at yet; nil while badges are switched off.
    let badges: (earned: Int, new: Int)?
    @EnvironmentObject private var repo: Repository
    /// The journal's questions still open today, and whether it asks any.
    @State private var journal: (open: Int, asked: Int)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForgeSectionTitle(title: "Your log and goals")
            ForgeGroup {
                NavigationLink(value: ForgeRoute.dayLog) {
                    ForgeRow(systemImage: "list.bullet", tint: ForgeColor.secondary, title: AppPages.title(.dayLog),
                             subtitle: String(localized: "Everything you logged today"), value: "\(entries)",
                             unit: new > 0 ? String(localized: "\(new) new") : nil)
                }
                ForgeRowDivider(inset: 56)
                NavigationLink(value: MoreDestination.insights) {
                    ForgeRow(systemImage: "book.closed", tint: ForgeColor.secondary, title: AppPages.title(.journal),
                             subtitle: String(localized: "Your habits"), value: journalValue)
                }
                ForgeRowDivider(inset: 56)
                NavigationLink(value: TabRoute.goals) {
                    ForgeRow(systemImage: "flag", tint: ForgeColor.secondary, title: AppPages.title(.goals),
                             subtitle: String(localized: "Week, month and long term"),
                             value: goals.map { String(localized: "\($0.onTrack) of \($0.all)") },
                             unit: goals == nil ? nil : String(localized: "on track"))
                }
                ForgeRowDivider(inset: 56)
                NavigationLink(value: ForgeRoute.achievements) {
                    ForgeRow(systemImage: "medal", tint: ForgeColor.secondary, title: AppPages.title(.achievements),
                             subtitle: String(localized: "Badges, records and your year"), value: badges.map { "\($0.earned)" },
                             unit: badges.map { $0.new > 0 ? String(localized: "\($0.new) new") : String(localized: "badges") })
                }
                ForgeRowDivider(inset: 56)
                NavigationLink(value: MoreDestination.momentum) {
                    ForgeRow(systemImage: "lightbulb", tint: ForgeColor.secondary, title: AppPages.title(.momentum),
                             subtitle: momentum)
                }
            }
            .buttonStyle(LiquidPressStyle())
            NavigationLink(value: ForgeRoute.arrangeToday) {
                Text(verbatim: AppPages.title(.arrangeToday)).font(.system(.subheadline)).foregroundStyle(ForgeColor.secondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .task(id: repo.reloadKey(.journal)) {
            guard let store = await repo.storeHandle() else { return }
            let today = JournalBookModel.today
            let page = await JournalBook.dayPage(reader: repo.storeReader(store), day: today, today: today,
                                                 languageTag: JournalLanguage.tag)
            guard !Task.isCancelled else { return }
            journal = (page.asked - page.answered, page.asked)
        }
    }

    private var journalValue: String? {
        guard let journal, journal.asked > 0 else { return nil }
        return journal.open > 0 ? String(localized: "\(journal.open) to answer") : String(localized: "Done")
    }
}

/// Builds the Day log with the tab shell's ways out, wrapped like `ForgeLogOpener` so it redraws nothing.
struct ForgeDayLogOpener: Equatable {
    let page: () -> AnyView
    static func == (lhs: Self, rhs: Self) -> Bool { true }
}

extension EnvironmentValues {
    @Entry var forgeDayLog: ForgeDayLogOpener? = nil
}

struct ForgeDayLogPage: View {
    @Environment(\.forgeDayLog) private var opener

    var body: some View { opener?.page() }
}

/// The tab stack's way to push a page, kept for actions that are not links. A reference, so keeping it redraws nothing.
final class ForgeTodayOpenBox {
    var open: ((ForgeRoute) -> Void)?
}

/// Fills the box, and opens Arrange Today when the guide, the coach or the tour asks for it.
struct ForgeTodayOpenBridge: View {
    let box: ForgeTodayOpenBox
    @Environment(\.forgeOpen) private var open
    @EnvironmentObject private var router: NavRouter

    var body: some View {
        Color.clear
            .accessibilityHidden(true)
            .onAppear { box.open = open }
            .onChange(of: router.presentTodayCustomization, initial: true) { _, asked in
                guard asked else { return }
                router.presentTodayCustomization = false
                HelpTour.mark(.editTiles, coachAvailable: CoachFeaturePrefs.isEnabled)
                open?(.arrangeToday)
            }
    }
}
#endif
