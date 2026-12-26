import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// The safety record as the iPhone keeps it (`TrainingSafety.settingsKey`), changed in one place so every change
/// reads the guidance again.
enum TrainingSafetyPrefs {
    static func load(_ d: UserDefaults = .standard) -> TrainingSafety.Settings {
        TrainingSafety.Settings.decode(d.string(forKey: TrainingSafety.settingsKey))
    }

    @MainActor
    static func change(repo: Repository, _ edit: (inout TrainingSafety.Settings) -> Void) {
        var s = load()
        edit(&s)
        UserDefaults.standard.set(s.encoded(), forKey: TrainingSafety.settingsKey)
        Task { await repo.refreshTrainingGuidance() }
    }
}

/// "Not feeling well?" (Q67): the warning signs to tick. Saving any of them pauses advice, step ups and tests until
/// the wearer says it has been checked.
struct TrainingUnwellSheet: View {
    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Set<TrainingSafety.WarningSign> = []

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(TrainingSafety.WarningSign.allCases, id: \.self) { sign in
                        Toggle(TrainingFlagshipText.warningSign(sign), isOn: Binding(
                            get: { picked.contains(sign) },
                            set: { on in if on { picked.insert(sign) } else { picked.remove(sign) } }))
                    }
                } header: {
                    Text(TrainingFlagshipText.unwellPrompt)
                } footer: {
                    Text(TrainingFlagshipText.unwellFooter)
                }
            }
            .navigationTitle(TrainingFlagshipText.unwellTitle)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(TrainingFlagshipText.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(TrainingFlagshipText.save) {
                        let signs = TrainingSafety.WarningSign.allCases.filter(picked.contains)
                        TrainingSafetyPrefs.change(repo: repo) { $0.report(signs, today: Repository.localDayKey(Date())) }
                        dismiss()
                    }
                    .disabled(picked.isEmpty)
                }
            }
        }
    }
}

/// The notes the safety layer asks a surface to show (`TrainingSafety.Constraints`): the doctor note while a warning
/// sign is open, the pregnancy and postpartum signs, the clearance note, the RED-S note and the pulse question.
struct TrainingSafetyNotes: View {
    let constraints: TrainingSafety.Constraints
    @EnvironmentObject private var repo: Repository

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            if constraints.doctorNote {
                note(TrainingFlagshipText.doctorNoteTitle, TrainingFlagshipText.doctorNoteBody,
                     symbol: "cross.case.fill", tint: StrandPalette.statusCritical) {
                    Button(TrainingFlagshipText.clearWarnings) {
                        TrainingSafetyPrefs.change(repo: repo) { $0.clearWarnings() }
                    }
                    .font(StrandFont.subhead.weight(.semibold))
                }
            }
            if constraints.showWarningSigns {
                let postpartum = constraints.reasons.contains(.postpartum)
                note(postpartum ? TrainingFlagshipText.postpartumTitle : TrainingFlagshipText.pregnancyTitle,
                     [TrainingFlagshipText.pregnancyWarningSigns, TrainingFlagshipText.pregnancyHolds,
                      postpartum ? TrainingFlagshipText.postpartumClearance : nil].compactMap { $0 }.joined(separator: " "),
                     symbol: "heart.text.square.fill", tint: StrandPalette.statusWarning) { EmptyView() }
            } else if constraints.clearanceNote {
                note(TrainingFlagshipText.clearanceNote, nil, symbol: "stethoscope", tint: StrandPalette.textSecondary) {
                    EmptyView()
                }
            }
            if constraints.professionalNote {
                note(TrainingFlagshipText.professionalNoteTitle, TrainingFlagshipText.professionalNoteBody,
                     symbol: "leaf.fill", tint: StrandPalette.statusWarning) { EmptyView() }
            }
            if constraints.askPulseMedication {
                note(TrainingFlagshipText.pulseQuestionTitle, TrainingFlagshipText.pulseQuestionBody,
                     symbol: "waveform.path.ecg", tint: StrandPalette.textSecondary) {
                    HStack(spacing: NoopMetrics.space3) {
                        Button(TrainingFlagshipText.yes) { TrainingSafetyPrefs.change(repo: repo) { $0.pulseMedication = true } }
                        Button(TrainingFlagshipText.no) { TrainingSafetyPrefs.change(repo: repo) { $0.pulseMedication = false } }
                    }
                    .font(StrandFont.subhead.weight(.semibold))
                }
            }
        }
    }

    private func note<Actions: View>(_ title: String, _ body: String?, symbol: String, tint: Color,
                                     @ViewBuilder actions: () -> Actions) -> some View {
        let actionView = actions()
        return NoopCard(tint: tint) {
            HStack(alignment: .top, spacing: NoopMetrics.space3) {
                Image(systemName: symbol).font(StrandFont.headline).foregroundStyle(tint).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                    if let body {
                        Text(body).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    actionView
                }
                Spacer(minLength: 0)
            }
        }
    }
}

