#if os(iOS)
import SwiftUI
import Charts
import StrandAnalytics
import StrandCore
import StrandDesign
import WhoopStore

/// The night in lanes on the redesign's Sleep tab: the sleeping pulse from blue to red with its lowest point,
/// then one lane per stage (awake, REM, light, deep) with its share and length, ruled at the pulse chart's time marks.
///
/// The same data the classic stage timeline draws (`StageDetailView`): the night's intervals smoothed for display
/// (`StageRunSmoothing`, 90 s), the shares from `Stages.sharePercent` (which sum to 100) and three-minute
/// pulse buckets for this night. The lowest pulse is read from the same buckets the curve draws.
///
/// The colour runs over the night's own range on the shared pulse colours (`StrandPalette.pulseColor`): its
/// lowest minutes blue, its highest red. A sleeping pulse sits far below the training zones the day chart is
/// coloured by, so on that scale a whole night would read one shade of blue and show nothing.
///
/// A symbol in the header swaps the lanes for the Mac's stages graph (`ForgeStageGraph`), which the wearer can
/// tap stage by stage, or for the Mac's stepped stage chart in the shape picked there; the choice is kept on the
/// device (`ForgeNightChart`).
struct ForgeStageLanes: View {
    let night: Night
    @EnvironmentObject private var repo: Repository
    @State private var nightHR: [HRBucket] = []
    /// The night's pulse has been read once, so the card may say that there is none.
    @State private var pulseRead = false
    /// Active touch position across the lanes (0...1 along the night), for time and heart-rate readout (T2-S6).
    @State private var scrubFraction: Double?
    @State private var lanesWidth: CGFloat = 1
    /// The part of the night a pinch shows, for the pulse and the four lanes together; nil for all of it.
    @State private var zoom: ClosedRange<Date>?
    @State private var reading = false
    /// The night's pulse by the minute, read on the first pinch.
    @State private var minuteHR: [HRBucket] = []
    /// Which chart this card draws, chosen in its header and kept on this device (Android keeps the same
    /// choice under the same key in its preferences).
    @AppStorage(ForgeNightChart.storageKey) private var chartRaw = ForgeNightChart.lanes.rawValue
    /// The stepped chart shape (the key the Mac reads), chosen in this card's chart menu and used by the
    /// third choice; Classic there means the rows the "graph" choice draws, so it reads as Fill here.
    @AppStorage(SleepChartStyle.storageKey) private var macStyleRaw = SleepChartStyle.classic.rawValue

    fileprivate static var clock: DateFormatter { AppClock.hourMinuteFormatter() }

    /// The night's runs smoothed for display in the core (`StageRunSmoothing`, 90 s), the one implementation
    /// Android's lanes and stages graph draw from too.
    static func smoothed(_ night: Night) -> [SleepInterval] {
        StageRunSmoothing.smooth(night.intervals.sorted { $0.start < $1.start }.map {
            StageRunSmoothing.Run(stage: $0.stage.rawValue, start: $0.start, end: $0.end)
        }, minDuration: 90).compactMap { run in
            SleepStage(rawValue: run.stage).map { SleepInterval(stage: $0, start: run.start, end: run.end) }
        }
    }

    var body: some View {
        let chart = ForgeNightChart(rawValue: chartRaw) ?? .lanes
        VStack(alignment: .leading, spacing: 10) {
            header(chart)
            switch chart {
            case .lanes: lanes
            case .graph: ForgeStageGraph(night: night)
            case .hypnogram:
                StageDetailView(night: night, intervals: night.intervals.sorted { $0.start < $1.start },
                                styleOverride: macStyle)
            }
        }
    }

