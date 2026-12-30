import SwiftUI
import StrandDesign
import StrandTraining
import StrandCore
import UniformTypeIdentifiers

/// Searchable, offline-first exercise library. Provider content is displayed with its source;
/// user-created exercises remain fully local and can be edited without an account.
/// What choosing an exercise does. One library serves browsing, adding to a running workout, adding to a
/// routine and swapping an exercise, so every place looks and filters the same way.
enum ExerciseLibraryMode: Equatable {
    case browse
    case addToWorkout
    case addToRoutine
    case replace

    var actionTitle: String? {
        switch self {
        case .browse: return nil
        case .addToWorkout, .addToRoutine: return String(localized: "Add")
        case .replace: return String(localized: "Swap")
        }
    }

    var actionSymbol: String { self == .replace ? "arrow.left.arrow.right" : "plus" }
}

struct TrainingExerciseLibraryView: View {
    @Environment(\.dismiss) private var dismiss
    let exercises: [TrainingExercise]
    var performance: TrainingPerformanceHistory = .empty
    var mode: ExerciseLibraryMode = .browse
    /// Optional explanation shown at the top of the picker (for example, how swapping keeps finished sets).
    var note: String? = nil
    /// Present only while a workout is running, so the library can add straight into it.
    var onAddToWorkout: ((TrainingExercise) -> Void)?
    /// The quick action for `mode` other than browsing.
    var onPick: ((TrainingExercise) -> Void)?
    /// Saving new or imported exercises; without it the library offers no creation or import.
    var onSave: ((TrainingExercise) -> Void)?
    /// A page of its own instead of a sheet: the back button closes it, and it is called what its row is called.
    var pushed = false

    @State private var query = ""
    @State private var equipment = "all"
    @State private var region: TrainingBodyRegion?
    @State private var measurement: TrainingMeasurementMode?
    @State private var muscle: String?
    @State private var selected: TrainingExercise?
    @State private var showingNewExercise = false
    @State private var showingCatalogImporter = false
    @State private var showingExerciseDB = false
    @State private var showingMediaManager = false
    @State private var message: String?
    @State private var favoritesOnly = false
    @State private var showingMusclePicker = false
    @AppStorage("training.favoriteExerciseIds") private var favoritePayload = ""
    var weightUnitSetting = TrainingWeightUnitSetting()

    private var isForgeIOS: Bool {
        #if os(iOS)
        NoopVisualStyle.skin == .forge
        #else
        false
        #endif
    }

    /// Always in sight on the iPhone: looking an exercise up is what the page is for.
    private var searchPlacement: SearchFieldPlacement {
        #if os(iOS)
        .navigationBarDrawer(displayMode: .always)
        #else
        .automatic
        #endif
    }

