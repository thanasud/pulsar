import SwiftUI
import MuscleMap
import StrandDesign
import StrandAnalytics
import StrandCore
import StrandTraining

/// Everything the guided way and the board share: the answers, the plan they build and what the wearer chose on the
/// board. Every change rebuilds the plan through `PlanBuilder.draft`, so the board is always the plan the answers
/// make; nothing is decided here (strength planner, 2026-12-07). The same choices `CorePlans.build` makes for Android:
/// a saved plan the board cannot rebuild and a ready-made programme keep their shape and only swap, every other plan
/// is built from the answers.
@MainActor
final class PlanBuilderState: ObservableObject {
    // The week
    @Published var daysPerWeek = 3 { didSet { rebuild() } }
    @Published var minutes = 60 { didSet { rebuild() } }
    @Published var experience = TrainingExperience.beginner { didSet { rebuild() } }
    @Published var emphasis = TrainingEmphasis.balanced { didSet { rebuild() } }
    @Published var blockWeeks: Int? { didSet { rebuild() } }
    @Published var weightStepKg = TrainingPreferences.weightStep(for: ["barbell"]) { didSet { rebuild() } }
    // The goal and the if-then plan (Q46, Q61)
    @Published var goal = PlanIntent.Goal.stronger {
        didSet { emphasis = PlanIntent.emphasis(for: goal); suggestedEating = PlanIntake.suggestedEating(for: goal) }
    }
    @Published var dueDate: Date?
    @Published var important = false
    @Published var cue: PlanIntent.Cue?
    @Published var place: PlanIntent.Place? { didSet { rebuild() } }
    // The body
    @Published var focus: [TrainingBodyRegion] = [] { didSet { rebuild() } }
    @Published var spare: Set<BodyCare.Part> = [] { didSet { rebuild() } }
    @Published var pins: [PlanPin] = [] { didSet { rebuild() } }
    // Health and eating, written only when the plan is saved. The health answers shape the plan right away
    // (`limits`), so a pregnancy or a known condition shows on the board before anything is stored.
    @Published var knownCondition: Bool? { didSet { rebuild() } }
    @Published var pulseMedication: Bool?
    @Published var lifeState: TrainingSafety.LifeState? { didSet { rebuild() } }
    /// Warning signs the coach heard and the safety record does not hold yet; written only once the wearer says yes.
    @Published private(set) var coachSigns: [TrainingSafety.WarningSign] = []
    @Published var signsConfirmed: Bool? { didSet { rebuild() } }
    /// "Not now" until the wearer picks one (round 2): the eating plan is a second decision, never a side effect.
    @Published var eating: PlanIntake.EatingGoal?
    @Published private(set) var suggestedEating = PlanIntake.EatingGoal.maintain
    // A ready-made programme, or a saved plan the board edits ("Adjust")
    @Published var templateId: String? { didSet { refreshPath(); rebuild() } }
    @Published private(set) var existing: TrainingProgram?
    @Published var makeOwn = false { didSet { rebuild() } }
    // The week around it: the run and walk plans' days, and the days the wearer moved sessions to
    @Published private(set) var endurance: [TrainingWeekday: Bool] = [:]
    @Published var weekdays: [TrainingWeekday]? { didSet { rebuild() } }
    // The coach's brief (K1 to K7): its answers prefill the cards, each critique is the wearer's choice
    @Published private(set) var brief: PlanCoachBrief?
    @Published private(set) var recommended: Set<String> = []

    @Published private(set) var draft: PlanDraft?
    @Published private(set) var path = PlanIntake.path(.init())
    private(set) var exercises: [TrainingExercise] = []
    private var existingRoutines: [TrainingRoutine] = []
    private var known = PlanIntake.Known()
    private var storedSafety = TrainingSafetyPrefs.load()
    private var age: Int?
    private var made: (id: String, step: Double, made: (program: TrainingProgram, routines: [TrainingRoutine]))?
    private var ready = false
    private let today = Repository.localDayKey(Date())

    var intent: PlanIntent {
        PlanIntent(goal: goal, dueDay: dueDate.map(Repository.localDayKey), important: dueDate != nil && important,
                   cue: cue, place: place)
    }

    /// The equipment the plan is built with: the chosen place's, else the wearer's usual selection.
    var equipment: Set<String> {
        if let place {
            return PlanIntake.equipment(
                for: place,
                profiles: EquipmentProfiles.decode(UserDefaults.standard.string(forKey: EquipmentProfiles.settingsKey)))
        }
        return TrainingPreferences.availableEquipment
    }

    /// The safety record with the health card's answers laid over it: what will be stored on saving.
    var safety: TrainingSafety.Settings {
        var s = storedSafety
        if let v = knownCondition { s.knownCondition = v }
        if let v = pulseMedication { s.pulseMedication = v }
        if let v = lifeState, v != s.lifeState {
            s.lifeState = v
            s.lifeStateSince = v == .none ? nil : today
        }
        if signsConfirmed == true {
            for sign in coachSigns where !s.warningSigns.contains(sign) {
                s.warningSigns.append(sign)
                s.warningSince = s.warningSince ?? today
            }
        }
        return s
    }

    /// What the safety layer holds back (`PlanSafety`), the same mapping Android builds through.
    var limits: PlanLimits {
        PlanSafety.limits(TrainingSafety.constraints(safety, TrainingSafety.Inputs(age: age)))
    }

    /// The programmes the goal card offers: those the safety layer holds back are left out.
    var templates: [TrainingProgramCatalog.Template] {
        TrainingProgramCatalog.templates(exercises: exercises).filter { PlanSafety.offers($0, limits: limits) }
    }

    var template: TrainingProgramCatalog.Template? {
        templateId.flatMap { id in TrainingProgramCatalog.templates(exercises: exercises).first { $0.id == id } }
    }

    /// A ready-made programme, or a saved plan the board cannot build again: it keeps its shape and only swaps.
    var keepsShape: Bool {
        if templateId != nil { return true }
        guard let existing else { return false }
        return !makeOwn && !PlanBoardMemory.rebuilds(existing)
    }

    /// Whether the days of the board can be moved by hand: only a plan built from the answers takes `weekdays`.
    var movesDays: Bool { !keepsShape }

    var request: PlanRequest {
        var r = PlanRequest(daysPerWeek: daysPerWeek, equipment: equipment, experience: experience,
                            emphasis: emphasis, minutesPerSession: minutes, weightStepKg: weightStepKg)
        r.block = blockWeeks.map { TrainingProgramBlock(weeks: $0) }
        r.intent = intent
        r.focus = focus
        r.spare = spare
        r.limits = limits
        r.endurance = endurance
        r.weekdays = weekdays
        if let existing { r.title = existing.title }
        if let brief {
            // Only what the cards cannot say: the exercises the wearer wished for or wants to avoid, and the
            // exercise critiques. A swap on the board beats a wish for the same slot.
            var base = r
            base.pins = []
            let shaped = brief.request(over: base, library: exercises, recommended: recommended)
            r.avoided = shaped.avoided
            r.pins = shaped.pins.filter { wish in
                !pins.contains { $0.pattern == wish.pattern && $0.occurrence == wish.occurrence }
            } + pins
        } else {
            r.pins = pins
        }
        return r
    }

