import SwiftUI
import StrandAnalytics
import StrandDesign
import WhoopStore

/// One resolved vital-sign tile: the latest value across the source precedence, banded against the
/// user's own trailing baseline (population fallback until 14 trusted nights), plus the day + source
/// that supplied it so the caption can name them honestly. The view layer reads only this — all of the
/// source resolution + banding lives in `BodyVitalSigns` so it stays pure and testable.
struct BodyVitalReading: Identifiable {
    let key: String
    let label: String
    let unit: String
    let value: Double?
    let format: (Double) -> String
    let banding: VitalBands.Result
    let metricColor: Color
    let day: String?
    let source: DailyMetricSource?
    let missingCaption: String
    /// Trailing values for this vital (oldest → newest), so the tile can draw a metric-tinted
    /// sparkline with a glowing "now" end-cap like Today's Key-Metrics tiles. Presentation-only:
    /// the resolved value, banding and source are unchanged — this is just the trend for the trail.
    /// Defaulted so existing call sites (previews/tests) keep compiling unchanged.
    var sparkline: [Double]? = nil
    /// #1118: an "unverified" caveat appended to the caption when the resolved value is present but the
    /// strap's own capture is known-unreliable for it (e.g. a WHOOP 4.0 R-R over-count contaminating HRV).
    /// nil = no caveat. Defaulted so existing call sites keep compiling unchanged.
    var caveat: String? = nil
    /// A second reading shown with the caption, under the headline value (#1636).
    ///
    /// Distinct from `caveat`, which says the value is unreliable; this one says what the value means.
    /// Skin temperature is the case: the absolute leads, and the deviation it was derived from is what
    /// makes it legible — "+0.2" says nothing without an anchor, and 34.6 °C says little without
    /// knowing it runs high for you. Pure formatted data (a number and a unit), never a sentence.
    /// Defaulted so existing call sites keep compiling unchanged.
    var secondary: String? = nil
    /// The newest stored value, formatted with its unit, when it lies past the carry window and `value` is
    /// therefore nil. Never a headline: a screen may name it beside its date ("Last 55 ms · 28 Nov") so an
    /// old night is not read as today's, which is why `value` stays nil.
    var lastKnownText: String? = nil

    var id: String { key }

    var formattedValue: String? {
        value.map { "\(format($0)) \(unit)" }
    }

    /// Colour communicates state: in-range = the metric's category colour,
    /// out-of-range = warning amber, no data = tertiary.
    var accent: Color {
        switch banding.band {
        case .noData:     return StrandPalette.textTertiary
        case .inRange:    return metricColor
        case .outOfRange: return StrandPalette.statusWarning
        }
    }

    /// The tile caption: "<day> · <source> · <state>". Falls back to a metric-specific "no value"
    /// line when nothing resolved, so an empty tile still says why instead of a bare dash.
    var stateCaption: String {
        guard let day else { return missingCaption }
        // #1636: the secondary reading leads, so it sits directly under the headline value.
        var parts = secondary.map { [$0] } ?? []
        parts.append(Self.dayLabel(day))
        if let sourceText = Self.sourceLabel(source, key: key) {
            parts.append(sourceText)
        }
        parts.append(stateText)
        if let caveat { parts.append(caveat) }   // #1118: e.g. "unverified · over-reports R-R"
        return parts.joined(separator: " · ")
    }

    var accessibilityText: String {
        guard let v = formattedValue else { return String(localized: "\(label): no data") }
        return String(localized: "\(label): \(v), \(stateCaption)")
    }

    /// Which yardstick judged the value: your own baseline vs the typical adult range. String(localized:)
    /// — StatTile's caption is a plain String rendered via Text(String), which never consults the catalog.
    var stateText: String {
<<<<<<< HEAD
        BodyVitalSigns.stateText(for: key, banding: banding)
=======
        switch (banding.band, banding.basis) {
        case (.noData, _):               return String(localized: "No data")
        case (.inRange, .personal):      return String(localized: "In your range")
        case (.outOfRange, .personal):   return String(localized: "Off baseline")
        case (.inRange, .population):    return String(localized: "Typical range")
        case (.outOfRange, .population): return String(localized: "Outside range")
        }
>>>>>>> v13.2.0-dx
    }

