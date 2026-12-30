import SwiftUI
import Foundation
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

// MARK: - Insights Hub (v5)
//
// The n-of-1 "what goes with YOUR numbers" surface, pure association on the wearer's own days, never advice,
// diagnosis or cause. Since the journal plan (2026-12-07) it reads only what the daily analysis stored in
// `behaviourEffect` (`JournalEffectsPass`): nothing is computed when the screen opens.
//
//  1. WHAT MOVES YOUR CHARGE: per behaviour and the selected outcome, the stored comparison at its best lag,
//     adjusted for the day's strain, sleep and weekend, with a Collecting / Tendency / Clear stage.
//  2. ALCOHOL / CAFFEINE PER UNIT: the stored per-drink and per-100-mg change, pulled towards a population prior
//     while the wearer's days are few, with the evening what-if on the latest value.

struct InsightsHubView: View {
    @EnvironmentObject private var repo: Repository
    @StateObject private var model = InsightsHubViewModel()

    /// The currently-selected outcome for the ranked feed (Charge / HRV / Rest / RHR).
    @State private var outcome: InsightsHubViewModel.Outcome = .recovery

    var body: some View {
        ScreenScaffold(title: NoopVisualStyle.skin == .forge ? "What affects your scores" : "What works",
                       subtitle: "Patterns in your own data: association, not cause.",
                       // PERF (scroll): lazy column — byte-identical layout (LazyVStack == eager VStack
                       // alignment/spacing/header). The content is one inner eager VStack, so the staggered
                       // mover reveal is unchanged; this only defers building that stack until it scrolls in.
                       lazy: true) {
            if !model.loaded {
                ComingSoon.loading("Reading your journal and outcomes…", title: "Reading your journal")
            } else {
                VStack(alignment: .leading, spacing: NoopMetrics.sectionSpacing) {
                    moversSection
                    doseSection
                    #if os(iOS)
                    if NoopVisualStyle.skin == .forge {
                        ForgeGroup {
                            NavigationLink { LearnedAboutYouView() } label: {
                                ForgeRow(systemImage: "text.book.closed", tint: ForgeColor.tabTint(.health),
                                         title: String(localized: "What Rhova learned"),
                                         subtitle: String(localized: "The same patterns in words, and what to do with them"))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    #endif
                    methodNote
                }
            }
        }
        .pagePicture("lightbulb.fill", accent: "sparkles", tint: .yellow)
        .task(id: repo.refreshSeq) { await model.load(repo: repo) }
        .onChangeCompat(of: outcome) { model.rankFor($0) }
    }

    // MARK: - What moves your Charge (ranked, lag-aware)

    private var moversSection: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            // Header and the 4-segment outcome control each get their own row — one HStack
            // crushed the pill control on narrow widths and truncated the segment labels.
            SectionHeader("What moves your \(outcome.outcomeName)",
                          overline: "Ranked · your data")
            SegmentedPillControl(InsightsHubViewModel.Outcome.allCases, selection: $outcome) { $0.label }
                .accessibilityLabel("Outcome metric")
                .frame(maxWidth: .infinity, alignment: .leading)

            if model.ranked.isEmpty {
                NoopCard {
                    Text(String(localized: "Not enough overlap between your journal answers and \(outcome.outcomeName) yet. Keep logging. Each behaviour needs days both with and without it before NOOP can read its effect."))
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if NoopVisualStyle.skin == .forge {
                // One coach card per behaviour: its picture, what it did, and what to make of it.
                VStack(spacing: 12) {
                    ForEach(model.ranked.indices, id: \.self) { i in
                        forgeMoverCard(model.ranked[i])
                    }
                }
            } else {
                ForEach(model.ranked.indices, id: \.self) { i in
                    moverCard(model.ranked[i])
                        .staggeredAppear(index: i)
                }
            }
        }
    }

    /// New design: a ranked effect as a coach card, its picture and colour taken from what the question
    /// is about, the effect large on a badge and the reading written out under it.
    private func forgeMoverCard(_ r: InsightsHubViewModel.Mover) -> some View {
        let e = r
        let good = e.delta == 0 ? nil : (e.delta > 0) == outcome.higherIsBetter
        let verdict = good == nil ? StrandPalette.textSecondary
            : good == true ? StrandPalette.chargeColor : StrandPalette.effortColor
        let look = r.look
        let amount = e.pctChange.map { UnitFormatter.percent(abs($0)) }
            ?? UnitFormatter.localizedMark(String(format: "%.1f", abs(e.delta)))
        let advice: String? = good == nil ? nil
            : good == true ? String(localized: "Something worth keeping.")
                           : String(localized: "Worth trying a few days without it.")
        return NoopCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    TrendsChangeSummary.categoryMark(look.symbol, tint: look.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: r.name).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(verbatim: "\(ForgeEffectWording.lag(r.lag)) · \(EffectDayCounts.phrase(with: e.nWith, without: e.nWithout))")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    }
                    Spacer(minLength: 0)
                }
                if e.delta != 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Image(systemName: e.delta > 0 ? "arrow.up" : "arrow.down").font(.system(size: 20, weight: .bold))
                            Text(verbatim: amount).font(StrandFont.rounded(26, weight: .medium).monospacedDigit())
                        }
                        .foregroundStyle(StrandPalette.textPrimary)
                        Text(verbatim: outcome.outcomeName)
                            .font(StrandFont.subhead.weight(.semibold))
                            .foregroundStyle(verdict)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(verdict.opacity(0.12)))
                            .fixedSize()
                        Spacer(minLength: 0)
                    }
                }
                Text(verbatim: [ForgeEffectWording.line(delta: e.delta, percent: e.pctChange), advice].compactMap { $0 }.joined(separator: " "))
                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Divider().overlay(StrandPalette.hairline)
                HStack(spacing: 8) {
                    Text("With \(outcome.format(e.meanWith))")
                    Text(verbatim: "·")
                    Text("Without \(outcome.format(e.meanWithout))")
                    Spacer(minLength: 8)
                    ScoreStatePill(Self.scoreState(r.confidence))
                }
                .font(StrandFont.footnote.monospacedDigit())
                .foregroundStyle(StrandPalette.textTertiary)
                .lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    /// One ranked, lag-aware mover row: behaviour → effect on the outcome, with the
    /// best lead/lag, with/without means, effect-size word, and a confidence pill.
    private func moverCard(_ r: InsightsHubViewModel.Mover) -> some View {
        let e = r
        // Sign-aware tint: did this behaviour move the outcome the GOOD way?
        let movedGood: Bool? = e.delta == 0 ? nil : ((e.delta > 0) == outcome.higherIsBetter)
        let tint: StrandTone = {
            guard let good = movedGood else { return .neutral }
            if r.clear { return good ? .positive : .critical }
            return good ? .positive : .warning
        }()
        let tintColor = toneColor(tint)
        let deltaText: String = {
            let arrow = e.delta > 0 ? "↑" : (e.delta < 0 ? "↓" : "→")
            if let pct = e.pctChange { return "\(arrow) \(UnitFormatter.percent(abs(pct)))" }
            return "\(arrow) \(String(format: "%.1f", abs(e.delta)))"
        }()

        return NoopCard(tint: outcome.domain.color) {
            VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                // Header: behaviour name + lead/lag chip + confidence pill.
                HStack(alignment: .firstTextBaseline) {
                    HStack(spacing: 8) {
                        Circle().fill(tintColor).frame(width: 8, height: 8)
                        Text(verbatim: r.name)
                            .font(StrandFont.headline)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    StatePill(LocalizedStringKey(ForgeEffectWording.lag(r.lag)), tone: .accent, showsDot: false)
                    ScoreStatePill(Self.scoreState(r.confidence))
                }

                // The engine's sign-aware sentence (includes the lead/lag clause).
                Text(verbatim: r.sentence)
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                // With / without means as uniform StatTiles.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 168), spacing: NoopMetrics.gap)],
                          alignment: .leading, spacing: NoopMetrics.gap) {
                    StatTile(label: "With",
                             value: outcome.format(e.meanWith),
                             caption: EffectDayCounts.days(e.nWith),
                             accent: tintColor,
                             delta: deltaText,
                             deltaColor: tintColor)
                    StatTile(label: "Without",
                             value: outcome.format(e.meanWithout),
                             caption: EffectDayCounts.days(e.nWithout),
                             accent: StrandPalette.textPrimary)
                }

                Divider().overlay(StrandPalette.hairline)

                // Effect-size footer: Cohen's d + magnitude word.
                HStack {
                    Text("Effect size").strandOverline()
                    Spacer()
                    HStack(spacing: 6) {
                        Text(verbatim: UnitFormatter.effectSize(e.cohensD))
                            .font(StrandFont.captionNumber)
                            .foregroundStyle(tintColor)
                        Text(Self.effectMagnitudeWord(e.cohensD))
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
        // One whole-string key; the args are complete sentences, never concatenated tails.
        .accessibilityLabel(String(localized: "\(r.sentence) Cohen's d \(String(format: "%.2f", e.cohensD)). \(Self.scoreState(r.confidence).accessibilityWord)"))
    }

    // MARK: - Alcohol / caffeine dose-response

    private var doseSection: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Dose-response", overline: "Personal curve · prior-shrunk")
            if model.doseCards.isEmpty {
                NoopCard {
                    Text(String(localized: "Log alcohol or caffeine with an amount on at least eight days and NOOP reads how much each extra drink or 100 mg tends to move your numbers. Until it is mostly yours, the card says so."))
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ForEach(Array(model.doseCards.enumerated()), id: \.element.id) { index, card in
                    DoseResponseCardView(card: card)
                        .staggeredAppear(index: index)
                }
            }
        }
    }

    // MARK: - Method / honesty note

    private var methodNote: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 6) {
                Text("How to read this").strandOverline()
                Text(String(localized: "Everything here is a pattern in your own logged days: an association with an effect size and confidence, never a cause or a diagnosis. Population patterns are shown as \u{201C}typical\u{201D} and are always overridden by your own data once you have enough of it. Approximations, not WHOOP\u{2019}s scores; not a medical device."))
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Helpers

    private func toneColor(_ tone: StrandTone) -> Color {
        switch tone {
        case .neutral:  return StrandPalette.textSecondary
        case .accent:   return StrandPalette.accent
        case .positive: return StrandPalette.statusPositive
        case .warning:  return StrandPalette.statusWarning
        case .critical: return StrandPalette.statusCritical
        }
    }

    /// Map the engine's ScoreConfidence tier to the design-system ScoreState pill.
    static func scoreState(_ c: ScoreConfidence) -> ScoreState {
        switch c {
        case .solid:       return .solid
        case .building:    return .building
        case .calibrating: return .calibrating
        }
    }

    /// Cohen's d → conventional magnitude word.
    static func effectMagnitudeWord(_ d: Double) -> String {
        switch abs(d) {
        case ..<0.2: return String(localized: "negligible")
        case ..<0.5: return String(localized: "small")
        case ..<0.8: return String(localized: "moderate")
        default:     return String(localized: "large")
        }
    }
}

private extension ScoreState {
    /// VoiceOver-only certainty phrase for a mover row.
    var accessibilityWord: String {
        switch self {
        case .solid:       return String(localized: "Solid signal.")
        case .building:    return String(localized: "Building. Keep logging.")
        case .calibrating: return String(localized: "Calibrating. Too thin to read yet.")
        case .live:        return ""
        }
    }
}

// MARK: - Dose-response card
//
// The headline alcohol/caffeine surface: the prior-shrunk curve, the per-unit read,
// the confidence pill, the honesty banner, and an evening "damage forecast" preview
// driven by a tiny dose stepper. The forecast is a what-if on the user's own latest
// Charge — "a 2nd drink tonight tends to line up with about −7 on tomorrow's Charge
// for you" — never a recommendation to drink or abstain.

private struct DoseResponseCardView: View {
    let card: InsightsHubViewModel.DoseCard

    /// The "what if I have one more" preview dose, defaulting to one above the typical
    /// starting point so the headline reads as a 2nd-drink forecast out of the box.
    @State private var previewDose: Int = 2

    private var domain: DomainTheme { card.outcomeName == "HRV" ? .rest : .charge }

    var body: some View {
        let r = card.response
        NoopCard(tint: domain.color) {
            VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                header(r)

                // The engine's honest read sentence (prior / yours / contradicts-prior).
                Text(NoopVisualStyle.skin == .forge ? ForgeEffectWording.dose(r, outcome: card.outcomeName) : r.sentence())
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                // The prior-shrunk curve (dose on x, modelled outcome Δ on y).
                DoseCurveChart(points: r.curve, accent: domain.color,
                               unitLabel: card.unitLabel, outcomeName: card.outcomeName)
                    .frame(height: 132)
                    .accessibilityLabel(curveAccessibilityLabel(r))

                if r.priorDominated {
                    honestyBanner(String(localized: "Based mostly on typical patterns, not yet yours. Log a few more \(card.unitLabel.lowercased()) days and this becomes yours."),
                        tone: .neutral)
                } else if r.contradictsPrior {
                    honestyBanner(String(localized: "In your data so far, this doesn\u{2019}t move your \(card.outcomeName) the way it typically does."), tone: .positive)
                }

                Divider().overlay(StrandPalette.hairline)

                damageForecast(r)
            }
        }
    }

    // MARK: Header

    private func header(_ r: DoseResponse) -> some View {
        HStack(alignment: .firstTextBaseline) {
            HStack(spacing: 8) {
                Image(systemName: card.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(domain.color)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                Text(card.title)
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            Spacer(minLength: 8)
            ScoreStatePill(InsightsHubView.scoreState(r.confidence))
        }
    }

    // MARK: Evening damage forecast (what-if on the user's latest Charge)

    @ViewBuilder private func damageForecast(_ r: DoseResponse) -> some View {
        // The Δ of going from the typical starting dose (1) to the previewed dose, applied
        // to the user's most recent outcome value as an honest "where you'd likely land".
        let fromDose = 1
        let delta = r.delta(fromDose: fromDose, toDose: previewDose)
        let projected = card.latestOutcome.map { max(0, min(card.outcomeCeiling, $0 + delta)) }
        let stepLabel = previewDose <= 1 ? String(localized: "no extra") : card.stepLabel(previewDose)

        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            // Overline and the dose stepper each get their own row — sharing one HStack
            // compressed the 0/1/2/3+ stepper and truncated its segments on narrow widths.
            Text(card.forecastOverline).strandOverline()
                .frame(maxWidth: .infinity, alignment: .leading)
            SegmentedPillControl(card.doseChoices, selection: $previewDose) { card.doseChoiceLabel($0) }
                .accessibilityLabel("Preview dose")
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(forecastSentence(delta: delta, projected: projected, stepLabel: stepLabel))
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            // Side by side only where both captions fit on their one line; else each tile takes the full width.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: NoopMetrics.gap) { doseTiles(r, projected: projected, stepLabel: stepLabel) }
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: NoopMetrics.gap) { doseTiles(r, projected: projected, stepLabel: stepLabel) }
            }
        }
    }

    @ViewBuilder private func doseTiles(_ r: DoseResponse, projected: Double?, stepLabel: String) -> some View {
        StatTile(label: "Per extra \(card.unitNoun)",
                 value: signed(r.perUnit, suffix: card.outcomeSuffix),
                 caption: r.priorDominated ? String(localized: "typical") : String(localized: "your data"),
                 accent: r.perUnit < 0 ? StrandPalette.statusCritical : StrandPalette.statusPositive)
        StatTile(label: "Tomorrow\u{2019}s \(card.outcomeName)",
                 value: projected.map { "\(Int($0.rounded()))\(card.outcomeSuffix)" } ?? "—",
                 caption: projected != nil ? String(localized: "projected · \(stepLabel)") : String(localized: "needs a recent day"),
                 accent: domain.color)
    }

    /// The substance inside a sentence: lower case, except in German, where a noun keeps its capital.
    private var substanceInSentence: String {
        AppLanguage.activeLocale.language.languageCode?.identifier == "de" ? card.unitLabel : card.unitLabel.lowercased()
    }

    /// Whole-phrase variants per direction and basis, so translators never see stitched
    /// lower/higher or basis fragments.
    private func forecastSentence(delta: Double, projected: Double?, stepLabel: String) -> String {
        if previewDose <= 1 {
            return String(localized: "No extra tonight. Your \(card.outcomeName) forecast stays where it is.")
        }
        let magText = "\(Int(abs(delta).rounded()))\(card.outcomeSuffix)"
        let lower = delta <= 0
        if card.response.priorDominated {
            return lower
                ? String(localized: "A \(stepLabel) tonight tends to line up with about \(magText) lower on tomorrow\u{2019}s \(card.outcomeName) for you, based on typical patterns.")
                : String(localized: "A \(stepLabel) tonight tends to line up with about \(magText) higher on tomorrow\u{2019}s \(card.outcomeName) for you, based on typical patterns.")
        }
        return lower
            ? String(localized: "A \(stepLabel) tonight tends to line up with about \(magText) lower on tomorrow\u{2019}s \(card.outcomeName) for you, based on \(card.response.nUser) of your \(substanceInSentence) days.")
            : String(localized: "A \(stepLabel) tonight tends to line up with about \(magText) higher on tomorrow\u{2019}s \(card.outcomeName) for you, based on \(card.response.nUser) of your \(substanceInSentence) days.")
    }

    // MARK: Bits

    private func honestyBanner(_ text: String, tone: StrandTone) -> some View {
        HStack(alignment: .top, spacing: NoopMetrics.space2) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tone == .neutral ? StrandPalette.textTertiary : StrandPalette.statusPositive)
            Text(text)
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(NoopMetrics.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopPanelSurface(cornerRadius: 8))
    }

    private func signed(_ v: Double, suffix: String) -> String {
        let mag = abs(v)
        let rounded = (mag * 10).rounded() / 10
        let sign = v < 0 ? "−" : (v > 0 ? "+" : "")
        // Show whole numbers without a trailing .0 for the small Charge magnitudes.
        let body = rounded == rounded.rounded() ? "\(Int(rounded))" : UnitFormatter.localizedMark(String(format: "%.1f", rounded))
        return "\(sign)\(body)\(suffix)"
    }

    /// Whole-string key per variant (never a concatenated localized tail on an a11y label).
    private func curveAccessibilityLabel(_ r: DoseResponse) -> String {
        r.priorDominated
            ? String(localized: "Dose-response curve. Each extra \(card.unitNoun) lines up with about \(signed(r.perUnit, suffix: card.outcomeSuffix)) on \(card.outcomeName), typical patterns.")
            : String(localized: "Dose-response curve. Each extra \(card.unitNoun) lines up with about \(signed(r.perUnit, suffix: card.outcomeSuffix)) on \(card.outcomeName), your own data.")
    }
}