    /// Reads what the app already knows, sets the path and the prefill, and builds the first plan. With `adjusting`
    /// the board opens on that saved plan, with the answers it was made from.
    func start(exercises: [TrainingExercise], sessionDays: [String],
               adjusting: (program: TrainingProgram, routines: [TrainingRoutine])? = nil) {
        guard !ready else { return }
        self.exercises = exercises
        storedSafety = TrainingSafetyPrefs.load()
        let profileAge = Int(ProfileStore.persistedAnalyticsProfile.age)
        age = profileAge > 0 ? profileAge : nil
        let coachBrief = CoachFeaturePrefs.isEnabled ? Self.storedBrief() : nil
        let suggestion = coachBrief?.healthSuggestion(over: storedSafety, today: today)
        known = PlanIntake.Known(
            experience: ExperienceCheck.suggest(sessionDays: sessionDays, today: today),
            typicalDays: PlanIntake.typicalDays(sessionDays: sessionDays, today: today),
            equipmentKnown: !TrainingPreferences.availableEquipment.isEmpty,
            healthAnswered: storedSafety.knownCondition != nil && suggestion == nil,
            hasEatingPlan: DietPlan.decode(UserDefaults.standard.string(forKey: DietPlan.storageKey)) != nil)
        refreshPath()
        daysPerWeek = path.prefill.daysPerWeek
        minutes = path.prefill.minutes
        experience = path.prefill.experience
        knownCondition = storedSafety.knownCondition
        pulseMedication = storedSafety.pulseMedication
        spare = Set(BodyCare.active(BodyCare.decode(UserDefaults.standard.string(forKey: BodyCare.settingsKey)),
                                    today: today).map(\.part))
        if let adjusting {
            open(adjusting.program, routines: adjusting.routines)
        } else if let coachBrief {
            apply(coachBrief)
        }
        ready = true
        rebuild()
    }

    /// The saved plan's answers on the board (`PlanBoardMemory`).
    private func open(_ program: TrainingProgram, routines: [TrainingRoutine]) {
        existing = program
        existingRoutines = routines
        let r = PlanBoardMemory.request(for: program, spare: spare, equipment: equipment, fallbackStepKg: weightStepKg)
        if let intent = program.targets.intent {
            goal = intent.goal
            place = intent.place
            cue = intent.cue
            dueDate = intent.dueDay.flatMap(TrainingBlockState.date)
            important = intent.important
        }
        daysPerWeek = r.daysPerWeek
        minutes = r.minutesPerSession
        experience = r.experience
        emphasis = r.emphasis
        weightStepKg = r.weightStepKg
        focus = r.focus
        pins = r.pins
        weekdays = r.weekdays
        blockWeeks = program.block?.weeks
        templateId = program.origin.board?.templateId
    }

    /// The coach's brief over the cards: its answers as the prefill, its health answers as suggestions the health
    /// card shows for the wearer to confirm.
    func apply(_ brief: PlanCoachBrief) {
        self.brief = brief
        if let goal = brief.goal { self.goal = goal }
        if let days = brief.daysPerWeek { daysPerWeek = min(6, max(2, days)) }
        if let minutes = brief.minutes { self.minutes = min(120, max(20, minutes)) }
        if let place = brief.place { self.place = place }
        if let experience = brief.experience { self.experience = experience }
        if let emphasis = brief.emphasis { self.emphasis = emphasis }
        if !brief.focus.isEmpty { focus = brief.focus }
        spare.formUnion(brief.spare)
        if let suggested = brief.healthSuggestion(over: storedSafety, today: today) {
            if knownCondition == nil { knownCondition = suggested.knownCondition }
            if pulseMedication == nil { pulseMedication = suggested.pulseMedication }
            if suggested.lifeState != storedSafety.lifeState { lifeState = suggested.lifeState }
            coachSigns = suggested.warningSigns.filter { !storedSafety.warningSigns.contains($0) }
        }
        if !coachSigns.isEmpty || suggestedHealth { known.healthAnswered = false; refreshPath() }
        rebuild()
    }

    private var suggestedHealth: Bool { brief?.healthSuggestion(over: storedSafety, today: today) != nil }

    /// Reads the brief again after the coach was asked from the board; a new one prefills the cards.
    func reloadBrief() {
        guard let fresh = Self.storedBrief(), fresh != brief else { return }
        recommended = []
        apply(fresh)
    }

    static func storedBrief() -> PlanCoachBrief? {
        PlanCoachBrief.decode(UserDefaults.standard.string(forKey: PlanCoachBrief.storageKey))
    }

    /// The wearer's answer to one of the coach's critiques: their own wish, or the coach's recommendation. The lever
    /// it is about takes that value, so the chip on the board shows what the plan is built with.
    func choose(_ critique: PlanCoachBrief.Critique, recommendation: Bool) {
        if recommendation { recommended.insert(critique.id) } else { recommended.remove(critique.id) }
        let value = recommendation ? critique.recommendedValue : critique.wishValue
        switch critique.lever {
        case .goal: if let g = value.flatMap(PlanIntent.Goal.init(rawValue:)) { goal = g }
        case .days: if let n = value.flatMap(Int.init) { daysPerWeek = min(6, max(2, n)) }
        case .minutes: if let n = value.flatMap(Int.init) { minutes = min(120, max(20, n)) }
        case .place: if let p = value.flatMap(PlanIntent.Place.init(rawValue:)) { place = p }
        case .experience: if let e = value.flatMap(TrainingExperience.init(rawValue:)) { experience = e }
        case .emphasis: if let e = value.flatMap(TrainingEmphasis.init(rawValue:)) { emphasis = e }
        case .focus:
            focus = (value ?? "").split(separator: ",").compactMap {
                TrainingBodyRegion(rawValue: $0.trimmingCharacters(in: .whitespaces))
            }
        case .exercise: rebuild()
        }
    }

    /// The run and walk plans' days this week (`PlanEndurance`), which the planner keeps leg days away from.
    func setEndurance(_ days: [TrainingWeekday: Bool]) {
        guard days != endurance else { return }
        endurance = days
        rebuild()
    }

    private func refreshPath() {
        path = PlanIntake.path(known, fromTemplate: templateId != nil)
    }

    /// The ready-made programme, or the saved plan, becomes the wearer's own: built from the answers from now on.
    /// The board says so first (`PlanIntake.turnsIntoOwnPlan`).
    func makeItOwn() {
        if existing != nil {
            if let days = existing?.targets.sessionsPerWeek { daysPerWeek = days }
            weekdays = nil
            // The programme it came from no longer shapes it: without this the board kept rebuilding the programme.
            templateId = nil
            makeOwn = true
        } else if let template {
            daysPerWeek = min(6, max(2, template.daysPerWeek))
            templateId = nil
        }
    }

    func rebuild() {
        guard ready else { return }
        let request = self.request
        let now = Int(Date().timeIntervalSince1970)
        let next: PlanDraft
        if let existing, !makeOwn, !PlanBoardMemory.rebuilds(existing) {
            next = PlanBuilder.draft(template: (existing, existingRoutines), request: request, exercises: exercises)
        } else if let template {
            if made?.id != template.id || made?.step != request.weightStepKg {
                made = (template.id, request.weightStepKg, template.make(now, request.weightStepKg))
            }
            next = PlanBuilder.draft(template: made!.made, request: request, exercises: exercises)
        } else {
            next = PlanBuilder.draft(request, exercises: exercises, now: now)
        }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { draft = next }
    }

    func toggle(_ region: TrainingBodyRegion) {
        if let i = focus.firstIndex(of: region) { focus.remove(at: i) } else { focus.append(region) }
    }

    func toggle(_ spot: BodyCare.Part) {
        if spare.contains(spot) { spare.remove(spot) } else { spare.insert(spot) }
    }

    /// The wearer chose `exerciseId` for the slot an entry fills; every later rebuild keeps it.
    func choose(_ exerciseId: String, for entry: RoutineExercise) {
        guard let slot = draft?.slots[entry.id] else { return }
        pins = PlanPin.setting(PlanPin(pattern: slot.pattern, occurrence: slot.occurrence, exerciseId: exerciseId),
                               in: pins)
    }

    /// Moves one session to another day for good; a session already on that day takes the freed one
    /// (`PlanBuilder.moving`, the same rule Android's board follows).
    func move(_ routineId: UUID, to day: TrainingWeekday) {
        guard movesDays, let from = draft?.program.schedule.first(where: { $0.value.contains(routineId) })?.key,
              let days = PlanBuilder.moving(request, from: from, to: day) else { return }
        weekdays = days
    }

    /// What is saved with the plan so "Adjust" can open it on the board again.
    var memory: PlanBoardMemory? {
        guard let draft else { return nil }
        return PlanBoardMemory.of(request, draft: draft,
                                  templateId: existing == nil || makeOwn ? templateId : existing?.origin.board?.templateId,
                                  coachMessage: brief?.message ?? existing?.origin.board?.coachMessage)
    }

