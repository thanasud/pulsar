import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore
import StrandCore

/// Carries the measured natural height of the Sport picker's floating suggestion panel up to the
/// view, so the overlay can size itself to its content (capped) rather than to the text field.
private struct SuggestionsHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

// MARK: - Workout editor
//
// Add a workout, or edit one, as one or several parts with rests between them (three football matches in an
// evening). The parts, the open one and the steps back live in `WorkoutPartsEditor`; this draws them. Each edge
// of a part moves only itself and the length is a result, so nothing on the page fights with anything else.
// A new workout is one part.
//
// On save the caller writes the parts through `Repository.saveWorkoutParts`. The sheet closes only when that
// worked; otherwise everything stays as it is and can be saved again.

struct ManualWorkoutSheet: View {
    /// Writes the parts in place of `replacing` (empty for a new workout). `typedKcal` is the total the wearer
    /// typed now, nil when they left the calories alone. False when nothing was saved.
    typealias Save = (_ parts: [WorkoutRow], _ replacing: [WorkoutRow], _ typedKcal: Double?) async -> Bool

    /// The row being edited, or nil for a new workout.
    let editing: WorkoutRow?
    /// The form is filled from a read-only row, but saving adds a workout and replaces nothing.
    private let isCopy: Bool
    let onSave: Save
    /// Where the heart rate, the stored parts and the found stretches come from. nil hides them (previews).
    let hrSource: Repository?

    #if DEBUG
    /// The part a screenshot route opens the editor with.
    var demoOpenPart: Int?
    #endif

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var editor: WorkoutPartsEditor
    /// The stored parts `editor` was opened with.
    @State private var replacing: [WorkoutRow] = []
    @State private var isLoaded: Bool
    /// Set once the wearer picks another day, so a late `loadParts()` never resets their choice.
    @State private var userChangedDay = false
    /// A route, a recording or laps describe the workout as one piece: it is not split or added to.
    @State private var staysWhole = false
    /// Calories the wearer typed stay when the times change; an estimate is worked out again.
    @State private var kcalIsTyped = false
    @State private var buckets: [HRBucket] = []
    @State private var found: [ActivitySuggestions.Suggestion] = []

    @State private var sport: String
    private let openedSport: String
    @State private var picksSport: Bool
    /// What is typed into the sport field: a search, or the name of a sport the catalogue does not know.
    @State private var sportText = ""
    @State private var sportBeforeTyping = ""
    @State private var picksDate = false
    @State private var showsDetails = false

    /// The optional fields as typed; nil while the wearer left them alone, so what is stored stays exact.
    @State private var typedDistance: String?
    @State private var typedAvgHr: String?
    @State private var typedKcal: String?
    @State private var typedNotes: String?

    private struct Wheel: Equatable {
        let id: Int
        let edge: WorkoutParts.Edge
    }
    @State private var wheel: Wheel?
    @State private var wheelDate = Date()

    @State private var isSaving = false
    @State private var saveFailed = false
    @State private var asksToLeave = false

    /// Exercise-distance choice. Unset follows the original combined setting for existing installs.
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceSystemRaw = ""
    private var distanceUnitSystem: UnitSystem {
        UnitPrefs.resolveDistance(
            system: UnitSystem(rawValue: unitSystemRaw) ?? .metric,
            override: distanceSystemRaw)
    }
    private var distanceUnit: String { UnitFormatter.distanceUnit(distanceUnitSystem) }

    /// Focus for the fields so the keyboard Done button can resign them: the decimal pad has no return key.
    private enum Field: Hashable { case sport, avgHr, calories, distance, notes }
    @FocusState private var focusedField: Field?

    /// Measured natural height of the floating suggestion panel's content, so the overlay can size
    /// itself (capped at 168) instead of being squeezed to the text field's height. See `suggestionList`.
    @State private var suggestionsHeight: CGFloat = 0

    /// `prefill` seeds a NEW workout with its parts; `prefillIsGuess` when their times are only a proposal, e.g. the
    /// goals' "add the workout" for yesterday. `editing` wins when both are given.
    init(editing: WorkoutRow? = nil, isCopy: Bool = false, prefill: [WorkoutRow] = [], prefillIsGuess: Bool = false,
         hrSource: Repository? = nil, onSave: @escaping Save) {
        self.editing = editing
        self.isCopy = isCopy
        self.onSave = onSave
        self.hrSource = hrSource
        let editor: WorkoutPartsEditor
        if let editing {
            editor = WorkoutPartsEditor(parts: [editing], isStored: !isCopy)
        } else if !prefill.isEmpty {
            editor = WorkoutPartsEditor(parts: prefill, isStored: false, isGuess: prefillIsGuess)
        } else {
            // 45 minutes that end now: the workout just finished is the one most often logged by hand.
            editor = .new(nowTs: Int(Date().timeIntervalSince1970))
        }
        _editor = State(initialValue: editor)
        _isLoaded = State(initialValue: editing == nil || hrSource == nil)
        // The LOCALE-STABLE editable form, not the localized display: it is persisted verbatim on save, and a
        // translated word would split cross-source dedup per language.
        let opened = (editing ?? prefill.first).map { WorkoutSource.editableSport($0.sport) } ?? ""
        openedSport = opened
        _sport = State(initialValue: opened)
        _picksSport = State(initialValue: opened.isEmpty)
    }

