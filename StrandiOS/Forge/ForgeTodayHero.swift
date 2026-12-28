#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore

// The head of Today (design A, 13.5.0): Recovery large with the day's advice beside it, the Sleep and Strain card, the
// advice sheet, the list at the foot and the search field. Every figure is handed in by `ForgeTodayView`.
//
// Analysis migration required: no (display only).

/// Recovery as one large figure, the day's advice and the Strain range that fits beside it.
struct ForgeTodayHero: View {
    let charge: ChargeDisplay
    /// The scores are read, or known from the last visit.
    let ready: Bool
    let tint: Color
    let headline: String?
    let target: String?
    let onAdvice: () -> Void
    /// The room the advice asks for beside the figure; without it, it goes under it.
    @ScaledMetric(relativeTo: .headline) private var adviceWidth: CGFloat = 170

    private var band: String? {
        charge.pct.map { ChargeBand.of(score: $0).word.lowercased(with: AppLanguage.activeLocale) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            name
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 16) {
                    score
                    advice.frame(idealWidth: adviceWidth, maxWidth: .infinity, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 4) {
                    score
                    advice
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var name: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Circle().fill(tint).frame(width: 10, height: 10)
                Text(verbatim: DomainTheme.charge.productName).font(ForgeFont.cardTitle).foregroundStyle(ForgeColor.text)
                if let band {
                    Text(verbatim: band).font(.system(.headline, weight: .regular)).foregroundStyle(ForgeColor.secondary)
                }
            }
            if let night = charge.carriedCaption {
                Text(verbatim: night).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            }
        }
        // Read as part of the figure's own sentence.
        .accessibilityHidden(true)
    }

