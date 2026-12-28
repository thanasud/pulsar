#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics

/// The heart page's vitals against the wearer's usual: the sentence over them, then one band per vital with the
/// night's value large, its distance from the usual, and the dot on the band. Everything comes from the shared
/// vitals snapshot (`ForgeVitalsReadout`), the one the Health tab's tiles and head read, so a dot inside the band
/// here is a tile that says "In your range" there.
struct ForgeVitalBandsSection: View {
    let snapshot: ForgeVitalsReadout.Snapshot?
    let recalculating: Bool

    private var shown: [BodyVitalReading] {
        guard let snapshot else { return [] }
        return ForgeVitalsReadout.Snapshot.bandedKeys.compactMap { key in
            snapshot.reading(key).flatMap { $0.value == nil ? nil : $0 }
        }
    }

    /// The vitals with nothing current, named once at the foot of the card rather than as empty rows.
    private var missing: [String] {
        guard let snapshot else { return [] }
        return ForgeVitalsReadout.Snapshot.bandedKeys.compactMap { key in
            guard let r = snapshot.reading(key), r.value == nil else { return nil }
            return ForgeHealthView.plainLabel(r)
        }
    }

    var body: some View {
        let head = ForgeVitalsReadout.head(snapshot, recalculating: recalculating)
        let rows = shown
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Against your usual").font(.system(.subheadline, weight: .medium)).foregroundStyle(ForgeColor.secondary)
                Text(ForgeVitalsReadout.title(snapshot, recalculating: recalculating)).font(.system(.title2, weight: .bold)).foregroundStyle(ForgeColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let detail = head.detail {
                    Text(detail).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 4)

            if !(snapshot?.key.loaded ?? false), rows.isEmpty {
                ForgeLinesLoading(lines: 4).forgeCard(radius: ForgeRadius.card, padding: 16)
            } else if let snapshot, !rows.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.key) { index, r in
                        if index > 0 { Rectangle().fill(ForgeColor.separator).frame(height: 0.5) }
                        ForgeVitalBandRow(reading: r, band: snapshot.bands[r.key],
                                          recencyLine: ForgeVitalsReadout.recencyLine(snapshot.recency(r.key),
                                                                                      todayKey: snapshot.todayKey))
                    }
                    let missing = self.missing
                    if !missing.isEmpty {
                        Rectangle().fill(ForgeColor.separator).frame(height: 0.5)
                        Text("No recent reading: \(missing.joined(separator: ", "))")
                            .font(ForgeFont.caption).foregroundStyle(ForgeColor.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 14)
                    }
                }
                .forgeCard(radius: ForgeRadius.card, padding: 16)

                // How to read the bands, once, under them. Where any band is still the typical adult range, the
                // second sentence says so instead of claiming the wearer's own nights.
                let typical = rows.contains { snapshot.bands[$0.key]?.result.basis == .population }
                Text(typical
                     ? String(localized: "A dot inside the shaded band means nothing unusual. Until there are enough nights, a band shows the typical adult range.")
                     : String(localized: "A dot inside the shaded band means nothing unusual. The band is where your own nights usually fall."))
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }
}

/// One vital on its band: the name quiet, the value large, how far it sits from the usual, and the dot on the
/// shaded band with the usual marked.
struct ForgeVitalBandRow: View {
    let reading: BodyVitalReading
    let band: VitalReadout.UsualBand?
    /// "from 3 Dec" when the value is not from last night.
    let recencyLine: String?
    var isAlert = false

