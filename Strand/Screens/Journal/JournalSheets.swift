import SwiftUI
import StrandDesign
import StrandCore
import WhoopStore

// The journal's sheets (journal plan 2026-12-07, section 2): one entry in detail, the catalogue, an own entry,
// the tidy-up of imported wordings and the one-tap sets. Shared by the iPhone and the Mac.
//
// Analysis migration required: no.

/// A sheet's frame: a title, Done, and the content scrolling under it.
struct JournalSheetFrame<Content: View>: View {
    let title: String
    /// Off when the sheet draws its own large header.
    var showsTitle = true
    /// The journal could not store the last change (`JournalBookModel.saveFailed`); said at the foot of the sheet.
    var saveFailed = false
    /// On for a list of many entries: its rows are built as they scroll in.
    var lazy = false
    /// Stays at the foot of the sheet while the content scrolls, without moving it.
    var bar: AnyView?
    /// Runs before the sheet closes on Done, so an edit left open is kept rather than lost. False keeps the sheet open.
    var onDone: (() async -> Bool)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewBuilder let content: () -> Content

    var body: some View {
        NavigationStack {
            ScrollView {
                Group {
                    if lazy {
                        LazyVStack(alignment: .leading, spacing: 20) { content() }
                    } else {
                        VStack(alignment: .leading, spacing: 20) { content() }
                    }
                }
                .padding(20)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    if saveFailed {
                        JournalSaveError().padding(12).frame(maxWidth: .infinity).background(.bar).transition(.opacity)
                    }
                    if let bar { bar.transition(.move(edge: .bottom).combined(with: .opacity)) }
                }
                .animation(NoopMotion.gated(NoopMotion.card, reduced: reduceMotion), value: [saveFailed, bar == nil])
            }
            .navigationTitle(Text(verbatim: showsTitle ? title : ""))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if let onDone {
                            Task { if await onDone() { dismiss() } }
                        } else {
                            dismiss()
                        }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 560)
        #endif
    }
}

/// Said wherever a change could not be stored; what is on screen is the stored state again.
struct JournalSaveError: View {
    var body: some View {
        Label("Could not save. Try again.", systemImage: "exclamationmark.triangle.fill")
            .font(StrandFont.footnote)
            .foregroundStyle(StrandPalette.metricRose)
    }
}

/// Save at the foot of a journal sheet: waits for the store and closes the sheet once it is stored. The caller sets
/// the button's look; a wait of a moment shows beside the title.
struct JournalSaveButton<Label: View>: View {
    /// Stores the form; false keeps the sheet open, and its frame says why.
    let save: () async -> Bool
    @ViewBuilder let label: () -> Label
    @State private var saving = false
    @State private var slow = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button {
            guard !saving else { return }
            saving = true
            Task {
                let watch = Task {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    if !Task.isCancelled { slow = true }
                }
                let stored = await save()
                watch.cancel()
                (saving, slow) = (false, false)
                if stored { dismiss() }
            }
        } label: {
            label().overlay(alignment: .trailing) {
                if slow { ProgressView().controlSize(.small).padding(.trailing, 16) }
            }
        }
    }
}

// MARK: - Effect wording

/// What a stored comparison says, in plain words: never a cause, only what went together.
enum JournalEffectText {
    static func outcome(_ key: String) -> String {
        switch key {
        case "recovery": return String(localized: "Charge")
        case "hrv": return "HRV"
        case "rhr": return String(localized: "Resting HR")
        case "sleep_performance": return String(localized: "Rest")
        case "deep_share": return String(localized: "Deep sleep")
        default: return JournalBehaviourNames.name(key, languageTag: JournalLanguage.tag) ?? key
        }
    }

    static func amount(_ row: BehaviourEffectRow) -> String {
        let delta = abs(JournalInsights.shownDelta(row) ?? 0)
        let number = delta.formatted(.number.precision(.fractionLength(0...1)))
        switch row.outcome {
        case "hrv": return "\(number) ms"
        case "rhr": return "\(number) bpm"
        case "deep_share": return "\(number) %"
        default: return number
        }
    }

    static func lag(_ days: Int) -> String {
        switch days {
        case 0: return String(localized: "the same day")
        case 1: return String(localized: "the next morning")
        default: return String(localized: "\(days) days later")
        }
    }

    /// One sentence for one row, for example "Charge 8 lower the next morning on days with it".
    static func line(_ row: BehaviourEffectRow, step: String? = nil) -> String {
        let higher = (JournalInsights.shownDelta(row) ?? 0) > 0
        let what = outcome(row.outcome), size = amount(row), when = lag(row.lag)
        switch row.kind {
        case "amount":
            let step = step ?? JournalInsights.stepText(row.behaviourId, unit: nil, languageTag: JournalLanguage.tag)
            return higher ? String(localized: "\(what) \(size) higher \(when) for each \(step) more")
                          : String(localized: "\(what) \(size) lower \(when) for each \(step) more")
        case "timing":
            return higher ? String(localized: "\(what) \(size) higher \(when) when it was late")
                          : String(localized: "\(what) \(size) lower \(when) when it was late")
        default:
            return higher ? String(localized: "\(what) \(size) higher \(when) on days with it")
                          : String(localized: "\(what) \(size) lower \(when) on days with it")
        }
    }

    static func stage(_ row: BehaviourEffectRow) -> String {
        switch row.stage {
        case "clear": return String(localized: "Clear")
        case "tendency": return String(localized: "First tendency")
        default: return String(localized: "Collecting")
        }
    }
}

// MARK: - Entry editor

/// What the entry sheet opens on: the entry as a whole (from its name), one intake of it, or a new one.
struct JournalEditTarget: Identifiable {
    enum Focus: Equatable { case entry, intake(String), new }
    let row: JournalBook.Row
    var focus: Focus = .entry
    var id: String {
        switch focus {
        case .entry: return row.id
        case .intake(let i): return row.id + "/" + i
        case .new: return row.id + "/new"
        }
    }
}

/// One entry for the shown day: yes or no, and each intake with its amount, time and minutes (a magnesium in the
/// morning and another at night are two), and below it the entry's last eight weeks and what it went with.
struct JournalEntryEditor: View {
    @ObservedObject var model: JournalBookModel
    let row: JournalBook.Row
    var focus: JournalEditTarget.Focus = .entry

    @State private var yes = true
    @State private var amountText = ""
    @State private var hasTime = false
    @State private var loadedMinute: Int?
    @State private var time = Date()
    @State private var minutes = 0.0
    /// The intake the form below the list changes; nil while none is picked.
    @State private var selected: JournalEditTarget.Focus?
    @State private var history: [JournalObservation] = []
    /// The form as it was filled; Done saves what differs from it like Save.
    @State private var filled: Form?
    @State private var mergePicking = false
    @State private var mergeWith: JournalBook.Entry?
    @State private var releasing: JournalBook.AskedAs?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Form: Equatable { let yes: Bool, amount: String, hasTime: Bool, time: Date, minutes: Double }
    private var form: Form { Form(yes: yes, amount: amountText, hasTime: hasTime, time: time, minutes: minutes) }