// MARK: - Dose curve chart
//
// A compact line+area chart of the prior-shrunk curve: dose on x (0…max), the modelled
// outcome DELTA on y. Drawn with the house Path idiom (no extra dependency) so it sits
// in the design system. Zero-line is marked; the line is tinted to the domain colour.

private struct DoseCurveChart: View {
    let points: [DoseCurvePoint]
    let accent: Color
    let unitLabel: String
    let outcomeName: String

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let deltas = points.map(\.outcomeDelta)
            let maxAbs = max(1.0, (deltas.map(abs).max() ?? 1.0))
            // Symmetric y range around zero so the sign reads honestly.
            let yFor: (Double) -> CGFloat = { d in
                let t = (d / maxAbs + 1) / 2          // 0 (most negative) … 1 (most positive)
                return h - CGFloat(t) * h
            }
            let n = max(1, points.count - 1)
            let xFor: (Int) -> CGFloat = { i in CGFloat(i) / CGFloat(n) * w }
            let zeroY = yFor(0)

            ZStack(alignment: .topLeading) {
                // Zero baseline.
                Path { p in
                    p.move(to: CGPoint(x: 0, y: zeroY))
                    p.addLine(to: CGPoint(x: w, y: zeroY))
                }
                .stroke(StrandPalette.hairlineStrong, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

                // Filled area between the curve and the zero line.
                Path { p in
                    guard !points.isEmpty else { return }
                    p.move(to: CGPoint(x: xFor(0), y: zeroY))
                    for (i, pt) in points.enumerated() {
                        p.addLine(to: CGPoint(x: xFor(i), y: yFor(pt.outcomeDelta)))
                    }
                    p.addLine(to: CGPoint(x: xFor(points.count - 1), y: zeroY))
                    p.closeSubpath()
                }
                .fill(LinearGradient(colors: [accent.opacity(0.22), accent.opacity(0.03)],
                                     startPoint: .top, endPoint: .bottom))

                // The curve line.
                Path { p in
                    for (i, pt) in points.enumerated() {
                        let point = CGPoint(x: xFor(i), y: yFor(pt.outcomeDelta))
                        if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
                    }
                }
                .stroke(accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))

                // Dose markers.
                ForEach(points.indices, id: \.self) { i in
                    Circle()
                        .fill(accent)
                        .frame(width: 5, height: 5)
                        .position(x: xFor(i), y: yFor(points[i].outcomeDelta))
                }
            }
        }
        .accessibilityElement()
    }
}