    private var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        List {
            if isForgeIOS {
                forgeListContent
            } else {
                legacyListContent
            }
        }
        .forgeListBackground()
        .navigationTitle(pushed ? Text("Exercises") : Text("Exercise library"))
        .searchable(text: $query, placement: searchPlacement,
                    prompt: Text(isForgeIOS ? "Name, muscle or machine" : "Exercise, muscle or equipment"))
        .safeAreaInset(edge: .top) {
            if !isForgeIOS {
                filterChips
            } else if !isSearching {
                forgeFilterBar
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if !pushed { Button(mode == .browse ? "Done" : "Cancel") { dismiss() } }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Body region", selection: $region) {
                        Text("Any body region").tag(TrainingBodyRegion?.none)
                        ForEach(TrainingBodyRegion.allCases.filter { $0 != .other }) { value in
                            Text(TrainingDisplayNames.region(value)).tag(TrainingBodyRegion?.some(value))
                        }
                    }
                    Picker("Muscle", selection: $muscle) {
                        Text("Any muscle").tag(String?.none)
                        ForEach(TrainingMuscleCatalog.all) { item in
                            Text(TrainingDisplayNames.muscle(item.id)).tag(String?.some(item.id))
                        }
                    }
                    Picker("Type", selection: $measurement) {
                        Text("Any type").tag(TrainingMeasurementMode?.none)
                        ForEach(TrainingMeasurementMode.allCases, id: \.rawValue) { value in
                            Text(TrainingDisplayNames.measurement(value)).tag(TrainingMeasurementMode?.some(value))
                        }
                    }
                    if hasActiveFilters {
                        Divider()
                        Button("Clear filters") { clearFilters() }
                    }
                } label: {
                    Label("Filter", systemImage: hasActiveFilters
                          ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    if onSave != nil {
                        Button("New exercise") { showingNewExercise = true }
                        Button("ExerciseDB source") { showingExerciseDB = true }
                        Button("Import licensed catalog") { showingCatalogImporter = true }
                    }
                    Button("Exercise media") { showingMediaManager = true }
                } label: { Label("More", systemImage: "ellipsis.circle") }
            }
        }
        .sheet(item: $selected) { exercise in
            NavigationStack {
                TrainingExerciseDetailView(
                    exercise: exercise, isFavorite: favorites.contains(exercise.id),
                    records: performance.records(for: exercise.id, mode: exercise.mode),
                    recent: Array(performance.entries(for: exercise.id).reversed().prefix(5)),
                    history: performance.entries(for: exercise.id),
                    onAddToWorkout: pickAction.map { pick in
                        { pick(exercise); selected = nil }
                    },
                    actionTitle: mode.actionTitle ?? String(localized: "Add to workout"),
                    onToggleFavorite: { toggleFavorite(exercise.id) })
            }
        }
        .sheet(isPresented: $showingNewExercise) {
            NavigationStack {
                TrainingCustomExerciseEditor { exercise in
                    onSave?(exercise)
                    showingNewExercise = false
                }
            }
        }
        .sheet(isPresented: $showingExerciseDB) {
            NavigationStack {
                ExerciseDBSourceView { values in
                    values.forEach { onSave?($0) }
                    message = String(localized: "The selected exercises were added.")
                    showingExerciseDB = false
                }
            }
        }
        .navigationDestination(isPresented: $showingMusclePicker) {
            ExerciseMusclePickerView(exercises: exercises, mode: mode, onPick: pickAction,
                                     onOpen: { selected = $0 }, favorites: favorites,
                                     onToggleFavorite: toggleFavorite)
        }
        .sheet(isPresented: $showingMediaManager) {
            NavigationStack { ExerciseMediaManagementView() }
        }
        .fileImporter(isPresented: $showingCatalogImporter, allowedContentTypes: [.json]) { result in
            importCatalog(result)
        }
        .alert("Exercise library", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(message ?? "") }
    }

    @ViewBuilder private var legacyListContent: some View {
        if let note {
            Section {
                Label {
                    Text(note)
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                } icon: {
                    Image(systemName: "info.circle")
                        .foregroundStyle(StrandPalette.accent)
                }
            }
        }
        ExerciseMediaDownloadCard(dismissible: true)
        Section {
            Button { showingMusclePicker = true } label: {
                Label("Find by muscle", systemImage: "figure.stand")
                    .font(StrandFont.subhead.weight(.semibold))
            }
            if onSave != nil {
                Button { showingNewExercise = true } label: {
                    Label("Create your own exercise", systemImage: "plus.square.dashed")
                        .font(StrandFont.subhead.weight(.semibold))
                }
            }
        }
        if !favoritesOnly && !favoriteExercises.isEmpty && query.isEmpty && !hasActiveFilters {
            Section("Favorites") {
                ForEach(favoriteExercises) { row($0) }
            }
        }
        let shown = filteredExercises
        Section("All exercises") {
            if shown.isEmpty {
                emptySearchRow
            } else {
                ForEach(shown) { row($0) }
            }
        }
    }

    @ViewBuilder private var forgeListContent: some View {
        if isSearching || hasActiveFilters {
            let shown = filteredExercises
            Section {
                if shown.isEmpty {
                    emptySearchRow
                } else {
                    ForEach(shown) { forgeRow($0, showLastSet: true) }
                }
            }
        } else {
            if let note {
                Section {
                    Label {
                        Text(note)
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textSecondary)
                    } icon: {
                        Image(systemName: "info.circle")
                            .foregroundStyle(StrandPalette.accent)
                    }
                }
            }
            if !doneBefore.isEmpty {
                Section("You did before") {
                    ForEach(doneBefore) { forgeRow($0, showLastSet: true) }
                }
            }
            Section("More") {
                Button { showingMusclePicker = true } label: {
                    Label("Find on a body picture", systemImage: "figure.stand")
                        .font(StrandFont.subhead.weight(.semibold))
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                if onSave != nil {
                    Button { showingNewExercise = true } label: {
                        Label("Create your own exercise", systemImage: "plus")
                            .font(StrandFont.subhead.weight(.semibold))
                            .foregroundStyle(StrandPalette.textPrimary)
                    }
                }
                Button { showingMediaManager = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "play.rectangle")
                            .foregroundStyle(StrandPalette.textSecondary)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Exercise animations")
                                .font(StrandFont.subhead.weight(.semibold))
                                .foregroundStyle(StrandPalette.textPrimary)
                            if !ExerciseMediaStore.shared.isAvailable && !ExerciseMediaStore.shared.isDisabled {
                                Text("Download once, \(ByteCountFormatter.string(fromByteCount: ExerciseMediaStore.shared.provider.approximateBytes, countStyle: .file))")
                                    .font(StrandFont.caption)
                                    .foregroundStyle(StrandPalette.textSecondary)
                            }
                        }
                    }
                }
            }
            let shown = filteredExercises
            if !shown.isEmpty {
                Section("All exercises") {
                    ForEach(shown) { forgeRow($0, showLastSet: false) }
                }
            }
        }
    }

    private var emptySearchRow: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.title2)
                .foregroundStyle(StrandPalette.textTertiary)
            Text("No matching exercises")
                .font(StrandFont.subhead.weight(.semibold))
            Text("Try another search or add your own exercise.")
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .listRowBackground(Color.clear)
    }

    private var forgeFilterBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                Menu {
                    Button("All muscles") { region = nil; muscle = nil }
                    Divider()
                    ForEach(TrainingBodyRegion.allCases.filter { $0 != .other }) { value in
                        Button {
                            region = region == value ? nil : value
                            muscle = nil
                        } label: {
                            HStack {
                                Text(TrainingDisplayNames.region(value))
                                if region == value { Image(systemName: "checkmark") }
                            }
                        }
                    }
                    Divider()
                    ForEach(TrainingMuscleCatalog.all) { item in
                        Button {
                            muscle = muscle == item.id ? nil : item.id
                            region = nil
                        } label: {
                            HStack {
                                Text(TrainingDisplayNames.muscle(item.id))
                                if muscle == item.id { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    forgeFilterPill(
                        title: muscle.map(TrainingDisplayNames.muscle)
                            ?? region.map(TrainingDisplayNames.region)
                            ?? String(localized: "Muscle"),
                        selected: region != nil || muscle != nil,
                        showsChevron: true)
                }

                Menu {
                    Button("Any equipment") { equipment = "all" }
                    if !availableEquipment.isEmpty {
                        Button("My equipment") { equipment = "available" }
                    }
                    Divider()
                    ForEach(equipmentOptions, id: \.self) { value in
                        Button {
                            equipment = equipment == value ? "all" : value
                        } label: {
                            HStack {
                                Text(TrainingDisplayNames.equipment(value))
                                if equipment == value { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    forgeFilterPill(
                        title: equipment == "all"
                            ? String(localized: "Equipment")
                            : equipment == "available"
                                ? String(localized: "My equipment")
                                : TrainingDisplayNames.equipment(equipment),
                        selected: equipment != "all",
                        showsChevron: true)
                }

                Button { favoritesOnly.toggle() } label: {
                    forgeFilterPill(
                        title: String(localized: "Favorites"),
                        systemImage: favoritesOnly ? "star.fill" : "star",
                        selected: favoritesOnly,
                        showsChevron: false)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, NoopMetrics.screenPadding)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.hidden)
        .background(StrandPalette.surfaceBase)
    }

    private func forgeFilterPill(title: String, systemImage: String? = nil, selected: Bool,
                                 showsChevron: Bool) -> some View {
        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(StrandFont.caption.weight(.semibold))
            }
            Text(title)
                .font(StrandFont.caption.weight(.semibold))
                .lineLimit(1)
            if showsChevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 36)
        .foregroundStyle(selected ? StrandPalette.forgeOnAccent : StrandPalette.textPrimary)
        .background(selected ? StrandPalette.forgeTrainingAccent : StrandPalette.surfaceRaised, in: Capsule())
    }

    private func forgeRow(_ exercise: TrainingExercise, showLastSet: Bool) -> some View {
        let subtitle = showLastSet ? forgeLastSubtitle(exercise) : forgeEquipmentSubtitle(exercise)
        return HStack(spacing: 12) {
            Button { selected = exercise } label: {
                HStack(spacing: 12) {
                    TrainingExercisePicture(exercise: exercise)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ExerciseNameText.title(exercise))
                            .font(StrandFont.subhead.weight(.semibold))
                            .foregroundStyle(StrandPalette.textPrimary)
                            .multilineTextAlignment(.leading)
                        Text(subtitle)
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let pick = pickAction {
                Button { pick(exercise) } label: {
                    Image(systemName: mode.actionSymbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(StrandPalette.forgeTrainingAccent)
                        .frame(width: 36, height: 36)
                        .background(StrandPalette.surfaceRaised, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("\(mode.actionTitle ?? String(localized: "Add")) \(ExerciseNameText.title(exercise))"))
            }
        }
        .padding(.vertical, 2)
        // On its own page the swipe from the left edge goes back.
        .swipeActions(edge: pushed ? .trailing : .leading) {
            Button {
                toggleFavorite(exercise.id)
            } label: {
                Label(favorites.contains(exercise.id) ? "Unfavorite" : "Favorite",
                      systemImage: favorites.contains(exercise.id) ? "star.slash" : "star.fill")
            }
            .tint(StrandPalette.metricAmber)
        }
    }

    private func forgeEquipmentSubtitle(_ exercise: TrainingExercise) -> String {
        exercise.equipmentIds.first.map(TrainingDisplayNames.equipment)
            ?? String(localized: "No equipment")
    }

    private func forgeLastSubtitle(_ exercise: TrainingExercise) -> String {
        let equip = forgeEquipmentSubtitle(exercise)
        guard let last = performance.latest(for: exercise.id) else {
            return equip
        }
        let bestSet = last.workingSets
            .compactMap { set -> (kg: Double, reps: Int?)? in
                guard let kg = set.weightKg, kg > 0 else { return nil }
                return (kg, set.completedReps)
            }
            .max { $0.kg < $1.kg }
        let unit = weightUnitSetting.unit
        if let bestSet {
            let weightText = TrainingPreferences.formattedWeight(bestSet.kg, unit: unit)
            if let reps = bestSet.reps, reps > 0 {
                return String(localized: "\(equip), last time \(weightText) × \(reps)")
            }
            return String(localized: "\(equip), last time \(weightText)")
        }
        return equip
    }

    private var filterChips: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ExerciseFilterChip(title: String(localized: "All"), selected: region == nil && !favoritesOnly) {
                        region = nil; favoritesOnly = false
                    }
                    if !favorites.isEmpty {
                        ExerciseFilterChip(title: String(localized: "Favorites"), systemImage: "star.fill",
                                           selected: favoritesOnly) { favoritesOnly.toggle() }
                    }
                    ForEach(TrainingBodyRegion.allCases.filter { $0 != .other }) { value in
                        ExerciseFilterChip(title: TrainingDisplayNames.region(value), selected: region == value) {
                            region = region == value ? nil : value
                        }
                    }
                }
                .padding(.horizontal, NoopMetrics.screenPadding)
                .padding(.top, 8)
            }
            .scrollIndicators(.hidden)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    filterChip(String(localized: "Any equipment"), id: "all")
                    if !availableEquipment.isEmpty {
                        filterChip(String(localized: "My equipment"), id: "available")
                    }
                    ForEach(equipmentOptions, id: \.self) { value in
                        filterChip(TrainingDisplayNames.equipment(value), id: value)
                    }
                }
                .padding(.horizontal, NoopMetrics.screenPadding)
                .padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)
        }
        .background {
            if NoopVisualStyle.skin != .forge { Rectangle().fill(.bar) }
        }
    }

    /// One row per lift: the same exercise from two catalogues shares its history (`ExerciseIdentity`).
    private var doneBefore: [TrainingExercise] {
        var seen = Set<String>()
        return exercises.filter {
            performance.records(for: $0.id, mode: $0.mode).sessionCount > 0
                && seen.insert(ExerciseIdentity.historyKey($0) ?? $0.id).inserted
        }
    }

    /// A row with the wearer's own record in place of the catalogue's description.
    private func doneBeforeRow(_ exercise: TrainingExercise) -> some View {
        let records = performance.records(for: exercise.id, mode: exercise.mode)
        let unit = weightUnitSetting.unit
        let subtitle = records.heaviestSetKg.map { TrainingPreferences.formattedWeight($0, unit: unit) }
            ?? String(localized: "\(records.sessionCount) sessions")
        return ExerciseLibraryRow(exercise: exercise, subtitle: subtitle,
                                  isFavorite: favorites.contains(exercise.id), mode: mode,
                                  onOpen: { selected = exercise },
                                  onAction: pickAction.map { pick in { pick(exercise) } },
                                  onToggleFavorite: { toggleFavorite(exercise.id) })
    }

    private func filterChip(_ title: String, id: String) -> some View {
        ExerciseFilterChip(title: title, selected: equipment == id) { equipment = id }
    }

    private func row(_ exercise: TrainingExercise) -> some View {
        ExerciseLibraryRow(exercise: exercise, subtitle: ExerciseLibraryRow.metadata(exercise),
                           isFavorite: favorites.contains(exercise.id), mode: mode,
                           onOpen: { selected = exercise },
                           onAction: pickAction.map { pick in { pick(exercise) } },
                           onToggleFavorite: { toggleFavorite(exercise.id) })
    }

    /// The row's quick action: the mode's pick, or adding to a running workout while browsing.
    private var pickAction: ((TrainingExercise) -> Void)? {
        mode == .browse ? onAddToWorkout : onPick
    }

    private var hasActiveFilters: Bool {
        region != nil || muscle != nil || measurement != nil || equipment != "all" || favoritesOnly
    }

    private func clearFilters() {
        region = nil
        muscle = nil
        measurement = nil
        equipment = "all"
        favoritesOnly = false
    }

    /// The region comes from the reviewed anatomy where there is one, so a filter can never disagree
    /// with the muscle map; an unmapped exercise falls back to its own primary muscle.
    private func bodyRegion(_ exercise: TrainingExercise) -> TrainingBodyRegion {
        TrainingLibraryPreparation.Info(exercise).region
    }

    private func matchesMuscle(_ exercise: TrainingExercise, _ muscleId: String) -> Bool {
        TrainingLibraryPreparation.Info(exercise).matchesMuscle(muscleId)
    }

    /// With a search the best hit first, else in the order of the shown names: the store sorts by the English title, which reads as no order once the names
    /// are translated (`ExerciseTitles`).
    private var filteredExercises: [TrainingExercise] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let listed = exercises.filter { exercise in
            let regionMatches = region == nil || bodyRegion(exercise) == region
            let muscleMatches = muscle.map { matchesMuscle(exercise, $0) } ?? true
            let measurementMatches = measurement == nil || exercise.mode == measurement
            let equipmentMatches = equipment == "all"
                || (equipment == "available" && matchesAvailableEquipment(exercise))
                || exercise.equipmentIds.map(TrainingDisplayNames.canonicalEquipment).contains(equipment)
            let favoriteMatches = !favoritesOnly || favorites.contains(exercise.id)
            return regionMatches && muscleMatches && measurementMatches && equipmentMatches && favoriteMatches
        }
        guard !needle.isEmpty else { return ExerciseTitles.sortedByShownTitle(listed) }
        // What the words ask for first, best hit first (abbreviations, any order, a slip of the finger), then what
        // only matches by its muscle or equipment. A near miss gives way when something matches as typed.
        let typed = listed.filter { matches($0, needle: needle) }
        let ranked = ExerciseSearch.ranked(needle, in: listed, recent: Set(doneBefore.map(\.id)), limit: 200)
        let typedIds = Set(typed.map(\.id)), rankedIds = Set(ranked.map(\.id))
        let rest = ExerciseTitles.sortedByShownTitle(typed.filter { !rankedIds.contains($0.id) })
        return !typed.isEmpty && rankedIds.isDisjoint(with: typedIds) ? rest + ranked : ranked + rest
    }

    private func matches(_ exercise: TrainingExercise, needle: String) -> Bool {
        ExerciseNameText.matches(exercise, query: needle)
            || (exercise.primaryMuscleId?.localizedCaseInsensitiveContains(needle) ?? false)
            || TrainingDisplayNames.muscle(exercise.primaryMuscleId).localizedCaseInsensitiveContains(needle)
            || exercise.equipmentIds.contains { TrainingDisplayNames.equipment($0).localizedCaseInsensitiveContains(needle) }
            || exercise.secondaryMuscleIds.contains { $0.localizedCaseInsensitiveContains(needle) }
            || exercise.equipmentIds.contains { $0.localizedCaseInsensitiveContains(needle) }
    }

    private var equipmentOptions: [String] {
        Array(Set(exercises.flatMap(\.equipmentIds).map(TrainingDisplayNames.canonicalEquipment))).sorted()
    }

    private var availableEquipment: Set<String> {
        TrainingPreferences.availableEquipment
    }

    private func matchesAvailableEquipment(_ exercise: TrainingExercise) -> Bool {
        TrainingPreferences.exercise(exercise, matches: availableEquipment)
    }

    private var favorites: Set<String> {
        Set(favoritePayload.split(separator: "\n").map(String.init))
    }

    private var favoriteExercises: [TrainingExercise] {
        ExerciseTitles.sortedByShownTitle(exercises.filter { favorites.contains($0.id) })
    }

    private func toggleFavorite(_ id: String) {
        var values = favorites
        if !values.insert(id).inserted { values.remove(id) }
        favoritePayload = values.sorted().joined(separator: "\n")
    }

    private func importCatalog(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let values = try TrainingLibraryPreparation.importedExercises(Data(contentsOf: url))
            values.forEach { onSave?($0) }
            message = String(localized: "The exercise catalog was imported.")
        } catch TrainingLibraryPreparation.ImportError.offlineStorageNotAllowed {
            message = String(localized: "This catalog does not allow local storage.")
        } catch {
            message = String(localized: "The exercise catalog could not be imported.")
        }
    }
}