    private var entry: JournalBook.Entry? { model.entries[row.id] }
    private var captures: [String] { entry?.captures ?? [] }
    private var intakes: [JournalBook.Intake] { model.intakes[row.id] ?? [] }
    private var capturesDetails: Bool { captures.contains("amount") || captures.contains("time") || captures.contains("duration") }
    /// A yes that is already there: the sheet lists its intakes instead of asking yes or no again.
    private var hasIntakes: Bool { row.state == "answered" && row.answer == true && !intakes.isEmpty && capturesDetails }
    private var isToday: Bool { model.day == JournalBookModel.today }

    // The bar shows in the sheet while it stays open; closing it leaves the bar to the journal screen below.
    var body: some View { withDialogs(entrySheet).forgeUndoBar(model.undo, commitsOnLeave: false) }

    private var entrySheet: some View {
        JournalSheetFrame(title: entry?.name ?? row.id, showsTitle: false, saveFailed: model.saveFailed,
                          onDone: saveOpenEdit) {
            header
            if model.page?.canEdit == true && !(entry?.isFeeling ?? false) {
                if hasIntakes { intakeList } else { answerForm }
            }
            historySection
            effectSection
            askedAsSection
            mergeSection
        }
        .sheet(isPresented: $mergePicking) {
            JournalEntryPicker(entries: (model.page?.entries ?? []).filter {
                $0.id != row.id && !$0.isFeeling && !$0.derived && $0.mergedInto == nil
            }) { id, _ in
                mergeWith = model.entries[id]
            }
        }
        .task {
            yes = row.answer ?? true
            if focus != .entry {
                pick(focus)
            } else if hasIntakes, intakes.count == 1 {
                pick(.intake(intakes[0].id))
            } else {
                fill(amount: row.amount, minute: row.minuteOfDay, duration: row.durationMinutes)
            }
            history = await model.history(row.id)
        }
    }