// MARK: - View-model
//
// Reads the stored effect rows (90 days, or all days when the last 90 hold nothing to show), names each behaviour
// in the app's language and shapes the cards. No statistics here.

@MainActor
final class InsightsHubViewModel: ObservableObject {

    // MARK: Outcome

    enum Outcome: String, CaseIterable, Identifiable {
        case recovery, hrv, sleep, rhr
        var id: String { rawValue }
        var label: String {
            switch self {
            case .recovery: return String(localized: "Charge")
            case .hrv:      return "HRV"
            case .sleep:    return String(localized: "Rest")
            case .rhr:      return "RHR"
            }
        }
        /// The outcome key of the stored rows.
        var key: String {
            switch self {
            case .recovery: return "recovery"
            case .hrv:      return "hrv"
            case .sleep:    return "sleep_performance"
            case .rhr:      return "rhr"
            }
        }
        var outcomeName: String {
            switch self {
            case .recovery: return String(localized: "Charge")
            case .hrv:      return "HRV"
            case .sleep:    return String(localized: "Rest")
            case .rhr:      return String(localized: "Resting HR")
            }
        }
        var higherIsBetter: Bool { self != .rhr }
        var domain: DomainTheme {
            switch self {
            case .recovery: return .charge
            case .hrv, .sleep: return .rest
            case .rhr: return .stress
            }
        }
        func format(_ v: Double) -> String {
            switch self {
            case .recovery, .sleep: return UnitFormatter.percent(v)
            case .hrv:              return "\(Int(v.rounded())) ms"
            case .rhr:              return "\(Int(v.rounded())) bpm"
            }
        }
    }

