#if os(iOS)
import SwiftUI
import StrandCore
import StrandDesign
import WhoopStore

/// Today's eating against its goal, with the macros (owner, 2026-11-18).
///
/// The Food page showed the plan's progress and the Energy card the burn; the macros stood nowhere at all,
/// and neither did "what may I still eat today". This tile answers both.
///
/// Over two columns it says what is left of the day, with the way to the goal as one bar and protein, the one macro
/// people count, beside it. The whole row adds protein as its own bar, the other two as a line and the week's calories.
///
/// The goal is NOT resolved here. It comes from the one order the app resolves it in
/// (`FoodTargets.dayGoal`), over the same reads the Food page makes, so the tile and the page cannot name
/// different goals — the one number in this app where that matters most.
struct ForgeNutritionWidget: View {
    var compact: TileSize? = nil
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    /// What the last read of this run found (`ForgeLastValues`), read again behind it.
    @State private var reading: ForgeNutritionReading? = ForgeLastValues.value(ForgeLastValues.dayKey("nutrition.reading"))
    /// The day has been read once: until then the tile has its loading look, not a dash "left today".
    @State private var loaded = false
    private var loading: Bool { reading == nil && !loaded }

    var body: some View {
        Group {
            if let compact {
                ForgeCardTile(symbol: "fork.knife", label: String(localized: "Nutrition"),
                              value: lead?.value, unit: lead == nil ? "" : "kcal",
                              caption: compact == .medium ? ForgeMeasureWidget.joined([lead?.words, proteinLine]) : lead?.words,
                              tint: StrandPalette.energyHighlight, route: ForgeRoute.food, loading: loading,
                              foot: reading?.eatenShare.map { .share($0) })
            } else {
                full
            }
        }
        .task(id: repo.derivedReload) {
            let read = await ForgeNutritionReading.load(repo: repo, profile: profile)
            guard !Task.isCancelled else { return }
            reading = read
            loaded = true
            ForgeLastValues.keep(read, ForgeLastValues.dayKey("nutrition.reading"))
        }
    }

    private static func whole(_ v: Double) -> String { Int(v.rounded()).formatted(.number.locale(AppLanguage.activeLocale)) }

    /// The figure the tile leads with and what it is: what is left, how far past the goal, or without a goal what was
    /// eaten. Past the goal "0 left" hid by how much.
    private var lead: (value: String, words: String)? {
        guard let r = reading else { return nil }
        guard let goal = r.goalKcal, goal > 0 else {
            return r.eatenKcal.map { (Self.whole($0), String(localized: "Eaten today")) }
        }
        let left = goal - (r.eatenKcal ?? 0)
        return left >= 0 ? (Self.whole(left), String(localized: "left today"))
            : (Self.whole(-left), String(localized: "Over goal"))
    }

    private var eatenOfGoal: String? {
        guard let r = reading, let goal = r.goalKcal, goal > 0 else { return nil }
        return String(localized: "\(Self.whole(r.eatenKcal ?? 0)) of \(Self.whole(goal)) kcal eaten")
    }

    private var proteinLine: String? {
        guard let p = reading?.proteinG else { return nil }
        return String(localized: "Protein") + " " + Self.grams(p, reading?.proteinGoal)
    }

    private static func grams(_ value: Double, _ goal: Double?) -> String {
        goal.map { "\(whole(value)) / \(whole($0)) g" } ?? "\(whole(value)) g"
    }