    /// The section title with the chart choice beside it: a quiet symbol that opens the two charts, the one
    /// on screen ticked. The title names the chart that is showing.
    private func header(_ chart: ForgeNightChart) -> some View {
        let title: LocalizedStringKey = switch chart {
        case .lanes: "Stages in lanes"
        case .graph: "Stages graph"
        case .hypnogram: "Stages"
        }
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            ForgeSectionTitle(title: title)
            Menu {
                Picker(selection: $chartRaw) {
                    Text("Stages in lanes").tag(ForgeNightChart.lanes.rawValue)
                    Text("Stages graph").tag(ForgeNightChart.graph.rawValue)
                    Text("Stage breakdown").tag(ForgeNightChart.hypnogram.rawValue)
                } label: {
                    Text("Choose the stages chart")
                }
                .pickerStyle(.inline)
                if chart == .hypnogram {
                    // The Mac's stepped shapes and colour ramps, the same choice its Appearance settings offer.
                    Picker(selection: macStyleBinding) {
                        ForEach(Self.steppedStyles) { Text($0.label).tag($0) }
                    } label: {
                        Text("Style")
                    }
                    .pickerStyle(.inline)
                }
            } label: {
                Text(Image(systemName: "chart.xyaxis.line"))
                    .font(ForgeFont.rowLabel)
                    .foregroundStyle(ForgeColor.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text("Choose the stages chart"))
        }
    }

    /// The stepped shapes the Mac draws (Classic is the rows of the "graph" choice).
    private static let steppedStyles: [SleepChartStyle] = [.filled, .garminFilled, .ribbon]

    /// The Mac chart's shape: the stored one, Fill while the stored one is Classic.
    private var macStyle: SleepChartStyle {
        let stored = SleepChartStyle.resolve(macStyleRaw)
        return Self.steppedStyles.contains(stored) ? stored : .filled
    }

    private var macStyleBinding: Binding<SleepChartStyle> {
        Binding(get: { macStyle }, set: { macStyleRaw = $0.rawValue })
    }