    /// The merge and release confirmations, kept apart from the form so each part type-checks on its own.
    private func withDialogs<Content: View>(_ content: Content) -> some View {
        content
        .confirmationDialog(Text("Which one stays?"), isPresented: Binding(get: { mergeWith != nil },
                                                                             set: { if !$0 { mergeWith = nil } }),
                            titleVisibility: .visible, presenting: mergeWith) { other in
            Button("Keep \(entry?.name ?? row.id)") { model.merge(other.id, into: row.id) }
            Button("Keep \(other.name)") { Task { if await model.merge(row.id, into: other.id).value { dismiss() } } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The other one is archived and its answers count here. Separate undoes it at any time.")
        }
        .confirmationDialog(Text("Release this question?"), isPresented: Binding(get: { releasing != nil },
                                                                                  set: { if !$0 { releasing = nil } }),
                            titleVisibility: .visible, presenting: releasing) { item in
            Button("Release") { model.release(item.wording) }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text("Its \(item.answers) answers no longer count here and wait in Tidy up until you sort it again. Nothing is deleted.")
        }
    }

    private var amount: Double? { Double(amountText.replacingOccurrences(of: ",", with: ".")) }
    private var minuteOfDay: Int? {
        guard hasTime else { return nil }
        let wasAfterMidnight = (loadedMinute ?? 0) >= 1440
        return JournalBook.pickedMinuteOfDay(time: time, journalDay: model.page?.day ?? JournalBookModel.today,
                                             wasAfterMidnight: wasAfterMidnight)
    }

    private var tint: Color { JournalTint.category(entry?.category ?? "") }

    /// A change in the form, moved with the app's own motion.
    private func animated(_ change: () -> Void) {
        withAnimation(NoopMotion.gated(NoopMotion.value, reduced: reduceMotion), change)
    }

    /// Done keeps what the form holds when it was changed and not saved: the same write as Save.
    private func saveOpenEdit() async -> Bool {
        guard let filled, filled != form, model.page?.canEdit == true, !(entry?.isFeeling ?? false) else { return true }
        if !hasIntakes { return await saveAnswer() }
        guard let selected, selected != .entry else { return true }
        return await saveIntake(selected)
    }

    private func saveIntake(_ target: JournalEditTarget.Focus) async -> Bool {
        let duration = minutes > 0 ? minutes : nil
        switch target {
        case .intake(let id):
            return await model.updateIntake(id, of: row.id, amount: amount, unit: entry?.unit, minute: minuteOfDay,
                                            duration: duration).value
        default:
            return await model.addIntake(row.id, amount: amount, unit: entry?.unit, minute: minuteOfDay,
                                         duration: duration).value
        }
    }

    private func saveAnswer() async -> Bool {
        await model.answer(row.id, yes: yes, amount: yes ? amount : nil, unit: entry?.unit,
                           minute: yes ? minuteOfDay : nil, duration: yes && minutes > 0 ? minutes : nil,
                           origin: row.state == "suggested" ? .edited : .new).value
    }

    private func fill(amount: Double?, minute: Int?, duration: Double?) {
        amountText = amount.map(Self.text) ?? ""
        loadedMinute = minute
        if let m = minute {
            hasTime = true
            time = Calendar.current.date(bySettingHour: ((m % 1440) + 1440) % 1440 / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
        } else {
            // A new time defaults to now on today's page; an earlier day has no "now" to offer.
            hasTime = isToday
            time = Date()
        }
        minutes = duration ?? 0
        filled = form
    }

    /// Puts one intake (or a new one, with the last amount) into the form.
    private func pick(_ target: JournalEditTarget.Focus) {
        selected = target
        switch target {
        case .intake(let id):
            let i = intakes.first { $0.id == id }
            fill(amount: i?.amount, minute: i?.minuteOfDay, duration: i?.durationMinutes)
        case .new:
            let last = intakes.last { $0.amount != nil }
            fill(amount: last?.amount, minute: nil, duration: intakes.last?.durationMinutes)
        case .entry:
            break
        }
    }

    /// The entry's symbol and name large, so the sheet says what it is about before anything else.
    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: entry?.symbol ?? "circle")
                .font(.system(.headline, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint.opacity(0.18)))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: entry?.name ?? row.id)
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let category = entry?.categoryName {
                    Text(verbatim: category).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                }
            }
        }
        .padding(.bottom, 4)
    }

    // MARK: Intakes

    /// Each intake of the day as a line to tap, one more to add, and the picked one's amount, time and minutes.
    private var intakeList: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                JournalOverline(text: String(localized: "This day"))
                VStack(spacing: 0) {
                    ForEach(Array(intakes.enumerated()), id: \.element.id) { index, intake in
                        if index > 0 { Divider().overlay(StrandPalette.hairline).padding(.leading, 16) }
                        intakeLine(intake)
                    }
                    Divider().overlay(StrandPalette.hairline).padding(.leading, 16)
                    Button {
                        animated { pick(.new) }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(tint)
                            Text(captures.contains("duration") ? "Another time" : "Add another")
                                .font(StrandFont.body.weight(.medium))
                                .foregroundStyle(StrandPalette.textPrimary)
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 48)
                        .background(selected == .new ? tint.opacity(0.14) : .clear)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(StrandPalette.surfaceInset))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            if let selected, selected != .entry { intakeForm(selected) }
        }
    }

    private func intakeLine(_ intake: JournalBook.Intake) -> some View {
        let on = selected == .intake(intake.id)
        return Button {
            guard intake.editable else { return }
            animated { pick(.intake(intake.id)) }
        } label: {
            HStack(spacing: 12) {
                Text(verbatim: intake.minuteOfDay.map(JournalFormat.time) ?? String(localized: "No time"))
                    .font(StrandFont.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(intake.minuteOfDay == nil ? StrandPalette.textTertiary : StrandPalette.textPrimary)
                    .frame(minWidth: 64, alignment: .leading)
                Text(verbatim: Self.figures(intake, entry: entry) ?? (captures.contains("amount") ? String(localized: "No amount") : ""))
                    .font(StrandFont.body)
                    .foregroundStyle(Self.figures(intake, entry: entry) == nil ? StrandPalette.textTertiary : StrandPalette.textSecondary)
                Spacer()
                if intake.editable {
                    Image(systemName: "chevron.right")
                        .font(.system(.caption, weight: .bold))
                        .foregroundStyle(StrandPalette.textTertiary)
                } else {
                    Text("from your data").font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .background(on ? tint.opacity(0.14) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// An intake's amount and minutes in one short line; nil when it has neither.
    static func figures(_ intake: JournalBook.Intake, entry: JournalBook.Entry?) -> String? {
        var parts: [String] = []
        if let a = intake.amount { parts.append(JournalFormat.amount(a, entry: entry, fallbackUnit: intake.unit)) }
        if let d = intake.durationMinutes, d > 0 { parts.append(JournalFormat.minutes(d)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func intakeForm(_ target: JournalEditTarget.Focus) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            detailBlocks
            VStack(spacing: 8) {
                JournalSaveButton { await saveIntake(target) } label: {
                    Text("Save")
                        .font(StrandFont.headline)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Capsule().fill(StrandPalette.accent))
                        .foregroundStyle(StrandPalette.forgeOnAccent)
                }
                .buttonStyle(.plain)
                if case .intake(let id) = target {
                    Button(role: .destructive) {
<<<<<<< HEAD
                        Task {
                            guard await model.removeIntake(id, of: row.id).value else { return }
                            if intakes.isEmpty { dismiss() } else { selected = nil }
                        }
=======
                        // Through the shared undo bar (decision 7, 2026-12-17): the intake leaves the list at once.
                        let label = [entry?.name ?? row.id, intakes.first { $0.id == id }.flatMap { Self.figures($0, entry: entry) }]
                            .compactMap { $0 }.joined(separator: ", ")
                        model.removeIntakeWithUndo(id, label: label)
                        if intakes.isEmpty { dismiss() } else { selected = nil }
>>>>>>> v13.2.0-dx
                    } label: {
                        Text(intakes.count > 1 ? "Remove this one" : "Remove")
                            .font(StrandFont.subhead.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(StrandPalette.metricRose)
                }
            }
        }
    }

    @ViewBuilder private var detailBlocks: some View {
        if captures.contains("amount") { amountBlock }
        if captures.contains("time") || captures.contains("amount") || captures.contains("duration") { timeBlock }
        if captures.contains("duration") { durationBlock }
    }

    // MARK: First answer

    private var answerForm: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 8) {
                answerTile(true)
                answerTile(false)
            }
            if yes { detailBlocks }
            JournalSaveButton { await saveAnswer() } label: {
                Text("Save")
                    .font(StrandFont.headline)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Capsule().fill(StrandPalette.accent))
                    .foregroundStyle(StrandPalette.forgeOnAccent)
            }
            .buttonStyle(.plain)
        }
    }

    private func answerTile(_ value: Bool) -> some View {
        let on = yes == value
        return Button {
            animated { yes = value }
        } label: {
            Label(value ? String(localized: "Yes") : String(localized: "No"),
                  systemImage: value ? "checkmark" : "xmark")
                .font(StrandFont.headline)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(on ? (value ? tint.opacity(0.24) : StrandPalette.textTertiary.opacity(0.22)) : StrandPalette.surfaceInset))
                .foregroundStyle(on ? StrandPalette.textPrimary : StrandPalette.textSecondary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// The step the plus and minus buttons take, in the entry's own unit.
    private var amountStep: Double {
        switch entry?.unit {
        case "mg": return 10
        case "ug": return 25
        case "iu": return 500
        case "ml": return 50
        default: return 1
        }
    }

    private var amountBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            JournalOverline(text: String(localized: "Amount"))
            HStack(spacing: 12) {
                roundButton("minus", label: String(localized: "Less")) {
                    let next = max(0, (amount ?? 0) - amountStep)
                    amountText = Self.text(next)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    TextField(String(localized: "Amount"), text: $amountText, prompt: Text(verbatim: "0"))
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                        .font(.system(.title, design: .rounded).weight(.light).monospacedDigit())
                        .multilineTextAlignment(.center)
                        .fixedSize()
                    // The counted form ("1 drink", "2 drinks"), as the chip writes it.
                    if let unit = entry?.unitName(count: amount ?? 0) {
                        Text(verbatim: unit).font(StrandFont.headline).foregroundStyle(StrandPalette.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(StrandPalette.surfaceInset))
                roundButton("plus", label: String(localized: "More")) {
                    amountText = Self.text((amount ?? 0) + amountStep)
                }
            }
            if let presets = entry?.presets, !presets.isEmpty {
                JournalFlowLayout(spacing: 8) {
                    ForEach(presets, id: \.id) { preset in
                        let on = amount == preset.amount
                        Button {
                            animated { amountText = Self.text(preset.amount) }
                        } label: {
                            // A plain dose (200 mg) has no name of its own: the amount is the whole label.
                            VStack(alignment: .leading, spacing: 1) {
                                if !preset.name.isEmpty {
                                    Text(verbatim: preset.name)
                                        .font(StrandFont.subhead.weight(.semibold))
                                        .foregroundStyle(StrandPalette.textPrimary)
                                }
                                Text(verbatim: JournalFormat.amount(preset.amount, entry: entry))
                                    .font(preset.name.isEmpty ? StrandFont.subhead.weight(.semibold) : StrandFont.footnote)
                                    .foregroundStyle(preset.name.isEmpty ? StrandPalette.textPrimary : StrandPalette.textSecondary)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .frame(minHeight: 48)
                            .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(on ? tint.opacity(0.24) : StrandPalette.surfaceInset))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
        }
    }

    private var timeBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            // One line: the label, the time when there is one, and the switch that says whether there is.
            HStack(spacing: 12) {
                JournalOverline(text: String(localized: "Time"))
                Spacer()
                if hasTime {
                    DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .transition(.opacity)
                }
                Toggle("With time", isOn: Binding(get: { hasTime }, set: { on in animated { hasTime = on } }))
                    .labelsHidden()
                    .tint(tint)
            }
        }
    }

    private var durationBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            JournalOverline(text: String(localized: "Duration"))
            HStack(spacing: 12) {
                roundButton("minus", label: String(localized: "Less")) { minutes = max(0, minutes - 5) }
                Text("\(Int(minutes)) minutes")
                    .font(.system(.title3, design: .rounded).weight(.light).monospacedDigit())
                    .modifier(NumericTextTransitionCompat())
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(StrandPalette.surfaceInset))
                roundButton("plus", label: String(localized: "More")) { minutes = min(600, minutes + 5) }
            }
        }
    }

    private func roundButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            StrandHaptic.selection.play()
            animated(action)
        } label: {
            Image(systemName: symbol)
                .font(.system(.title3, weight: .semibold))
                .frame(width: 48, height: 48)
                .background(Circle().fill(tint.opacity(0.18)))
                .foregroundStyle(tint)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: label))
    }

    static func text(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }

    // MARK: Asked as

    @ViewBuilder private var askedAsSection: some View {
        let items = model.askedAs[row.id] ?? []
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                JournalOverline(text: String(localized: "Asked as"))
                NoopCard(padding: 12) {
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.wording) { index, item in
                            if index > 0 { Divider().overlay(StrandPalette.hairline) }
                            JournalAskedAsLine(item: item, mergedName: item.mergedFrom.map { model.entries[$0]?.name ?? $0 }) {
                                releasing = item
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Merge

    @ViewBuilder private var mergeSection: some View {
        if let entry, !entry.isFeeling, !entry.derived {
            let merged = (model.page?.entries ?? []).filter { $0.mergedInto == entry.id }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(merged) { other in
                    HStack {
                        Text("\(other.name) counts here")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        Spacer()
                        Button("Separate") { model.split(other.id) }
                            .font(StrandFont.subhead.weight(.medium))
                    }
                }
                Button { mergePicking = true } label: {
                    Label("Merge with another entry", systemImage: "arrow.triangle.merge")
                        .font(StrandFont.subhead.weight(.medium))
                        .foregroundStyle(StrandPalette.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Capsule().fill(StrandPalette.surfaceInset))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: History

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            JournalOverline(text: String(localized: "Last eight weeks"))
            NoopCard(padding: 16) {
                let byDay = Dictionary(history.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
                let days = (0..<56).reversed().map { JournalBookModel.day(offset: $0) }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 7), spacing: 8) {
                    ForEach(days, id: \.self) { day in
                        let o = byDay[day]
                        let known = o?.answer != nil || o?.scale != nil
                        ZStack {
                            Circle()
                                .fill(color(o))
                                .frame(width: known ? 14 : 5, height: known ? 14 : 5)
                            if day == days.last {
                                Circle().strokeBorder(StrandPalette.textSecondary, lineWidth: 1.5)
                                    .frame(width: 20, height: 20)
                            }
                        }
                        .frame(height: 20)
                        .accessibilityLabel(Text(verbatim: "\(day): \(o?.answer == true ? "yes" : o?.answer == false ? "no" : "-")"))
                    }
                }
                .animation(NoopMotion.gated(NoopMotion.value, reduced: reduceMotion), value: history)
                // The line has its place before the history is read, so nothing below it moves.
                if captures.contains("amount") {
                    let amounts = history.compactMap(\.amount)
                    let average = amounts.isEmpty ? nil : amounts.reduce(0, +) / Double(amounts.count)
                    Group {
                        if let average {
                            Text("On average \(JournalFormat.amount(average, entry: entry)) on days with it")
                        } else {
                            Text(verbatim: " ").accessibilityHidden(true)
                        }
                    }
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    .padding(.top, 8)
                }
            }
        }
    }

    /// Days with it in the entry's own colour, days without it faint, unknown days as a small dot, so the
    /// grid reads at a glance instead of looking like a placeholder.
    private func color(_ o: JournalObservation?) -> Color {
        if let scale = o?.scale { return tint.opacity(0.2 + Double(scale) * 0.15) }
        switch o?.answer {
        case true?: return tint
        case false?: return tint.opacity(0.22)
        default: return StrandPalette.textTertiary.opacity(0.35)
        }
    }

    // MARK: Effects

    @ViewBuilder private var effectSection: some View {
        let rows = model.effects.filter { ($0.behaviourId == row.id || $0.behaviourId.hasPrefix(row.id + ".")) && $0.shown }
        let progress = model.progress.first { $0.behaviourId == row.id }
        VStack(alignment: .leading, spacing: 8) {
            JournalOverline(text: String(localized: "What it went with"))
            NoopCard(padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    if rows.isEmpty {
                        Text(!model.historyLoaded ? String(localized: "Looking at your answers…")
                             : progress.map { JournalProgressText.line($0, name: entry?.name ?? row.id) }
                             ?? String(localized: "Nothing to show yet. Days both with and without it are needed."))
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(rows, id: \.outcome) { r in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: JournalEffectText.line(r)).font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                            Text(verbatim: [JournalEffectText.stage(r), String(localized: "\(r.nWith + r.nWithout) days")].joined(separator: " · "))
                                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                        }
                    }
                    Text("What went together, not what caused it.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                }
            }
        }
    }
}

/// How far an entry is from its first insight, without streaks or points.
enum JournalProgressText {
    static func line(_ p: JournalInsights.Progress, name: String) -> String {
        let withIt = p.side == "with"
        if p.nextStage == "clear" {
            return withIt ? String(localized: "\(name): \(p.daysNeeded) more days with it until it is clear.")
                          : String(localized: "\(name): \(p.daysNeeded) more days without it until it is clear.")
        }
        return withIt ? String(localized: "\(name): \(p.daysNeeded) more days with it, then a first tendency.")
                      : String(localized: "\(name): \(p.daysNeeded) more days without it, then a first tendency.")
    }
}

// MARK: - Catalogue

/// "What should I ask?": every entry by category, searchable, each with its switch and its options. Opened from a
/// hint it can show only the entries new in the catalogue, or the asked ones that tell least, first.
struct JournalCatalogSheet: View {
    enum Mode { case all, newInCatalogue, leastDifference }

    private struct OwnStart: Identifiable { let id = UUID(); var name = "" }

    @ObservedObject var model: JournalBookModel
    var mode: Mode = .all
    @State private var search = ""
    /// The entries the search finds; nil while nothing is searched.
    @State private var found: Set<String>?
    @State private var own: OwnStart?
    @State private var showWordings = false
    @State private var shownMode: Mode?
    /// What told least when the sheet opened: a row switched off stays where it was.
    @State private var least: [String] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var current: Mode { shownMode ?? mode }

    var body: some View {
        JournalSheetFrame(title: String(localized: "What to ask"), saveFailed: model.saveFailed, lazy: true) {
            if !model.suggestions.isEmpty && current == .all { suggestionCard }
            if current != .all { modeCard }
            let all = (model.page?.entries ?? []).filter { !$0.archived && !$0.derived }
            let entries = found.map { found in all.filter { found.contains($0.id) } } ?? all
            JournalEntrySearch(entries: all, text: $search, found: $found)
            if entries.isEmpty && found != nil {
                JournalNothingFound(text: search)
                ownButton("Add it as your own", name: search)
            } else {
                ownButton("Own entry")
            }
            if current == .all {
<<<<<<< HEAD
                ForEach(JournalBehaviourCategory.displayOrder.map(\.rawValue), id: \.self) { category in
                    let rows = entries.filter { $0.category == category }.sorted { $0.sortIndex < $1.sortIndex }
                    if !rows.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            JournalOverline(text: rows[0].categoryName, symbol: JournalTint.symbol(category),
                                            tint: JournalTint.category(category))
                            rowCard(rows)
=======
            let categories = JournalBehaviourCategory.displayOrder.map(\.rawValue)
            ForEach(categories, id: \.self) { category in
                let rows = entries.filter { $0.category == category }.sorted { $0.sortIndex < $1.sortIndex }
                if !rows.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        JournalOverline(text: rows[0].categoryName, symbol: JournalTint.symbol(category),
                                        hue: JournalTint.menuRole(category))
                        NoopCard(padding: 12) {
                            VStack(spacing: 0) {
                                ForEach(Array(rows.enumerated()), id: \.element.id) { index, entry in
                                    if index > 0 { Divider().overlay(StrandPalette.hairline) }
                                    catalogRow(entry)
                                }
                            }
>>>>>>> v13.2.0-dx
                        }
                    }
                }
                mergedSection
                if !model.askedAs.isEmpty {
                    Button { showWordings = true } label: {
                        Label("Question wordings", systemImage: "text.quote")
                            .font(StrandFont.subhead.weight(.medium))
                            .foregroundStyle(StrandPalette.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(Capsule().fill(StrandPalette.surfaceInset))
                    }
                    .buttonStyle(.plain)
                }
            } else {
                modeList(entries)
            }
        }
        .onAppear { if least.isEmpty { least = model.leastDifference } }
        .sheet(item: $own) { JournalOwnEntrySheet(model: model, startName: $0.name) }
        .sheet(isPresented: $showWordings) { JournalWordingsSheet(model: model) }
    }

    private func ownButton(_ title: LocalizedStringKey, name: String = "") -> some View {
        Button { own = OwnStart(name: name) } label: {
            Label(title, systemImage: "plus.circle.fill")
                .font(StrandFont.headline)
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Capsule().fill(StrandPalette.accent.opacity(0.22)))
        }
        .buttonStyle(.plain)
    }

    private func rowCard(_ rows: [JournalBook.Entry]) -> some View {
        NoopCard(padding: 12) {
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 { Divider().overlay(StrandPalette.hairline) }
                    JournalCatalogRow(entry: entry, isOn: model.isOn(entry), model: model).equatable()
                }
            }
        }
    }

    // MARK: Suggestions

    private var suggestionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            JournalOverline(text: String(localized: "Worth adding"), symbol: "sparkles", hue: MenuTopic.coach.role)
            NoopCard(padding: 16) {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(model.suggestions, id: \.behaviourId) { s in suggestionRow(s) }
                    Text(model.suggestions.contains(where: \.byCoach)
                         ? "Picked by the coach from your goals, your chat and the mornings nothing explains."
                         : "Entries with good evidence behind them, because several weak mornings have no explanation yet.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// The answered suggestion folds away; the card goes with the last one.
    private func answered(_ take: () -> Void) {
        withAnimation(NoopMotion.gated(NoopMotion.card, reduced: reduceMotion), take)
    }

    private func suggestionRow(_ s: JournalSuggestions.Suggestion) -> some View {
        let entry = model.entries[s.behaviourId]
        let tint = JournalTint.category(entry?.category ?? "")
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: entry?.symbol ?? "circle")
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 36, height: 36)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint.opacity(0.16)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: entry?.name ?? s.behaviourId).font(StrandFont.body.weight(.semibold))
                        .foregroundStyle(StrandPalette.textPrimary)
                    if let reason = s.reason {
                        Text(verbatim: reason).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let old = s.swapFor {
                        Text("In place of \(model.entries[old]?.name ?? old)")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                    }
                }
            }
            HStack(spacing: 8) {
                Button { answered { model.accept(s) } } label: {
                    Text(s.swapFor == nil ? "Ask about it" : "Swap")
                        .font(StrandFont.subhead.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(Capsule().fill(StrandPalette.accent.opacity(0.24)))
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .buttonStyle(.plain)
                Button { answered { model.decline(s) } } label: {
                    Text("No, thanks")
                        .font(StrandFont.subhead.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(Capsule().fill(StrandPalette.surfaceInset))
                        .foregroundStyle(StrandPalette.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Modes

    private var modeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(current == .newInCatalogue
                 ? "New in the catalogue. Each one has a study or a sleep questionnaire behind it. Turn on what fits your days."
                 : "What you are asked, the entries that tell least first. They have not changed or showed the smallest difference.")
                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Show everything") {
                withAnimation(NoopMotion.gated(StrandMotion.fade, reduced: reduceMotion)) { shownMode = .all }
            }
                .font(StrandFont.subhead.weight(.medium))
        }
    }

    @ViewBuilder private func modeList(_ entries: [JournalBook.Entry]) -> some View {
        let byId = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ids = current == .newInCatalogue
            ? JournalBehaviourCatalog.newInGeneration2
            : (least.isEmpty ? model.leastDifference : least)
        let rows = ids.compactMap { byId[$0] }
        if !rows.isEmpty { rowCard(rows) }
    }

    // MARK: Merged

    @ViewBuilder private var mergedSection: some View {
        let merged = (model.page?.entries ?? []).filter { $0.mergedInto != nil }
        if !merged.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                JournalOverline(text: String(localized: "Merged"), symbol: "arrow.triangle.merge")
                NoopCard(padding: 12) {
                    VStack(spacing: 0) {
                        ForEach(Array(merged.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 { Divider().overlay(StrandPalette.hairline) }
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: entry.name).font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                                    Text("Counts as \(model.entries[entry.mergedInto ?? ""]?.name ?? entry.mergedInto ?? "")")
                                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                                }
                                Spacer()
                                Button("Separate") { model.split(entry.id) }
                                    .font(StrandFont.subhead.weight(.medium))
                            }
                            .padding(.vertical, 8)
                        }
                    }
                }
            }
        }
    }

}