    /// Short provenance word for the caption. The local-cache fallback stays unnamed (previews/tests),
    /// and computed skin temp reads "vs baseline" (#622) since that figure is a ±°C nightly deviation.
    private static func sourceLabel(_ source: DailyMetricSource?, key: String) -> String? {
        guard let source else { return nil }
        switch source {
        case .whoopImport:
            return String(localized: "WHOOP import")
        case .noopComputed:
            // Live pipeline stores ±°C vs personal baseline (#622) — not absolute wrist °C.
            if key == "skin" { return String(localized: "vs baseline") }
            return String(localized: "NOOP computed")
        case .appleHealth:
            return String(localized: "Apple Health")
        case .localCache:
            return nil
        }
    }

    static func dayLabel(_ day: String) -> String {
        if day == BodyVitalSigns.logicalDayKey(Date()) { return String(localized: "Today") }
        guard let date = BodyVitalSigns.dayParser.date(from: day) else { return day }
        return BodyVitalSigns.dayFormatter.string(from: date)
    }
}

/// Builds the body vital-sign readings from source-tagged daily rows. Pure + namespaced so the
/// resolution (per-metric source precedence) and banding can be unit-tested without a Repository.
enum BodyVitalSigns {
    /// Maps a vital-tile key (`resp`, `skin`, `spo2raw`, etc.) to its `MetricCatalog` key.
    static func catalogKey(for tileKey: String) -> String {
        switch tileKey {
        case "resp": return "resp_rate"
        case "skin": return "skin_temp"
        case "spo2raw": return "spo2"
        default: return tileKey
        }
    }

    /// Maps a `MetricCatalog` key back to the canonical tile key used by `BodyVitalSigns`.
    static func tileKey(forCatalogKey key: String) -> String {
        switch key {
        case "resp_rate": return "resp"
        case "skin_temp": return "skin"
        default: return key
        }
    }

    /// Which yardstick judged the value: your own baseline vs the typical adult range.
    static func stateText(for key: String, banding: VitalBands.Result) -> String {
        // Raw SpO₂ is a device-dependent ADC, not a clinical value — never claim an in/out-of-range
        // judgment. Show a plain "uncalibrated" note when a value decoded, "No data" otherwise. (#93)
        if key == "spo2raw" {
            return banding.band == .noData ? String(localized: "No data")
                                           : String(localized: "Uncalibrated")
        }
        switch (banding.band, banding.basis) {
        case (.noData, _):               return String(localized: "No data")
        case (.inRange, .personal):      return String(localized: "In your range")
        case (.outOfRange, .personal):   return String(localized: "Off baseline")
        case (.inRange, .population):    return String(localized: "Typical range")
        case (.outOfRange, .population): return String(localized: "Outside range")
        }
    }

    /// Banding for a single vital reading using the Health tile's exact yardstick: days strictly before
    /// the reading, the same `Baselines` config and population fallback. Returns nil for non-vital keys.
    static func vitalBanding(
        for key: String,
        value: Double?,
        day: String?,
        series: [(day: String, value: Double)]
    ) -> VitalBands.Result? {
        let canonical = tileKey(forCatalogKey: key)
        func historyBeforeReading() -> [Double?] {
            VitalBands.calendarSeries(series.filter { point in
                guard let day else { return true }
                return point.day < day
            }.map { ($0.day, Optional($0.value)) })
        }
        switch canonical {
        case "resp":
            return VitalBands.band(
                value: value,
                history: historyBeforeReading(),
                populationRange: 12...20,
                cfg: Baselines.respCfg
            )
        case "rhr":
            return VitalBands.band(
                value: value,
                history: historyBeforeReading(),
                populationRange: 40...60,
                cfg: Baselines.restingHRCfg
            )
        case "hrv":
            return VitalBands.band(
                value: value,
                history: historyBeforeReading(),
                populationRange: 40...120,
                cfg: Baselines.hrvCfg
            )
        case "spo2":
            return VitalBands.band(
                value: value,
                history: [],
                populationRange: 95...100,
                cfg: nil
            )
        case "spo2raw":
            return VitalBands.band(
                value: value,
                history: [],
                populationRange: 0...65535,
                cfg: nil
            )
        case "skin":
            guard let value else {
                return VitalBands.Result(band: .noData, basis: .population, nights: 0)
            }
            let skinIsAbsolute = VitalBands.isAbsoluteSkinTemp(value)
            return VitalBands.band(
                value: value,
                history: VitalBands.skinTempHistory(matching: value, in: historyBeforeReading()),
                populationRange: skinIsAbsolute ? 33...36 : (-0.6)...0.6,
                cfg: skinIsAbsolute ? Baselines.metricCfg["skin_temp"]! : VitalBands.skinTempDeviationCfg
            )
        default:
            return nil
        }
    }