    /// The default chart: the pulse on its timeline, then the four lanes ruled at its marks, in one card with
    /// no panels inside it.
    private var lanes: some View {
        let smoothed = Self.smoothed(night)
        let sessionSpan = TimeInterval(max(1, night.session.endTs - night.session.effectiveStartTs))
        let whole = max(sessionSpan, (smoothed.map(\.end).max() ?? 1) - Night.chartOrigin)
        let home = night.onsetDate.addingTimeInterval(Night.chartOrigin)...night.onsetDate.addingTimeInterval(Night.chartOrigin + whole)
        let window = zoom ?? home
        let origin = window.lowerBound.timeIntervalSince(night.onsetDate)
        let span = window.upperBound.timeIntervalSince(window.lowerBound)
        let s = night.stages
        return VStack(alignment: .leading, spacing: 16) {
            pulse(smoothed: smoothed, origin: origin, span: span)
            ForEach([SleepStage.awake, .rem, .light, .deep], id: \.self) { stage in
                lane(stage, minutes: minutes(stage, s), percent: s.sharePercent(stage),
                     intervals: smoothed, origin: origin, span: span)
            }
        }
        .background(GeometryReader { geo in
            Color.clear
                .onAppear { lanesWidth = max(1, geo.size.width) }
                .onChange(of: geo.size.width) { _, w in lanesWidth = max(1, w) }
        })
        .overlay(alignment: .top) {
            if let f = scrubFraction {
                Rectangle()
                    .fill(ForgeColor.text.opacity(0.35))
                    .frame(width: 1)
                    .frame(maxHeight: .infinity)
                    .offset(x: max(0, min(lanesWidth, lanesWidth * f)) - lanesWidth / 2)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .chartHoldToRead(zoom != nil, reading: $reading) { x in
            scrubFraction = x.map { min(max($0 / max(1, lanesWidth), 0), 1) }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 6)
                .onChanged { value in
                    // Only respond to mostly horizontal scrubs so vertical scrolling stays natural.
                    guard abs(value.translation.width) >= abs(value.translation.height) * 0.8 else { return }
                    scrubFraction = min(max(value.location.x / max(1, lanesWidth), 0), 1)
                }
                .onEnded { _ in scrubFraction = nil },
            including: zoom == nil ? .all : .subviews
        )
        .chartZoom($zoom, home: home, minSpan: 600, held: reading)
        .task(id: zoom != nil) {
            guard zoom != nil, minuteHR.isEmpty else { return }
            minuteHR = await repo.hrBuckets(from: night.session.effectiveStartTs, to: night.session.endTs, bucketSeconds: 60)
        }
        .forgeCard(radius: ForgeRadius.card, padding: 16)
        .forgeKeepsSideSwipe()
        // Keyed on the window the night now has, so a corrected bed or wake time reloads the line.
        .task(id: [night.session.effectiveStartTs, night.session.endTs]) {
            let read = await repo.hrBuckets(from: night.session.effectiveStartTs, to: night.session.endTs, bucketSeconds: 180)
            guard !Task.isCancelled else { return }
            nightHR = read
            minuteHR = []
            pulseRead = true
        }
        .onChange(of: [night.session.effectiveStartTs, night.session.endTs]) { _, _ in
            scrubFraction = nil
            zoom = nil
        }
        // The touch that began a pinch was reading a value until then.
        .onChange(of: zoom == nil) { _, _ in scrubFraction = nil }
    }

    private func minutes(_ stage: SleepStage, _ s: Stages) -> Double {
        switch stage {
        case .awake: return s.awake
        case .rem: return s.rem
        case .light: return s.light
        case .deep: return s.deep
        }
    }

    @ViewBuilder
    private func pulse(smoothed: [SleepInterval], origin: TimeInterval, span: TimeInterval) -> some View {
        let whole = nightHR.filter { $0.bpm > 0 }
        let start = night.onsetDate.addingTimeInterval(origin), end = start.addingTimeInterval(span)
        // Up to four hours on screen the curve is drawn by the minute, with a little beyond each edge.
        let fine = zoom != nil && span <= 4 * 3_600 && !minuteHR.isEmpty
        let validHR = zoom == nil ? whole : (fine ? minuteHR.filter { $0.bpm > 0 } : whole).filter {
            Double($0.ts) >= start.timeIntervalSince1970 - 200 && Double($0.ts) <= end.timeIntervalSince1970 + 200
        }
        let low = whole.min { $0.bpm < $1.bpm || ($0.bpm == $1.bpm && $0.ts > $1.ts) }
        let scrubbedTime = scrubFraction.map { start.addingTimeInterval(span * $0) }
        let scrubbedBucket = scrubbedTime.flatMap { t in
            validHR.min { abs(Double($0.ts) - t.timeIntervalSince1970) < abs(Double($1.ts) - t.timeIntervalSince1970) }
        }
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Heart rate").font(ForgeFont.rowLabel).foregroundStyle(ForgeColor.text)
                Spacer(minLength: 8)
                if let t = scrubbedTime {
                    if let b = scrubbedBucket {
                        Text(verbatim: "\(Int(b.bpm.rounded())) bpm · \(Self.clock.string(from: t))")
                            .font(ForgeFont.caption.monospacedDigit()).foregroundStyle(ForgeColor.text)
                    } else {
                        Text(verbatim: Self.clock.string(from: t))
                            .font(ForgeFont.caption.monospacedDigit()).foregroundStyle(ForgeColor.text)
                    }
                } else if let low {
                    Text("Lowest \(Int(low.bpm.rounded())) bpm at \(Self.clock.string(from: Date(timeIntervalSince1970: TimeInterval(low.ts))))")
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                }
            }
            if pulseRead && whole.isEmpty {
                Text("No heart rate for this night")
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            } else {
                NightPulseChart(buckets: validHR, whole: whole, low: low, start: start, end: end)
                    .frame(height: 120)
            }
        }
        // The curve itself is hidden from VoiceOver; the card says in words what it draws.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Heart rate through the night"))
        .accessibilityValue(Text(pulseSummary(low: low)))
        .chartAudio(String(localized: "Heart rate through the night"), [.dated(nightHR.filter { $0.bpm > 0 }.map {
            (date: Date(timeIntervalSince1970: TimeInterval($0.ts)), value: $0.bpm)
        }, as: .time)], as: .number(unit: "bpm"))
    }

    /// The pulse curve in words: its range over the night and when it was lowest.
    private func pulseSummary(low: HRBucket?) -> String {
        let beats = nightHR.map(\.bpm).filter { $0 > 0 }
        guard let lo = beats.min(), let hi = beats.max() else {
            return pulseRead ? String(localized: "No heart rate for this night") : String(localized: "loading")
        }
        let range = String(localized: "from \(Int(lo.rounded())) to \(Int(hi.rounded())) bpm")
        guard let low else { return range }
        let at = Self.clock.string(from: Date(timeIntervalSince1970: TimeInterval(low.ts)))
        return range + ", " + String(localized: "lowest at \(at)")
    }

    private func lane(_ stage: SleepStage, minutes: Double, percent: Int, intervals: [SleepInterval],
                      origin: TimeInterval, span: TimeInterval) -> some View {
        let color = StrandPalette.sleepStageColor(stage)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(stage.label).font(ForgeFont.rowLabel)
                    .foregroundStyle(ForgeColor.text)
                Text(verbatim: (Double(percent) / 100).formatted(.percent.locale(AppLanguage.activeLocale))).font(ForgeFont.rowLabel).foregroundStyle(color)
                Spacer(minLength: 8)
                Text(ForgeTodayView.hoursMinutes(minutes))
                    .font(ForgeFont.rowLabel).foregroundStyle(ForgeColor.text)
            }
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    LaneTrack()
                    // The pulse chart's time marks, carried down through every lane.
                    ForEach(1..<3) { i in
                        Rectangle().fill(ForgeColor.text.opacity(0.12))
                            .frame(width: 1, height: geo.size.height)
                            .offset(x: geo.size.width * CGFloat(i) / 3)
                    }
                    ForEach(intervals.filter { $0.stage == stage }) { iv in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(color)
                            .frame(width: max(2, CGFloat((iv.end - iv.start) / span) * geo.size.width),
                                   height: geo.size.height)
                            .offset(x: CGFloat((iv.start - origin) / span) * geo.size.width)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            .frame(height: 22)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [stage.label,
                                            (Double(percent) / 100).formatted(.percent.locale(AppLanguage.activeLocale)),
                                            ForgeNightNeed.durationWords(Int(minutes.rounded()))].joined(separator: ", ")))
    }

    /// The sleeping pulse as a curve whose colour climbs from blue to red with the beat, a dot on its lowest
    /// minute, on the lanes' own time span so a spike sits right above the stage it happened in.
    private struct NightPulseChart: View {
        let buckets: [HRBucket]
        /// The whole night, whose range sets the scale and the colours, so both hold still while a part is looked at.
        let whole: [HRBucket]
        let low: HRBucket?
        let start: Date
        let end: Date

        var body: some View {
            let values = whole.map(\.bpm)
            let sorted = values.sorted()
            let lo = sorted.first ?? 0
            let hi = sorted.last ?? 1
            // The night's own range on the six pulse colours: lowest blue, red from the top of its usual minutes
            // (the 99th percentile), so one brief spike does not leave the rest of the night a single shade.
            // Built once per chart instead of twice per bucket (SP-5).
            let redFrom = sorted.isEmpty ? hi : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.99))]
            let level: (Double) -> Double = { redFrom > lo ? min(1, max(0, ($0 - lo) / (redFrom - lo))) * HeartRateColorScale.topLevel : 0 }
            // A line's gradient runs over the line's own height, so it is cut to what is drawn: a beat keeps its colour.
            let drawn = buckets.map(\.bpm)
            let drawnLo = drawn.min() ?? lo, drawnHi = drawn.max() ?? hi
            let gradient = StrandPalette.pulseGradient(lo: drawnLo, hi: drawnHi, level: level)
            let lineGradient = LinearGradient(gradient: gradient, startPoint: .bottom, endPoint: .top)
            let areaGradient = LinearGradient(
                gradient: Gradient(stops: gradient.stops.map { .init(color: $0.color.opacity(0.18), location: $0.location) }),
                startPoint: .bottom, endPoint: .top
            )
            Chart {
                ForEach(buckets, id: \.ts) { b in
                    AreaMark(x: .value("Time", Date(timeIntervalSince1970: TimeInterval(b.ts))),
                             yStart: .value("Floor", lo - 4), yEnd: .value("bpm", b.bpm))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(areaGradient)
                    LineMark(x: .value("Time", Date(timeIntervalSince1970: TimeInterval(b.ts))), y: .value("bpm", b.bpm))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(lineGradient)
                }
                if let low {
                    PointMark(x: .value("Time", Date(timeIntervalSince1970: TimeInterval(low.ts))), y: .value("bpm", low.bpm))
                        .symbolSize(60)
                        .foregroundStyle(StrandPalette.pulseColor(level: 0))
                }
            }
            .chartXScale(domain: start...end)
            .chartYScale(domain: min(lo, drawnLo) - 6...max(hi, drawnHi) + 2)
            .chartPlotStyle { $0.clipped() }
            // The night's timeline under the curve: the same four marks the lanes below are ruled at.
            .chartXAxis {
                AxisMarks(values: ForgeStageLanes.ticks(start: start, end: end)) { value in
                    AxisGridLine().foregroundStyle(ForgeColor.separator)
                    AxisTick(length: 4).foregroundStyle(ForgeColor.tertiary)
                    AxisValueLabel(anchor: Self.anchor(value.index, of: 4)) {
                        if let date = value.as(Date.self) {
                            Text(verbatim: ForgeStageLanes.clock.string(from: date))
                                .font(ForgeFont.axis).monospacedDigit()
                                .foregroundStyle(ForgeColor.secondary)
                        }
                    }
                }
            }
            // No bpm scale beside the curve: it would narrow the plot and pull its time marks off the lanes'.
            // The lowest beat is labelled on the curve and in the header instead.
            .chartYAxis(.hidden)
            .accessibilityHidden(true)
        }

        /// The first label hangs right of its mark and the last left of it, so neither runs off the card.
        private static func anchor(_ index: Int, of count: Int) -> UnitPoint {
            index == 0 ? .topLeading : index == count - 1 ? .topTrailing : .top
        }
    }

    /// Four evenly spaced moments across the night: onset, two between, wake. The pulse axis labels them and
    /// the lanes are ruled at them, so a spike and the stage under it line up by eye.
    static func ticks(start: Date, end: Date) -> [Date] {
        (0..<4).map { start.addingTimeInterval(end.timeIntervalSince(start) * Double($0) / 3) }
    }

    /// The empty lane: a faint hatch, so time outside the stage reads as part of the night rather than a gap.
    fileprivate struct LaneTrack: View {
        var body: some View {
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(ForgeColor.text.opacity(0.04)))
                var path = Path()
                var x: CGFloat = -size.height
                while x < size.width {
                    path.move(to: CGPoint(x: x, y: size.height))
                    path.addLine(to: CGPoint(x: x + size.height, y: 0))
                    x += 6
                }
                context.stroke(path, with: .color(ForgeColor.text.opacity(0.07)), lineWidth: 1)
            }
        }
    }
}