/// One entry of the catalogue with its options and its switch. Equatable: the sheet follows the whole journal, and
/// only the row whose entry or switch changed is built again.
private struct JournalCatalogRow: View, Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.entry == rhs.entry && lhs.isOn == rhs.isOn }

    let entry: JournalBook.Entry
    let isOn: Bool
    /// For the taps only, so the row does not watch it.
    let model: JournalBookModel

    var body: some View {
        HStack(spacing: 12) {
            // The switch keeps the category's colour; the symbol sits on the menu tile in its section's menu hue
            // (menu colours, 2026-12-18).
            let tint = JournalTint.category(entry.category)
            MenuSymbolTile(symbol: entry.symbol, role: JournalTint.menuRole(entry.category))
                .frame(height: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: entry.name).font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                if entry.section == JournalSection.mostlySame.rawValue {
                    Text("Mostly the same").font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                }
            }
            Spacer()
            if !entry.isFeeling {
                Menu {
                    Button(entry.section == JournalSection.mostlySame.rawValue ? "Ask daily" : "Move to Mostly the same") {
                        model.setSection(entry.id, mostlySame: entry.section != JournalSection.mostlySame.rawValue)
                    }
                    Button(entry.coachPrivate ? "Share with the coach" : "Keep from the coach") {
                        model.setCoachPrivate(entry.id, !entry.coachPrivate)
                    }
                    if !entry.derived, !JournalMoment.neverAsked.contains(entry.id) {
                        JournalAskWhenPicker(choice: Binding(
                            get: { entry.askWhenSet.flatMap(JournalAskWhen.init) ?? .anyTime },
                            set: { model.setAskWhen(entry.id, $0) }))
                        .pickerStyle(.menu)
                    }
                    if !entry.autoSources.isEmpty {
                        Button(entry.autoMissingIsNo ? "Ask when no data comes" : "Always recorded by a source") {
                            model.setAutoMissingIsNo(entry.id, !entry.autoMissingIsNo)
                        }
                    } else if !entry.derived {
                        // What the switch does, under its name: silence is a no, and only on a day the journal was kept.
                        Button {
                            model.setAutoMissingIsNo(entry.id, !entry.autoMissingIsNo)
                        } label: {
                            Text(entry.autoMissingIsNo ? "Leave empty days open" : "No by default")
                            Text("An empty day counts as no on days you answer something else in the journal.")
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle").foregroundStyle(StrandPalette.textSecondary) }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Toggle("", isOn: Binding(get: { isOn }, set: { model.setActive(entry.id, $0) }))
                    .labelsHidden()
                    .tint(tint)
            }
        }
        .padding(.vertical, 8)
    }
}

/// The search over a list of entries. It hands out the ones that match shortly after typing stops, so a long list is
/// filtered once per word instead of once per letter.
private struct JournalEntrySearch: View {
    private struct Key: Equatable { let text: String; let count: Int }

    let entries: [JournalBook.Entry]
    @Binding var text: String
    /// nil while nothing is searched.
    @Binding var found: Set<String>?
    /// The names folded once, not on every letter.
    @State private var names: [(id: String, name: String)] = []

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(StrandPalette.textTertiary)
            TextField(String(localized: "Search"), text: $text)
                .textFieldStyle(.plain)
                .font(StrandFont.body)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 48)
        .background(Capsule().fill(StrandPalette.surfaceInset))
        .task(id: Key(text: text, count: entries.count)) {
            if names.count != entries.count { names = entries.map { ($0.id, Self.fold($0.name)) } }
            let query = Self.fold(text.trimmingCharacters(in: .whitespaces))
            guard !query.isEmpty else { found = nil; return }
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            found = Set(names.filter { $0.name.contains(query) }.map(\.id))
        }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .widthInsensitive], locale: .current)
    }
}