    /// The saved plan this board edits, with its sessions, for `PlanBuilder.replacing`.
    var adjusted: (program: TrainingProgram, routines: [TrainingRoutine])? {
        existing.map { (makeOwn ? PlanBoardMemory.madeOwn($0) : $0, existingRoutines) }
    }

    var exerciseCount: Int { draft?.routines.reduce(0) { $0 + $1.exercises.count } ?? 0 }
}

// MARK: - The guided way

/// The colours of the guided way. Each card has its own, so the way reads as a row of distinct steps; each goal,
/// place and eating goal has its own too, so a choice is recognised by colour before it is read. The one action
/// colour (Next, Save) stays the training accent.
enum PlanTint {
    static var accent: Color { TrainingMuscleMapAppearance.accent }

    static func card(_ card: PlanIntake.Card) -> Color {
        switch card {
        case .goal: return accent
        case .week: return StrandPalette.metricCyan
        case .place: return StrandPalette.chargeColor
        case .body: return StrandPalette.metricPurple
        case .health: return StrandPalette.metricRose
        case .nutrition: return StrandPalette.metricAmber
        }
    }

    static func goal(_ goal: PlanIntent.Goal) -> Color {
        switch goal {
        case .stronger: return accent
        case .muscle: return StrandPalette.metricRose
        case .healthy: return StrandPalette.chargeColor
        case .sport: return StrandPalette.metricCyan
        case .everyday: return StrandPalette.metricAmber
        }
    }

    static func place(_ place: PlanIntent.Place) -> Color {
        switch place {
        case .gym: return accent
        case .home: return StrandPalette.metricAmber
        case .outside: return StrandPalette.chargeColor
        }
    }

    static func eating(_ goal: PlanIntake.EatingGoal) -> Color {
        switch goal {
        case .lose: return StrandPalette.metricCyan
        case .maintain: return StrandPalette.chargeColor
        case .gain: return StrandPalette.metricAmber
        case .recomp: return StrandPalette.metricPurple
        }
    }

    /// A sore spot is marked in the warning colour, apart from the muscles that should grow.
    static var hurt: Color { StrandPalette.statusCritical }
}

/// A symbol in a lit orb: a soft glow of the card's colour behind a filled circle. The Forge scene in small.
struct PlanOrb: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 64

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [tint.opacity(0.45), tint.opacity(0)], center: .center,
                                     startRadius: size * 0.3, endRadius: size * 0.9))
                .frame(width: size * 1.8, height: size * 1.8)
            Circle()
                .fill(LinearGradient(colors: [tint, tint.opacity(0.72)], startPoint: .topLeading,
                                     endPoint: .bottomTrailing))
                .frame(width: size, height: size)
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(StrandPalette.onDarkPrimary)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// One card of the guided way, full width: a lit picture, which step it is, one question in big type, one line,
/// then big choices in the card's colour.
struct PlanIntakeCard: View {
    let card: PlanIntake.Card
    var index = 0
    var count = 1
    @ObservedObject var state: PlanBuilderState

    private var tint: Color { PlanTint.card(card) }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space6) {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                HStack(spacing: NoopMetrics.space3) {
                    PlanOrb(symbol: PlanBoardText.symbol(card), tint: tint, size: 44)
                    Text(PlanBoardText.stepOf(index + 1, count).uppercased())
                        .font(StrandFont.caption.weight(.bold)).tracking(1.2)
                        .foregroundStyle(tint)
                }
                VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                    Text(PlanBoardText.title(card))
                        .font(.system(.largeTitle, design: .rounded).weight(.bold))
                        .foregroundStyle(StrandPalette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(PlanBoardText.line(card))
                        .font(StrandFont.body).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            content
        }
    }

    @ViewBuilder private var content: some View {
        switch card {
        case .goal: PlanGoalChoices(state: state)
        case .week: PlanWeekChoices(state: state, tint: tint)
        case .place: PlanPlaceChoices(state: state)
        case .body: PlanBodyChoices(state: state, tint: tint)
        case .health: PlanHealthChoices(state: state, tint: tint)
        case .nutrition: PlanEatingChoices(state: state)
        }
    }
}

