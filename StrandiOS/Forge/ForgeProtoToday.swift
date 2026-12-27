#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore

/// Design prototype (feature/nav-prototype): a calmer Today with a hierarchy, switched on by the launch argument
/// `--proto-today` so the shipped page and the proposal can be photographed side by side. Not for release.
enum ForgeProto {
    /// `--proto-today list|a|b|c`: which trial Today shows; none without the argument.
    static let variant: String? = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--proto-today"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }()
    static let today = variant == "list"
    static var fullPage: Bool { ["a", "b", "c", "e", "g", "h", "i", "j", "k", "l"].contains(variant ?? "") }
}

/// The day's verdict in one sentence above the rings: what the Charge means for today, in plain words.
struct ForgeProtoVerdict: View {
    let charge: Double?
    let loaded: Bool
    @Environment(\.colorScheme) private var scheme
    /// A soft halo in the page's own light, so the words stay readable over any part of the picture.
    private var halo: Color { scheme == .dark ? .black.opacity(0.55) : .white.opacity(0.75) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(headline)
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .foregroundStyle(ForgeColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .shadow(color: halo, radius: 12)
            Text(line)
                .font(.system(.body, design: .rounded, weight: .medium))
                .foregroundStyle(ForgeColor.text.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)
                .shadow(color: halo, radius: 8)
                .shadow(color: halo, radius: 3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }

    private var headline: String {
        guard loaded, let c = charge else { return String(localized: "Good morning") }
        switch c {
        case ..<34: return String(localized: "Take it easy today")
        case ..<67: return String(localized: "A normal day is fine")
        default: return String(localized: "Ready for a hard day")
        }
    }

    private var line: String {
        guard loaded, let c = charge else { return String(localized: "Your night is still being scored.") }
        switch c {
        case ..<34: return String(localized: "Your body is still recovering. Move gently and sleep early.")
        case ..<67: return String(localized: "Recovered enough for your usual training.")
        default: return String(localized: "Well recovered. A good day to push.")
        }
    }
}

/// The measures under the rings, by role: one large card for what stands out today, the rest as a quiet list, and
/// two tiles only for the things that have a picture of their own.
struct ForgeProtoMeasures: View {
    @EnvironmentObject private var repo: Repository
    @ObservedObject private var vitals = ForgeVitalsReadout.shared

    private var readings: [BodyVitalReading] {
        (vitals.snapshot?.readings ?? [])
            .sorted { Self.order($0.key) < Self.order($1.key) }
    }

    private static func order(_ key: String) -> Int {
        ["hrv", "rhr", "spo2", "resp", "skin"].firstIndex(of: key) ?? 99
    }

    var body: some View {
        let all = readings
        let lead = all.first { $0.banding.band == .outOfRange && $0.value != nil }
        VStack(alignment: .leading, spacing: 16) {
            if let lead { leadCard(lead) }
            VStack(alignment: .leading, spacing: 8) {
                Text("Your body today").font(.system(.title3, design: .rounded, weight: .semibold))
                    .foregroundStyle(ForgeColor.text).padding(.horizontal, 4)
                ForgeGroup {
                    let rows = all.filter { $0.key != lead?.key }
                    ForEach(Array(rows.enumerated()), id: \.element.key) { i, r in
                        if i > 0 { ForgeRowDivider() }
                        NavigationLink(value: TabRoute.metric(r.key)) { row(r) }.buttonStyle(.plain)
                    }
                    if let steps = repo.today?.steps {
                        ForgeRowDivider()
                        NavigationLink(value: TabRoute.metric("steps")) {
                            plainRow(label: String(localized: "Steps"), dot: ForgeColor.effort,
                                     value: steps.formatted(.number.locale(AppLanguage.activeLocale)), unit: "",
                                     state: String(localized: "so far today"), attention: false)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            HStack(alignment: .top, spacing: 12) {
                ForgeEnergyWidget()
                ForgeWaterWidget()
            }
        }
        .task(id: vitals.key(repo: repo, now: Date())) { await vitals.resolve(repo: repo) }
    }

    /// What stands out today, large: the figure, how far from the usual, and the last weeks drawn properly.
    private func leadCard(_ r: BodyVitalReading) -> some View {
        NavigationLink(value: TabRoute.metric(r.key)) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Worth a look").font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.effortInk)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(.footnote, weight: .semibold)).foregroundStyle(ForgeColor.tertiary)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(r.label).font(.system(.title3, design: .rounded, weight: .semibold)).foregroundStyle(ForgeColor.text)
                    Spacer()
                    Text(r.value.map(r.format) ?? "–").font(.system(size: 40, weight: .semibold, design: .rounded))
                        .foregroundStyle(ForgeColor.text).monospacedDigit()
                    Text(r.unit).font(.system(.body, design: .rounded)).foregroundStyle(ForgeColor.secondary)
                }
                if let s = r.sparkline, s.count > 2 {
                    ForgeProtoLine(values: Array(s.suffix(21)), tint: r.metricColor)
                        .frame(height: 84)
                }
                Text(r.stateText + (r.secondary.map { " · \($0)" } ?? ""))
                    .font(.system(.subheadline)).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .forgeCard(radius: ForgeRadius.card, padding: 18)
        }
        .buttonStyle(LiquidPressStyle())
    }

    private func row(_ r: BodyVitalReading) -> some View {
        plainRow(label: r.label, dot: r.metricColor, value: r.value.map(r.format) ?? "–", unit: r.unit,
                 state: r.value == nil ? String(localized: "no reading") : r.stateText,
                 attention: r.banding.band == .outOfRange)
    }

    private func plainRow(label: String, dot: Color, value: String, unit: String, state: String, attention: Bool) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Circle().fill(dot).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(label).font(.system(.body)).foregroundStyle(ForgeColor.text)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(value).font(.system(.body, design: .rounded, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(ForgeColor.text)
                    if !unit.isEmpty { Text(unit).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary) }
                }
                Text(state).font(ForgeFont.caption)
                    .foregroundStyle(attention ? ForgeColor.effortInk : ForgeColor.secondary)
            }
            Image(systemName: "chevron.right").font(.system(.caption, weight: .semibold)).foregroundStyle(ForgeColor.tertiary)
        }
        .padding(.vertical, 12).padding(.horizontal, 16)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A smooth line over the last weeks with a soft fill, the newest point marked.
struct ForgeProtoLine: View {
    let values: [Double]
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let lo = (values.min() ?? 0), hi = (values.max() ?? 1)
            let span = max(hi - lo, 0.0001)
            let pts = values.enumerated().map { i, v in
                CGPoint(x: geo.size.width * CGFloat(i) / CGFloat(max(values.count - 1, 1)),
                        y: geo.size.height * (1 - CGFloat((v - lo) / span)) * 0.82 + geo.size.height * 0.06)
            }
            ZStack {
                Self.smooth(pts, close: geo.size.height)
                    .fill(LinearGradient(colors: [tint.opacity(0.22), tint.opacity(0)], startPoint: .top, endPoint: .bottom))
                Self.smooth(pts, close: nil)
                    .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                if let last = pts.last {
                    Circle().fill(tint).frame(width: 9, height: 9).position(last)
                    Circle().stroke(ForgeColor.card, lineWidth: 2).frame(width: 9, height: 9).position(last)
                }
            }
        }
        .accessibilityHidden(true)
    }

    static func smooth(_ p: [CGPoint], close: CGFloat?) -> Path {
        var path = Path()
        guard let first = p.first else { return path }
        path.move(to: first)
        for i in 1..<p.count {
            let a = p[i - 1], b = p[i]
            let mid = (b.x - a.x) / 2
            path.addCurve(to: b, control1: CGPoint(x: a.x + mid, y: a.y), control2: CGPoint(x: b.x - mid, y: b.y))
        }
        if let h = close, let last = p.last {
            path.addLine(to: CGPoint(x: last.x, y: h))
            path.addLine(to: CGPoint(x: first.x, y: h))
            path.closeSubpath()
        }
        return path
    }
}
#endif

#if os(iOS)
/// Design prototype D (`--proto-today d`): the shipped Today without the tile grid. The measures stand on the ring
/// card under the rings, each with one plain sentence on what it means today.
struct ProtoCardValues: View {
    @EnvironmentObject private var repo: Repository
    @ObservedObject private var vitals = ForgeVitalsReadout.shared

