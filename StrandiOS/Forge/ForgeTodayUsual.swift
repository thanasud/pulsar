#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore

// "Against your usual" on Today (design A, 13.5.0): one row per measure the wearer placed, with where today's
// figure lies on their own usual. Figure, unit, date and page come from the measure tile's reading
// (`ForgeMeasureReading`). Analysis migration required: no (display only).

/// Where a figure lies on a row's track, every position 0 to 1. Pure, kept apart from the view.
enum ForgeUsualTrack: Equatable {
    /// A band with the value's dot. `side` is -1 below the band, 0 inside, 1 above it.
    case range(band: ClosedRange<Double>, dot: Double, side: Int, warns: Bool)
    /// A day total's way to its goal, or to the usual.
    case bar(Double)

    /// The band in the middle third of the track, the same room on both sides; a value far outside sits at the end.
    static func place(_ value: Double, low: Double, high: Double, warns: Bool = false) -> ForgeUsualTrack {
        let width = max(high - low, abs(high) * 0.02, 0.1)
        let start = (low + high) / 2 - width * 1.5
        func p(_ x: Double) -> Double { min(1, max(0, (x - start) / (width * 3))) }
        return .range(band: p(low)...p(high), dot: p(value), side: value < low ? -1 : value > high ? 1 : 0,
                      warns: warns)
    }

    /// The middle 80 % of the values (10th to 90th percentile, linear between ranks), nil under 14 of them.
    static func middle(_ values: [Double]) -> (low: Double, high: Double)? {
        guard values.count >= 14 else { return nil }
        let sorted = values.sorted()
        func at(_ q: Double) -> Double {
            let rank = q * Double(sorted.count - 1)
            let below = Int(rank)
            let above = min(below + 1, sorted.count - 1)
            return sorted[below] + (sorted[above] - sorted[below]) * (rank - Double(below))
        }
        return (at(0.1), at(0.9))
    }

    /// A day total's share of its goal, or of the usual (the median) when there is no goal and a week of history.
    static func share(_ value: Double, goal: Double?, before: [Double]) -> ForgeUsualTrack? {
        var reference = goal
        if reference == nil, before.count >= 7 { reference = before.sorted()[before.count / 2] }
        guard let reference, reference > 0 else { return nil }
        return .bar(min(1, max(0, value / reference)))
    }
}

struct ForgeTodayUsual: View {
    /// The logical day on screen.
    let day: Date
    @ObservedObject private var store = ForgeTodayWidgetStore.shared
    @ObservedObject private var vitals = ForgeVitalsReadout.shared
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    /// Not read here: it redraws the rows when the wearer changes their units.
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.skinTempDisplayKey) private var skinTempDisplayRaw = ""
    @State private var readings: [String: ForgeMeasureReading] = [:]

    /// One row per measure: the same one placed from two sources reads the same figure twice.
    private var measures: [ForgeTodayWidget] {
        var shown = Set<String>()
        return store.widgets.filter { $0.isUsualRow && shown.insert($0.key ?? "").inserted }
    }

    private struct Reload: Hashable {
        let data: Repository.DerivedReload
        let keys: [String]
        let skinTemp: String
    }

    var body: some View {
        let measures = self.measures
        if !measures.isEmpty {
            VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                Text("Against your usual").font(ForgeFont.section).foregroundStyle(ForgeColor.text)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 4)
                    .padding(.top, 12)
                VStack(spacing: 0) {
                    ForEach(measures) { w in
                        if w.id != measures.first?.id { ForgeTodayDivider() }
                        row(w)
                    }
                }
                .forgeCard(radius: ForgeRadius.card, padding: 0)
            }
            .task(id: Reload(data: repo.derivedReload, keys: measures.compactMap(\.key), skinTemp: skinTempDisplayRaw)) {
                await load(measures.compactMap(\.key))
            }
            .task(id: vitals.key(repo: repo, now: Date())) {
                await vitals.resolve(repo: repo)
            }
        }
    }

    /// One read for all rows.
    private func load(_ keys: [String]) async {
        var read: [String: ForgeMeasureReading] = [:]
        for key in keys {
            read[key] = await ForgeMeasureReading.read(key: key, repo: repo, profile: profile)
            guard !Task.isCancelled else { return }
        }
        readings = read
    }

    private func row(_ w: ForgeTodayWidget) -> some View {
        let key = w.key ?? "hrv"
        let metric = ForgeWidgetMeasures.descriptor(key, w.source)
        let isVital = ForgeVitalsReadout.readingKey(forMeasure: key) != nil
        let vital = ForgeMeasureReading.vital(key, in: vitals)
        // Kept from this run until the read is in, so a row built again draws its figure at once.
        let reading = readings[key] ?? ForgeMeasureReading.kept(key)
        let loading = isVital ? !(repo.loaded && vitals.snapshot?.key == vitals.key(repo: repo, now: Date()))
            : reading == nil
        let figure = (reading ?? ForgeMeasureReading()).figure(key: key, metric: metric, vital: vital)
        let unit = figure == nil ? "" : (reading ?? ForgeMeasureReading()).unit(key: key, metric: metric, vital: vital)
        let track = figure == nil ? nil : self.track(key: key, reading: reading, vital: vital)
        let note = loading ? nil : self.note(key: key, reading: reading, vital: vital, hasFigure: figure != nil)
        let name = ForgeMeasureWidget.shortTitle(key) ?? metric?.title ?? key
        return NavigationLink(value: ForgeMeasureReading.route(key: key, metric: metric, source: w.source)) {
            ForgeUsualRow(symbol: metric?.icon ?? "chart.xyaxis.line", name: name, note: note, track: track,
                          value: figure, unit: unit, loading: loading && figure == nil)
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityLabel(Text(verbatim: spoken(name: name, value: figure, unit: unit, note: note, track: track,
                                                  loading: loading)))
        .accessibilityHint(key == "stress"
                           ? Text("Stress is estimated from your heart rate over the hours. It describes load on your body, not a judgement.")
                           : Text(verbatim: ""))
    }

    private func spoken(name: String, value: String?, unit: String, note: String?, track: ForgeUsualTrack?,
                        loading: Bool) -> String {
        var parts = [name]
        if let value { parts.append([value, unit].filter { !$0.isEmpty }.joined(separator: " ")) }
        else if loading { parts.append(String(localized: "loading")) }
        if let note { parts.append(note) }
        if case .range(_, _, let side, _) = track {
            parts.append(side < 0 ? String(localized: "below your usual")
                         : side > 0 ? String(localized: "above your usual")
                         : String(localized: "within your usual"))
        }
        return parts.joined(separator: ", ")
    }

    private func track(key: String, reading: ForgeMeasureReading?,
                       vital: ForgeMeasureReading.Vital?) -> ForgeUsualTrack? {
        if ForgeVitalsReadout.readingKey(forMeasure: key) != nil {
            // Only the wearer's own range has a track; the typical adult range is said in a word (`note`).
            guard let vital, vital.recency.showsValue, let value = vital.reading.value,
                  let band = vitals.snapshot?.bands[vital.reading.key], band.result.basis == .personal else { return nil }
            return .place(value, low: band.low, high: band.high, warns: !band.isInside)
        }
        guard let reading, let last = reading.points.last else { return nil }
        let today = Repository.logicalDayKey(day)
        let start = MeasureFacts.dayKey(today, minusDays: 30)
        let before = reading.points.filter { $0.day >= start && $0.day < today }.map(\.value)
        if MeasureFacts.drawsTheWeek(forKey: key) {
            // An older day's total is not today's way to the goal.
            guard last.day >= today else { return nil }
            return ForgeUsualTrack.share(last.value,
                                         goal: reading.resolvedTarget ?? MeasureFacts.storedTarget(forKey: key),
                                         before: before)
        }
        return ForgeUsualTrack.middle(before).map { .place(last.value, low: $0.low, high: $0.high) }
    }

    /// The line under the name: an older night's date, the readout's word outside the typical range, or why
    /// there is no figure.
    private func note(key: String, reading: ForgeMeasureReading?, vital: ForgeMeasureReading.Vital?,
                      hasFigure: Bool) -> String? {
        var parts: [String?] = []
        if let vital {
            parts.append(ForgeVitalsReadout.recencyLine(vital.recency, todayKey: vital.todayKey,
                                                        lastKnown: vital.reading.lastKnownText))
            if hasFigure, vital.reading.banding.basis == .population, vital.reading.banding.band == .outOfRange {
                parts.append(BodyVitalSigns.stateText(for: vital.reading.key, banding: vital.reading.banding))
            }
        }
        if let line = ForgeMeasureWidget.joined(parts) { return line }
        if hasFigure { return nil }
        return (reading?.values.count ?? 0) > 1 ? String(localized: "Nothing yet today") : String(localized: "No data yet")
    }
}

