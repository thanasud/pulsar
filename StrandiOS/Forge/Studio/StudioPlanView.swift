#if os(iOS)
import SwiftUI
import StrandDesign
import StrandTraining
import StrandCore
import StrandAnalytics

// The plan being followed (ui-brief.md §3): its photo with name and figures on top, the season band under it, the selected week as a board of days below. Tap a
// session to open it; hold and drag it to another day. Every change is written as that week's override and passes the
// validator before it is stored, so a move the rules cannot hold comes back with its reason. The menu leads to the
// plan check, the forecast and what the training shows about the wearer.
//
// Analysis migration required: no.

struct StudioPlanView: View {
    @ObservedObject var studio: StudioController
    let plan: StudioPlan
    let limits: PlanLimits
    /// Today's open logger routines and the logger's start from a closing sheet: a strength session of today starts
    /// its own routine from its sheet, like the active card's start (agent decision 2026-12-11: today's sessions only,
    /// since only today's routines are open in the logger).
    var todayRoutines: [TrainingRoutine] = []
    var onStartRoutine: ((TrainingRoutine) -> Void)? = nil
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var appModel: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var selected = 0
    @State private var opened: Opened?
    /// Swaps for every week chosen in the open session, applied when it is saved (never on Cancel).
    @State private var pendingSwaps: [(String, StudioSwapChoice)] = []
    /// Exercises liked in the open editor, kept in the plan's picks on save.
    @State private var pendingLikes: [String] = []
    @State private var guided: StudioSession?
    /// The plan week the guided session was opened from, so its own row is marked done.
    @State private var guidedWeek: Int?
    @State private var notice: String?
    @State private var confirmRest = false
    @State private var showsAgeLessMinutes = false
    @State private var answeringAgeLess = false
    /// The weight page's snapshot, for a weight-loss plan's card (C.P3.2, C.P3.3).
    @State private var weight: WeightTracker.Snapshot?
    @State private var weightPicture: StudioWeightPicture?
    /// The health goal's food week (C.P3.4.6, S50), with four or more logged days.
    @State private var foodWeek: StudioNutrition.FoodWeek?
    /// What is still missing for the plan's race, nil without a race with a target time.
    @State private var radar: RadarCard?
    @StateObject private var learned = LearnedThresholds()
    @EnvironmentObject private var wearer: ProfileStore
    @State private var remindersOpen = false
    /// The photo has scrolled under the bar: the bar takes its material and the plan's name.
    @State private var heroGone = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Opened: Identifiable {
        let session: StudioSession
        let week: Int
        var id: String { "\(week)-\(session.id)" }
    }

