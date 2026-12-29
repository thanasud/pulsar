#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

// Analysis migration required: no. Presentation of stored nights only; the gap to the need is the core's
// `SleepNeedGap` over the need each night was already scored with.

/// The one place the Sleep page resolves a night against its need. The head's sentence and the
/// hours-against-need ring in `ForgeNightBreakdown` both read it, so they cannot name different gaps or
/// different needs for the same night.
@MainActor
enum ForgeNightNeed {
    /// The local day the night ended on: the key its stored row and its need are filed under.
    static func wakeDay(_ night: Night) -> String {
        Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(night.session.endTs)))
    }

    /// The need this night was scored with: an imported figure for that day wins, else the one stored beside
    /// its Rest score (AI-34).
    static func needMin(_ night: Night, repo: Repository) -> Double {
        let day = wakeDay(night)
        return repo.importedSleep[day]?.needMin ?? SleepModel.needMin(forDay: day, restTraits: repo.restTraits)
    }

    static func gap(_ night: Night, repo: Repository) -> SleepNeedGap? {
        SleepNeedGap.resolve(asleepMin: night.stages.asleep, needMin: needMin(night, repo: repo))
    }

    /// "1 h 12 min", "45 min", "2 h": a length said in words rather than on a clock face.
    nonisolated static func durationWords(_ minutes: Int) -> String {
        let m = max(0, minutes)
        if m < 60 { return String(localized: "\(m) min") }
        if m % 60 == 0 { return String(localized: "\(m / 60) h") }
        return String(localized: "\(m / 60) h \(m % 60) min")
    }

    /// The night against its need in one line.
    static func sentence(_ gap: SleepNeedGap) -> String {
        switch gap {
        case .onNeed: return String(localized: "Right on your need")
        case .more(let m): return String(localized: "\(durationWords(m)) more than you need")
        case .short(let m): return String(localized: "\(durationWords(m)) short of your need")
        }
    }

    /// "+1:12", "−1:13", "0:00": the gap on the ring, in the clock form the page writes lengths in.
    static func signedClock(_ minutes: Int) -> String {
        let clock = ForgeTodayView.hoursMinutes(Double(abs(minutes)))
        if minutes == 0 { return clock }
        return (minutes > 0 ? "+" : "\u{2212}") + clock
    }
}