    private var score: some View {
        NavigationLink(value: ForgeRoute.charge) {
            figure.frame(minHeight: 100, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text(verbatim: DomainTheme.charge.productName))
        .accessibilityValue(Text(verbatim: spoken))
        .accessibilityHint(Text("Opens the trend and readings"))
    }

    @ViewBuilder private var figure: some View {
        if let lines = charge.emptyRingLines, ready {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: lines.title).font(.system(.title, design: .rounded, weight: .semibold))
                    .foregroundStyle(ForgeColor.text)
                Text(verbatim: lines.subtitle).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
            }
        } else if ready && charge.pct == nil {
            Text("No data yet").font(.system(.title2, design: .rounded, weight: .semibold))
                .foregroundStyle(ForgeColor.secondary)
        } else {
            // Before the first read a placeholder of the figure's own size, so nothing moves when it arrives.
            Text(verbatim: charge.pct.map { "\(Int($0.rounded()))" } ?? "00")
                .font(.system(size: 88, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(ForgeColor.text)
                .lineLimit(1).fixedSize()
                .redacted(reason: ready ? [] : .placeholder)
        }
    }

    private var spoken: String {
        guard ready else { return String(localized: "loading") }
        guard let pct = charge.pct else {
            return charge.emptyRingLines.map { "\($0.title), \($0.subtitle)" } ?? String(localized: "no data yet")
        }
        return [String(localized: "\(Int(pct.rounded())) percent"), band, charge.carriedCaption]
            .compactMap { $0 }.joined(separator: ", ")
    }

    @ViewBuilder private var advice: some View {
        if headline != nil || target != nil {
            VStack(alignment: .leading, spacing: 2) {
                if let headline {
                    Button(action: onAdvice) {
                        Text(verbatim: headline).font(ForgeFont.cardTitle).foregroundStyle(ForgeColor.text)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: NoopButtonMetrics.minHitTarget, alignment: .bottomLeading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if let target {
                    Text(verbatim: target).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// The Sleep and Strain rows under the day's curve.
struct ForgeTodayScores: View {
    let ready: Bool
    let sleepScore: Double?
    /// The night the Sleep score describes, when it is stored.
    let night: ForgeRecentSleep.Night?
    /// Whose night a carried score is.
    let carried: String?
    /// Stored scale (0 to 100), as the target.
    let effort: Double?
    let target: ClosedRange<Double>?
    let scale: EffortScale
    /// Today's own Recovery, for the Strain page.
    let ownCharge: Double?

    var body: some View {
        VStack(spacing: 0) {
            sleep
            Divider().overlay(ForgeColor.separator).padding(.leading, 16)
            strain
        }
        .forgeCard(radius: ForgeRadius.card, padding: 0)
    }

    private var sleep: some View {
        let score = sleepScore.map { "\(Int($0.rounded()))" }
        let detail = [night.map { Self.duration($0.asleepMinutes) },
                      sleepScore.map { ForgeToday.restWord($0).lowercased(with: AppLanguage.activeLocale) }]
            .compactMap { $0 }.joined(separator: ", ")
        return NavigationLink(value: ForgeRoute.rest(sleepScore, carriedCaption: carried)) {
            row(name: DomainTheme.rest.productName, detail: detail, note: carried, value: score) {
                if let night, night.runs.count > 1 {
                    ForgeTodayNightStrip(runs: night.runs)
                } else if let night, night.deep + night.rem + night.light + night.awake > 0 {
                    ForgeStageStrip(deep: night.deep, rem: night.rem, light: night.light, awake: night.awake)
                } else {
                    Capsule().fill(ForgeColor.fill).frame(height: 8)
                }
            }
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text(verbatim: DomainTheme.rest.productName))
        .accessibilityValue(Text(verbatim: spoken(score, detail, carried)))
    }

    private var strain: some View {
        let score = effort.map { ForgeToday.effortText($0, scale: scale) }
        let detail = strainDetail
        let range = target.map { t -> String in
            let text = ForgeToday.targetText(t, scale: scale)
            return String(localized: "\(DomainTheme.effort.productName) \(text.low) to \(text.high) fits")
        }
        return NavigationLink(value: ForgeRoute.effort(stored: effort, charge: ownCharge)) {
            row(name: DomainTheme.effort.productName, detail: detail, note: nil, value: score) {
                ForgeTodayStrainBar(effort: effort, target: target)
            }
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text(verbatim: DomainTheme.effort.productName))
        .accessibilityValue(Text(verbatim: spoken(score, detail, range)))
    }

    private var strainDetail: String {
        guard let effort, let target else { return "" }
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

    private static func duration(_ minutes: Double) -> String {
        let total = Int(minutes.rounded())
        return String(localized: "\(total / 60) h \(total % 60) min")
    }

    private func spoken(_ score: String?, _ detail: String, _ note: String?) -> String {
        guard ready else { return String(localized: "loading") }
        let parts = [score ?? String(localized: "no data yet"), detail, note ?? ""]
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func row<Bar: View>(name: String, detail: String, note: String?, value: String?,
                                @ViewBuilder bar: () -> Bar) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: name).font(ForgeFont.cardTitle).foregroundStyle(ForgeColor.text)
                        Text(verbatim: detail).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    }
                    if let note {
                        Text(verbatim: note).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    }
                }
                Spacer(minLength: 4)
                Text(verbatim: value ?? (ready ? "–" : "00"))
                    .font(ForgeFont.figure(24)).foregroundStyle(ForgeColor.text)
                    .redacted(reason: ready ? [] : .placeholder)
            }
            bar()
        }
        .padding(16)
        .contentShape(Rectangle())
    }
}

/// The night's stages in the order they came, one bar.
private struct ForgeTodayNightStrip: View {
    private let runs: [StageRunSmoothing.Run]

    init(runs: [StageRunSmoothing.Run]) { self.runs = StageRunSmoothing.smooth(runs, minDuration: 90) }

    var body: some View {
        Canvas { context, size in
            guard let start = runs.first?.start, let end = runs.map(\.end).max(), end > start else { return }
            for run in runs {
                guard let color = Self.color(run.stage) else { continue }
                let x = CGFloat((run.start - start) / (end - start)) * size.width
                let width = max(2, CGFloat((run.end - run.start) / (end - start)) * size.width - 1)
                context.fill(Path(roundedRect: CGRect(x: x, y: 0, width: width, height: size.height),
                                  cornerRadius: min(2, width / 2)), with: .color(color))
            }
        }
        .frame(height: 8)
    }

    private static func color(_ stage: String) -> Color? {
        switch stage {
        case "awake", "wake": return StrandPalette.sleepStageColor(.awake)
        case "rem": return StrandPalette.sleepStageColor(.rem)
        case "light": return StrandPalette.sleepStageColor(.light)
        case "deep": return StrandPalette.sleepStageColor(.deep)
        default: return nil
        }
    }
}

/// Strain so far over the whole scale, with the range that fits marked.
private struct ForgeTodayStrainBar: View {
    let effort: Double?
    let target: ClosedRange<Double>?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(ForgeColor.fill).frame(height: 8)
                if let target {
                    Rectangle().fill(ForgeColor.effort.opacity(ForgeOpacity.band))
                        .frame(width: w * (target.upperBound - target.lowerBound) / 100, height: 8)
                        .offset(x: w * target.lowerBound / 100)
                }
                if let effort, effort > 0 {
                    Capsule().fill(ForgeColor.effort).frame(width: max(8, w * min(effort, 100) / 100), height: 8)
                }
                if let target {
                    ForEach([target.lowerBound, target.upperBound], id: \.self) { bound in
                        Capsule().fill(ForgeColor.effort).frame(width: 2, height: 16)
                            .offset(x: min(w - 2, w * bound / 100))
                    }
                }
            }
            .frame(height: 16)
        }
        .frame(height: 16)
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

/// The list at the foot of Today: the day log, Momentum, the coach and arranging the page.
struct ForgeTodayLinks: View {
    let entries: Int
    /// Entries since the day log was last open.
    let new: Int
    let momentum: String
    /// Nil while the coach is off.
    let onCoach: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            NavigationLink(value: ForgeRoute.dayLog) {
                row("list.bullet", String(localized: "Day log"),
                    detail: entries == 1 ? String(localized: "1 entry") : String(localized: "\(entries) entries"),
                    badge: new > 0 ? String(localized: "\(new) new") : nil)
            }
            .buttonStyle(.plain)
            ForgeTodayDivider()
            NavigationLink(value: MoreDestination.momentum) {
                row("bolt", String(localized: "Momentum"), detail: momentum)
            }
            .buttonStyle(.plain)
            if let onCoach {
                ForgeTodayDivider()
                Button(action: onCoach) {
                    row("bubble.left.and.text.bubble.right", String(localized: "Coach"), detail: nil)
                }
                .buttonStyle(.plain)
            }
            ForgeTodayDivider()
            NavigationLink(value: ForgeRoute.arrangeToday) {
                row("square.grid.2x2", String(localized: "Arrange Today"), detail: nil)
            }
            .buttonStyle(.plain)
        }
        .forgeCard(radius: ForgeRadius.card, padding: 0)
    }

    private func row(_ symbol: String, _ title: String, detail: String?, badge: String? = nil) -> some View {
        HStack(spacing: 8) {
            ForgeTodayRowLead(symbol: symbol, tint: ForgeColor.secondary, title: title, detail: detail)
            Spacer(minLength: 4)
            if let badge {
                Text(verbatim: badge).font(ForgeFont.caption.weight(.semibold)).foregroundStyle(ForgeColor.accent)
            }
            Image(systemName: "chevron.right").font(.system(.footnote, weight: .semibold))
                .foregroundStyle(ForgeColor.tertiary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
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

/// The search field that stands under the header after a pull.
struct ForgeTodaySearchField: View {
    var body: some View {
        NavigationLink(value: ForgeRoute.search) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
                Text("Search")
                Spacer(minLength: 0)
            }
            .font(ForgeFont.body)
            .foregroundStyle(ForgeColor.secondary)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(Capsule().fill(ForgeColor.card))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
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
