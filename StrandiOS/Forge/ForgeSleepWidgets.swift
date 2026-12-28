#if os(iOS)
import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

/// The last main night on Today: hours asleep, how that compares with the usual, the night as a staircase of its
/// stages between bedtime and wake, and what each stage came to. Opens the Rest page.
///
/// The night comes from `ForgeRecentSleep`, the usual from `SleepGlance` (the Sleep page's own), so neither can differ
/// from the page the card opens.
struct ForgeLastNightWidget: View {
    @EnvironmentObject private var repo: Repository
    /// The last night this card or Today's timeline read in this run (the same resolver, `ForgeRecentSleep`), so a
    /// card built again draws at once; read again behind it.
    @State private var night: ForgeRecentSleep.Night? = ForgeLastNightWidget.knownNight()
    /// The nights have been read once: until then the card is loading, not "No night yet" (W2-7).
    @State private var loaded = ForgeLastNightWidget.knownNight() != nil

    /// Rounded as every other place prints this night: cut off, the card read a minute under the Sleep page.
    private var asleep: Int? { night.map { Int($0.asleepMinutes.rounded()) } }

    /// Over two columns: the hours, with bedtime to wake and the comparison under them.
    var compact: TileSize? = nil

    private var againstUsual: String? {
        guard let night, let asleep else { return nil }
        return SleepGlanceText.againstUsual(ForgeSleepGlance.make(repo: repo, asleep: asleep, wake: night.end))
    }

    private var restScore: Double? {
        TodaySnapshot.make(repo: repo, now: Date(), restSeries: []).rest
    }

    var body: some View {
        if let compact {
            ForgeCardTile(symbol: "moon.fill", label: String(localized: "Last night"),
                          value: asleep.map { "\($0 / 60):\(String(format: "%02d", $0 % 60))" }, unit: "h",
                          caption: compact == .medium ? night.flatMap { n in
                              ForgeMeasureWidget.joined(["\(Self.time(n.start)) – \(Self.time(n.end))", againstUsual])
                          } : nil,
                          tint: ForgeColor.rest, route: ForgeRoute.rest(restScore), loading: !loaded)
                .task(id: repo.reloadKey(.sleep, .daily)) { await load() }
        } else {
            full
        }
    }

    @ViewBuilder private var full: some View {
        ForgeWidgetCard(title: String(localized: "Last night"), symbol: "moon.fill", tint: ForgeColor.rest,
                        route: ForgeRoute.rest(restScore)) {
            if let night, let asleep {
                VStack(alignment: .leading, spacing: 2) {
                    ForgeDurationFigure(minutes: asleep)
                    if let againstUsual {
                        Text(verbatim: againstUsual).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    if night.runs.count > 1 {
                        ForgeStageStairs(runs: night.runs)
                    } else {
                        ForgeStageStrip(deep: night.deep, rem: night.rem, light: night.light, awake: night.awake)
                    }
                    // Bedtime and wake stand at the picture's own ends, so they are its axis and not a second line.
                    HStack {
                        Text(verbatim: Self.time(night.start))
                        Spacer(minLength: 8)
                        Text(verbatim: Self.time(night.end))
                    }
                    .font(ForgeFont.caption.monospacedDigit()).foregroundStyle(ForgeColor.secondary)
                }
                HStack(spacing: 16) {
                    stage(String(localized: "Deep"), night.deep, StrandPalette.sleepStageColor(.deep))
                    stage(String(localized: "Light"), night.light, StrandPalette.sleepStageColor(.light))
                    stage(String(localized: "REM"), night.rem, StrandPalette.sleepStageColor(.rem))
                    Spacer(minLength: 0)
                }
            } else if !loaded {
                // Still reading: the figure's and the stage strip's places, never "No night yet" (W2-7).
                VStack(alignment: .leading, spacing: 10) {
                    LoadingBar(width: 96, height: 24)
                    LoadingBar(width: 200, height: 10)
                }
                .accessibilityElement()
                .accessibilityLabel(Text("loading"))
            } else {
                ForgeTileEmpty(symbol: "bed.double.fill", text: String(localized: "No night yet."), tint: ForgeColor.rest)
            }
        }
        .task(id: repo.reloadKey(.sleep, .daily)) { await load() }
    }

    private func load() async {
        let latest = await ForgeRecentSleep.load(repo: repo, days: 3).nights.max { $0.end < $1.end }
        guard !Task.isCancelled else { return }
        night = latest
        loaded = true
        ForgeLastValues.keep(latest, ForgeLastValues.dayKey("lastNight"))
    }

    /// Today's latest night as this card last read it, else as Today's last full read holds it.
    static func knownNight() -> ForgeRecentSleep.Night? {
        if let kept: ForgeRecentSleep.Night = ForgeLastValues.value(ForgeLastValues.dayKey("lastNight")) { return kept }
        return ForgeTodayMemory.snapshot(day: Repository.logicalDayKey(Date()))?.nights.values.max { $0.end < $1.end }
    }

    private static func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(AppClock.formattingLocale))
    }

    private func stage(_ name: String, _ minutes: Double, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(verbatim: "\(name) \(ForgeTodayView.hoursMinutes(minutes))")
                .font(ForgeFont.caption.monospacedDigit()).foregroundStyle(ForgeColor.secondary)
        }
    }
}