private struct JournalNothingFound: View {
    let text: String

    var body: some View {
        Text("Nothing found for “\(text)”")
            .font(StrandFont.subhead)
            .foregroundStyle(StrandPalette.textSecondary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 12)
    }
}

/// In which window an entry is asked. "Never in a window" leaves it on the journal page.
struct JournalAskWhenPicker: View {
    @Binding var choice: JournalAskWhen

    var body: some View {
        Picker("When to ask", selection: $choice) {
            Text("Any time").tag(JournalAskWhen.anyTime)
            Text("Morning").tag(JournalAskWhen.morning)
            Text("Before bed").tag(JournalAskWhen.evening)
            Text("Never in a window").tag(JournalAskWhen.whenItHappens)
        }
    }
}

// MARK: - Own entry

/// The assistant for an own entry: name, category, what to record, when to ask. With the coach on, one sentence
/// fills the fields.
struct JournalOwnEntrySheet: View {
    @EnvironmentObject private var coach: AICoachEngine
    @ObservedObject var model: JournalBookModel
    var startName = ""
    var onCreated: (String) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss

    @State private var sentence = ""
    @State private var asking = false
    @State private var note: String?
    @State private var name = ""
    @State private var category = JournalBehaviourCategory.other.rawValue
    @State private var amount = false
    @State private var time = false
    @State private var duration = false
    @State private var unit = JournalUnit.mg.rawValue
    @State private var askWhen = JournalAskWhen.anyTime
    @State private var mostlySame = false

