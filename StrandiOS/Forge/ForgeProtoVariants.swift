#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore

/// Design prototypes (feature/nav-prototype): three Today pages of equal effort, chosen by the launch argument
/// `--proto-today a|b|c`, so they can be photographed beside the shipped page. Not for release.
///
/// A "Mood": the whole page in the colour of today's state, no cards, the figures straight on the colour.
/// B "Data as the picture": a large animated two-week chart is the page's picture, the vitals a swipeable row.
/// C "One theme": the day's scene fills the top with the day's theme on it, the vitals as a varied grid.
struct ProtoTodayInput {
    let rings: AnyView
    let charge: Double?
    let effort: Double?
    let rest: Double?
    let loaded: Bool
    let adviceTitle: String?
    let adviceReason: String?
    let add: AnyView
    let onProfile: () -> Void
    let onCoach: () -> Void
    var workouts: [ForgeTimeline.Workout] = []
    var sleeps: [ForgeTimeline.Sleep] = []
    var effortTarget: ClosedRange<Double>? = nil
    /// Every workout and night the last read holds (two days), for a page that turns back a day.
    var allWorkouts: [ForgeTimeline.Workout] = []
    var allSleeps: [ForgeTimeline.Sleep] = []
    var effortStored: Double? = nil
    var effortScale: EffortScale = .hundred
    var onAdd: () -> Void = {}
    /// The last full read of the day's entries (two days), for the day list.
    var dayInput: ForgeTimeline.Input? = nil
    var unitSystem: UnitSystem = .metric
}

// MARK: - Shared pieces

enum ProtoWords {
    static func headline(_ c: Double?, loaded: Bool) -> String {
        guard loaded, let c else { return String(localized: "Good morning") }
        switch c {
        case ..<34: return String(localized: "Take it easy today")
        case ..<67: return String(localized: "A normal day is fine")
        default: return String(localized: "Ready for a hard day")
        }
    }

    static func line(_ c: Double?, loaded: Bool) -> String {
        guard loaded, let c else { return String(localized: "Your night is still being scored.") }
        switch c {
        case ..<34: return String(localized: "Your body is still recovering. Move gently and sleep early.")
        case ..<67: return String(localized: "Recovered enough for your usual training.")
        default: return String(localized: "Well recovered. A good day to push.")
        }
    }

    static func date() -> String {
        Repository.logicalDay(Date()).formatted(.dateTime.weekday(.wide).day().month(.wide).locale(AppLanguage.activeLocale))
    }
}

/// The page's own colour for today's state: a deep night violet when Charge is low, a dusk teal in the middle,
/// a forest green when recovered. Two stops each, top and bottom.
enum ProtoMood {
    static func colors(_ c: Double?) -> (Color, Color) {
        guard let c else { return (Color(protoHex: 0x23283A), Color(protoHex: 0x0E1018)) }
        switch c {
        case ..<34: return (Color(protoHex: 0x3A2E7A), Color(protoHex: 0x0F0C24))
        case ..<67: return (Color(protoHex: 0x1D5566), Color(protoHex: 0x0A1C22))
        default: return (Color(protoHex: 0x16704F), Color(protoHex: 0x06201A))
        }
    }
}

/// The vitals and history every variant reads, loaded once.
@MainActor final class ProtoTodayData: ObservableObject {
    @Published var charge: [Double] = []
    @Published var effort: [Double] = []
    @Published var days: [String] = []

    func load(_ repo: Repository) {
        let recent = Array(repo.days.suffix(14))
        days = recent.map(\.day)
        charge = recent.map { $0.recovery ?? 0 }
        effort = recent.map { $0.strain ?? 0 }
    }

    static func readings(_ vitals: ForgeVitalsReadout) -> [BodyVitalReading] {
        (vitals.snapshot?.readings ?? [])
            .sorted { order($0.key) < order($1.key) }
    }

    private static func order(_ key: String) -> Int { ["hrv", "rhr", "spo2", "resp", "skin"].firstIndex(of: key) ?? 99 }
}

/// A round glass control in the header, as the floating tab bar's.
struct ProtoGlassIcon: View {
    let symbol: String
    var light = false
    var tint: Color? = nil
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(tint ?? (light ? Color.white : ForgeColor.text))
            .frame(width: 44, height: 44)
            .background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(light ? 0.18 : 0.5), lineWidth: 0.5))
    }
}

