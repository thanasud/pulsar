import SwiftUI
import StrandAnalytics
import StrandCore
import StrandDesign
import WhoopStore

/// The Momentum dashboard — the whole ranked feed, where the Today card shows only its top entry.
///
/// The card answers "what is the one thing right now". This answers "what is going on with me today",
/// which is a different question and needs room: the leading message drawn large, then everything else
/// grouped by how much it matters, each with the evidence behind it rather than just a sentence.
///
/// **The graphics are data, not decoration.** Every visual here is an existing design-system component
/// fed with series the app already holds — `Sparkline` for a trend, `PipBar` for a week's sessions,
/// `GlowRing` for a completion fraction. That is deliberate: it makes the screen rich WITHOUT depending
/// on artwork that does not exist yet, so nothing looks unfinished while illustrations are outstanding.
/// The hand-painted washes appear only where `MomentumScene` actually maps one.
struct MomentumView: View {
    /// The ranked feed, top-first, as the Today screen resolved it.
    let messages: [MomentumMessage]
    /// False when no feed has been resolved YET. Distinct from an empty feed: "nothing to flag" is a
    /// real, honest answer, but claiming it before anything has been worked out would be a lie.
    var isResolved: Bool = true
    /// Recent daily rows, for the small evidence charts beside a message.
    var recentDays: [DailyMetric] = []
    /// Runs a message's action.
    var onAction: (MomentumDestination) -> Void = { _ in }
    /// Which destinations THIS host can actually open. An action outside the set is not drawn at all
    /// rather than drawn dead: the Today sheet can flip every one of Today's own sheets, the standalone
    /// screen (More index / macOS sidebar) has no such state and can only serve some. A visible button
    /// that does nothing is the defect this exists to prevent.
    var availableDestinations: Set<MomentumDestination> = [
        .chargeBreakdown, .goalJourney, .plan, .liveSession,
    ]
    /// The new design's open row.
    @State private var openMessage: String?

    var body: some View {
        ScreenScaffold(title: NoopVisualStyle.skin == .forge ? "What matters today" : "Momentum",
                       subtitle: classicOnlySubtitle("What matters most for you right now")) {
            if !isResolved {
                unresolvedState
            } else if messages.isEmpty {
                emptyState
            } else if NoopVisualStyle.skin == .forge {
                forgeBody
            } else {
                if let lead = messages.first {
                    hero(lead)
                }
                ForEach(MomentumTier.allCases) { tier in
                    let group = messages.dropFirst().filter { tier.contains($0.kind) }
                    if !group.isEmpty {
                        section(tier, Array(group))
                    }
                }
            }
        }
        .pagePicture("bolt.horizontal.fill", accent: "arrow.up.right", tint: StrandPalette.metricAmber)
    }

    // MARK: - New design

    /// The new design's feed: what could move most first, what is going well under it. A row opens in place
    /// to show what it rests on and what can be done about it.
    @ViewBuilder
    private var forgeBody: some View {
        let open = messages.filter { $0.tone != .positive }
        let going = messages.filter { $0.tone == .positive }
        // One advice line, on the top row: two rows' advice could contradict each other.
        if !open.isEmpty { forgeGroup(open, advises: true) }
        if !going.isEmpty {
            ForgeSectionHeading("Going well")
            forgeGroup(going)
        }
    }

    private func forgeGroup(_ group: [MomentumMessage], advises: Bool = false) -> some View {
        NoopCard(padding: NoopMetrics.space3) {
            VStack(spacing: 0) {
                ForEach(Array(group.enumerated()), id: \.offset) { index, message in
                    if index > 0 { Divider().overlay(StrandPalette.hairline).padding(.leading, 52) }
                    forgeRow(message, advises: advises && index == 0)
                }
            }
        }
    }