    var body: some View {
        JournalSheetFrame(title: String(localized: "Own entry"), saveFailed: model.saveFailed) {
            if CoachFeaturePrefs.isEnabled && coach.isConfigured {
                NoopCard(padding: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Describe it in one sentence").font(StrandFont.subhead.weight(.semibold))
                        TextField(String(localized: "I take 2 g of glycine before bed"), text: $sentence, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                        Button { Task { await suggest() } } label: {
                            if asking { ProgressView() } else { Label("Fill in", systemImage: "sparkles") }
                        }
                        .buttonStyle(.bordered)
                        .disabled(sentence.trimmingCharacters(in: .whitespaces).isEmpty || asking)
                        if let note { Text(verbatim: note).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary) }
                    }
                }
            }
            NoopCard(padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    TextField(String(localized: "Name"), text: $name).textFieldStyle(.roundedBorder)
                    Picker("Category", selection: $category) {
                        ForEach(JournalBehaviourCategory.displayOrder, id: \.self) {
                            Text(verbatim: JournalBehaviourNames.categoryName($0, languageTag: JournalLanguage.tag)).tag($0.rawValue)
                        }
                    }
                    Text("What to record").strandOverline()
                    Toggle("How much", isOn: $amount)
                    if amount {
                        Picker("Unit", selection: $unit) {
                            ForEach([JournalUnit.mg, .g, .ug, .iu, .ml, .drinks, .minutes], id: \.self) {
                                Text(verbatim: $0.rawValue).tag($0.rawValue)
                            }
                        }
                    }
                    Toggle("When", isOn: $time)
                    Toggle("How long", isOn: $duration)
                    LabeledContent("When to ask") { JournalAskWhenPicker(choice: $askWhen).labelsHidden() }
                    Toggle("Rarely changes (Mostly the same)", isOn: $mostlySame)
                }
            }
            JournalSaveButton {
                let own = JournalBook.OwnEntry(
                    name: name.trimmingCharacters(in: .whitespaces), category: category,
                    captures: [amount ? "amount" : nil, time ? "time" : nil, duration ? "duration" : nil].compactMap { $0 },
                    unit: amount ? unit : nil,
                    section: mostlySame ? JournalSection.mostlySame.rawValue : JournalSection.daily.rawValue,
                    askWhen: askWhen.rawValue)
                guard let id = await model.create(own) else { return false }
                onCreated(id)
                return true
            } label: { Text("Add").frame(maxWidth: .infinity) }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .onAppear { if name.isEmpty { name = startName } }
    }

    private func suggest() async {
        asking = true
        defer { asking = false }
        switch await coach.journalAssistantEntry(for: sentence) {
        case .own(let own)?:
            name = own.name
            category = own.category
            amount = own.captures.contains("amount")
            time = own.captures.contains("time")
            duration = own.captures.contains("duration")
            unit = own.unit ?? unit
            // The assistant only knows evening or not.
            askWhen = own.askWhen == JournalAskWhen.evening.rawValue ? .evening : .anyTime
            mostlySame = own.section == JournalSection.mostlySame.rawValue
            note = String(localized: "Check the fields, then add.")
        case .catalogue(let id)?:
            guard await model.setActive(id, true).value else { note = nil; return }
            note = String(localized: "The journal already has this: \(JournalAnswers.label(forStored: id, languageTag: JournalLanguage.tag)). It is now asked.")
        case nil:
            note = String(localized: "The coach could not fill this in. Fill in the fields yourself.")
        }
    }
}