    private var weeks: [StudioSeasonWeek] { StudioSeasonWeek.weeks(of: plan) }
    private var current: Int? { studio.currentWeekIndex(of: plan) }
    private var eventWeek: Int? { StudioPlanLogic.eventWeek(plan, today: studio.today) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StudioPlanHero(plan: plan, currentWeek: current)
                    .onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY < 110 } action: { gone in
                        withAnimation(.easeOut(duration: 0.2)) { heroGone = gone }
                    }
                VStack(alignment: .leading, spacing: 24) {
                    RaceLineCard(studio: studio, plan: plan)
                    StudioSeasonBand(weeks: weeks, currentWeek: current, eventWeek: eventWeek, selected: $selected)
                        .forgeCard()
                    weekHeader
                    if let notice {
                        Label(notice, systemImage: "info.circle")
                            .font(ForgeFont.caption)
                            .foregroundStyle(ForgeColor.secondary)
                            .transition(.opacity)
                    }
                    StudioWeekBoard(days: days(selected),
                                    canMove: { _, day in day >= studio.today },
                                    onOpen: { opened = Opened(session: $0, week: selected) },
                                    onMove: { session, day in move(session, to: day) },
                                    exerciseName: studio.exerciseName,
                                    today: studio.today)
                        .id(selected)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 12)))
                    LearnedThresholdsView(cards: learned.offers, filled: false) { card, answer in
                        Task { await learned.answer(card, answer, repo: repo); await studio.load(repo: repo); await loadMeasured() }
                    }
                    if let radar { TrainingRadarCard(card: radar) }
                    if StudioBalanceLevel.offersStepUp(plan, today: studio.today) { balanceStepUp }
                    if let gain = studio.ageLess(plan) { ageLessLine(gain) }
                    if let foodWeek { foodWeekLine(foodWeek) }
                    if let weight, StudioPlanLogic.hasWeightLoss(plan) {
                        StudioWeightCard(snapshot: weight, motives: plan.motives ?? [], picture: weightPicture)
                    }
                }
                .padding(16)
                .padding(.top, 8)
            }
        }
        // The photo runs under the status bar and the bar's buttons; the plan's name stands on it, not in the bar.
        .ignoresSafeArea(edges: .top)
        .background(ForgeColor.canvas.ignoresSafeArea())
        .navigationTitle(StudioPlanText.title(plan))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(heroGone ? .visible : .hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                // The name stands on the photo; once the photo is gone it moves into the bar.
                Text(heroGone ? StudioPlanText.title(plan) : "")
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .lineLimit(1)
                    .accessibilityHidden(!heroGone)
            }
        }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { menu } }
        .onAppear { selected = current ?? 0 }
        .animation(.spring(duration: 0.35, bounce: 0.15), value: selected)
        .task(id: plan.id) {
            guard let store = await repo.storeHandle() else { return }
            let diet = DietPlan.decode(UserDefaults.standard.string(forKey: DietPlan.storageKey))
            foodWeek = await StudioPlanLogic.foodWeek(plan, store: store, today: studio.today, diet: diet)
            guard StudioPlanLogic.hasWeightLoss(plan) else { return }
            weight = await WeightTrackerPreparation.snapshot(
                store: store, reader: repo.storeReader(store), goals: CoachGoalStore.shared,
                prefs: GoalPreferences.standard, plan: diet)
            weightPicture = weight.flatMap { w in
                w.goal.flatMap { goal in
                    StudioWeightPicture.make(startKg: w.trendKg, targetKg: goal.target,
                                             rateKgPerWeek: w.forecast.rateKgPerWeek,
                                             week: plan.week(current ?? 0), hasDietPlan: diet != nil)
                }
            }
        }
        .task(id: plan.id) { await loadMeasured() }
        .sheet(isPresented: $remindersOpen) { StudioRemindersSheet(studio: studio, plan: plan) }
        .sheet(item: $opened, onDismiss: { pendingSwaps = []; pendingLikes = [] }) { item in
            StudioSessionSheet(session: item.session, detailed: plan.setup.detailed, exercises: studio.exercises,
                               onSave: { edited in
                                   // Whole-plan swaps first, against the weeks as they were, then this week's edits.
                                   let next = StudioPlanLogic.edited(plan, session: edited, sessionId: item.session.id,
                                                                     week: item.week, swaps: pendingSwaps,
                                                                     likes: pendingLikes, catalogue: studio.exercises,
                                                                     now: now)
                                   pendingSwaps = []
                                   pendingLikes = []
                                   save(next)
                               },
                               onRemove: { save(plan.removing(sessionId: item.session.id, inWeek: item.week, now: now)) },
                               onStart: { guidedWeek = item.week; guided = $0 },
                               onStartStrength: strengthStart(item),
                               setup: plan.setup,
                               onSwapWholePlan: { entry, choice in pendingSwaps.append((entry.id, choice)) },
                               onRate: { id, likes in
                                   if likes { pendingLikes.append(id) }
                                   Task { await studio.rate(exercise: id, likes: likes, plan: plan, repo: repo) }
                               },
                               nutrition: nutritionLine(item.session, week: item.week),
                               profile: plan.setup.effectiveProfile(studio.profile))
        }
        .fullScreenCover(item: $guided) { session in
            StudioGuidedSessionView(session: session, profile: plan.setup.effectiveProfile(studio.profile), heartRate: { appModel.bpm },
                                    recap: { player in
                                        await studio.recap(session, plan: plan, week: guidedWeek, player: player, repo: repo)
                                    },
                                    onFinish: { finish in
                                        let week = guidedWeek
                                        Task { await studio.recordGuided(session, plan: plan, week: week, finish: finish,
                                                                         repo: repo) }
                                    },
                                    exerciseName: studio.exerciseName)
        }
        .confirmationDialog(String(localized: "Put this plan aside?"), isPresented: $confirmRest, titleVisibility: .visible) {
            // The page closes once the plan is aside: it would otherwise keep showing a plan the week no longer
            // has, with nothing saying it was put aside (seen in the simulator 2026-12-11).
            Button(String(localized: "Put aside"), role: .destructive) {
                Task {
                    await studio.rest(plan, repo: repo)
                    dismiss()
                }
            }
        } message: {
            Text(String(localized: "Its coming days leave your week. Sessions you already did stay in your history."))
        }
    }

    /// Offers and radar read many workouts, so they come once and after the plan is on screen.
    private func loadMeasured() async {
        await learned.load(plan.setup, repo: repo, maxHeartRate: Double(wearer.hrMax), weightKg: wearer.weightKg)
        radar = await TrainingRadarCard.read(plan: plan, today: studio.today, repo: repo, maxHeartRate: Double(wearer.hrMax),
                                             weightKg: wearer.weightKg, units: UnitPrefs.resolveDistance(system: UnitPrefs.currentSystem(),
                                                                                override: UserDefaults.standard.string(forKey: UnitPrefs.distanceSystemKey) ?? ""))
    }

    private var weekHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            weekTitle
            StudioWeekMix(sessions: plan.week(selected))
        }
    }

    /// What the plan's usual week would do to AgeLess (round-2 plan C.P2.2); in detailed mode a tap shows the minutes.
    /// The session's one nutrition line: the next day's sessions and a race later in the same week.
    private func nutritionLine(_ session: StudioSession, week: Int) -> StudioNutrition.SessionLine? {
        StudioPlanLogic.nutritionLine(plan, session: session, week: week,
                                      lowEnergy: repo.trainingGuidance?.lowEnergy == true && week == current)
    }

    /// "This week: vegetables 3 of 5 portions a day, whole grains on 4 days." Whole portions, read from the food log.
    private func foodWeekLine(_ week: StudioNutrition.FoodWeek) -> some View {
        let veg = Int(week.vegetablesPerDay.rounded())
        let goal = StudioNutrition.vegetablePortionsGoal
        let text: String
        let vegetables = String(localized: "This week: vegetables \(veg) of \(goal) portions a day.")
        if let grains = week.wholeGrainDays {
            // Its own sentence, so the count of days takes its plural form in every language.
            text = vegetables + " " + String(localized: "Whole grains on \(grains) days.")
        } else {
            text = vegetables
        }
        return Label {
            Text(text).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "leaf").foregroundStyle(ForgeColor.chargeInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard()
    }

    /// The offer to move the balance work up a level, every four weeks (round-2 plan E slice 6). An offer only:
    /// "Not yet" asks again in four weeks.
    private var balanceStepUp: some View {
        let next = min(StudioBalanceLevel.levels.upperBound, StudioBalanceLevel.clamped(plan.setup.balanceLevel) + 1)
        return VStack(alignment: .leading, spacing: 10) {
            Label(String(localized: "Ready for the next level?"), systemImage: "figure.stand")
                .font(.system(.headline, design: .rounded)).foregroundStyle(ForgeColor.text)
            Text(StudioBalanceText.level(next))
                .font(.system(.subheadline)).foregroundStyle(ForgeColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button(String(localized: "Step up")) {
                    save(StudioBalanceLevel.steppedUp(plan, today: studio.today))
                }
                .buttonStyle(.borderedProminent).tint(ForgeColor.trainingAccent)
                Button(String(localized: "Not yet")) {
                    save(StudioBalanceLevel.postponed(plan, today: studio.today))
                }
                .buttonStyle(.bordered)
            }
            .font(.system(.footnote, weight: .semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard()
    }

    private func ageLessLine(_ gain: StudioAgeLess.Gain) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if plan.setup.detailed {
                Button {
                    withAnimation(.snappy) { showsAgeLessMinutes.toggle() }
                } label: { ageLessContent(gain) }
                .buttonStyle(.plain)
            } else {
                ageLessContent(gain)
                    .accessibilityElement(children: .combine)
            }
            // A wearer without an AgeLess of their own may start from their own week (round-2 plan C.P2.4).
            if gain.level != .measured {
                Button { answeringAgeLess = true } label: {
                    Text(gain.level == .yours ? String(localized: "Change your answers")
                                              : String(localized: "Start from your own week"))
                        .font(.system(.footnote, weight: .semibold)).foregroundStyle(ForgeColor.chargeInk)
                        .frame(minHeight: 32)
                        .tapArea(6)
                }
                .buttonStyle(.plain)
                .padding(.leading, 32)
            }
        }
        .forgeCard()
        .sheet(isPresented: $answeringAgeLess) {
            NavigationStack { StudioAgeLessAnswersSheet(studio: studio) }
            .tint(ForgeColor.trainingAccent)
                .presentationDetents([.medium, .large])
                .solidSheet()
        }
    }

    private func ageLessContent(_ gain: StudioAgeLess.Gain) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "hourglass")
                .font(.system(.body, weight: .semibold))
                .foregroundStyle(ForgeColor.charge)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(StudioAgeLessText.headline(gain))
                    .font(ForgeFont.body).foregroundStyle(ForgeColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(StudioAgeLessText.basis(gain))
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                if let countdown = studio.ageLessStart?.countdown {
                    Text(StudioAgeLessText.countdown(countdown))
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if showsAgeLessMinutes {
                    Text(StudioAgeLessText.minutes(gain))
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    private var weekTitle: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "Week \(selected + 1) of \(plan.totalWeeks)"))
                    .font(.system(.title, design: .rounded, weight: .bold)).foregroundStyle(ForgeColor.text)
                    .contentTransition(.numericText(value: Double(selected)))
                Text(StudioDateText.range(plan.weekStart(selected), StudioDay.add(plan.weekStart(selected), 6)))
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            }
            Spacer()
            if let phase = plan.phase(ofWeek: selected)?.phase {
                Text(StudioPhaseText.name(phase))
                    .font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(ForgeColor.text)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(ForgeColor.fill))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var menu: some View {
        Menu {
            if let race = studio.leadingRace(plan) {
                NavigationLink {
                    RacePageView(studio: studio, plan: plan, goalId: race.id)
                } label: { Label(String(localized: "Your race"), systemImage: "flag.checkered") }
            }
            NavigationLink {
                StudioAuditView(plan: plan, audit: studio.audit(plan, limits: limits), experience: studio.profile.experience)
            } label: { Label(StudioWarmText.auditTitle, systemImage: "checklist") }
            NavigationLink {
                StudioForecastPage(studio: studio, plan: plan)
            } label: { Label(StudioWarmText.forecastTitle, systemImage: "chart.line.uptrend.xyaxis") }
            NavigationLink {
                StudioAthleteProfileView(profile: plan.setup.effectiveProfile(studio.profile),
                                         detailed: plan.setup.detailed,
                                         exerciseName: studio.exerciseName, setup: plan.setup,
                                         onThreshold: { await studio.load(repo: repo) })
            } label: { Label(String(localized: "What your training shows"), systemImage: "person.text.rectangle") }
            Button { remindersOpen = true } label: { Label(String(localized: "Reminders"), systemImage: "bell") }
            Divider()
            Button(role: .destructive) { confirmRest = true } label: {
                Label(String(localized: "Put plan aside"), systemImage: "pause.circle")
            }
        } label: {
            // White on the photo, the bar's own colour once the photo has gone: never the tab's green.
            Image(systemName: "ellipsis")
                .font(.system(.body, weight: .bold))
                .foregroundStyle(heroGone ? ForgeColor.trainingAccent : ForgeColor.onDarkPhoto)
                .accessibilityLabel(Text(String(localized: "Plan options")))
        }
    }

    // MARK: Changes

    private var now: Int { Int(Date().timeIntervalSince1970) }

    private func days(_ index: Int) -> [(day: String, sessions: [StudioSession])] {
        StudioPlanLogic.days(plan, week: index)
    }

    private func move(_ session: StudioSession, to day: String) {
        guard let moved = StudioPlanLogic.moved(plan, sessionId: session.id, week: selected, to: day, now: now) else { return }
        save(moved)
    }

    /// Validates, then stores. What the validator changed on top of the wearer's edit is said in one line.
    private func save(_ edited: StudioPlan) {
        let (checked, line) = StudioPlanLogic.checked(edited, studio: studio, limits: limits, goals: plan.goals.goals)
        withAnimation(.easeOut(duration: 0.2)) {
            notice = line
        }
        Task {
            guard await studio.update(checked, repo: repo) == false else { return }
            withAnimation(.easeOut(duration: 0.2)) { notice = String(localized: "Could not save. Try again.") }
        }
    }

    /// The start of a strength session from its sheet: its own routine among today's open ones, nil (no button) for any
    /// other day or a routine the logger does not hold.
    private func strengthStart(_ item: Opened) -> (() -> Void)? {
        guard let onStartRoutine,
              let routine = StudioMaterialize.routine(of: item.session, planId: plan.id, week: item.week,
                                                      among: todayRoutines) else { return nil }
        return { onStartRoutine(routine) }
    }
}