    @ViewBuilder private var full: some View {
        NavigationLink(value: ForgeRoute.food) {
            VStack(alignment: .leading, spacing: 12) {
                ForgeTileHeader(symbol: "fork.knife", title: String(localized: "Nutrition"), tint: StrandPalette.energyHighlight)
                if let r = reading, let lead {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(verbatim: lead.value).font(ForgeFont.figure(28)).foregroundStyle(ForgeColor.text)
                        Text(verbatim: ["kcal", lead.words].joined(separator: " ")).font(.system(.subheadline)).foregroundStyle(ForgeColor.secondary)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .accessibilityElement(children: .combine)
                    if let share = r.eatenShare {
                        VStack(alignment: .leading, spacing: 6) {
                            ForgeTileShareBar(share: share, tint: StrandPalette.energyHighlight)
                            if let eatenOfGoal {
                                Text(verbatim: eatenOfGoal).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                            }
                        }
                    }
                    macros(r)
                    if r.weekKcal.contains(where: { $0.kcal > 0 }) {
                        Divider().overlay(ForgeColor.hairline)
                        HStack(alignment: .firstTextBaseline) {
                            Text("This week").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                            Spacer(minLength: 8)
                            if let goal = r.goalKcal, goal > 0 {
                                Text("goal \(Self.whole(goal)) kcal").font(ForgeFont.caption).foregroundStyle(ForgeColor.tertiary)
                            }
                        }
                        ForgeWeekBars(points: r.weekKcal.map { .init(day: $0.day, value: $0.kcal) },
                                      today: Repository.logicalDayKey(Date()), goal: r.goalKcal,
                                      tint: StrandPalette.energyHighlight, height: 56)
                    }
                } else if loading {
                    ForgeLinesLoading(lines: 3).padding(.vertical, 4)
                } else {
                    ForgeTileEmpty(symbol: nil, text: String(localized: "Nothing recorded today yet."),
                                   tint: StrandPalette.energyHighlight)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .forgeCard(radius: ForgeRadius.card, padding: 16)
        }
        .buttonStyle(LiquidPressStyle())
    }

    /// Protein against its goal as its own bar; carbs and fat as one line, since few eat towards those.
    @ViewBuilder private func macros(_ r: ForgeNutritionReading) -> some View {
        if let protein = r.proteinG {
            Divider().overlay(ForgeColor.hairline)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Protein").font(.system(.subheadline)).foregroundStyle(ForgeColor.text)
                    Spacer(minLength: 8)
                    Text(verbatim: Self.grams(protein, r.proteinGoal))
                        .font(.system(.subheadline).monospacedDigit()).foregroundStyle(ForgeColor.text)
                }
                .accessibilityElement(children: .combine)
                if let goal = r.proteinGoal, goal > 0 { ForgeTileShareBar(share: protein / goal, tint: ForgeColor.protein, height: 6) }
                let rest = [(String(localized: "Carbs"), r.carbsG, r.carbsGoal), (String(localized: "Fat"), r.fatG, r.fatGoal)]
                    .compactMap { name, value, goal in value.map { name + " " + Self.grams($0, goal) } }
                if !rest.isEmpty {
                    Text(verbatim: rest.joined(separator: " · ")).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
        }
    }
}

/// What the Nutrition tile reads: today's eating, the day's goal and the week's calories.
struct ForgeNutritionReading {
    var eatenKcal: Double?
    var goalKcal: Double?
    var proteinG: Double?
    var carbsG: Double?
    var fatG: Double?
    var proteinGoal: Double?
    var carbsGoal: Double?
    var fatGoal: Double?
    var weekKcal: [(day: String, kcal: Double)] = []

    /// How far the day is into its goal; nil without a goal, so no bar claims one.
    var eatenShare: Double? { goalKcal.flatMap { $0 > 0 ? (eatenKcal ?? 0) / $0 : nil } }
    /// Whether anything has been logged at all. The gallery offers the tile only then, as it offers the
    /// cycle card only to the people it is for: an empty tile would be a goal with nothing to weigh.
    var logged: Bool { (eatenKcal ?? 0) > 0 || weekKcal.contains { $0.kcal > 0 } }

    /// The last reading, for the refresh it was read in. Today can hold three tiles that need this same
    /// answer (the Nutrition tile, the protein tile's goal, the energy card), and the energy plan behind
    /// it reads a month of summaries and a balance estimate over half a year. One resolver, asked once per
    /// refresh, rather than three loads of the same thing on one screen.
    @MainActor
    private static var cached: (key: Repository.DerivedReload, day: String, reading: ForgeNutritionReading?)?

    /// Main-actor because the energy plan model is: the tile's own `.task` already runs there.
    @MainActor
    static func load(repo: Repository, profile: ProfileStore) async -> ForgeNutritionReading? {
        // The logical day (rolls at 04:00), as Today and the Energy page: a snack logged at 00:30 belongs to the
        // evening it ends, the day the wearer has not slept on yet, so it counts against that day's goal and the
        // tile does not empty at midnight while Today still shows the day before (review 2026-12-17).
        let todayKey = Repository.logicalDayKey(Date())
        // Keyed on the energy model and the analysis too, not the data refresh alone: the targets are priced
        // from the energy model, whose commit does not bump `refreshSeq`, so a reading taken before it kept
        // the first launch's protein and carbs for the whole session.
        let key = repo.derivedReload
        if let cached, cached.key == key, cached.day == todayKey { return cached.reading }
        let reading = await read(repo: repo, profile: profile)
        cached = (key, todayKey, reading)
        return reading
    }

    @MainActor
    private static func read(repo: Repository, profile: ProfileStore) async -> ForgeNutritionReading? {
        guard let store = await repo.storeHandle() else { return nil }
        let today = Repository.logicalDayKey(Date())
        let analytics = Repository.analyticsProfile(profile)

        // The base goal, from the energy plan the Food page reads.
        let energy = EnergyPlanModel()
        await energy.load(repo: repo, profile: analytics)
        let planned = FoodTargets.calories(measuredMeanKcal: energy.burn.measuredMeanKcal,
                                           allDaysMeanKcal: energy.burn.allDaysMeanKcal,
                                           formulaTdeeKcal: energy.formulaTdee(profile: analytics),
                                           dailyDeltaKcal: energy.targetDailyKcal)

        // The diet plan's own day, through the shared gathering the Android core calls too.
        var planDay: FoodTargets.DayGoal?
        var planResolved: FoodTargets.DayGoal?
        if let plan = WeightTrackerPreparation.planWithGoalWeight(
            DietPlan.decode(UserDefaults.standard.string(forKey: DietPlan.storageKey)), goals: CoachGoalStore.shared),
           let burn = energy.burn.measuredMeanKcal ?? energy.burn.allDaysMeanKcal
               ?? energy.formulaTdee(profile: analytics) {
            let person = DietPerson(weightKg: profile.weightKg,
                                    heightCm: profile.heightCm > 0 ? profile.heightCm : nil,
                                    age: profile.age > 0 ? Int(profile.age) : nil,
                                    male: profile.sex.lowercased() == "male" ? true
                                        : profile.sex.lowercased() == "female" ? false : nil)
            let reader = repo.storeReader(store)
            let context = await DietDayContext.read(plan: plan, person: person, burn: burn,
                                                    kcalPerKg: energy.energyDensityKcalPerKg,
                                                    burnedByDay: energy.burnedByDay, dismissedWorkouts: [],
                                                    store: store, reader: reader, day: today)
            planDay = .init(calories: context.day.calories, macros: context.day.macros)
            let result = DietTargets.resolve(plan, person: context.person, burnKcal: context.day.planBurnKcal,
                                             kcalPerKg: energy.energyDensityKcalPerKg)
            planResolved = .init(calories: FoodTargets.calories(plan: plan, result: result, day: today),
                                 macros: FoodTargets.macros(plan: plan, result: result, day: today))
        }
        let d = UserDefaults.standard, split = FoodTargets.defaultSplit
        func share(_ key: String, _ fallback: Double) -> Double { d.object(forKey: key) as? Double ?? fallback }
        let fixedKcal = await CalorieGoal.read(store: store, adopting: d.double(forKey: FoodTargets.Keys.calories))
        let goal = FoodTargets.dayGoal(planDay: planDay, planResolved: planResolved,
                                       fixedKcal: fixedKcal,
                                       energyPlan: planned,
                                       proteinPercent: share(FoodTargets.Keys.proteinPercent, split.protein),
                                       carbsPercent: share(FoodTargets.Keys.carbsPercent, split.carbs),
                                       fatPercent: share(FoodTargets.Keys.fatPercent, split.fat))

        let day = await FoodLog.day(store: store, today)
        let from = MeasureFacts.dayKey(today, minusDays: 6)
        let week = await repo.intakeByDay(from: from, to: today)
        return ForgeNutritionReading(
            // The same intake the energy page uses (`intakeByDay`): a typed day or Apple Health
            // wins over meals logged here. Meals fill a day no other source has.
            eatenKcal: week[today] ?? day.totals.values[.energyKcal],
            goalKcal: goal?.calories.kcal,
            proteinG: day.totals.values[.proteinG], carbsG: day.totals.values[.carbsG],
            fatG: day.totals.values[.fatG],
            proteinGoal: goal?.macros?.proteinG, carbsGoal: goal?.macros?.carbsG, fatGoal: goal?.macros?.fatG,
            weekKcal: week.keys.sorted().map { (day: $0, kcal: week[$0] ?? 0) })
    }
}
#endif
