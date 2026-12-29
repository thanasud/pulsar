#if os(iOS)
import SwiftUI
import StrandDesign
import StrandCore
import WhoopStore

/// A moment Today adds under its day curve (a meal).
struct ForgeDayCurveMark {
    let date: Date
    let symbol: String
    let tint: Color
}

/// Today's heart rate from last night's onset to tonight's bedtime, full width and without a card: asleep and
/// workouts in their colours, a dot at the newest value, a ring where the heart rate settled, and under it what
/// happened when. The same reading as `ForgeDayHeartWidget`; a tap opens the full-day timeline, a pinch looks closer
/// right here (owner, 2026-12-29).
struct ForgeTodayDayCurve: View {
    /// The logical day Today shows, so after midnight the evening stays on screen.
    let day: Date
    let marks: [ForgeDayCurveMark]

    @EnvironmentObject private var repo: Repository
    @ObservedObject private var caffeine = CaffeineLogStore.shared
    @State private var curve: Curve?
    @Environment(\.forgeOpenTab) private var open
    /// The part of the day a pinch shows, nil for all of it.
    @State private var zoom: ClosedRange<Date>?
    /// The pinched part in finer steps, read once the fingers rest.
    @State private var detail: Detail?

    init(day: Date, marks: [ForgeDayCurveMark]) {
        self.day = day
        self.marks = marks
    }

    /// The same in every state, so the page never jumps.
    private static let height: CGFloat = 180
    private static let symbolRow: CGFloat = 22
    private static let hourRow: CGFloat = 20
    private static let inset: CGFloat = 20
    private static let edgeRoom: CGFloat = 14
    private static let step = 300
    /// The line breaks where more than 15 minutes are missing.
    private static let maxMissing = 900

    private struct ReloadKey: Equatable {
        let data: Repository.DataReloadKey
        let loaded: Bool
        let day: Date
    }

    private enum Part { case asleep, workout, awake }

    private struct Point {
        let time: Double
        let bpm: Double
    }

    /// One stretch of the line in one colour.
    private struct Run {
        let part: Part
        var points: [Point]
    }

    private struct Detail {
        let window: ClosedRange<Double>
        let runs: [Run]
        let lowest: Double
        let highest: Double
    }

    private struct Curve {
        let window: ClosedRange<Double>
        let values: ClosedRange<Double>
        let runs: [Run]
        let latest: Point?
        let peak: Double
        let count: Int
        let settled: Point?
        let bedtime: Date?
        let night: ClosedRange<Date>?
        let workouts: [OverviewHRChart.WorkoutSpan]
        /// The last cup answered in the journal, which the caffeine log does not hold.
        let coffees: [Date]
    }