    /// One stored comparison as a card: the behaviour's name and look, and the figures the cards print.
    struct Mover: Identifiable {
        let row: BehaviourEffectRow
        let name: String
        let look: BehaviourLook.Look

        var id: String { row.behaviourId + "|" + row.outcome + "|" + row.kind }
        var lag: Int { row.lag }
        var delta: Double { JournalInsights.shownDelta(row) ?? 0 }
        /// The cards print the plain difference in the outcome's own unit.
        var pctChange: Double? { nil }
        var meanWith: Double { row.meanWith ?? 0 }
        var meanWithout: Double { row.meanWithout ?? 0 }
        var nWith: Int { row.nWith }
        var nWithout: Int { row.nWithout }
        var cohensD: Double { row.cohensD ?? 0 }
        var clear: Bool { row.stage == "clear" }
        var confidence: ScoreConfidence { clear ? .solid : row.stage == "tendency" ? .building : .calibrating }
        var sentence: String { ForgeEffectWording.line(delta: delta, percent: nil) }
    }

    // MARK: Published state

    @Published private(set) var loaded = false
    @Published private(set) var ranked: [Mover] = []
    @Published private(set) var doseCards: [DoseCard] = []

    private var movers: [Mover] = []
    private var currentOutcome: Outcome = .recovery