/// A big choice tile in its own colour: the symbol in a small orb, the word below, a check when chosen. Chosen,
/// the tile fills with a wash of its colour. The one shape every card uses for picking.
struct PlanChoiceTile: View {
    let symbol: String
    let title: String
    var caption: String? = nil
    var tint: Color = PlanTint.accent
    /// One line, icon beside the words: for yes and no and other short answers that need no big tile.
    var compact = false
    /// A compact tile in a grid row takes the height of the tallest tile beside it, so a title of two lines does not
    /// make its neighbour shorter.
    var fillsRow = false
    let chosen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if compact {
                    // No check here: the tile is small, and its fill already says it is chosen.
                    HStack(spacing: NoopMetrics.space3) {
                        icon(size: 32)
                        label
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, minHeight: 32, maxHeight: fillsRow ? .infinity : nil, alignment: .leading)
                } else {
                    VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                        HStack(alignment: .top) {
                            icon(size: 44)
                            Spacer(minLength: 0)
                            check
                        }
                        Spacer(minLength: NoopMetrics.space4)
                        label
                    }
                    .frame(maxWidth: .infinity, minHeight: 112, maxHeight: .infinity, alignment: .leading)
                }
            }
            .padding(NoopMetrics.space4)
            .background(background)
            .scaleEffect(chosen ? 1 : 0.985)
            .animation(.spring(response: 0.35, dampingFraction: 0.7), value: chosen)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .sensoryFeedbackCompat(chosen)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 20, style: .continuous) }

    @ViewBuilder private var background: some View {
        if chosen {
            shape.fill(LinearGradient(colors: [tint.opacity(0.42), tint.opacity(0.16)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
        } else {
            shape.fill(StrandPalette.surfaceRaised)
        }
    }

    private func icon(size: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(chosen ? .white : tint)
            .frame(width: size, height: size)
            .background(Circle().fill(chosen ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(tint.opacity(0.16))))
    }

    @ViewBuilder private var check: some View {
        Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(chosen ? tint : StrandPalette.textTertiary.opacity(0.5))
            .accessibilityHidden(true)
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space1) {
            Text(title)
                .font(.system(.headline, design: .rounded))
                .foregroundStyle(StrandPalette.textPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if let caption {
                Text(caption).font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A row of values on one capsule track, the chosen one under a pill that slides to it.
struct PlanTrack<Value: Hashable>: View {
    let values: [Value]
    @Binding var selection: Value
    var tint: Color = PlanTint.accent
    var large = false
    let title: (Value) -> String
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 0) {
            ForEach(values, id: \.self) { value in
                let on = value == selection
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { selection = value }
                } label: {
                    Text(verbatim: title(value))
                        .font(large ? .system(.title2, design: .rounded).weight(.bold).monospacedDigit()
                                    : .system(.subheadline, design: .rounded).weight(.semibold).monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(on ? .white : StrandPalette.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: large ? 56 : 40)
                        .background {
                            if on {
                                Capsule().fill(tint.gradient).matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(NoopMetrics.space1)
        .background(StrandPalette.surfaceRaised, in: Capsule())
        .sensoryFeedbackCompat(selection.hashValue)
    }
}

/// A small heading over a group of choices, in the card's colour.
private struct PlanSectionTitle: View {
    let text: String
    var symbol: String? = nil
    var tint: Color = PlanTint.accent

    var body: some View {
        HStack(spacing: NoopMetrics.space2) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint)
            }
            Text(text)
                .font(.system(.title3, design: .rounded).weight(.semibold))
                .foregroundStyle(StrandPalette.textPrimary)
                .contentTransition(.numericText())
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Tiles two to a row, every tile as tall as the tallest of its row (the Android board's `TileGrid`): a title of
/// two lines or a caption no longer makes one tile of the row taller than its neighbour.
struct PlanTileGrid<Tile: View>: View {
    let tiles: [Tile]
    init(_ tiles: [Tile]) { self.tiles = tiles }

    var body: some View {
        Grid(horizontalSpacing: NoopMetrics.space3, verticalSpacing: NoopMetrics.space3) {
            ForEach(Array(stride(from: 0, to: tiles.count, by: 2)), id: \.self) { first in
                GridRow {
                    tiles[first]
                    if first + 1 < tiles.count { tiles[first + 1] } else { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                }
            }
        }
    }
}

struct PlanGoalChoices: View {
    @ObservedObject var state: PlanBuilderState
    @State private var pickingTemplate = false

    /// The five goals and, as the sixth tile, a published programme (round 3): picking one skips the week card.
    private var goalTiles: [PlanChoiceTile] {
        PlanIntent.Goal.allCases.map { goal in
            PlanChoiceTile(symbol: PlanBoardText.symbol(goal), title: PlanIntentText.goal(goal),
                           tint: PlanTint.goal(goal), chosen: state.goal == goal && state.templateId == nil) {
                state.goal = goal
                state.templateId = nil
            }
        } + [PlanChoiceTile(symbol: "books.vertical.fill",
                            title: state.template.map { PlanBoardText.session($0.title) } ?? PlanBoardText.provenSystem,
                            caption: state.template == nil ? PlanBoardText.provenSystemCaption : nil,
                            tint: StrandPalette.metricPurple, chosen: state.templateId != nil) {
            pickingTemplate = true
        }]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space6) {
            PlanTileGrid(goalTiles)
            if state.path.asksExperience {
                VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                    PlanSectionTitle(text: PlanBoardText.experienceTitle, symbol: "clock.arrow.circlepath",
                                     tint: PlanTint.accent)
                    PlanExperienceTiles(state: state)
                    Label(PlanBoardText.importHint, systemImage: "square.and.arrow.down")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .sheet(isPresented: $pickingTemplate) {
            PlanTemplatePicker(state: state).presentationDetents([.medium, .large]).solidSheet()
        }
    }
}

/// How long the wearer has trained, as three tiles: asked on the goal card when there is no log to read it from.
struct PlanExperienceTiles: View {
    @ObservedObject var state: PlanBuilderState
    var body: some View {
        HStack(spacing: NoopMetrics.space3) {
            ForEach([TrainingExperience.beginner, .intermediate, .advanced], id: \.self) { e in
                PlanChoiceTile(symbol: e == .beginner ? "leaf.fill" : e == .intermediate ? "flame.fill" : "crown.fill",
                               title: PlanBoardText.experience(e), tint: PlanTint.accent, compact: true,
                               chosen: state.experience == e) { state.experience = e }
            }
        }
    }
}

/// The published programmes the safety layer allows, each with the equipment it needs that the wearer lacks.
struct PlanTemplatePicker: View {
    @ObservedObject var state: PlanBuilderState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(state.templates) { template in
                        Button {
                            state.templateId = template.id
                            dismiss()
                        } label: { row(template) }
                    }
                } footer: { Text(PlanBoardText.templatesNote) }
                if state.templateId != nil {
                    Section {
                        Button(PlanBoardText.dropTemplate) {
                            state.templateId = nil
                            dismiss()
                        }
                    }
                }
            }
            .forgeListBackground()
            .navigationTitle(PlanBoardText.templatesTitle)
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button(TrainingFlagshipText.cancel) { dismiss() } } }
        }
    }

    private func row(_ template: TrainingProgramCatalog.Template) -> some View {
        HStack(alignment: .top, spacing: NoopMetrics.space3) {
            VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                Text(LocalizedStringKey(template.title)).font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(LocalizedStringKey(template.summary)).font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                HStack(spacing: NoopMetrics.space2) {
                    Text(PlanBoardText.daysAWeek(template.daysPerWeek))
                    if let name = template.origin.name { Text("·"); Text(name) }
                }
                .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                let missing = template.missingEquipment(available: state.equipment)
                if !missing.isEmpty {
                    Text(PlanBoardText.needs(missing.joined(separator: ", ")))
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.statusWarningForeground)
                }
            }
            Spacer(minLength: 0)
            if state.templateId == template.id {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(PlanTint.accent)
            }
        }
        .padding(.vertical, NoopMetrics.space1)
    }
}

struct PlanWeekChoices: View {
    @ObservedObject var state: PlanBuilderState
    var tint: Color = PlanTint.accent
    private static let minuteSteps = [20, 30, 45, 60, 75, 90, 120]

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space6) {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                PlanSectionTitle(text: PlanBoardText.daysAWeek(state.daysPerWeek), symbol: "calendar", tint: tint)
                PlanTrack(values: Array(2...6), selection: $state.daysPerWeek, tint: tint, large: true) { String($0) }
                let shape = PlanBuilder.weekShape(daysPerWeek: state.daysPerWeek, emphasis: state.emphasis)
                TrainingWeekStrip(days: Set(shape.map(\.weekday)), titles: shape.map { PlanBoardText.session($0.title) },
                                  tint: tint, filled: true)
                    .animation(.spring(response: 0.4, dampingFraction: 0.8), value: state.daysPerWeek)
            }
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                PlanSectionTitle(text: PlanBoardText.minutesEach(state.minutes), symbol: "clock", tint: tint)
                PlanTrack(values: Self.minuteSteps, selection: $state.minutes, tint: tint) { String($0) }
            }
        }
    }
}

