#if os(iOS)
import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

// Charge, Effort and Rest on any day (2026-12-22). Today keeps the pages it had; a past day shows what was known then,
// from the core (`ScoreDayRead`), without the parts that only make sense live. `ForgeScoreDayHost` swaps the two in
// place, so the arrows never pile pages on the stack. Android: `ForgeScoreDay.kt`.

/// What the day bar under a score page's title shows and does; the host puts it into the environment.
struct ForgeScoreDayControl {
    var title: String
    /// The day on screen, today included.
    var day: String
    var navigation: ScoreDayNavigation?
    /// Opens a day; today and later is today's page.
    var open: (String) -> Void
}

private struct ForgeScoreDayControlKey: EnvironmentKey {
    static let defaultValue: ForgeScoreDayControl? = nil
}

extension EnvironmentValues {
    var forgeScoreDay: ForgeScoreDayControl? {
        get { self[ForgeScoreDayControlKey.self] }
        set { self[ForgeScoreDayControlKey.self] = newValue }
    }
}

/// A score page that can be turned to another day. `today` is the page of the running day.
struct ForgeScoreDayHost<Today: View>: View {
    let kind: ScoreDay.Kind
    @ViewBuilder var today: () -> Today

    @EnvironmentObject private var repo: Repository
    /// The past day on screen; nil is today.
    @State private var day: String?
    @State private var navigation: ScoreDayNavigation?

    init(kind: ScoreDay.Kind, day: String? = nil, @ViewBuilder today: @escaping () -> Today) {
        self.kind = kind
        self.today = today
        _day = State(initialValue: day.flatMap { $0 < Repository.logicalDayKey(Date()) ? $0 : nil })
    }

    private var control: ForgeScoreDayControl {
        let shown = day ?? Repository.logicalDayKey(Date())
        return ForgeScoreDayControl(title: day.map(ForgeScoreDayBar.title) ?? String(localized: "Today"), day: shown,
                                    navigation: navigation) { picked in
            day = picked < Repository.logicalDayKey(Date()) ? picked : nil
        }
    }

    var body: some View {
        ZStack {
            if let day {
                ForgeScoreDayPage(kind: kind, day: day).id(day)
            } else {
                today()
            }
        }
        .environment(\.forgeScoreDay, control)
        .task(id: "\(day ?? "")|\(repo.refreshSeq)") {
            let read = await repo.scoreDayNavigation(kind, day: day)
            if !Task.isCancelled { navigation = read }
        }
        .sensoryFeedback(.selection, trigger: day)
    }
}

/// Today's page for a stack that was opened on a past day: the figures Today's rings show, read the way Today reads
/// them (`TodaySnapshot`, `LiveEffort`), since no ring was tapped to hand them over.
struct ForgeScoreToday: View {
    let kind: ScoreDay.Kind
    var onAsk: (String) -> Void = { _ in }

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @State private var rings: TodaySnapshot?
    @State private var liveEffort: Double?

    private var ownCharge: Double? {
        if case .scored(let pct)? = rings?.charge { return pct }
        return nil
    }

    var body: some View {
        ZStack {
            switch kind {
            case .charge: ForgeChargeDetailView(onAsk: onAsk)
            case .effort:
                ForgeEffortDetailView(effortStored: rings?.effort(live: liveEffort), charge: ownCharge, onAsk: onAsk)
            case .rest:
                ForgeRestDetailView(rest: rings?.rest, carriedCaption: rings.flatMap { r in
                    r.restCarriedDay.map { CarriedRecovery.caption(priorDayKey: $0, todayKey: r.anchorDay) }
                }, onAsk: onAsk)
            }
        }
        .task(id: repo.refreshSeq) {
            guard kind != .charge else { return }
            rings = await TodaySnapshot.read(repo: repo, now: Date())
            if kind == .effort { liveEffort = await LiveEffort.today(repo: repo, profile: profile) }
        }
    }
}

/// The arrows and the date under a score page's title. The date opens a calendar; there is no way past today.
struct ForgeScoreDayBar: View {
    let control: ForgeScoreDayControl
    @State private var picking = false