/// The two charts the Sleep page can draw for a night, chosen in the card's header (tester request 2026-12-15:
/// the Mac's stage graph, where a stage can be tapped, was missing on the phone). Both stay; the lanes are the
/// default.
enum ForgeNightChart: String, CaseIterable {
    /// The pulse from blue to red over four plain lanes (`ForgeStageLanes`).
    case lanes
    /// The Mac's stages graph (`StageDetailView`'s timeline), as `ForgeStageGraph` draws it.
    case graph
    /// The Mac's stepped stage chart as its Sleep tab draws it (`StageDetailView` in Fill, Garmin Fill or
    /// Ribbon), the shape picked under it (owner, 2026-12-18).
    case hypnogram

    /// Kept per device. Android stores the same values under the same key (`ForgeSleepStageGraph.kt`).
    static let storageKey = "forge.sleep.nightChart"
}

/// The Mac's stages graph on the iPhone Sleep page: the sleeping heart rate over the night (the Mac's own
/// `SleepHRChart`, touch and hold to read a minute), then one row per stage (awake, REM, light, deep) with its
/// share, length and stretches on the night's timeline, the clock at onset, midpoint and wake, and a line that
/// answers a tapped stage with tonight against the wearer's usual range.
///
/// Tapping a row highlights that stage: the heart-rate line takes its colour inside it, its columns are washed,
/// the other rows grey out; tapping it again clears it. The data is the Mac's: the night's intervals smoothed
/// for display, the shares from `Stages.sharePercent` and the usual range from the core
/// (`StageTypicalRange`, the resolver the Mac card reads). Android draws the same graph from the same core
/// calls (`ForgeSleepStageGraph.kt`). Calm chrome: sentence-case stage names, no tracked capitals.
struct ForgeStageGraph: View {
    let night: Night
    @EnvironmentObject private var repo: Repository
    /// The tapped stage, local to this card; cleared when the night changes.
    @State private var selected: SleepStage?
    /// One-minute sleeping-pulse buckets for this night, as the Mac's graph reads them.
    @State private var nightHR: [HRBucket] = []
    /// The part of the night a pinch shows, nil for all of it.
    @State private var zoom: ClosedRange<Date>?
    @State private var reading = false

