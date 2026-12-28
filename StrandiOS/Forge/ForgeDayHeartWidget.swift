#if os(iOS)
import SwiftUI
import StrandDesign
import StrandCore
import StrandAnalytics
import WhoopStore

/// "Your day": the pulse from falling asleep last night to now as a Today widget, coloured on the one pulse scale
/// (blue at rest to red in zone 5). The strap's banked 5-minute averages, last night's sleep band, a sport glyph at
/// each workout, the peak marked on the curve and a dashed line at the resting pulse. Under it the resting pulse,
/// the lowest pulse asleep and the peak with its time, then one line on today's stress that opens Stress.
/// Adopted from DX23876/noop#58 by @sondrealf.
///
/// All figures come from one resolver (`DayHeartSummary`) over the one clock `reload` read, so the curve, its
/// figures and the stress line describe the same window. The card opens the Deep Timeline. Its header shows the one
/// live resolver's pulse (`LiveHeartRateHub`): marked "Now" while a strap or an Apple Watch session streams it, and
/// with its age when it is a watch wearer's newest Apple Health reading. A banked average from hours ago is never
/// shown there, since it would read as the current pulse.
struct ForgeDayHeartWidget: View {
    @EnvironmentObject private var repo: Repository
    /// Only hands its live pulse to the small observer in the header; the curve does not redraw with every beat.
    @UnobservedAppModel private var model: AppModel
    @EnvironmentObject private var profile: ProfileStore
    /// The banked averages as the curve draws them, built once per read instead of on every redraw.
    @State private var points: [TrendPoint] = []
    @State private var sleepSpan: OverviewHRChart.SleepSpan?
    @State private var workoutSpans: [OverviewHRChart.WorkoutSpan] = []
    @State private var summary: DayHeartSummary?
    /// Where the window starts: last night's onset, else midnight. Set by `reload` with the one clock it read.
    @State private var window: ClosedRange<Date>?

    /// What a reload depends on: fresh data, and the day itself, so the card starts over at midnight.
    private struct ReloadKey: Equatable {
        let refresh: Int
        let dayStart: Date
    }