    static func title(_ day: String) -> String {
        guard let date = StoreReader.localDay(fromKey: day) else { return day }
        let style = Date.FormatStyle.dateTime.weekday(.wide).day().month(.abbreviated).locale(AppLanguage.activeLocale)
        return date.formatted(Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year) ? style : style.year())
    }

    var body: some View {
        HStack(spacing: 4) {
            arrow("chevron.left", label: ScoreDayText.previous, to: control.navigation?.previousDay)
            Button { picking = true } label: {
                HStack(spacing: 6) {
                    Text(verbatim: control.title).font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Image(systemName: "calendar").font(.system(.footnote, weight: .semibold)).foregroundStyle(ForgeColor.accent)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 14).frame(minHeight: 36)
                .background(Capsule().fill(ForgeColor.card))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: ScoreDayText.pick))
            .accessibilityValue(Text(verbatim: control.title))
            arrow("chevron.right", label: ScoreDayText.next, to: control.navigation?.nextDay)
        }
        .sheet(isPresented: $picking) {
            ForgeDayPickerSheet(day: control.day, firstDay: control.navigation?.firstDay, onPick: control.open)
        }
    }

    private func arrow(_ symbol: String, label: String, to day: String?) -> some View {
        Button { if let day { control.open(day) } } label: {
            Image(systemName: symbol).font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(day == nil ? ForgeColor.tertiary : ForgeColor.text)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(day == nil)
        .accessibilityLabel(Text(verbatim: label))
    }
}

/// A calendar from the first stored day to today.
struct ForgeDayPickerSheet: View {
    let day: String
    let firstDay: String?
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date

    init(day: String, firstDay: String?, onPick: @escaping (String) -> Void) {
        self.day = day
        self.firstDay = firstDay
        self.onPick = onPick
        _date = State(initialValue: StoreReader.localDay(fromKey: day) ?? Date())
    }