    /// Verdict label and status matching the Health tile, including "Estimated" for computed SpO₂.
    /// Returns nil when the key is not a vital or when there is no data.
    static func vitalVerdict(
        for key: String,
        value: Double?,
        day: String?,
        series: [(day: String, value: Double)],
        isEstimated: Bool = false
    ) -> (text: String, inRange: Bool)? {
        let canonical = tileKey(forCatalogKey: key)
        guard let result = vitalBanding(for: canonical, value: value, day: day, series: series),
              result.band != .noData else { return nil }
        if canonical == "spo2", isEstimated {
            return (String(localized: "Estimated"), result.band == .inRange)
        }
        return (stateText(for: canonical, banding: result), result.band == .inRange)
    }

    /// Preview/test convenience: wrap plain rows (optionally a separate "today") as local-cache rows.
    static func readings(days: [DailyMetric],
                         today: DailyMetric?,
                         temperatureUnit: TemperatureUnit) -> [BodyVitalReading] {
        var sourceRows = days.map { SourcedDailyMetric(metric: $0, source: .localCache) }
        if let today, !days.contains(where: { $0.day == today.day }) {
            sourceRows.append(SourcedDailyMetric(metric: today, source: .localCache))
        }
        return readings(sourceRows: sourceRows, temperatureUnit: temperatureUnit)
    }

    /// Resolve one metric to a per-day series, taking the FIRST source (by precedence) that carries a value
    /// for each day: imported wins over computed wins over Apple, per `vitalPrecedence`. The tiles and the page
    /// a vital's tile opens both read this, so the two cannot name different figures for one day.
    fileprivate static func precedencePoints(key: String, sourceRows: [SourcedDailyMetric],
                                             _ value: (DailyMetric) -> Double?) -> [VitalPoint] {
        let allowedSources = DailyMetricSource.vitalPrecedence(for: key)
        var byDay: [String: VitalPoint] = [:]
        for source in allowedSources {
            for row in sourceRows where row.source == source {
                guard let v = value(row.metric), byDay[row.metric.day] == nil else { continue }
                byDay[row.metric.day] = VitalPoint(day: row.metric.day, value: v, source: row.source)
            }
        }
        return byDay.values.sorted { $0.day < $1.day }
    }

    /// The daily series a vital's tile resolves, for the page the tile opens, keyed by the catalogue's metric key
    /// (`hrv`, `rhr`, `resp_rate`, `spo2`). `fromAppleHealth` marks a day the strap had no value for. Nil for any
    /// other key.
    static func tileSeries(metricKey: String, sourceRows: [SourcedDailyMetric])
        -> [(day: String, value: Double, fromAppleHealth: Bool)]? {
        let pts: [VitalPoint]
        switch metricKey {
        case "hrv": pts = precedencePoints(key: "hrv", sourceRows: sourceRows, \.avgHrv)
        case "rhr": pts = precedencePoints(key: "rhr", sourceRows: sourceRows) { $0.restingHr.map(Double.init) }
        case "resp_rate": pts = precedencePoints(key: "resp", sourceRows: sourceRows, \.respRateBpm)
        case "spo2": pts = precedencePoints(key: "spo2", sourceRows: sourceRows, \.spo2Pct)
        default: return nil
        }
        return pts.map { (day: $0.day, value: $0.value, fromAppleHealth: $0.source == .appleHealth) }
    }

