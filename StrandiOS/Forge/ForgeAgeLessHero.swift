#if os(iOS)
import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics

/// AgeLess at the top of Health: the verdict in one large line, the age line under it, and the pace. Tapping
/// opens the AgeLess page. Without a week yet it says it is still reading the first nights.
struct ForgeAgeLessHero: View {
    let week: HealthspanWeek?
    /// The week has not been read yet: quiet bars, not the "first nights" of someone who has worn it for months.
    var loading = false

    var body: some View {
        NavigationLink(value: ForgeRoute.ageless) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("AgeLess", systemImage: "hourglass")
                        .font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(.footnote, weight: .semibold))
                        .foregroundStyle(ForgeColor.tertiary)
                }
                if let week {
                    let age = week.result.healthspanAge, actual = week.result.chronologicalAge
                    let younger = age <= actual
                    let projected = week.pace.map { HealthspanEngine.projectedAge(currentAge: age, pace: $0) }
                    HStack(spacing: 8) {
                        ForgeAgeEmber(actual: actual, age: age, projected: projected,
                                      spoken: ForgeAgeLessView.headlineText(week), compact: true)
                            .frame(width: 150)
                        VStack(alignment: .leading, spacing: 4) {
                            if let pace = week.pace {
                                Text("Aging speed").font(.system(.footnote, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
                                Text(ForgeAgingSpeed.paceText(pace))
                                    .font(ForgeFont.rounded(34, .light)).monospacedDigit()
                                    .foregroundStyle(pace < 1 ? ForgeColor.chargeInk : ForgeColor.effortInk)
                                Text(HealthspanSection.paceState(pace).localizedCapitalized)
                                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                            }
                            Text("\(HealthspanSection.years(age)) instead of \(HealthspanSection.years(actual)) years")
                                .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                                .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else if loading {
                    ForgeLinesLoading(lines: 3).padding(.vertical, 8)
                } else {
                    ForgeAgeLessBuilding()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .forgeCard(radius: ForgeRadius.card, padding: 16,
                       wash: week.map { $0.result.healthspanAge <= $0.result.chronologicalAge ? ForgeColor.charge : ForgeColor.effort })
        }
        .buttonStyle(.plain)
    }
}

/// What AgeLess still needs before it can say an age: the nights read so far against the nights it wants, and
/// each measure it cannot do without, ticked once there is something behind it. Read from the last pass's gap.
struct ForgeAgeLessBuilding: View {
    @EnvironmentObject private var repo: Repository
    @State private var gap: HealthspanWindow.Gap?
    /// The gap has been read once; nil after that means no pass has stored one, which is a real "0 of N nights".
    @State private var read = false

    var body: some View {
        Group {
            if read { building } else { ForgeLinesLoading(lines: 3).padding(.vertical, 8) }
        }
        .task(id: repo.refreshSeq) {
            let found = await HealthspanSnapshot.gap(repo: repo)
            guard !Task.isCancelled else { return }
            gap = found
            read = true
        }
    }

    private var building: some View {
        let need = HealthspanWindow.minimumNights
        let nights = min(gap?.nights ?? 0, need)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Reading your first nights").font(ForgeFont.rounded(20, .semibold)).foregroundStyle(ForgeColor.text)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(nights) of \(need) nights").font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                    Spacer()
                    Text(need - nights > 0 ? String(localized: "\(need - nights) to go") : String(localized: "Enough nights"))
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(ForgeColor.fill)
                        Capsule().fill(ForgeColor.charge).frame(width: geo.size.width * CGFloat(nights) / CGFloat(need))
                    }
                }
                .frame(height: 8)
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(HealthspanWindow.coreComponents, id: \.self) { c in
                    let missing = gap?.missing.contains(c) ?? true
                    HStack(spacing: 8) {
                        Image(systemName: missing ? "circle" : "checkmark.circle.fill")
                            .foregroundStyle(missing ? ForgeColor.tertiary : ForgeColor.charge)
                        Text(HealthspanSection.componentName(c)).font(ForgeFont.body)
                            .foregroundStyle(missing ? ForgeColor.secondary : ForgeColor.text)
                    }
                }
            }
            Text("AgeLess will not guess from a partial picture. It names an age once all of this is there.")
                .font(ForgeFont.caption).foregroundStyle(ForgeColor.tertiary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One measure behind the AgeLess age: the years it adds or takes off, where it stands on its curve, which way the
/// last 30 days are moving it and what changing it would bring.
struct ForgeAgeLessDriverView: View {
    let component: HealthspanEngine.Component
    let week: HealthspanWeek
    let snapshot: HealthspanSnapshot

    var body: some View {
        let contribution = week.result.contributions.first { $0.component == component }
        let years = contribution?.years ?? 0
        let recent = week.recentResult?.contributions.first { $0.component == component }
        let trend: HealthspanEngine.Trend? = {
            guard let w = contribution, let wv = w.value, let r = recent, let rv = r.value else { return nil }
            return HealthspanEngine.trend(windowValue: wv, recentValue: rv, windowYears: w.years, recentYears: r.years)
        }()
        let lever = week.levers.first { $0.component == component }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(HealthspanSection.componentName(component)).font(.system(.subheadline, weight: .semibold))
                            .foregroundStyle(ForgeColor.secondary)
                        Spacer()
                        if let rank = rank {
                            Text("Number \(rank.place) of \(rank.of)").font(ForgeFont.caption)
                                .foregroundStyle(ForgeColor.secondary)
                        }
                    }
                    Text(HealthspanSection.signedYears(years)).font(ForgeFont.rounded(48, .bold))
                        .foregroundStyle(years <= 0 ? ForgeColor.chargeInk : ForgeColor.effortInk)
                    Text(sentence(years: years, rank: rank))
                        .font(ForgeFont.rounded(20, .semibold)).foregroundStyle(ForgeColor.text)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .forgeCard(radius: ForgeRadius.card, padding: 16, wash: years <= 0 ? ForgeColor.charge : ForgeColor.effort)
                scaleCard(contribution: contribution, recent: recent)
                whyCard(years: years)
                history
                helpCard(lever: lever, years: years)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .background(ForgeBackground(tab: .health))
        .forgeDetailBar(title: HealthspanSection.componentName(component), showsTitle: true)
    }

    /// The measure's picture and why it matters: one short claim, then the study's figure behind it.
    private func whyCard(years: Double) -> some View {
        let pic = ForgeDriverExplainer.picture(component)
        let tint = years <= 0 ? ForgeColor.charge : ForgeColor.effort
        return VStack(alignment: .leading, spacing: 14) {
            Text("Why it matters").font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
            HStack(alignment: .center, spacing: 14) {
                CoachPicture(main: pic.main, accentA: pic.accentA, accentB: pic.accentB, tint: tint)
                    .frame(width: CoachPictureSize.medium, height: CoachPictureSize.medium)
                Text(ForgeDriverExplainer.fact(component)).font(ForgeFont.rounded(22, .semibold))
                    .foregroundStyle(ForgeColor.text).fixedSize(horizontal: false, vertical: true)
            }
            Text(ForgeDriverExplainer.why(component)).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

    /// What helps in plain words, the concrete next step when the engine has one with the goal that sets it, and one
    /// encouraging line.
    private func helpCard(lever: HealthspanEngine.Lever?, years: Double) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What helps").font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
            Text(ForgeDriverExplainer.how(component)).font(ForgeFont.body).foregroundStyle(ForgeColor.text)
                .fixedSize(horizontal: false, vertical: true)
            if let lever {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(HealthspanSection.value(component, lever.currentValue)) → \(HealthspanSection.value(component, lever.newValue))")
                            .font(ForgeFont.rounded(22, .bold)).foregroundStyle(ForgeColor.text)
                        ForgeAgeLessGoalButton(lever: lever)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(HealthspanSection.signedNumber(lever.years)).font(ForgeFont.figure(22)).foregroundStyle(ForgeColor.chargeInk)
                        Text("years").font(ForgeFont.caption).foregroundStyle(ForgeColor.tertiary)
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ForgeColor.fill))
            }
            Text(ForgeDriverExplainer.motivation(helping: years <= 0)).font(.system(.body, weight: .semibold))
                .foregroundStyle(years <= 0 ? ForgeColor.chargeInk : ForgeColor.effortInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

    /// Where this measure stands among the ones that carry a value, largest effect first.
    private var rank: (place: Int, of: Int)? {
        let priced = week.result.contributions.filter { $0.value != nil }.sorted { abs($0.years) > abs($1.years) }
        guard let i = priced.firstIndex(where: { $0.component == component }) else { return nil }
        return (i + 1, priced.count)
    }

    private func sentence(years: Double, rank: (place: Int, of: Int)?) -> String {
        let name = HealthspanSection.componentName(component)
        let first = rank?.place == 1
        switch (years <= 0, first) {
        case (true, true): return String(localized: "\(name) takes more years off than anything else.")
        case (true, false): return String(localized: "\(name) is helping your AgeLess age.")
        case (false, true): return String(localized: "\(name) holds your AgeLess age up more than anything else.")
        case (false, false): return String(localized: "\(name) is holding your AgeLess age up a little.")
        }
    }

    /// Where the measure stands against its six-month average, on the same curve the age is priced on.
    @ViewBuilder
    private func scaleCard(contribution: HealthspanEngine.Contribution?, recent: HealthspanEngine.Contribution?) -> some View {
        let note = HealthspanSection.note(component, week: week, today: snapshot.today)
        let thin = HealthspanSection.isThin(component, week: week, today: snapshot.today)
        VStack(alignment: .leading, spacing: 12) {
            if let six = contribution?.value {
                ForgeDriverScale(scale: HealthspanEngine.barScale(component, age: week.inputs.age, sex: week.inputs.sex),
                                 sixMonth: six, now: recent?.value, format: { HealthspanSection.value(component, $0) })
            }
            if note != nil || thin {
                Text([note, thin ? String(localized: "thin data") : nil].compactMap { $0 }.joined(separator: " · "))
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

    /// The years this measure carried in each of the last ten stored weeks, with what they say.
    @ViewBuilder private var history: some View {
        let shown = snapshot.weeks.suffix(10)
        let points = shown.enumerated().compactMap { i, w -> (index: Int, day: String, years: Double)? in
            guard let c = w.result.contributions.first(where: { $0.component == component }), c.value != nil else { return nil }
            return (i, w.day, c.years)
        }
        if points.count >= 3, let first = points.first, let last = points.last {
            let change = last.years - first.years
            let steady = abs(change) < 0.1
            let better = change < 0
            let tint = last.years <= 0 ? ForgeColor.charge : ForgeColor.effort
            VStack(alignment: .leading, spacing: 10) {
                Text("Last weeks").font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
                Text(steady ? String(localized: "Steady over these weeks.")
                     : better ? String(localized: "Moving in your favour over these weeks.")
                     : String(localized: "Moving against you over these weeks."))
                    .font(ForgeFont.rounded(18, .semibold)).foregroundStyle(ForgeColor.text)
                Chart {
                    RuleMark(y: .value("None", 0)).foregroundStyle(ForgeColor.separator)
                    ForEach(points, id: \.index) { p in
                        LineMark(x: .value("Week", p.index), y: .value("Years", p.years))
                            .foregroundStyle(tint).interpolationMethod(.monotone)
                        PointMark(x: .value("Week", p.index), y: .value("Years", p.years))
                            .foregroundStyle(p.index == last.index ? ForgeColor.text : tint)
                            .symbolSize(p.index == last.index ? 70 : 20)
                    }
                }
                .chartYScale(domain: min(-0.3, points.map(\.years).min() ?? 0)...max(0.3, points.map(\.years).max() ?? 0))
                .chartXAxis(.hidden).chartYAxis(.hidden)
                .frame(height: 84)
                .spokenChart(String(localized: "Last weeks"), .placed(points.map {
                    (at: Double($0.index), when: ForgeAgeLessView.weekLabel($0.day), value: $0.years)
                }), as: .number(decimals: 1))
                if !steady {
                    Text("\(HealthspanSection.signedYears(change)) since \(ForgeAgeLessView.weekLabel(first.day))")
                        .font(.system(.footnote, weight: .semibold))
                        .foregroundStyle(better ? ForgeColor.chargeInk : ForgeColor.effortInk)
                        .padding(.horizontal, 10).frame(minHeight: 28)
                        .background(Capsule().fill((better ? ForgeColor.charge : ForgeColor.effort).opacity(ForgeOpacity.wash)))
                }
                Text("Years this measure added or took off, week by week.")
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .forgeCard(radius: ForgeRadius.card, padding: 16)
        }
    }
}
#endif