// MARK: - Tidy-up

/// Imported wordings the journal does not know yet: sort each once, to an entry, as a new one, or leave it out.
/// With the coach on it proposes all of them at once; nothing changes before the wearer confirms.
struct JournalTidyUpSheet: View {
    @EnvironmentObject private var coach: AICoachEngine
    @ObservedObject var model: JournalBookModel
    @State private var suggestions: [JournalCleanup.Suggestion] = []
    @State private var accepted: Set<String> = []
    @State private var asking = false
    @State private var failed = false
    @State private var picking: JournalBook.Unsorted?
    @State private var creating: JournalBook.Unsorted?
    /// Wordings ticked for one action on all of them.
    @State private var selected: Set<String> = []
    @State private var pickingMany = false
    @State private var creatingMany = false

    var body: some View {
        JournalSheetFrame(title: String(localized: "Tidy up"), saveFailed: model.saveFailed, lazy: true,
                          bar: selected.isEmpty ? nil : AnyView(batchBar)) {
            Text("These questions came with an import and fit no entry yet. Sort each once; every answer follows it.")
                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if CoachFeaturePrefs.isEnabled && coach.isConfigured && suggestions.isEmpty && !model.unsorted.isEmpty {
                Button { Task { await ask() } } label: {
                    if asking { ProgressView() } else { Label("Let the coach propose", systemImage: "sparkles") }
                }
                .buttonStyle(.bordered)
                .disabled(asking)
                Text("Only the question texts are sent, never your answers.")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                if failed {
                    Text("The coach could not be reached or gave no usable answer. Sort them yourself or try again.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                }
            }
            if !suggestions.isEmpty { proposals }
            ForEach(model.unsorted, id: \.wording) { item in
                NoopCard(padding: 12) {
                    HStack(spacing: 12) {
                        let on = selected.contains(item.wording)
                        Button {
                            if on { selected.remove(item.wording) } else { selected.insert(item.wording) }
                        } label: {
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(on ? StrandPalette.accent : StrandPalette.textTertiary)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: item.wording))
                        .accessibilityAddTraits(on ? .isSelected : [])
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: item.wording).font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                            Text("\(item.answers) answers").font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                        }
                        Spacer()
                        Menu {
                            Button("Assign to an entry") { picking = item }
                            Button("New entry") { creating = item }
                            Button("Leave out", role: .destructive) { model.decide(item.wording, behaviourId: nil) }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                }
            }
            if model.unsorted.isEmpty {
                Text("Nothing left to sort.").font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
            }
        }
        .sheet(item: $picking) { item in
            JournalEntryPicker(entries: model.page?.entries ?? []) { id, qualifier in
                model.decide(item.wording, behaviourId: id, qualifier: qualifier)
            }
        }
        .sheet(item: $creating) { item in
            JournalOwnEntrySheet(model: model, startName: item.wording.trimmingCharacters(in: CharacterSet(charactersIn: "?"))) { id in
                model.decide(item.wording, behaviourId: id)
            }
            .environmentObject(coach)
        }
        .sheet(isPresented: $pickingMany) {
            JournalEntryPicker(entries: model.page?.entries ?? []) { id, qualifier in
                let wordings = Array(selected)
                selected = []
                model.decide(wordings, behaviourId: id, qualifier: qualifier)
            }
        }
        .sheet(isPresented: $creatingMany) {
            let first = model.unsorted.first { selected.contains($0.wording) }?.wording ?? ""
            JournalOwnEntrySheet(model: model, startName: first.trimmingCharacters(in: CharacterSet(charactersIn: "?"))) { id in
                let wordings = Array(selected)
                selected = []
                model.decide(wordings, behaviourId: id)
            }
            .environmentObject(coach)
        }
    }

    /// One action for every ticked wording.
    private var batchBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(selected.count) selected").font(StrandFont.subhead.weight(.semibold))
                Spacer()
                Button("Deselect") { selected = [] }.font(StrandFont.subhead)
            }
            JournalFlowLayout(spacing: 8) {
                batchButton(String(localized: "Assign to one entry"), primary: true) { pickingMany = true }
                batchButton(String(localized: "Make one new entry")) { creatingMany = true }
                batchButton(String(localized: "Leave out")) {
                    let wordings = Array(selected)
                    selected = []
                    model.decide(wordings, behaviourId: nil)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private func batchButton(_ title: String, primary: Bool = false, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(verbatim: title)
                .font(StrandFont.subhead.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(minHeight: 40)
                .background(Capsule().fill(primary ? StrandPalette.accent.opacity(0.24) : StrandPalette.surfaceInset))
                .foregroundStyle(StrandPalette.textPrimary)
        }
        .buttonStyle(.plain)
    }

    private var proposals: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("The coach proposes").strandOverline()
            NoopCard(padding: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(suggestions, id: \.wording) { s in
                        Toggle(isOn: Binding(get: { accepted.contains(s.wording) },
                                             set: { if $0 { accepted.insert(s.wording) } else { accepted.remove(s.wording) } })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: s.wording).font(StrandFont.subhead)
                                Text(verbatim: proposalText(s)).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            }
                        }
                    }
                    Button {
                        Task {
                            if await model.apply(suggestions.filter { accepted.contains($0.wording) }).value { suggestions = [] }
                        }
                    } label: { Text("Apply \(accepted.count)").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                    .disabled(accepted.isEmpty)
                }
            }
        }
    }

    private func proposalText(_ s: JournalCleanup.Suggestion) -> String {
        switch s.action {
        case "map":
            let key = s.qualifier.map { "\(s.behaviourId ?? "").\($0)" } ?? (s.behaviourId ?? "")
            return "→ " + JournalAnswers.label(forStored: key, languageTag: JournalLanguage.tag)
        case "new": return String(localized: "New entry: \(s.own?.name ?? s.wording)")
        default: return String(localized: "Leave out")
        }
    }

    private func ask() async {
        asking = true
        failed = false
        defer { asking = false }
        guard let result = await coach.journalCleanupSuggestions(for: model.unsorted.map(\.wording)) else {
            failed = true
            return
        }
        suggestions = result
        accepted = Set(result.map(\.wording))
    }
}