    private static let order: [SleepStage] = [.awake, .rem, .light, .deep]

    var body: some View {
        let smoothed = ForgeStageLanes.smoothed(night)
        let whole = max(1, (smoothed.map(\.end).max() ?? 1) - Night.chartOrigin)
        let home = night.onsetDate.addingTimeInterval(Night.chartOrigin)...night.onsetDate.addingTimeInterval(Night.chartOrigin + whole)
        let window = zoom ?? home
        let origin = window.lowerBound.timeIntervalSince(night.onsetDate)
        let span = window.upperBound.timeIntervalSince(window.lowerBound)
        let s = night.stages
        VStack(alignment: .leading, spacing: 10) {
            SleepHRChart(nightHR: nightHR, intervals: smoothed, origin: origin, span: span, night: night,
                         selectedStage: selected, timeFormatter: ForgeStageLanes.clock,
                         edges: zoom == nil ? nil : [Night.chartOrigin, Night.chartOrigin + whole], held: $reading)
                .frame(height: 124)
                .padding(.horizontal, 10)
                .padding(.bottom, 2)
            ForEach(Self.order, id: \.self) { stage in
                row(stage, minutes: Self.minutes(stage, s), percent: s.sharePercent(stage),
                    intervals: smoothed, origin: origin, span: span)
            }
            axis(start: window.lowerBound, span: span)
            insight(s)
                .frame(minHeight: NoopMetrics.compactHintMinHeight, alignment: .topLeading)
                .padding(.horizontal, 2)
        }
        .chartZoom($zoom, home: home, minSpan: 600, held: reading)
        .forgeKeepsSideSwipe(zoom != nil)
        .forgeCard(radius: ForgeRadius.card, padding: 16)
        // Keyed on the window the night now has, so a corrected bed or wake time reloads the line.
        .task(id: [night.session.effectiveStartTs, night.session.endTs]) {
            nightHR = await repo.hrBuckets(from: night.session.effectiveStartTs, to: night.session.endTs, bucketSeconds: 60)
        }
        .onChange(of: night.session.startTs) { _, _ in selected = nil }
        .onChange(of: [night.session.effectiveStartTs, night.session.endTs]) { _, _ in zoom = nil }
    }

