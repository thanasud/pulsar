import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics
import WhoopStore
import StrandCore

// MARK: - The heart-rate chart of the workout editor
//
// Shows the strap's heart rate around the workout with every part shaded. The open part is stronger and wears two
// round handles: dragging one moves that edge of that part and nothing else (`WorkoutPartsEditor.move`). A drag
// anywhere else scrolls the page, so no span is ever drawn or shifted by accident.
//
// Retroactive by design: the strap banks HR around the clock, so a walk nobody started a session for can
// still be found and logged later, as far back as the raw HR is kept. Purely a view over existing reads;
// saving goes through the sheet's own validated path.

struct WorkoutSpanPicker: View {
    let repo: Repository
    @Binding var editor: WorkoutPartsEditor
    /// What the chart loaded, shared with the list of parts for their averages.
    @Binding var buckets: [HRBucket]
    let title: String

    enum Scope: Hashable { case focus, day }

    private static let chartSpace = "workoutSpanChart"
    private static let handleSize: CGFloat = 24
    /// Every handle can be grabbed over this width, whichever side its neighbour leaves free.
    private static let handleReach: CGFloat = 44

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scope: Scope = .focus
    @State private var viewport: ClosedRange<Date>
    @State private var loadedViewport: ClosedRange<Date>?
    /// How far beside the edge the finger went down, while a handle is dragged.
    @State private var grabOffset: CGFloat?
    @State private var lastTick = 0