/// One walking or running plan as the iPhone reads it: its settings, the step the wearer is on and this week's days.
struct TrainingLadderState: Equatable {
    let plan: LadderPlan
    let step: Int
    let week: [PlannedDay]

    @MainActor
    static func read(repo: Repository, kind: LadderPlan.Kind, hold: Bool) async -> TrainingLadderState? {
        guard let plan = LadderPlan.decode(UserDefaults.standard.string(forKey: kind.settingsKey)),
              let store = await repo.storeHandle() else { return nil }
        let today = Repository.localDayKey(Date())
        let done = (try? await store.plannedDays(from: plan.startedOn, to: today, source: kind.source)) ?? []
        let step = LadderProgress.currentStep(plan: plan, done: done, today: today, holdProgression: hold)
        let week = (try? await store.plannedDays(from: PlannedWeek.addDays(today, -3), to: PlannedWeek.addDays(today, 6),
                                                 source: kind.source)) ?? []
        return TrainingLadderState(plan: plan, step: step, week: week)
    }
}

/// Setting up a walking or running plan (Q37, Q69): which, how, which days and where to start.
struct TrainingLadderSetupSheet: View {
    let kind: LadderPlan.Kind
    /// The running plan when this sheet changes one instead of starting one (design round 2026-12-02): its days,
    /// kind and race are filled in, saving keeps where it stands, and ending it sits at the bottom.
    let existing: LadderPlan?
    var onSaved: () -> Void = {}
    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss
    @State private var tier: LadderPlan.Tier
    @State private var days: Set<TrainingWeekday>
    @State private var startStep: Int
    @State private var raceDate: Date
    @State private var raceDistance: RunAnchor.RaceDistance
    @State private var weekMinutes: Int
    @State private var confirmEnd = false

    init(kind: LadderPlan.Kind, existing: LadderPlan? = nil, onSaved: @escaping () -> Void = {}) {
        self.kind = kind
        self.existing = existing
        self.onSaved = onSaved
        _tier = State(initialValue: existing?.tier ?? .beginner)
        _days = State(initialValue: existing.map { Set($0.weekdays) } ?? [.monday, .wednesday, .saturday])
        _startStep = State(initialValue: existing?.startStep ?? 0)
        let race = existing?.raceDay.flatMap(TrainingFlagshipText.dayDate)
        _raceDate = State(initialValue: race ?? Calendar.current.date(byAdding: .weekOfYear, value: 12, to: Date()) ?? Date())
        _raceDistance = State(initialValue: existing?.raceDistance.flatMap(RunAnchor.RaceDistance.init(rawValue:)) ?? .tenK)
        _weekMinutes = State(initialValue: existing?.startMinutes ?? 120)
    }

    private var ladder: [LadderStep] { LadderCatalog.ladder(kind: kind, tier: tier) }
    /// The tiers offered: the race tier stays out while the safety layer bars it (under 18, pregnancy, Q67).
    private var tiers: [LadderPlan.Tier] {
        LadderPlan.Tier.allCases.filter { $0 != .ambitious || !(repo.trainingGuidance?.safety.noAmbitiousTier ?? false) }
    }
    private var earliestRace: Date { Calendar.current.date(byAdding: .weekOfYear, value: 4, to: Date()) ?? Date() }

    /// The weekday's name in the app's language (`TrainingFlagshipText.weekdayName`).
    static func weekdayName(_ day: TrainingWeekday) -> String { TrainingFlagshipText.weekdayName(day) }