/// `SleepGlance` from the day rows the app already holds, the ones the Sleep page reads its usual from.
enum ForgeSleepGlance {
    @MainActor static func make(repo: Repository, asleep: Int?, wake: Date?) -> SleepGlance {
        SleepGlance.make(asleepMinutes: asleep, wakeDay: wake.map { Repository.localDayKey($0) },
                         days: repo.days.map { (day: $0.day, asleepMin: $0.totalSleepMin) },
                         today: Repository.logicalDayKey(Date()))
    }
}

/// A length as Apple writes one: the figures large, their units small beside them.
struct ForgeDurationFigure: View {
    let minutes: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(verbatim: "\(minutes / 60)").font(ForgeFont.figure(28)).foregroundStyle(ForgeColor.text)
            Text("h").font(.system(.footnote, weight: .medium)).foregroundStyle(ForgeColor.secondary)
            Text(verbatim: String(minutes % 60)).font(ForgeFont.figure(28)).foregroundStyle(ForgeColor.text)
                .padding(.leading, 4)
            Text("min").font(.system(.footnote, weight: .medium)).foregroundStyle(ForgeColor.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The night as steps: awake on top, then REM, light and deep, each stretch in the colour its legend dot has. The
/// stretches are smoothed as the Sleep page smooths them (`StageRunSmoothing`), so both show the same night.
struct ForgeStageStairs: View {
    private let runs: [StageRunSmoothing.Run]
    static let height: CGFloat = 56

    init(runs: [StageRunSmoothing.Run]) { self.runs = StageRunSmoothing.smooth(runs, minDuration: 90) }

    var body: some View {
        Canvas { context, size in
            guard let start = runs.first?.start, let end = runs.map(\.end).max(), end > start else { return }
            let lane = size.height / 4
            let line = GraphicsContext.Shading.color(ForgeColor.separator)
            for i in 1..<4 {
                context.fill(Path(CGRect(x: 0, y: lane * CGFloat(i), width: size.width, height: 0.5)), with: line)
            }
            for run in runs {
                guard let place = Self.lane(run.stage) else { continue }
                let x = CGFloat((run.start - start) / (end - start)) * size.width
                let width = max(2, CGFloat((run.end - run.start) / (end - start)) * size.width)
                let rect = CGRect(x: x, y: lane * CGFloat(place.index) + 2, width: width, height: lane - 4)
                context.fill(Path(roundedRect: rect, cornerRadius: min(3, width / 2)), with: .color(place.color))
            }
        }
        .frame(height: Self.height)
        .accessibilityHidden(true)
    }

    private static func lane(_ stage: String) -> (index: Int, color: Color)? {
        switch stage {
        case "awake", "wake": return (0, StrandPalette.sleepStageColor(.awake))
        case "rem": return (1, StrandPalette.sleepStageColor(.rem))
        case "light": return (2, StrandPalette.sleepStageColor(.light))
        case "deep": return (3, StrandPalette.sleepStageColor(.deep))
        default: return nil
        }
    }
}

/// Seven nights as bars over an hour axis, with a line where the usual night lies and the week's average as the figure.
/// Opens the Rest page.
struct ForgeSleepWeekWidget: View {
    @EnvironmentObject private var repo: Repository
    @State private var night: ForgeRecentSleep.Night? = ForgeLastNightWidget.knownNight()
    @State private var loaded = ForgeLastNightWidget.knownNight() != nil

    private var restScore: Double? {
        TodaySnapshot.make(repo: repo, now: Date(), restSeries: []).rest
    }

    /// A night from an earlier day opens that day: today has no Sleep score of its own yet.
    private var route: ForgeRoute {
        guard let night else { return .rest(restScore) }
        let wake = Repository.localDayKey(night.end)
        return wake < Repository.localDayKey(Date()) ? .scoreDay(.rest, day: wake) : .rest(restScore)
    }

    var body: some View {
        let glance = ForgeSleepGlance.make(repo: repo, asleep: night.map { Int($0.asleepMinutes.rounded()) }, wake: night?.end)
        ForgeWidgetCard(title: String(localized: "Sleep duration"), symbol: "bed.double.fill", tint: ForgeColor.rest,
                        route: route) {
            if let average = glance.averageMinutes {
                VStack(alignment: .leading, spacing: 2) {
                    ForgeDurationFigure(minutes: average)
                    Text(verbatim: ForgeMeasureWidget.joined([String(localized: "7-day average"), SleepGlanceText.usual(glance)]) ?? "")
                        .font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                }
                chart(glance)
            } else if !loaded {
                VStack(alignment: .leading, spacing: 10) {
                    LoadingBar(width: 96, height: 24)
                    LoadingBar(width: 200, height: 10)
                }
                .accessibilityElement()
                .accessibilityLabel(Text("loading"))
            } else {
                ForgeTileEmpty(symbol: "bed.double.fill", text: String(localized: "No night yet."), tint: ForgeColor.rest)
            }
        }
        .task(id: repo.reloadKey(.sleep, .daily)) {
            let latest = await ForgeRecentSleep.load(repo: repo, days: 3).nights.max { $0.end < $1.end }
            guard !Task.isCancelled else { return }
            night = latest
            loaded = true
            ForgeLastValues.keep(latest, ForgeLastValues.dayKey("lastNight"))
        }
    }

    private func chart(_ glance: SleepGlance) -> some View {
        let top = SleepGlanceText.axisHours(glance)
        let last = glance.week.last { $0.minutes != nil }?.day
        return Chart {
            ForEach(glance.week, id: \.day) { n in
                if let minutes = n.minutes {
                    BarMark(x: .value("Day", n.day), y: .value("Hours", Double(minutes) / 60), width: .ratio(0.58))
                        .foregroundStyle(ForgeColor.rest.opacity(n.day == last ? 1 : 0.45))
                        .cornerRadius(4)
                }
            }
            if let usual = glance.usualMinutes {
                RuleMark(y: .value("Usual", Double(usual) / 60))
                    .foregroundStyle(ForgeColor.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
        .chartXScale(domain: glance.week.map(\.day))
        .chartYScale(domain: 0...Double(top))
        .chartXAxis {
            AxisMarks(values: glance.week.map(\.day)) { value in
                AxisValueLabel(centered: true) {
                    if let day = value.as(String.self) {
                        Text(verbatim: ForgeWeekBars.weekdayLetter(day)).font(ForgeFont.caption)
                            .foregroundStyle(day == last ? ForgeColor.text : ForgeColor.tertiary)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, top / 2, top]) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(ForgeColor.separator)
                AxisValueLabel {
                    if let hours = value.as(Int.self) {
                        Text(verbatim: "\(hours) h").font(ForgeFont.caption).foregroundStyle(ForgeColor.tertiary)
                    }
                }
            }
        }
        .frame(height: 120)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Sleep duration"))
        .accessibilityValue(Text(verbatim: glance.week.compactMap { n in
            n.minutes.map { "\(ForgeWeekBars.weekdayName(n.day)) \(MomentumBuilder.durationText($0))" }
        }.joined(separator: ", ")))
    }
}
#endif