struct PlanPlaceChoices: View {
    @ObservedObject var state: PlanBuilderState
    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            ForEach(PlanIntent.Place.allCases, id: \.self) { place in
                PlanChoiceTile(symbol: PlanBoardText.symbol(place), title: PlanBoardText.placeTitle(place),
                               caption: PlanBoardText.placeCaption(place), tint: PlanTint.place(place),
                               chosen: state.place == place) { state.place = place }
            }
            // Round 3: a programme that needs what the place lacks says so here, before the board.
            if let template = state.template {
                let missing = template.missingEquipment(available: state.equipment)
                if !missing.isEmpty {
                    Label(PlanBoardText.missingAtPlace(missing.joined(separator: ", ")),
                          systemImage: "exclamationmark.triangle.fill")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.statusWarningForeground)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// The body card: tap the muscles that should grow, then any spot that hurts. A map, not a list of conditions.
struct PlanBodyChoices: View {
    @ObservedObject var state: PlanBuilderState
    var tint: Color = PlanTint.accent
    @State private var side: BodySide = .front

    /// The side of the figure a region is seen from; nil where both sides show it.
    static func side(showing r: TrainingBodyRegion) -> BodySide? {
        switch r {
        case .back: return .back
        case .chest, .core: return .front
        default: return nil
        }
    }
    @AppStorage("profile.sex") private var profileSex = ""

    private var figure: BodyGender { profileSex == "female" ? .female : .male }

    /// Every muscle of a focused region lit, so the figure shows the choice as a whole region.
    private var lit: [String: Double] {
        var values: [String: Double] = [:]
        for muscle in Muscle.allCases {
            for id in TrainingMuscleMapAppearance.ids(for: muscle)
            where state.focus.contains(TrainingBodyRegion.forMuscle(id)) { values[id] = 1 }
        }
        return values
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space6) {
            VStack(alignment: .leading, spacing: NoopMetrics.space4) {
                PlanSectionTitle(text: PlanBoardText.growPrompt, symbol: "arrow.up.forward", tint: tint)
                ZStack {
                    Ellipse()
                        .fill(RadialGradient(colors: [tint.opacity(0.22), tint.opacity(0)], center: .center,
                                             startRadius: 10, endRadius: 170))
                        .frame(height: 300)
                        .frame(maxWidth: .infinity)
                    MuscleMap.BodyView(gender: figure, side: side, style: TrainingMuscleMapAppearance.style)
                        .heatmap(TrainingMuscleMapAppearance.intensities(lit),
                                 colorScale: HeatmapColorScale(colors: [StrandPalette.hairline, tint.opacity(0.6), tint],
                                                               interpolation: .easeInOut))
                        .showSubGroups()
                        .onMuscleSelected { muscle, _ in
                            guard let id = TrainingMuscleMapAppearance.ids(for: muscle).first else { return }
                            let region = TrainingBodyRegion.forMuscle(id)
                            guard region != .other else { return }
                            state.toggle(region)
                        }
                        .frame(height: 300)
                        .frame(maxWidth: .infinity)
                        .id(side)
                        .transition(.asymmetric(insertion: .scale(scale: 0.92).combined(with: .opacity),
                                                removal: .opacity))
                        .accessibilityHidden(true)
                }
                .overlay(alignment: .bottomTrailing) {
                    PlanTrack(values: [BodySide.front, .back], selection: $side, tint: tint) {
                        $0 == .front ? PlanBoardText.front : PlanBoardText.back
                    }
                    .frame(width: 148)
                }
                // The same choice as words, for VoiceOver and for anyone who would rather tap a name.
                PlanFlowChips(items: TrainingBodyRegion.allCases.filter { $0 != .other },
                          title: { PlanBoardText.region($0) }, chosen: { state.focus.contains($0) }, tint: tint,
                          action: { r in
                              // Turn the figure to where the chosen region shows: the back from behind.
                              if !state.focus.contains(r), let shown = Self.side(showing: r), shown != side {
                                  withAnimation(.snappy) { side = shown }
                              }
                              state.toggle(r)
                          })
            }
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                PlanSectionTitle(text: PlanBoardText.hurtPrompt, symbol: "bandage", tint: PlanTint.hurt)
                PlanFlowChips(items: BodyCare.Part.allCases, title: { PlanBoardText.part($0) },
                          chosen: { state.spare.contains($0) }, tint: PlanTint.hurt, action: { state.toggle($0) })
                Text(PlanBoardText.hurtNote).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The safety layer's own questions, asked once (Q67, Q68). Nothing new is collected here. Whoever the cycle is for
/// (`CycleAudience.asksPregnancy`) is also asked about pregnancy, which shapes the plan; what the coach heard is shown
/// to confirm.
struct PlanHealthChoices: View {
    @ObservedObject var state: PlanBuilderState
    var tint: Color = PlanTint.accent
    /// Nil while the profile's sex was never set, which the profile screens show as male.
    @AppStorage("profile.sex") private var profileSex: String?
    @AppStorage("profile.bodyFormulaSex") private var bodyFormulaSex = ""

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space4) {
            if !state.coachSigns.isEmpty {
                question(PlanBoardText.coachHeard(state.coachSigns.map(TrainingFlagshipText.warningSign)
                                                    .joined(separator: ", ")),
                         caption: PlanBoardText.coachHeardCaption, symbol: "exclamationmark.bubble",
                         value: $state.signsConfirmed)
            }
            question(TrainingFlagshipText.knownCondition, caption: TrainingFlagshipText.knownConditionCaption,
                     symbol: "heart.text.square", value: $state.knownCondition)
            question(TrainingFlagshipText.pulseQuestionTitle, caption: TrainingFlagshipText.pulseCaption,
                     symbol: "pills", value: $state.pulseMedication)
            if CycleAudience.asksPregnancy(sex: profileSex, bodyFormulaSex: bodyFormulaSex) { lifeState }
        }
    }

    private var lifeState: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            PlanSectionTitle(text: PlanBoardText.lifeStateTitle, symbol: "figure.and.child.holdinghands", tint: tint)
            VStack(spacing: NoopMetrics.space2) {
                ForEach([TrainingSafety.LifeState.none, .pregnant, .postpartum], id: \.self) { s in
                    PlanChoiceTile(symbol: s == .none ? "xmark" : s == .pregnant ? "heart.fill" : "figure.and.child.holdinghands",
                                   title: s == .none ? TrainingFlagshipText.no
                                        : s == .pregnant ? TrainingFlagshipText.pregnant : TrainingFlagshipText.afterBirth,
                                   tint: tint, compact: true,
                                   chosen: (state.lifeState ?? state.safety.lifeState) == s) { state.lifeState = s }
                }
            }
            Text(PlanBoardText.lifeStateCaption).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(NoopMetrics.space4)
        .background(StrandPalette.surfaceRaised.opacity(0.5), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func question(_ title: String, caption: String, symbol: String, value: Binding<Bool?>) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            PlanSectionTitle(text: title, symbol: symbol, tint: tint)
            HStack(spacing: NoopMetrics.space3) {
                PlanChoiceTile(symbol: "checkmark", title: TrainingFlagshipText.yes, tint: tint, compact: true,
                               chosen: value.wrappedValue == true) { value.wrappedValue = true }
                PlanChoiceTile(symbol: "xmark", title: TrainingFlagshipText.no, tint: tint, compact: true,
                               chosen: value.wrappedValue == false) { value.wrappedValue = false }
            }
            Text(caption).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(NoopMetrics.space4)
        .background(StrandPalette.surfaceRaised.opacity(0.5), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

struct PlanEatingChoices: View {
    @ObservedObject var state: PlanBuilderState
    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            // One line each, so the whole card, its suggestion and its note, stands above the buttons instead of
            // running under them (walk-through 2026-12-21: the last two lines sat below the fold of step 6).
            PlanTileGrid(PlanIntake.EatingGoal.allCases.map { goal in
                PlanChoiceTile(symbol: PlanBoardText.symbol(goal), title: PlanBoardText.eating(goal),
                               tint: PlanTint.eating(goal), compact: true, fillsRow: true,
                               chosen: state.eating == goal) { state.eating = goal }
            })
            PlanChoiceTile(symbol: "fork.knife", title: PlanBoardText.notNow, tint: StrandPalette.textSecondary,
                           compact: true, chosen: state.eating == nil) { state.eating = nil }
            if state.eating == nil {
                Button { state.eating = state.suggestedEating } label: {
                    Label(PlanBoardText.eatingSuggestion(PlanBoardText.eating(state.suggestedEating)),
                          systemImage: PlanBoardText.symbol(state.suggestedEating))
                        .font(StrandFont.caption.weight(.semibold))
                        .foregroundStyle(PlanTint.eating(state.suggestedEating))
                }
                .buttonStyle(.plain)
            }
            Text(PlanBoardText.eatingNote).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Chips that wrap onto as many lines as they need, filled with their colour when chosen.
struct PlanFlowChips<Item: Hashable>: View {
    let items: [Item]
    let title: (Item) -> String
    let chosen: (Item) -> Bool
    var tint: Color = PlanTint.accent
    let action: (Item) -> Void

    var body: some View {
        PlanFlowLayout(spacing: NoopMetrics.space2) {
            ForEach(items, id: \.self) { item in
                let on = chosen(item)
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { action(item) }
                } label: {
                    HStack(spacing: NoopMetrics.space1) {
                        if on {
                            Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
                                .transition(.scale.combined(with: .opacity))
                        }
                        Text(title(item)).font(.system(.subheadline, design: .rounded).weight(.semibold))
                    }
                    .padding(.horizontal, NoopMetrics.space4).frame(minHeight: 40)
                    .foregroundStyle(on ? .white : StrandPalette.textPrimary)
                    .background(Capsule().fill(on ? AnyShapeStyle(tint.gradient)
                                                  : AnyShapeStyle(StrandPalette.surfaceRaised)))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

struct PlanFlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += line + spacing; line = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}

private extension View {
    @ViewBuilder func sensoryFeedbackCompat<T: Equatable>(_ trigger: T) -> some View {
        if #available(iOS 17.0, macOS 14.0, *) {
            sensoryFeedback(.selection, trigger: trigger)
        } else {
            self
        }
    }
}

// MARK: - The board

/// The plan as a board: one column per training day, an exercise card for each movement with why it is there.
/// Tapping a card offers other exercises for the same movement; the one picked stays through every later change.
struct PlanBoardView: View {
    @ObservedObject var state: PlanBuilderState
    @ObservedObject var model: TrainingHubModel
    @AppStorage(TrainingDetailMode.settingKey) private var modeRaw = ""
    @State private var lever: PlanIntake.Lever?
    @State private var swapping: SwapRequest?
    /// A lever that would turn a programme into the wearer's own plan, waiting for the board's sentence (round 3).
    @State private var confirming: PlanIntake.Lever?
    @State private var dropTarget: TrainingWeekday?

    struct SwapRequest: Identifiable {
        let entry: RoutineExercise
        var id: UUID { entry.id }
    }

    private var detailed: Bool { (TrainingDetailMode(rawValue: modeRaw) ?? .detailed) == .detailed }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space5) {
            if let draft = state.draft, !draft.notes.isEmpty { notes(draft.notes) }
            if let draft = state.draft, !draft.routines.isEmpty { hero(draft) }
            if let brief = state.brief, !brief.critiques.isEmpty { critiques(brief) }
            levers
            if let draft = state.draft, !draft.routines.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: NoopMetrics.space3) {
                        ForEach(weekColumns(draft)) { column in
                            switch column.kind {
                            case .session(let routine, let index):
                                sessionColumn(column.weekday, routine, draft: draft, index: index)
                            case .endurance(let key):
                                if let day = column.weekday { restColumn(day, run: true, key: key) }
                            case .rest:
                                if let day = column.weekday { restColumn(day, run: false, key: false) }
                            }
                        }
                    }
                    .padding(.horizontal, NoopMetrics.space4)
                    .scrollTargetLayoutCompat()
                }
                .scrollTargetBehaviorCompat()
                if state.movesDays {
                    Label(PlanBoardText.moveHint, systemImage: "hand.draw")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                        .padding(.horizontal, NoopMetrics.space4)
                }
            } else if let draft = state.draft, !draft.notes.contains(.stopped) {
                Text(PlanBoardText.noPlan).font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.statusWarningForeground)
                    .padding(.horizontal, NoopMetrics.space4)
            }
        }
        .sheet(item: $lever) { lever in
            NavigationStack {
                ScrollView { PlanLeverEditor(lever: lever, state: state).padding(NoopMetrics.space5) }
                    .forgeScreenBackground()
                    .navigationTitle(PlanBoardText.leverTitle(lever))
                    .toolbar { ToolbarItem(placement: .confirmationAction) {
                        Button(TrainingFlagshipText.markDone) { self.lever = nil } } }
            }
            .presentationDetents([.medium, .large])
            .solidSheet()
        }
        .sheet(item: $swapping) { request in
            PlanBoardSwapSheet(entry: request.entry, state: state, model: model)
                .presentationDetents([.medium, .large])
                .solidSheet()
        }
        .alert(PlanBoardText.ownPlanTitle, isPresented: Binding(
            get: { confirming != nil }, set: { if !$0 { confirming = nil } })) {
            Button(PlanBoardText.ownPlanConfirm) {
                let next = confirming
                confirming = nil
                state.makeItOwn()
                lever = next
            }
            Button(TrainingFlagshipText.cancel, role: .cancel) { confirming = nil }
        } message: {
            Text(PlanBoardText.ownPlanMessage)
        }
    }

    // MARK: Notes and the coach

    /// What the plan was built under (`PlanNote`): the safety layer's holds and a leg day before a key run.
    private func notes(_ notes: [PlanNote]) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            ForEach(notes, id: \.self) { note in
                let tint = note == .stopped ? StrandPalette.statusCritical : StrandPalette.statusWarningForeground
                HStack(alignment: .top, spacing: NoopMetrics.space3) {
                    Image(systemName: PlanBoardText.symbol(note))
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(tint)
                        .frame(width: 24)
                    Text(PlanBoardText.note(note)).font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(NoopMetrics.space4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .padding(.horizontal, NoopMetrics.space4)
    }

    /// One card per point the coach disagreed with (K5): the wish, the recommendation and why, and the wearer picks.
    private func critiques(_ brief: PlanCoachBrief) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            Label(PlanBoardText.coachTitle, systemImage: "bubble.left.and.text.bubble.right.fill")
                .font(StrandFont.caption.weight(.bold)).foregroundStyle(StrandPalette.metricPurple)
            ForEach(brief.critiques) { critique in
                let taken = state.recommended.contains(critique.id)
                VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                    Text(critique.why).font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: NoopMetrics.space2) {
                        PlanChoiceTile(symbol: "person.fill", title: PlanBoardText.myWish, caption: critique.wish,
                                       tint: PlanTint.accent, compact: true, chosen: !taken) {
                            state.choose(critique, recommendation: false)
                        }
                        PlanChoiceTile(symbol: "sparkles", title: PlanBoardText.coachRecommendation,
                                       caption: critique.recommendation, tint: StrandPalette.metricPurple,
                                       compact: true, chosen: taken) {
                            state.choose(critique, recommendation: true)
                        }
                    }
                }
                .padding(NoopMetrics.space4)
                .background(StrandPalette.surfaceRaised.opacity(0.6),
                            in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        }
        .padding(.horizontal, NoopMetrics.space4)
    }

    /// The whole week at a glance: every muscle the plan trains, lit on one figure, above the days it falls on.
    private func hero(_ draft: PlanDraft) -> some View {
        let week = draft.routines.reduce(into: [String: Double]()) { sum, routine in
            for (id, v) in TrainingMuscleProjection.routine(routine, exercises: model.exerciseById) {
                sum[id, default: 0] += v
            }
        }
        let tint = PlanTint.goal(state.goal)
        return VStack(alignment: .leading, spacing: NoopMetrics.space4) {
            HStack(alignment: .center, spacing: NoopMetrics.space4) {
                VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                    // The days are the strip below and the lever above; the head names what the plan is for.
                    Text(PlanBoardText.boardTitle.uppercased())
                        .font(StrandFont.caption.weight(.bold)).tracking(1.2)
                        .foregroundStyle(tint)
                    // A saved plan without a name (an older or imported one) shows its goal instead of nothing.
                    Text(state.template.map { PlanBoardText.session($0.title) }
                         ?? (state.keepsShape && !draft.program.title.trimmingCharacters(in: .whitespaces).isEmpty
                             ? draft.program.title : PlanIntentText.goal(state.goal)))
                        .font(.system(.title2, design: .rounded).weight(.bold))
                        .foregroundStyle(StrandPalette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !state.focus.isEmpty || !state.spare.isEmpty {
                        PlanFlowLayout(spacing: NoopMetrics.space1) {
                            ForEach(state.focus, id: \.self) { r in
                                pill(PlanBoardText.reason(.focus(r)), symbol: "arrow.up.forward", tint: PlanTint.accent)
                            }
                            ForEach(BodyCare.Part.allCases.filter { state.spare.contains($0) }, id: \.self) { s in
                                pill(PlanBoardText.reason(.spares(s)), symbol: "bandage", tint: PlanTint.hurt)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                ZStack {
                    Ellipse()
                        .fill(RadialGradient(colors: [tint.opacity(0.3), tint.opacity(0)], center: .center,
                                             startRadius: 4, endRadius: 80))
                        .frame(width: 160, height: 150)
                    TrainingMusclePicture(values: week, showsBack: true, height: 132)
                }
                .frame(width: 120, height: 132)
            }
            TrainingWeekStrip(days: Set(draft.program.schedule.keys), height: TrainingWeekStrip.compact,
                              tint: tint, filled: true)
        }
        .padding(NoopMetrics.space5)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(colors: [tint.opacity(0.22), StrandPalette.surfaceRaised.opacity(0.7)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)))
        .padding(.horizontal, NoopMetrics.space4)
    }

    private func pill(_ text: String, symbol: String, tint: Color) -> some View {
        Label(text, systemImage: symbol)
            .font(StrandFont.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, NoopMetrics.space2).padding(.vertical, NoopMetrics.space1)
            .background(tint.opacity(0.16), in: Capsule())
    }

    /// The levers as chips, each showing its current answer. Simple shows the five everyone needs, Detailed every
    /// question the old builder asked; a programme shows the body and the days only.
    private var levers: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: NoopMetrics.space2) {
                ForEach(PlanIntake.levers(detailed: detailed, fromTemplate: state.keepsShape), id: \.self) { lever in
                    Button {
                        if state.keepsShape, PlanIntake.turnsIntoOwnPlan(lever) {
                            confirming = lever
                        } else {
                            self.lever = lever
                        }
                    } label: {
                        HStack(spacing: NoopMetrics.space2) {
                            Image(systemName: PlanBoardText.symbol(lever))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(PlanTint.accent)
                                .frame(width: 26, height: 26)
                                .background(PlanTint.accent.opacity(0.16), in: Circle())
                            Text(PlanBoardView.leverValue(lever, state))
                                .font(.system(.subheadline, design: .rounded).weight(.semibold))
                                .foregroundStyle(StrandPalette.textPrimary)
                                .contentTransition(.numericText())
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(StrandPalette.textTertiary)
                        }
                        .padding(.leading, NoopMetrics.space1).padding(.trailing, NoopMetrics.space3)
                        .frame(minHeight: 36)
                        .background(StrandPalette.surfaceRaised, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, NoopMetrics.space4)
        }
    }

    // MARK: The week

    struct WeekColumn: Identifiable {
        enum Kind { case session(TrainingRoutine, Int), endurance(key: Bool), rest }
        /// Nil for a session the saved plan has on no day yet; it stands after the week.
        let weekday: TrainingWeekday?
        let kind: Kind
        var id: String {
            switch kind {
            case .session(let routine, _): return routine.id.uuidString
            default: return "day-\(weekday?.rawValue ?? 0)"
            }
        }
    }

    /// Every day of the week in the wearer's week order (round 3): the sessions, the run and walk days in grey, and
    /// while sessions can be moved, the free days as places to drop one.
    private func weekColumns(_ draft: PlanDraft) -> [WeekColumn] {
        let byId = Dictionary(draft.routines.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [WeekColumn] = []
        var index = 0
        for day in model.plan.weekStartsOn.weekdays {
            let routines = (draft.program.schedule[day] ?? []).compactMap { byId[$0] }
            for routine in routines {
                out.append(WeekColumn(weekday: day, kind: .session(routine, index)))
                index += 1
            }
            guard routines.isEmpty else { continue }
            if let key = state.endurance[day] {
                out.append(WeekColumn(weekday: day, kind: .endurance(key: key)))
            } else if state.movesDays {
                out.append(WeekColumn(weekday: day, kind: .rest))
            }
        }
        // A saved plan whose sessions have no day yet still shows them, after the week, so it can be adjusted.
        let placed = Set(draft.program.schedule.values.flatMap { $0 })
        for routine in draft.routines where !placed.contains(routine.id) {
            out.append(WeekColumn(weekday: nil, kind: .session(routine, index)))
            index += 1
        }
        return out
    }

    /// A day's colour, turning from the goal's colour through its neighbours so the days tell apart at a glance.
    private func dayTint(_ index: Int) -> Color {
        [PlanTint.goal(state.goal), StrandPalette.metricCyan, StrandPalette.metricRose, StrandPalette.chargeColor,
         StrandPalette.metricAmber, StrandPalette.metricPurple][index % 6]
    }

    /// A day without strength: a run or walk day in grey, else a rest day. Both take a session dropped on them.
    private func restColumn(_ day: TrainingWeekday, run: Bool, key: Bool) -> some View {
        let targeted = dropTarget == day
        return VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Text(TrainingFlagshipText.weekdayName(day).uppercased())
                .font(StrandFont.caption.weight(.bold)).tracking(1.2)
                .foregroundStyle(StrandPalette.textSecondary)
            Image(systemName: run ? "figure.run" : "moon.zzz.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(StrandPalette.textTertiary)
                .padding(.vertical, NoopMetrics.space2)
            Text(run ? (key ? PlanBoardText.keyRun : PlanBoardText.run) : PlanBoardText.restDay)
                .font(StrandFont.caption.weight(.semibold)).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if targeted {
                Text(PlanBoardText.dropHere).font(StrandFont.caption.weight(.bold)).foregroundStyle(PlanTint.accent)
            }
        }
        .padding(NoopMetrics.space4)
        .frame(width: 112, alignment: .topLeading)
        .frame(minHeight: 160, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(targeted ? PlanTint.accent.opacity(0.18) : StrandPalette.surfaceRaised.opacity(0.35)))
        .modifier(PlanDayDrop(day: day, state: state, target: $dropTarget))
        .accessibilityElement(children: .combine)
    }

    private func sessionColumn(_ day: TrainingWeekday?, _ routine: TrainingRoutine, draft: PlanDraft,
                               index: Int) -> some View {
        let tint = dayTint(index)
        let targeted = day != nil && dropTarget == day
        return VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            HStack(alignment: .center, spacing: NoopMetrics.space3) {
                VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                    HStack(spacing: NoopMetrics.space2) {
                        Text((day.map(TrainingFlagshipText.weekdayName) ?? String(localized: "No day")).uppercased())
                            .font(StrandFont.caption.weight(.bold)).tracking(1.2)
                            .foregroundStyle(StrandPalette.onDarkPrimary)
                            .padding(.horizontal, NoopMetrics.space2).padding(.vertical, NoopMetrics.space1)
                            .background(Capsule().fill(tint.gradient))
                        if let day, let key = state.endurance[day] {
                            Image(systemName: "figure.run")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(key ? StrandPalette.statusWarningForeground : StrandPalette.textTertiary)
                                .accessibilityLabel(Text(key ? PlanBoardText.keyRun : PlanBoardText.run))
                        }
                    }
                    Text(PlanBoardText.session(routine.title))
                        .font(.system(.title3, design: .rounded).weight(.bold))
                        .foregroundStyle(StrandPalette.textPrimary)
                    Label(PlanBoardText.minutes(SessionEstimate.minutes(routine)), systemImage: "clock")
                        .font(StrandFont.caption.monospacedDigit()).foregroundStyle(StrandPalette.textSecondary)
                }
                Spacer(minLength: NoopMetrics.space2)
                TrainingMusclePicture(values: TrainingMuscleProjection.routine(routine, exercises: model.exerciseById),
                                      showsBack: true, height: CoachPictureSize.small)
            }
            .padding(.bottom, NoopMetrics.space1)
            .contentShape(Rectangle())
            .modifier(PlanDayDrag(routineId: routine.id, enabled: state.movesDays))
            ForEach(routine.exercises) { entry in
                exerciseCard(entry, reason: draft.reasons[entry.id], tint: tint)
                    .transition(.asymmetric(insertion: .scale(scale: 0.9).combined(with: .opacity),
                                            removal: .opacity))
            }
        }
        .padding(NoopMetrics.space4)
        .frame(width: 316, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(colors: [tint.opacity(targeted ? 0.34 : 0.18),
                                              StrandPalette.surfaceRaised.opacity(0.55)],
                                     startPoint: .top, endPoint: .init(x: 0.5, y: 0.35))))
        .modifier(PlanDayDrop(day: day, state: state, target: $dropTarget))
    }

    private func exerciseCard(_ entry: RoutineExercise, reason: PlanReason?, tint: Color) -> some View {
        let exercise = model.exerciseById[entry.exerciseId]
        return Button { swapping = SwapRequest(entry: entry) } label: {
            HStack(spacing: NoopMetrics.space3) {
                if let exercise {
                    TrainingExercisePicture(exercise: exercise, outlined: false)
                }
                VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                    Text(exercise.map { ExerciseNameText.title($0) } ?? entry.exerciseId)
                        .font(.system(.subheadline, design: .rounded).weight(.semibold))
                        .foregroundStyle(StrandPalette.textPrimary)
                        .lineLimit(2).multilineTextAlignment(.leading)
                    Text(PlanBoardText.sets(entry))
                        .font(StrandFont.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(tint)
                    // What the plan asks for and what the wearer did last time, in the wearer's unit.
                    if let target = entry.sets.first(where: { $0.phase == .work })?.targetWeightKg, target > 0 {
                        Text(PlanBoardText.target(TrainingPreferences.formattedWeight(target,
                                                                                      unit: TrainingPreferences.weightUnit)))
                            .font(StrandFont.caption.monospacedDigit()).foregroundStyle(StrandPalette.textSecondary)
                    }
                    if let exercise, let last = model.performanceHistory.lastTime(for: exercise.id) {
                        Text(PlanBoardText.lastTime(TrainingSetText.summary(last, mode: exercise.mode,
                                                                            unilateral: exercise.isUnilateral)))
                            .font(StrandFont.caption.monospacedDigit()).foregroundStyle(StrandPalette.textTertiary)
                            .lineLimit(1)
                    }
                    if let reason {
                        pill(PlanBoardText.reason(reason), symbol: PlanBoardText.symbol(reason),
                             tint: reasonTint(reason))
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(StrandPalette.textSecondary)
                    .frame(width: 28, height: 28)
                    .background(StrandPalette.surfaceRaised, in: Circle())
            }
            .padding(NoopMetrics.space3)
            .background(StrandPalette.surfaceBase.opacity(0.55), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityHint(PlanBoardText.swapHint)
    }

    private func reasonTint(_ reason: PlanReason) -> Color {
        switch reason {
        case .focus: return PlanTint.accent
        case .spares: return PlanTint.hurt
        case .chosen: return StrandPalette.metricCyan
        }
    }
}

/// Hold a session's head and drag it: the payload is the session's id.
private struct PlanDayDrag: ViewModifier {
    let routineId: UUID
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled {
            content.draggable(routineId.uuidString)
        } else {
            content
        }
    }
}

/// A day that takes a dragged session (`PlanBuilderState.move`); it lights while one hovers over it.
private struct PlanDayDrop: ViewModifier {
    let day: TrainingWeekday?
    @ObservedObject var state: PlanBuilderState
    @Binding var target: TrainingWeekday?
    func body(content: Content) -> some View {
        if state.movesDays, let day {
            content.dropDestination(for: String.self) { items, _ in
                guard let raw = items.first, let id = UUID(uuidString: raw) else { return false }
                withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { state.move(id, to: day) }
                target = nil
                return true
            } isTargeted: { on in
                if on { target = day } else if target == day { target = nil }
            }
        } else {
            content
        }
    }
}

/// One lever, opened from its chip on the board: the same controls as its card, plus the Detailed questions.
struct PlanLeverEditor: View {
    let lever: PlanIntake.Lever
    @ObservedObject var state: PlanBuilderState

    var body: some View {
        switch lever {
        case .days, .minutes: PlanWeekChoices(state: state)
        case .goal: PlanGoalChoices(state: state)
        case .place: PlanPlaceChoices(state: state)
        case .body: PlanBodyChoices(state: state)
        case .experience:
            Picker(PlanBoardText.leverTitle(.experience), selection: $state.experience) {
                Text("New to this").tag(TrainingExperience.beginner)
                Text("A while").tag(TrainingExperience.intermediate)
                Text("Years").tag(TrainingExperience.advanced)
            }
            .pickerStyle(.segmented)
        case .emphasis:
            VStack(spacing: NoopMetrics.space3) {
                ForEach(TrainingEmphasis.allCases, id: \.self) { e in
                    PlanChoiceTile(symbol: "scope", title: PlanBoardText.emphasis(e),
                                   chosen: state.emphasis == e) { state.emphasis = e }
                }
                Text("A lean adds to the plan rather than taking anything out.")
                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
            }
        case .block:
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                Toggle("Run for a set number of weeks", isOn: Binding(
                    get: { state.blockWeeks != nil }, set: { state.blockWeeks = $0 ? 8 : nil }))
                if let weeks = state.blockWeeks {
                    Stepper("\(weeks) weeks, the last one lighter", value: Binding(
                        get: { weeks }, set: { state.blockWeeks = $0 }), in: 4...16)
                }
            }
        case .weightStep:
            Stepper(PlanBoardText.weightStep(state.weightStepKg), value: $state.weightStepKg, in: 0.5...5, step: 0.5)
        case .ifThen:
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                Picker("When", selection: $state.cue) {
                    Text("Not yet").tag(PlanIntent.Cue?.none)
                    ForEach(PlanIntent.Cue.allCases, id: \.self) { Text(PlanIntentText.cue($0)).tag(PlanIntent.Cue?.some($0)) }
                }
                if let sentence = PlanIntentText.ifThen(state.intent) {
                    Label(sentence, systemImage: "calendar.badge.clock").font(StrandFont.subhead.weight(.semibold))
                }
                Text(PlanIntentText.ifThenNote).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
            }
        case .date:
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                Toggle("By a date", isOn: Binding(
                    get: { state.dueDate != nil },
                    set: { state.dueDate = $0 ? (Calendar.current.date(byAdding: .month, value: 3, to: Date()) ?? Date()) : nil }))
                if let due = state.dueDate {
                    DatePicker("Date", selection: Binding(get: { due }, set: { state.dueDate = $0 }),
                               in: Date()..., displayedComponents: .date)
                    Toggle("The date matters to me", isOn: $state.important)
                }
                Text("A long-term goal keeps a calm pace. A date that matters makes the plan say more often how it is going.")
                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
            }
        }
    }
}

/// Other exercises for the same movement, from the swap rule the logger already uses; the one picked is kept.
struct PlanBoardSwapSheet: View {
    let entry: RoutineExercise
    @ObservedObject var state: PlanBuilderState
    @ObservedObject var model: TrainingHubModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let current = model.exerciseById[entry.exerciseId] {
                    Section {
                        Button {
                            state.choose(current.id, for: entry)
                            dismiss()
                        } label: { row(current, chosen: true) }
                    } footer: { Text(PlanBoardText.keepNote) }
                    Section(PlanBoardText.otherExercises) {
                        ForEach(ExerciseSwap.suggestions(for: current, library: model.exercises,
                                                         equipment: state.equipment, limit: 8)) { option in
                            Button {
                                state.choose(option.id, for: entry)
                                dismiss()
                            } label: { row(option, chosen: false) }
                        }
                    }
                }
            }
            .forgeListBackground()
            .navigationTitle(PlanBoardText.swapTitle)
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button(TrainingFlagshipText.cancel) { dismiss() } } }
        }
    }

    private func row(_ exercise: TrainingExercise, chosen: Bool) -> some View {
        HStack(spacing: NoopMetrics.space3) {
            TrainingExercisePicture(exercise: exercise)
            Text(ExerciseNameText.title(exercise)).font(StrandFont.subhead.weight(.medium)).foregroundStyle(StrandPalette.textPrimary)
            Spacer()
            if chosen { Image(systemName: "pin.fill").foregroundStyle(TrainingMuscleMapAppearance.accent) }
        }
    }
}