    var body: some View {
        NavigationStack {
            Form {
                if existing == nil {
                    Section {
                        Text(kind == .walk ? TrainingFlagshipText.walkPlanIntro : TrainingFlagshipText.runPlanIntro)
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if kind == .run {
                    Section {
                        Picker(TrainingFlagshipText.planKind, selection: $tier) {
                            ForEach(tiers, id: \.self) { Text(TrainingFlagshipText.tierName($0)).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                }
                if kind == .run && tier == .ambitious {
                    Section {
                        Text(TrainingFlagshipText.raceIntro).font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textSecondary).fixedSize(horizontal: false, vertical: true)
                        DatePicker(TrainingFlagshipText.raceDay, selection: $raceDate, in: earliestRace...,
                                   displayedComponents: .date)
                        Picker(TrainingFlagshipText.raceDistanceTitle, selection: $raceDistance) {
                            ForEach(RunAnchor.RaceDistance.allCases, id: \.self) { Text(RunTimesText.distance($0)).tag($0) }
                        }
                        Stepper(value: $weekMinutes, in: 60...600, step: 15) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(TrainingFlagshipText.weeklyMinutesNow)
                                Text(TrainingFlagshipText.weeklyMinutes(weekMinutes)).font(StrandFont.caption)
                                    .foregroundStyle(StrandPalette.textSecondary)
                            }
                        }
                    }
                }
                Section {
                    HStack(spacing: 6) {
                        ForEach(TrainingWeekday.allCases, id: \.self) { day in
                            let on = days.contains(day)
                            Button {
                                if on { days.remove(day) } else { days.insert(day) }
                            } label: {
                                Text(TrainingFlagshipText.weekdayShort(day.rawValue % 7))
                                    .font(.system(.subheadline, weight: .semibold))
                                    .foregroundStyle(on ? Color.white : StrandPalette.textPrimary)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(Circle().fill(on ? StrandPalette.accent : StrandPalette.textSecondary.opacity(0.12)))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(Self.weekdayName(day)))
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                } header: {
                    Text(TrainingFlagshipText.days)
                } footer: {
                    Text(TrainingFlagshipText.daysCaption)
                }
                if !ladder.isEmpty && existing == nil {
                Section {
                    Picker(TrainingFlagshipText.startAt, selection: $startStep) {
                        ForEach(ladder.indices, id: \.self) { i in
                            Text(TrainingFlagshipText.stepOf(i, ladder.count)).tag(i)
                        }
                    }
                    if ladder.indices.contains(startStep) {
                        Text(TrainingFlagshipText.session(ladder[startStep])).font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                } footer: {
                    Text(TrainingFlagshipText.painNote)
                }
                }
                if existing != nil {
                    Section {
                        Button(TrainingFlagshipText.endPlan, role: .destructive) { confirmEnd = true }
                    }
                }
            }
            .navigationTitle(existing == nil ? TrainingFlagshipText.planName(kind) : TrainingFlagshipText.planSettings)
            .confirmationDialog(TrainingFlagshipText.endPlanQuestion, isPresented: $confirmEnd, titleVisibility: .visible) {
                Button(TrainingFlagshipText.endPlan, role: .destructive) { endPlan() }
            } message: {
                Text(TrainingFlagshipText.endPlanDetail)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(TrainingFlagshipText.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(existing == nil ? TrainingFlagshipText.startPlan : TrainingGuidanceText.done) {
                        let race = kind == .run && tier == .ambitious
                        // A changed plan keeps its start and stage while its kind stays; a new kind starts over today.
                        let keep = existing.flatMap { $0.tier == tier ? $0 : nil }
                        let plan = LadderPlan(kind: kind, tier: tier,
                                              weekdays: TrainingWeekday.allCases.filter(days.contains),
                                              startedOn: keep?.startedOn ?? Repository.localDayKey(Date()),
                                              startStep: keep?.startStep ?? (existing == nil ? startStep : 0),
                                              raceDay: race ? Repository.localDayKey(raceDate) : nil,
                                              raceDistance: race ? raceDistance.rawValue : nil,
                                              startMinutes: race ? weekMinutes : nil)
                        UserDefaults.standard.set(plan.encoded(), forKey: kind.settingsKey)
                        Task {
                            await repo.refreshTrainingGuidance()
                            onSaved()
                        }
                        dismiss()
                    }
                    .disabled(days.isEmpty)
                }
            }
            .onChangeCompat(of: tier) { _ in startStep = 0 }
        }
    }

    private func endPlan() {
        Task {
            guard let store = await repo.storeHandle() else { return }
            UserDefaults.standard.removeObject(forKey: kind.settingsKey)
            await LadderPlanSync.end(store: store, kind: kind, today: Repository.localDayKey(Date()))
            await repo.refreshTrainingGuidance()
            onSaved()
        }
        dismiss()
    }
}

/// "How was yesterday?" (Q72): how hard the session felt and whether the muscles are sore, one tap each. The effort
/// is the session's own rating; the card goes once both are answered (or the soreness alone, when the effort was
/// rated elsewhere).
struct YesterdayCheckCard: View {
    let ask: TrainingGuidanceReader.RatingAsk
    @EnvironmentObject private var repo: Repository
    @State private var effort: YesterdayCheck.Effort?

    var body: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                Text(TrainingFlagshipText.yesterdayTitle).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                Text(TrainingFlagshipText.yesterdayEffort(WorkoutSource.localizedDisplaySport(ask.sport)))
                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                choices(YesterdayCheck.Effort.allCases, TrainingFlagshipText.effort, selected: effort) { e in
                    effort = e
                    Task {
                        guard let store = await repo.storeHandle() else { return }
                        _ = await YesterdayAnswer.effort(store: store, e, startTs: ask.startTs, sport: ask.sport,
                                                         sessionId: ask.sessionId)
                    }
                }
                Text(TrainingFlagshipText.sorenessQuestion).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                choices(YesterdayCheck.Soreness.allCases, TrainingFlagshipText.soreness, selected: nil) { s in
                    YesterdayAnswer.soreness(s, today: Repository.localDayKey(Date()))
                    Task { await repo.refreshTrainingGuidance() }
                }
            }
        }
    }

    private func choices<T: Hashable>(_ all: [T], _ label: @escaping (T) -> String, selected: T?,
                                      pick: @escaping (T) -> Void) -> some View {
        HStack(spacing: NoopMetrics.space2) {
            ForEach(all, id: \.self) { value in
                Button(label(value)) { pick(value) }
                    .buttonStyle(.bordered)
                    .tint(selected == value ? StrandPalette.accent : StrandPalette.textSecondary)
            }
        }
    }
}

/// Simple or Detailed (§9.3): the choice, and the one offer of Detailed after about four weeks.
struct TrainingModeSettings: View {
    @EnvironmentObject private var repo: Repository
    @AppStorage(TrainingDetailMode.settingKey) private var modeRaw = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker(TrainingFlagshipText.modeTitle, selection: Binding(
                get: { repo.trainingGuidance?.detailMode ?? (TrainingDetailMode(rawValue: modeRaw) ?? .detailed) },
                set: { modeRaw = $0.rawValue; Task { await repo.refreshTrainingGuidance() } })) {
                ForEach(TrainingDetailMode.allCases, id: \.self) { Text(TrainingFlagshipText.modeName($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            Text(TrainingFlagshipText.modeCaption).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The answer to the one offer of Detailed (§9.3): never a switch the wearer did not make.
enum TrainingModeOffer {
    @MainActor
    static func answer(repo: Repository, _ mode: TrainingDetailMode) {
        let d = UserDefaults.standard
        d.set(mode.rawValue, forKey: TrainingDetailMode.settingKey)
        d.set(Repository.localDayKey(Date()), forKey: TrainingDetailMode.offerKey)
        Task { await repo.refreshTrainingGuidance() }
    }
}

/// "Go easy on…" (Q73): pick a body part and for how long.
struct BodyCareSheet: View {
    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss
    @State private var part: BodyCare.Part = .knee
    @State private var days: Int? = 7

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(TrainingFlagshipText.bodyPart, selection: $part) {
                        ForEach(BodyCare.Part.allCases, id: \.self) { Text(TrainingFlagshipText.part($0)).tag($0) }
                    }
                }
                Section {
                    Picker(TrainingFlagshipText.howLong, selection: $days) {
                        Text(TrainingFlagshipText.oneWeek).tag(Int?.some(7))
                        Text(TrainingFlagshipText.twoWeeks).tag(Int?.some(14))
                        Text(TrainingFlagshipText.untilRemoved).tag(Int?.none)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text(TrainingFlagshipText.howLong)
                } footer: {
                    Text(TrainingFlagshipText.goEasyCaption)
                }
            }
            .navigationTitle(TrainingFlagshipText.goEasyOn)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(TrainingFlagshipText.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(TrainingFlagshipText.save) {
                        let today = Repository.localDayKey(Date())
                        let until = days.map { PlannedWeek.addDays(today, $0 - 1) }
                        BodyCarePrefs.change(repo: repo) { BodyCare.setting($0, .init(part: part, until: until)) }
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
        .solidSheet()
    }
}

/// The spared body parts as the iPhone keeps them (`BodyCare.settingsKey`), changed in one place.
enum BodyCarePrefs {
    @MainActor
    static func change(repo: Repository, _ edit: ([BodyCare.Mark]) -> [BodyCare.Mark]) {
        let d = UserDefaults.standard
        d.set(BodyCare.encode(edit(BodyCare.decode(d.string(forKey: BodyCare.settingsKey)))), forKey: BodyCare.settingsKey)
        Task { await repo.refreshTrainingGuidance() }
    }
}