/// The forecast as its own page: the form curve to the event and the goal bands under it.
struct StudioForecastPage: View {
    @ObservedObject var studio: StudioController
    let plan: StudioPlan
    @State private var photoGone = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StudioPhotoHeader(photo: plan.goals.goals.first.map(StudioGoalText.photo) ?? "goalPhoto_fitness",
                                  eyebrow: StudioPlanText.title(plan), title: StudioWarmText.forecastTitle, height: 300)
                    .studioPhotoGone($photoGone)
                VStack(alignment: .leading, spacing: 20) {
                    if let forecast = studio.forecast {
                        StudioForecastChart(forecast: forecast,
                                            eventDay: plan.goals.anchorEvent(today: studio.today)?.dueDay, height: 240)
                            .forgeCard()
                        ForEach(forecast.outlooks, id: \.goalId) { outlook in
                            StudioOutlookRow(outlook: outlook, goals: plan.goals.goals)
                        }
                        Text(String(localized: "The curve shows how fresh you are likely to be if you train as planned. It is a model of your load, not a promise; it moves as your real days come in."))
                            .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 240)
                    }
                }
                .padding(16)
                .padding(.top, 8)
            }
        }
        .ignoresSafeArea(edges: .top)
        .background(ForgeColor.canvas.ignoresSafeArea())
        .studioPhotoPage(title: StudioWarmText.forecastTitle, photoGone: photoGone)
        .task { studio.simulate(plan) }
    }
}

/// One goal's outlook: what it is now, the band the plan points to, and how much of the goal's need the plan covers.
struct StudioOutlookRow: View {
    let outlook: StudioGoalOutlook
    let goals: [StudioGoal]

    private var goal: StudioGoal? { goals.first { $0.id == outlook.goalId } }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let goal {
                StudioDeepSymbol(symbol: StudioGoalText.symbol(goal), tint: StudioGoalText.tint(goal).color, size: 40)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(goal.map(StudioGoalText.title) ?? "").font(.system(.callout, weight: .semibold))
                Text(StudioOutlookText.line(outlook))
                    .font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Text(StudioGoalText.coverageWord(outlook.coverage))
                .font(.system(.footnote, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
        }
        .forgeCard()
        .accessibilityElement(children: .combine)
    }
}

#endif
