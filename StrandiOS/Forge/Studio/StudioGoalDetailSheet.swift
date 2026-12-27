#if os(iOS)
import SwiftUI
import StrandDesign
import StrandTraining
import StrandCore

// A goal's details (ui-brief.md §2): only what its kind needs. A race asks distance, day and an optional time; an
// endurance goal its sport; a strength goal up to three lifts; a muscle goal the regions; weight loss a target weight
// in the wearer's unit; a sport goal which sport. Every field is optional except a race's day: the engine plans
// without a target and says so.
//
// Analysis migration required: no.

struct StudioGoalDetailSheet: View {
    @State var goal: StudioGoal
    let exercises: [TrainingExercise]
    /// The days a sport goal is played and how long, kept as fixed sessions of the week (S23).
    @State var played: Set<TrainingWeekday> = []
    @State var playedMinutes = StudioAvailability.defaultSportMinutes
    /// The played days that are matches (round-2 plan E slice 4a).
    @State var matches: Set<TrainingWeekday> = []
    var onSave: (StudioGoal, Set<TrainingWeekday>, Int, Set<TrainingWeekday>) -> Void
    /// Keeps the details and opens the race's own questions (course, start, food); nil leaves the row out.
    var onRaceSetup: ((StudioGoal) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue

    @State private var date = Calendar.current.date(byAdding: .weekOfYear, value: 12, to: Date()) ?? Date()
    @State private var hasTime = false
    @State private var hours = 0
    @State private var minutes = 50

    private static let endurance = StudioGoalDetailLogic.enduranceFamilies

    var body: some View {
        NavigationStack {
            Form { fields.listRowBackground(ForgeColor.card) }
                .scrollContentBackground(.hidden)
                .background(ForgeColor.canvas.ignoresSafeArea())
                // A race's own title carries its distance, which the first row shows and the bar would cut off.
                .navigationTitle(goal.kind == .race ? String(localized: "Race") : StudioGoalText.title(goal))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel")) { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "Done")) { onSave(finished(), played, playedMinutes, matches.intersection(played)); dismiss() }.fontWeight(.semibold)
                    }
                }
                .onAppear(perform: read)
        }
        .tint(ForgeColor.trainingAccent)
    }

    @ViewBuilder private var fields: some View {
        switch goal.kind {
        case .race:
            if goal.multisport != nil { StudioMultisportSection(goal: $goal) }
            Section(String(localized: "Race")) {
                if goal.multisport == nil {
                    Picker(String(localized: "Distance"), selection: distance) {
                        ForEach(StudioGoalDetailLogic.distances(with: goal), id: \.1) { Text($0.0).tag(Optional($0.1)) }
                    }
                    Picker(String(localized: "Sport"), selection: family) {
                        ForEach(StudioGoalDetailLogic.raceFamilies, id: \.self) {
                            Text(StudioKind.name($0)).tag(Optional($0))
                        }
                    }
                }
                DatePicker(String(localized: "Race day"), selection: $date, in: Date()..., displayedComponents: .date)
                Picker(String(localized: "Importance"), selection: tier) {
                    Text(String(localized: "Main race")).tag(Optional(StudioGoal.EventTier.a))
                    Text(String(localized: "Important")).tag(Optional(StudioGoal.EventTier.b))
                    Text(String(localized: "Training race")).tag(Optional(StudioGoal.EventTier.c))
                }
            }
            if let onRaceSetup {
                Section {
                    Button {
                        let goal = finished()
                        onSave(goal, played, playedMinutes, matches.intersection(played))
                        onRaceSetup(goal)
                        dismiss()
                    } label: {
                        Label(String(localized: "Course, start and food"), systemImage: "map").frame(minHeight: 36)
                    }
                } footer: {
                    Text(goal.multisport == nil
                         ? String(localized: "Add your GPX file and see your finishing time right away. You can also do it later.")
                         : String(localized: "One value for each sport and you see your finishing time right away. You can also do it later."))
                }
            }
            Section {
                Toggle(String(localized: "Target time"), isOn: $hasTime)
                if hasTime {
                    Stepper(value: $hours, in: 0...9) { Text(String(localized: "\(hours) h")).monospacedDigit() }
                    Stepper(value: $minutes, in: 0...59) { Text(String(localized: "\(minutes) min")).monospacedDigit() }
                }
            } footer: {
                Text(String(localized: "Without a target the plan trains for your best on the day."))
            }
            StudioOpenWaterSection(goal: $goal)
        case .endurance:
            Section(String(localized: "Sport")) {
                Picker(String(localized: "Sport"), selection: family) {
                    ForEach(Self.endurance, id: \.self) { Text(StudioKind.name($0)).tag(Optional($0)) }
                }
                .pickerStyle(.inline).labelsHidden()
            }
            StudioOpenWaterSection(goal: $goal)
        case .strength:
            Section {
                ForEach(mainLifts, id: \.id) { exercise in
                    Toggle(ExerciseNameText.title(exercise), isOn: lift(exercise.id))
                }
            } header: {
                Text(String(localized: "Lifts to get stronger in"))
            } footer: {
                Text(String(localized: "Up to three. Without a choice the plan uses the main lifts of each movement."))
            }
        case .muscle:
            Section(String(localized: "Where to build")) {
                ForEach(StudioGoalDetailLogic.regions, id: \.self) { region in
                    Toggle(StudioRegionText.name(region), isOn: regionBinding(region))
                }
            }
        case .weightLoss:
            // One target weight for the app (C.P3.1, S49): the weight goal's, read through `WeightGoalSource`; the
            // Studio goal keeps none of its own.
            Section {
                if let target = weightTarget {
                    LabeledContent(String(localized: "Target weight")) {
                        Text(weightText(target)).monospacedDigit()
                    }
                }
                NavigationLink {
                    LongTermGoalSetupView(onDone: readWeightTarget, dismissesItself: true)
                } label: {
                    Text(weightTarget == nil ? String(localized: "Set a target weight")
                                             : String(localized: "Change the target weight"))
                }
            } header: {
                Text(String(localized: "Target weight"))
            } footer: {
                Text(String(localized: "The same target as on the weight page."))
            }
            .onAppear(perform: readWeightTarget)
        case .sport:
            Section(String(localized: "Sport")) {
                Picker(String(localized: "Sport"), selection: sport) {
                    ForEach(StudioGoal.Sport.allCases, id: \.self) { Text(StudioSportText.name($0)).tag(Optional($0)) }
                }
                // A menu, so the days below are in view without scrolling past every sport.
                .pickerStyle(.menu)
            }
            Section {
                // A grid rather than a row, so seven days wrap instead of squeezing at the large text sizes.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 40), spacing: 6)], spacing: 6) {
                    ForEach(TrainingWeekday.allCases, id: \.self) { day in dayChip(day) }
                }
                .padding(.vertical, 4)
                Stepper(value: $playedMinutes, in: StudioGoalDetailLogic.playedMinutesRange, step: StudioGoalDetailLogic.playedMinutesStep) {
                    Text(String(localized: "\(playedMinutes) min each time")).monospacedDigit()
                }
            } header: {
                Text(String(localized: "When do you play?"))
            } footer: {
                Text(played.isEmpty
                     ? String(localized: "Without days your sport does not show in the plan. The plan builds around the days you pick.")
                     : String(localized: "The plan builds around these days and keeps hard sessions away from them."))
            }
            if !played.isEmpty {
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 40), spacing: 6)], spacing: 6) {
                        ForEach(TrainingWeekday.allCases.filter(played.contains), id: \.self) { day in
                            chip(day, on: matches.contains(day)) {
                                StudioGoalDetailLogic.toggleMatch(day, matches: &matches)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text(String(localized: "Which of these days are matches?"))
                } footer: {
                    Text(String(localized: "The day before a match stays light and the day after is for recovery."))
                }
            }
            Section {
                Toggle(String(localized: "Season dates"), isOn: hasSeason)
                if goal.seasonStart != nil {
                    DatePicker(String(localized: "Season starts"), selection: seasonDay(\.seasonStart),
                               displayedComponents: .date)
                    DatePicker(String(localized: "Season ends"), selection: seasonDay(\.seasonEnd),
                               displayedComponents: .date)
                }
            } footer: {
                Text(String(localized: "With dates the plan runs a pre-season before the start and holds strength with one session a week in season."))
            }
        case .health, .mobility, .maintain:
            Section {
                Text(String(localized: "Nothing to set. The plan doses this goal from your week and your data."))
                    .foregroundStyle(ForgeColor.secondary)
            }
        }
    }

    private func dayChip(_ day: TrainingWeekday) -> some View {
        chip(day, on: played.contains(day)) {
            StudioGoalDetailLogic.togglePlayed(day, played: &played, matches: &matches)
        }
    }

    private func chip(_ day: TrainingWeekday, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(StudioWeekdayText.short(day))
                .font(.system(.footnote, weight: on ? .semibold : .regular))
                .frame(maxWidth: .infinity, minHeight: 36)
                .foregroundStyle(on ? ForgeColor.onTrainingAccent : ForgeColor.text)
                .background(Capsule().fill(on ? ForgeColor.trainingAccent : ForgeColor.fill))
                .tapArea(4)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(StudioWeekdayText.name(day))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Bindings

    private var imperial: Bool { UnitSystem(rawValue: unitSystemRaw) == .imperial }

    private var distance: Binding<Double?> {
        Binding { goal.distanceM ?? 10_000 } set: { goal.distanceM = $0 }
    }
    private var family: Binding<PlannedDay.Family?> {
        Binding { goal.family ?? .running } set: { if let f = $0 { StudioGoalDetailLogic.setFamily(&goal, f) } }
    }
    private var tier: Binding<StudioGoal.EventTier?> {
        Binding { goal.tier ?? .a } set: { goal.tier = $0 }
    }
    private var sport: Binding<StudioGoal.Sport?> {
        Binding { goal.sport ?? .football } set: { goal.sport = $0 }
    }
    private var hasSeason: Binding<Bool> {
        Binding { goal.seasonStart != nil } set: { on in StudioGoalDetailLogic.setSeason(&goal, on) }
    }
    private func seasonDay(_ key: WritableKeyPath<StudioGoal, String?>) -> Binding<Date> {
        Binding { goal[keyPath: key].flatMap(StudioDateText.localDate) ?? Date() } set: { date in
            goal[keyPath: key] = Repository.localDayKey(date)
        }
    }
    @State private var weightTarget: Double?
    private func readWeightTarget() {
        weightTarget = StudioGoalDetailLogic.weightTarget(
            goal, goals: CoachGoalStore.shared, dietPlan: UserDefaults.standard.string(forKey: DietPlan.storageKey))
    }

    private func regionBinding(_ r: TrainingBodyRegion) -> Binding<Bool> {
        Binding { goal.regions.contains(r) } set: { on in StudioGoalDetailLogic.setRegion(&goal, r, on) }
    }

    private func lift(_ id: String) -> Binding<Bool> {
        Binding { goal.lifts.contains { $0.exerciseId == id } } set: { on in StudioGoalDetailLogic.setLift(&goal, id, on) }
    }

    /// The catalogue's main compound lifts, the ones a strength goal is measured on.
    private var mainLifts: [TrainingExercise] { StudioGoalDetailLogic.mainLifts(exercises) }

    private func weightText(_ kg: Double) -> String { StudioGoalDetailLogic.weightText(kg, imperial: imperial) }

    // MARK: Reading and writing

    private func read() {
        if let due = goal.dueDay.flatMap(StudioDateText.localDate) { date = due }
        if goal.targetTimeS != nil {
            let time = StudioGoalDetailLogic.targetTime(goal)
            hasTime = time.on; hours = time.hours; minutes = time.minutes
        }
        goal = StudioGoalDetailLogic.opened(goal)
    }

    private func finished() -> StudioGoal {
        StudioGoalDetailLogic.finished(goal, raceDay: Repository.localDayKey(date), hasTime: hasTime, hours: hours,
                                       minutes: minutes)
    }
}

#endif