/// A line that draws itself when it appears.
struct ProtoDrawnLine: View {
    let values: [Double]
    let tint: Color
    var fill: Color? = nil
    var lineWidth: CGFloat = 3
    @State private var progress: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let pts = Self.points(values, size: geo.size)
            ZStack {
                if let fill {
                    ForgeProtoLine.smooth(pts, close: geo.size.height)
                        .fill(LinearGradient(colors: [fill.opacity(0.35), fill.opacity(0)], startPoint: .top, endPoint: .bottom))
                        .opacity(Double(progress))
                }
                ForgeProtoLine.smooth(pts, close: nil)
                    .trim(from: 0, to: progress)
                    .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                if let last = pts.last {
                    Circle().fill(tint).frame(width: 10, height: 10).position(last).opacity(progress >= 1 ? 1 : 0)
                }
            }
        }
        .onAppear { withAnimation(.easeOut(duration: 1.2)) { progress = 1 } }
        .accessibilityHidden(true)
    }

    static func points(_ v: [Double], size: CGSize) -> [CGPoint] {
        guard v.count > 1 else { return [] }
        let lo = v.min() ?? 0, hi = v.max() ?? 1, span = max(hi - lo, 0.0001)
        return v.enumerated().map { i, x in
            CGPoint(x: size.width * CGFloat(i) / CGFloat(v.count - 1),
                    y: size.height * (1 - CGFloat((x - lo) / span)) * 0.84 + size.height * 0.08)
        }
    }
}

// MARK: - A: Mood

struct ProtoTodayMood: View {
    let input: ProtoTodayInput
    @EnvironmentObject private var repo: Repository
    @ObservedObject private var vitals = ForgeVitalsReadout.shared
    @StateObject private var data = ProtoTodayData()

    var body: some View {
        let (top, bottom) = ProtoMood.colors(input.loaded ? input.charge : nil)
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                VStack(alignment: .leading, spacing: 8) {
                    Text(ProtoWords.headline(input.charge, loaded: input.loaded))
                        .font(.system(size: 40, weight: .bold, design: .rounded)).foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(ProtoWords.line(input.charge, loaded: input.loaded))
                        .font(.system(.title3, design: .rounded)).foregroundStyle(.white.opacity(0.72))
                        .fixedSize(horizontal: false, vertical: true)
                }
                input.rings.environment(\.colorScheme, .dark)
                if let t = input.adviceTitle { focus(t) }
                chart
                figures
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 120)
        }
        .scrollIndicators(.hidden)
        .forgeDemoScrollAnchor()
        .background(LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .task(id: repo.refreshSeq) { data.load(repo); await vitals.resolve(repo: repo) }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Today").font(.system(.headline, design: .rounded)).foregroundStyle(.white)
                Text(ProtoWords.date()).font(.system(.subheadline, design: .rounded)).foregroundStyle(.white.opacity(0.6))
            }
            Spacer()
            input.add
            Button(action: input.onProfile) { ProtoGlassIcon(symbol: "person.crop.circle", light: true) }.buttonStyle(.plain)
        }
        .padding(.top, 8)
    }

    private func focus(_ title: String) -> some View {
        Button(action: input.onCoach) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Focus today").font(.system(.footnote, design: .rounded, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                Text(title).font(.system(size: 24, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                if let r = input.adviceReason {
                    Text(r).font(.system(.body, design: .rounded)).foregroundStyle(.white.opacity(0.7))
                        .multilineTextAlignment(.leading).lineLimit(3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
    }

    private var chart: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(DomainTheme.charge.productName), two weeks").font(.system(.footnote, design: .rounded, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                Spacer()
                if let avg = average { Text("avg \(avg)").font(.system(.footnote, design: .rounded)).foregroundStyle(.white.opacity(0.55)) }
            }
            ProtoDrawnLine(values: data.charge.filter { $0 > 0 }, tint: .white, fill: .white).frame(height: 150)
        }
    }

    private var average: Int? {
        let v = data.charge.filter { $0 > 0 }
        return v.isEmpty ? nil : Int((v.reduce(0, +) / Double(v.count)).rounded())
    }

    private var figures: some View {
        let rows = ProtoTodayData.readings(vitals)
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 24), GridItem(.flexible())], alignment: .leading, spacing: 24) {
            ForEach(rows, id: \.key) { r in
                NavigationLink(value: TabRoute.metric(r.key)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.label).font(.system(.footnote, design: .rounded, weight: .semibold)).foregroundStyle(.white.opacity(0.55))
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(r.value.map(r.format) ?? "–").font(.system(size: 36, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white).monospacedDigit()
                            Text(r.unit).font(.system(.subheadline, design: .rounded)).foregroundStyle(.white.opacity(0.6))
                        }
                        Text(r.stateText).font(.system(.footnote, design: .rounded))
                            .foregroundStyle(r.banding.band == .outOfRange ? Color(protoHex: 0xFFB37A) : .white.opacity(0.6))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 4)
    }
}

