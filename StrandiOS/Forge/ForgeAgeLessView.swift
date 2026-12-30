#if os(iOS)
import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics

/// The redesign's AgeLess page (2026-11). One question, "am I ageing faster or slower than the calendar,
/// and what moves it?", answered by one age line: actual age, AgeLess age and where the last 30 days lead
/// in six months. Below it, where the years come from (sleep, activity and fitness as bars either side of
/// zero, each opening its measures), the strongest next steps, and the age over time, which also picks
/// the week the page shows.
///
/// Every number is the shipped engine's (`HealthspanSnapshot`, `HealthspanEngine`); the narrative, levers
/// and measure rows are the shipped views. The shipped `HealthspanDetailView` stays as it was, so this
/// page can be switched back by routing `ForgeRoute.ageless` to `AgeLessScreen` again.
struct ForgeAgeLessView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @State private var snapshot: HealthspanSnapshot?
    /// The weeks have been read once (or the profile holds no sex to read them for).
    @State private var read = false
    @State private var index: Int?
    @State private var scrolledPast = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForgeDetailHeader(overline: nil, title: AppPages.title(.ageless), scrolledPast: $scrolledPast, picture: PagePicture(symbol: "hourglass", accent: "heart.fill", tint: ForgeColor.charge))
                if let snapshot, !snapshot.weeks.isEmpty {
                    let shown = min(max(index ?? snapshot.weeks.count - 1, 0), snapshot.weeks.count - 1)
                    let week = snapshot.weeks[shown]
                    ForgeAgeEmber(actual: week.result.chronologicalAge, age: week.result.healthspanAge,
                                  projected: week.pace.map { HealthspanEngine.projectedAge(currentAge: week.result.healthspanAge, pace: $0) },
                                  spoken: Self.headlineText(week))
                    if let pace = week.pace {
                        ForgeAgingSpeed(pace: pace, projected: week.pace.map { HealthspanEngine.projectedAge(currentAge: week.result.healthspanAge, pace: $0) })
                    }
                    hero(week, isLatest: shown == snapshot.weeks.count - 1)
                    ForgeSectionTitle(title: "What is moving it")
                    drivers(week, snapshot: snapshot)
                    // The levers card carries its own "Biggest levers" heading.
                    if !week.levers.isEmpty { ForgeAgeLessLevers(week: week) }
                    if snapshot.weeks.count > 1 {
                        ForgeSectionTitle(title: "Over time")
                        overTime(snapshot, shown: shown)
                    }
                    if let vo2 = week.inputs.vo2max { fitnessQuestion(vo2) }
                    more
                } else if !read {
                    ForgePageLoading(cards: 2)
                } else {
                    // No sex in the profile or too few nights: the shipped section says which.
                    GoalHeroImage(name: "ageLessIntroPhoto")
                        .frame(height: NoopMetrics.tileHeight)
                        .clipShape(RoundedRectangle(cornerRadius: ForgeRadius.card))
                    ForgeAgeLessBuilding().frame(maxWidth: .infinity, alignment: .leading).forgeCard(radius: ForgeRadius.card, padding: 16)
                }
                // Fitness age, which stood only on the Health Monitor (navigation round 2026-12-17): it is one
                // more age, so it lives with AgeLess, whether or not AgeLess has enough weeks yet.
                Text("AgeLess age reads all your habits together. Fitness age below reads your fitness alone.")
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
                FitnessAgeSection()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .background(ForgeBackground(tab: .health))
        .forgeDetailBar(title: AppPages.title(.ageless), showsTitle: scrolledPast)
        .toolbar { ToolbarItem(placement: .primaryAction) { HealthspanInfoButton().labelStyle(.iconOnly) } }
        .task(id: repo.refreshSeq) {
            guard let sex = HealthspanEngine.Sex(profileValue: profile.sex) else { snapshot = nil; read = true; return }
            let loaded = await HealthspanSnapshot.load(repo: repo, age: profile.exactAge, sex: sex)
            guard !Task.isCancelled else { return }
            snapshot = loaded
            read = true
        }
    }

    // MARK: Hero

    private func hero(_ week: HealthspanWeek, isLatest: Bool) -> some View {
        let age = week.result.healthspanAge, actual = week.result.chronologicalAge
        let n = HealthspanEngine.narrative(result: week.result, pace: week.pace, levers: week.levers)
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(HealthspanSection.years(age)) instead of \(HealthspanSection.years(actual)) years")
                .font(.system(.footnote, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
            Text(HealthspanDetailView.title(n.kind)).font(.system(.body, weight: .semibold)).foregroundStyle(ForgeColor.text)
            Text(HealthspanDetailView.body(n)).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(isLatest ? String(localized: "Based on \(week.coveredDays) of 182 days")
                          : String(localized: "Week of \(Self.weekLabel(week.day)) · based on \(week.coveredDays) of 182 days"))
                .font(ForgeFont.caption).foregroundStyle(ForgeColor.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard(radius: ForgeRadius.card, padding: 16)
        .accessibilityElement(children: .combine)
    }

    /// The pace in words: how many years of ageing one calendar year brings at the current habits.
    static func paceSentence(_ pace: Double) -> String {
        let n = abs(pace).formatted(.number.precision(.fractionLength(1)))
        switch HealthspanEngine.PaceClass(pace: pace) {
        case .reversing: return String(localized: "Your age is running backwards: \(n) years per calendar year")
        case .slowing: return String(localized: "You are ageing more slowly: \(n) years per calendar year")
        case .steady: return String(localized: "You are ageing with the calendar: \(n) years per year")
        case .accelerating: return String(localized: "You are ageing faster: \(n) years per calendar year")
        }
    }

    static func weekLabel(_ day: String) -> String {
        HealthspanSection.date(day)?.formatted(.dateTime.day().month(.abbreviated).locale(AppLanguage.activeLocale)) ?? day
    }


    // MARK: What is moving it

    /// The verdict as one sentence; the picture above carries it, this is what a screen reader says.
    static func headlineText(_ week: HealthspanWeek) -> String {
        let gap = week.result.healthspanAge - week.result.chronologicalAge
        let n = HealthspanSection.years(abs(gap))
        return abs(gap) < 0.5 ? String(localized: "Your body is keeping pace with your birthday.")
            : gap < 0 ? String(localized: "Your body is running about \(n) years younger than your birthday.")
            : String(localized: "Your body is running about \(n) years older than your birthday.")
    }

    /// Every measure with the years it adds or takes off, largest first, each opening its own page.
    private func drivers(_ week: HealthspanWeek, snapshot: HealthspanSnapshot) -> some View {
        let rows = week.result.contributions.filter { $0.value != nil }.sorted { abs($0.years) > abs($1.years) }
        let span = max(rows.map { abs($0.years) }.max() ?? 1, 1)
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.component) { i, c in
                if i > 0 { Rectangle().fill(ForgeColor.separator).frame(height: 0.5) }
                NavigationLink {
                    ForgeAgeLessDriverView(component: c.component, week: week, snapshot: snapshot)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(HealthspanSection.componentName(c.component))
                                .font(.system(.callout, weight: .semibold)).foregroundStyle(ForgeColor.text)
                            Spacer()
                            Text(HealthspanSection.signedYears(c.years)).font(ForgeFont.figure(15))
                                .foregroundStyle(c.years <= 0 ? ForgeColor.chargeInk : ForgeColor.effortInk)
                            Image(systemName: "chevron.right").font(.system(.caption, weight: .semibold))
                                .foregroundStyle(ForgeColor.tertiary)
                        }
                        if let v = c.value {
                            ForgeDriverScale(scale: HealthspanEngine.barScale(c.component, age: week.inputs.age, sex: week.inputs.sex),
                                             sixMonth: v, now: nil, format: { HealthspanSection.value(c.component, $0) }, compact: true)
                        } else {
                            ForgeYearsBar(years: c.years, span: span).frame(height: 14)
                        }
                    }
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 4)
        .forgeCard(radius: ForgeRadius.card, padding: 0)
    }

    /// The other question next to the age: how fit the body is, which is a measure and not an age.
    private func fitnessQuestion(_ vo2: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("A different question").font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(vo2.formatted(.number.precision(.fractionLength(0)))).font(ForgeFont.rounded(34, .bold))
                    .foregroundStyle(ForgeColor.text)
                Text("fitness (VO₂max)").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            }
            Text("How much oxygen your body can use is a measure of fitness. It is one of the things that moves your age, not an age of its own.")
                .font(ForgeFont.body).foregroundStyle(ForgeColor.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

    // MARK: Over time

    private func overTime(_ snapshot: HealthspanSnapshot, shown: Int) -> some View {
        let weeks = Array(snapshot.weeks.enumerated())
        let actual = snapshot.weeks[shown].result.chronologicalAge
        let values = snapshot.weeks.map(\.result.healthspanAge) + [actual]
        let lo = (values.min() ?? 0).rounded(.down) - 1, hi = (values.max() ?? 0).rounded(.up) + 1
        // The line in the page's verdict colour: green reads as "good" and must not draw an age running ahead.
        let tint = snapshot.weeks[shown].result.healthspanAge <= actual ? ForgeColor.charge : ForgeColor.effort
        return VStack(alignment: .leading, spacing: 8) {
            Chart {
                RuleMark(y: .value("Actual age", actual))
                    .foregroundStyle(ForgeColor.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                ForEach(weeks, id: \.offset) { i, w in
                    LineMark(x: .value("Week", i), y: .value("AgeLess age", w.result.healthspanAge))
                        .foregroundStyle(tint)
                        .interpolationMethod(.monotone)
                    PointMark(x: .value("Week", i), y: .value("AgeLess age", w.result.healthspanAge))
                        .foregroundStyle(i == shown ? ForgeColor.text : tint)
                        .symbolSize(i == shown ? 80 : 24)
                }
            }
            .chartYScale(domain: lo...hi)
            .chartXAxis(.hidden)
            .chartOverlay { proxy in
                GeometryReader { geo in
                    // A tap or a resting finger picks a week; a swipe up or down stays the page's.
                    let pick: (CGFloat) -> Void = { at in
                        guard let plot = proxy.plotFrame else { return }
                        if let i: Int = proxy.value(atX: at - geo[plot].origin.x) { index = min(max(i, 0), snapshot.weeks.count - 1) }
                    }
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onTapGesture { pick($0.x) }
                        .chartHoldToRead(true, reading: .constant(false)) { if let x = $0 { pick(x) } }
                }
            }
            .frame(height: 140)
            .spokenChart(String(localized: "AgeLess age over time"), .placed(weeks.map { i, w in
                (at: Double(i), when: Self.weekLabel(w.day), value: w.result.healthspanAge)
            }), as: .number(decimals: 1))
            // The drag for a reader who cannot see where to touch: up and down step through the weeks.
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: index = min(shown + 1, snapshot.weeks.count - 1)
                case .decrement: index = max(shown - 1, 0)
                @unknown default: break
                }
            }
            if let first = snapshot.weeks.first, snapshot.weeks.count > 1 {
                let change = snapshot.weeks[shown].result.healthspanAge - first.result.healthspanAge
                Text("\(HealthspanSection.signedYears(change)) since \(Self.weekLabel(first.day))")
                    .font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(change <= 0 ? ForgeColor.chargeInk : ForgeColor.effortInk)
                    .padding(.horizontal, 10).frame(minHeight: 28)
                    .background(Capsule().fill((change <= 0 ? ForgeColor.charge : ForgeColor.effort).opacity(ForgeOpacity.wash)))
            }
            Text("Dashed: your actual age. Tap or drag to show another week.")
                .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
        }
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

    private var more: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForgeGroup {
                NavigationLink(value: MoreDestination.rhythmAge) {
                    ForgeRow(systemImage: "sun.and.horizon", tint: ForgeColor.charge, title: String(localized: "Daily rhythm"),
                             subtitle: String(localized: "Your rhythm age from movement over the day"))
                }
                .buttonStyle(.plain)
                if let snapshot {
                    NavigationLink { ForgeAgeLessMethodView(snapshot: snapshot) } label: {
                        ForgeRow(systemImage: "checklist", tint: ForgeColor.charge, title: String(localized: "How this is figured"),
                                 subtitle: String(localized: "What it reads, and what it is not"))
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("Beta. Not a medical value.").font(ForgeFont.caption).foregroundStyle(ForgeColor.tertiary).padding(.horizontal, 4)
        }
    }
}

/// The age line: one axis with the actual age and the AgeLess age as dots, the gap between them shaded and
/// named, and a faint dot where six more months at the current pace lead.
struct ForgeAgeLine: View {
    let actual: Double
    let age: Double
    let projected: Double?
    /// Names the gap above the dots; off where a headline already says it.
    var namesGap = true

    var body: some View {
        let points = [actual, age] + (projected.map { [$0] } ?? [])
        let lo = (points.min() ?? 0) - 1.5, hi = (points.max() ?? 0) + 1.5
        let younger = age <= actual
        let tint = younger ? ForgeColor.charge : ForgeColor.effort
        GeometryReader { geo in
            let w = geo.size.width
            let x = { (v: Double) -> CGFloat in CGFloat((v - lo) / (hi - lo)) * w }
            let mid: CGFloat = 30
            ZStack(alignment: .topLeading) {
                Capsule().fill(ForgeColor.fill).frame(height: 6).offset(y: mid - 3)
                Capsule().fill(tint.opacity(0.35))
                    .frame(width: max(6, abs(x(actual) - x(age))), height: 14)
                    .offset(x: min(x(actual), x(age)), y: mid - 7)
                if let projected {
                    Circle().strokeBorder(tint, style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
                        .frame(width: 16, height: 16).offset(x: x(projected) - 8, y: mid - 8)
                }
                Circle().fill(ForgeColor.card).overlay(Circle().strokeBorder(ForgeColor.secondary, lineWidth: 3))
                    .frame(width: 20, height: 20).offset(x: x(actual) - 10, y: mid - 10)
                Circle().fill(tint).overlay(Circle().strokeBorder(ForgeColor.card, lineWidth: 3))
                    .frame(width: 24, height: 24).offset(x: x(age) - 12, y: mid - 12)
                if namesGap {
                    Text(younger ? String(localized: "\(HealthspanSection.years(actual - age)) years younger")
                                 : String(localized: "\(HealthspanSection.years(age - actual)) years older"))
                        .font(.system(.footnote, weight: .semibold))
                        .foregroundStyle(younger ? ForgeColor.chargeInk : ForgeColor.effortInk)
                        .fixedSize()
                        .position(x: min(max((x(actual) + x(age)) / 2, 60), w - 60), y: 6)
                }
                Text("actual").font(.system(.caption2)).foregroundStyle(ForgeColor.secondary).fixedSize()
                    .position(x: x(actual), y: mid + 24)
                if let projected {
                    // On the same line as "actual" unless the two words would touch; then one row lower.
                    let crowded = abs(x(projected) - x(actual)) < 80
                    Text("in 6 months").font(.system(.caption2)).foregroundStyle(ForgeColor.secondary).fixedSize()
                        .position(x: min(max(x(projected), 36), w - 36), y: mid + (crowded ? 38 : 24))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A bar either side of a centre line: years off to the left (younger, charge colour), years on to the
/// right (older, effort colour), scaled to the largest domain.
struct ForgeYearsBar: View {
    let years: Double
    let span: Double

    var body: some View {
        GeometryReader { geo in
            let half = geo.size.width / 2
            let len = CGFloat(min(abs(years) / span, 1)) * half
            ZStack(alignment: .leading) {
                Capsule().fill(ForgeColor.fill).frame(height: 8).offset(y: (geo.size.height - 8) / 2)
                Rectangle().fill(ForgeColor.separator).frame(width: 1.5, height: geo.size.height).offset(x: half)
                Capsule().fill(years <= 0 ? ForgeColor.charge : ForgeColor.effort)
                    .frame(width: max(len, 3), height: 10)
                    .offset(x: years <= 0 ? half - max(len, 3) : half, y: (geo.size.height - 10) / 2)
            }
        }
        .accessibilityHidden(true)
    }
}
/// AgeLess as a card: the top of its page only (AgeLess age, actual age, pace, six months on) on the same
/// age line, opening the full page. Health and Today's wide AgeLess tile draw it. Without a week to show (no
/// sex in the profile, too few nights) it still opens the page, which says what is missing.
struct ForgeAgeLessSummary: View {
    let week: HealthspanWeek?
    var loading = false

    var body: some View {
        NavigationLink(value: ForgeRoute.ageless) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("AgeLess", systemImage: "hourglass").font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(.footnote, weight: .semibold)).foregroundStyle(ForgeColor.tertiary)
                }
                if let week {
                    let age = week.result.healthspanAge, actual = week.result.chronologicalAge
                    let projected = week.pace.map { HealthspanEngine.projectedAge(currentAge: age, pace: $0) }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(HealthspanSection.years(age)).font(ForgeFont.rounded(34, .bold))
                            .foregroundStyle(age <= actual ? ForgeColor.chargeInk : ForgeColor.effortInk)
                        Text("AgeLess age · actual \(HealthspanSection.years(actual))").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    }
                    ForgeAgeLine(actual: actual, age: age, projected: projected).frame(height: 70)
                    if let pace = week.pace {
                        Text(ForgeAgeLessView.paceSentence(pace)).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    }
                } else if loading {
                    ForgeLinesLoading()
                } else {
                    Text("Your health age").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                }
            }
            .forgeCard(radius: ForgeRadius.card, padding: 16)
        }
        .buttonStyle(.plain)
    }
}

/// The next steps that would take the most years off, in Forge's colours: each with what it is now and where it
/// would go, and the goal that sets it (or the one already running).
struct ForgeAgeLessLevers: View {
    let week: HealthspanWeek
    @ObservedObject private var goals = CoachGoalStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("What would move it").font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
                .padding(.bottom, 6)
            ForEach(Array(week.levers.enumerated()), id: \.element.component) { i, lever in
                if i > 0 { Rectangle().fill(ForgeColor.separator).frame(height: 0.5).padding(.vertical, 8) }
                HStack(alignment: .top, spacing: 12) {
                    Text(verbatim: "\(i + 1)").font(.system(.subheadline, weight: .bold)).foregroundStyle(ForgeColor.chargeInk)
                        .frame(width: 28, height: 28).background(Circle().fill(ForgeColor.charge.opacity(ForgeOpacity.wash)))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(HealthspanSection.componentName(lever.component)).font(.system(.callout, weight: .semibold))
                            .foregroundStyle(ForgeColor.text)
                        Text(verbatim: "\(HealthspanSection.value(lever.component, lever.currentValue)) → \(HealthspanSection.value(lever.component, lever.newValue))")
                            .font(ForgeFont.caption.monospacedDigit()).foregroundStyle(ForgeColor.secondary)
                        HStack(spacing: 8) {
                            ForgeAgeLessGoalButton(lever: lever)
                            ForgeAgeLessPlanButton(lever: lever)
                        }
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(HealthspanSection.signedNumber(lever.years)).font(ForgeFont.figure(22)).foregroundStyle(ForgeColor.chargeInk)
                        Text("years").font(ForgeFont.caption).foregroundStyle(ForgeColor.tertiary)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

}

/// The goal that sets a lever's target, or the one already running for it.
struct ForgeAgeLessGoalButton: View {
    let lever: HealthspanEngine.Lever
    @ObservedObject private var goals = CoachGoalStore.shared

    var body: some View {
        if let running = AgeLessGoalLink.runningGoal(for: lever.component, in: goals.goals) {
            NavigationLink { LongTermGoalPage(goalId: running.id) } label: {
                Label("Goal running", systemImage: "chevron.right").labelStyle(.titleAndIcon)
                    .font(.system(.footnote, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
            }
            .buttonStyle(.plain)
        } else if let prefill = AgeLessGoalLink.prefill(for: lever) {
            NavigationLink { LongTermGoalSetupView(prefill: prefill) } label: {
                Label("Set as goal", systemImage: "target").font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(ForgeColor.chargeInk).padding(.horizontal, 10).frame(minHeight: 30)
                    .background(Capsule().fill(ForgeColor.charge.opacity(ForgeOpacity.wash)))
                    .tapArea(7)
            }
            .buttonStyle(.plain)
        }
    }
}
#endif