    // MARK: Load

    func load(repo: Repository) async {
        guard let store = await repo.storeHandle() else { loaded = true; return }
        var rows = (try? await store.behaviourEffects(window: "90")) ?? []
        if !rows.contains(where: \.shown) { rows = (try? await store.behaviourEffects(window: "all")) ?? [] }
        let settings = Dictionary(((try? await store.journalBehaviourSettings()) ?? []).map { ($0.id, $0) },
                                  uniquingKeysWith: { _, b in b })
        let symbols = Dictionary((await repo.journalBookEntries()).map { ($0.id, $0.symbol) }, uniquingKeysWith: { a, _ in a })
        let language = Repository.journalLanguageTag

        func look(_ key: String) -> BehaviourLook.Look {
            let base = BehaviourLook.of(JournalAnswers.displayName(key, languageTag: "en", settings: settings))
            let symbol = symbols[key.split(separator: ".").first.map(String.init) ?? key]
            return BehaviourLook.Look(symbol: symbol ?? base.symbol, accent: base.accent, tint: base.tint)
        }
        movers = rows.filter { $0.shown && $0.kind == "occurrence" }.map {
            Mover(row: $0, name: JournalAnswers.displayName($0.behaviourId, languageTag: language, settings: settings),
                  look: look($0.behaviourId))
        }

        // The per-unit cards, alcohol first, each on its usual outcome.
        let latest = repo.days.max { $0.day < $1.day }
        var cards: [DoseCard] = []
        for behavior in DosedBehavior.allCases {
            let outcomeName = DoseResponsePriors.defaultOutcome(for: behavior)
            let key = Self.outcomeKey(forEngineName: outcomeName)
            guard let row = rows.first(where: { $0.behaviourId == behavior.rawValue && $0.outcome == key && $0.kind == "amount" }),
                  let response = JournalInsights.doseResponse(row, outcomeName: outcomeName) else { continue }
            let latestValue = key == "hrv" ? latest?.avgHrv : latest?.recovery
            cards.append(DoseCard(behavior: behavior, response: response, latestOutcome: latestValue))
        }
        doseCards = cards
        loaded = true
        rankFor(currentOutcome)
    }