private struct TrainingExerciseDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let exercise: TrainingExercise
    let isFavorite: Bool
    let records: TrainingPerformanceHistory.Records
    let recent: [TrainingPerformanceHistory.Entry]
    /// Every session of the exercise, oldest first, for the chart's longer ranges.
    var history: [TrainingPerformanceHistory.Entry] = []
    let onAddToWorkout: (() -> Void)?
    var actionTitle: String = String(localized: "Add to workout")
    let onToggleFavorite: () -> Void
    /// Whoever asked how the exercise goes reads that before their records.
    var instructionsFirst = false
    @ObservedObject private var media = ExerciseMediaStore.shared
    @State private var showingMediaManager = false
    @State private var chartRange: ChartRange = .quarter
    var weightUnitSetting = TrainingWeightUnitSetting()
    private var weightUnit: TrainingWeightUnit {
        weightUnitSetting.unit
    }

    /// How far back the history chart reaches.
    enum ChartRange: CaseIterable, Hashable {
        case month, quarter, year, all
        var title: String {
            switch self {
            case .month: return String(localized: "1M")
            case .quarter: return String(localized: "3M")
            case .year: return String(localized: "1Y")
            case .all: return String(localized: "All")
            }
        }
        var days: Int? {
            switch self {
            case .month: return 31
            case .quarter: return 92
            case .year: return 366
            case .all: return nil
            }
        }
    }

    var body: some View {
        let info = TrainingLibraryPreparation.Info(exercise)
        ScrollView {
            if NoopVisualStyle.skin == .forge {
                forgeContent(info)
            } else {
                VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                NoopCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(ExerciseNameText.title(exercise)).font(StrandFont.title1)
                                Text(modeTitle(exercise.mode))
                                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                            }
                            Spacer()
                            Button(action: onToggleFavorite) {
                                Image(systemName: isFavorite ? "star.fill" : "star")
                                    .font(.title3)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(isFavorite ? StrandPalette.metricAmber : StrandPalette.textSecondary)
                        }
                        LabeledContent("Primary muscle", value: info.primary.isEmpty ? muscle(nil) : info.primary.map { muscle($0) }.joined(separator: ", "))
                        if !info.secondary.isEmpty {
                            LabeledContent("Also involved", value: info.secondary.map { muscle($0) }.joined(separator: ", "))
                        }
                        LabeledContent("Equipment", value: exercise.equipmentIds.isEmpty
                                       ? String(localized: "No equipment")
                                       : exercise.equipmentIds.map(TrainingDisplayNames.equipment).joined(separator: ", "))
                    }
                }

                if let item = ExerciseMediaRegistry.shared.media(for: exercise) {
                    NoopCard {
                        VStack(alignment: .leading, spacing: 8) {
                            ExerciseMediaView(media: item, minHeight: 150, maxHeight: 280)
                            Text(ExerciseMediaStore.Provider.displayCredit)
                                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                        }
                    }
                } else if exercise.mediaId != nil {
                    ExerciseMediaDownloadCard(dismissible: false)
                }

                VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                    SectionHeader("How to perform it", overline: "Instructions")
                    NoopCard {
                        if ExerciseInstructions.steps(exercise).isEmpty {
                            Text("Instructions are not available for this exercise yet. You can still use it for logging.")
                                .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        } else {
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(Array(ExerciseInstructions.steps(exercise).enumerated()), id: \.offset) { index, instruction in
                                    HStack(alignment: .top, spacing: 10) {
                                        Text("\(index + 1)")
                                            .font(StrandFont.caption.weight(.bold))
                                            .frame(width: 24, height: 24)
                                            .background(StrandPalette.accent.opacity(0.12), in: Circle())
                                        Text(instruction).font(StrandFont.subhead)
                                    }
                                }
                            }
                        }
                    }
                }

                yourHistory

                NoopCard {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Content source").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                        Text(sourceTitle).font(StrandFont.subhead.weight(.semibold))
                        Text(sourceExplanation).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    }
                }
            }
            .padding(NoopMetrics.screenPadding)
            }
        }
        .forgeScreenBackground()
        .navigationTitle(Text("Exercise"))
        .safeAreaInset(edge: .bottom) {
            if let onAddToWorkout {
                Button(action: onAddToWorkout) {
                    Label(actionTitle, systemImage: "plus.circle.fill")
                        .frame(maxWidth: .infinity).padding(.vertical, 11)
                }
                .buttonStyle(.noopProminent).tint(StrandPalette.accent)
                .padding(NoopMetrics.screenPadding)
                .background(.ultraThinMaterial)
            }
        }
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .sheet(isPresented: $showingMediaManager) {
            NavigationStack { ExerciseMediaManagementView() }
        }
    }

    /// The new design: the wearer's best first, then their sessions, then how the exercise is done.
    private func forgeContent(_ info: TrainingLibraryPreparation.Info) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            HStack(alignment: .firstTextBaseline) {
                Text(ExerciseNameText.title(exercise)).font(StrandFont.title1).foregroundStyle(StrandPalette.textPrimary)
                Spacer(minLength: NoopMetrics.space2)
                Button(action: onToggleFavorite) {
                    Image(systemName: isFavorite ? "star.fill" : "star")
                        .font(StrandFont.headline)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(isFavorite ? StrandPalette.metricAmber : StrandPalette.textSecondary)
                .accessibilityLabel(Text("Favorite"))
            }
            if instructionsFirst { forgeInstructions }
            if let best = records.bestEstimatedOneRepMaxKg {
                HStack(alignment: .firstTextBaseline) {
                    Text(TrainingPreferences.formattedWeight(best, unit: weightUnit))
                        .font(StrandFont.number(44).monospacedDigit())
                        .foregroundStyle(StrandPalette.textPrimary)
                    Spacer(minLength: NoopMetrics.space2)
                    Text("Best 1RM · est.").font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }
            if !recent.isEmpty {
                forgeHistory
            } else {
                NoopCard {
                    Text("No sessions with this exercise yet. Once you log one, its records and history appear here.")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if !instructionsFirst { forgeInstructions }
            NoopCard {
                VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                    ForgeFactRow(label: "Primary muscle", value: info.primary.isEmpty ? muscle(nil) : info.primary.map { muscle($0) }.joined(separator: ", "))
                    if !info.secondary.isEmpty {
                        ForgeFactRow(label: "Also involved", value: info.secondary.map { muscle($0) }.joined(separator: ", "))
                    }
                    ForgeFactRow(label: "Equipment", value: exercise.equipmentIds.isEmpty
                                 ? String(localized: "No equipment")
                                 : exercise.equipmentIds.map(TrainingDisplayNames.equipment).joined(separator: ", "))
                    ForgeFactRow(label: "Content source", value: sourceTitle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(sourceExplanation).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(NoopMetrics.screenPadding)
    }

    /// How the exercise is done: its pictures when they are loaded and the steps in words.
    @ViewBuilder private var forgeInstructions: some View {
        ForgeSectionHeading("How to perform it").padding(.top, NoopMetrics.space2)
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                if let item = ExerciseMediaRegistry.shared.media(for: exercise) {
                    ExerciseMediaView(media: item, minHeight: 150, maxHeight: 280)
                    Text(ExerciseMediaStore.Provider.displayCredit)
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                } else if exercise.mediaId != nil {
                    ExerciseMediaDownloadCard(dismissible: false)
                }
                if ExerciseInstructions.steps(exercise).isEmpty {
                    Text("Instructions are not available for this exercise yet. You can still use it for logging.")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                } else {
                    ForEach(Array(ExerciseInstructions.steps(exercise).enumerated()), id: \.offset) { index, instruction in
                        HStack(alignment: .top, spacing: NoopMetrics.space2) {
                            Text("\(index + 1)")
                                .font(StrandFont.caption.weight(.bold))
                                .foregroundStyle(StrandPalette.textSecondary)
                                .frame(width: 20, alignment: .leading)
                            Text(instruction).font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The heaviest set of each recent session on a line, the sessions themselves under it.
    private var forgeHistory: some View {
        // The chart reads the whole history over a chosen range (openGym review 2026-12-05); the list under it
        // stays the last few sessions.
        let source = history.isEmpty ? Array(recent.reversed()) : history
        let allPoints = source.compactMap { entry -> TrendPoint? in
            guard let top = entry.workingSets.compactMap(\.weightKg).filter({ $0 > 0 }).max() else { return nil }
            return TrendPoint(date: Date(timeIntervalSince1970: TimeInterval(entry.startTs)), value: top)
        }
        let cutoff = chartRange.days.flatMap { Calendar.current.date(byAdding: .day, value: -$0, to: Date()) }
        let points = cutoff.map { cut in allPoints.filter { $0.date >= cut } } ?? allPoints
        let values = points.map(\.value)
        return NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Your history").font(StrandFont.title2).foregroundStyle(StrandPalette.textPrimary)
                    Spacer()
                    Text("\(records.sessionCount) sessions").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                }
                if allPoints.count >= 2 {
                    Picker("Range", selection: $chartRange) {
                        ForEach(ChartRange.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                if points.count < 2, allPoints.count >= 2 {
                    Text("Fewer than two sessions in this range.")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 130)
                }
                if points.count >= 2, let lo = values.min(), let hi = values.max() {
                    let range = (lo - 1)...(hi + 1)
                    // Training's orange: violet is Rest's colour (the Meaning Stays rule).
                    TrendChart(points: points, gradient: Gradient(colors: [StrandPalette.forgeTrainingAccent,
                                                                           StrandPalette.forgeTrainingAccent]),
                               valueRange: range, showsArea: false, height: 130,
                               valueFormat: { TrainingPreferences.formattedWeight($0, unit: weightUnit) },
                               accessibilityLabel: String(localized: "Heaviest set per session"),
                               yDomain: range)
                }
                ForEach(Array(recent.enumerated()), id: \.offset) { index, entry in
                    if index > 0 { Divider().overlay(StrandPalette.hairline) }
                    HStack(alignment: .firstTextBaseline) {
                        Text(Date(timeIntervalSince1970: TimeInterval(entry.startTs)), style: .date)
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        if !entry.isNative {
                            Text("Imported").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                        }
                        Spacer()
                        Text(sessionSummary(entry)).font(StrandFont.subhead.monospacedDigit())
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                    .frame(minHeight: 36)
                    .accessibilityElement(children: .combine)
                }
                if records.bestEstimatedOneRepMaxKg != nil {
                    Text("The estimated one-rep maximum is a projection from your logged sets, not a lift you performed.")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Everything this exercise has produced so far, from native and resolved imported sessions alike.
    @ViewBuilder private var yourHistory: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Your history", overline: "This exercise")
            NoopCard {
                if records.sessionCount == 0 {
                    Text("No sessions with this exercise yet. Once you log one, its records and history appear here.")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                } else {
                    VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3),
                                  spacing: 10) {
                            historyFact(String(localized: "Sessions"), records.sessionCount.formatted())
                            historyFact(String(localized: "Heaviest"), records.heaviestSetKg
                                .map { TrainingPreferences.formattedWeight($0, unit: weightUnit) } ?? "—")
                            historyFact(String(localized: "Best 1RM · est."), records.bestEstimatedOneRepMaxKg
                                .map { TrainingPreferences.formattedWeight($0, unit: weightUnit) } ?? "—")
                        }
                        if !recent.isEmpty {
                            Divider().overlay(StrandPalette.hairline)
                            ForEach(Array(recent.enumerated()), id: \.offset) { _, entry in
                                HStack(alignment: .firstTextBaseline) {
                                    Text(Date(timeIntervalSince1970: TimeInterval(entry.startTs)), style: .date)
                                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                                    if !entry.isNative {
                                        Text("Imported").font(StrandFont.caption)
                                            .foregroundStyle(StrandPalette.textTertiary)
                                    }
                                    Spacer()
                                    Text(sessionSummary(entry)).font(StrandFont.caption.monospacedDigit())
                                        .foregroundStyle(StrandPalette.textSecondary)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                        if records.bestEstimatedOneRepMaxKg != nil {
                            Text("The estimated one-rep maximum is a projection from your logged sets, not a lift you performed.")
                                .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private func historyFact(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(StrandFont.number(18)).foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func sessionSummary(_ entry: TrainingPerformanceHistory.Entry) -> String {
        let working = entry.workingSets
        let best = working.compactMap(\.weightKg).filter { $0 > 0 }.max()
        let sets = String(localized: "\(working.count) sets")
        guard let best else { return sets }
        return "\(sets) · \(TrainingPreferences.formattedWeight(best, unit: weightUnit))"
    }

    private func muscle(_ value: String?) -> String {
        TrainingDisplayNames.muscle(value)
    }

    private func modeTitle(_ mode: TrainingMeasurementMode) -> String {
        switch mode {
        case .weightReps: return String(localized: "Weight and repetitions")
        case .bodyweightReps: return String(localized: "Bodyweight repetitions")
        case .weightedBodyweight: return String(localized: "Weighted bodyweight")
        case .assistedBodyweight: return String(localized: "Assisted bodyweight")
        case .repetitions: return String(localized: "Repetitions")
        case .duration: return String(localized: "Duration")
        case .distanceDuration: return String(localized: "Distance and duration")
        case .weightDuration: return String(localized: "Weight and duration")
        case .distanceWeight: return String(localized: "Weight and distance")
        }
    }

    private var sourceTitle: String {
        switch exercise.source {
        case .noop: return "NOOP"
        case .user: return String(localized: "Created by you")
        case .exerciseDB: return "ExerciseDB"
        case .imported: return String(localized: "Imported")
        }
    }

    private var sourceExplanation: String {
        switch exercise.source {
        case .noop: return String(localized: "Included in the offline starter library.")
        case .user: return String(localized: "Stored locally with your training data.")
        case .exerciseDB: return String(localized: "Provider content is shown only under the provider's applicable rights.")
        case .imported: return String(localized: "Imported metadata keeps its original source reference.")
        }
    }
}

struct ExerciseMediaManagementView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var media = ExerciseMediaStore.shared
    @State private var showingDisclosure = false
    /// Set when the disclosure was opened to replace the installed pack: its confirmation deletes the
    /// old files first, so cancelling the sheet leaves the working pack in place.
    @State private var replacingPack = false
    @State private var manifest: MediaManifest?

    var body: some View {
        Form {
            if NoopVisualStyle.skin == .forge {
                // The new design's anatomy: the state on the list, the explanation as each group's footer.
                Section {
                    stateRow
                } header: {
                    Text("Optional exercise media")
                } footer: {
                    Text("Exercise logging, routines and analytics work without media. NOOP does not bundle, host or mirror these files.")
                }
                Section {
                    LabeledContent("Source", value: media.provider.source.host ?? media.provider.source.absoluteString)
                    LabeledContent("Rights holder", value: media.provider.rightsHolder)
                    if let manifest {
                        LabeledContent("Downloaded files", value: manifest.fileCount.formatted())
                        LabeledContent("Archive checksum", value: String(manifest.archiveSHA256.prefix(16)))
                    }
                } header: {
                    Text("Source and rights")
                } footer: {
                    VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                        Text(media.provider.attribution)
                        Text(media.provider.rightsStatus)
                        Text("A user-initiated download does not create any additional licence through NOOP.")
                    }
                }
            } else {
            Section("Optional exercise media") {
                Text("Exercise logging, routines and analytics work without media. NOOP does not bundle, host or mirror these files.")
                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                stateRow
            }
            Section("Source and rights") {
                LabeledContent("Source", value: media.provider.source.host ?? media.provider.source.absoluteString)
                LabeledContent("Rights holder", value: media.provider.rightsHolder)
                if let manifest {
                    LabeledContent("Downloaded files", value: manifest.fileCount.formatted())
                    LabeledContent("Archive checksum", value: String(manifest.archiveSHA256.prefix(16)))
                }
                Text(media.provider.attribution).font(StrandFont.caption)
                Text(media.provider.rightsStatus).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                Text("A user-initiated download does not create any additional licence through NOOP.")
                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
            }
            }
            Section("Controls") {
                if media.isWithdrawn {
                    Label("NOOP has withdrawn this media provider. Exercises, routines and analytics are unaffected.",
                          systemImage: "nosign")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                } else {
                    Toggle("Disable this media provider", isOn: Binding(get: { media.isDisabled }, set: { media.setDisabled($0) }))
                }
                if media.isAvailable, !media.isDisabled {
                    Button("Delete and download again") {
                        replacingPack = true
                        showingDisclosure = true
                    }
                } else if !media.isDisabled {
                    Button(media.canResumeDownload ? "Resume download" : "Download media") {
                        replacingPack = false
                        showingDisclosure = true
                    }
                }
                if case .downloading = media.state { Button("Cancel download", role: .cancel) { media.cancel() } }
                // Also offered for a failed or half-finished transfer, which otherwise had no way back
                // to a clean start.
                if media.hasDownloadedData {
                    Button("Delete downloaded media", role: .destructive) { media.deleteMedia() }
                }
            }
        }
        .forgeListBackground()
        .navigationTitle(Text("Exercise media"))
        .task(id: media.state) { manifest = media.installedManifest() }
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .sheet(isPresented: $showingDisclosure) {
            NavigationStack {
                ExerciseMediaDisclosureView(provider: media.provider) {
                    showingDisclosure = false
                    if replacingPack { media.deleteMedia() }
                    media.download()
                }
            }
        }
    }

    @ViewBuilder private var stateRow: some View {
        switch media.state {
        case .unavailable: Label("Not downloaded", systemImage: "arrow.down.circle")
        case .ready(let bytes): Label(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file), systemImage: "checkmark.circle")
        case .downloading(let progress): ProgressView("Downloading", value: progress)
        case .installing: ProgressView { Text("Checking and installing") }
        case .failed(let message): Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
        case .disabled: Label("Provider disabled", systemImage: "nosign")
        }
    }
}

/// Offers the optional animation pack where it is useful — the top of the library, an exercise without
/// its animation — and shows progress once started. Hidden once the pack is installed, while the provider
/// is withdrawn or switched off, and (for the library banner) after the wearer dismisses it.
struct ExerciseMediaDownloadCard: View {
    let dismissible: Bool
    @ObservedObject private var media = ExerciseMediaStore.shared
    @AppStorage("training.exerciseMedia.bannerDismissed") private var dismissed = false
    @State private var showingDisclosure = false

    var body: some View {
        if !media.isAvailable, !media.isDisabled, !(dismissible && dismissed) {
            VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                HStack(alignment: .firstTextBaseline) {
                    Label("Exercise animations", systemImage: "figure.strengthtraining.traditional")
                        .font(StrandFont.subhead.weight(.semibold))
                    Spacer()
                    if dismissible {
                        Button { dismissed = true } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).foregroundStyle(StrandPalette.textTertiary)
                            .accessibilityLabel(Text("Hide"))
                    }
                }
                switch media.state {
                case .downloading(let progress):
                    ProgressView(value: progress) { Text("Downloading") }
                    Button("Cancel download", role: .cancel) { media.cancel() }.font(StrandFont.caption)
                case .installing:
                    ProgressView { Text("Checking and installing") }
                case .failed(let message):
                    Text(message).font(StrandFont.caption).foregroundStyle(StrandPalette.statusCritical)
                    downloadButton
                default:
                    Text("Every exercise works without them. Download the optional pack once to see how each one is done.")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    downloadButton
                }
            }
            .padding(.vertical, NoopMetrics.space1)
            .sheet(isPresented: $showingDisclosure) {
                NavigationStack {
                    ExerciseMediaDisclosureView(provider: media.provider) {
                        showingDisclosure = false
                        media.download()
                    }
                }
            }
        }
    }

    private var downloadButton: some View {
        Button {
            showingDisclosure = true
        } label: {
            Label(media.canResumeDownload
                  ? String(localized: "Resume download")
                  : String(localized: "Download · \(ByteCountFormatter.string(fromByteCount: media.provider.approximateBytes, countStyle: .file))"),
                  systemImage: "arrow.down.circle")
        }
        .font(StrandFont.subhead.weight(.semibold))
    }
}

/// Everything the wearer must see before an external media download starts. The download begins only
/// from this screen's explicit confirmation.
private struct ExerciseMediaDisclosureView: View {
    @Environment(\.dismiss) private var dismiss
    let provider: ExerciseMediaStore.Provider
    let onDownload: () -> Void

    var body: some View {
        Form {
            Section("Source and rights") {
                LabeledContent("Download endpoint") {
                    Text(provider.source.absoluteString)
                        .font(StrandFont.caption)
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                }
                LabeledContent("Rights holder", value: provider.rightsHolder)
                Text(provider.attribution).font(StrandFont.caption)
                Text(provider.rightsStatus)
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.statusWarningForeground)
            }
            Section("Download") {
                LabeledContent("Approximate size",
                               value: ByteCountFormatter.string(fromByteCount: provider.approximateBytes,
                                                                countStyle: .file))
                Text("The files are downloaded directly from this external source into private storage on this device and are excluded from backups. A network connection is required.")
                Text("NOOP does not bundle, host, mirror or proxy these files. A download you start does not create any additional licence through NOOP.")
                Text("Training, routines, workout logging and analytics work fully without media. You can delete the downloaded files at any time.")
            }
            .font(StrandFont.caption)
            .foregroundStyle(StrandPalette.textSecondary)
        }
        .forgeListBackground()
        .navigationTitle(Text("Download external media?"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Download from external source", action: onDownload)
            }
        }
    }
}

private struct ExerciseDBSourceView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var repo: Repository
    let onImport: ([TrainingExercise]) -> Void
    @AppStorage("training.exerciseDB.endpoint") private var endpoint =
        ExerciseDBProviderClient.defaultEndpoint
    @AppStorage("training.exerciseDB.header") private var headerName = ExerciseDBProviderClient.defaultHeader
    @State private var key = ""
    @State private var results: [TrainingExercise] = []
    @State private var selected = Set<String>()
    @State private var loading = false
    @State private var errorMessage: String?
    @State private var hasStoredKey = false

    var body: some View {
        Form {
            Section {
                TextField("HTTPS exercise endpoint", text: $endpoint)
                    .trainingTechnicalTextInput().disabled(loading)
                TextField("API key header", text: $headerName)
                    .trainingTechnicalTextInput().disabled(loading)
                SecureField(hasStoredKey ? "Stored key — enter to replace" : "API key, if required", text: $key)
                    .disabled(loading)
                if hasStoredKey {
                    Button("Remove stored key", role: .destructive) {
                        ExerciseDBCredentials.clear(); hasStoredKey = false; key = ""; results = []; selected = []
                    }
                }
                Button {
                    Task { await load() }
                } label: {
                    if loading { ProgressView().frame(maxWidth: .infinity) }
                    else { Label("Load exercises", systemImage: "arrow.down.circle").frame(maxWidth: .infinity) }
                }
                .disabled(loading || !endpoint.lowercased().hasPrefix("https://"))
            } header: {
                Text("Personal provider access")
            } footer: {
                Text("A key is stored securely on this device and used only for the endpoint you choose. NOOP reads one page and sends no workout or health data.")
            }

            if !results.isEmpty {
                Section {
                    Button(selected.count == results.count ? "Clear selection" : "Select all") {
                        selected = selected.count == results.count ? [] : Set(results.map(\.id))
                    }
                    ForEach(results) { exercise in
                        Toggle(isOn: Binding(get: { selected.contains(exercise.id) }, set: { enabled in
                            if enabled { selected.insert(exercise.id) } else { selected.remove(exercise.id) }
                        })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(exercise.title)
                                Text(exercise.primaryMuscleId.map(TrainingDisplayNames.muscle)
                                     ?? String(localized: "Muscle not mapped"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: { Text("Preview") }
                  footer: {
                    Text("Only selected exercise definitions are stored. Workout rows retain the exercise id, not instructions or media files.")
                  }
            }

            if let errorMessage {
                Section { Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            }
        }
        .forgeListBackground()
        .navigationTitle(Text("ExerciseDB"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add selected") { onImport(results.filter { selected.contains($0.id) }) }
                    .disabled(selected.isEmpty)
            }
        }
        .onAppear { hasStoredKey = ExerciseDBCredentials.read() != nil }
        .onChange(of: endpoint) { _ in results = []; selected = [] }
        .onChange(of: headerName) { _ in results = []; selected = [] }
        .onChange(of: key) { _ in results = []; selected = [] }
    }

    @MainActor private func load() async {
        loading = true; errorMessage = nil; results = []; selected = []
        let supplied = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !supplied.isEmpty {
            guard ExerciseDBCredentials.save(supplied) else {
                loading = false; errorMessage = String(localized: "The API key could not be saved securely.")
                return
            }
            hasStoredKey = true
        }
        do {
            let values = try await ExerciseDBProviderClient.fetch(
                endpoint: endpoint, key: supplied.isEmpty ? ExerciseDBCredentials.read() : supplied,
                headerName: headerName)
            let existing = await repo.nativeTrainingExercises()
            results = try ExerciseDBProviderClient.keepingMeasurementIdentity(values, existing: existing)
            selected = Set(results.map(\.id))
        } catch {
            errorMessage = String(localized: "The provider could not be reached or returned an unsupported response.")
        }
        loading = false
    }
}

private extension View {
    @ViewBuilder
    func trainingTechnicalTextInput() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
        self
        #endif
    }
}

private struct TrainingCustomExerciseEditor: View {
    @Environment(\.dismiss) private var dismiss
    let onSave: (TrainingExercise) -> Void
    @State private var name = ""
    @State private var mode = TrainingMeasurementMode.weightReps
    @State private var primaryMuscle = "chest"
    @State private var equipment = ""
    @State private var instruction = ""
    @State private var unilateral = false

    var body: some View {
        Form {
            Section("Exercise") {
                TextField("Name", text: $name)
                Picker("Tracking", selection: $mode) {
                    ForEach(TrainingMeasurementMode.allCases, id: \.rawValue) { value in
                        Text(modeLabel(value)).tag(value)
                    }
                }
                Toggle("Track left and right separately", isOn: $unilateral)
            }
            Section("Muscle and equipment") {
                Picker("Primary muscle", selection: $primaryMuscle) {
                    ForEach(TrainingMuscleCatalog.all) { muscle in Text(TrainingDisplayNames.muscle(muscle.id)).tag(muscle.id) }
                }
                TextField("Equipment, optional", text: $equipment)
            }
            Section("Instructions") {
                TextField("One clear instruction, optional", text: $instruction, axis: .vertical)
            }
            Section {
                Text("Custom exercises stay on this device and can be used in routines and freestyle workouts.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .forgeListBackground()
        .navigationTitle(Text("New exercise"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    guard let exercise = TrainingLibraryPreparation.customExercise(title: name, mode: mode,
                        primary: primaryMuscle, equipment: equipment, instruction: instruction,
                        unilateral: unilateral) else { return }
                    onSave(exercise)
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func modeLabel(_ value: TrainingMeasurementMode) -> String {
        switch value {
        case .weightReps: return String(localized: "Weight and repetitions")
        case .bodyweightReps: return String(localized: "Bodyweight repetitions")
        case .weightedBodyweight: return String(localized: "Weighted bodyweight")
        case .assistedBodyweight: return String(localized: "Assisted bodyweight")
        case .repetitions: return String(localized: "Repetitions")
        case .duration: return String(localized: "Duration")
        case .distanceDuration: return String(localized: "Distance and duration")
        case .weightDuration: return String(localized: "Weight and duration")
        case .distanceWeight: return String(localized: "Weight and distance")
        }
    }
}

/// The library's exercise page, opened from a running workout's exercise name: no add action, the
/// favourite star shared with the library.
struct TrainingExerciseDetailSheet: View {
    let exercise: TrainingExercise
    let performance: TrainingPerformanceHistory
    @AppStorage("training.favoriteExerciseIds") private var favoritePayload = ""

    private let instructionsFirst: Bool

    init(exercise: TrainingExercise, performance: TrainingPerformanceHistory, instructionsFirst: Bool = false) {
        self.exercise = exercise
        self.performance = performance
        self.instructionsFirst = instructionsFirst
    }

    private var favorites: Set<String> { Set(favoritePayload.split(separator: "\n").map(String.init)) }

    var body: some View {
        NavigationStack {
            TrainingExerciseDetailView(
                exercise: exercise, isFavorite: favorites.contains(exercise.id),
                records: performance.records(for: exercise.id, mode: exercise.mode),
                recent: Array(performance.entries(for: exercise.id).reversed().prefix(5)),
                history: performance.entries(for: exercise.id),
                onAddToWorkout: nil,
                onToggleFavorite: {
                    var values = favorites
                    if !values.insert(exercise.id).inserted { values.remove(exercise.id) }
                    favoritePayload = values.sorted().joined(separator: "\n")
                },
                instructionsFirst: instructionsFirst)
        }
    }
}