    private static func minutes(_ stage: SleepStage, _ s: Stages) -> Double {
        switch stage {
        case .awake: return s.awake
        case .rem: return s.rem
        case .light: return s.light
        case .deep: return s.deep
        }
    }

    /// The core's name for a stage (`StageTypicalRange.Stage`).
    private static func coreStage(_ stage: SleepStage) -> StageTypicalRange.Stage {
        switch stage {
        case .awake: return .wake
        case .rem: return .rem
        case .light: return .light
        case .deep: return .deep
        }
    }

    private static func words(_ minutes: Double) -> String {
        ForgeNightNeed.durationWords(Int(minutes.rounded()))
    }

    /// One stage: its name, share and length over a hatched night-long track with its stretches. The selected
    /// row is outlined; with another stage selected this row's stretches and share grey out.
    private func row(_ stage: SleepStage, minutes: Double, percent: Int, intervals: [SleepInterval],
                     origin: TimeInterval, span: TimeInterval) -> some View {
        let color = StrandPalette.sleepStageColor(stage)
        let isSelected = selected == stage
        let dimmed = selected != nil && !isSelected
        let duration = Self.words(minutes)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(stage.label).font(ForgeFont.rowLabel)
                    .foregroundStyle(ForgeColor.text)
                Text(verbatim: (Double(percent) / 100).formatted(.percent.locale(AppLanguage.activeLocale)))
                    .font(ForgeFont.rowLabel)
                    .foregroundStyle(dimmed ? ForgeColor.tertiary : color)
                Spacer(minLength: 8)
                Text(duration).font(ForgeFont.rowLabel)
                    .foregroundStyle(ForgeColor.text)
            }
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    ForgeStageLanes.LaneTrack()
                    ForEach(intervals.filter { $0.stage == stage }) { iv in
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(dimmed ? ForgeColor.tertiary.opacity(0.55) : color)
                            .frame(width: max(2, CGFloat((iv.end - iv.start) / span) * geo.size.width),
                                   height: geo.size.height)
                            .offset(x: CGFloat((iv.start - origin) / span) * geo.size.width)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            .frame(height: 20)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ForgeColor.text.opacity(0.045)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .stroke(isSelected ? StrandPalette.hairlineStrong : Color.clear, lineWidth: 1.5))
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(StrandMotion.fade) { selected = isSelected ? nil : stage }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(stage.label): \(duration), \(percent) percent of the night"))
        .accessibilityHint(Text("Highlights this stage on the sleep chart"))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// Onset, midpoint and wake under the rows (or of the pinched part), aligned with their tracks.
    private func axis(start: Date, span: TimeInterval) -> some View {
        let clock = ForgeStageLanes.clock
        return HStack {
            Text(verbatim: clock.string(from: start))
            Spacer()
            Text(verbatim: clock.string(from: start.addingTimeInterval(span / 2)))
            Spacer()
            Text(verbatim: clock.string(from: start.addingTimeInterval(span)))
        }
        .font(ForgeFont.axis).monospacedDigit()
        .foregroundStyle(ForgeColor.secondary)
        .padding(.horizontal, 10)
        .accessibilityHidden(true)
    }