// MARK: - B: Data as the picture

struct ProtoTodayData2: View {
    let input: ProtoTodayInput
    @EnvironmentObject private var repo: Repository
    @ObservedObject private var vitals = ForgeVitalsReadout.shared
    @StateObject private var data = ProtoTodayData()
    @State private var grown = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header.padding(.horizontal, 20)
                input.rings.scaleEffect(0.82).frame(height: 150).padding(.horizontal, 20)
                weekChart
                VStack(alignment: .leading, spacing: 6) {
                    Text(ProtoWords.headline(input.charge, loaded: input.loaded))
                        .font(.system(size: 30, weight: .bold, design: .rounded)).foregroundStyle(ForgeColor.text)
                    Text(input.adviceTitle ?? ProtoWords.line(input.charge, loaded: input.loaded))
                        .font(.system(.body, design: .rounded)).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 20)
                carousel
            }
            .padding(.bottom, 120)
        }
        .scrollIndicators(.hidden)
        .forgeDemoScrollAnchor()
        .background(LinearGradient(colors: [Color(protoHex: 0xDCE8F5), Color(protoHex: 0xF6F1EC)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .environment(\.colorScheme, .light)
        .task(id: repo.refreshSeq) {
            data.load(repo); await vitals.resolve(repo: repo)
            withAnimation(.spring(duration: 0.9, bounce: 0.2).delay(0.2)) { grown = true }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                Text(ProtoWords.date()).font(.system(.subheadline, design: .rounded, weight: .medium)).foregroundStyle(ForgeColor.secondary)
                Text("Today").font(.system(size: 34, weight: .bold, design: .rounded)).foregroundStyle(ForgeColor.text)
            }
            Spacer()
            input.add
            Button(action: input.onProfile) { ProtoGlassIcon(symbol: "person.crop.circle") }.buttonStyle(.plain)
        }
        .padding(.top, 8)
    }

    /// Fourteen days as tall rounded columns, Charge in its band colour, today's column full strength and named.
    private var weekChart: some View {
        // Today's column reads the ring's own figure, so the two can never disagree.
        var values = data.charge
        if let c = input.charge, !values.isEmpty { values[values.count - 1] = c }
        let last = values.count - 1
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Your last two weeks").font(.system(.headline, design: .rounded)).foregroundStyle(ForgeColor.text)
                Spacer()
                Text("Charge").font(.system(.subheadline, design: .rounded)).foregroundStyle(ForgeColor.secondary)
            }
            .padding(.horizontal, 20)
            GeometryReader { geo in
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                        VStack(spacing: 6) {
                            if i == last { Text("\(Int(v))").font(.system(.subheadline, design: .rounded, weight: .bold)).foregroundStyle(ForgeColor.text) }
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(StrandPalette.recoveryColor(v).opacity(i == last ? 1 : 0.45))
                                .frame(height: grown ? max(8, (geo.size.height - 44) * CGFloat(v / 100)) : 8)
                            Text(Self.weekday(data.days[protoSafe: i])).font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundStyle(ForgeColor.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: 200)
            .padding(.horizontal, 16)
        }
    }

    private static func weekday(_ key: String?) -> String {
        guard let key else { return "" }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: key) else { return "" }
        return String(d.formatted(.dateTime.weekday(.narrow).locale(AppLanguage.activeLocale)))
    }

    private var carousel: some View {
        let rows = ProtoTodayData.readings(vitals)
        return ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(rows, id: \.key) { r in
                    NavigationLink(value: TabRoute.metric(r.key)) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(r.label).font(.system(.subheadline, design: .rounded, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
                            HStack(alignment: .firstTextBaseline, spacing: 3) {
                                Text(r.value.map(r.format) ?? "–").font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                                    .foregroundStyle(ForgeColor.text)
                                Text(r.unit).font(.system(.footnote, design: .rounded)).foregroundStyle(ForgeColor.secondary)
                            }
                            if let s = r.sparkline, s.count > 2 {
                                ProtoDrawnLine(values: Array(s.suffix(14)), tint: r.metricColor, fill: r.metricColor, lineWidth: 2.5)
                                    .frame(height: 56)
                            }
                            Text(r.stateText).font(.system(.footnote, design: .rounded, weight: .medium))
                                .foregroundStyle(r.banding.band == .outOfRange ? ForgeColor.effortInk : ForgeColor.secondary)
                        }
                        .frame(width: 170, alignment: .leading)
                        .padding(16)
                        .background(.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
        .scrollIndicators(.hidden)
    }
}

// MARK: - C: One theme

struct ProtoTodayTheme: View {
    let input: ProtoTodayInput
    @EnvironmentObject private var repo: Repository
    @ObservedObject private var vitals = ForgeVitalsReadout.shared
    @StateObject private var data = ProtoTodayData()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                stage
                input.rings
                    .padding(.vertical, 14)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .padding(.horizontal, 16)
                    .padding(.top, -64)
                bento.padding(.horizontal, 16)
            }
            .padding(.bottom, 120)
        }
        .scrollIndicators(.hidden)
        .forgeDemoScrollAnchor()
        .ignoresSafeArea(edges: .top)
        .background(ForgeColor.canvas.ignoresSafeArea())
        .task(id: repo.refreshSeq) { data.load(repo); await vitals.resolve(repo: repo) }
    }

    /// The day's scene over the top of the page, the theme of the day written on its calm lower part.
    private var stage: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear.frame(height: 470)
                .background(alignment: .top) { ForgeScrollingMotif().frame(height: 520) }
                .clipped()
            LinearGradient(colors: [.black.opacity(0), .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 6) {
                Text(ProtoWords.date()).font(.system(.subheadline, design: .rounded, weight: .medium)).foregroundStyle(.white.opacity(0.8))
                Text(ProtoWords.headline(input.charge, loaded: input.loaded))
                    .font(.system(size: 38, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text(input.adviceTitle ?? ProtoWords.line(input.charge, loaded: input.loaded))
                    .font(.system(.body, design: .rounded, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 24).padding(.bottom, 84)
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 8) {
                input.add
                Button(action: input.onProfile) { ProtoGlassIcon(symbol: "person.crop.circle", light: true) }.buttonStyle(.plain)
            }
            .padding(.top, 60).padding(.trailing, 16)
        }
    }

    /// The vitals in a grid of two sizes: the one that stands out (or HRV) wide with its chart, the rest square.
    private var bento: some View {
        let rows = ProtoTodayData.readings(vitals)
        let lead = rows.first { $0.banding.band == .outOfRange } ?? rows.first
        let rest = rows.filter { $0.key != lead?.key }
        return VStack(spacing: 12) {
            if let lead { wide(lead) }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                ForEach(rest, id: \.key) { r in square(r) }
            }
        }
    }

    private func wide(_ r: BodyVitalReading) -> some View {
        NavigationLink(value: TabRoute.metric(r.key)) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(r.label).font(.system(.headline, design: .rounded)).foregroundStyle(ForgeColor.text)
                    Spacer()
                    Text(r.stateText).font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .foregroundStyle(r.banding.band == .outOfRange ? ForgeColor.effortInk : ForgeColor.chargeInk)
                }
                HStack(alignment: .bottom, spacing: 16) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(r.value.map(r.format) ?? "–").font(.system(size: 52, weight: .bold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(ForgeColor.text)
                        Text(r.unit).font(.system(.body, design: .rounded)).foregroundStyle(ForgeColor.secondary)
                    }
                    if let s = r.sparkline, s.count > 2 {
                        ProtoDrawnLine(values: Array(s.suffix(21)), tint: r.metricColor, fill: r.metricColor).frame(height: 70)
                    }
                }
            }
            .padding(20)
            .background(ForgeColor.card, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func square(_ r: BodyVitalReading) -> some View {
        NavigationLink(value: TabRoute.metric(r.key)) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle().fill(r.metricColor).frame(width: 8, height: 8)
                    Text(r.label).font(.system(.subheadline, design: .rounded, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
                }
                Spacer(minLength: 0)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(r.value.map(r.format) ?? "–").font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(ForgeColor.text)
                    Text(r.unit).font(.system(.footnote, design: .rounded)).foregroundStyle(ForgeColor.secondary)
                }
                Text(r.stateText).font(.system(.footnote, design: .rounded))
                    .foregroundStyle(r.banding.band == .outOfRange ? ForgeColor.effortInk : ForgeColor.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 132, alignment: .leading)
            .padding(18)
            .background(ForgeColor.card, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private extension Array {
    subscript(protoSafe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

private extension Color {
    init(protoHex v: UInt32) {
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}
#endif