    /// The movers for an outcome, clear ones first, then by size.
    func rankFor(_ outcome: Outcome) {
        currentOutcome = outcome
        ranked = movers.filter { $0.row.outcome == outcome.key }
            .sorted { ($0.clear ? 1 : 0, abs($0.cohensD)) > ($1.clear ? 1 : 0, abs($1.cohensD)) }
    }

    /// The outcome key for a prior's outcome name ("Charge" is recovery, "HRV" is hrv).
    nonisolated static func outcomeKey(forEngineName name: String) -> String {
        switch name {
        case "Charge": return "recovery"
        case "HRV":    return "hrv"
        case "Rest":   return "sleep_performance"
        case "Resting HR": return "rhr"
        default:       return "recovery"
        }
    }

    // MARK: Dose card view-data

    struct DoseCard: Identifiable {
        let behavior: DosedBehavior
        let response: DoseResponse
        /// The wearer's most recent outcome value (for the evening what-if anchor).
        let latestOutcome: Double?

        var id: String { behavior.rawValue }
        /// The score as the app calls it; the engine's own name is only a key.
        var outcomeName: String {
            let key = InsightsHubViewModel.outcomeKey(forEngineName: response.outcome)
            return Outcome.allCases.first { $0.key == key }?.outcomeName ?? response.outcome
        }

