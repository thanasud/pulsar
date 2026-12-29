import SwiftUI
import WhoopStore
import StrandDesign
import StrandAnalytics
import StrandCore
import StrandTraining

// MARK: - One session, exercise by exercise and set by set
//
// The gap this fills: until now nothing in NOOP could say what a session CONTAINED. The Strength screen
// summarised it ("18 working sets · 5 exercises · 8,400 kg"), the Workouts list carried the same line as
// a note, and anyone who wanted to know what they actually benched on Tuesday had to open Hevy.
//
// So this is deliberately a TRANSCRIPT first and an analysis second:
//
//   • every exercise in performance order, supersets grouped as they were performed,
//   • every set — including warmups, dimmed and marked, because a session that starts at its top set is
//     not the session that happened,
//   • the per-set estimate where one is defined, in the same "est." wording the rest of the lane uses,
//   • and the strap's answer beside it: what the heart rate did while the sets were being lifted.
//
// What it does NOT do is reconstruct anything the log does not hold. There are no rest times and no set
// timestamps, because Hevy records neither — inferring them from heart-rate peaks would draw a precise
// picture of something nobody measured.

struct StrengthSessionDetailView: View {
    let breakdown: StrengthSessionBreakdown
    /// The mirrored `WorkoutRow`, when the strap covered this window. Nil is a normal case, not an error.
    let matchedRow: WorkoutRow?
    /// Where this session was logged. Passed in rather than assumed: the same screen opens sessions
    /// logged in NOOP, synced from Hevy and imported from four other apps.
    let source: StrengthDataSource

    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss

    /// The session's heart-rate curve, loaded from the strap trace over the exact window.
    @State private var hrPoints: [TrendPoint] = []
    /// Minutes per %HRmax zone over the same window, from the strap's own samples. Nil when the strap
    /// did not cover the session.
    @State private var zoneMinutes: [Double]?
    @State private var loadedHR = false
    /// This session as it is stored, when it was logged in NOOP: what the "keep as a routine" card
    /// needs. Nil for a session from Hevy or an import, where there are no stored sets of ours to
    /// turn into a prescription.
    @State private var nativeWorkout: NativeWorkout?
    /// The session's energy: the recorded figure when the mirrored row has one, otherwise the same
    /// estimate the workout detail and the list show, so the three cannot disagree.
    @State private var energy: WorkoutEnergyEstimate.Resolved?
    @StateObject private var profile = ProfileStore()
    var weightUnitSetting = TrainingWeightUnitSetting()

    private var trainingWeightUnit: TrainingWeightUnit {
        weightUnitSetting.unit
    }

    /// True when pushed onto an existing stack (the new design's Workouts page): no stack of its own and
    /// no Done button, since there is no sheet to close.
    var embedded = false
    @AppStorage(WorkoutDetail.key) private var detailRaw = ""
    @State private var showsEverything = false
    /// The night after this workout (`SessionEchoCardView`).
    @State private var echo: SessionEchoCard?
    /// Updated in place after a set edit or deletion on a saved native session.
    @State private var currentBreakdown: StrengthSessionBreakdown?
    @State private var editingSet: EditingSetTarget?
    @State private var showsFeelSheet = false
    @State private var showsEchoSheet = false
    @State private var showsRoutineSheet = false
    @State private var showsShareSheet = false
    @State private var savedRpeSummary: String?
    @State private var estimatedOneRepNote: String?
    @State private var removal: WorkoutRemoval?
    #if os(iOS)
    @State private var forgeEditor: ForgeWorkoutEditor.Target?
    #endif
    @State private var exerciseCatalog: [TrainingExercise] = []

    private var activeBreakdown: StrengthSessionBreakdown { currentBreakdown ?? breakdown }

    private struct EditingSetTarget: Identifiable, Equatable {
        let exerciseIndex: Int
        let setIndex: Int
        let exerciseTitle: String
        let equipmentName: String?
        let setNumber: Int
        let isWarmup: Bool
        let set: NativeWorkoutSet
        let inputs: [TrainingSetColumns.Input]
        let e1rmKg: Double?
        var id: String { "\(exerciseIndex):\(setIndex)" }
    }

    var body: some View {
        if embedded {
            content
        } else {
            NavigationStack { content }
        }
    }

    /// The guided level shows the figures and what was lifted, and the rest on a tap (`WorkoutDetail`).
    private var brief: Bool {
        #if os(iOS)
        // The iPhone has no level picker, so a stored level must not hide anything.
        if NoopVisualStyle.skin == .forge { return false }
        #endif
        return WorkoutDetail.resolve(detailRaw) == .guided && !showsEverything
    }