    init(repo: Repository, editor: Binding<WorkoutPartsEditor>, buckets: Binding<[HRBucket]>, title: String) {
        self.repo = repo
        _editor = editor
        _buckets = buckets
        self.title = title
        _viewport = State(initialValue: Self.focusViewport(start: Self.date(editor.wrappedValue.startTs),
                                                           end: Self.date(editor.wrappedValue.endTs), now: Date()))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: NoopMetrics.space3) {
                Text(title)
                    .font(StrandFont.subhead.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    scope = scope == .focus ? .day : .focus
                } label: {
                    Text(scope == .focus ? "Whole day" : "Workout only")
                        .font(StrandFont.footnote.weight(.semibold))
                        .foregroundStyle(StrandPalette.accent)
                        .lineLimit(1)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // The card keeps the height of its title; the button still answers over 44 points.
                .padding(.vertical, -12)
            }
            chart
                .frame(height: 150)
        }
        .task(id: ViewportKey(viewport)) { await loadBuckets(for: viewport) }
        .onChangeCompat(of: scope) { _ in refreshViewport(force: true) }
        // Another time from the list or an added part re-frames the curve; a drag keeps it still until it ends.
        .onChangeCompat(of: SpanKey(start: editor.startTs, end: editor.endTs)) { _ in
            if grabOffset == nil { refreshViewport(force: false) }
        }
    }

    // MARK: - Chart

    private var chart: some View {
        let points = buckets.filter { $0.sampleSeconds > 0 }
        let values = points.map(\.bpm)
        let lo = max(30, (values.min() ?? 60) - 8)
        let hi = max(lo + 20, (values.max() ?? 160) + 8)
        let tint = StrandPalette.effortColor
        return Chart {
            ForEach(editor.parts) { part in
                RectangleMark(
                    xStart: .value("Start", clamp(Self.date(part.row.startTs))),
                    xEnd: .value("End", clamp(Self.date(part.row.endTs))),
                    yStart: .value("Low", lo), yEnd: .value("High", hi))
                .foregroundStyle(tint.opacity(editor.openID == nil ? 0.18 : part.id == editor.openID ? 0.26 : 0.1))
            }
            ForEach(points, id: \.ts) { b in
                LineMark(x: .value("Time", Self.date(b.ts)), y: .value("HR", b.bpm))
                    .foregroundStyle(tint)
                    .lineStyle(StrokeStyle(lineWidth: 1.8))
                    .interpolationMethod(.monotone)
            }
        }
        .chartXScale(domain: viewport)
        .chartYScale(domain: lo...hi)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
                AxisValueLabel().font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
            }
        }
        .chartXAxis {
            AxisMarks(values: Self.clockMarks(in: viewport)) { _ in
                AxisGridLine().foregroundStyle(StrandPalette.hairline.opacity(0.4))
                AxisValueLabel(format: .dateTime.hour().minute().locale(AppClock.formattingLocale))
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                let plot = proxy.plotRectCompat(in: geo)
                ZStack(alignment: .topLeading) {
                    if points.isEmpty, loadedViewport == viewport {
                        Text("No heart rate stored for this time.")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .position(x: plot.midX, y: plot.minY + 14)  // Above the drag handles (T1-11).
                    }
                    if let i = editor.openIndex {
                        handles(of: editor.parts[i], proxy: proxy, plot: plot)
                    }
                }
                // Drag locations in the same space as `plot`, not the handle's own.
                .coordinateSpace(name: Self.chartSpace)
            }
        }
        // The times below say and change the same, so the picture itself is one element.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Heart rate curve with the selected workout span")
        .accessibilityValue(title)
    }

    /// Both handles of the open part. Between two close edges each keeps its own half, and the rest of its 44 points
    /// lies outside, so a part of a few minutes can still be pulled at either end.
    @ViewBuilder
    private func handles(of part: WorkoutPartsEditor.Part, proxy: ChartProxy, plot: CGRect) -> some View {
        let start = Self.date(part.row.startTs), end = Self.date(part.row.endTs)
        let x1 = proxy.position(forX: start) ?? 0, x2 = proxy.position(forX: end) ?? 0
        let inner = min(Self.handleReach / 2, max(0, (x2 - x1) / 2))
        if viewport.contains(start) {
            handle(.start, of: part.id, x: x1, inner: inner, proxy: proxy, plot: plot)
        }
        if viewport.contains(end) {
            handle(.end, of: part.id, x: x2, inner: inner, proxy: proxy, plot: plot)
        }
    }

    private func handle(_ edge: WorkoutParts.Edge, of id: Int, x: CGFloat, inner: CGFloat, proxy: ChartProxy,
                        plot: CGRect) -> some View {
        let reach = Self.handleReach
        let zoneX = edge == .start ? inner : reach - inner
        return ZStack {
            Rectangle()
                .fill(StrandPalette.effortColor)
                .frame(width: 2, height: plot.height)
            Circle()
                .fill(StrandPalette.effortColor)
                .frame(width: Self.handleSize, height: Self.handleSize)
                .overlay(Circle().strokeBorder(StrandPalette.surfaceRaised, lineWidth: 3))
                .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
        }
        .frame(width: reach * 2, height: plot.height)
        .contentShape(Rectangle().size(width: reach, height: plot.height).offset(x: zoneX))
        .highPriorityGesture(dragGesture(edge, of: id, x: x, proxy: proxy, plot: plot))
        .position(x: plot.minX + x, y: plot.midY)
    }

    private func dragGesture(_ edge: WorkoutParts.Edge, of id: Int, x: CGFloat, proxy: ChartProxy,
                             plot: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.chartSpace))
            .onChanged { value in
                if grabOffset == nil {
                    grabOffset = value.startLocation.x - (plot.minX + x)
                    editor.beginChange()
                    lastTick = Self.tick(edge, of: id, in: editor)
                }
                let at = min(max(value.location.x - (grabOffset ?? 0) - plot.minX, 0), plot.width)
                guard let date: Date = proxy.value(atX: at) else { return }
                editor.move(edge, of: id, to: Self.wholeMinute(date), nowTs: Int(Date().timeIntervalSince1970))
                let tick = Self.tick(edge, of: id, in: editor)
                if tick != lastTick {
                    lastTick = tick
                    StrandHaptic.selection.play()
                }
            }
            .onEnded { _ in
                grabOffset = nil
                editor.endChange()
                refreshViewport(force: false)
            }
    }

    /// Which five minutes of the clock an edge stands in, for the light tick while it is dragged.
    private static func tick(_ edge: WorkoutParts.Edge, of id: Int, in editor: WorkoutPartsEditor) -> Int {
        guard let row = editor.parts.first(where: { $0.id == id })?.row else { return 0 }
        return (edge == .start ? row.startTs : row.endTs) / 300
    }

    // MARK: - Times (pure)

    static func wholeMinute(_ date: Date) -> Int { Int((date.timeIntervalSince1970 / 60).rounded()) * 60 }

    private static func date(_ ts: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(ts)) }

    /// The average heart rate between two times, nil without a reading there.
    static func average(_ buckets: [HRBucket], from: Int, to: Int) -> Int? {
        let inside = buckets.filter { $0.sampleSeconds > 0 && $0.ts >= from && $0.ts < to }
        let seconds = inside.reduce(0) { $0 + $1.sampleSeconds }
        guard seconds > 0 else { return nil }
        return Int((inside.reduce(0.0) { $0 + $1.bpm * Double($1.sampleSeconds) } / Double(seconds)).rounded())
    }

    /// The span with padding on both sides: at least 45 minutes or half its length, never past now, and at
    /// least two hours wide so a short session still shows what came before and after it.
    static func focusViewport(start: Date, end: Date, now: Date) -> ClosedRange<Date> {
        let length = max(end.timeIntervalSince(start), 60)
        let pad = max(45 * 60, length * 0.5)
        let hi = min(end.addingTimeInterval(pad), now)
        var lo = min(start.addingTimeInterval(-pad), hi.addingTimeInterval(-60))
        if hi.timeIntervalSince(lo) < 2 * 3600 { lo = hi.addingTimeInterval(-2 * 3600) }
        return lo...hi
    }

    /// The calendar day of `start`, cut at now when that day is today.
    static func dayViewport(start: Date, now: Date) -> ClosedRange<Date> {
        let cal = Calendar.current
        let lo = cal.startOfDay(for: start)
        let next = cal.date(byAdding: .day, value: 1, to: lo) ?? lo.addingTimeInterval(86_400)
        let hi = max(min(next, now), lo.addingTimeInterval(3600))
        return lo...hi
    }

    /// The round clock times under the curve, at most seven. One too close to the right end has no room for its label.
    static func clockMarks(in viewport: ClosedRange<Date>, calendar: Calendar = .current) -> [Date] {
        let length = viewport.upperBound.timeIntervalSince(viewport.lowerBound)
        let step = [15, 30, 60, 120, 240].map { TimeInterval($0 * 60) }.first { length / $0 <= 7 } ?? 6 * 3600
        let last = viewport.upperBound.addingTimeInterval(-length * 0.1)
        let midnight = calendar.startOfDay(for: viewport.lowerBound)
        var mark = midnight.addingTimeInterval((viewport.lowerBound.timeIntervalSince(midnight) / step).rounded(.up) * step)
        var marks: [Date] = []
        while mark <= last {
            marks.append(mark)
            mark.addTimeInterval(step)
        }
        return marks
    }

    /// Whether an edge stands so close to the end of the visible range that there is little room to pull it further.
    static func isCramped(_ ts: Int, in viewport: ClosedRange<Date>, now: Date) -> Bool {
        let date = Self.date(ts), room: TimeInterval = 10 * 60
        return date.timeIntervalSince(viewport.lowerBound) < room
            || (viewport.upperBound.timeIntervalSince(date) < room && viewport.upperBound.addingTimeInterval(60) < now)
    }

    private func refreshViewport(force: Bool) {
        let now = Date()
        let start = Self.date(editor.startTs), end = Self.date(editor.endTs)
        switch scope {
        case .focus:
            if force || Self.isCramped(editor.startTs, in: viewport, now: now)
                || Self.isCramped(editor.endTs, in: viewport, now: now) {
                viewport = Self.focusViewport(start: start, end: end, now: now)
            }
        case .day:
            let day = Self.dayViewport(start: start, now: now)
            if force || day.lowerBound != viewport.lowerBound { viewport = day }
        }
    }

    private func clamp(_ d: Date) -> Date { min(max(d, viewport.lowerBound), viewport.upperBound) }

    // MARK: - Data

    private func loadBuckets(for range: ClosedRange<Date>) async {
        let from = Int(range.lowerBound.timeIntervalSince1970)
        let to = Int(range.upperBound.timeIntervalSince1970)
        // About 150 points across the range: one-minute detail for a session, five minutes for a whole day.
        let bucket = min(300, max(60, (to - from) / 150))
        let loaded = await repo.hrBuckets(from: from, to: to, bucketSeconds: bucket)
        guard !Task.isCancelled else { return }
        withAnimation(NoopMotion.gated(StrandMotion.fade, reduced: reduceMotion)) {
            buckets = loaded
            loadedViewport = range
        }
    }
}

/// Task / change keys: `ClosedRange<Date>` and tuples are not Hashable / Equatable on their own.
private struct ViewportKey: Hashable {
    let lo: Date, hi: Date
    init(_ r: ClosedRange<Date>) { lo = r.lowerBound; hi = r.upperBound }
}

private struct SpanKey: Equatable {
    let start: Int, end: Int
}