/// Symbol, name, track, figure. The track goes before the figure is cut at large text sizes.
private struct ForgeUsualRow: View {
    let symbol: String
    let name: String
    let note: String?
    let track: ForgeUsualTrack?
    let value: String?
    let unit: String
    let loading: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var trackWidth: CGFloat = 104
    @ScaledMetric(relativeTo: .body) private var figureWidth: CGFloat = 76

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(.body)).foregroundStyle(ForgeColor.secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name).font(ForgeFont.body).foregroundStyle(ForgeColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let note {
                    Text(verbatim: note).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if dynamicTypeSize <= .xxLarge {
                // Its room stays without a track, so the tracks of the other rows line up.
                trackView.frame(width: trackWidth, height: 13)
            }
            figure.frame(minWidth: figureWidth, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 54)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var figure: some View {
        if let value {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(verbatim: value).font(ForgeFont.body.monospacedDigit()).foregroundStyle(ForgeColor.text)
                if !unit.isEmpty {
                    Text(verbatim: unit).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                }
            }
            .lineLimit(1)
            .fixedSize()
        } else if loading {
            LoadingBar(width: 40, height: 10)
        }
    }

    @ViewBuilder private var trackView: some View {
        switch track {
        case .range(let band, let dot, _, let warns):
            GeometryReader { geo in
                let w = geo.size.width
                let bandWidth = max(6, w * (band.upperBound - band.lowerBound))
                ZStack(alignment: .leading) {
                    Capsule().fill(ForgeColor.fill).frame(height: 5)
                    Capsule().fill(ForgeColor.secondary)
                        .frame(width: bandWidth, height: 5)
                        .offset(x: min(w - bandWidth, max(0, w * (band.lowerBound + band.upperBound) / 2 - bandWidth / 2)))
                    Circle().fill(warns ? StrandPalette.metricAmber : ForgeColor.text)
                        .overlay(Circle().strokeBorder(ForgeColor.card, lineWidth: 2))
                        .frame(width: 13, height: 13)
                        // Centred on the band's own scale, kept whole at the two ends.
                        .offset(x: min(w - 13, max(0, w * dot - 6.5)))
                }
                .frame(height: 13)
            }
        case .bar(let share):
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(ForgeColor.fill)
                    Capsule().fill(ForgeColor.text).frame(width: max(5, geo.size.width * share))
                }
                .frame(height: 5)
                .frame(maxHeight: .infinity)
            }
        case nil:
            Color.clear
        }
    }
}
#endif
