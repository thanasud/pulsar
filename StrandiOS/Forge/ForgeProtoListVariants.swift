#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

/// Design prototypes E and F (feature/nav-prototype), not for release.
/// E (`--proto-today e`): the page built in the structure of WHOOP's 2025 home screen, with Forge's own data and no
/// WHOOP mark or asset: a near-black page, three thin dials, a day outlook, today's activities and the key figures
/// as a list with an arrow against the 30-day average.
/// F (`--proto-today f`): Forge's own page with that list on the ring card, a sentence only where a figure stands out.

/// A figure against its own last 30 days.
struct ProtoTrend {
    let average: Double?
    let arrow: String?

    init(value: Double?, history: [Double]?) {
        let h = Array((history ?? []).suffix(30))
        guard let value, h.count >= 5 else { average = nil; arrow = nil; return }
        let avg = h.reduce(0, +) / Double(h.count)
        average = avg
        let rel = avg == 0 ? 0 : (value - avg) / abs(avg)
        arrow = abs(rel) < 0.02 ? nil : (rel > 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
    }
}

// MARK: - E

struct ProtoTodayWhoopLike: View {
    let input: ProtoTodayInput
    @EnvironmentObject private var repo: Repository
    @ObservedObject private var vitals = ForgeVitalsReadout.shared