    private var content: some View {
            ScrollViewReader { proxy in
            ScrollView {
                // Not lazy: with the figures' own lazy grid inside, one scroll sent a session whose heart rate
                // chart is on the page into an endless layout pass and froze the app at full CPU.
                VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                    if NoopVisualStyle.skin == .forge {
                        forgeHeader
                        forgeStats
                        forgeExercisesCard
                        forgeFeelAndNightRows
                        if !brief {
                            heartRateCard
                            zonesCard
                        }
                        if let notes = activeBreakdown.notes, !notes.isEmpty { notesCard(notes) }
                        if brief { WorkoutShowEverythingButton { showsEverything = true } } else { provenance }
                    } else {
                        header
                        statStrip
                        if !brief {
                            heartRateCard
                            zonesCard
                        }
                        SessionRPECard(startTs: activeBreakdown.startTs, sport: title,
                                       durationS: activeBreakdown.durationS)
                        // The muscles' questions can still be answered later, and what the routine could keep.
                        if let nativeWorkout {
                            StrengthAfterSessionCards(workoutId: nativeWorkout.id).environmentObject(repo)
                        }
                        SessionEchoCardView(card: echo)
                        exercisesSection
                        if !brief, let nativeWorkout {
                            KeepSessionAsRoutineCard(workout: nativeWorkout).environmentObject(repo)
                        }
                        if let notes = activeBreakdown.notes, !notes.isEmpty { notesCard(notes) }
                        if brief { WorkoutShowEverythingButton { showsEverything = true } } else { provenance }
                    }
                }
                .padding(NoopMetrics.screenPadding)
                DemoScrollBottomAnchor()
            }
            .background {
                #if os(iOS)
                if embedded { ForgeSharedScreenBackground() } else { StrandPalette.surfaceBase.ignoresSafeArea() }
                #else
                StrandPalette.surfaceBase.ignoresSafeArea()
                #endif
            }
            .navigationTitle(Text(NoopVisualStyle.skin == .forge ? "" : title))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                #if os(iOS)
                if NoopVisualStyle.skin == .forge, nativeWorkout != nil || matchedRow != nil {
                    ToolbarItem(placement: .topBarTrailing) { forgeActionsMenu }
                }
                #endif
                if !embedded {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
            .sheet(item: $editingSet) { target in
                SavedSetEditSheet(
                    exerciseTitle: target.exerciseTitle,
                    equipmentName: target.equipmentName,
                    setNumber: target.setNumber,
                    isWarmup: target.isWarmup,
                    set: target.set,
                    inputs: target.inputs,
                    defaultScale: UserDefaults.standard.string(forKey: TrainingPreferences.effortKey)
                        == TrainingEffortPreference.rir.rawValue ? .rir : .rpe,
                    unit: trainingWeightUnit,
                    e1rmKg: target.e1rmKg,
                    onSave: { edited in
                        await applySetUpdate(exerciseIndex: target.exerciseIndex,
                                             setIndex: target.setIndex, to: edited)
                    },
                    onDelete: {
                        await applySetDelete(exerciseIndex: target.exerciseIndex,
                                             setIndex: target.setIndex)
                    }
                )
            }
            .sheet(isPresented: $showsFeelSheet, onDismiss: { Task { await loadSavedRpeSummary() } }) {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                            SessionRPECard(startTs: activeBreakdown.startTs, sport: title,
                                           durationS: activeBreakdown.durationS)
                            if let nativeWorkout {
                                StrengthAfterSessionCards(workoutId: nativeWorkout.id).environmentObject(repo)
                            }
                        }
                        .padding(NoopMetrics.screenPadding)
                    }
                    .background(StrandPalette.surfaceBase.ignoresSafeArea())
                    .navigationTitle(Text("How did it feel?"))
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    #endif
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { showsFeelSheet = false } }
                    }
                }
            }
            .sheet(isPresented: $showsEchoSheet) {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                            if echo != nil {
                                SessionEchoCardView(card: echo)
                            } else {
                                NoopCard {
                                    Text("Ready tomorrow morning")
                                        .font(StrandFont.subhead)
                                        .foregroundStyle(StrandPalette.textSecondary)
                                }
                            }
                        }
                        .padding(NoopMetrics.screenPadding)
                    }
                    .background(StrandPalette.surfaceBase.ignoresSafeArea())
                    .navigationTitle(Text("The night after"))
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    #endif
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { showsEchoSheet = false } }
                    }
                }
            }
            .sheet(isPresented: $showsRoutineSheet) {
                if let nativeWorkout {
                    NavigationStack {
                        ScrollView {
                            KeepSessionAsRoutineCard(workout: nativeWorkout).environmentObject(repo)
                                .padding(NoopMetrics.screenPadding)
                        }
                        .background(StrandPalette.surfaceBase.ignoresSafeArea())
                        .navigationTitle(Text("Save as routine"))
                        #if os(iOS)
                        .navigationBarTitleDisplayMode(.inline)
                        #endif
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { showsRoutineSheet = false } }
                        }
                    }
                }
            }
            .sheet(isPresented: $showsShareSheet) {
                if let nativeWorkout {
                    StrengthWorkoutPictureSheet(
                        workout: nativeWorkout,
                        exercises: Dictionary(uniqueKeysWithValues: exerciseCatalog.map { ($0.id, $0) })
                    )
                }
            }
            #if os(iOS)
            .sheet(item: $forgeEditor) { ForgeWorkoutEditor(target: $0) }
            .workoutRemovalDialog($removal)
            #endif
            .task { echo = await SessionEchoCardView.read(startTs: activeBreakdown.startTs, repo: repo) }
            .task {
                await loadHeartRate()
                await loadEnergy()
                await loadNativeWorkout()
                await loadSavedRpeSummary()
                await scrollToDemoBottom(proxy)
            }
            }
    }

    /// The stored session behind this page, when it was logged in NOOP. Matched by its own id, so a
    /// session from another source simply finds nothing and the card stays away.
    private func loadNativeWorkout() async {
        // The id a projected session carries is prefixed (`noop-native:…`), so it is resolved through
        // the projection that writes it rather than parsed here.
        guard nativeWorkout == nil, source == .noopNative,
              let id = NativeTrainingProjection.nativeWorkoutId(activeBreakdown.workoutId) else { return }
        nativeWorkout = await repo.nativeWorkout(id: id, startedAt: activeBreakdown.startTs)
        if let store = await repo.storeHandle() {
            exerciseCatalog = (try? await store.trainingExercises()) ?? []
        }
    }

    private func loadSavedRpeSummary() async {
        if let canonicalId = await repo.canonicalTrainingSession(containingStartTs: activeBreakdown.startTs)?.id,
           let byId = await repo.sessionRPE(sessionId: canonicalId) {
            savedRpeSummary = String(localized: "RPE \(Self.rpeText(byId.rpe))")
        } else if let byStart = await repo.sessionRPE(at: activeBreakdown.startTs) {
            savedRpeSummary = String(localized: "RPE \(Self.rpeText(byStart.rpe))")
        } else {
            savedRpeSummary = nil
        }
    }

    @MainActor
    private func applySetUpdate(exerciseIndex: Int, setIndex: Int, to edited: NativeWorkoutSet) async -> Bool {
        guard let current = nativeWorkout,
              let store = await repo.storeHandle() else { return false }
        let updated = SavedSetEdit.updatingSet(
            in: current, exerciseIndex: exerciseIndex, setIndex: setIndex, to: edited
        )
        return await persistNativeWorkoutEdit(updated, store: store)
    }

    @MainActor
    private func applySetDelete(exerciseIndex: Int, setIndex: Int) async -> Bool {
        guard let current = nativeWorkout,
              let store = await repo.storeHandle() else { return false }
        guard let updated = SavedSetEdit.deletingSet(
            from: current, exerciseIndex: exerciseIndex, setIndex: setIndex
        ) else { return false }
        return await persistNativeWorkoutEdit(updated, store: store)
    }

    @MainActor
    private func persistNativeWorkoutEdit(_ updated: NativeWorkout, store: WhoopStore) async -> Bool {
        do {
            try await store.upsertNativeWorkouts([updated])
        } catch {
            return false
        }
        nativeWorkout = updated
        if exerciseCatalog.isEmpty {
            exerciseCatalog = (try? await store.trainingExercises()) ?? []
        }
        let projected = NativeTrainingProjection.strength(workouts: [updated], exercises: exerciseCatalog)
        if let hevy = projected.workouts.first {
            let age = max(0, Int(Date().timeIntervalSince1970) - hevy.startTs) / 86_400
            let weights = BodyweightTimeline(points: await repo.weightDailyValues(days: age + 400).map { (day: $0.day, kg: $0.value) })
            currentBreakdown = StrengthDetail.breakdown(hevy, templates: projected.templates, bodyweightKgAt: {
                weights.kg(at: $0, tzOffsetSeconds: TimeZone.current.secondsFromGMT())
            })
        }
        await repo.refresh()
        return true
    }

    static func rpeText(_ value: Double) -> String {
        if value.rounded() == value {
            return String(Int(value.rounded()))
        }
        return value.formatted(.number.precision(.fractionLength(1)).locale(AppLanguage.activeLocale))
    }

    #if os(iOS)
    private var forgeActionsMenu: some View {
        Menu {
            if nativeWorkout != nil {
                Button { showsRoutineSheet = true } label: {
                    Label("Save as routine", systemImage: "square.and.arrow.down")
                }
                Button { showsShareSheet = true } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
            if let matchedRow {
                if nativeWorkout != nil { Divider() }
                ForgeWorkoutMenuItems(row: matchedRow, edit: { forgeEditor = $0 }, ask: { removal = $0 },
                                      removed: { dismiss() })
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(.body, weight: .semibold))
                .foregroundStyle(StrandPalette.textSecondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Workout actions"))
    }
    #endif

    // MARK: - New design (prototype board "Saved" Design A)

    /// The session's name once, as the page title, with the day and times in the reader's language and clock.
    private var forgeHeader: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(StrandFont.rounded(30, weight: .bold))
                .foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(forgeDateLine)
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textSecondary)
        }
        .padding(.top, 4)
    }

    private var sessionWindow: ClosedRange<Date> {
        let start = Date(timeIntervalSince1970: TimeInterval(activeBreakdown.startTs))
        return start...max(start, Date(timeIntervalSince1970: TimeInterval(activeBreakdown.endTs)))
    }

    private var forgeDateLine: String {
        let start = Date(timeIntervalSince1970: TimeInterval(activeBreakdown.startTs))
        let end = Date(timeIntervalSince1970: TimeInterval(activeBreakdown.endTs))
        let locale = AppClock.formattingLocale
        let day = start.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(locale))
        let from = start.formatted(.dateTime.hour().minute().locale(locale))
        let to = end.formatted(.dateTime.hour().minute().locale(locale))
        return String(localized: "\(day), \(from) to \(to)")
    }

    /// Four headline figures in one card: time, sets, volume, avg heart.
    private var forgeStats: some View {
        let setCount = activeBreakdown.summary.workingSetCount
        let setLabel = setCount == 1 ? String(localized: "set") : String(localized: "sets")
        let stats: [(String, String)] = [
            (durationText, String(localized: "time")),
            ("\(setCount)", setLabel),
            (volumeText(activeBreakdown.summary.volumeLoadKg), String(localized: "volume")),
            (matchedRow?.avgHr.map { "\($0)" } ?? "–", String(localized: "avg heart")),
        ]
        return NoopCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(Array(stats.enumerated()), id: \.offset) { _, stat in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(stat.0)
                                .font(StrandFont.rounded(20, weight: .bold))
                                .foregroundStyle(StrandPalette.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                            Text(stat.1)
                                .font(StrandFont.caption)
                                .foregroundStyle(StrandPalette.textSecondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                }
                if activeBreakdown.summary.volumeSetCount < activeBreakdown.summary.workingSetCount {
                    Text(volumeCoverageNote)
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var volumeCoverageNote: String {
        let summary = activeBreakdown.summary
        return String(localized: "Volume counts \(summary.volumeSetCount) of \(summary.workingSetCount) sets; the others carry no weight.")
    }

    private var forgeExercisesCard: some View {
        let isEditable = source == .noopNative && nativeWorkout != nil
        let columns = Array(repeating: GridItem(.flexible(), spacing: 7), count: 4)
        return NoopCard {
            VStack(alignment: .leading, spacing: 0) {
                if source != .noopNative {
                    Text(String(localized: "Imported from \(TrainingDisplayNames.strengthSource(source)). Sets can't be edited here."))
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .padding(.bottom, 10)
                }
                ForEach(Array(activeBreakdown.exercises.enumerated()), id: \.offset) { exIdx, block in
                    if exIdx > 0 || source != .noopNative {
                        Divider().overlay(StrandPalette.hairline)
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(ExerciseNameText.title(id: block.templateId ?? "", fallback: block.title))
                                .font(StrandFont.headline)
                                .foregroundStyle(StrandPalette.textPrimary)
                                .lineLimit(2)
                            Spacer(minLength: 8)
                            if let equip = equipmentLabel(for: block, exerciseIndex: exIdx) {
                                Text(equip)
                                    .font(StrandFont.footnote)
                                    .foregroundStyle(StrandPalette.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 7) {
                            ForEach(Array(block.sets.enumerated()), id: \.offset) { sIdx, line in
                                let isSelected = editingSet?.exerciseIndex == exIdx && editingSet?.setIndex == sIdx
                                Button {
                                    if isEditable, let entry = nativeWorkout?.exercises[safe: exIdx],
                                       let nativeSet = entry.sets[safe: sIdx] {
                                        let setNum = workingIndex(of: line, in: block)
                                        let definition = exerciseCatalog.first { $0.id == entry.exerciseId }
                                        editingSet = EditingSetTarget(
                                            exerciseIndex: exIdx,
                                            setIndex: sIdx,
                                            exerciseTitle: ExerciseNameText.title(id: block.templateId ?? "", fallback: block.title),
                                            equipmentName: equipmentLabel(for: block, exerciseIndex: exIdx),
                                            setNumber: max(1, setNum),
                                            isWarmup: !line.isWorking,
                                            set: nativeSet,
                                            inputs: SavedSetEdit.inputs(for: nativeSet, mode: definition?.mode,
                                                                        semantics: entry.equipmentSnapshot?.loadSemantics,
                                                                        unilateral: definition?.isUnilateral == true),
                                            e1rmKg: line.isWorking ? line.e1rmKg : nil
                                        )
                                    } else if let e1rm = line.e1rmKg, line.isWorking {
                                        let est = Int(TrainingPreferences.displayWeight(e1rm, unit: trainingWeightUnit).rounded())
                                        estimatedOneRepNote = String(localized: "about \(est) \(trainingWeightUnit.symbol) for one rep")
                                    } else {
                                        estimatedOneRepNote = nil
                                    }
                                } label: {
                                    VStack(spacing: 1) {
                                        Text(compactLoadText(line, kind: block.kind))
                                            .font(StrandFont.subhead.weight(.bold))
                                            .foregroundStyle(line.isWorking ? StrandPalette.textPrimary : StrandPalette.textTertiary)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.65)
                                        if let subtitle = compactSetSubtitle(line) {
                                            Text(subtitle)
                                                .font(.system(size: 11))
                                                .foregroundStyle(StrandPalette.textSecondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .padding(.horizontal, 4)
                                    .background(StrandPalette.surfaceInset,
                                                in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .strokeBorder(StrandPalette.forgeTrainingAccent, lineWidth: isSelected ? 2 : 0)
                                    )
                                }
                                .buttonStyle(.plain)
                                .opacity(line.isWorking ? 1 : 0.6)
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                    .padding(.vertical, 12)
                }
                if let estimatedOneRepNote {
                    Divider().overlay(StrandPalette.hairline)
                    Text(estimatedOneRepNote)
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .padding(.top, 10)
                }
                if activeBreakdown.unpricedBodyweightSetCount > 0 {
                    Divider().overlay(StrandPalette.hairline)
                    Text(unpricedBodyweightText)
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .padding(.top, 10)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func equipmentLabel(for block: StrengthExerciseBlock, exerciseIndex: Int) -> String? {
        if let used = nativeWorkout?.exercises[safe: exerciseIndex]?.equipmentSnapshot?.usedEquipment,
           !used.isEmpty {
            return used
        }
        guard let equip = block.equipment else { return nil }
        return equip.rawValue.replacingOccurrences(of: "_", with: " ").capitalized
    }

    private func compactLoadText(_ line: StrengthSetLine, kind: StrengthMovementKind) -> String {
        if let weight = line.weightKg, weight > 0 {
            let value = TrainingPreferences.displayWeight(weight, unit: trainingWeightUnit)
            let formatted = value.rounded() == value
                ? "\(Int(value.rounded()))"
                : value.formatted(.number.precision(.fractionLength(0...2)).locale(AppLanguage.activeLocale))
            let prefix: String
            switch kind {
            case .assistedBodyweight: prefix = "−"
            case .weightedBodyweight, .bodyweightReps: prefix = "+"
            default: prefix = ""
            }
            if let reps = line.reps { return "\(prefix)\(formatted) × \(reps)" }
            // A held or carried weight keeps its time or distance beside it.
            if let seconds = line.durationS, seconds > 0 {
                return "\(prefix)\(formatted) × " + String(localized: "\(Int(seconds)) s")
            }
            if let distance = line.distanceM, distance > 0 {
                return "\(prefix)\(formatted) × " + String(format: "%.0f m", distance)
            }
            return "\(prefix)\(formatted)"
        }
        if let reps = line.reps {
            return String(localized: "Bodyweight × \(reps)")
        }
        if let seconds = line.durationS, seconds > 0 {
            return seconds >= 60 ? String(localized: "\(Int(seconds / 60)) min")
                                 : String(localized: "\(Int(seconds)) s")
        }
        if let distance = line.distanceM, distance > 0 {
            return String(format: "%.0f m", distance)
        }
        return String(localized: "Bodyweight")
    }

    private func compactSetSubtitle(_ line: StrengthSetLine) -> String? {
        if !line.isWorking { return String(localized: "Warm-up") }
        if let rpe = line.rpe { return String(localized: "RPE \(Self.rpeText(rpe))") }
        if line.type == .dropset || line.type == .failure { return setTypeLabel(line.type) }
        return nil
    }

    private var forgeFeelAndNightRows: some View {
        NoopCard {
            VStack(spacing: 0) {
                Button { showsFeelSheet = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "face.smiling")
                            .font(.system(size: 18))
                            .foregroundStyle(StrandPalette.textSecondary)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("How did it feel?")
                                .font(StrandFont.subhead.weight(.medium))
                                .foregroundStyle(StrandPalette.textPrimary)
                            Text(savedRpeSummary ?? String(localized: "About 10 seconds"))
                                .font(StrandFont.caption)
                                .foregroundStyle(StrandPalette.textSecondary)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Divider().overlay(StrandPalette.hairline).padding(.vertical, 6)

                Button { showsEchoSheet = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "moon")
                            .font(.system(size: 18))
                            .foregroundStyle(StrandPalette.textSecondary)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("The night after")
                                .font(StrandFont.subhead.weight(.medium))
                                .foregroundStyle(StrandPalette.textPrimary)
                            Text(echo != nil ? String(localized: "Tap to view") : String(localized: "Ready tomorrow morning"))
                                .font(StrandFont.caption)
                                .foregroundStyle(StrandPalette.textSecondary)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var unpricedBodyweightText: String {
        let count = activeBreakdown.unpricedBodyweightSetCount
        if count == 1 {
            return String(localized: "1 bodyweight set carries no volume figure — there is no weigh-in near this session to price it with.")
        }
        return String(localized: "\(count) bodyweight sets carry no volume figure — there is no weigh-in near this session to price them with.")
    }

    private var title: String {
        breakdown.title.isEmpty ? String(localized: "Strength session") : breakdown.title
    }

    // MARK: - Header

    private var header: some View {
        NoopCard(tint: DomainTheme.effort.color) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: "dumbbell.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(DomainTheme.effort.color)
                    .frame(width: 44, height: 44)
                    .background(DomainTheme.effort.color.opacity(0.14),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(StrandFont.title2)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .lineLimit(2)
                    Text(dateLine)
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var dateLine: String {
        let start = Date(timeIntervalSince1970: TimeInterval(breakdown.startTs))
        let end = Date(timeIntervalSince1970: TimeInterval(breakdown.endTs))
        let day = start.formatted(date: .abbreviated, time: .omitted)
        let clock = Date.FormatStyle.dateTime.hour().minute().locale(AppClock.formattingLocale)
        let times = "\(start.formatted(clock))–\(end.formatted(clock))"
        return "\(day) · \(times)"
    }

    // MARK: - Stats

    private var statStrip: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: NoopMetrics.gap)],
                  alignment: .leading, spacing: NoopMetrics.gap) {
            StatTile(label: "Working sets",
                     value: "\(breakdown.summary.workingSetCount)",
                     caption: String(localized: "\(breakdown.summary.exerciseCount) exercises"),
                     accent: DomainTheme.effort.color)
            StatTile(label: "Volume",
                     value: volumeText(breakdown.summary.volumeLoadKg),
                     caption: volumeCoverage,
                     accent: StrandPalette.metricAmber)
            if breakdown.bodyweightVolumeKg > 0 {
                StatTile(label: "Bodyweight",
                         value: volumeText(breakdown.bodyweightVolumeKg),
                         caption: String(localized: "your own mass"),
                         accent: StrandPalette.metricCyan)
            }
            StatTile(label: "Duration",
                     value: durationText,
                     caption: densityCaption,
                     accent: StrandPalette.accent)
            if let rpe = breakdown.summary.meanRpe {
                StatTile(label: "Mean RPE",
                         value: Self.rpeText((rpe * 10).rounded() / 10),
                         caption: String(localized: "\(breakdown.summary.rpeSetCount)/\(breakdown.summary.workingSetCount) rated"),
                         accent: StrandPalette.metricRose)
            }
            if let kcal = WorkoutEnergyDisplay.text(energy, marksEstimate: NoopVisualStyle.skin != .forge) {
                StatTile(label: "Calories",
                         value: kcal,
                         caption: WorkoutEnergyDisplay.caption(energy) ?? String(localized: "kcal"),
                         accent: StrandPalette.metricAmber)
            }
            if let hr = matchedRow?.avgHr {
                StatTile(label: "Avg HR",
                         value: "\(hr)",
                         caption: matchedRow?.maxHr.map { String(localized: "max \($0)") } ?? "bpm",
                         accent: StrandPalette.metricRose)
            }
        }
    }

    /// Volume states its coverage whenever it does not cover the whole session — the same rule the
    /// summary line follows, for the same reason.
    private var volumeCoverage: String {
        let summary = breakdown.summary
        guard summary.volumeSetCount < summary.workingSetCount else {
            return String(localized: "weight × reps")
        }
        return String(localized: "\(summary.volumeSetCount) of \(summary.workingSetCount) sets")
    }

    private var durationText: String {
        guard let seconds = breakdown.durationS, seconds > 0 else { return "–" }
        let minutes = WorkoutDuration.displayedMinutes(seconds: seconds)
        if minutes < 60 { return String(localized: "\(minutes) min") }
        return "\(minutes / 60):\(String(format: "%02d", minutes % 60)) h"
    }

    /// Work per minute — measured on both sides, and only offered when volume covers most of the
    /// session. Over a bodyweight day it would be a number about a third of the sets.
    private var densityCaption: String? {
        let summary = breakdown.summary
        guard summary.workingSetCount > 0,
              Double(summary.volumeSetCount) / Double(summary.workingSetCount) >= 0.6,
              let density = breakdown.densityKgPerMinute else { return nil }
        let value = TrainingPreferences.displayWeight(density, unit: trainingWeightUnit)
        return "\(value.formatted(.number.precision(.fractionLength(0...1)))) \(trainingWeightUnit.symbol)/min"
    }

    // MARK: - Heart rate

    /// What the body did while the sets were being lifted.
    ///
    /// This is the pairing the whole Hevy lane exists for — Hevy says WHAT was done, the strap says how
    /// the body answered — and until now it appeared as three words on a list row. The curve is the
    /// strap's own samples over the exact session window; when the strap was not worn, the card simply
    /// does not appear.
    @ViewBuilder
    private var heartRateCard: some View {
        if hrPoints.count >= 3 {
            VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                SectionHeader("Heart rate", overline: "What your body did",
                              trailing: matchedRow?.avgHr.map { String(localized: "avg \($0) bpm") })
                NoopCard(tint: StrandPalette.metricRose) {
                    VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                        TrendChart(points: hrPoints,
                                   gradient: Gradient(colors: [StrandPalette.metricRose.opacity(0.30),
                                                               StrandPalette.metricRose]),
                                   valueRange: hrRange,
                                   height: 130,
                                   valueFormat: { String(format: "%.0f bpm", $0) },
                                   dateFormat: { $0.formatted(.dateTime.hour().minute().locale(AppClock.formattingLocale)) },
                                   accessibilityLabel: String(localized: "Heart rate during the session"),
                                   // The session's own window: on the day's axis the curve sat squeezed at its edge.
                                   workoutTimeAxis: sessionWindow, zoomable: true)
                    }
                }
            }
        } else if loadedHR, matchedRow?.avgHr == nil {
            NoopCard {
                Label("No heart rate from the strap for this session.",
                      systemImage: "heart.slash")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
        }
    }

    private var hrRange: ClosedRange<Double> {
        let values = hrPoints.map(\.value)
        guard let lo = values.min(), let hi = values.max(), hi > lo else { return 40...180 }
        let pad = max(5.0, (hi - lo) * 0.15)
        return max(30, lo - pad)...(hi + pad)
    }

    private func loadEnergy() async {
        guard let row = matchedRow else { return }
        let analytics = Repository.analyticsProfile(profile)
        let day = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(row.startTs)))
        let restingByDay = await repo.restingHrByDay(fromDay: day, toDay: day)
        let strapByKey = await repo.strapSessionEnergy(for: [row])
        let peakByDay = await repo.energyPeakMETByDay(fromDay: day, toDay: day)
        energy = WorkoutEnergyDisplay.resolve(row, profile: analytics, hrMax: Double(profile.hrMax),
                                              restingHrByDay: restingByDay, strapKcalByKey: strapByKey,
                                              peakMETByDay: peakByDay)
    }

    private func loadHeartRate() async {
        let source = matchedRow?.source ?? HevySource.id
        let buckets = await repo.workoutHrBuckets(from: breakdown.startTs, to: breakdown.endTs,
                                                  source: source)
        hrPoints = buckets.map {
            TrendPoint(date: Date(timeIntervalSince1970: TimeInterval($0.ts)), value: $0.bpm)
        }
        zoneMinutes = await repo.workoutZoneMinutes(from: breakdown.startTs, to: breakdown.endTs,
                                                    zoneSet: profile.hrZoneSet, source: source)
        loadedHR = true
    }

    // MARK: - Zones

    /// Where the heart rate actually sat while the sets were being lifted.
    ///
    /// The same split the workout detail shows for a run, and it says something specific about a
    /// lifting session: a strength day that spent most of its minutes in zone 1–2 with brief spikes is
    /// what heavy, well-rested work looks like, while a session sitting in zone 3 for an hour was
    /// something closer to circuit training. NOTHING is scored from this — it is the measured split,
    /// derived from the strap's own samples over the session window.
    ///
    /// Never shown for an unmatched session: with no strap coverage there is nothing to split.
    @ViewBuilder
    private var zonesCard: some View {
        if let zones = zoneMinutes, zones.count == 5, zones.reduce(0, +) > 0 {
            let total = zones.reduce(0, +)
            let shares = WorkoutZoneCoverage.fiveZoneShares(zones)
            let coverage = WorkoutZoneCoverage.evaluate(
                zoneMinutes: zones,
                sessionSeconds: Double(max(0, breakdown.endTs - breakdown.startTs)),
                hasHeartRate: !hrPoints.isEmpty
            )
            VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                SectionHeader("HR Zones", overline: "From strap HR",
                              trailing: String(localized: "\(Int(total.rounded()))m in zone"))
                NoopCard(tint: StrandPalette.effortColor) {
                    VStack(alignment: .leading, spacing: 12) {
                        GeometryReader { geo in
                            HStack(spacing: 2) {
                                ForEach(0..<5, id: \.self) { index in
                                    Rectangle()
                                        .fill(StrandPalette.hrZoneColor(index + 1))
                                        .frame(width: max(0, CGFloat(shares[index]) * geo.size.width))
                                }
                            }
                        }
                        .frame(height: 28)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(String(localized: "Heart-rate zone split: \((1...5).map { String(localized: "zone \($0) \(Int((shares[$0 - 1] * 100).rounded())) percent") }.joined(separator: ", "))"))
                        if let coverage, coverage.showBelowZone1 {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(StrandPalette.textTertiary.opacity(0.45))
                                    .frame(width: 8, height: 8)
                                Text("Below zone 1")
                                    .font(StrandFont.footnote)
                                    .foregroundStyle(StrandPalette.textSecondary)
                                Spacer(minLength: 4)
                                Text(String(localized: "\(WorkoutDuration.displayedMinutes(seconds: coverage.uncoveredMinutes * 60)) min"))
                                    .font(StrandFont.footnote.weight(.semibold))
                                    .foregroundStyle(StrandPalette.textSecondary)
                            }
                        }
                        HStack(spacing: 0) {
                            ForEach(0..<5, id: \.self) { index in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 5) {
                                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                                            .fill(StrandPalette.hrZoneColor(index + 1))
                                            .frame(width: 9, height: 9)
                                        Text("Z\(index + 1)" as String).strandOverline()
                                    }
                                    Text("\(Int((shares[index] * 100).rounded()))%")
                                        .font(StrandFont.number(15))
                                        .foregroundStyle(StrandPalette.textPrimary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityElement(children: .combine)
                            }
                        }
                        if let coverage, coverage.hasUncoveredGap {
                            Text(String(localized: "Heart rate for \(coverage.measuredDisplayMinutes) of \(coverage.sessionDisplayMinutes) min"))
                                .font(StrandFont.footnote)
                                .foregroundStyle(StrandPalette.textSecondary)
                        }
                        Text("Time in each %HRmax zone over this session, from your strap's own samples (approximate). It is not scored into anything — a lifting session's Effort already comes from that same heart rate.")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: - The exercises

    private var exercisesSection: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("What you did", overline: "Exercise by exercise")
            ForEach(Array(breakdown.groups.enumerated()), id: \.offset) { _, group in
                if group.count > 1 {
                    supersetCard(group)
                } else if let block = group.first {
                    exerciseCard(block)
                }
            }
            if breakdown.unpricedBodyweightSetCount > 0 {
                Text(unpricedBodyweightText)
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// A superset, kept as one card because that is how it was performed — and kept as separate blocks
    /// inside it because they are different movements.
    private func supersetCard(_ group: [StrengthExerciseBlock]) -> some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(StrandPalette.accent)
                        .accessibilityHidden(true)
                    Text("Superset").strandOverline()
                }
                ForEach(Array(group.enumerated()), id: \.offset) { index, block in
                    if index > 0 { Divider().overlay(StrandPalette.hairline) }
                    exerciseBody(block)
                }
            }
        }
    }

    private func exerciseCard(_ block: StrengthExerciseBlock) -> some View {
        NoopCard { exerciseBody(block) }
    }

    private func exerciseBody(_ block: StrengthExerciseBlock) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(ExerciseNameText.title(id: block.templateId ?? "", fallback: block.title))
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(muscleLine(block))
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    if let top = block.topSetKg {
                        // Signed for a bodyweight movement, exactly as its set rows are: an unsigned
                        // "11.6 kg" over a weighted dip reads as the whole load, when it is the plate
                        // that was hung on. The caption then names which number it is.
                        Text(topSetText(top, kind: block.kind))
                            .font(StrandFont.bodyNumber)
                            .foregroundStyle(StrandPalette.textPrimary)
                        Text(block.kind.carriesBodyweight
                             ? String(localized: "top set, added")
                             : String(localized: "top set"))
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                    } else if block.workingSetCount > 0 {
                        Text("\(block.workingSetCount)×")
                            .font(StrandFont.bodyNumber)
                            .foregroundStyle(StrandPalette.textPrimary)
                        Text("sets")
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                }
            }

            VStack(spacing: 4) {
                ForEach(block.sets, id: \.index) { line in setRow(line, in: block) }
            }

            if let notes = block.notes, !notes.isEmpty {
                Text(notes)
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// "Chest · also triceps, shoulders", or an honest note when the catalogue has not resolved it.
    private func muscleLine(_ block: StrengthExerciseBlock) -> String {
        guard let primary = block.primaryMuscle else {
            return String(localized: "Not in the exercise catalogue — its sets count, its muscles cannot")
        }
        let primaryLabel = StrengthView.groupLabel(primary)
        var text = primaryLabel
        var seen: Set<String> = [primaryLabel]
        var secondary: [String] = []
        for muscle in block.secondaryMuscles where muscle != primary {
            let label = StrengthView.groupLabel(muscle)
            if seen.insert(label).inserted {
                secondary.append(label)
            }
        }
        if !secondary.isEmpty {
            text += " · " + String(localized: "also \(secondary.joined(separator: ", "))")
        }
        return text
    }

    /// One set: number, what was lifted, RPE, and the estimate where one exists.
    ///
    /// A warmup is DIMMED and labelled rather than hidden. Hiding it would misrepresent the session;
    /// counting it would misrepresent the numbers. Both wrong in different directions, so the row shows
    /// it and every figure above continues to exclude it.
    private func setRow(_ line: StrengthSetLine, in block: StrengthExerciseBlock) -> some View {
        HStack(spacing: 10) {
            Text(line.isWorking ? "\(workingIndex(of: line, in: block))" : "W")
                .font(StrandFont.caption)
                .foregroundStyle(line.isWorking ? StrandPalette.textSecondary : StrandPalette.textTertiary)
                .frame(width: 20, alignment: .center)
                .padding(.vertical, 3)
                .background(line.isWorking ? StrandPalette.surfaceInset : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))

            Text(loadText(line, kind: block.kind))
                .font(StrandFont.subhead)
                .foregroundStyle(line.isWorking ? StrandPalette.textPrimary : StrandPalette.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Spacer(minLength: 4)

            if let rpe = line.rpe {
                // RPE is a rating, not a warning: the effort colour, not alarm red, in the new design.
                Text(String(localized: "RPE \(Self.rpeText(rpe))"))
                    .font(StrandFont.caption.weight(.semibold))
                    .foregroundStyle(NoopVisualStyle.skin == .forge ? StrandPalette.effortColor : StrandPalette.metricRose)
            }
            if let estimate = line.e1rmKg, line.isWorking {
                // The ≈ carries the "this is an estimate" meaning, so the whole token is translatable
                // rather than a bare number with a symbol glued on in code.
                let displayedEstimate = TrainingPreferences.displayWeight(estimate, unit: trainingWeightUnit)
                Text("≈\(Int(displayedEstimate.rounded()))")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .accessibilityLabel("estimated one-rep max \(Int(displayedEstimate.rounded())) \(trainingWeightUnit.symbol)")
            }
            if line.type == .dropset || line.type == .failure {
                Text(setTypeLabel(line.type))
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.accent)
            }
        }
        .padding(.vertical, 2)
        .opacity(line.isWorking ? 1 : 0.55)
        .accessibilityElement(children: .combine)
    }

    /// The heaviest working set, in the same notation its rows use.
    private func topSetText(_ kg: Double, kind: StrengthMovementKind) -> String {
        let weight = TrainingPreferences.formattedWeight(kg, unit: trainingWeightUnit)
        switch kind {
        case .assistedBodyweight: return "−\(weight)"
        case .weightedBodyweight, .bodyweightReps: return "+\(weight)"
        default: return weight
        }
    }

    /// The set's number among the WORKING sets — what a lifter counts. Warmups carry a "W" instead.
    private func workingIndex(of line: StrengthSetLine, in block: StrengthExerciseBlock) -> Int {
        block.sets.filter { $0.isWorking && $0.index <= line.index }.count
    }

    /// What the set actually moved, in the units the movement is logged in.
    private func loadText(_ line: StrengthSetLine, kind: StrengthMovementKind) -> String {
        var parts: [String] = []
        if let weight = line.weightKg, weight > 0 {
            let displayed = TrainingPreferences.formattedWeight(weight, unit: trainingWeightUnit)
            switch kind {
            case .assistedBodyweight: parts.append("−\(displayed)")
            case .bodyweightReps, .weightedBodyweight: parts.append("+\(displayed)")
            default: parts.append(displayed)
            }
        } else if kind.carriesBodyweight, let load = line.bodyweightLoadKg {
            parts.append("\(TrainingPreferences.formattedWeight(load, unit: trainingWeightUnit)) \(String(localized: "bodyweight"))")
        }
        if let reps = line.reps { parts.append("× \(reps)") }
        if let seconds = line.durationS, seconds > 0 {
            parts.append(seconds >= 60 ? String(localized: "\(Int(seconds / 60)) min")
                                       : String(localized: "\(Int(seconds)) s"))
        }
        if let distance = line.distanceM, distance > 0 {
            parts.append(String(format: "%.0f m", distance))
        }
        return parts.isEmpty ? String(localized: "logged") : parts.joined(separator: " ")
    }

    private func setTypeLabel(_ type: HevySetType) -> String {
        switch type {
        case .dropset: return String(localized: "drop")
        case .failure: return String(localized: "to failure")
        default:       return ""
        }
    }

    // MARK: - Notes & provenance

    private func notesCard(_ notes: String) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Session note", overline: "From your log")
            NoopCard {
                Text(notes)
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var provenance: some View {
        HStack(spacing: 6) {
            SourceBadge(verbatim: TrainingDisplayNames.strengthSource(source), tint: StrandPalette.zone2)
            if matchedRow?.avgHr != nil {
                SourceBadge("Matched with WHOOP", tint: StrandPalette.statusPositive)
            }
            Spacer(minLength: 0)
        }
    }

    private func volumeText(_ kg: Double) -> String {
        TrainingPreferences.formattedWeight(kg, unit: trainingWeightUnit)
    }
}