    // MARK: - Page

    var body: some View {
        page
            .task { await loadParts() }
            .task(id: FoundKey(day: Calendar.current.startOfDay(for: Self.date(editor.startTs)), isLoaded: isLoaded)) {
                await loadFound()
            }
            .interactiveDismissDisabled(hasChanges || isSaving)
            // Lets the user dismiss the decimal pad (which has no return key) and reach Cancel/Add.
            .keyboardDoneToolbar($focusedField)
    }

    @ViewBuilder private var page: some View {
        #if os(macOS)
        VStack(spacing: NoopMetrics.space4) {
            Text(title).font(StrandFont.title2).foregroundStyle(StrandPalette.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            ScrollView { cards }
            HStack(spacing: NoopMetrics.space3) {
                NoopButton("Cancel", kind: .tertiary) { leave() }
                    .leaveDialog($asksToLeave) { dismiss() }
                undoButton
                Spacer()
                NoopButton(saveTitle, systemImage: "checkmark", kind: .primary) { save() }
                    .disabled(!canSave)
                    .accessibilityLabel(editing == nil ? "Add workout" : "Save workout")
            }
        }
        .padding(NoopMetrics.space6)
        .frame(width: 460, height: 680)
        .background(NoopChromeSurface())
        #else
        // The bar stays put and only the cards scroll, so the keyboard has something to push and Save, with the
        // reason when it is off, is always in reach (#450).
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, NoopMetrics.space5)
                .padding(.top, NoopMetrics.space4)
            ScrollView {
                cards
                    .padding(.horizontal, NoopMetrics.space5)
                    .padding(.top, NoopMetrics.space2)
                    .padding(.bottom, NoopMetrics.space6)
            }
            // #697/#horizontal-swipe parity, see ScreenScaffold.
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollDismissesKeyboard(.interactively)
        }
        .frame(maxWidth: .infinity)
        .noopSheetPresentation(largeFirst: true)
        .background(NoopChromeSurface())
        #endif
    }

    private var title: LocalizedStringKey {
        if editing != nil { return "Edit Workout" }
        return NoopVisualStyle.skin == .forge ? "Past workout" : "Add Workout"
    }
    private var saveTitle: LocalizedStringKey { editing == nil ? "Add" : "Save" }

    #if os(iOS)
    private var topBar: some View {
        ZStack {
            Text(title)
                .font(StrandFont.headline)
                .foregroundStyle(StrandPalette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 0) {
                Button { leave() } label: {
                    Text("Cancel").foregroundStyle(StrandPalette.accent)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .leaveDialog($asksToLeave) { dismiss() }
                Spacer()
                undoButton
                Button { save() } label: {
                    Text(saveTitle).fontWeight(.semibold)
                        .foregroundStyle(canSave ? StrandPalette.accent : StrandPalette.textTertiary)
                        .opacity(isSaving ? 0 : 1)
                        .overlay { if isSaving { ProgressView() } }
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .disabled(!canSave)
                .accessibilityLabel(editing == nil ? "Add workout" : "Save workout")
            }
            .buttonStyle(.plain)
        }
    }
    #endif

    @ViewBuilder private var undoButton: some View {
        if editor.canUndo {
            Button {
                change { $0.undo() }
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(StrandFont.body.weight(.semibold))
                    .foregroundStyle(StrandPalette.accent)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Undo")
            .transition(.opacity)
        }
    }

    private var cards: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Without a sport the card below already asks for one.
            if let note = saveFailed ? String(localized: "Could not save. Try again.")
                : isLoaded && !trimmedSport.isEmpty ? reason : nil {
                noteRow(note)
            }
            headCard
                // The sport search floats over the cards below it.
                .zIndex(1)
            LoadingFade(loaded: isLoaded) {
                Color.clear.frame(height: 220)
            } content: {
                VStack(alignment: .leading, spacing: 14) {
                    if let hrSource {
                        NoopCard {
                            WorkoutSpanPicker(repo: hrSource, editor: $editor, buckets: $buckets, title: chartTitle)
                        }
                    }
                    partsCard
                    if !staysWhole {
                        ForEach(unusedFound) { foundCard($0) }
                        if editor.canAddPart(nowTs: Self.now) { addPartButton }
                    }
                    detailsCard
                }
            }
        }
        .animation(NoopMotion.gated(StrandMotion.fade, reduced: reduceMotion), value: reason)
    }

    // MARK: - Head: sport, date, time played

    private var headCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                HStack(spacing: 14) {
                    WorkoutTypeIcon(workoutType: sport.isEmpty ? "Other" : sport, size: 24, weight: .semibold,
                                    color: StrandPalette.effortColor)
                        .frame(width: 48, height: 48)
                        .background(StrandPalette.effortColor.opacity(0.16), in: Circle())
                    // Two buttons of 44 points in a card two lines high: each reaches into the card's own margin.
                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                            toggle($picksSport)
                        } label: {
                            HStack(spacing: 6) {
                                Text(sportName)
                                    .font(.system(.title3, design: .rounded).weight(.semibold))
                                    .foregroundStyle(trimmedSport.isEmpty ? StrandPalette.textSecondary : StrandPalette.textPrimary)
                                    .lineLimit(1).minimumScaleFactor(0.7)
                                chevron(isOpen: picksSport)
                            }
                            .frame(minHeight: 44, alignment: .bottomLeading)
                            .contentShape(Rectangle())
                        }
                        .padding(.top, -16)
                        .accessibilityLabel("Sport")
                        .accessibilityValue(sportName)
                        Button {
                            toggle($picksDate)
                        } label: {
                            Text(whenLine)
                                .font(StrandFont.footnote)
                                .monospacedDigit()
                                .foregroundStyle(StrandPalette.textSecondary)
                                .contentTransition(.numericText())
                                .lineLimit(1).minimumScaleFactor(0.8)
                                .frame(minHeight: 44, alignment: .topLeading)
                                .contentShape(Rectangle())
                        }
                        .padding(.bottom, -20)
                        .accessibilityLabel("Date")
                        .accessibilityValue(whenLine)
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(verbatim: String(format: "%d:%02d", editor.playedMinutes / 60, editor.playedMinutes % 60))
                            .font(.system(.title2, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(StrandPalette.textPrimary)
                            .contentTransition(.numericText())
                        Text(editor.parts.count > 1 ? "played" : "Duration")
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                .animation(NoopMotion.gated(NoopMotion.value, reduced: reduceMotion), value: editor.playedMinutes)
                if picksSport {
                    VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                        ForgeFlowLayout {
                            ForEach(sportChips, id: \.self) { name in
                                ForgeFilterChip(title: WorkoutSource.localizedDisplaySport(name), isSelected: sport == name) {
                                    choose(name)
                                }
                            }
                        }
                        sportField
                    }
                    .transition(.opacity)
                }
                if picksDate {
                    DatePicker("Date", selection: dayBinding, in: ...Date(), displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .labelsHidden()
                        .tint(StrandPalette.effortColor)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func chevron(isOpen: Bool) -> some View {
        Image(systemName: isOpen ? "chevron.up" : "chevron.down")
            .font(StrandFont.caption.weight(.semibold))
            .foregroundStyle(StrandPalette.textTertiary)
            .accessibilityHidden(true)
    }

    private var sportName: String {
        trimmedSport.isEmpty ? String(localized: "Choose a sport") : WorkoutSource.localizedDisplaySport(trimmedSport)
    }

    /// "Thu 24 Dec 19:02 to 20:41"
    private var whenLine: String {
        let day = Self.date(editor.startTs)
            .formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(AppLanguage.activeLocale))
        return day + " " + String(localized: "\(clock(editor.startTs)) to \(clock(editor.endTs))")
    }

    /// Another day moves every part, and closes the calendar: a day is one tap.
    private var dayBinding: Binding<Date> {
        Binding(get: { Self.date(editor.startTs) },
                set: { day in
                    userChangedDay = true
                    change { $0.moveToDay(of: day) }
                    toggle($picksDate)
                })
    }

    // MARK: - Parts

    private var partsCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 0) {
                if editor.parts.count == 1, let part = editor.parts.first {
                    // One part needs no name and no list: its times are the workout's.
                    partEditor(part)
                } else {
                    ForEach(Array(editor.parts.enumerated()), id: \.element.id) { i, part in
                        partRow(part, title: WorkoutPartLabel.title(i, sport: trimmedSport))
                        if editor.openID == part.id { partEditor(part).transition(.opacity) }
                        if let rest = editor.restMinutes(after: part.id) { WorkoutRestLabel(minutes: rest) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var chartTitle: String {
        guard let i = editor.openIndex else { return String(localized: "Heart rate") }
        guard editor.parts.count > 1 else { return String(localized: "Drag the edges to adjust") }
        return WorkoutParts.playsMatches(trimmedSport)
            ? String(localized: "Drag the edges to adjust match \(i + 1)")
            : String(localized: "Drag the edges to adjust part \(i + 1)")
    }

    private func partRow(_ part: WorkoutPartsEditor.Part, title: String) -> some View {
        Button {
            wheel = nil
            withAnimation(NoopMotion.gated(NoopMotion.card, reduced: reduceMotion)) { editor.open(part.id) }
        } label: {
            HStack(spacing: 12) {
                WorkoutPartLabel(title: title, row: part.row, average: average(of: part))
                chevron(isOpen: editor.openID == part.id)
            }
            .contentTransition(.numericText())
            .animation(NoopMotion.gated(NoopMotion.value, reduced: reduceMotion), value: part.row)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private func partEditor(_ part: WorkoutPartsEditor.Part) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { timeBox(.start, of: part); timeBox(.end, of: part) }
                VStack(spacing: 10) { timeBox(.start, of: part); timeBox(.end, of: part) }
            }
            if let wheel, wheel.id == part.id { timeWheel(wheel).transition(.opacity) }
            let splits = !staysWhole && editor.canSplit(part.id), removes = editor.parts.count > 1
            if splits || removes {
                HStack {
                    if splits {
                        Button { change { $0.split(part.id) } } label: {
                            Text("Split in two").foregroundStyle(StrandPalette.accent)
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }
                    }
                    Spacer()
                    if removes {
                        Button { change { $0.remove(part.id) } } label: {
                            Text("Remove this part").foregroundStyle(StrandPalette.statusCritical)
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }
                    }
                }
                .font(StrandFont.subhead.weight(.semibold))
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, editor.parts.count > 1 ? 8 : 0)
    }

    /// One time with a minute less and a minute more beside it; a tap on the time opens the wheel.
    private func timeBox(_ edge: WorkoutParts.Edge, of part: WorkoutPartsEditor.Part) -> some View {
        let ts = edge == .start ? part.row.startTs : part.row.endTs
        let isOpen = wheel == Wheel(id: part.id, edge: edge)
        return HStack(spacing: 0) {
            nudgeButton(edge, of: part.id, by: -1)
            Button { toggleWheel(edge, of: part) } label: {
                VStack(spacing: 0) {
                    Text(edge == .start ? "Start" : "End")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textSecondary)
                    Text(clock(ts))
                        .font(.system(.title3, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(isOpen ? StrandPalette.accent : StrandPalette.textPrimary)
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .fixedSize()
                }
                .frame(maxWidth: .infinity, minHeight: 52)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(edge == .start ? "Start" : "End")
            .accessibilityValue(clock(ts))
            nudgeButton(edge, of: part.id, by: 1)
        }
        .buttonStyle(.plain)
        .background(StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .animation(NoopMotion.gated(NoopMotion.value, reduced: reduceMotion), value: ts)
    }

    private func nudgeButton(_ edge: WorkoutParts.Edge, of id: Int, by minutes: Int) -> some View {
        Button {
            editor.nudge(edge, of: id, by: minutes, nowTs: Self.now)
            StrandHaptic.selection.play()
        } label: {
            Image(systemName: minutes < 0 ? "minus" : "plus")
                .font(StrandFont.subhead.weight(.semibold))
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(width: 44, height: 52)
                .contentShape(Rectangle())
        }
        .repeatsWhileHeld()
        .accessibilityLabel(nudgeLabel(edge, minutes))
    }

    private func nudgeLabel(_ edge: WorkoutParts.Edge, _ minutes: Int) -> LocalizedStringKey {
        switch (edge, minutes < 0) {
        case (.start, true): return "Start one minute earlier"
        case (.start, false): return "Start one minute later"
        case (.end, true): return "End one minute earlier"
        case (.end, false): return "End one minute later"
        }
    }

    private func timeWheel(_ wheel: Wheel) -> some View {
        DatePicker(wheel.edge == .start ? "Start" : "End", selection: $wheelDate, displayedComponents: .hourAndMinute)
            #if os(iOS)
            .datePickerStyle(.wheel)
            #endif
            .labelsHidden()
            .environment(\.locale, AppClock.formattingLocale)
            .frame(maxWidth: .infinity)
            .frame(maxHeight: 160)
            .clipped()
            .onChangeCompat(of: wheelDate) { date in
                let time = Calendar.current.dateComponents([.hour, .minute], from: date)
                guard date != wheelTime, let hour = time.hour, let minute = time.minute else { return }
                editor.setTime(wheel.edge, of: wheel.id, hour: hour, minute: minute, nowTs: Self.now)
            }
            // The other ways to change the time turn the wheel along.
            .onChangeCompat(of: wheelTime) { time in if let time { wheelDate = time } }
    }

    /// The time the open wheel stands for.
    private var wheelTime: Date? {
        guard let wheel, let row = editor.parts.first(where: { $0.id == wheel.id })?.row else { return nil }
        return Self.date(wheel.edge == .start ? row.startTs : row.endTs)
    }

    private func toggleWheel(_ edge: WorkoutParts.Edge, of part: WorkoutPartsEditor.Part) {
        focusedField = nil
        let next = Wheel(id: part.id, edge: edge)
        withAnimation(NoopMotion.gated(NoopMotion.card, reduced: reduceMotion)) {
            if wheel == next {
                wheel = nil
                editor.endChange()
            } else {
                wheelDate = Self.date(edge == .start ? part.row.startTs : part.row.endTs)
                wheel = next
                editor.beginChange()
            }
        }
    }

    private func average(of part: WorkoutPartsEditor.Part) -> Int? {
        if !part.isRetimed, let stored = part.row.avgHr { return stored }
        return WorkoutSpanPicker.average(buckets, from: part.row.startTs, to: part.row.endTs)
    }

    /// One change of the parts, as one animated step with the time wheel closed.
    private func change(_ edit: (inout WorkoutPartsEditor) -> Void) {
        focusedField = nil
        StrandHaptic.light.play()
        withAnimation(NoopMotion.gated(NoopMotion.card, reduced: reduceMotion)) {
            wheel = nil
            edit(&editor)
        }
    }

    private func toggle(_ flag: Binding<Bool>) {
        focusedField = nil
        withAnimation(NoopMotion.gated(NoopMotion.card, reduced: reduceMotion)) { flag.wrappedValue.toggle() }
    }

    // MARK: - Found stretches

    /// A walk is offered as a workout of its own, not as a part of a match.
    private var unusedFound: [ActivitySuggestions.Suggestion] {
        editor.unused(found.filter {
            $0.track == .heartRate || editor.isGuess || ActivityDetectionScore.Kind.of(sport: trimmedSport) == .walk
        })
    }

    private func foundCard(_ s: ActivitySuggestions.Suggestion) -> some View {
        let start = clock(s.start), end = clock(s.end)
        return HStack(spacing: 12) {
            Image(systemName: "sparkles")
                .foregroundStyle(StrandPalette.effortColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(editor.isGuess ? "Found \(start) to \(end)" : "Another part found, \(start) to \(end)")
                    .font(StrandFont.subhead.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(foundDetail(s))
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
            .monospacedDigit()
            Spacer(minLength: 0)
            Button {
                change { $0.add(ActivitySuggestionCenter.part(s, sport: trimmedSport)) }
            } label: {
                Label(editor.isGuess ? "Use" : "Add", systemImage: editor.isGuess ? "checkmark" : "plus")
                    .font(StrandFont.subhead.weight(.semibold))
                    .foregroundStyle(StrandPalette.effortColor)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(StrandPalette.effortColor.opacity(0.16), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(StrandPalette.effortColor.opacity(0.45), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
        .transition(.opacity)
    }

    private func foundDetail(_ s: ActivitySuggestions.Suggestion) -> String {
        let minutes = String(localized: "\(WorkoutParts.shownMinutes(from: s.start, to: s.end)) min")
        return s.avgBpm.map { minutes + " " + String(localized: "avg \($0)") } ?? minutes
    }

    private var addPartButton: some View {
        Button { change { $0.addPart(nowTs: Self.now) } } label: {
            Label("Add a part", systemImage: "plus")
                .font(StrandFont.headline)
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(StrandPalette.surfaceInset, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Sport picker
    //
    // The last sports as chips, and a searchable field over the shared WorkoutCatalog with a free-text FALLBACK:
    // a sport NOOP doesn't enumerate is saved exactly as typed (#519). Mirrors Android WorkoutsScreen.SportPickerField.

    /// The wearer's last sports first (Strength first on Forge), then the catalogue's first ones, eight at most.
    private var sportChips: [String] {
        var names: [String] = []
        #if os(iOS)
        if NoopVisualStyle.skin == .forge { names.append("Strength") }
        #endif
        for candidate in RecentSportsPrefs.recent() where !names.contains(candidate) {
            names.append(candidate)
        }
        for candidate in WorkoutCatalog.matching("").map(\.name) where !names.contains(candidate) {
            names.append(candidate)
        }
        return Array(names.prefix(8))
    }

    private var trimmedSport: String { sport.trimmingCharacters(in: .whitespaces) }
    private var sportSuggestions: [WorkoutCatalog.Sport] { WorkoutCatalog.matching(sportText) }

    /// Show the list only while the field is focused, there are matches, and the text isn't already an
    /// exact catalogue name (a settled choice collapses it).
    private var showSportSuggestions: Bool {
        focusedField == .sport && !sportSuggestions.isEmpty && Self.catalogueName(sportText) == nil
    }

    /// The catalogue's own name for a typed one, in the stored or the shown language.
    private static func catalogueName(_ text: String) -> String? {
        let typed = text.trimmingCharacters(in: .whitespaces)
        return WorkoutCatalog.sport(named: typed)?.name
            ?? WorkoutCatalog.all.first {
                WorkoutSource.localizedDisplaySport($0.name).caseInsensitiveCompare(typed) == .orderedSame
            }?.name
    }

    private func choose(_ name: String) {
        focusedField = nil
        withAnimation(NoopMotion.gated(NoopMotion.card, reduced: reduceMotion)) {
            sport = name
            sportText = ""
            picksSport = false
        }
    }

    private var sportField: some View {
        TextField("e.g. Running", text: $sportText)
            .textFieldStyle(.plain)
            .font(StrandFont.body)
            .foregroundStyle(StrandPalette.textPrimary)
            .focused($focusedField, equals: .sport)
            .submitLabel(.done)
            .onSubmit { if !trimmedSport.isEmpty { choose(sport) } }
            .onChangeCompat(of: focusedField == .sport) { if $0, sportText.isEmpty { sportBeforeTyping = sport } }
            .onChangeCompat(of: sportText) { text in
                guard focusedField == .sport else { return }
                sport = text.trimmingCharacters(in: .whitespaces).isEmpty ? sportBeforeTyping : Self.catalogueName(text) ?? text
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(StrandPalette.surfaceInset, in: inputShape)
            .overlay(inputShape.strokeBorder(StrandPalette.hairline, lineWidth: 1))
            .accessibilityLabel("Sport")
            // The suggestion list FLOATS below the field as an overlay instead of sitting inline in the
            // form. Inline it was the only height-flexible element, so on iPhone with the keyboard up
            // the fixed-height fields below won the vertical space and squeezed it to nothing. As an overlay it
            // doesn't take part in the form's layout; the card's zIndex draws it over the cards below.
            .overlay(alignment: .bottom) {
                if showSportSuggestions {
                    suggestionList
                        // Pin the panel's TOP to the field's BOTTOM (its own top stands in as the
                        // bottom-alignment anchor), then nudge it down for a small gap.
                        .alignmentGuide(.bottom) { $0[.top] }
                        .offset(y: 6)
                }
            }
    }

    /// The floating suggestion panel. An overlay proposes the field's small
    /// height to its content, which would re-squeeze a plain `.frame(maxHeight:)` ScrollView — so we
    /// MEASURE the content's natural height and set an explicit frame capped at 168, letting it scroll
    /// only past that.
    private var suggestionList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(sportSuggestions) { suggestionRow($0) }
            }
            .background(GeometryReader { geo in
                Color.clear.preference(key: SuggestionsHeightKey.self, value: geo.size.height)
            })
        }
        #if os(iOS)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        #endif
        .frame(height: min(max(suggestionsHeight, 1), 168))
        .onPreferenceChange(SuggestionsHeightKey.self) { suggestionsHeight = $0 }
        .background(StrandPalette.surfaceInset, in: inputShape)
        .overlay(inputShape.strokeBorder(StrandPalette.hairline, lineWidth: 1))
    }

    private func suggestionRow(_ option: WorkoutCatalog.Sport) -> some View {
        Button { choose(option.name) } label: {
            HStack(spacing: 6) {
                Text(WorkoutSource.localizedDisplaySport(option.name))
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.textPrimary)
                if option.isDistanceSport {
                    Text("· GPS")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .padding(.horizontal, 12)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Pick \(WorkoutSource.localizedDisplaySport(option.name))")
    }

    // MARK: - Optional details

    private var detailsCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                Button { toggle($showsDetails) } label: {
                    HStack {
                        Text("Distance, calories and notes")
                            .font(StrandFont.subhead.weight(.semibold))
                            .foregroundStyle(StrandPalette.textPrimary)
                        Spacer(minLength: 0)
                        chevron(isOpen: showsDetails)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if showsDetails {
                    VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                        numberRow(String(localized: "Distance"), $typedDistance, shown: shownDistance, unit: distanceUnit, field: .distance)
                        // An average is only ever typed for one part: over several it would say nothing about any.
                        if editor.parts.count == 1 {
                            Divider().overlay(StrandPalette.hairline)
                            numberRow(String(localized: "Avg HR"), $typedAvgHr, shown: shownAvgHr, unit: "bpm", field: .avgHr)
                        }
                        Divider().overlay(StrandPalette.hairline)
                        numberRow(String(localized: "Calories"), $typedKcal, shown: shownKcal, unit: "kcal", field: .calories)
                        Divider().overlay(StrandPalette.hairline)
                        TextField("Notes", text: text($typedNotes, shown: shownNotes), axis: .vertical)
                            .textFieldStyle(.plain)
                            .font(StrandFont.body)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .lineLimit(1...5)
                            .focused($focusedField, equals: .notes)
                            .frame(minHeight: 44)
                        if avgHrEditedNote {
                            noteRow(String(localized: "Avg HR is shown as typed. The HR graph, zones and Effort stay from the recorded session."))
                        }
                    }
                    .transition(.opacity)
                }
            }
        }
    }

    /// A field that shows the stored value until the wearer types another one.
    private func text(_ typed: Binding<String?>, shown: String) -> Binding<String> {
        Binding(get: { typed.wrappedValue ?? shown }, set: { typed.wrappedValue = $0 == shown ? nil : $0 })
    }

    private func numberRow(_ label: String, _ typed: Binding<String?>, shown: String, unit: String, field: Field) -> some View {
        HStack(spacing: NoopMetrics.space3) {
            Text(label).font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                TextField(String(localized: "optional"), text: text(typed, shown: shown))
                    .textFieldStyle(.plain)
                    .font(StrandFont.bodyNumber)
                    .foregroundStyle(StrandPalette.textPrimary)
                    // Numeric entry → decimal pad on iOS (digits + "."), not the QWERTY default; no-op on macOS.
                    .numericKeyboard()
                    .focused($focusedField, equals: field)
                    .accessibilityLabel(label)
                Text(unit).font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: 170, minHeight: 44)
            .background(StrandPalette.surfaceInset, in: inputShape)
            .overlay(inputShape.strokeBorder(StrandPalette.hairline, lineWidth: 1))
        }
        .frame(minHeight: 52)
    }

    private func noteRow(_ text: String) -> some View {
        Text(text)
            .font(StrandFont.footnote)
            .foregroundStyle(StrandPalette.statusWarningForeground)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var inputShape: RoundedRectangle { RoundedRectangle(cornerRadius: 10, style: .continuous) }

    // MARK: - Values

    private var shownDistance: String {
        let distances = editor.rows.compactMap(\.distanceM)
        return distances.isEmpty ? "" : Self.distanceEntryString(distances.reduce(0, +), system: distanceUnitSystem)
    }

    /// The stored metres shown as a clean editable number in `system`'s unit (km/mi) — trailing zeros and a
    /// dangling decimal trimmed so the field reads "5.2", not "5.20". Two decimals (~10 m) is plenty for a
    /// hand-entered distance; the field's purpose is manual entry, not preserving GPS's metre precision.
    private static func distanceEntryString(_ meters: Double, system: UnitSystem) -> String {
        let km = meters / 1000.0
        let value = system == .imperial ? km * UnitFormatter.milesPerKilometer : km
        var s = String(format: "%.2f", value)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    private var shownAvgHr: String {
        guard let part = editor.parts.first, !part.isRetimed else { return "" }
        return part.row.avgHr.map(String.init) ?? ""
    }

    /// The calories of the parts. An estimate for other times is worked out again, so it is not shown any more.
    private var shownKcal: String {
        let kcals = editor.rows.compactMap(\.energyKcal)
        guard !kcals.isEmpty, kcalIsTyped || !editor.parts.contains(where: \.isRetimed) else { return "" }
        return String(Int(kcals.reduce(0, +).rounded()))
    }

    private var shownNotes: String { editor.rows.first?.notes ?? "" }

    private static func trimmed(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// Parsed distance in stored METRES. The user enters km/mi; convert to metres for the row. (#1195)
    private func meters(_ text: String) -> Double? {
        guard let v = Double(text) else { return nil }
        return (distanceUnitSystem == .imperial ? v / UnitFormatter.milesPerKilometer : v) * 1000.0
    }

    /// #18: true when this edit types an Avg HR over a row that carries CAPTURED strain/zones from a
    /// recorded session. They stay from the recording, and that mismatch is silent, so one line says it.
    private var avgHrEditedNote: Bool {
        guard typedAvgHr != nil, editor.parts.count == 1, let part = editor.parts.first, !part.isRetimed else { return false }
        return part.row.strain != nil || part.row.zonesJSON != nil
    }

    // MARK: - Leaving and saving

    private var hasChanges: Bool {
        editor.hasChanges || trimmedSport != openedSport
            || typedDistance != nil || typedAvgHr != nil || typedKcal != nil || typedNotes != nil
    }

    private var canSave: Bool { isLoaded && !isSaving && reason == nil }

    /// Why Save is off, in the wearer's words; nil when it is not.
    private var reason: String? {
        if trimmedSport.isEmpty { return String(localized: "Enter a sport.") }
        switch editor.problem(nowTs: Self.now) {
        case .tooShort: return String(localized: "A workout must be at least 1 minute.")
        case .inFuture: return String(localized: "End can't be in the future.")
        case .overlapping: return String(localized: "Two parts are at the same time.")
        case nil: break
        }
        if let text = typedAvgHr.flatMap(Self.trimmed), editor.parts.count == 1, !(Int(text).map((25...250).contains) ?? false) {
            return String(localized: "Average HR must be 25-250 bpm.")
        }
        if let text = typedKcal.flatMap(Self.trimmed), !(Double(text).map((0...20_000).contains) ?? false) {
            return String(localized: "Calories must be 0-20,000.")
        }
        if let text = typedDistance.flatMap(Self.trimmed), !(meters(text).map((0...1_000_000).contains) ?? false) {
            return distanceUnitSystem == .imperial
                ? String(localized: "Distance must be 0–621 mi.")
                : String(localized: "Distance must be 0–1,000 km.")
        }
        return nil
    }

    private func leave() {
        focusedField = nil
        if hasChanges { asksToLeave = true } else { dismiss() }
    }

    private func save() {
        guard canSave else { return }
        focusedField = nil
        wheel = nil
        editor.endChange()
        // An untouched sport keeps the exact name it is stored under; "detected" is no name to keep.
        let stored = editing?.sport ?? editor.rows.first?.sport ?? ""
        let sport = trimmedSport == openedSport && !openedSport.isEmpty && stored != "detected" ? stored : trimmedSport
        let kcal = typedKcal.map(Self.trimmed)
        let parts = editor.rowsToSave(
            sport: sport, distanceM: typedDistance.map { Self.trimmed($0).flatMap(meters) },
            avgHr: typedAvgHr.map { Self.trimmed($0).flatMap { Int($0) } },
            clearsKcal: kcal == .some(nil) || (isCopy && !kcalIsTyped && kcal == nil),
            notes: typedNotes.map(Self.trimmed))
        isSaving = true
        saveFailed = false
        Task {
            let saved = await onSave(parts, isCopy ? [] : replacing, kcal.flatMap { $0.flatMap(Double.init) })
            isSaving = false
            guard saved else {
                StrandHaptic.warning.play()
                withAnimation(NoopMotion.gated(StrandMotion.fade, reduced: reduceMotion)) { saveFailed = true }
                return
            }
            StrandHaptic.commit.play()
            // #297: a confirmed save is a real selection — fold the sport into the recents.
            RecentSportsPrefs.recordSelection(sport)
            dismiss()
        }
    }

    // MARK: - Loading

    private struct FoundKey: Hashable {
        let day: Date
        let isLoaded: Bool
    }

    /// The parts behind the one row the lists show. Until they are here nothing can be saved, so an evening is never
    /// written back as one long workout.
    private func loadParts() async {
        guard !isLoaded, let editing, let hrSource else { return }
        var foundParts = await hrSource.workoutParts(of: editing)
        var parts = foundParts
        if isCopy {
            if foundParts.count <= 1 {
                let unshifted = WorkoutRow(startTs: editing.startTs - WorkoutsView.copyOffsetS,
                                           endTs: editing.endTs - WorkoutsView.copyOffsetS,
                                           sport: editing.sport, source: editing.source,
                                           durationS: editing.durationS, energyKcal: editing.energyKcal,
                                           avgHr: editing.avgHr, maxHr: editing.maxHr, strain: editing.strain,
                                           distanceM: editing.distanceM, zonesJSON: editing.zonesJSON,
                                           notes: editing.notes, steps: editing.steps)
                let probe = await hrSource.workoutParts(of: unshifted)
                if probe.count > 1 { foundParts = probe }
            }
            parts = foundParts.count > 1 ? foundParts.map { WorkoutsView.manualCopy(of: $0) } : [editing]
        }
        let whole = !isCopy && parts.count == 1 ? await hrSource.hasWorkoutEvidence(editing) : false
        let typed = await hrSource.hasTypedEnergy(foundParts)
        guard !Task.isCancelled else { return }
        replacing = isCopy ? [] : parts
        var nextEditor = WorkoutPartsEditor(parts: parts, isStored: !isCopy)
        if userChangedDay {
            nextEditor.moveToDay(of: Self.date(editor.startTs))
        }
        editor = nextEditor
        staysWhole = whole
        kcalIsTyped = typed
        #if DEBUG
        if let demoOpenPart, editor.parts.indices.contains(demoOpenPart) { editor.open(editor.parts[demoOpenPart].id) }
        #endif
        isLoaded = true
    }

    /// What activity detection found on the day (decision 2026-10-31), below the asking level too.
    private func loadFound() async {
        guard isLoaded, let hrSource else { return }
        let day = await hrSource.activitySuggestions(day: Self.date(editor.startTs),
                                                     hrMax: Int(ProfileStore.persistedAnalyticsProfile.maxHR ?? 190))
        guard !Task.isCancelled else { return }
        withAnimation(NoopMotion.gated(StrandMotion.fade, reduced: reduceMotion)) { found = day }
    }

    // MARK: - Times

    private static var now: Int { Int(Date().timeIntervalSince1970) }
    private static func date(_ ts: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(ts)) }
    private func clock(_ ts: Int) -> String { AppClock.hourMinuteFormatter().string(from: Self.date(ts)) }
}

/// One part of a workout as the editor and the detail page list it: name, times, minutes and average heart rate.
struct WorkoutPartLabel: View {
    let title: String
    let row: WorkoutRow
    let average: Int?

    static func title(_ index: Int, sport: String) -> String {
        WorkoutParts.playsMatches(sport) ? String(localized: "Match \(index + 1)") : String(localized: "Part \(index + 1)")
    }

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(StrandPalette.effortColor)
                .frame(width: 5, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(StrandFont.body.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                Text("\(clock(row.startTs)) to \(clock(row.endTs))")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(WorkoutParts.shownMinutes(row)) min")
                    .font(StrandFont.body.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                if let average {
                    Text("avg \(average)")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
            }
        }
        .monospacedDigit()
    }

    private func clock(_ ts: Int) -> String {
        AppClock.hourMinuteFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(ts)))
    }
}

/// The rest between two parts, under the bar of the part before it.
struct WorkoutRestLabel: View {
    let minutes: Int

    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle().fill(StrandPalette.textTertiary).frame(width: 3, height: 3)
                }
            }
            .frame(width: 5)
            .accessibilityHidden(true)
            Text("Rest \(minutes) min")
                .font(StrandFont.footnote)
                .monospacedDigit()
                .foregroundStyle(StrandPalette.textSecondary)
        }
        .frame(minHeight: 26)
    }
}

private extension View {
    /// Asked once before changes are thrown away.
    func leaveDialog(_ isPresented: Binding<Bool>, leave: @escaping () -> Void) -> some View {
        confirmationDialog("Leave without saving?", isPresented: isPresented, titleVisibility: .visible) {
            Button("Discard", role: .destructive, action: leave)
            Button("Keep editing", role: .cancel) {}
        }
    }

    /// Holding the button keeps stepping, where the system can.
    @ViewBuilder func repeatsWhileHeld() -> some View {
        if #available(iOS 17.0, macOS 14.0, *) { buttonRepeatBehavior(.enabled) } else { self }
    }
}

#if DEBUG
#Preview("Add") {
    ManualWorkoutSheet { _, _, _ in true }
        .preferredColorScheme(.dark)
}

#Preview("Edit") {
    ManualWorkoutSheet(editing: WorkoutRow(
        startTs: Int(Date().timeIntervalSince1970) - 3600, endTs: Int(Date().timeIntervalSince1970),
        sport: "Running", source: "manual", durationS: 3600, energyKcal: 540,
        avgHr: 148, maxHr: 172, strain: 12.4, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)) { _, _, _ in true }
        .preferredColorScheme(.dark)
}
#endif