    var body: some View {
        let today = Repository.logicalDay(Date())
        let first = min(firstDay.flatMap(StoreReader.localDay(fromKey:)) ?? date, date, today)
        NavigationStack {
            DatePicker(selection: $date, in: first...max(today, date), displayedComponents: .date) {
                Text(verbatim: ScoreDayText.pick)
            }
            .datePickerStyle(.graphical)
            .tint(ForgeColor.accent)
            .padding(.horizontal, 16)
            .navigationTitle(Text(verbatim: ScoreDayText.pick))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onPick(Repository.localDayKey(date))
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: The ways in

/// Wraps a figure of a past day as the way to its page; `kind` nil leaves it a figure.
struct ForgeScoreDayLink<Label: View>: View {
    let kind: ScoreDay.Kind?
    let day: String
    @ViewBuilder var label: () -> Label

    var body: some View {
        if let kind {
            NavigationLink(value: ForgeRoute.scoreDay(kind, day: day)) {
                HStack(alignment: .top, spacing: 4) {
                    VStack(alignment: .leading, spacing: 2) { label() }
                    Image(systemName: "chevron.right").font(.system(.caption2, weight: .bold))
                        .foregroundStyle(ForgeColor.tertiary).padding(.top, 7).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
        } else {
            VStack(alignment: .leading, spacing: 2) { label() }.accessibilityElement(children: .combine)
        }
    }
}

/// The day tapped in the Charge calendar: its date and Charge, one tap from the page. A row between the two, because
/// a cell is much smaller than a finger.
struct ForgeCalendarDayRow: View {
    let day: String
    let charge: Double?

    var body: some View {
        NavigationLink(value: ForgeRoute.scoreDay(.charge, day: day)) {
            HStack(spacing: 8) {
                Text(verbatim: ForgeScoreDayBar.title(day)).font(.system(.subheadline, weight: .semibold))
                Spacer(minLength: 8)
                Text(verbatim: charge.map { "\(Int($0.rounded())) %" } ?? "–").font(ForgeFont.figure(17))
                Image(systemName: "chevron.right").font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(ForgeColor.tertiary).accessibilityHidden(true)
            }
            .foregroundStyle(ForgeColor.text)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ForgeScoreDayHint: View {
    var body: some View {
        Text(verbatim: ScoreDayText.tapHint).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    /// Makes each day's column of a week chart (days as x 0 to 6) the way to that day's page. The columns come from the
    /// chart's own scale, which narrows when a day at the edge has no mark. A day still ahead opens nothing.
    func forgeOpensScoreDay(_ kind: ScoreDay.Kind, days: [String]) -> some View {
        chartOverlay { proxy in
            GeometryReader { geo in
                if let plot = proxy.plotFrame, let first = proxy.position(forX: 0), let second = proxy.position(forX: 1) {
                    let today = Repository.logicalDayKey(Date())
                    ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                        if day <= today, let x = proxy.position(forX: index) {
                            NavigationLink(value: ForgeRoute.scoreDay(kind, day: day)) {
                                Color.clear.contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(verbatim: ForgeScoreDayBar.title(day)))
                            .frame(width: max(abs(second - first), 1), height: geo.size.height)
                            .position(x: geo[plot].minX + x, y: geo.size.height / 2)
                        }
                    }
                }
            }
        }
    }
}

/// A past day's score as its ring, on the score's own page and, smaller, on the day's page.
struct ForgeDayRing: View {
    let kind: ScoreDay.Kind
    let score: Double?
    let scale: EffortScale
    let frame: OrganicScoreFrame
    let diameter: CGFloat

    static func name(_ kind: ScoreDay.Kind) -> String {
        switch kind {
        case .charge: return DomainTheme.charge.productName
        case .effort: return DomainTheme.effort.productName
        case .rest: return DomainTheme.rest.productName
        }
    }

    var body: some View {
        switch kind {
        case .charge:
            ScoreRing(model: OrganicScoreVisualModel.resolve(metric: .charge, value: score, scaleMaximum: 100),
                      tint: ForgeScoreTint.living(.charge, score: score),
                      score: score, decimals: 0, frame: frame, diameter: diameter, hitDiameter: diameter, namesBand: false)
        case .effort:
            let shown = score.map { UnitFormatter.effortValue($0, scale: scale) }
            ScoreRing(model: OrganicScoreVisualModel.resolve(metric: .effort, value: shown,
                                                             scaleMaximum: scale == .whoop ? 21 : 100),
                      tint: StrandPalette.organicEffort, score: shown, decimals: scale == .whoop ? 1 : 0,
                      frame: frame, diameter: diameter, hitDiameter: diameter)
        case .rest:
            ScoreRing(model: OrganicScoreVisualModel.resolve(metric: .rest, value: score, scaleMaximum: 100),
                      tint: StrandPalette.organicRest, score: score, decimals: 0, frame: frame,
                      diameter: diameter, hitDiameter: diameter)
        }
    }
}

/// A past day's Charge, Effort or Rest.
private struct ForgeScoreDayPage: View {
    let kind: ScoreDay.Kind
    let day: String

    @EnvironmentObject private var repo: Repository
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    @AppStorage(ScoreRingStyle.storageKey) private var ringStyleRaw = ScoreRingStyle.defaultStyle.rawValue
    @State private var page: ScoreDay?
    @State private var workouts: [WorkoutRow]?
    @State private var scrolledPast = false

    private var scale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }
    private var name: String { ForgeDayRing.name(kind) }
    private var tab: ForgeTab { kind == .charge ? .today : kind == .effort ? .training : .sleep }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForgeDetailHeader(overline: nil, title: name, scrolledPast: $scrolledPast)
                hero.frame(maxWidth: .infinity)
                if let page {
                    if page.score != nil || (kind == .effort && workouts?.isEmpty == false) { why(page) }
                    chart(page)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        LoadingBar(width: 240, height: 12)
                        LoadingBar(width: 180, height: 12)
                    }
                    .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .background(ForgeBackground(tab: tab))
        .forgeDetailBar(title: name, showsTitle: scrolledPast)
        .task(id: repo.refreshSeq) {
            if kind == .effort { workouts = await repo.workouts(on: day) }
            let read = await repo.scoreDay(kind, day: day)
            if !Task.isCancelled { page = read }
        }
    }

    // MARK: The score

    private var hero: some View {
        let score = page?.score
        return VStack(spacing: 10) {
            OrganicScoreHeroClock(dataReady: page != nil) { frame in
                ForgeDayRing(kind: kind, score: score, scale: scale, frame: frame, diameter: 170)
                    .frame(width: 170, height: 170)
            }
            switch kind {
            case .charge:
                ForgeScoreCaption(name: name,
                                  tint: ForgeScoreTint.shown(.charge, score: score, style: ScoreRingStyle.resolve(ringStyleRaw)),
                                  detail: score.map { ChargeBand.of(score: $0).word.lowercased(with: AppLanguage.activeLocale) })
            case .effort:
                ForgeScoreCaption(name: name, tint: ForgeColor.effortInk, detail: page?.target.map {
                    let t = ForgeToday.targetText($0, scale: scale)
                    return String(localized: "target \(t.low) to \(t.high)")
                })
            case .rest:
                ForgeScoreCaption(name: name, tint: ForgeColor.restInk,
                                  detail: score.map { ForgeToday.restWord($0).lowercased(with: AppLanguage.activeLocale) })
            }
            if let line = page.flatMap(sentence) {
                Text(verbatim: line).font(.system(.body)).foregroundStyle(ForgeColor.text)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .legibleOnPhoto()
            }
        }
    }

    /// Why there is no figure, else the page's one sentence.
    private func sentence(_ page: ScoreDay) -> String? {
        if let missing = page.missing { return ScoreDayText.missing(missing, kind: kind) }
        switch kind {
        case .charge: return nil
        case .effort:
            guard let score = page.score, let target = page.target else { return nil }
            let t = ForgeToday.targetText(target, scale: scale)
            return ScoreDayText.effort(stored: score, target: target, value: ForgeToday.effortText(score, scale: scale),
                                       low: t.low, high: t.high)
        case .rest:
            guard let night = page.night else { return nil }
            func clock(_ ts: Int) -> String {
                Date(timeIntervalSince1970: TimeInterval(ts)).formatted(.dateTime.hour().minute().locale(AppLanguage.activeLocale))
            }
            return String(localized: "\(ForgeTodayView.hoursMinutes(night.asleepMin)) h asleep, \(clock(night.onsetTs)) to \(clock(night.wakeTs))")
        }
    }

    // MARK: Why

    private func heading(_ page: ScoreDay) -> some View {
        let figure: String? = page.score.map {
            kind == .effort ? ForgeToday.effortText($0, scale: scale) : "\(Int($0.rounded())) %"
        }
        return Text(verbatim: figure.map { String(localized: "Why \($0)?") } ?? ScoreDayText.whatAddedToIt)
            .font(ForgeFont.section).foregroundStyle(ForgeColor.text).legibleOnPhoto()
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func why(_ page: ScoreDay) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                heading(page)
                Spacer()
                if let confidence = page.confidence {
                    ForgeBadge(text: ForgeChargeDetailView.confidenceWord(confidence), tone: .neutral)
                }
            }
            .padding(.horizontal, 4)
            switch kind {
            case .charge: drivers(page)
            case .effort: sessions
            case .rest: factors(page)
            }
        }
    }

    @ViewBuilder private func drivers(_ page: ScoreDay) -> some View {
        if let row = page.row, !page.drivers.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(page.drivers.enumerated()), id: \.offset) { index, driver in
                    if index > 0 { hairline }
                    // Placed among the thirty nights before that day, as today's page places last night.
                    let range = ForgeChargeDetailView.usualRange(driver.label, row: row, days: page.before)
                    ForgeWhyRow(label: driver.label, value: ForgeToday.driverValue(driver.valueText), delta: driver.deltaPoints,
                                usual: range?.text ?? (driver.baselineText.isEmpty ? nil : ForgeToday.driverUsual(driver.baselineText)),
                                track: range.map { ($0.position, nil) }, band: range?.band)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(ChargeBreakdownFormat.driverAccessibilityLabel(driver)))
                }
            }
            .forgeCard(radius: ForgeRadius.card, padding: 16)
            note(ScoreDayText.comparedThen)
        } else {
            note(ScoreDayText.noDrivers)
        }
    }