    static func readings(sourceRows: [SourcedDailyMetric],
                         temperatureUnit: TemperatureUnit,
                         now: Date = Date(),
                         spo2CandidateByDay: [String: Double] = [:],
                         hrvOverCountByDay: [String: Double] = [:],
                         // #1846: the Settings lead-with choice, so this tile agrees with Today and the
                         // detail screen. A setting that reaches two of three surfaces is worse than none.
                         skinTempPreferred: SkinTempDisplay.Kind = .absolute) -> [BodyVitalReading] {
        let logicalDay = logicalDayKey(now)

        func points(key: String, _ value: (DailyMetric) -> Double?) -> [VitalPoint] {
            precedencePoints(key: key, sourceRows: sourceRows, value)
        }

        // Prefer the logical day's value; otherwise the most recent day that has one — so a vital still
        // shows after a day with no wear instead of blanking to "—". That carry is STALENESS-BOUNDED
        // (`Baselines.vitalCarryDays`): it exists to survive a missed night, not to keep a months-old
        // reading under a section headed "Latest". Unbounded, `pts.last` reached back arbitrarily far —
        // a WHOOP CSV import that ended 30 Jul kept this tile reading "15.6 rpm" a fortnight later. The
        // "· 30 Jul ·" in `stateCaption` was not enough: the eye takes the headline number for today's.
        func latest(_ pts: [VitalPoint]) -> VitalPoint? {
            if let today = pts.last(where: { $0.day == logicalDay }) { return today }
            return Baselines.freshestCarried(pts.map { (day: $0.day, value: $0) },
                                             todayKey: logicalDay)?.value
        }

        func history(before day: String?, _ pts: [VitalPoint]) -> [Double?] {
            VitalBands.calendarSeries(pts.filter { point in
                guard let day else { return true }
                return point.day < day
            }.map { ($0.day, Optional($0.value)) })
        }

        let respPoints = points(key: "resp", \.respRateBpm)
        let spo2Points = points(key: "spo2", \.spo2Pct)
        // #103/queue-11a: SpO₂ candidate — WHOOP `spo2_candidate_82`, or an Oura owner's ceiling@100
        // `0x6F` mean (device-conditional, computed in IntelligenceEngine; this view just reads whatever
        // landed in metricSeries). When no calibrated spo2Pct exists AND the toggle is ON, the candidate
        // mean is passed in from metricSeries as a fallback. Neither candidate is a validated calibration
        // and both ship behind this one default-off toggle, never as `spo2Pct` (CLAUDE.md derived-
        // biosignal rule). Built into VitalPoints so the tile + sparkline + `latest()` resolve it the
        // same way.
        let spo2CandidateOn = PuffinExperiment.spo2CandidateDisplayEnabled && !spo2CandidateByDay.isEmpty
        let spo2CandidatePoints: [VitalPoint] = spo2CandidateOn
            ? spo2CandidateByDay.map { (day, value) in
                VitalPoint(day: day, value: value, source: .noopComputed)
            }.sorted { $0.day < $1.day }
            : []
        // No raw SpO₂ reading: `spo2Red` / `spo2Ir` are the v24 words @68 / @70, the long-term averages of the
        // strap's capacitive wear sensor (docs/BLE_REVERSE_ENGINEERING.md), not red and infrared light.
        let rhrPoints = points(key: "rhr") { $0.restingHr.map(Double.init) }
        let hrvPoints = points(key: "hrv", \.avgHrv)
        let skinPoints = points(key: "skin", \.skinTempDevC)
        // #1636: the night's ABSOLUTE, when the strap measured one. Nights scored before that column
        // shipped carry only the deviation and refill on the next scoring pass, so this is empty until
        // then and everything below falls through to the deviation-led behaviour unchanged.
        let skinAbsPoints = points(key: "skin", \.skinTempC)

        let respRow = latest(respPoints)
        // #103/queue-11a: fall back to the spo2_candidate mean when no calibrated spo2Pct exists. The
        // candidate is labelled "from the strap" in the tile caption so it is never read as
        // a calibrated blood-oxygen percentage.
        let spo2Row = latest(spo2Points) ?? latest(spo2CandidatePoints)
        let spo2IsCandidate = spo2Row != nil && latest(spo2Points) == nil
        let rhrRow = latest(rhrPoints)
        let hrvRow = latest(hrvPoints)
        let skinRowDeviation = latest(skinPoints)
        // #1118: mark HRV "unverified" when this night's in-sleep R-R was over-counted — the WHOOP 4.0
        // two-optical-channel artifact that inflates R-R and contaminates RMSSD, so NOOP's HRV won't match
        // WHOOP until the de-dup fix lands. The flag is written only for NOOP's OWN measured capture (an
        // imported WHOOP-app night never sets it), so a pure-import night is never caveated. Gated on the
        // flag ALONE — no source check — to stay behaviourally identical to Android, whose DailyMetric
        // carries no per-row source (feature-level parity). (#1118)
        let hrvCaveat: String? = (hrvRow.map { (hrvOverCountByDay[$0.day] ?? 0) >= 0.5 } ?? false)
            ? String(localized: "unverified · over-reports R-R")
            : nil
        // #2335: the caveat above can only ever decorate a value that IS shown, and the over-count
        // verdict is the very thing that makes `SleepStager.sessionAvgHRV` return nil. So on the night
        // this was written for, there is no row to attach it to and the tile falls through to its
        // missing caption, which said only "No HRV value". The wearer was told nothing, on the one
        // failure NOOP can explain precisely. Say it in the slot that is actually reached.
        let hrvMissingCaption = Self.hrvBlankedByOverCount(hrvOverCountByDay: hrvOverCountByDay,
                                                           todayKey: logicalDay)
            ? String(localized: "Over-reports R-R, so no value is shown")
            : String(localized: "No HRV value")

        // Trailing values (oldest → newest) feeding each tile's sparkline trail. A 2+ point series
        // draws; the tile hides the trail otherwise. Presentation-only — built from the same resolved
        // points already used for the value, just kept as a series rather than collapsed to `latest`.
        func trail(_ pts: [VitalPoint], window: Int = 14) -> [Double] {
            pts.suffix(window).map(\.value)
        }

        // Skin temp is bimodal: CSV imports store ABSOLUTE °C, the on-device pipeline a ±°C DEVIATION —
        // partition the history to the displayed value's kind and pick the matching config + population
        // fallback (±0.6 °C mirrors the illness watch's flag threshold).
        //
        // #1636: resolve the DISPLAYED night first — the freshest that carries either reading — then
        // lead with its absolute if it has one. Asking "does the row I am already showing have an
        // absolute?" is what keeps the tile from silently stepping back to an older night: an
        // import-only night has a deviation and no absolute, and a CALIBRATING night has the reverse
        // (`recomputeSkinTempDev` returns nil until the baseline is usable, while the absolute is
        // already measured — those wearers read "needs ~4 worn nights" today with a real temperature
        // sitting unshown behind it).
        let skinAbsCandidate = latest(skinAbsPoints)
        let skinRowDay: String? = [skinRowDeviation?.day, skinAbsCandidate?.day].compactMap { $0 }.max()
        let skinAbsCandidateOnDay = skinAbsCandidate.flatMap { $0.day == skinRowDay ? $0 : nil }
        // #1846: the same `leadReading` rule the other surfaces use — the preference picks which number is
        // tried first, the other stays the fallback, so choosing one never empties the tile.
        let skinLeadsAbsolute = SkinTempDisplay.leadReading(absC: skinAbsCandidateOnDay?.value,
                                                            devC: skinRowDeviation?.value,
                                                            prefer: skinTempPreferred)?.kind == .absolute
        let skinAbsRow = skinLeadsAbsolute ? skinAbsCandidateOnDay : nil
        let skinRow = skinAbsRow ?? skinRowDeviation ?? skinAbsCandidateOnDay
        let skin = skinRow?.value
        let skinIsAbsolute = skinAbsRow != nil || (skin.map(VitalBands.isAbsoluteSkinTemp) ?? true)
        // The series the tile is actually showing — banding and the sparkline must both read from it, or
        // an absolute would be scored against a history of deviations (#1636).
        let skinSeries = skinAbsRow != nil ? skinAbsPoints : skinPoints
        let skinResult = Self.vitalBanding(
            for: "skin",
            value: skin,
            day: skinRow?.day,
            series: skinSeries.map { (day: $0.day, value: $0.value) }
        ) ?? VitalBands.Result(band: .noData, basis: .population, nights: 0)

        // Resolve the skin-temp label + unit once (#622). Absolute → "Skin Temp" / "°C";
        // deviation → "Skin Temp Δ" / "Δ°C" so −0.1 is never read as a broken thermometer.
        let skinKind: SkinTempDisplay.Kind = skinIsAbsolute ? .absolute : .deviation
        let fahrenheit = temperatureUnit == .fahrenheit
        let skinUnitLabel = SkinTempDisplay.unitSymbol(kind: skinKind, fahrenheit: fahrenheit)
        let skinTitle = skinIsAbsolute
            ? String(localized: "Skin Temp")
            : String(localized: "Skin Temp Δ")
        let skinFormat: (Double) -> String = { c in
            VitalNumber.localized(SkinTempDisplay.numberString(c, kind: skinKind, fahrenheit: fahrenheit, decimals: 1))
        }
        // #1636: the deviation for THE DISPLAYED NIGHT — not the freshest one anywhere. A calibrating
        // night carries an absolute and no deviation, and reaching for the latest deviation there would
        // print a previous night's number under tonight's temperature.
        let skinSecondary: String? = skinAbsRow == nil ? nil
            : skinPoints.last(where: { $0.day == skinRow?.day }).map { dev in
                let n = VitalNumber.localized(SkinTempDisplay.numberString(dev.value, kind: .deviation,
                                                     fahrenheit: fahrenheit, decimals: 1))
                return "\(n) \(SkinTempDisplay.unitSymbol(kind: .deviation, fahrenheit: fahrenheit))"
            }

        let rows: [BodyVitalReading] = [
            BodyVitalReading(
                key: "resp",
                label: String(localized: "Resp Rate"),
                unit: "/min",
                value: respRow?.value,
                format: { VitalNumber.localized(String(format: "%.1f", $0)) },
                banding: Self.vitalBanding(
                    for: "resp",
                    value: respRow?.value,
                    day: respRow?.day,
                    series: respPoints.map { (day: $0.day, value: $0.value) }
                ) ?? VitalBands.Result(band: .noData, basis: .population, nights: 0),
                metricColor: StrandPalette.metricCyan,
                day: respRow?.day,
                source: respRow?.source,
                missingCaption: String(localized: "No respiratory-rate value"),
                sparkline: trail(respPoints)
            ),
            BodyVitalReading(
                key: "spo2",
                label: String(localized: "Blood O₂"),
                unit: "%",
                value: spo2Row?.value,
                format: { String(format: "%.0f", $0) },
                // Population-only on purpose: an absolute <95% floor is meaningful regardless of
                // personal baseline (no "spo2" MetricCfg exists).
                banding: Self.vitalBanding(
                    for: "spo2",
                    value: spo2Row?.value,
                    day: spo2Row?.day,
                    series: []
                ) ?? VitalBands.Result(band: .noData, basis: .population, nights: 0),
                metricColor: StrandPalette.metricCyan,
                day: spo2Row?.day,
                source: spo2Row?.source,
                missingCaption: spo2IsCandidate
                    ? PuffinExperiment.spo2CandidateCaption
                    : (PuffinExperiment.spo2CandidateDisplayEnabled && spo2Row == nil
                       ? String(localized: "toggle ON · no estimate yet")
                       : String(localized: "No SpO₂ import or Health value")),
                sparkline: spo2IsCandidate ? trail(spo2CandidatePoints) : trail(spo2Points)
            ),
            BodyVitalReading(
<<<<<<< HEAD
                key: "spo2raw",
                label: String(localized: "Raw SpO₂"),
                unit: "ADC",
                value: spo2rawRow?.value,
                format: { String(format: "%.0f", $0) },
                // Unbanded on purpose: this is the WHOOP 4.0 raw PPG ADC mean, device/placement-dependent
                // with no clinical range — NOT a calibrated blood-oxygen %. Banding over the full u16 span
                // just keeps the tile cyan (never "off range") while `stateText` labels it uncalibrated, so
                // we never fabricate an in-range / out-of-range clinical judgment on raw sensor data. (#93)
                banding: Self.vitalBanding(
                    for: "spo2raw",
                    value: spo2rawRow?.value,
                    day: spo2rawRow?.day,
                    series: []
                ) ?? VitalBands.Result(band: .noData, basis: .population, nights: 0),
                metricColor: StrandPalette.metricCyan,
                day: spo2rawRow?.day,
                source: spo2rawRow?.source,
                missingCaption: String(localized: "No raw SpO₂ decode for the night"),
                sparkline: trail(spo2rawPoints)
            ),
            BodyVitalReading(
=======
>>>>>>> v13.2.0-dx
                key: "rhr",
                label: String(localized: "Resting HR"),
                unit: "bpm",
                value: rhrRow?.value,
                format: { String(Int($0.rounded())) },
                banding: Self.vitalBanding(
                    for: "rhr",
                    value: rhrRow?.value,
                    day: rhrRow?.day,
                    series: rhrPoints.map { (day: $0.day, value: $0.value) }
                ) ?? VitalBands.Result(band: .noData, basis: .population, nights: 0),
                metricColor: StrandPalette.metricRose,
                day: rhrRow?.day,
                source: rhrRow?.source,
                missingCaption: String(localized: "No resting HR value"),
                sparkline: trail(rhrPoints)
            ),
            BodyVitalReading(
                key: "hrv",
                label: String(localized: "HRV"),
                unit: "ms",
                value: hrvRow?.value,
                format: { String(Int($0.rounded())) },
                banding: Self.vitalBanding(
                    for: "hrv",
                    value: hrvRow?.value,
                    day: hrvRow?.day,
                    series: hrvPoints.map { (day: $0.day, value: $0.value) }
                ) ?? VitalBands.Result(band: .noData, basis: .population, nights: 0),
                metricColor: StrandPalette.metricPurple,
                day: hrvRow?.day,
                source: hrvRow?.source,
                missingCaption: hrvMissingCaption,   // #2335
                sparkline: trail(hrvPoints),
                caveat: hrvCaveat   // #1118
            ),
            BodyVitalReading(
                key: "skin",
                label: skinTitle,
                unit: skinUnitLabel,
                value: skin,
                format: skinFormat,
                banding: skinResult,
                metricColor: StrandPalette.metricAmber,
                day: skinRow?.day,
                source: skinRow?.source,
                // #548/#622: empty is often calibrating (needs ~4 nights for ±deviation) or import-less —
                // not a silent "broken sensor". Absolute °C still arrives via WHOOP CSV import.
                missingCaption: String(localized: "No nightly skin-temp yet — needs ~4 worn nights (or import a WHOOP CSV)"),
                // Keep the trail on the displayed value's kind — absolute °C and ±deviation must not
                // mix on one sparkline (matches the banding partition above).
                sparkline: trail(skinSeries.filter { VitalBands.isAbsoluteSkinTemp($0.value) == skinIsAbsolute }),
                // #1636: the deviation this absolute was derived from, shown beneath it. Only when the
                // headline IS the absolute — on a deviation-led tile it would just repeat the value.
                secondary: skinSecondary
            ),
        ]
        // A vital whose newest night lies past the carry window keeps that night's figure aside, so a screen can
        // name it with its date instead of showing a bare dash. Skin temperature is left out: its stored series
        // is the deviation, which is not the figure its tile leads with.
        let storedByKey: [String: [VitalPoint]] = ["resp": respPoints, "spo2": spo2Points, "rhr": rhrPoints,
                                                   "hrv": hrvPoints]
        return rows.map { row in
            guard row.value == nil, let last = storedByKey[row.key]?.last else { return row }
            var row = row
            row.lastKnownText = "\(row.format(last.value)) \(row.unit)"
            return row
        }
    }