extension JournalBook.Unsorted: @retroactive Identifiable {
    public var id: String { wording }
}

/// Picks the entry a wording means; a feeling asks for its end.
struct JournalEntryPicker: View {
    let entries: [JournalBook.Entry]
    let pick: (String, String?) -> Void
    @State private var search = ""
    @State private var found: Set<String>?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        JournalSheetFrame(title: String(localized: "Assign to an entry"), lazy: true) {
            let all = entries.filter { !$0.archived }
            let shown = found.map { found in all.filter { found.contains($0.id) } } ?? all
            JournalEntrySearch(entries: all, text: $search, found: $found)
            if shown.isEmpty && found != nil { JournalNothingFound(text: search) }
            ForEach(shown) { entry in
                if entry.isFeeling {
                    HStack {
                        Text(verbatim: entry.name).font(StrandFont.subhead)
                        Spacer()
                        Button(entry.steps.first?.word ?? "low") { pick(entry.id, "low"); dismiss() }.buttonStyle(.bordered)
                        Button(entry.steps.last?.word ?? "high") { pick(entry.id, "high"); dismiss() }.buttonStyle(.bordered)
                    }
                } else {
                    Button { pick(entry.id, nil); dismiss() } label: {
                        HStack {
                            Image(systemName: entry.symbol).frame(width: 24)
                            Text(verbatim: entry.name)
                            Spacer()
                            Text(verbatim: entry.categoryName).font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Asked as

/// One wording an entry was asked as: who put it there, how often it was answered, and Release.
struct JournalAskedAsLine: View {
    let item: JournalBook.AskedAs
    var mergedName: String?
    let release: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.wording).font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: [Self.origin(item.origin), String(localized: "\(item.answers) answers"),
                                mergedName.map { String(localized: "via \($0)") }].compactMap { $0 }.joined(separator: " · "))
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            }
            Spacer()
            Button("Release", action: release)
                .font(StrandFont.subhead.weight(.medium))
        }
        .padding(.vertical, 8)
    }

    static func origin(_ origin: JournalWordingResolver.Origin) -> String {
        switch origin {
        case .table: return String(localized: "Known wording")
        case .name: return String(localized: "Same name")
        case .user: return String(localized: "Sorted by you")
        case .coach: return String(localized: "Sorted with the coach")
        case .adopted: return String(localized: "From the older journal")
        }
    }
}

/// Every question wording and the entry it counts for, for "What to ask".
struct JournalWordingsSheet: View {
    @ObservedObject var model: JournalBookModel
    @State private var releasing: JournalBook.AskedAs?

    var body: some View {
        JournalSheetFrame(title: String(localized: "Question wordings"), saveFailed: model.saveFailed) {
            Text("Each question an import or the older journal asked, and the entry its answers count for. Release one to sort it again.")
                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            let ids = model.askedAs.keys.sorted { (model.entries[$0]?.name ?? $0) < (model.entries[$1]?.name ?? $1) }
            ForEach(ids, id: \.self) { id in
                VStack(alignment: .leading, spacing: 8) {
                    let entry = model.entries[id]
                    JournalOverline(text: entry?.name ?? id, symbol: entry?.symbol,
                                    hue: JournalTint.menuRole(entry?.category ?? ""))
                    NoopCard(padding: 12) {
                        VStack(spacing: 0) {
                            ForEach(Array((model.askedAs[id] ?? []).enumerated()), id: \.element.wording) { index, item in
                                if index > 0 { Divider().overlay(StrandPalette.hairline) }
                                JournalAskedAsLine(item: item, mergedName: item.mergedFrom.map { model.entries[$0]?.name ?? $0 }) {
                                    releasing = item
                                }
                            }
                        }
                    }
                }
            }
        }
        .confirmationDialog(Text("Release this question?"), isPresented: Binding(get: { releasing != nil },
                                                                                  set: { if !$0 { releasing = nil } }),
                            titleVisibility: .visible, presenting: releasing) { item in
            Button("Release") { model.release(item.wording) }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text("Its \(item.answers) answers no longer count there and wait in Tidy up until you sort it again. Nothing is deleted.")
        }
    }
}

// MARK: - Sets

/// A one-tap set ("Morning": creatine 5 g, magnesium 300 mg): its name and its entries with amounts.
struct JournalStackEditor: View {
    @ObservedObject var model: JournalBookModel
    @State var stack: JournalStack
    @State private var picking = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        JournalSheetFrame(title: String(localized: "Set"), saveFailed: model.saveFailed) {
            TextField(String(localized: "Name, for example Morning"), text: $stack.name).textFieldStyle(.roundedBorder)
            ForEach(stack.items.indices, id: \.self) { i in
                let entry = model.entries[stack.items[i].behaviourId]
                NoopCard(padding: 12) {
                    HStack(spacing: 12) {
                        Text(verbatim: entry?.name ?? stack.items[i].behaviourId).font(StrandFont.subhead)
                        Spacer()
                        if entry?.captures.contains("amount") == true {
                            TextField(String(localized: "Amount"), value: $stack.items[i].amount, format: .number)
                                .frame(width: 80)
                                .textFieldStyle(.roundedBorder)
                            Text(verbatim: entry?.unitName ?? "").foregroundStyle(StrandPalette.textSecondary)
                        }
                        Button(role: .destructive) { stack.items.remove(at: i) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.plain)
                    }
                }
            }
            Button { picking = true } label: { Label("Add entry", systemImage: "plus") }.buttonStyle(.bordered)
            JournalSaveButton {
                stack.updatedTs = Int(Date().timeIntervalSince1970)
                return await model.save(stack).value
            } label: { Text("Save").frame(maxWidth: .infinity) }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(stack.name.trimmingCharacters(in: .whitespaces).isEmpty || stack.items.isEmpty)
        }
        .sheet(isPresented: $picking) {
            JournalEntryPicker(entries: (model.page?.entries ?? []).filter { !$0.isFeeling && !$0.derived }) { id, _ in
                let entry = model.entries[id]
                stack.items.append(.init(behaviourId: id, amount: entry?.presets.first?.amount, unit: entry?.unit))
            }
        }
    }
}

/// Uses `.numericText()` on iOS 17+ / macOS 14+ while keeping macOS 13 compiling cleanly.
private struct NumericTextTransitionCompat: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, macOS 14.0, *) {
            content.contentTransition(.numericText())
        } else {
            content
        }
    }
}