    private var value: Double? { reading.value }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(ForgeHealthView.plainLabel(reading))
                    .font(isAlert ? .headline : .system(.subheadline, weight: .medium))
                    .foregroundStyle(isAlert ? ForgeColor.text : ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if let recencyLine, !isAlert {
                    Text(recencyLine).font(ForgeFont.caption).foregroundStyle(ForgeColor.tertiary).lineLimit(1)
                }
                if let verdict {
                    Text(verbatim: verdict.word)
                        .font(.system(.caption, weight: .semibold))
                        .foregroundStyle(verdictInk(verdict.inside))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(verdictInk(verdict.inside).opacity(0.14)))
                        .lineLimit(1)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: value.map(reading.format) ?? "–")
                    .font(ForgeFont.figure(30)).foregroundStyle(ForgeColor.text)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(verbatim: reading.unit).font(.system(.footnote, weight: .medium)).foregroundStyle(ForgeColor.secondary)
                Spacer(minLength: 8)
                Text(verbatim: deviationText)
                    .font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(band.map { $0.isInside ? ForgeColor.secondary : verdictInk(false) } ?? ForgeColor.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            if let band, let value {
                let placed = ForgeToday.place(value, low: band.low, high: band.high)
                ForgeUsualBandTrack(position: placed.position, band: placed.band,
                                    usual: band.usualPosition(onTrack: placed.band),
                                    inside: band.isInside, usesAccent: isAlert)
            }
            if let recencyLine, isAlert {
                Text(recencyLine).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            }
        }
        .padding(.vertical, isAlert ? 0 : 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibilityText))
    }

    private func verdictInk(_ inside: Bool) -> Color {
        if isAlert { return ForgeColor.text }
        return inside ? ForgeColor.chargeInk : ForgeColor.effortInk
    }

    /// One word on the card, read before the number: inside the band is normal, outside it says which side.
    /// The same `isInside` the dot's colour reads, so the word and the dot cannot disagree.
    private var verdict: (word: String, inside: Bool)? {
        guard let band, let value else {
            return isAlert ? (String(localized: "Outside range"), false) : nil
        }
        if band.isInside { return (String(localized: "Normal"), true) }
        let above = value > (band.usual ?? (band.low + band.high) / 2)
        return (above ? String(localized: "Higher") : String(localized: "Lower"), false)
    }

    /// "+4 bpm vs usual", "Right at your usual", or the typical range while there is no usual yet.
    private var deviationText: String {
        guard let band, let value else { return isAlert ? "" : reading.stateText }
        let fahrenheit = reading.key == "skin" && ForgeToday.readerTemperatureUnit == .fahrenheit
        if let offset = band.offset(of: value) {
            let shown = fahrenheit ? offset * 9 / 5 : offset
            let text = Self.figure(abs(shown), key: reading.key)
            // Judged on the figure as printed: a change that rounds to nothing reads as none, not as "+0".
            let scale = pow(10, Double(Self.decimals(reading.key)))
            guard (abs(shown) * scale).rounded() != 0 else {
                return String(localized: "Right at your usual")
            }
            let figure = (shown > 0 ? "+" : "−") + text + " " + Self.unit(reading, fahrenheit: fahrenheit)
            return String(localized: "\(figure) vs usual")
        }
        func edge(_ c: Double) -> String {
            guard reading.key == "skin", fahrenheit else { return Self.figure(c, key: reading.key) }
            // An absolute wrist temperature converts whole; a change from the usual only scales.
            return Self.figure(VitalBands.isAbsoluteSkinTemp(band.low) ? c * 9 / 5 + 32 : c * 9 / 5, key: reading.key)
        }
        let span = String(localized: "\(edge(band.low)) to \(edge(band.high))")
        return String(localized: "Typical range \(span + " " + Self.unit(reading, fahrenheit: fahrenheit))")
    }

    private var accessibilityText: String {
        let label = ForgeHealthView.plainLabel(reading)
        guard let value else { return label }
        var parts = [label, "\(reading.format(value)) \(reading.unit)", deviationText, verdict?.word ?? reading.stateText]
        if let recencyLine { parts.append(recencyLine) }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// Whole numbers for heart figures and blood oxygen, one decimal for breathing and skin temperature.
    private static func figure(_ v: Double, key: String) -> String {
        v.formatted(.number.precision(.fractionLength(decimals(key))).locale(AppLanguage.activeLocale))
    }

    private static func decimals(_ key: String) -> Int { key == "resp" || key == "skin" ? 1 : 0 }

    /// The unit a change is read in: a skin-temperature change is plain degrees, never "Δ°C vs usual".
    private static func unit(_ r: BodyVitalReading, fahrenheit: Bool) -> String {
        guard r.key == "skin" else { return r.unit }
        return fahrenheit ? "°F" : "°C"
    }
}

/// A value on a shaded band: the track, the band, the usual as a short upright mark and the value as a dot, in
/// the Charge page's marks. The dot is green inside the band and orange outside it, never a third colour.
struct ForgeUsualBandTrack: View {
    /// The value on a 0 to 100 track.
    let position: Double
    /// The band on the same track.
    let band: ClosedRange<Double>
    /// The usual on the same track, when there is one.
    var usual: Double? = nil
    let inside: Bool
    var usesAccent = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let bandInk = usesAccent ? ForgeColor.secondary : ForgeColor.chargeInk
            let dotInk = usesAccent ? ForgeColor.accent : (inside ? ForgeColor.chargeInk : ForgeColor.effortInk)
            ZStack(alignment: .leading) {
                Capsule().fill(ForgeColor.fill).frame(height: 6)
                Capsule().fill(bandInk.opacity(ForgeOpacity.band))
                    .frame(width: max(8, w * (band.upperBound - band.lowerBound) / 100), height: 12)
                    .offset(x: max(0, min(w - 8, w * band.lowerBound / 100)))
                if let usual {
                    Capsule().fill(bandInk.opacity(0.55)).frame(width: 3, height: 18)
                        .offset(x: max(0, min(w - 3, w * usual / 100 - 1.5)))
                }
                Circle().fill(dotInk).frame(width: 16, height: 16)
                    .overlay(Circle().strokeBorder(ForgeColor.card, lineWidth: 2))
                    .offset(x: max(0, min(w - 16, w * position / 100 - 8)))
            }
            .frame(height: 18)
        }
        .frame(height: 18)
        .accessibilityHidden(true)
    }
}
#endif