    /// The newest day any resolved reading was sourced from — drives the section's "Latest" trailing label.
    /// #2335: was the most recent night that could have produced an HRV refused for over-counting?
    ///
    /// The `#1118` caveat beside the HRV value can only decorate a value that IS shown, and the
    /// over-count verdict is precisely what makes `SleepStager.sessionAvgHRV` return nil. The two
    /// conditions are therefore near mutually exclusive: on the night the caveat was written for, the
    /// tile is blank and the caveat has nothing to attach to. This answers the blank case instead.
    ///
    /// Keyed off the MAP, not off a resolved row, because a refused night leaves no row to key on.
    /// `hrvOverCountByDay` carries an entry only for nights that had in-sleep R-R (the engine writes
    /// nil when there were none), so its newest key is the most recent night that could have produced
    /// an HRV at all. Day keys are `yyyy-MM-dd`, where lexicographic order IS chronological order.
    ///
    /// Bounded to the SAME carry window the tile is (`Baselines.vitalCarryDays`, via `cutoffKey`). Past
    /// that the tile is blank because the reading went stale, not because it was refused, and blaming an
    /// over-count there points at the wrong thing. The bound also has to live here rather than fall out of
    /// the loaded range: Apple loads 14 days of this series and Android loads RECENT_DAYS_CAP, so a helper
    /// keyed on "whatever was loaded" would answer differently on the two platforms for the same wearer.
    ///
    /// `>= 0.5` rather than `== 1`: the flag round-trips through `metricSeries` as a Double.
    ///
    /// Returns false on an empty map, which is the "no night yet" case (a fresh install, or a wearer
    /// who has not slept in the strap). That blank is not an over-count and must not claim to be one.
    /// Twin of the Kotlin `hrvBlankedByOverCount`.
    static func hrvBlankedByOverCount(hrvOverCountByDay: [String: Double],
                                      todayKey: String) -> Bool {
        guard let newest = hrvOverCountByDay.keys.max() else { return false }
        guard newest >= Baselines.cutoffKey(todayKey: todayKey) else { return false }
        return (hrvOverCountByDay[newest] ?? 0) >= 0.5
    }

