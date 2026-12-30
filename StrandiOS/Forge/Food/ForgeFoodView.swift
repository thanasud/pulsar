#if os(iOS)
import SwiftUI
import StrandDesign
import StrandCore
import StrandAnalytics
import WhoopStore

/// The redesign's Food page (decision 2026-11-08) in two views since 2026-12-03 (a tester had to scroll past every
/// reading to enter food). Day answers how the day stands and takes entries: the plate, the note as a line, the
/// favourites and the meals, with the add button always in reach. History holds the readings: the last seven days,
/// the note, the nutrients, the plan and the badges.
struct ForgeFoodView: View {
    var onAsk: (String) -> Void = { _ in }
    /// Opens the add sheet once on arrival: Today's Log sheet and the Health card's button.
    var opensAdd = false
    /// Set when the page is the Nutrition tab's root (owner, 2026-11-21): it then wears the tabs' header with the
    /// coach, search and profile, the shown day beside the title. Pushed from elsewhere it keeps its back bar.
    var onProfile: (() -> Void)? = nil

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @EnvironmentObject private var coach: AICoachEngine
    /// The tab's page keeps one model for the app's life (`ForgeFoodModel.tabModel`), so built again it draws the
    /// day it already read at once; a page pushed from elsewhere reads its own.
    @State private var model: ForgeFoodModel

    init(onAsk: @escaping (String) -> Void = { _ in }, opensAdd: Bool = false, onProfile: (() -> Void)? = nil) {
        self.onAsk = onAsk
        self.opensAdd = opensAdd
        self.onProfile = onProfile
        _model = State(initialValue: onProfile != nil ? ForgeFoodModel.tabModel : ForgeFoodModel())
    }
    /// Set once the arrival sheet has been shown, so coming back from a subpage does not open it again.
    @State private var openedAdd = false
    @State private var scrolledPast = false
    /// Whether the page has scrolled under the status bar, which then gets the tabs' backdrop.
    @State private var underClock = false
    /// The day the page last knew as today: the logical day (04:00 roll), as Today's. As the Nutrition tab the page
    /// lives as long as the app, so past 04:00 it would still show yesterday; a page left on today moves on with the
    /// day (`followToday`).
    @State private var knownToday = Repository.logicalDayKey(.now)
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showAdd = false
    /// Food blocks handed over (`FoodBlockInbox`, a queue), opened in the preview one after another.
    @AppStorage(FoodBlockInbox.revisionKey, store: FoodBlockInbox.defaults) private var inboxRevision = 0
    @State private var inboxBlock: PastedText?
    /// The queued text the open inbox preview shows; it leaves the queue when that preview closes.
    @State private var inboxShown: String?
    /// The meal whose plus was tapped; its add sheet puts everything into that meal.
    @State private var addSlot: FoodAddSlot?
    /// The page always opens on the day; the shown date holds for both views.
    @State private var section = Part.day
    enum Part: Hashable { case day, history }
    /// The first-visit setup (owner, 2026-11-09), shown while `FoodProductDataPrefs.setupNeeded`.
    @State private var showSetup = false
    @State private var addAfterSetup = false
    @EnvironmentObject private var router: NavRouter
    /// The one page pushed from Food. A single destination: two `isPresented` destinations on one view let
    /// SwiftUI open the wrong page (a tap on the score opened the nutrients).
    @State private var subpage: Subpage?

    enum Subpage: Hashable { case nutrients, score, plan, badges }
    /// A badge earned since the page last celebrated one.
    @State private var celebrating: FoodBadges.Earned?
    @AppStorage(FoodReminders.invitedKey) private var reminderInvited = false
    @AppStorage(FoodTargets.Keys.mealPictures) private var mealPictures = true
    @State private var planning = false
    @State private var editing: FoodLogEntry?
    @State private var copying: FoodEntryBatch?
    @State private var recipeFrom: FoodEntryBatch?
    /// The meal being kept as a favourite, while its name is asked for.
    @State private var keeping: FoodEntryBatch?
    @State private var askingKeepName = false
    @State private var keepName = ""
    /// A starred food tapped in the favourites bar: its amount sheet, logged straight from there.
    @State private var favouritePick: FoodItem?
    @State private var mealEditor: FoodMealEditor.Target?