    var body: some View {
        let rows = ProtoTodayData.readings(vitals).filter { $0.value != nil }
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.key) { i, r in
                Rectangle().fill(ForgeColor.separator).frame(height: 0.5)
                    .padding(.leading, i == 0 ? 0 : 18)
                NavigationLink(value: TabRoute.metric(r.key)) { row(r) }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .task(id: vitals.key(repo: repo, now: Date())) { await vitals.resolve(repo: repo) }
    }

    private func row(_ r: BodyVitalReading) -> some View {
        let off = r.banding.band == .outOfRange
        return HStack(alignment: .center, spacing: 12) {
            Circle().fill(r.metricColor).frame(width: 8, height: 8).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.label).font(.system(.subheadline, design: .rounded, weight: .semibold)).foregroundStyle(ForgeColor.text)
                Text(Self.sentence(r)).font(.system(.footnote, design: .rounded))
                    .foregroundStyle(off ? ForgeColor.effortInk : ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(r.value.map(r.format) ?? "–").font(.system(size: 24, weight: .semibold, design: .rounded))
                    .monospacedDigit().foregroundStyle(ForgeColor.text)
                Text(r.unit).font(.system(.caption, design: .rounded)).foregroundStyle(ForgeColor.secondary)
            }
        }
        .padding(.vertical, 11)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// One plain sentence per measure: what today's figure means, not how it is computed.
    static func sentence(_ r: BodyVitalReading) -> String {
        let off = r.banding.band == .outOfRange
        switch (r.key, off) {
        case ("hrv", true): return String(localized: "Below your usual. Your body is still under load.")
        case ("hrv", false): return String(localized: "In your usual range. Your body has recovered.")
        case ("rhr", true): return String(localized: "Higher than usual. Often after hard days, alcohol or a cold.")
        case ("rhr", false): return String(localized: "Calm and in your usual range.")
        case ("spo2", true): return String(localized: "Lower than usual tonight. Worth watching if it stays.")
        case ("spo2", false): return String(localized: "Your blood carried oxygen as usual.")
        case ("resp", true): return String(localized: "Breathing faster than usual. An early sign of illness for some.")
        case ("resp", false): return String(localized: "Breathing steady, as on most nights.")
        case ("skin", true): return String(localized: "Warmer or cooler than usual. Watch it with the others.")
        case ("skin", false): return String(localized: "Skin temperature as usual.")
        default: return off ? String(localized: "Outside your usual range.") : String(localized: "In your usual range.")
        }
    }
}
#endif