    /// With a stage tapped, tonight against the wearer's usual range for it ("REM 2 h 45 min · typically 1 h 50
    /// min to 2 h 20 min, above your usual."); otherwise the hint that the rows can be tapped. The Mac card's
    /// own sentences, with the range and the verdict from the core.
    @ViewBuilder
    private func insight(_ s: Stages) -> some View {
        if let sel = selected {
            let minutes = Self.minutes(sel, s)
            if let r = StageTypicalRange.range(Self.coreStage(sel), days: repo.days,
                                               before: StoreReader.sleepEndDayKey(night.session.endTs)) {
                let phrase: String = {
                    switch StageTypicalRange.verdict(minutes: minutes, range: r) {
                    case .above: return String(localized: "above your usual")
                    case .below: return String(localized: "below your usual")
                    case .about: return String(localized: "about your usual")
                    }
                }()
                (Text(sel.label).fontWeight(.semibold).foregroundColor(StrandPalette.sleepStageColor(sel))
                    + Text(" \(Self.words(minutes)) · typically \(Self.words(r.lo)) to \(Self.words(r.hi)), \(phrase)."))
                    .font(ForgeFont.caption)
                    .foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("\(sel.label): \(Self.words(minutes)). Not enough history yet for a typical range.")
                    .font(ForgeFont.caption)
                    .foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text("Tap a stage to compare with your 30-day typical.")
                .font(ForgeFont.caption)
                .foregroundStyle(ForgeColor.tertiary)
        }
    }
}

/// The week under the night on the Sleep tab: the seven nights up to the shown one as bars of time asleep, the
/// need as a dashed line, the shown night full colour. Read from the same stored nightly totals the History
/// chart at the foot of the page draws, so the two cannot disagree.
struct ForgeSleepWeekStrip: View {
    /// The shown night's wake day, `yyyy-MM-dd`.
    let wakeDay: String
    let days: [DailyMetric]
    /// The nightly need in minutes, the one the head and the Rest score use.
    let needMin: Double
    /// The shown night's time asleep as the head counts it, so one night has one length on the page (T2-S1).
    let shownAsleepMin: Double