        var title: String {
            switch behavior {
            case .alcohol:  return String(localized: "Alcohol")
            case .caffeine: return String(localized: "Caffeine")
            }
        }
        var symbol: String {
            switch behavior {
            case .alcohol:  return "wineglass"
            case .caffeine: return "cup.and.saucer.fill"
            }
        }
        /// One unit in copy: a drink, or 100 mg of caffeine.
        var unitNoun: String {
            switch behavior {
            case .alcohol:  return String(localized: "drink")
            case .caffeine: return String(localized: "100 mg")
            }
        }
        /// The label used in "N of your X days".
        var unitLabel: String {
            switch behavior {
            case .alcohol:  return String(localized: "drink")
            case .caffeine: return String(localized: "caffeine")
            }
        }

        /// Outcome units suffix for the forecast tiles.
        var outcomeSuffix: String { outcomeName == "HRV" ? " ms" : UnitFormatter.percentSuffix }
        /// Clamp ceiling for the projected outcome (Charge/Rest are 0 to 100; HRV is open).
        var outcomeCeiling: Double { outcomeName == "HRV" ? 400 : 100 }

        var forecastOverline: String {
            switch behavior {
            case .alcohol:  return String(localized: "Tonight\u{2019}s forecast")
            case .caffeine: return String(localized: "Caffeine forecast")
            }
        }