    private var dayStart: Date { Calendar.current.startOfDay(for: Date()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink(value: TabRoute.fullDayChart) {
                VStack(alignment: .leading, spacing: 10) {
                    header
                    if points.count >= 2, let window {
                        let values = points.map(\.value)
                        OverviewHRChart(points: points, sleep: sleepSpan, workouts: workoutSpans,
                                        pulseLevel: PulseColorScale.level(profile: profile, days: repo.days),
                                        restingLine: summary?.restingBpm, marksPeak: true,
                                        valueRange: Self.valueRange(values + [summary?.restingBpm].compactMap { $0 }),
                                        xRange: window, height: 170, showsHover: false,
                                        dateFormat: { $0.formatted(.dateTime.hour().minute().locale(AppLanguage.activeLocale)) })
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text("Heart rate since last night"))
                        figures
                    } else if window == nil {
                        // Still reading: the curve's place, never "no heart rate" before it knows (`LoadPhase`).
                        ForgeLinesLoading(lines: 3).frame(minHeight: 120, alignment: .topLeading)
                    } else {
                        // Says when the curve comes, in one line under the title: an empty card that only said
                        // "nothing stored" held a whole slot and left the next step to guessing (critique 2026-11-28).
                        ForgeTileEmpty(symbol: "waveform.path.ecg",
                                       text: String(localized: "No heart rate from today yet. It appears once your strap syncs."),
                                       tint: StrandPalette.metricRose)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(LiquidPressStyle())
            .accessibilityHint(Text("Opens the full-day heart rate timeline"))
            if let line = stressLine {
                Divider().overlay(ForgeColor.hairline)
                NavigationLink(value: TabRoute.stress) { line }
                    .buttonStyle(LiquidPressStyle())
                    .accessibilityHint(Text("Opens Stress"))
            }
        }
        .forgeCard(radius: ForgeRadius.card, padding: 16)
        .task(id: ReloadKey(refresh: repo.refreshSeq, dayStart: dayStart)) { await reload() }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "heart.fill").font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(StrandPalette.metricRose)
            VStack(alignment: .leading, spacing: 2) {
                Text("Your day").font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(ForgeColor.text)
                if let window {
                    Text("\(Self.clock(window.lowerBound)) to now").font(ForgeFont.caption)
                        .foregroundStyle(ForgeColor.secondary)
                }
            }
            Spacer(minLength: 0)
            LiveHeartRateObserver(hub: model.liveHeartRate) { hub in
                if let reading = hub.reading {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(verbatim: reading.source.isLive ? String(localized: "Now")
                                                             : LiveHeartRateCopy.age(reading, at: hub.resolvedAt))
                            .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        Text("\(reading.bpm)").font(ForgeFont.figure(17))
                            .foregroundStyle(reading.source.isLive ? StrandPalette.metricRose : ForgeColor.secondary)
                            .contentTransition(.numericText())
                        Text("bpm").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    }
                }
            }
            Image(systemName: "chevron.right").font(.system(.footnote, weight: .semibold))
                .foregroundStyle(ForgeColor.tertiary).accessibilityHidden(true)
        }
    }

    /// Resting, the lowest pulse asleep and the peak with its time: the three facts the curve is read by.
    private var figures: some View {
        HStack(alignment: .top, spacing: 0) {
            figure(String(localized: "At rest"), summary?.restingBpm, note: "bpm")
            Divider().overlay(ForgeColor.hairline).frame(height: 34)
            figure(String(localized: "Lowest asleep"), summary?.asleepLowBpm, note: "bpm")
            Divider().overlay(ForgeColor.hairline).frame(height: 34)
            figure(String(localized: "Peak"), summary?.peakBpm,
                   note: summary?.peakTs.map { Self.clock(Date(timeIntervalSince1970: TimeInterval($0))) } ?? "")
        }
        .accessibilityElement(children: .combine)
    }

    private func figure(_ label: String, _ v: Double?, note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(Self.whole(v)).font(ForgeFont.figure(24)).foregroundStyle(ForgeColor.text)
                Text(verbatim: note).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 8)
    }

    /// "Stress now Moderate · high for about 1 h 30 min": only what today's scored stress says.
    private var stressLine: AnyView? {
        guard let summary, summary.stressNow != nil || summary.highStressMinutes > 0 else { return nil }
        return AnyView(HStack(alignment: .firstTextBaseline, spacing: 8) {
            Capsule().fill(LinearGradient(gradient: StressRamp.gradient, startPoint: .leading, endPoint: .trailing))
                .frame(width: 22, height: 7)
                .accessibilityHidden(true)
            Text("Stress").font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
            if let level = summary.stressNow {
                Text("now \(Self.stressWord(level))").font(.subheadline)
                    .foregroundStyle(StressRamp.color(level))
            }
            if summary.highStressMinutes > 0 {
                Text("high for about \(ForgeNightNeed.durationWords(summary.highStressMinutes))")
                    .font(.subheadline).foregroundStyle(ForgeColor.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(ForgeColor.tertiary)
        })
    }

    private static func stressWord(_ level: Double) -> String {
        switch StressBand(score: level) {
        case .low: return String(localized: "Calm")
        case .medium: return String(localized: "Moderate")
        case .high: return String(localized: "High")
        }
    }

    private static func clock(_ d: Date) -> String {
        d.formatted(.dateTime.hour().minute().locale(AppLanguage.activeLocale))
    }

    private static func whole(_ v: Double?) -> String { v.map { String(Int($0.rounded())) } ?? "–" }

    /// One day's curve as this widget and Today's (`ForgeTodayDayCurve`) both read it.
    struct Reading {
        let midnight: Date
        let night: OverviewHRChart.SleepSpan?
        /// From the night's onset or midnight, whichever is earlier, to now.
        let buckets: [HRBucket]
        /// Every recent workout; the caller cuts them to its window.
        let workouts: [OverviewHRChart.WorkoutSpan]
    }

    /// Same reads and selection as the Deep Timeline's annotations (`FullDayChartView.reloadAnnotations`):
    /// on-device and imported sleeps, the longest one overlapping `day` up to `now` as the night, never a nap;
    /// the band starts at the effective onset so a hand-corrected bedtime shows here as it does on Sleep.
    static func read(repo: Repository, day: Date, now: Date) async -> Reading {
        let midnight = Calendar.current.startOfDay(for: day)
        let today = midnight...max(now, midnight.addingTimeInterval(1))
        let sleeps: [OverviewHRChart.SleepSpan] = await repo.allSleepSessions(days: 2).map { s in
            .init(start: Date(timeIntervalSince1970: TimeInterval(s.effectiveStartTs)),
                  end: Date(timeIntervalSince1970: TimeInterval(s.endTs)),
                  label: hoursMinutes(s.endTs - s.effectiveStartTs))
        }
        // The night that ended today opens the window, so the card reads from falling asleep to now.
        let night = OverviewHRChart.mainSleep(sleeps, overlapping: today)
        let start = min(night?.start ?? midnight, midnight)
        let fetched = await repo.hrBuckets(from: Int(start.timeIntervalSince1970),
                                           to: Int(now.timeIntervalSince1970), bucketSeconds: 300)
        let workouts: [OverviewHRChart.WorkoutSpan] = await repo.workoutRows(days: 2, reconcileHrCap: 0).map { w in
            .init(start: Date(timeIntervalSince1970: TimeInterval(w.startTs)),
                  end: Date(timeIntervalSince1970: TimeInterval(w.endTs)),
                  symbol: sportSymbol(w.sport))
        }
        return Reading(midnight: midnight, night: night, buckets: fetched, workouts: workouts)
    }

    private func reload() async {
        let now = Date()
        let read = await Self.read(repo: repo, day: now, now: now)
        let night = read.night, fetched = read.buckets
        let start = min(night?.start ?? read.midnight, read.midnight)
        let span = start...max(now, start.addingTimeInterval(1))
        let stress = await StressDayCurve.today(repo: repo,
                                                personalBaseline: PuffinExperiment.stressPersonalBaselineEnabled)?
            .result.timeline ?? []
        let resting = repo.days.last { $0.day == Repository.localDayKey(now) }?.restingHr.map(Double.init)
        guard !Task.isCancelled else { return }
        points = fetched.map { TrendPoint(date: Date(timeIntervalSince1970: TimeInterval($0.ts)), value: $0.bpm) }
        sleepSpan = night
        workoutSpans = OverviewHRChart.workouts(read.workouts, overlapping: span)
        window = span
        summary = DayHeartSummary.make(
            samples: fetched.map { (ts: $0.ts, bpm: $0.bpm) },
            sleep: night.map { Int($0.start.timeIntervalSince1970)...Int($0.end.timeIntervalSince1970) },
            restingBpm: resting, stress: stress, now: Int(now.timeIntervalSince1970))
    }

    /// Whole tens around the day's range, so a resting day and a race day both fill the card.
    static func valueRange(_ values: [Double]) -> ClosedRange<Double> {
        guard let lo = values.min(), let hi = values.max() else { return 40...120 }
        let floor = max(30, ((lo - 5) / 10).rounded(.down) * 10)
        let ceil = max(floor + 30, ((hi + 5) / 10).rounded(.up) * 10)
        return floor...ceil
    }

    private static func hoursMinutes(_ seconds: Int) -> String {
        let h = max(0, seconds) / 3600, m = (max(0, seconds) % 3600) / 60
        return "\(h):\(String(format: "%02d", m))"
    }
}
#endif