    var body: some View {
        ScrollView {
            // Not lazy: a lazy stack re-measured the day for ever after a scroll, and the app stood still.
            VStack(alignment: .leading, spacing: 16) {
                if let onProfile {
                    // No day beside the title: the day row right below already names it, and two readouts of one
                    // fact must not be able to disagree.
                    // The same header as every tab (decision 11); Food data is listed under "All in Nutrition".
                    ForgeLargeHeader(title: "Nutrition", page: .nutrition, day: model.day, onProfile: onProfile)
                    .padding(.horizontal, -16)
                    // Once the page scrolls, the status bar gets the tabs' backdrop; at rest the picture keeps the
                    // top to itself (design critique 2026-11-28: text ran under the clock here only).
                    .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).minY < 0 } action: { underClock = $0 }
                    // A tab hides its bar, so Food data is the row at the end of the Day view. As a second icon row
                    // here it made three header rows before the plate (design critique 2026-11-28).
                } else {
                    ForgeDetailHeader(overline: FoodDayPicker.title(model.day), title: String(localized: "Nutrition"),
                                      scrolledPast: $scrolledPast)
                }
                // The day's own row: arrows, the date with its calendar and a way back to today.
                FoodDayPicker(model: model)
                Picker("View", selection: $section) {
                    Text("Day").tag(Part.day)
                    Text("History").tag(Part.history)
                }
                .pickerStyle(.segmented).labelsHidden()
                // The two views take turns in one place, so a switch fades in instead of cutting.
                ZStack(alignment: .top) {
                    switch section {
                    case .day:
                        LoadingFade(loaded: model.loaded && !showSetup) {
                            PageLoading(what: "Loading the day…", title: "Nutrition", symbol: "fork.knife")
                                .frame(minHeight: 520, alignment: .top)
                        } content: {
                            VStack(alignment: .leading, spacing: 16) { daySection }
                                .animation(NoopMotion.gated(NoopMotion.card, reduced: reduceMotion), value: dayCards)
                                // Another day was chosen and its meals are still being read.
                                .opacity(waitsForDay ? ForgeOpacity.waiting : 1)
                                .allowsHitTesting(!waitsForDay)
                                .animation(NoopMotion.gated(StrandMotion.fade, reduced: reduceMotion), value: waitsForDay)
                        }
                        .transition(.fadeIn)
                    case .history:
                        LoadingFade(loaded: model.loaded) {
                            PageLoading(what: "Loading your history…", title: "Reading your history", symbol: "calendar")
                        } content: {
                            VStack(alignment: .leading, spacing: 16) { historySection }
                        }
                        .transition(.fadeIn)
                    }
                }
                .animation(NoopMotion.gated(StrandMotion.fade, reduced: reduceMotion), value: section)
                // As the tab's root only: pushed from elsewhere the page is one day's food, not the tab.
                if onProfile != nil {
                    foot
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
            .animation(.smooth, value: model.summary?.entries.map(\.id))
            .animation(.smooth, value: model.habit)
            // Short enough to fade out before the compact plate, which must stay readable on the light canvas.
            // The picture scrolls with the page and runs up under the bar; as a background it never sets the width.
            .background(alignment: .top) { FoodHeroPicture(height: 320).padding(.top, -120) }
        }
        .background(ForgeBackground(tab: .nutrition))
        .overlay {
            if onProfile != nil && underClock {
                ForgeStatusBarScrim(tab: .nutrition).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: underClock)
        // Under the add button's inset, so the bar stands above the button instead of over it.
        .forgeUndoBar(model.undo)
        // The button's height and its gap become the page's bottom inset, so the last rows (the favourites on a short
        // day) scroll clear of it and end a gap above it instead of under it (unslop round 2026-12-18).
        .safeAreaInset(edge: .bottom, spacing: NoopMetrics.space3) { if section == .day { dayFoot } }
        // Leaving the tab ends on the day again; a pushed subpage comes back to the view it was opened from.
        .onDisappear { if subpage == nil { section = .day } }
        .forgeDetailBar(title: String(localized: "Nutrition"), showsTitle: scrolledPast)
        .toolbar {
            // Pushed from elsewhere only: as a tab its header has Settings, and the page's own settings stand at its foot.
            if onProfile == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: ForgeRoute.settings(.nutrition)) {
                        Label("Nutrition settings", systemImage: "gearshape").labelStyle(.iconOnly)
                    }
                }
            }
        }
        #if DEBUG
        .onAppear { if CommandLine.arguments.contains("--demo-planner") { planning = true } }
        .onAppear { if CommandLine.arguments.contains("--demo-plan-page") { subpage = .plan } }
        #endif
        .onAppear {
            #if DEBUG
            let args = CommandLine.arguments
            if args.contains("--demo-food-setup") { showSetup = true; return }
            if ["--demo-tab", "--demo-route", "--demo-screen"].contains(where: args.contains) {
                openAddOnArrival()
                return
            }
            #endif
            if FoodProductDataPrefs.setupNeeded, !showSetup {
                showSetup = true
                return
            }
            openAddOnArrival()
        }
        .sensoryFeedback(.success, trigger: model.savedRevision)
        // A meal logged while a fast runs asks once whether it ended the fast; read again after a save or a sheet.
        .forgeFastingQuestion(trigger: "\(model.savedRevision)|\(showAdd)|\(addSlot == nil)|\(favouritePick == nil)|\(inboxBlock == nil)")
        .sensoryFeedback(.selection, trigger: model.day)
        .task {
            followToday()
            await model.load(repo: repo, profile: Repository.analyticsProfile(profile))
        }
        .background { KeptFoodClassifier(model: model, repo: repo) }
        .onChange(of: scenePhase) { _, phase in if phase == .active { followToday() } }
        .onChange(of: model.day) { Task { await model.reload(repo: repo) } }
        .sheet(isPresented: $planning, onDismiss: celebrateNewBadge) { DietPlannerView(model: model).environmentObject(repo) }
        .onChange(of: router.presentFoodAdd) { _, asked in if asked, onProfile != nil { openAskedAdd() } }
        // The tab may be drawn for the first time by the very request that selects it.
        .onAppear { if router.presentFoodAdd, onProfile != nil { openAskedAdd() } }
        .sheet(isPresented: $showAdd, onDismiss: celebrateNewBadge) { FoodAddSheet(model: model).environmentObject(repo) }
        .sheet(item: $inboxBlock, onDismiss: openNextInboxSoon) {
            FoodBlockPreviewSheet(model: model, text: $0.text).environmentObject(repo)
        }
        .onChange(of: inboxRevision, initial: true) { _, _ in openNextInbox() }
        .sheet(item: $addSlot, onDismiss: celebrateNewBadge) { FoodAddSheet(model: model, slot: $0).environmentObject(repo) }
        .onReceive(NotificationCenter.default.publisher(for: FoodDataSettingsView.closed)) { _ in
            reloadGoals()
            celebrateNewBadge()
        }
        .onChange(of: model.calories?.kcal, initial: true) { _, kcal in
            ForgeLastValues.keep(kcal, ForgeLastValues.dayKey(FoodDataSettingsView.goalKey))
        }
        .sheet(isPresented: $showSetup, onDismiss: setupClosed) { FoodSetupSheet() }
        .sheet(item: $editing, onDismiss: celebrateNewBadge) { FoodEntrySheet(entry: $0, model: model).environmentObject(repo) }
        .sheet(item: $copying, onDismiss: celebrateNewBadge) { FoodCopySheet(batch: $0, model: model).environmentObject(repo) }
        .sheet(item: $recipeFrom, onDismiss: celebrateNewBadge) { FoodRecipeSheet(batch: $0, model: model).environmentObject(repo) }
        .sheet(item: $mealEditor, onDismiss: celebrateNewBadge) { FoodMealEditor(model: model, target: $0).environmentObject(repo) }
        .sheet(item: $celebrating, onDismiss: model.markBadgesSeen) { earned in
            FoodBadgeCelebration(earned: earned) { celebrating = nil }
        }
        .onChange(of: model.badges) { celebrateNewBadge() }
        .sheet(item: $favouritePick, onDismiss: celebrateNewBadge) { item in
            FoodPortionSheet(item: item, model: model, lastGrams: model.lastGrams[item.id], add: logFavourite)
        }
        .alert("Save as meal", isPresented: $askingKeepName) {
            TextField("Name", text: $keepName)
            Button("Cancel", role: .cancel) { keeping = nil }
            Button("Keep", action: saveKept)
        } message: {
            Text("Log the whole meal again with one tap from your saved foods and meals.")
        }
        .navigationDestination(item: $subpage) { page in
            switch page {
            case .score:
                FoodScoreView(day: try? model.dayNote?.get(), week: model.weekNote, month: model.monthNote,
                              trend: model.weekTrend, male: model.male == true)
            case .badges:
                if let badges = model.badges { FoodBadgesView(summary: badges) }
            case .plan:
                DietPlanView(model: model, onAsk: onAsk)
            case .nutrients:
                if let week = model.nutrients, let day = model.dayNutrients { FoodNutrientsView(week: week, day: day, model: model) }
            }
        }
    }

    /// Whether the meals on screen still belong to the day shown before.
    private var waitsForDay: Bool { model.summary.map { $0.day != model.day } ?? false }

    /// The cards over the meals that follow the slower reads; one that arrives slides in.
    private var dayCards: [Bool] {
        [model.dayNote != nil, model.plan != nil, model.otherIntake != nil,
         !model.savedMeals.isEmpty || !model.favouriteFoods.isEmpty]
    }

    /// The tab's other pages, in one card. Today's own card already has water and the calories in and out.
    private var foot: some View {
        ForgeGroup {
            if !model.isToday || section == .history {
                footRow(TabRoute.hydration, .water, String(localized: "What you drank, and your goal"))
                ForgeRowDivider()
                footRow(TabRoute.energy, .energyDay, String(localized: "Eaten and burned, hour by hour"))
                ForgeRowDivider()
            }
            // With a diet plan its line at the top of the page opens it.
            if model.plan == nil {
                footRow(ForgeRoute.calorieGoal, .energyPlan, String(localized: "How much to eat for your weight goal"),
                        value: model.calories.map { Int($0.kcal.rounded()).formatted(.number.locale(AppLanguage.activeLocale)) })
                ForgeRowDivider()
            }
            footRow(ForgeRoute.settings(.nutrition), .foodData, ForgeSettingsPage.nutrition.subtitle)
        }
        .buttonStyle(.plain)
        .padding(.top, 16)
    }

    private func footRow<R: Hashable>(_ route: R, _ page: AppPages.ID, _ subtitle: String, value: String? = nil) -> some View {
        NavigationLink(value: route) {
            ForgeRow(systemImage: page.symbol, tint: ForgeColor.nutritionInk, title: AppPages.title(page), subtitle: subtitle,
                     value: value, unit: value == nil ? nil : "kcal")
        }
    }

    /// How the day stands, then everything that is entered or changed.
    @ViewBuilder private var daySection: some View {
        hero
        if model.dayNote != nil { FoodNoteLine(day: model.dayNote, open: openScore) }
        // Without a plan its invitation stands in History alone.
        if model.plan != nil { DietPlanLine(model: model, open: openPlan) }
        DietBurnModelNote(model: model)
        // The day's burn and drinking belong to food (navigation round): one card with two rows, since the Today
        // tiles did not fit side by side at half width (unslop round, 2026-12-19).
        if model.isToday {
            FoodEnergyWaterCard(burned: model.burned)
                .padding(.top, 8)
        }
        if let other = model.otherIntake {
            FoodOtherIntakeNote(kcal: other.kcal, source: other.source)
        }
        if !model.savedMeals.isEmpty || !model.favouriteFoods.isEmpty {
            FoodSectionHeader(title: String(localized: "Saved foods and meals"))
                .padding(.top, 16)
            FoodFavouritesBar(meals: model.savedMeals, foods: model.favouriteFoods,
                              logMeal: logSavedMeal, pickFood: pickFavourite,
                              editMeal: { mealEditor = .edit($0) }, removeMeal: removeSavedMeal)
        }
        let ideas = model.ideas
        if !ideas.isEmpty {
            FoodSectionHeader(title: String(localized: "Ideas for today"))
                .padding(.top, 16)
            FoodIdeasCard(ideas: ideas) { await model.log($0, repo: repo) }
        }
        // The fasting timer beside the meals (Forge wave 2): a plain clock, started and ended here or from Log.
        if model.isToday {
            FoodSectionHeader(title: String(localized: "Fasting"))
                .padding(.top, 16)
            FoodFastingCard(fasting: ForgeFastingModel.shared, undo: model.undo)
        }
        FoodSectionHeader(title: String(localized: "Meals"))
            .padding(.top, 16)
        if let habit = model.habit {
            FoodHabitCard(habit: habit, picture: FoodGroupMotif.forMeal(habit.entries).map { .motif($0) },
                          add: logHabit, dismiss: model.dismissHabit)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
        }
        if let summary = model.summary {
            if summary.entries.isEmpty {
                Text("Search for a food, scan a barcode or just enter the calories.")
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary).padding(.horizontal, 4)
            }
            ForEach(summary.meals) { meal in
                FoodMealCard(meal: meal, picture: mealPictures ? model.picture(for: meal) : nil, onEdit: { editing = $0 }, onCopy: { copying = FoodEntryBatch(entries: $0) },
                             onRecipe: { recipeFrom = FoodEntryBatch(entries: $0) }, onKeep: keep, onDelete: delete,
                             onAdd: { addSlot = .joining(meal) }, potNames: model.potNames,
                             keepableDishes: model.hiddenDishIds, onKeepDish: { recipeFrom = FoodEntryBatch(entries: $0) })
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            let empty = FoodAddSlot.empties(meals: summary.meals, day: model.day)
            if !empty.isEmpty { FoodEmptyMealsCard(slots: empty) { addSlot = $0 } }
        } else {
            ForgePageLoading(cards: 2)
        }
        if model.catalogFailed {
            Text("The food list could not be prepared. Your own foods and quick entries still work.")
                .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary).padding(.horizontal, 4)
        }
    }

    /// What the days add up to.
    @ViewBuilder private var historySection: some View {
        if !model.week.isEmpty {
            // The strip shows the seven days up to the one shown, not the calendar week Training's
            // "This week" means; one word for both read as one thing (design critique 2026-11-28).
            FoodSectionHeader(title: String(localized: "Last 7 days"))
            FoodWeekStrip(week: model.week, shownDay: model.day, calorieGoal: { model.calories(for: $0)?.kcal },
                          macroGoals: { model.macroGoals(for: $0) }, select: openDay)
        }
        if model.dayNote != nil {
            FoodNoteCard(day: model.dayNote, week: model.weekNote, month: model.monthNote, goal: model.goalDay,
                         isToday: model.isToday, streakDays: model.badges?.streakDays ?? 0, open: openScore)
        }
        // A day with nothing logged has no nutrients to show: the card was a column of zeros against
        // every limit (design review 2026-11-28). The Day view's plate already says what the day
        // allows, and its empty meals say how to start.
        if !(model.summary?.entries.isEmpty ?? true) {
            FoodSectionHeader(title: String(localized: "Nutrients"), action: openNutrients)
                .padding(.top, 16)
            FoodNutrientCard(day: model.dayNutrients, pinned: model.pinned, open: openNutrients)
                .id(model.pinRevision)
        }
        DietPlanLine(model: model, open: openPlan)
        if let badges = model.badges {
            FoodBadgesStrip(summary: badges, open: openBadges)
        }
        if !reminderInvited && !FoodReminders.morningOn && model.dayNote != nil {
            FoodReminderInvite(accept: acceptReminders, decline: declineReminders)
                .transition(.opacity)
        }
    }

    /// The plate standing free in the scene with the three macronutrients beside it and the day's energy under it;
    /// compact, so the meals start on the first screen.
    private var hero: some View {
        let plate = FoodPlate(eaten: model.countedKcal, goal: model.calories?.kcal,
                              totals: model.summary?.totals ?? NutrientAmounts(), macroGoals: model.macroGoals, scale: 0.64)
        return VStack(spacing: 16) {
            // The day row above already pages the days; arrows here too made two pagers on one screen
            // (design critique 2026-11-28). A swipe over the plate still turns the day.
            HStack(spacing: 24) {
                if model.summary == nil {
                    // The day is still being read: an empty plate with "0 kcal" would say nothing was eaten.
                    ForgeLinesLoading(lines: 4).padding(.horizontal, 16).frame(minHeight: 140)
                } else {
                    plate
                    FoodPlateLegend(macros: plate.macros)
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 30).onEnded(swipeDay))
            if model.summary != nil {
                FoodDayFigures(eaten: model.countedKcal, calories: model.calories, burned: model.burned, isToday: model.isToday)
            }
            if model.plan != nil, model.phase(for: model.day) != .main {
                Label(FoodText.phase(model.phase(for: model.day)), systemImage: model.phase(for: model.day) == .dietBreak ? "pause.circle.fill" : "flag.checkered")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ForgeColor.chargeInk)
            }
            if let plan = model.plan, plan.effectiveDayShift > 0,
               (1...6).contains(DietTargets.weekTrainingCount(model.day, plan: plan, training: model.training)) {
                Label(model.isTrainingDay(model.day) ? String(localized: "Training day: more carbohydrate") : String(localized: "Rest day"),
                      systemImage: model.isTrainingDay(model.day) ? "dumbbell.fill" : "bed.double.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(model.isTrainingDay(model.day) ? ForgeColor.effortInk : ForgeColor.secondary)
            }
            if let bonus = model.calories?.activeBonusKcal, bonus >= DietActiveDay.shownFromKcal {
                Label("+\(FoodText.kcal(bonus)) kcal for your active day", systemImage: "flame.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ForgeColor.effortInk)
                    .contentTransition(.numericText())
            }
            let sentence = [FoodText.sentence(model.sentence()), model.offPlanSentence() ?? ""]
                .filter { !$0.isEmpty }.joined(separator: " ")
            if !sentence.isEmpty {
                Text(sentence)
                    .font(ForgeFont.body).foregroundStyle(ForgeColor.text)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                    .transition(.opacity)
            }
        }
        .padding(.top, 8)
    }

    /// The Add button with the short notice after copying a meal above it.
    private var dayFoot: some View {
        VStack(spacing: 8) {
            if let note = model.copyNotice {
                Text(note)
                    .font(ForgeFont.caption)
                    .foregroundStyle(ForgeColor.text)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(ForgeColor.card))
                    .transition(.opacity)
            }
            addButton
        }
        .animation(NoopMotion.gated(StrandMotion.fade, reduced: reduceMotion), value: model.copyNotice)
    }

    /// Adding, fixed over the end of the Day view, so nothing has to be scrolled to first (owner, 2026-12-03).
    private var addButton: some View {
        Button(action: openAdd) {
            Label("Add food", systemImage: "plus")
                .font(.system(.headline))
                .foregroundStyle(ForgeColor.onNutritionAccent)
                .padding(.horizontal, 24)
                .frame(minHeight: 48)
                .background(Capsule().fill(ForgeColor.nutritionAccent))
                .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
        }
        .buttonStyle(.plain)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
    }

    private func swipeDay(_ value: DragGesture.Value) {
        guard abs(value.translation.width) > abs(value.translation.height) else { return }
        model.shiftDay(by: value.translation.width < 0 ? 1 : -1)
    }

    /// The Log's "Food" on the tab: the add sheet, or the first-visit setup and then the sheet.
    private func openAskedAdd() {
        router.presentFoodAdd = false
        if FoodProductDataPrefs.setupNeeded || showSetup { addAfterSetup = true } else { showAdd = true }
    }
    private func openAdd() { showAdd = true }
    /// The add sheet a route asked for, once: after the setup when that came first.
    private func openAddOnArrival() {
        guard opensAdd, !openedAdd else { return }
        openedAdd = true
        showAdd = true
    }
    private func setupClosed() {
        UserDefaults.standard.set(true, forKey: FoodProductDataPrefs.setupDoneKey)
        reloadGoals()
        if addAfterSetup { addAfterSetup = false; showAdd = true }
        openAddOnArrival()
        celebrateNewBadge()
    }
    private func logHabit() { Task { await model.logHabit(repo: repo) } }
    /// The next handed-over block, when none is open.
    private func openNextInbox() {
        guard inboxBlock == nil, let text = FoodBlockInbox.peek() else { return }
        inboxShown = text
        inboxBlock = PastedText(text: text)
    }
    /// After a preview closed, its block leaves the queue and the next waiting one opens once the sheet is gone.
    private func openNextInboxSoon() {
        if let shown = inboxShown { FoodBlockInbox.done(shown) }
        inboxShown = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            openNextInbox()
        }
    }
    private func reloadGoals() { Task { await model.reloadGoals(repo: repo, profile: Repository.analyticsProfile(profile)) } }

    /// A page showing today moves to the new today once the date has changed; another day stays where it was put.
    private func followToday() {
        let today = Repository.logicalDayKey(.now)
        guard today != knownToday else { return }
        if model.day == knownToday { model.day = today }
        knownToday = today
    }
    private func openNutrients() { subpage = .nutrients }
    private func openScore() { subpage = .score }
    private func openBadges() { subpage = .badges }
    private func acceptReminders() {
        reminderInvited = true
        Task {
            _ = await FoodReminders.set(FoodReminders.morningKey, on: true)
            _ = await FoodReminders.set(FoodReminders.eveningKey, on: true)
            FoodReminders.refresh(model: model)
        }
    }
    private func declineReminders() { reminderInvited = true }
    /// Something of this page is open; a badge waits until it is closed and is asked for again then.
    private var hasSheet: Bool {
        planning || showAdd || addSlot != nil || showSetup || editing != nil || copying != nil
            || recipeFrom != nil || mealEditor != nil || favouritePick != nil || askingKeepName
    }
    /// The newest badge not celebrated yet. The first time the page sees badges at all (a long log from before
    /// badges existed), they are taken as seen without a celebration, so nobody gets a pile of them at once.
    private func celebrateNewBadge() {
        guard celebrating == nil, !hasSheet, let newest = model.unseenBadges.last else { return }
        if UserDefaults.standard.object(forKey: ForgeFoodModel.seenBadgesKey) == nil {
            model.markBadgesSeen()
            return
        }
        celebrating = newest
    }
    /// The plan page when there is a plan, else straight into the planner.
    private func openPlan() { if model.plan == nil { planning = true } else { subpage = .plan } }
    /// A day tapped in the week strip opens in the Day view.
    private func openDay(_ day: String) {
        model.day = day
        section = .day
    }
    /// Every delete on the page goes through the undo bar (decision 7, 2026-12-17); a whole meal was confirmed first.
    private func delete(_ entries: [FoodLogEntry]) { model.deleteWithUndo(entries, repo: repo) }

    private func keep(_ entries: [FoodLogEntry]) {
        keepName = model.suggestedName(for: entries)
        keeping = FoodEntryBatch(entries: entries)
        askingKeepName = true
    }
    private func saveKept() {
        guard let batch = keeping else { return }
        keeping = nil
        let name = keepName
        Task { _ = await model.saveMeal(name: name, from: batch.entries, repo: repo) }
    }
    private func logSavedMeal(_ meal: FoodSavedMeal) { Task { await model.logSavedMeal(meal, repo: repo) } }
    private func pickFavourite(_ item: FoodItem) { favouritePick = item }
    private func removeSavedMeal(_ meal: FoodSavedMeal) { Task { await model.deleteMeal(meal, repo: repo) } }
    private func logFavourite(_ line: FoodCartLine) {
        Task { _ = await model.log([line], at: model.defaultTime(), meal: nil, repo: repo, coach: nil) }
    }
}

/// Classifies kept foods. It is the only food-page view that holds the coach, so a coach update does not redraw the page.
private struct KeptFoodClassifier: View {
    let model: ForgeFoodModel
    let repo: Repository
    @EnvironmentObject private var coach: AICoachEngine

    var body: some View {
        Color.clear.frame(width: 0, height: 0).allowsHitTesting(false)
            .task { await model.classifyKeptFoods(repo: repo, coach: coach) }
    }
}
#endif