private extension View {
    @ViewBuilder func scrollTargetLayoutCompat() -> some View {
        if #available(iOS 17.0, macOS 14.0, *) { scrollTargetLayout() } else { self }
    }
    @ViewBuilder func scrollTargetBehaviorCompat() -> some View {
        if #available(iOS 17.0, macOS 14.0, *) { scrollTargetBehavior(.viewAligned) } else { self }
    }
}

extension PlanIntake.Lever: Identifiable { public var id: String { rawValue } }

extension PlanBoardView {
    /// A lever's chip: its current answer in words.
    static func leverValue(_ lever: PlanIntake.Lever, _ s: PlanBuilderState) -> String {
        switch lever {
        case .days: return PlanBoardText.daysAWeek(s.daysPerWeek)
        case .minutes: return PlanBoardText.minutes(s.minutes)
        case .goal: return PlanIntentText.goal(s.goal)
        case .place: return s.place.map(PlanBoardText.placeTitle) ?? PlanBoardText.myEquipment
        case .body:
            let n = s.focus.count + s.spare.count
            return n == 0 ? PlanBoardText.bodyLever : PlanBoardText.bodyMarked(n)
        case .experience: return PlanBoardText.experience(s.experience)
        case .emphasis: return PlanBoardText.emphasis(s.emphasis)
        case .block: return s.blockWeeks.map(PlanBoardText.weeks) ?? PlanBoardText.noEnd
        case .weightStep: return PlanBoardText.weightStep(s.weightStepKg)
        case .ifThen: return s.cue.map(PlanIntentText.cue) ?? PlanBoardText.whenLever
        case .date: return s.dueDate.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? PlanBoardText.noDate
        }
    }
}