    private static let parser: DateFormatter = {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f
    }()

    /// "7:46", the head's own spelling of a night (`9:14 h`), short enough for seven columns.
    private static func clockHours(_ hours: Double) -> String {
        let minutes = Int((hours * 60).rounded())
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    private var nights: [(day: String, date: Date, hours: Double?)] {
        guard let end = Self.parser.date(from: wakeDay) else { return [] }
        let byDay = Dictionary(days.map { ($0.day, $0.totalSleepMin) }, uniquingKeysWith: { a, _ in a })
        return (0..<7).reversed().compactMap { back in
            guard let date = Calendar(identifier: .gregorian).date(byAdding: .day, value: -back, to: end) else { return nil }
            let key = Self.parser.string(from: date)
            let minutes = key == wakeDay && shownAsleepMin > 0 ? shownAsleepMin : byDay[key] ?? nil
            return (key, date, minutes.map { $0 / 60 })
        }
    }

    var body: some View {
        let rows = nights
        let needH = needMin / 60
        let top = max(needH, rows.compactMap(\.hours).max() ?? needH) * 1.1
        VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(rows, id: \.day) { row in
                let shown = row.day == wakeDay
                VStack(spacing: 6) {
                    Text(verbatim: row.hours.map { Self.clockHours($0) } ?? "–")
                        .font(.system(.footnote, design: .rounded, weight: shown ? .bold : .medium)).monospacedDigit()
                        .foregroundStyle(shown ? ForgeColor.text : ForgeColor.tertiary)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    GeometryReader { geo in
                        let h = geo.size.height
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(ForgeColor.text.opacity(0.05))
                            if let hours = row.hours {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(ForgeColor.rest.opacity(shown ? 1 : 0.45))
                                    .frame(height: max(4, h * hours / top))
                            }
                        }
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(ForgeColor.text.opacity(0.55))
                                .frame(height: 1.5)
                                .offset(y: -h * needH / top)
                        }
                    }
                    .frame(height: 72)
                    Text(row.date.formatted(.dateTime.weekday(.narrow).locale(AppLanguage.activeLocale)))
                        .font(.system(.caption, weight: shown ? .bold : .medium))
                        .foregroundStyle(shown ? ForgeColor.text : ForgeColor.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
            // What the line across the bars is, once, in words.
            Text("The line is what you need: \(Self.clockHours(needH)) h")
                .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
        }
        .forgeCard(radius: ForgeRadius.card, padding: 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: rows.map { row in
            [row.date.formatted(.dateTime.weekday(.wide).locale(AppLanguage.activeLocale)),
             row.hours.map { ForgeNightNeed.durationWords(Int(($0 * 60).rounded())) } ?? "–"].joined(separator: " ")
        }.joined(separator: ", ")))
    }
}
#endif