        /// The steps the evening stepper offers (0 to maxCurveDose drinks or hundreds of mg).
        var doseChoices: [Int] { Array(0...DoseResponseEngine.maxCurveDose) }
        func doseChoiceLabel(_ d: Int) -> String {
            let top = d >= DoseResponseEngine.maxCurveDose
            switch behavior {
            case .alcohol:  return top ? "\(d)+" : "\(d)"
            case .caffeine: return top ? "\(d * 100)+" : "\(d * 100)"
            }
        }
        /// The whole step phrase for forecast copy, one key per variant.
        func stepLabel(_ d: Int) -> String {
            let top = d >= DoseResponseEngine.maxCurveDose
            switch behavior {
            case .alcohol:
                return top ? String(localized: "\(d)+ drinks") : String(localized: "\(d) drinks")
            case .caffeine:
                return top ? String(localized: "\(d * 100)+ mg caffeine") : String(localized: "\(d * 100) mg caffeine")
            }
        }
    }
}

// MARK: - Preview

#if DEBUG
@MainActor
private func hubPreviewRepo() -> Repository {
    let repo = Repository(deviceId: "preview")
    repo.loaded = true
    return repo
}

#Preview("Insights Hub") {
    InsightsHubView()
        .environmentObject(hubPreviewRepo())
        .frame(width: 920, height: 980)
        .preferredColorScheme(.dark)
}
#endif

/// What a journal question is about, read from its words, so its coach card gets a fitting picture and
/// colour. Unknown questions get a neutral journal look rather than a guess.
enum BehaviourLook {
    struct Look { let symbol: String; let accent: String; let tint: Color }

    static func of(_ question: String) -> Look {
        let q = question.lowercased()
        func has(_ words: String...) -> Bool { words.contains { q.contains($0) } }
        if has("caffeine", "coffee", "koffein", "kaffee") { return Look(symbol: "cup.and.saucer.fill", accent: "moon.fill", tint: StrandPalette.metricAmber) }
        if has("alcohol", "alkohol", "wine", "beer", "drink") { return Look(symbol: "wineglass.fill", accent: "moon.zzz.fill", tint: StrandPalette.metricRose) }
        if has("stress") { return Look(symbol: "cloud.bolt.fill", accent: "wind", tint: StrandPalette.metricCyan) }
        if has("screen", "phone", "bildschirm") { return Look(symbol: "iphone", accent: "moon.fill", tint: .indigo) }
        if has("sauna", "hot") { return Look(symbol: "flame.fill", accent: "drop.fill", tint: StrandPalette.effortColor) }
        if has("meal", "eat", "food", "essen", "dinner") { return Look(symbol: "fork.knife", accent: "clock.fill", tint: .orange) }
        if has("exercise", "workout", "train", "sport", "run") { return Look(symbol: "figure.run", accent: "bolt.fill", tint: StrandPalette.chargeColor) }
        if has("sick", "ill", "krank", "unwell") { return Look(symbol: "cross.case.fill", accent: "thermometer.medium", tint: .red) }
        if has("travel", "reise", "flight") { return Look(symbol: "airplane", accent: "globe.europe.africa.fill", tint: .blue) }
        if has("meditat", "breath", "atem", "relax") { return Look(symbol: "wind", accent: "leaf.fill", tint: .teal) }
        if has("sun", "outside", "outdoor", "daylight") { return Look(symbol: "sun.max.fill", accent: "leaf.fill", tint: .yellow) }
        if has("water", "hydrat", "wasser") { return Look(symbol: "drop.fill", accent: "sparkle", tint: .cyan) }
        if has("sleep", "nap", "bed", "schlaf") { return Look(symbol: "moon.zzz.fill", accent: "star.fill", tint: StrandPalette.restColor) }
        return Look(symbol: "book.closed.fill", accent: "pencil", tint: StrandPalette.metricPurple)
    }
}

/// How many days stand behind a with/without comparison, in words rather than a statistician's "n = 5": the
/// days with the habit and the days without it. Shared by every What works card so they say it one way.
enum EffectDayCounts {
    /// "5 days with, 37 without".
    static func phrase(with: Int, without: Int) -> String {
        with == 1 ? String(localized: "1 day with, \(without) without")
            : String(localized: "\(with) days with, \(without) without")
    }

    /// "5 days" for a tile caption that already says with or without.
    static func days(_ n: Int) -> String {
        n == 1 ? String(localized: "1 day") : String(localized: "\(n) days")
    }
}