    @ViewBuilder private var sessions: some View {
        if let workouts, !workouts.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(workouts.enumerated()), id: \.offset) { index, row in
                    if index > 0 { hairline }
                    NavigationLink(value: ForgeRoute.workout(startTs: row.startTs, sport: row.sport)) {
                        ForgeDayWorkoutRow(row: row, scale: scale)
                    }
                    .buttonStyle(.plain)
                }
            }
            .forgeCard(radius: ForgeRadius.card, padding: 16)
        } else if workouts != nil {
            note(ScoreDayText.noWorkout)
        }
    }

    @ViewBuilder private func factors(_ page: ScoreDay) -> some View {
        if !page.factors.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(page.factors.enumerated()), id: \.offset) { index, factor in
                    if index > 0 { hairline }
                    ForgeWhyRow(label: ScoreDayText.factor(factor.kind), value: "\(Int(factor.value.rounded())) %",
                                delta: factor.direction,
                                usual: factor.usual.map { String(localized: "usually \(Int($0.rounded())) %") },
                                track: (factor.value, factor.usual))
                }
            }
            .forgeCard(radius: ForgeRadius.card, padding: 16)
            note(ScoreDayText.comparedThen)
        }
    }

    private var hairline: some View { Rectangle().fill(ForgeColor.separator).frame(height: 0.5) }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }

    // MARK: The days before

    private func chart(_ page: ScoreDay) -> some View {
        func shown(_ v: Double) -> Double { kind == .effort ? UnitFormatter.effortValue(v, scale: scale) : v }
        let history: TabRoute
        switch kind {
        case .charge: history = .metric(HeroRingMetric.charge)
        case .effort: history = .effort(DashboardEffortReadout(day: day, value: page.score))
        case .rest: history = .metric(HeroRingMetric.rest)
        }
        return ForgeDailyChart(title: ScoreDayText.chartTitle, points: page.chart.map { ($0.day, shown($0.value)) },
                               maxValue: kind == .effort && scale == .whoop ? 21 : 100,
                               tint: kind == .charge ? ForgeColor.charge : kind == .effort ? ForgeColor.effort : ForgeColor.rest,
                               bars: kind == .effort, history: history,
                               bands: kind == .effort
                                   ? page.chart.map { p in p.target.map { shown($0.lowerBound)...shown($0.upperBound) } } : [],
                               caption: kind == .effort
                                   ? String(localized: "The shaded band is the target your Charge allowed on each day.") : nil)
    }
}

/// One session on an Effort page: sport, start time and length, and the session's own Effort. Effort is not a sum of
/// its sessions, so the rows list what happened without splitting the day's figure into shares.
struct ForgeDayWorkoutRow: View {
    let row: WorkoutRow
    let scale: EffortScale
    @EnvironmentObject private var repo: Repository

    var body: some View {
        let start = Date(timeIntervalSince1970: TimeInterval(row.startTs))
        let minutes = Int((row.durationS ?? Double(row.endTs - row.startTs)) / 60)
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Repository.sessionName(row, titles: repo.sessionTitles))
                    .font(.system(.callout)).foregroundStyle(ForgeColor.text)
                Text("\(start.formatted(.dateTime.hour().minute().locale(AppLanguage.activeLocale))) · \(minutes) min")
                    .font(.system(.footnote)).foregroundStyle(ForgeColor.secondary)
            }
            Spacer(minLength: 8)
            if let strain = row.strain {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(ForgeToday.effortText(strain, scale: scale))
                        .font(ForgeFont.figure(19)).foregroundStyle(ForgeColor.text)
                    Text(DomainTheme.effort.productName).font(.system(.caption)).foregroundStyle(ForgeColor.secondary)
                }
            }
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
#endif