    @ViewBuilder
    private func forgeRow(_ m: MomentumMessage, advises: Bool) -> some View {
        let isOpen = openMessage == m.headline
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Button {
                withAnimation(.snappy) { openMessage = isOpen ? nil : m.headline }
            } label: {
                HStack(alignment: .top, spacing: NoopMetrics.space3) {
                    Image(systemName: MomentumSymbol.name(for: m.kind))
                        .font(StrandFont.subhead.weight(.semibold))
                        .foregroundStyle(StrandPalette.forgeOnAccent)
                        .frame(width: 40, height: 40)
                        .background(m.tone == .neutral ? StrandPalette.forgeAccent : tint(m),
                                    in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.headline)
                            .font(StrandFont.subhead.weight(.semibold))
                            .foregroundStyle(StrandPalette.textPrimary)
                            .multilineTextAlignment(.leading)
                        // Whole, never cut to two lines (owner 2026-11-28): the row says all it has to say
                        // without a tap, and what to do about it with it.
                        Text(m.detail)
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        MomentumAnswers(message: m, tint: MomentumTint.color(for: m.tone))
                        if advises, let line = m.actionLine, !line.isEmpty {
                            Text(line)
                                .font(StrandFont.caption.weight(.medium))
                                .foregroundStyle(StrandPalette.textPrimary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 2)
                        }
                    }
                    Spacer(minLength: NoopMetrics.space1)
                    if let delta = m.pageDelta {
                        Text(delta)
                            .font(StrandFont.number(15).monospacedDigit())
                            .foregroundStyle(StrandPalette.textPrimary)
                    }
                }
                .padding(.vertical, NoopMetrics.space2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOpen ? .isSelected : [])
            #if os(iOS)
            sessionLink(m)
            #endif
            if isOpen {
                VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                    evidence(m)
                    if let action = m.action, availableDestinations.contains(action.destination) {
                        Button(action.title) { onAction(action.destination) }
                            .buttonStyle(.noopSecondary)
                    }
                    #if os(iOS)
                    MomentumDoneButton(kind: m.kind)
                    #endif
                    // A question about this row takes the row's own words and figures along
                    // (`MomentumCoachContext`), so the coach answers about what the reader just opened.
                    CoachCardButton(context: MomentumCoachContext.card(m))
                }
                .padding(.leading, 52)
                .padding(.bottom, NoopMetrics.space2)
                .transition(.opacity)
            }
        }
    }

    #if os(iOS)
    /// The session a rating row asks about, by name and date, and the way into it. Its key is "start:sport".
    @ViewBuilder
    private func sessionLink(_ m: MomentumMessage) -> some View {
        let parts = (m.kind == .workoutMoment ? m.answerKey : nil)?.split(separator: ":", maxSplits: 1) ?? []
        if parts.count == 2, let start = Int(parts[0]) {
            let sport = String(parts[1])
            let when = Date(timeIntervalSince1970: TimeInterval(start)).formatted(
                .dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute().locale(AppLanguage.activeLocale))
            NavigationLink {
                ForgeWorkoutDetailHost(startTs: start, sport: sport)
            } label: {
                HStack(spacing: NoopMetrics.space1) {
                    Text(verbatim: "\(WorkoutSource.localizedDisplaySport(sport)) · \(when)")
                    Image(systemName: "chevron.right").accessibilityHidden(true)
                }
                .font(StrandFont.caption.weight(.semibold))
                .foregroundStyle(StrandPalette.accent)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, 52)
        }
    }
    #endif

    // MARK: - Empty

    /// An honest empty state. The feed returning nothing is a real outcome — it means there is nothing
    /// true to flag — so it says that rather than filling the screen with something invented.
    private var emptyState: some View {
        NoopCard(padding: NoopMetrics.cardPadding, tint: StrandPalette.chargeColor) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Nothing to flag right now")
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text("Momentum stays quiet when there's nothing worth acting on. Wear the strap and log your day, and it fills in.")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Shown when the feed has not been worked out yet. The assembly lives on the Today screen (see
    /// `MomentumStore`), so opening this from the index on a cold launch can genuinely arrive first.
    private var unresolvedState: some View {
        NoopCard(padding: NoopMetrics.cardPadding, tint: StrandPalette.chargeColor) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Working out what matters")
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text("Open Today once and this fills in.")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Hero

    /// The leading message at full size: its illustration (where one exists), a completion ring for a
    /// message that HAS a fraction, the headline, and its action as a real button.
    @ViewBuilder
    private func hero(_ m: MomentumMessage) -> some View {
        NoopCard(padding: NoopMetrics.cardPadding, tint: tint(m)) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 16) {
                    if let p = m.progress {
                        GlowRing(fraction: p.fraction, value: p.fraction * 100,
                                 format: { UnitFormatter.percent($0) },
                                 color: tint(m), diameter: 78, lineWidth: 8)
                    } else {
                        iconTile(m, size: 56, symbolSize: 24)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(m.headline)
                            .font(StrandFont.title2)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(m.detail)
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        MomentumAnswers(message: m, tint: MomentumTint.color(for: m.tone))
                    }
                }
                if let line = m.actionLine {
                    Text(line)
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                evidence(m)
                if let action = m.action, availableDestinations.contains(action.destination) {
                    // Secondary, not the gold/accent primary. The card's TINT is its signal — green for a
                    // good read, red for a bad one — and a full-width accent CTA sitting inside it
                    // overrides exactly the colour the message is trying to communicate. Neutral chrome
                    // keeps the tone the loudest thing on the card.
                    Button { onAction(action.destination) } label: {
                        Text(action.title)
                    }
                    .buttonStyle(.noopSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(alignment: .top) { wash(m, height: 140, opacity: 0.26) }
    }

    // MARK: - Grouped rest

    @ViewBuilder
    private func section(_ tier: MomentumTier, _ group: [MomentumMessage]) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            Text(tier.title).strandOverline()
            ForEach(Array(group.enumerated()), id: \.offset) { _, m in
                row(m)
            }
        }
    }

    @ViewBuilder
    private func row(_ m: MomentumMessage) -> some View {
        NoopCard(padding: 14, tint: tint(m)) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 12) {
                    iconTile(m, size: 38, symbolSize: 16)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(m.headline)
                            .font(StrandFont.headline)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(m.detail)
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        MomentumAnswers(message: m, tint: MomentumTint.color(for: m.tone))
                        if let line = m.actionLine {
                            Text(line)
                                .font(StrandFont.footnote)
                                .foregroundStyle(StrandPalette.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                    if let delta = m.deltaText {
                        Text(delta)
                            .font(StrandFont.footnote.weight(.semibold))
                            .foregroundStyle(tint(m))
                    }
                }
                evidence(m)
                if let action = m.action, availableDestinations.contains(action.destination) {
                    Button { onAction(action.destination) } label: {
                        HStack(spacing: 3) {
                            Text(action.title).font(StrandFont.footnote.weight(.semibold))
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                        }
                        .foregroundStyle(tint(m))
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Evidence

    /// The chart that shows WHY a message is on screen. Each kind gets the one visual that actually
    /// carries its argument, and nothing gets a chart just to have one: a message with no series behind
    /// it renders no chart rather than a flat placeholder line.
    @ViewBuilder
    private func evidence(_ m: MomentumMessage) -> some View {
        switch m.kind {
        case .hrvTrend:
            series(recentDays.suffix(21).compactMap(\.avgHrv).filter { $0 > 0 }, tint: tint(m))
        case .recoveryRead:
            series(recentDays.suffix(21).compactMap(\.recovery), tint: tint(m))
        case .restDayNeeded:
            series(recentDays.suffix(14).compactMap(\.strain), tint: tint(m))
        // Both are arguments about the same series: one names the debt, the other the night that starts
        // clearing it, so both show the sleep the argument is made from.
        case .sleepCatchUp, .bedtimeTarget:
            series(recentDays.suffix(14).compactMap(\.totalSleepMin).map { $0 / 60 }, tint: tint(m))
        // The alert fires on several signals at once; strain is the one this screen holds a series for,
        // and showing it is honest about what is being read rather than implying it is the whole case.
        case .healthAlert:
            series(recentDays.suffix(14).compactMap(\.strain), tint: tint(m))
        case .stepGoal, .stepsBelowUsual:
            series(recentDays.suffix(14).compactMap(\.steps).map(Double.init), tint: tint(m))
        case .weeklyTrainingGoal, .milestone, .weightMilestone, .streak, .goalCheckIn:
            if let p = m.progress {
                VStack(alignment: .leading, spacing: 4) {
                    PipBar(value: p.fraction * 100, range: 0...100, segments: 20,
                           tint: tint(m), height: 8)
                    Text(p.label)
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
            }
        // No series behind these: a battery reading and a cycle phase are states, not trends this screen
        // holds history for. No chart beats a flat placeholder line.
        case .statusOverride, .calibrating, .planDeviation, .trainingSuggestion,
             .strapBattery, .cyclePhase, .trainingAdvice, .trainingNote, .morningTalk, .workoutMoment,
             .experimentReminder, .backOnFeet, .caughtUp, .firstCharge, .learnedNew:
            EmptyView()
        }
    }

    /// A sparkline, but only when there is enough of a series to mean anything. Two points is a line
    /// segment, not a trend, and drawing one would overstate what the app knows.
    @ViewBuilder
    private func series(_ values: [Double], tint: Color) -> some View {
        if values.count >= 5 {
            Sparkline(values: values,
                      gradient: Gradient(colors: [tint.opacity(0.55), tint]),
                      showsArea: true, showsHead: true)
                .frame(height: 34)
        }
    }

    // MARK: - Shared bits

    private func iconTile(_ m: MomentumMessage, size: CGFloat, symbolSize: CGFloat) -> some View {
        ZStack {
            Image(systemName: MomentumSymbol.name(for: m.kind))
                .font(.system(size: symbolSize, weight: .semibold))
                .foregroundStyle(tint(m))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// The optional hand-painted wash, under the same rules `SceneHeroBackground` enforces: flat image,
    /// top-aligned, faded downward, capped so it stays atmosphere rather than a photograph.
    @ViewBuilder
    private func wash(_ m: MomentumMessage, height: CGFloat, opacity: Double) -> some View {
        if let asset = MomentumScene.assetName(for: m.kind) {
            Image(asset)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(maxWidth: .infinity)
                .frame(height: height, alignment: .top)
                .clipped()
                .opacity(opacity)
                .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func tint(_ m: MomentumMessage) -> Color { MomentumTint.color(for: m.tone) }
}

#if os(iOS)
/// Ticks a message off for today: Today's Momentum row then names the next one. The page keeps the row.
private struct MomentumDoneButton: View {
    let kind: MomentumKind
    @AppStorage(MomentumDoneToday.key) private var raw = ""

    var body: some View {
        let day = Repository.logicalDayKey(Date())
        let done = MomentumDoneToday.isDone(kind, raw: raw, day: day)
        Button { raw = MomentumDoneToday.raw(adding: kind, to: raw, day: day) } label: {
            Label("Done", systemImage: done ? "checkmark.circle.fill" : "circle")
        }
        .buttonStyle(.noopSecondary)
        .disabled(done)
    }
}
#endif

// MARK: - Swipe to hide

/// A row of the Momentum tile on Today that is put away for today by swiping it to the left, as a notification is.
/// The Momentum page keeps every row (owner 2026-11-28: the page is where they are kept, the tile is what is new). Past a third of the
/// row's width it slides out and `onHide` runs; short of that it springs back. Only horizontal drags count, so the
/// page still scrolls under a finger moving up or down.
struct MomentumSwipeToHide<Content: View>: View {
    let onHide: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var offset: CGFloat = 0
    @State private var width: CGFloat = 1
    /// Any hide through here counts as having learnt the swipe, so `MomentumSwipeHint` stops saying it.
    @AppStorage(MomentumSwipeHint.seenKey) private var hintSeen = false

    var body: some View {
        content()
            .offset(x: offset)
            .opacity(1 - min(Double(-offset / max(width, 1)), 1) * 0.6)
            .background(alignment: .trailing) {
                Image(systemName: "eye.slash")
                    .font(StrandFont.subhead.weight(.semibold))
                    .foregroundStyle(StrandPalette.textTertiary)
                    .padding(.trailing, NoopMetrics.space3)
                    .opacity(offset < -24 ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .background(GeometryReader { proxy in
                Color.clear.onAppear { width = proxy.size.width }
            })
            // Beside the row's own tap, not under it: as a plain `.gesture` the row's button took the drag and a
            // swipe opened the row instead (seen in the simulator, 2026-11-28).
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)
                    .onChanged { value in
                        guard abs(value.translation.width) > abs(value.translation.height) else { return }
                        offset = min(0, value.translation.width)
                    }
                    .onEnded { value in
                        if value.translation.width < -width / 3 || value.predictedEndTranslation.width < -width * 0.6 {
                            withAnimation(.snappy) { offset = -width }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { hintSeen = true; onHide() }
                        } else {
                            withAnimation(.snappy) { offset = 0 }
                        }
                    }
            )
            .accessibilityAction(named: Text("Hide this message for today")) { hintSeen = true; onHide() }
    }
}

/// One line under a swipeable Momentum card until the wearer has swiped one away once (owner 2026-12-06): the swipe
/// had no visible sign, so it was only found by accident. The long press offers the same and stays unmentioned.
struct MomentumSwipeHint: View {
    static let seenKey = "forge.momentum.swipeHintSeen"
    @AppStorage(MomentumSwipeHint.seenKey) private var seen = false

    var body: some View {
        if !seen {
            Label("Swipe left to hide this for today.", systemImage: "hand.draw")
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Grouping

/// The headings the dashboard groups under — the same ladder `MomentumKind.tier` ranks by, given words.
/// Deriving the group from the kind's own tier (rather than a second hand-kept list) is what stops the
/// page's grouping and the feed's ordering from drifting apart.
enum MomentumTier: Int, CaseIterable, Identifiable {
    case urgent = 0, timeCritical = 1, goals = 2, trainingRecovery = 3, progress = 4, positive = 5

    var id: Int { rawValue }

    func contains(_ kind: MomentumKind) -> Bool { kind.tier == rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .urgent:           return "Right now"
        case .timeCritical:     return "Running out of time"
        case .goals:            return "Your goals"
        case .trainingRecovery: return "Training and recovery"
        case .progress:         return "Progress"
        case .positive:         return "Worth noting"
        }
    }
}

// MARK: - Shared look-up

/// Tone → colour, in one place so the card and the dashboard cannot tint the same message differently.
enum MomentumTint {
    /// `MomentumTone` → `StrandTone`, then the ONE tone-to-colour mapping the rest of the app already
    /// uses (`StatePill`, the Goals tile, connection dots). This used to be its own switch, and
    /// `.neutral` fell to `StrandPalette.accent` — the CHROME accent (brand mint by default), not a
    /// data colour at all. A neutral message (e.g. a step count with no verdict) rendered in a THIRD
    /// green next to Charge's real value-coloured green, which is exactly the kind of clash "give me
    /// Apple Health colours" was reacting to. Routing through `StrandTone` instead means `.neutral`
    /// resolves to `StrandPalette.textSecondary` — a muted grey that reads as "no verdict" rather than
    /// competing with the real status hues — and Momentum can never colour a tone differently from
    /// every other surface that uses the same word for it.
    static func color(for tone: MomentumTone) -> Color { strandTone(for: tone).color }

    static func strandTone(for tone: MomentumTone) -> StrandTone {
        switch tone {
        case .positive: return .positive
        case .neutral:  return .neutral
        case .caution:  return .warning
        case .critical: return .critical
        }
    }
}

/// Kind → SF Symbol, likewise shared. Exhaustive (no `default`) so a kind added later has to choose its
/// own symbol rather than silently inheriting a generic one.
enum MomentumSymbol {
    /// Reviewed one kind at a time on 2026-11-28 (owner: "ein passendes Icon, das gut aussieht"): every kind has its
    /// own symbol, filled, so the eye can tell a sleep debt from a bedtime and a rest day from a health warning, which
    /// shared a triangle and a moon before. Android's `momentumIcon` names the nearest Material icon for each.
    static func name(for kind: MomentumKind) -> String {
        switch kind {
        case .statusOverride:     return "pause.circle.fill"
        case .calibrating:        return "gauge.with.dots.needle.33percent"
        case .planDeviation:      return "calendar.badge.exclamationmark"
        case .weeklyTrainingGoal: return "calendar.badge.checkmark"
        case .milestone:          return "flag.checkered"
        case .weightMilestone:    return "scalemass.fill"
        case .restDayNeeded:      return "figure.mind.and.body"
        case .recoveryRead:       return "bolt.heart.fill"
        case .trainingSuggestion: return "figure.run"
        case .stepGoal:           return "figure.walk"
        case .stepsBelowUsual:    return "shoeprints.fill"
        case .sleepCatchUp:       return "bed.double.fill"
        case .streak:             return "flame.fill"
        // Not the waveform: that is the coach's own mark, and an HRV row wearing it read as a coach message.
        case .hrvTrend:           return "chart.line.uptrend.xyaxis"
        case .healthAlert:        return "exclamationmark.triangle.fill"
        case .bedtimeTarget:      return "moon.zzz.fill"
        case .strapBattery:       return "battery.25"
        case .cyclePhase:         return "drop.fill"
        case .goalCheckIn:        return "target"
        case .trainingAdvice:     return "figure.strengthtraining.functional"
        case .trainingNote:       return "sparkles"
        case .morningTalk:        return "sun.horizon.fill"
        case .workoutMoment:      return "medal.fill"
        case .experimentReminder: return "testtube.2"
        case .backOnFeet:         return "figure.walk.motion"
        case .caughtUp:           return "tray.and.arrow.down.fill"
        case .firstCharge:        return "bolt.circle.fill"
        case .learnedNew:         return "lightbulb.fill"
        }
    }

    /// The kind behind a timeline notice built from a Momentum message (`ForgeNotices.key`: the kind, or the kind
    /// and the template headline for goals), so the notice and the hint card wear the row's own symbol.
    static func kind(forNoticeKey key: String) -> MomentumKind? {
        MomentumKind(rawValue: String(key.split(separator: "|", maxSplits: 1).first ?? ""))
    }
}

/// Standalone host for the Momentum dashboard — what the More index (iOS) and the sidebar (macOS) open.
///
/// It renders the feed Today published rather than resolving one of its own; see `MomentumStore` for
/// why. Its actions deep-link through the shared app model, because unlike the Today card it has no
/// sheet state of its own to flip.
struct MomentumScreen: View {
    @ObservedObject private var store = MomentumStore.shared
    @EnvironmentObject private var repo: Repository
    #if os(iOS)
    @EnvironmentObject private var router: NavRouter
    @AppStorage(LiveSessionPrefs.betaKey) private var liveSessionsBeta = true
    #endif
    @State private var showGoalJourney = false

    /// What this surface can honour on its own. On iPhone the shell also opens Live Sessions through
    /// `NavRouter.openLiveSession()` while its toggle is on; Charge breakdown remains Today's sheet.
    private var servable: Set<MomentumDestination> {
        #if os(iOS)
        return liveSessionsBeta ? [.goalJourney, .liveSession] : [.goalJourney]
        #else
        return [.goalJourney]
        #endif
    }

    var body: some View {
        MomentumView(messages: store.messages,
                     isResolved: store.updatedAt != nil,
                     recentDays: store.recentDays.isEmpty ? repo.days : store.recentDays,
                     onAction: { destination in
                         switch destination {
                         case .goalJourney: showGoalJourney = true
                         #if os(iOS)
                         case .liveSession: if liveSessionsBeta { router.openLiveSession() }
                         #endif
                         default: break
                         }
                     },
                     availableDestinations: servable)
            .sheet(isPresented: $showGoalJourney) {
                NavigationStack {
                    CoachGoalJourneyScreen()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showGoalJourney = false }
                            }
                        }
                }
                .environmentObject(repo)
            }
    }
}