/// The head of the Sleep page: the night in words. When the wearer fell asleep and woke, large and first; under
/// them the time asleep, the gap to the need, and Rest as a ring beside it. While last night is still syncing or
/// being worked out the head says so on its first line and keeps the night it already has below, so the page never
/// empties while it waits.
struct ForgeSleepHead: View {
    let night: Night
    /// "Asleep last night" or "Asleep, Thu to Fri": the night the figures belong to.
    let overline: String
    let rest: Double?
    @EnvironmentObject private var repo: Repository
    let gap: SleepNeedGap?
    @Environment(\.dynamicTypeSize) private var typeSize
    let typicalAsleepMin: Double?
    /// How many nights that usual stands on (`NightSummaryFacts.typicalAsleepNights`).
    var typicalNights: Int = 0
    /// The newest night's wake time, for the status line (nil when no night is known).
    let latestWakeTs: Int?
    /// Held off until the page has read its nights, so the status never flashes on open.
    let showsStatus: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if showsStatus {
                SleepFreshnessNote(latestWakeTs: latestWakeTs) { words in statusLine(words) }
            }
            if night.session.endTs > night.session.effectiveStartTs {
                clockRow
                Rectangle().fill(ForgeColor.separator).frame(height: 0.5)
            }
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: NoopMetrics.gap))
                : AnyLayout(HStackLayout(alignment: .center, spacing: NoopMetrics.cardPadding))
            layout {
                NavigationLink(value: TabRoute.metric("sleep_total_min")) { durationBlock }
                    .buttonStyle(LiquidPressStyle())
                if !typeSize.isAccessibilitySize { Spacer(minLength: NoopMetrics.space2) }
                NavigationLink(value: restRoute) { ForgeHeadRestRing(rest: rest) }
                    .buttonStyle(LiquidPressStyle())
            }
            if rest != nil, case .short = gap, !repo.activeDeviceIsOura, !repo.activeDeviceIsAppleWatch {
                Text("Your score also reflects sleep efficiency, regularity, and time in deep and REM sleep.")
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

    /// An earlier night opens its own day; the page of the newest one describes last night.
    private var restRoute: ForgeRoute {
        func day(_ ts: Int) -> String { Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(ts))) }
        let wake = day(night.session.endTs)
        guard let latestWakeTs, wake < day(latestWakeTs) else { return .rest(rest) }
        return .scoreDay(.rest, day: wake)
    }

    private func statusLine(_ words: SleepFreshnessWords) -> some View {
        let working = words.status == .syncing || words.status == .calculating
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: words.symbol)
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(ForgeColor.accent)
                    .symbolEffect(.pulse, options: .repeating, isActive: working)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(words.title).font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                    if let message = words.message {
                        Text(message).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            if !working { StrapSyncButton() }
            Rectangle().fill(ForgeColor.separator).frame(height: 0.5)
        }
    }

    /// The two times side by side; one above the other when a 12-hour clock or large text does not fit.
    private var clockRow: some View {
        let asleep = clock("Fell asleep", symbol: "moon.fill", time: night.onsetText)
        let woke = clock("Woke up", symbol: "sun.max.fill", time: night.wakeText)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: NoopMetrics.cardPadding) {
                asleep
                Rectangle().fill(ForgeColor.separator).frame(width: 0.5)
                woke
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                asleep
                Rectangle().fill(ForgeColor.separator).frame(height: 0.5)
                woke
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Fell asleep \(night.onsetText), woke up \(night.wakeText)"))
    }

    private func clock(_ name: LocalizedStringKey, symbol: String, time: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: symbol).foregroundStyle(ForgeColor.restInk)
                Text(name).foregroundStyle(ForgeColor.secondary)
            }
            .font(ForgeFont.caption)
            Text(verbatim: time)
                .font(ForgeFont.figure(34)).foregroundStyle(ForgeColor.text)
                .lineLimit(1).fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var durationBlock: some View {
        let asleep = night.stages.asleep
        VStack(alignment: .leading, spacing: 4) {
            Text(overline).font(ForgeFont.overDate).foregroundStyle(ForgeColor.secondary)
            if asleep > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(verbatim: ForgeTodayView.hoursMinutes(asleep))
                        .font(ForgeFont.figure(34)).foregroundStyle(ForgeColor.text)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Text("h").font(.system(.title3, weight: .medium)).foregroundStyle(ForgeColor.secondary)
                }
                let needMinutes = ForgeNightNeed.needMin(night, repo: repo)
                if needMinutes.isFinite, needMinutes > 0 {
                    Text("Need \(ForgeSleepView.durationText(needMinutes))")
                        .font(ForgeFont.body.weight(.medium)).foregroundStyle(ForgeColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let gap {
                    // A chip under the duration: the night's verdict against its need, read before anything else.
                    Text(ForgeNightNeed.sentence(gap))
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(ForgeColor.restInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Capsule().fill(ForgeColor.restInk.opacity(0.14)))
                }
                if let typicalAsleepMin {
                    Text(ForgeSleepView.usualText(typicalAsleepMin, nights: typicalNights))
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("No sleep was measured for this night.")
                    .font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Rest as a small ring for the head: the score in the middle, its word under the name.
struct ForgeHeadRestRing: View {
    let rest: Double?
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var fraction: Double { min(max((rest ?? 0) / 100, 0), 1) }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(ForgeColor.rest.opacity(ForgeOpacity.wash), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: drawn ? fraction : 0)
                    .stroke(AngularGradient(colors: [ForgeColor.rest.opacity(0.65), ForgeColor.rest], center: .center,
                                            startAngle: .degrees(0), endAngle: .degrees(360 * max(fraction, 0.01))),
                            style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if let rest {
                    Text(verbatim: "\(Int(rest.rounded()))")
                        .font(ForgeFont.figure(22)).foregroundStyle(ForgeColor.text)
                        .lineLimit(1).minimumScaleFactor(0.7)
                } else {
                    Image(systemName: "moon.zzz").font(.system(.body)).foregroundStyle(ForgeColor.tertiary)
                }
            }
            .frame(width: 68, height: 68)
            Text(DomainTheme.rest.productName).font(.system(.caption, weight: .semibold)).foregroundStyle(ForgeColor.text)
            Text(rest.map { ForgeToday.restWord($0) } ?? String(localized: "Not scored yet"))
                .font(.system(.caption2)).foregroundStyle(ForgeColor.secondary)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(DomainTheme.rest.productName))
        .accessibilityValue(Text(rest.map { "\(ForgeShareRing.percent($0)), \(ForgeToday.restWord($0))" }
                                 ?? String(localized: "Not scored yet")))
        .revealWhenVisible {
            if reduceMotion { drawn = true; return }
            withAnimation(.spring(response: 0.9, dampingFraction: 0.9)) { drawn = true }
        }
    }
}
#endif