    static func latestDayLabel(_ readings: [BodyVitalReading]) -> String? {
        readings.compactMap(\.day).max().map(BodyVitalReading.dayLabel)
    }

    /// The LOGICAL local day for `now` (rolls at 04:00 local). Self-contained so this helper stays pure
    /// and independent of the @MainActor Repository — same boundary, mirrored here for the readings build.
    static func logicalDayKey(_ now: Date, rolloverHour: Int = 4) -> String {
        localDayFormatter.string(from: now.addingTimeInterval(-Double(rolloverHour) * 3_600))
    }

    private static let localDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static let dayParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// UTC, the zone `dayParser` reads the key in: midnight UTC is still the day before in every zone west of it.
    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: "UTC")
        f.setLocalizedDateFormatFromTemplate("dMMM")
        return f
    }()
}

private struct VitalPoint: Equatable {
    let day: String
    let value: Double
    let source: DailyMetricSource
}

private extension DailyMetricSource {
    /// Source precedence for a vital, highest first. Skin temp deliberately omits Apple Health — it
    /// has no 1:1 Apple equivalent for the strap's ±deviation reading, so an Apple absolute value must
    /// not stand in for it. localCache is always last (previews/tests).
    static func vitalPrecedence(for key: String) -> [DailyMetricSource] {
        switch key {
        case "skin":
            return [.whoopImport, .noopComputed, .localCache]
        default:
            return [.whoopImport, .noopComputed, .appleHealth, .localCache]
        }
    }
}

/// A vital's figure in the reader's decimal style. The shared formatters print a fixed "34.3" so stored and
/// logged values stay comparable; a screen shows "34,3" where the language writes a comma, as every other
/// figure beside it does.
enum VitalNumber {
    static func localized(_ figure: String, locale: Locale = AppLanguage.activeLocale) -> String {
        let separator = locale.decimalSeparator ?? "."
        return separator == "." ? figure : figure.replacingOccurrences(of: ".", with: separator)
    }
}
