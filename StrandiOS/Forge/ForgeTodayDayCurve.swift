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
/// happened when. The same reading as `ForgeDayHeartWidget`; a tap opens the full-day timeline.
struct ForgeTodayDayCurve: View {
    /// The logical day Today shows, so after midnight the evening stays on screen.
    let day: Date
    let marks: [ForgeDayCurveMark]

    @EnvironmentObject private var repo: Repository
    @ObservedObject private var caffeine = CaffeineLogStore.shared
    @State private var curve: Curve?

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
        NavigationLink(value: TabRoute.fullDayChart) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: Self.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(LiquidPressStyle())
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text("Heart rate since last night"))
        .accessibilityValue(Text(verbatim: spoken))
        .accessibilityHint(Text("Opens the full-day heart rate timeline"))
        .task(id: ReloadKey(data: repo.reloadKeyWithCaches(.journal), loaded: repo.loaded,
                            day: Calendar.current.startOfDay(for: day))) { await reload() }
    }

    @ViewBuilder private var content: some View {
        if let curve, curve.count >= 2 {
            let symbols = symbols(curve)
            Canvas { context, size in Self.draw(curve, symbols: symbols, in: &context, size: size) }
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
        var runs: [Run] = []
        var previous: (ts: Int, point: Point)?
        for b in buckets {
            let point = Point(time: Double(b.ts + Self.step / 2), bpm: b.bpm)
            let moment = Date(timeIntervalSince1970: point.time)
            let part: Part = workouts.contains { $0.start <= moment && moment <= $0.end } ? .workout
                : night.map { $0.start <= moment && moment <= $0.end } == true ? .asleep : .awake
            if let previous, b.ts - previous.ts - Self.step <= Self.maxMissing {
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
                      runs: runs, latest: previous?.point, peak: peak, count: buckets.count, settled: settled,
                      bedtime: bedtime, night: night.map { $0.start...max($0.start, $0.end) }, workouts: workouts,
                      coffees: coffees.filter { $0.answer && $0.source == JournalEvent.Source.manual }
                          .compactMap { $0.ts.map { Date(timeIntervalSince1970: TimeInterval($0)) } })
    }

    /// The symbols under the curve, the more important first: where two would overlap, the first one stays.
    private func symbols(_ curve: Curve) -> [ForgeDayCurveMark] {
        var out: [ForgeDayCurveMark] = []
        if let night = curve.night {
            let middle = night.lowerBound.addingTimeInterval(night.upperBound.timeIntervalSince(night.lowerBound) / 2)
            out.append(.init(date: middle, symbol: "moon", tint: ForgeColor.rest))
        }
        if let bedtime = curve.bedtime { out.append(.init(date: bedtime, symbol: "moon", tint: ForgeColor.rest)) }
        out += curve.workouts.map {
            .init(date: $0.start.addingTimeInterval($0.end.timeIntervalSince($0.start) / 2),
                  symbol: $0.symbol, tint: ForgeColor.effort)
        }
        out += marks
        out += (caffeine.allIntakes.map(\.at) + curve.coffees).map { .init(date: $0, symbol: "cup.and.saucer", tint: ForgeColor.secondary) }
        return out.filter { curve.window.contains($0.date.timeIntervalSince1970) }
    }

    private static func draw(_ curve: Curve, symbols: [ForgeDayCurveMark], in context: inout GraphicsContext,
                             size: CGSize) {
        let width = size.width
        let base = size.height - symbolRow - hourRow
        let top: CGFloat = 6
        let span = curve.window.upperBound - curve.window.lowerBound
        let range = curve.values.upperBound - curve.values.lowerBound
        // Clear of both edges, so neither the night's start nor the bedtime line is cut off.
        func x(_ time: Double) -> CGFloat { edgeRoom + CGFloat((time - curve.window.lowerBound) / span) * (width - 2 * edgeRoom) }
        func y(_ bpm: Double) -> CGFloat { base - CGFloat((bpm - curve.values.lowerBound) / range) * (base - top) }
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

        for run in curve.runs {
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

        if let bedtime = curve.bedtime.map(\.timeIntervalSince1970), curve.window.contains(bedtime) {
            let bx = min(x(bedtime), width - 1)
            context.stroke(line(CGPoint(x: bx, y: base - (base - top) * 0.55), CGPoint(x: bx, y: base)),
                           with: .color(ForgeColor.rest), style: StrokeStyle(lineWidth: 2, dash: [3, 4]))
        }
        if let settled = curve.settled {
            let ring = circle(CGPoint(x: x(settled.time + Double(step / 2)), y: y(settled.bpm)), 4)
            context.fill(ring, with: .color(ForgeColor.canvas))
            context.stroke(ring, with: .color(ForgeColor.rest), lineWidth: 1.5)
        }
        if let latest = curve.latest {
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

        // Midnight, 6, noon and 6 in the evening; a label that would touch the one before is left out.
        let calendar = Calendar.current
        let twentyFour = AppClock.uses24Hour
        let formatter = DateFormatter()
        formatter.locale = AppClock.formattingLocale
        formatter.setLocalizedDateFormatFromTemplate("j")
        var day = calendar.startOfDay(for: Date(timeIntervalSince1970: curve.window.lowerBound))
        var edge: CGFloat = 0
        while day.timeIntervalSince1970 <= curve.window.upperBound {
            for hour in [0, 6, 12, 18] {
                guard let date = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day),
                      curve.window.contains(date.timeIntervalSince1970) else { continue }
                let words = twentyFour ? String(format: "%02d", hour) : formatter.string(from: date)
                let label = context.resolve(Text(verbatim: words).font(.caption2).foregroundStyle(ForgeColor.secondary))
                let half = label.measure(in: size).width / 2
                let at = min(max(x(date.timeIntervalSince1970), half + 4), width - half - 4)
                guard at - half >= edge else { continue }
                context.draw(label, at: CGPoint(x: at, y: size.height - hourRow / 2))
                edge = at + half + 8
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
    }
}
#endif