    var body: some View {
        content
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.height)
        .contentShape(Rectangle())
        // A tap and not a link: a link also opened when a finger that dragged the pinched line lifted from it.
        .onTapGesture { open?(.fullDayChart) }
        .chartZoom($zoom, home: home, minSpan: 600, enabled: (curve?.count ?? 0) >= 2)
        .task(id: zoom) { await readDetail() }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text("Heart rate since last night"))
        .accessibilityValue(Text(verbatim: spoken))
        .accessibilityHint(Text("Opens the full-day heart rate timeline"))
        .accessibilityAction { open?(.fullDayChart) }
        .task(id: ReloadKey(data: repo.reloadKeyWithCaches(.journal), loaded: repo.loaded,
                            day: Calendar.current.startOfDay(for: day))) { await reload() }
    }

    /// The whole curve: last night's onset to tonight's bedtime.
    private var home: ClosedRange<Date> {
        let window = curve?.window ?? 0...1
        return Date(timeIntervalSince1970: window.lowerBound)...Date(timeIntervalSince1970: window.upperBound)
    }

    @ViewBuilder private var content: some View {
        if let curve, curve.count >= 2 {
            let window = zoom.map { $0.lowerBound.timeIntervalSince1970...$0.upperBound.timeIntervalSince1970 } ?? curve.window
            let detail = detail.flatMap { zoom != nil && $0.window.contains(window.lowerBound) && $0.window.contains(window.upperBound) ? $0 : nil }
            let symbols = symbols(curve, in: window)
            Canvas { context, size in
                Self.draw(curve, detail: detail, window: window, zoomed: zoom != nil, symbols: symbols, in: &context, size: size)
            }
            .clipped()
        } else if curve == nil {
            ForgeLinesLoading(lines: 3).padding(.horizontal, Self.inset)
        } else {
            ForgeTileEmpty(symbol: "waveform.path.ecg",
                           text: String(localized: "No heart rate from today yet. It appears once your strap syncs."),
                           tint: StrandPalette.metricRose)
                .padding(.horizontal, Self.inset)
        }
    }

    private var spoken: String {
        guard let curve else { return String(localized: "loading") }
        guard curve.count >= 2, let latest = curve.latest else {
            return String(localized: "No heart rate from today yet. It appears once your strap syncs.")
        }
        var parts = [
            String(localized: "Latest \(Int(latest.bpm.rounded())) bpm at \(AppClock.hourMinute(unix: Int(latest.time)))"),
            String(localized: "Highest \(Int(curve.peak.rounded())) bpm"),
        ]
        if let settled = curve.settled {
            parts.append(String(localized: "Settled at \(AppClock.hourMinute(unix: Int(settled.time)))"))
        }
        if let bedtime = curve.bedtime {
            parts.append(String(localized: "Bed around \(AppClock.hourMinute(bedtime))"))
        }
        return parts.joined(separator: ". ")
    }

    private func reload() async {
        guard repo.loaded else { return }
        let now = Date()
        let read = await ForgeDayHeartWidget.read(repo: repo, day: day, now: now)
        guard !Task.isCancelled else { return }
        // "Last night" began before noon of the day; a lone afternoon sleep must not cut the morning off.
        let night = read.night.flatMap { $0.start < read.midnight.addingTimeInterval(12 * 3_600) ? $0 : nil }
        let start = night?.start ?? read.midnight
        let bedtime = ForgeToday.plannedBedtime(now: now)
        let soonest = now.addingTimeInterval(3_600)
        let end = max(bedtime ?? soonest, soonest)
        let workouts = OverviewHRChart.workouts(read.workouts, overlapping: start...end)

        let from = Int(start.timeIntervalSince1970) / Self.step * Self.step
        let buckets = read.buckets.filter { $0.ts >= from && $0.ts <= Int(now.timeIntervalSince1970) }
        let nightSpan = night.map { $0.start...max($0.start, $0.end) }
        let runs = Self.runs(buckets, step: Self.step, night: nightSpan, workouts: workouts)

        let settled: Point? = night.flatMap { night in
            let window = NightHeartRate.Window(day: "", onset: Int(night.start.timeIntervalSince1970),
                                               wake: Int(night.end.timeIntervalSince1970))
            guard let s = NightHeartRate.settled(buckets: buckets, night: window),
                  let b = buckets.first(where: { $0.ts >= s.at }) else { return nil }
            return Point(time: Double(s.at), bpm: b.bpm)
        }
        let key = Repository.localDayKey(day)
        let coffees = (try? await repo.storeHandle()?.journalEvents(from: key, to: key, behaviourId: "caffeine")) ?? []
        guard !Task.isCancelled else { return }
        let low = buckets.map(\.bpm).min() ?? 40
        let peak = buckets.map(\.bpm).max() ?? 110
        curve = Curve(window: start.timeIntervalSince1970...end.timeIntervalSince1970,
                      values: min(40, (low / 10).rounded(.down) * 10)...max(110, ((peak + 5) / 10).rounded(.up) * 10),
                      runs: runs, latest: runs.last?.points.last, peak: peak, count: buckets.count, settled: settled,
                      bedtime: bedtime, night: nightSpan, workouts: workouts,
                      coffees: coffees.filter { $0.answer && $0.source == JournalEvent.Source.manual }
                          .compactMap { $0.ts.map { Date(timeIntervalSince1970: TimeInterval($0)) } })
        // A new day begins unpinched; on the same day the pinched part takes in what just arrived.
        if let zoom, zoom.lowerBound < start || zoom.upperBound > end { self.zoom = nil } else { await readDetail() }
    }

    /// The line in one stretch per colour, broken where too much is missing.
    private static func runs(_ buckets: [HRBucket], step: Int, night: ClosedRange<Date>?,
                             workouts: [OverviewHRChart.WorkoutSpan]) -> [Run] {
        var runs: [Run] = []
        var previous: (ts: Int, point: Point)?
        for b in buckets {
            let point = Point(time: Double(b.ts) + Double(step) / 2, bpm: b.bpm)
            let moment = Date(timeIntervalSince1970: point.time)
            let part: Part = workouts.contains { $0.start <= moment && moment <= $0.end } ? .workout
                : night?.contains(moment) == true ? .asleep : .awake
            if let previous, b.ts - previous.ts - step <= maxMissing {
                if runs[runs.count - 1].part == part {
                    runs[runs.count - 1].points.append(point)
                } else {
                    runs.append(Run(part: part, points: [previous.point, point]))
                }
            } else {
                runs.append(Run(part: part, points: [point]))
            }
            previous = (b.ts, point)
        }
        return runs
    }

    /// Minutes, and from an hour down quarter minutes, for the pinched part and half of it on each side, so a short drag
    /// stays sharp.
    private func readDetail() async {
        guard let zoom, let curve else { detail = nil; return }
        let span = zoom.upperBound.timeIntervalSince(zoom.lowerBound)
        guard span <= 8 * 3_600 else { return }
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        let from = max(curve.window.lowerBound, zoom.lowerBound.timeIntervalSince1970 - span / 2)
        let to = min(curve.window.upperBound, zoom.upperBound.timeIntervalSince1970 + span / 2)
        let step = span <= 3_600 ? 15 : 60
        let read = await repo.hrBuckets(from: Int(from), to: Int(to), bucketSeconds: step).filter { $0.bpm > 0 }
        guard !Task.isCancelled, read.count >= 2 else { return }
        detail = Detail(window: from...to, runs: Self.runs(read, step: step, night: curve.night, workouts: curve.workouts),
                        lowest: read.map(\.bpm).min() ?? 40, highest: read.map(\.bpm).max() ?? 110)
    }

    /// The symbols under the curve, the more important first: where two would overlap, the first one stays.
    private func symbols(_ curve: Curve, in window: ClosedRange<Double>) -> [ForgeDayCurveMark] {
        /// The middle of what is on screen of a stretch, so it keeps its symbol while a part of it is looked at.
        func middle(_ start: Date, _ end: Date) -> Date {
            Date(timeIntervalSince1970: (max(start.timeIntervalSince1970, window.lowerBound)
                                         + min(end.timeIntervalSince1970, window.upperBound)) / 2)
        }
        var out: [ForgeDayCurveMark] = []
        if let night = curve.night {
            out.append(.init(date: middle(night.lowerBound, night.upperBound), symbol: "moon", tint: ForgeColor.rest))
        }
        if let bedtime = curve.bedtime { out.append(.init(date: bedtime, symbol: "moon", tint: ForgeColor.rest)) }
        out += curve.workouts.map {
            .init(date: middle($0.start, $0.end), symbol: $0.symbol, tint: ForgeColor.effort)
        }
        out += marks
        out += (caffeine.allIntakes.map(\.at) + curve.coffees).map { .init(date: $0, symbol: "cup.and.saucer", tint: ForgeColor.secondary) }
        return out.filter { window.contains($0.date.timeIntervalSince1970) }
    }

    private static func draw(_ curve: Curve, detail: Detail?, window: ClosedRange<Double>, zoomed: Bool,
                             symbols: [ForgeDayCurveMark], in context: inout GraphicsContext, size: CGSize) {
        let width = size.width
        let base = size.height - symbolRow - hourRow
        let top: CGFloat = 6
        let span = window.upperBound - window.lowerBound
        // Single minutes reach higher and lower than the five-minute means.
        let values = min(curve.values.lowerBound, detail?.lowest ?? .infinity)...max(curve.values.upperBound, (detail?.highest ?? 0) + 5)
        let range = values.upperBound - values.lowerBound
        // Clear of both edges, so neither the night's start nor the bedtime line is cut off.
        func x(_ time: Double) -> CGFloat { edgeRoom + CGFloat((time - window.lowerBound) / span) * (width - 2 * edgeRoom) }
        func y(_ bpm: Double) -> CGFloat { base - CGFloat((bpm - values.lowerBound) / range) * (base - top) }
        func line(_ from: CGPoint, _ to: CGPoint) -> Path {
            Path { $0.move(to: from); $0.addLine(to: to) }
        }
        func circle(_ centre: CGPoint, _ radius: CGFloat) -> Path {
            Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
        }

        let hundred = y(100)
        context.stroke(line(CGPoint(x: 0, y: hundred), CGPoint(x: width, y: hundred)),
                       with: .color(ForgeColor.separator), lineWidth: 0.5)
        context.draw(Text("\(100) bpm").font(.caption2).foregroundStyle(ForgeColor.secondary),
                     at: CGPoint(x: width - inset, y: hundred - 2), anchor: .bottomTrailing)
        context.stroke(line(CGPoint(x: 0, y: base), CGPoint(x: width, y: base)),
                       with: .color(ForgeColor.separator), lineWidth: 0.5)

        for run in detail?.runs ?? curve.runs {
            let color: Color = run.part == .asleep ? ForgeColor.rest
                : run.part == .workout ? ForgeColor.effort : ForgeColor.secondary
            let points = run.points.map { CGPoint(x: x($0.time), y: y($0.bpm)) }
            guard let first = points.first, let last = points.last else { continue }
            var path = Path()
            path.addLines(points)
            var area = path
            area.addLine(to: CGPoint(x: last.x, y: base))
            area.addLine(to: CGPoint(x: first.x, y: base))
            area.closeSubpath()
            context.fill(area, with: .color(color.opacity(0.2)))
            // A lone step between two gaps has no line of its own.
            if points.count == 1 { context.fill(circle(first, 1), with: .color(color)) }
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }

        if let bedtime = curve.bedtime.map(\.timeIntervalSince1970), window.contains(bedtime) {
            let bx = min(x(bedtime), width - 1)
            context.stroke(line(CGPoint(x: bx, y: base - (base - top) * 0.55), CGPoint(x: bx, y: base)),
                           with: .color(ForgeColor.rest), style: StrokeStyle(lineWidth: 2, dash: [3, 4]))
        }
        // Both dots sit on the line that is drawn, the finer one while it is.
        func onLine(_ point: Point) -> Point {
            guard let detail, detail.window.contains(point.time) else { return point }
            return detail.runs.flatMap(\.points).min { abs($0.time - point.time) < abs($1.time - point.time) } ?? point
        }
        if let settled = curve.settled {
            let at = onLine(Point(time: settled.time + Double(step / 2), bpm: settled.bpm))
            let ring = circle(CGPoint(x: x(at.time), y: y(at.bpm)), 4)
            context.fill(ring, with: .color(ForgeColor.canvas))
            context.stroke(ring, with: .color(ForgeColor.rest), lineWidth: 1.5)
        }
        if let newest = curve.latest {
            let latest = detail.flatMap { $0.window.contains(newest.time) ? $0.runs.last?.points.last : nil } ?? newest
            let centre = CGPoint(x: x(latest.time), y: y(latest.bpm))
            context.fill(circle(centre, 7), with: .color(ForgeColor.canvas))
            context.fill(circle(centre, 5), with: .color(ForgeColor.text))
        }

        var taken: [CGFloat] = []
        for mark in symbols {
            let at = min(max(x(mark.date.timeIntervalSince1970), 12), width - 12)
            guard taken.allSatisfy({ abs($0 - at) >= 22 }) else { continue }
            taken.append(at)
            context.draw(Text(Image(systemName: mark.symbol)).font(.footnote).foregroundStyle(mark.tint),
                         at: CGPoint(x: at, y: base + symbolRow / 2 + 2))
        }

        // Midnight, 6, noon and 6 in the evening, closer together the closer one looks; a label that would touch the one
        // before is left out.
        let start = Date(timeIntervalSince1970: window.lowerBound), end = Date(timeIntervalSince1970: window.upperBound)
        let ticks = chartTimeTicks(start: start, end: end, deepZoom: zoomed)
        let minutes = ticks.contains { Calendar.current.component(.minute, from: $0) != 0 }
        let twentyFour = AppClock.uses24Hour
        let formatter = DateFormatter()
        formatter.locale = AppClock.formattingLocale
        formatter.setLocalizedDateFormatFromTemplate("j")
        var edge: CGFloat = 0
        for date in ticks {
            let words = minutes ? AppClock.hourMinute(date)
                : twentyFour ? String(format: "%02d", Calendar.current.component(.hour, from: date)) : formatter.string(from: date)
            let label = context.resolve(Text(verbatim: words).font(.caption2).foregroundStyle(ForgeColor.secondary))
            let half = label.measure(in: size).width / 2
            let at = min(max(x(date.timeIntervalSince1970), half + 4), width - half - 4)
            guard at - half >= edge else { continue }
            context.draw(label, at: CGPoint(x: at, y: size.height - hourRow / 2))
            edge = at + half + 8
        }
    }
}
#endif