    private let card = Color(white: 0.11)
    private let grey = Color(white: 0.62)
    private let sleepBlue = Color(red: 0.49, green: 0.62, blue: 0.85)
    private let strainBlue = Color(red: 0.0, green: 0.58, blue: 0.91)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                dials
                if let t = input.adviceTitle { outlook(t) }
                activities
                keyFigures
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 120)
        }
        .scrollIndicators(.hidden)
        .forgeDemoScrollAnchor()
        .background(LinearGradient(colors: [Color(red: 0.10, green: 0.14, blue: 0.19), .black],
                                   startPoint: .top, endPoint: .center).ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .task(id: repo.refreshSeq) { await vitals.resolve(repo: repo) }
    }

    private var header: some View {
        ZStack {
            HStack {
                Button(action: input.onProfile) {
                    Image(systemName: "person.crop.circle.fill").font(.system(size: 30)).foregroundStyle(grey)
                }
                .buttonStyle(.plain)
                Spacer()
                input.add
            }
            HStack(spacing: 14) {
                Image(systemName: "chevron.left").font(.system(size: 13, weight: .bold)).foregroundStyle(grey)
                Text("TODAY").font(.system(size: 15, weight: .bold)).tracking(1.2).foregroundStyle(.white)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(grey.opacity(0.4))
            }
        }
        .padding(.top, 6)
    }

    private var dials: some View {
        HStack(spacing: 0) {
            dial(String(localized: "SLEEP"), value: input.rest, text: input.rest.map { UnitFormatter.percent($0) }, tint: sleepBlue)
            dial(String(localized: "RECOVERY"), value: input.charge, text: input.charge.map { UnitFormatter.percent($0) },
                 tint: recoveryTint(input.charge))
            dial(String(localized: "STRAIN"), value: input.effort, text: input.effort.map { String(format: "%.0f", $0) }, tint: strainBlue)
        }
        .padding(.vertical, 6)
    }

    private func recoveryTint(_ c: Double?) -> Color {
        guard let c else { return grey }
        if c < 34 { return Color(red: 1.0, green: 0.0, blue: 0.15) }
        if c < 67 { return Color(red: 1.0, green: 0.87, blue: 0.0) }
        return Color(red: 0.09, green: 0.93, blue: 0.02)
    }

    private func dial(_ label: String, value: Double?, text: String?, tint: Color) -> some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.10), lineWidth: 7)
                Circle().trim(from: 0, to: CGFloat((value ?? 0) / 100))
                    .stroke(tint, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(text ?? "–").font(.system(size: 24, weight: .bold)).monospacedDigit().foregroundStyle(.white)
            }
            .frame(width: 96, height: 96)
            Text(label).font(.system(size: 12, weight: .bold)).tracking(1).foregroundStyle(grey)
        }
        .frame(maxWidth: .infinity)
    }

    private func outlook(_ title: String) -> some View {
        Button(action: input.onCoach) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("DAILY OUTLOOK").font(.system(size: 12, weight: .bold)).tracking(1).foregroundStyle(grey)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(grey)
                }
                Text(title).font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                if let r = input.adviceReason {
                    Text(r).font(.system(size: 15)).foregroundStyle(grey).multilineTextAlignment(.leading).lineLimit(3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func section(_ title: String, trailing: String? = nil) -> some View {
        HStack {
            Text(title).font(.system(size: 13, weight: .bold)).tracking(1).foregroundStyle(.white)
            Spacer()
            if let trailing { Text(trailing).font(.system(size: 12, weight: .semibold)).tracking(0.5).foregroundStyle(grey) }
        }
    }

    private var activities: some View {
        VStack(alignment: .leading, spacing: 8) {
            section(String(localized: "TODAY'S ACTIVITIES"))
            if let s = input.sleeps.last {
                activity(tag: s.minutesAsleep.map { Self.hm($0) } ?? "–", tint: sleepBlue,
                         title: String(localized: "SLEEP"), start: s.start, end: s.end)
            }
            ForEach(input.workouts.suffix(3), id: \.id) { w in
                activity(tag: w.effort.map { String(format: "%.0f", $0) } ?? "–", tint: strainBlue,
                         title: w.sport.uppercased(), start: w.start, end: w.end)
            }
            if input.sleeps.isEmpty && input.workouts.isEmpty {
                Text("Nothing yet today").font(.system(size: 15)).foregroundStyle(grey)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                    .background(card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private func activity(tag: String, tint: Color, title: String, start: Date, end: Date) -> some View {
        HStack(spacing: 14) {
            Text(tag).font(.system(size: 15, weight: .bold)).monospacedDigit().foregroundStyle(.black)
                .frame(width: 58, height: 40)
                .background(tint, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(title).font(.system(size: 15, weight: .bold)).tracking(0.6).foregroundStyle(.white).lineLimit(1)
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(start.formatted(date: .omitted, time: .shortened)).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                Text(end.formatted(date: .omitted, time: .shortened)).font(.system(size: 13)).foregroundStyle(grey)
            }
        }
        .padding(12)
        .background(card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private static func hm(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return String(format: "%d:%02d", m / 60, m % 60)
    }

    private var keyFigures: some View {
        let rows = ProtoTodayData.readings(vitals).filter { $0.value != nil }
        let steps = repo.days.last?.steps.map(Double.init)
        let stepsHistory = repo.days.suffix(31).dropLast().compactMap { $0.steps.map(Double.init) }
        return VStack(alignment: .leading, spacing: 8) {
            section(String(localized: "KEY METRICS"), trailing: String(localized: "VS. 30-DAY AVG"))
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.key) { i, r in
                    if i > 0 { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5) }
                    NavigationLink(value: TabRoute.metric(r.key)) {
                        figure(r.label.uppercased(), value: r.value.map(r.format) ?? "–", unit: r.unit,
                               trend: ProtoTrend(value: r.value, history: r.sparkline), format: r.format)
                    }
                    .buttonStyle(.plain)
                }
                if let steps {
                    Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
                    figure(String(localized: "STEPS"), value: steps.formatted(.number.precision(.fractionLength(0))), unit: "",
                           trend: ProtoTrend(value: steps, history: Array(stepsHistory)),
                           format: { $0.formatted(.number.precision(.fractionLength(0))) })
                }
            }
            .padding(.horizontal, 16)
            .background(card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func figure(_ label: String, value: String, unit: String, trend: ProtoTrend, format: (Double) -> String) -> some View {
        HStack {
            Text(label).font(.system(size: 13, weight: .bold)).tracking(0.8).foregroundStyle(grey)
            Spacer()
            if let a = trend.arrow { Image(systemName: a).font(.system(size: 9)).foregroundStyle(.white) }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.system(size: 20, weight: .bold)).monospacedDigit().foregroundStyle(.white)
                if !unit.isEmpty { Text(unit).font(.system(size: 12, weight: .semibold)).foregroundStyle(grey) }
            }
            Text(trend.average.map(format) ?? "–").font(.system(size: 15, weight: .semibold)).monospacedDigit()
                .foregroundStyle(grey).frame(width: 64, alignment: .trailing)
        }
        .padding(.vertical, 14)
        .contentShape(Rectangle())
    }
}

// MARK: - F

/// Forge's ring card with the key figures as a list: value, an arrow against the last 30 days and that average;
/// a plain sentence only under a figure that stands out.
struct ProtoCardValuesMixed: View {
    @EnvironmentObject private var repo: Repository
    @ObservedObject private var vitals = ForgeVitalsReadout.shared

    var body: some View {
        let rows = ProtoTodayData.readings(vitals).filter { $0.value != nil }
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Text("Ø 30 days").font(.system(.caption, design: .rounded, weight: .medium)).foregroundStyle(ForgeColor.secondary)
                    .frame(width: 70, alignment: .trailing)
            }
            .padding(.bottom, 2)
            ForEach(Array(rows.enumerated()), id: \.element.key) { i, r in
                if i > 0 { Rectangle().fill(ForgeColor.separator).frame(height: 0.5).padding(.leading, 18) }
                NavigationLink(value: TabRoute.metric(r.key)) { row(r) }.buttonStyle(.plain)
            }
            if let steps = repo.days.last?.steps {
                Rectangle().fill(ForgeColor.separator).frame(height: 0.5).padding(.leading, 18)
                let history = repo.days.suffix(31).dropLast().compactMap { $0.steps.map(Double.init) }
                line(label: String(localized: "Steps"), color: ForgeColor.effort, value: Double(steps).formatted(.number.precision(.fractionLength(0))),
                     unit: "", trend: ProtoTrend(value: Double(steps), history: Array(history)),
                     format: { $0.formatted(.number.precision(.fractionLength(0))) }, sentence: nil)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .task(id: vitals.key(repo: repo, now: Date())) { await vitals.resolve(repo: repo) }
    }

    private func row(_ r: BodyVitalReading) -> some View {
        line(label: r.label, color: r.metricColor, value: r.value.map(r.format) ?? "–", unit: r.unit,
             trend: ProtoTrend(value: r.value, history: r.sparkline), format: r.format,
             sentence: r.banding.band == .outOfRange ? ProtoCardValues.sentence(r) : nil)
    }

    private func line(label: String, color: Color, value: String, unit: String, trend: ProtoTrend,
                      format: (Double) -> String, sentence: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(label).font(.system(.subheadline, design: .rounded, weight: .semibold)).foregroundStyle(ForgeColor.text)
                Spacer(minLength: 6)
                if let a = trend.arrow {
                    Image(systemName: a).font(.system(size: 8)).foregroundStyle(sentence == nil ? ForgeColor.secondary : ForgeColor.effortInk)
                }
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(value).font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(ForgeColor.text)
                    if !unit.isEmpty { Text(unit).font(.system(.caption, design: .rounded)).foregroundStyle(ForgeColor.secondary) }
                }
                Text(trend.average.map(format) ?? "–").font(.system(.subheadline, design: .rounded)).monospacedDigit()
                    .foregroundStyle(ForgeColor.secondary).frame(width: 70, alignment: .trailing)
            }
            if let sentence {
                Text(sentence).font(.system(.footnote, design: .rounded)).foregroundStyle(ForgeColor.effortInk)
                    .padding(.leading, 18).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
#endif

#if os(iOS)
// MARK: - G

/// A thin round control: a hairline circle with one outline symbol.
struct ProtoFineIcon: View {
    let symbol: String
    let tint: Color
    let ring: Color
    var body: some View {
        Image(systemName: symbol).font(.system(size: 15, weight: .regular)).foregroundStyle(tint)
            .frame(width: 40, height: 40)
            .overlay(Circle().strokeBorder(ring, lineWidth: 0.75))
            .contentShape(Circle())
    }
}

/// Design prototype G (`--proto-today g`): E's order (rings, the day's advice, today's activities, the figures
/// against 30 days) in Forge's own clothes: Charge, Effort and Rest, Forge's colours with the rings' glow,
/// SF Rounded in sentence case and a dark ground with Forge's ink tone.
/// The colours a G page is dressed in: Forge's own, or OLED black with one quiet tone (sand or white).
struct ProtoPalette {
    var background: AnyView
    var card: Color
    var text: Color
    var secondary: Color
    var label: Color
    var alert: Color
    var charge: (Double?) -> Color
    var effort: Color
    var rest: Color
    var glow: Bool
    var dot: (Color) -> Color
    var scheme: ColorScheme = .dark

    static let forge = ProtoPalette(
        background: AnyView(LinearGradient(colors: [Color(red: 0.11, green: 0.12, blue: 0.19), Color(red: 0.05, green: 0.06, blue: 0.09)],
                                           startPoint: .top, endPoint: .center)),
        card: Color.white.opacity(0.07), text: ForgeColor.text, secondary: ForgeColor.secondary, label: ForgeColor.chargeInk,
        alert: ForgeColor.effortInk, charge: { $0.map { StrandPalette.recoveryColor($0) } ?? ForgeColor.charge },
        effort: ForgeColor.effort, rest: ForgeColor.rest, glow: true, dot: { $0 })

    static func oled(_ tone: Color) -> ProtoPalette {
        ProtoPalette(background: AnyView(Color.black), card: Color(white: 0.075), text: .white, secondary: Color(white: 0.56),
                     label: tone, alert: tone, charge: { _ in tone }, effort: tone, rest: tone, glow: false,
                     dot: { _ in Color(white: 0.35) })
    }

    /// Forge's colours kept, only the ground changed.
    static func ground(_ background: AnyView, card: Color, scheme: ColorScheme) -> ProtoPalette {
        var p = forge
        p.background = background
        p.card = card
        p.scheme = scheme
        return p
    }

    static let onBlack = ground(AnyView(Color.black), card: Color(white: 0.085), scheme: .dark)
    static let onNavy = ground(AnyView(LinearGradient(colors: [Color(red: 0.06, green: 0.13, blue: 0.27), Color(red: 0.03, green: 0.07, blue: 0.15)],
                                                      startPoint: .top, endPoint: .bottom)),
                               card: Color.white.opacity(0.08), scheme: .dark)
    static let onSand = ground(AnyView(LinearGradient(colors: [Color(red: 0.95, green: 0.91, blue: 0.84), Color(red: 0.91, green: 0.86, blue: 0.77)],
                                                      startPoint: .top, endPoint: .bottom)),
                               card: Color.white.opacity(0.6), scheme: .light)

    static let sand = oled(Color(red: 0.89, green: 0.83, blue: 0.71))
    static let white = oled(Color(white: 0.94))
}

struct ProtoTodayForgeList: View {
    /// The figure list's column widths, shared by its header and its rows.
    private enum Col {
        static let value: CGFloat = 80
        static let unit: CGFloat = 40
        static let usual: CGFloat = 44
    }
    let input: ProtoTodayInput
    var pal: ProtoPalette = .forge
    @EnvironmentObject private var repo: Repository
    @ObservedObject private var vitals = ForgeVitalsReadout.shared
    /// 0 is today, −1 yesterday, back to a week.
    @State private var dayOffset = 0

    private var isToday: Bool { dayOffset == 0 }
    private var dayDate: Date { Date().addingTimeInterval(Double(dayOffset) * 86_400) }
    private var dayKey: String { Repository.logicalDayKey(dayDate) }
    private var row: DailyMetric? { repo.days.first { $0.day == dayKey } }
    private var effortMax: Double { input.effortScale == .whoop ? 21 : 100 }

    private var charge: Double? { isToday ? input.charge : row?.recovery }
    private var effort: Double? { isToday ? input.effort : row?.strain.map { UnitFormatter.effortValue($0, scale: input.effortScale) } }
    private var rest: Double? { isToday ? input.rest : nil }
    private var night: ForgeTimeline.Sleep? {
        input.allSleeps.filter { Repository.logicalDayKey($0.end) == dayKey }.max { $0.end < $1.end }
    }
    /// The night the Rest ring scores: today the latest night, as the ring carries it; an earlier day that day's.
    private var sleepMinutes: Double? {
        isToday ? (input.sleeps.last?.minutesAsleep ?? row?.totalSleepMin) : (night?.minutesAsleep ?? row?.totalSleepMin)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                rings
                if isToday, let t = input.adviceTitle { day(t) }
                // The figures keep their place under the day's advice; the day's list grows below them.
                figures
                activities
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 120)
            .animation(.snappy, value: dayOffset)
        }
        .scrollIndicators(.hidden)
        .forgeDemoScrollAnchor()
        .background(pal.background.ignoresSafeArea())
        .environment(\.colorScheme, pal.scheme)
        // The tab bar and the status bar follow the page's ground.
        .preferredColorScheme(pal.scheme)
        .toolbarColorScheme(pal.scheme, for: .tabBar)
        .task(id: repo.refreshSeq) { await vitals.resolve(repo: repo) }
    }

    // MARK: Head

    private var title: String {
        switch dayOffset {
        case 0: return String(localized: "Today")
        case -1: return String(localized: "Yesterday")
        default: return dayDate.formatted(.dateTime.weekday(.wide).locale(AppLanguage.activeLocale))
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(.system(size: 30, weight: .semibold, design: .rounded)).foregroundStyle(pal.text)
                    .contentTransition(.opacity)
                HStack(spacing: 2) {
                    pageButton("chevron.left", enabled: dayOffset > -6, label: "Previous day") { dayOffset -= 1 }
                    Text(Repository.logicalDay(dayDate).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)
                        .locale(AppLanguage.activeLocale)))
                        .font(.system(.subheadline, design: .rounded, weight: .medium)).foregroundStyle(pal.secondary)
                    pageButton("chevron.right", enabled: dayOffset < 0, label: "Next day") { dayOffset += 1 }
                }
                .padding(.leading, -10)
            }
            Spacer()
            Button(action: input.onAdd) { ProtoFineIcon(symbol: "plus", tint: pal.label, ring: pal.text.opacity(0.14)) }
                .buttonStyle(.plain).accessibilityLabel(Text("Add entry"))
            Button(action: input.onProfile) { ProtoFineIcon(symbol: "gearshape", tint: pal.text, ring: pal.text.opacity(0.14)) }
                .buttonStyle(.plain).accessibilityLabel(Text("Profile and settings"))
        }
        .padding(.top, 6)
    }

    private func pageButton(_ symbol: String, enabled: Bool, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(pal.secondary.opacity(enabled ? 1 : 0.3))
                .frame(width: 32, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(Text(label))
    }

    // MARK: Rings

    private var rings: some View {
        let target = input.effortTarget.map { UnitFormatter.effortValue($0.lowerBound, scale: input.effortScale)...UnitFormatter.effortValue($0.upperBound, scale: input.effortScale) }
        let digits: (Double) -> String = { input.effortScale == .whoop ? String(format: "%.1f", $0) : String(format: "%.0f", $0) }
        return HStack(alignment: .top, spacing: 0) {
            ring(DomainTheme.charge.productName, fraction: charge.map { $0 / 100 }, text: charge.map { "\(Int($0.rounded()))" },
                 word: charge.map { Self.sentenceCase(ChargeBand.of(score: $0).word) }, tint: pal.charge(charge), band: nil,
                 route: isToday ? ForgeRoute.charge : nil)
            ring(DomainTheme.effort.productName, fraction: effort.map { $0 / effortMax }, text: effort.map(digits),
                 word: isToday ? target.map { String(localized: "Target \(digits($0.lowerBound))–\(digits($0.upperBound))") } : nil,
                 tint: pal.effort, band: isToday ? target.map { ($0.lowerBound / effortMax)...($0.upperBound / effortMax) } : nil,
                 route: isToday ? ForgeRoute.effort(stored: input.effortStored, charge: input.charge) : nil)
            ring(DomainTheme.rest.productName, fraction: rest.map { $0 / 100 }, text: rest.map { "\(Int($0.rounded()))" },
                 word: sleepMinutes.map(Self.hm), tint: pal.rest, band: nil,
                 route: isToday ? ForgeRoute.rest(input.rest) : nil)
        }
    }

    @ViewBuilder
    private func ring(_ label: String, fraction: Double?, text: String?, word: String?, tint: Color,
                      band: ClosedRange<Double>?, route: ForgeRoute?) -> some View {
        let face = VStack(spacing: 4) {
            ZStack {
                Circle().stroke(tint.opacity(0.14), lineWidth: 4)
                // Today's Effort target, faint, so an empty ring still says how far the day should go.
                if let band {
                    Circle().trim(from: CGFloat(band.lowerBound), to: CGFloat(min(band.upperBound, 1)))
                        .stroke(tint.opacity(0.4), style: StrokeStyle(lineWidth: 4, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                }
                Circle().trim(from: 0, to: CGFloat(min(fraction ?? 0, 1)))
                    .stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: tint.opacity(pal.glow ? 0.8 : 0), radius: 6)
                Text(text ?? "–").font(.system(size: 30, weight: .light, design: .rounded)).monospacedDigit()
                    .foregroundStyle(pal.text).contentTransition(.numericText())
            }
            .frame(width: 86, height: 86)
            .padding(.bottom, 8)
            HStack(spacing: 3) {
                Text(label).font(.system(.footnote, design: .rounded, weight: .medium)).foregroundStyle(pal.text)
                if route != nil { Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(pal.secondary) }
            }
            Text(verbatim: word ?? " ").font(.system(.caption, design: .rounded)).foregroundStyle(pal.secondary)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        if let route {
            NavigationLink(value: route) { face }.buttonStyle(.plain)
        } else {
            face
        }
    }

    // MARK: Sections

    private func sectionTitle(_ text: String) -> some View {
        Text(verbatim: text).font(.system(.subheadline, design: .rounded, weight: .semibold)).foregroundStyle(pal.secondary)
            .padding(.leading, 4)
    }

    /// A picture from Forge's own set for the kind of day the advice describes.
    private var dayPicture: String {
        guard let c = input.charge else { return "goalPhoto_daily" }
        if c < 34 { return "studioPhoto_mobility" }
        if c < 67 { return "goalPhoto_run" }
        return "goalPhoto_strength"
    }

    private func day(_ advice: String) -> some View {
        Button(action: input.onCoach) {
            VStack(alignment: .leading, spacing: 0) {
                Image(dayPicture).resizable().aspectRatio(contentMode: .fill)
                    .frame(height: 128).frame(maxWidth: .infinity).clipped()
                    .overlay(alignment: .bottom) {
                        LinearGradient(colors: [.clear, .black.opacity(0.35)], startPoint: .center, endPoint: .bottom)
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your day").font(.system(.caption, design: .rounded, weight: .semibold)).foregroundStyle(pal.label)
                    Text(advice).font(.system(size: 17, weight: .semibold, design: .rounded)).foregroundStyle(pal.text)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    if let r = input.adviceReason {
                        Text(r).font(.system(.footnote, design: .rounded)).foregroundStyle(pal.secondary)
                            .multilineTextAlignment(.leading).lineLimit(3)
                    }
                }
                .padding(16)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(pal.card)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(pal.text.opacity(0.08), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    /// One line of the day: a night, a nap, a workout, a meal, the day's drinks, food or journal, a weigh-in.
    private struct DayItem: Identifiable {
        let id: String
        let date: Date
        let symbol: String
        let tint: Color
        let title: String
        let times: String?
        let tag: String
        var picture: FoodMealPicture.Source? = nil
        var sport: String? = nil
    }

    private var dayItems: [DayItem] {
        let onDay: (Date) -> Bool = { Repository.logicalDayKey($0) == dayKey }
        let time: (Date) -> String = { $0.formatted(date: .omitted, time: .shortened) }
        var items: [DayItem] = []
        if let n = night {
            items.append(DayItem(id: "night", date: n.start, symbol: "moon.stars", tint: pal.rest, title: String(localized: "Night"),
                                 times: Self.span(n.start, n.end), tag: n.minutesAsleep.map(Self.hm) ?? "–"))
        } else if let m = row?.totalSleepMin {
            items.append(DayItem(id: "night", date: .distantPast, symbol: "moon.stars", tint: pal.rest, title: String(localized: "Night"),
                                 times: nil, tag: Self.hm(m)))
        }
        guard let d = input.dayInput else { return items }
        for n in d.naps where onDay(n.end) {
            items.append(DayItem(id: "nap-\(n.start.timeIntervalSince1970)", date: n.start, symbol: "moon.zzz", tint: pal.rest,
                                 title: String(localized: "Nap"), times: Self.span(n.start, n.end), tag: Self.hm(n.minutesAsleep)))
        }
        for w in d.workouts where onDay(w.end) {
            let effort = w.effort.map { UnitFormatter.effortValue($0, scale: input.effortScale) }
            items.append(DayItem(id: "workout-\(w.id)", date: w.start, symbol: "figure.run",
                                 tint: AppleInspiredColors.role(forSport: w.sport).color, title: w.sport,
                                 times: Self.span(w.start, w.end),
                                 tag: effort.map { input.effortScale == .whoop ? String(format: "%.1f", $0) : String(format: "%.0f", $0) } ?? "–",
                                 sport: w.sport))
        }
        for m in d.meals where onDay(m.date) {
            let picture: FoodMealPicture.Source? = m.picture.flatMap { raw in
                if raw.hasPrefix("photo:") { return .photo(String(raw.dropFirst("photo:".count))) }
                return FoodGroupMotif(rawValue: String(raw.dropFirst("motif:".count))).map { .motif($0) }
            }
            items.append(DayItem(id: "meal-\(m.id)", date: m.date, symbol: "fork.knife", tint: ForgeColor.nutritionInk, title: m.title,
                                 times: time(m.date), tag: "\(Int(m.kcal.rounded())) kcal", picture: picture))
        }
        for l in d.dayLogs where onDay(l.date) {
            switch l.kind {
            case .drink:
                items.append(DayItem(id: "drink", date: l.date, symbol: "drop", tint: StrandPalette.metricCyan,
                                     title: String(localized: "Drink"), times: l.timed ? time(l.date) : nil,
                                     tag: UnitFormatter.localizedMark(String(format: "%.1f", HydrationGoal.litres(fromML: l.value))) + " L"))
            case .food:
                items.append(DayItem(id: "food", date: l.date, symbol: "fork.knife", tint: ForgeColor.nutritionInk,
                                     title: String(localized: "Food"), times: l.timed ? time(l.date) : nil, tag: "\(Int(l.value.rounded())) kcal"))
            case .journal:
                items.append(DayItem(id: "journal", date: l.date, symbol: "book.closed", tint: pal.label,
                                     title: String(localized: "Journal"), times: nil,
                                     tag: "\(Int(l.value)) " + String(localized: "entries")))
            }
        }
        for w in d.weights where onDay(w.date) {
            items.append(DayItem(id: "weight-\(w.date.timeIntervalSince1970)", date: w.date, symbol: "scalemass", tint: pal.rest,
                                 title: String(localized: "Weight"), times: w.timed ? time(w.date) : nil,
                                 tag: UnitFormatter.massFromKilograms(w.kg, system: input.unitSystem)))
        }
        // The day's totals without a time of their own (drinks, journal) close the list instead of opening it.
        return items.sorted { ($0.times == nil && $0.id != "night" ? .distantFuture : $0.date) < ($1.times == nil && $1.id != "night" ? .distantFuture : $1.date) }
    }

    private var activities: some View {
        let items = dayItems
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle(isToday ? String(localized: "So far today") : String(localized: "That day"))
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    if i > 0 { Rectangle().fill(pal.text.opacity(0.08)).frame(height: 0.5).padding(.leading, 48) }
                    activity(item)
                }
                if items.isEmpty {
                    Text(isToday ? "Nothing yet today" : "Nothing recorded").font(.system(.subheadline, design: .rounded))
                        .foregroundStyle(pal.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14)
                }
            }
            .padding(.horizontal, 14)
            .background(pal.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(pal.text.opacity(0.08), lineWidth: 0.5))
        }
    }

    private func activity(_ item: DayItem) -> some View {
        HStack(spacing: 12) {
            Group {
                if let picture = item.picture {
                    FoodMealPicture(source: picture, height: 34).frame(width: 34).clipShape(Circle())
                } else if let sport = item.sport {
                    WorkoutTypeIcon(workoutType: sport, size: 14, weight: .regular, color: item.tint)
                        .frame(width: 34, height: 34).background(item.tint.opacity(0.14), in: Circle())
                } else {
                    Image(systemName: item.symbol).font(.system(size: 14, weight: .regular)).foregroundStyle(item.tint)
                        .frame(width: 34, height: 34).background(item.tint.opacity(0.14), in: Circle())
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: item.title).font(.system(.subheadline, design: .rounded, weight: .medium)).foregroundStyle(pal.text).lineLimit(1)
                if let times = item.times { Text(verbatim: times).font(.system(.caption, design: .rounded)).foregroundStyle(pal.secondary) }
            }
            Spacer()
            Text(verbatim: item.tag).font(.system(size: 16, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(item.tint)
        }
        .padding(.vertical, 10)
    }

    /// The band word is stored in capitals for the old tracked labels; this page writes it in sentence case.
    private static func sentenceCase(_ word: String) -> String {
        let lower = word.lowercased(with: AppLanguage.activeLocale)
        return lower.prefix(1).uppercased(with: AppLanguage.activeLocale) + lower.dropFirst()
    }

    private static func span(_ a: Date, _ b: Date) -> String {
        "\(a.formatted(date: .omitted, time: .shortened)) – \(b.formatted(date: .omitted, time: .shortened))"
    }

    private static func hm(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return "\(m / 60) h \(String(format: "%02d", m % 60))"
    }

    // MARK: Figures

    private struct Figure: Identifiable {
        let id: String
        var symbol: String { ProtoTodayForgeList.symbol(for: id) }
        let label: String
        let color: Color
        let value: Double?
        let unit: String
        let format: (Double) -> String
        let history: [Double]
        let sentence: String?
        let route: TabRoute?
    }

    /// Today: the vitals as the Health tab reads them. An earlier day: the same figures from that day's stored row,
    /// against the 30 days before it.
    private var figureRows: [Figure] {
        let readings = ProtoTodayData.readings(vitals)
        let count: (Double) -> String = { $0.formatted(.number.precision(.fractionLength(0))) }
        var rows: [Figure]
        if isToday {
            rows = readings.filter { $0.value != nil }.map { r in
                Figure(id: r.key, label: r.label, color: r.metricColor, value: r.value, unit: r.unit, format: r.format,
                       history: r.sparkline ?? [], sentence: r.banding.band == .outOfRange ? ProtoCardValues.sentence(r) : nil,
                       route: .metric(r.key))
            }
        } else {
            let before = repo.days.filter { $0.day < dayKey }.suffix(30)
            let fields: [(String, (DailyMetric) -> Double?)] = [
                ("hrv", { $0.avgHrv }), ("rhr", { $0.restingHr.map(Double.init) }),
                ("spo2", { $0.spo2Pct }), ("resp", { $0.respRateBpm }),
            ]
            rows = fields.compactMap { key, read in
                guard let r = readings.first(where: { $0.key == key }), let v = row.flatMap(read) else { return nil }
                return Figure(id: key, label: r.label, color: r.metricColor, value: v, unit: r.unit, format: r.format,
                              history: before.compactMap(read), sentence: nil, route: nil)
            }
        }
        if let steps = row?.steps {
            let before = repo.days.filter { $0.day < dayKey }.suffix(30).compactMap { $0.steps.map(Double.init) }
            rows.append(Figure(id: "steps", label: String(localized: "Steps"), color: pal.effort, value: Double(steps), unit: "",
                               format: count, history: Array(before), sentence: nil, route: nil))
        }
        return rows
    }

    /// One outline symbol per figure, in its own colour: the list reads by picture before by word.
    static func symbol(for key: String) -> String {
        switch key {
        case "hrv": return "waveform.path.ecg"
        case "rhr": return "heart"
        case "spo2": return "drop"
        case "resp": return "lungs"
        case "skin": return "thermometer.medium"
        case "steps": return "figure.walk"
        default: return "circle"
        }
    }

    private var figures: some View {
        let rows = figureRows
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle(String(localized: "Your values"))
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Spacer()
                    Text(verbatim: isToday ? String(localized: "Today") : String(localized: "That day"))
                        .frame(width: Col.value, alignment: .trailing)
                    Color.clear.frame(width: Col.unit, height: 1)
                    Text(verbatim: "Ø").frame(width: Col.usual, alignment: .trailing)
                }
                .font(.system(.caption, design: .rounded, weight: .medium))
                .foregroundStyle(pal.secondary)
                .padding(.top, 12)
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, f in
                    if i > 0 { Rectangle().fill(pal.text.opacity(0.08)).frame(height: 0.5).padding(.leading, 46) }
                    if let route = f.route {
                        NavigationLink(value: route) { figure(f) }.buttonStyle(.plain)
                    } else {
                        figure(f)
                    }
                }
            }
            .padding(.horizontal, 14)
            .background(pal.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(pal.text.opacity(0.08), lineWidth: 0.5))
        }
    }

    private func figure(_ f: Figure) -> some View {
        let trend = ProtoTrend(value: f.value, history: f.history)
        return VStack(alignment: .leading, spacing: 4) {
            // Fixed columns, so every figure, unit and usual value stands on one line down the list whatever the
            // unit's width; the arrow sits against its own figure inside the figure's column.
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: f.symbol).font(.system(size: 14, weight: .regular)).foregroundStyle(pal.dot(f.color))
                        .frame(width: 34, height: 34).background(pal.dot(f.color).opacity(0.14), in: Circle())
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                        .accessibilityHidden(true)
                    Text(verbatim: f.label).font(.system(.subheadline, design: .rounded, weight: .medium)).foregroundStyle(pal.text).lineLimit(1)
                }
                Spacer(minLength: 6)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if let a = trend.arrow {
                        Image(systemName: a).font(.system(size: 8)).foregroundStyle(f.sentence == nil ? pal.secondary : pal.alert)
                    }
                    Text(verbatim: f.value.map(f.format) ?? "–").font(.system(size: 19, weight: .medium, design: .rounded))
                        .monospacedDigit().foregroundStyle(pal.text)
                }
                .frame(width: Col.value, alignment: .trailing)
                Text(verbatim: f.unit).font(.system(.caption, design: .rounded)).foregroundStyle(pal.secondary)
                    .padding(.leading, 4).frame(width: Col.unit, alignment: .leading)
                Text(verbatim: trend.average.map(f.format) ?? "–").font(.system(.subheadline, design: .rounded)).monospacedDigit()
                    .foregroundStyle(pal.secondary).frame(width: Col.usual, alignment: .trailing)
            }
            if let sentence = f.sentence {
                Text(verbatim: sentence).font(.system(.caption, design: .rounded)).foregroundStyle(pal.alert)
                    .padding(.leading, 46).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
#endif
