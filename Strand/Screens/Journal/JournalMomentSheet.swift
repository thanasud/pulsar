import SwiftUI
import StrandCore
import StrandDesign
import WhoopStore

// One small window by the time of day (PLAN_smooth.C.md, C3): the night in the morning, coffee in the afternoon, how
// hard a workout was after it, the day before bed. At most three questions, answered with one tap each. What is asked
// and when is the core's (`JournalMoment`); the answers go through the journal's own model.
//
// Analysis migration required: no. Journal answers and ratings are inputs.

struct JournalMomentSheet: View {
    let window: JournalMomentWindow
    /// Opens the workout editor once this window has closed.
    let editTimes: (JournalMoment.WorkoutAsk) -> Void
    @ObservedObject private var moments = JournalMomentStore.shared
    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss
    @Environment(\.journalStyle) private var style
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Which questions currently hold an answer; clearing a scale step removes it.
    @State private var answeredIds: Set<String> = []
    private var answered: Bool { !answeredIds.isEmpty || effort != nil }
    /// "None yet", "Skip" and "Edit times": no answer, but no plain closing either.
    @State private var setAside = false
    @State private var finished = false
    @State private var coffee = Coffee()
    @State private var effort: Int?
    @State private var rating: Task<Void, Never>?
    @State private var ratingFailed = false
    /// The height of the content. Measured before the window is shown, so it does not open at 420 and resize; an
    /// answer that brings another question makes the window grow with it.
    @State private var height: CGFloat = 0

    /// The coffee answer, kept here until the window closes.
    struct Coffee: Equatable {
        enum Last: Equatable { case morning, noon, justNow, at(Date) }
        /// 0 is "none yet", nil no choice.
        var cups: Int?
        var last: Last?
        var saved = false
    }

    private var slot: JournalMoment.Slot { window.ask.slot }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                switch window.ask.content {
                case .questions(let questions): ask(questions)
                case .workout(let workout): ask(workout)
                case .keepAsking(let slot): askToKeep(slot)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 26)
            .padding(.bottom, 6)
            .background(GeometryReader { Color.clear.preference(key: HeightKey.self, value: $0.size.height) })
        }
        .onPreferenceChange(HeightKey.self) { value in
            guard value > 1 else { return }
            guard height == 0 else { height = value; return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { height = value }
        }
        .opacity(height == 0 && !typeSize.isAccessibilitySize ? 0 : 1)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(max(height, 1))])
        .solidSheet()
        .presentationDragIndicator(.visible)
        .onDisappear(perform: finish)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: look.symbol)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(look.tint)
                .frame(width: 44, height: 44)
                .background(look.tint.opacity(0.16), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(StrandFont.title2)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let line {
                    Text(verbatim: line)
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(StrandPalette.textSecondary)
                    .frame(width: 36, height: 36)
                    .background(style.fill, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Close"))
        }
    }

    private var look: (symbol: String, tint: Color) {
        switch slot {
        case .morning: return ("sun.horizon.fill", StrandPalette.metricAmber)
        case .afternoon: return (asksForCoffee ? "cup.and.saucer.fill" : "sun.max.fill", StrandPalette.metricAmber)
        case .workout:
            if case .workout(let workout) = window.ask.content { return (sportSymbol(workout.sport), StrandPalette.effortColor) }
            return ("figure.run", StrandPalette.effortColor)
        case .evening: return ("moon.stars.fill", StrandPalette.restColor)
        }
    }

    private var title: String {
        switch slot {
        case .morning: return String(localized: "Good morning")
        case .afternoon: return String(localized: "This afternoon")
        case .workout:
            guard case .workout(let workout) = window.ask.content else { return String(localized: "After a workout") }
            return String(localized: "\(WorkoutSource.localizedDisplaySport(workout.sport)) finished")
        case .evening: return String(localized: "Before bed")
        }
    }

    private var line: String? {
        switch window.ask.content {
        case .keepAsking: return nil
        case .workout(let workout):
            let time = Self.duration(workout.durationS)
            return workout.parts.count > 1 ? String(localized: "\(workout.parts.count) parts, \(time) active") : time
        case .questions(let questions):
            switch slot {
            case .morning where questions.contains(where: { $0.day != window.ask.day }): return String(localized: "How was last night?")
            case .afternoon where asksForCoffee: return String(localized: "Today's coffee is not logged yet")
            case .evening: return String(localized: "How was today?")
            default: return String(localized: "How is today so far?")
            }
        }
    }

    private var asksForCoffee: Bool {
        window.ask.questions.contains { if case .cups = $0.kind { return true } else { return false } }
    }

    static func duration(_ seconds: Int) -> String {
        let minutes = Int((Double(seconds) / 60).rounded())
        return minutes < 60 ? String(localized: "\(minutes) min") : String(localized: "\(minutes / 60) h \(minutes % 60) min")
    }

    // MARK: Questions

    @ViewBuilder private func ask(_ questions: [JournalMoment.Question]) -> some View {
        ForEach(questions) { question in
            if let model = window.pages[question.day] {
                if case .cups = question.kind {
                    JournalMomentCoffee(coffee: $coffee)
                } else {
                    JournalMomentQuestion(question: question, model: model,
                                          aboutYesterday: slot == .morning && question.day != window.ask.day,
                                          onAnswerChanged: { id, hasValue in
                                              if hasValue { answeredIds.insert(id) } else { answeredIds.remove(id) }
                                          })
                }
            }
        }
        ForEach(window.pages.keys.sorted(), id: \.self) { day in
            if let model = window.pages[day] { SaveFailure(model: model) }
        }
        JournalSaveButton { await saveCoffee() } label: { doneLabel }
            .buttonStyle(StrandPressableButtonStyle(cornerRadius: 25))
    }

    private struct SaveFailure: View {
        @ObservedObject var model: JournalBookModel
        var body: some View { if model.saveFailed { JournalSaveError() } }
    }

    private var doneLabel: some View {
        Text("Done")
            .font(StrandFont.headline)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Capsule().fill(StrandPalette.accent))
            .foregroundStyle(StrandPalette.forgeOnAccent)
    }

    /// Writes the cups chosen here, once. True when nothing is left to store.
    private func saveCoffee() async -> Bool {
        guard let save = storeCoffee() else { return true }
        let stored = await save.value
        if !stored { coffee.saved = false }
        return stored
    }

    private func storeCoffee() -> JournalBookModel.Save? {
        guard let cups = coffee.cups, cups > 0, !coffee.saved,
              let question = window.ask.questions.first(where: { if case .cups = $0.kind { return true } else { return false } }),
              case .cups(_, let mg) = question.kind, let model = window.pages[question.day] else { return nil }
        coffee.saved = true
        let day = question.day, minute = lastCup(day: day)
        return model.write {
            try await JournalBook.setCups(store: $0, day: day, count: cups, lastMinuteOfDay: minute, amount: mg)
        }
    }

    private func lastCup(day: String) -> Int? {
        switch coffee.last {
        case .morning: return 9 * 60
        case .noon: return 12 * 60
        case .justNow: return JournalBook.minuteOfDay(for: Date(), journalDay: day)
        case .at(let time): return Self.minute(of: time, day: day, now: Date())
        case nil: return nil
        }
    }

    /// A time picked for `day`. The wheel only knows hours and minutes: after midnight, still on the evening before,
    /// a small hour is one of the past minutes and belongs to the end of `day`, not to its beginning.
    static func minute(of time: Date, day: String, now: Date) -> Int {
        let minute = JournalBookModel.minuteNow(time)
        let isPastMidnight = (JournalBook.minuteOfDay(for: now, journalDay: day) ?? 0) >= 1440
        return isPastMidnight && minute < 4 * 60 ? minute + 1440 : minute
    }

    // MARK: Workout

    @ViewBuilder private func ask(_ workout: JournalMoment.WorkoutAsk) -> some View {
        JournalCard {
            HStack(alignment: .firstTextBaseline) {
                Text(String(localized: "moment.effort.title", defaultValue: "How hard was it?"))
                    .font(StrandFont.body.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                Spacer(minLength: 8)
                if effort == nil {
                    Button {
                        moments.update { $0.recordSkipWorkout(workout.sessionId) }
                        setAside = true
                        dismiss()
                    } label: {
                        Text("Skip")
                            .font(StrandFont.subhead.weight(.semibold))
                            .foregroundStyle(StrandPalette.accent)
                            .padding(.vertical, 12)
                            .padding(.leading, 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, -12)
                }
            }
            HStack(spacing: 6) {
                ForEach(Self.efforts, id: \.rpe) { step in
                    JournalMomentChip(text: step.word, on: effort == step.rpe, tint: StrandPalette.effortColor) {
                        rate(step.rpe, workout)
                    }
                }
            }
        }
        JournalCard {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Self.clock(workout.startTs)) to \(Self.clock(workout.endTs))")
                        .font(StrandFont.body.weight(.semibold).monospacedDigit())
                        .foregroundStyle(StrandPalette.textPrimary)
                    if let rests = Self.rests(workout.parts) {
                        Text(verbatim: rests)
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                }
                Spacer(minLength: 8)
                if workout.editable {
                    Button {
                        setAside = true
                        editTimes(workout)
                        dismiss()
                    } label: {
                        Text("Edit times")
                            .font(StrandFont.subhead.weight(.semibold))
                            .foregroundStyle(StrandPalette.accent)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        if ratingFailed { JournalSaveError() }
        Button { dismiss() } label: { doneLabel }.buttonStyle(StrandPressableButtonStyle(cornerRadius: 25))
    }

    private static var efforts: [(word: String, rpe: Int)] { [
        (String(localized: "moment.effort.easy", defaultValue: "Easy"), 3),
        (String(localized: "moment.effort.fine", defaultValue: "Fine"), 5),
        (String(localized: "Hard"), 8),
        (String(localized: "Very hard"), 9),
        (String(localized: "moment.effort.allOut", defaultValue: "All out"), 10),
    ] }

    /// Shown at once and stored behind it, one tap after another.
    private func rate(_ rpe: Int, _ workout: JournalMoment.WorkoutAsk) {
        guard rpe != effort else { return }
        let before = effort, earlier = rating
        effort = rpe
        ratingFailed = false
        StrandHaptic.light.play()
        let repo = repo
        rating = Task {
            await earlier?.value
            if let store = await repo.storeHandle(),
               await SessionRPEEntry.record(store: store, rpe: Double(rpe), startTs: workout.startTs, sport: workout.sport,
                                            sessionId: workout.sessionId, ratedAtTs: Int(Date().timeIntervalSince1970)) {
                // Today's tile and "How was yesterday?" read the rating from there; without it they would ask again.
                await repo.refreshTrainingGuidance()
            } else if effort == rpe {
                effort = before
                ratingFailed = true
            }
        }
    }

    private static func clock(_ ts: Int) -> String {
        Date(timeIntervalSince1970: TimeInterval(ts)).formatted(date: .omitted, time: .shortened)
    }

    /// "2 rests, 38 min": the gaps between the parts of one workout; nil for a workout in one piece.
    static func rests(_ parts: [JournalMoment.WorkoutAsk.Part]) -> String? {
        let gaps = zip(parts, parts.dropFirst()).map { $1.startTs - $0.endTs }.filter { $0 > 0 }
        guard !gaps.isEmpty else { return nil }
        let time = duration(gaps.reduce(0, +))
        return gaps.count == 1 ? String(localized: "1 rest, \(time)") : String(localized: "\(gaps.count) rests, \(time)")
    }

    // MARK: Whether to go on

    private func askToKeep(_ slot: JournalMoment.Slot) -> some View {
        JournalCard {
            Text("Should this window still come up?")
                .font(StrandFont.body.weight(.semibold))
                .foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                JournalMomentChip(text: String(localized: "moment.window.keep", defaultValue: "Yes"), on: false,
                                  tint: StrandPalette.accent) { keep(slot, true) }
                JournalMomentChip(text: String(localized: "Stop it"), on: false, tint: StrandPalette.accent) { keep(slot, false) }
            }
        }
    }

    private func keep(_ slot: JournalMoment.Slot, _ keep: Bool) {
        moments.update { $0.recordKeepWindowResponse(slot: slot, keep: keep) }
        setAside = true
        dismiss()
    }

    // MARK: Closing

    private func finish() {
        guard !finished else { return }
        finished = true
        let slot = slot, now = Int(Date().timeIntervalSince1970)
        let cups = coffee.cups ?? 0
        let coffeeDay = window.ask.questions.first { if case .cups = $0.kind { return true } else { return false } }?.day
        moments.update { memory in
            if coffee.cups == 0, let coffeeDay { memory.recordNotYet(id: "caffeine", day: coffeeDay) }
            if answered || cups > 0 {
                memory.recordClosed(slot: slot, answered: true, at: now)
            } else if setAside || coffee.cups == 0 || window.byHand {
                memory.lastClosedTs = now
            } else {
                memory.recordClosed(slot: slot, answered: false, at: now)
            }
        }
        // Closed without "Done": a choice made still counts.
        _ = storeCoffee()
    }

    private struct HeightKey: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }
}

// MARK: - One question

/// A feeling as its five steps, or an entry with its switch, both as the journal page shows them. A suggestion from
/// yesterday is asked like any other question: nothing is chosen before the wearer taps.
private struct JournalMomentQuestion: View {
    let question: JournalMoment.Question
    @ObservedObject var model: JournalBookModel
    /// A question the evening left open, asked the morning after.
    let aboutYesterday: Bool
    let onAnswerChanged: (String, Bool) -> Void
    @State private var keepsAsking: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if question.kind == .scale {
                JournalCard {
                    ForEach(question.ids, id: \.self) { id in
                        if let entry = model.entries[id] {
                            JournalScaleRow(row: shown(entry), entry: entry, canEdit: true) { step in
                                onAnswerChanged(id, step != nil)
                                model.rate(id, step: step)
                            }
                            .equatable()
                        }
                    }
                    if let note {
                        Text(verbatim: note).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    }
                }
            } else if let entry = model.entries[question.id] {
                JournalEntryRow(row: shown(entry), entry: entry, intakes: [], tint: JournalTint.category(entry.category),
                                canEdit: true, note: note, asksOnly: true, confirm: { answer(true) },
                                answer: { answer($0) }, clear: { onAnswerChanged(question.id, false); model.clear(question.id) })
                    .equatable()
            }
            if question.offerStop { offer }
        }
    }

    private func shown(_ entry: JournalBook.Entry) -> JournalBook.Row {
        guard let row = model.page?.rows.first(where: { $0.id == entry.id }), row.state == "answered" else {
            return JournalBook.openRow(entry)
        }
        return row
    }

    /// The same answer as yesterday brings yesterday's amount and time along, as confirming it on the page does.
    private func answer(_ yes: Bool) {
        onAnswerChanged(question.id, true)
        if let row = model.page?.rows.first(where: { $0.id == question.id }), row.state == "suggested", row.answer == yes {
            model.answer(row.id, yes: yes, amount: row.amount, unit: row.unit, minute: row.minuteOfDay,
                         duration: row.durationMinutes, origin: .yesterday)
        } else {
            model.answer(question.id, yes: yes)
        }
    }

    private var note: String? {
        var parts: [String] = []
        if aboutYesterday, !JournalMoment.morningNightOrder.contains(question.id) { parts.append(String(localized: "Yesterday")) }
        if case .needsDays(let days)? = question.reason {
            parts.append(days == 1 ? String(localized: "1 more day until a first result")
                         : String(localized: "\(days) more days until a first result"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Thirty equal answers can show no difference. Stopping takes the question out of the windows, not the journal.
    private var offer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Same answer for 30 days.")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
            HStack(spacing: 8) {
                JournalMomentChip(text: String(localized: "Stop asking"), on: keepsAsking == false, tint: StrandPalette.accent) {
                    keepsAsking = false
                    onAnswerChanged("offer:\(question.id)", true)
                    model.setAskWhen(question.id, .whenItHappens)
                }
                JournalMomentChip(text: String(localized: "moment.question.keep", defaultValue: "Keep"),
                                  on: keepsAsking == true, tint: StrandPalette.accent) {
                    if keepsAsking == false { model.setAskWhen(question.id, .anyTime) }
                    keepsAsking = true
                    onAnswerChanged("offer:\(question.id)", true)
                    JournalMomentStore.shared.update { $0.recordKeepAsking(question.id) }
                }
            }
        }
        .padding(.horizontal, 12)
    }
}

// MARK: - Coffee

/// How many cups and when the last one was. Three or more turns its chip into a stepper in the same place.
private struct JournalMomentCoffee: View {
    @Binding var coffee: JournalMomentSheet.Coffee
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tint: Color { StrandPalette.metricAmber }
    private var cups: Int { coffee.cups ?? 0 }

    var body: some View {
        JournalCard {
            Text("How many cups today?")
                .font(StrandFont.body.weight(.semibold))
                .foregroundStyle(StrandPalette.textPrimary)
            HStack(spacing: 6) {
                chip(String(localized: "moment.coffee.none", defaultValue: "None yet"), on: coffee.cups == 0) { set(0) }
                chip("1", on: cups == 1) { set(1) }
                chip("2", on: cups == 2) { set(2) }
                if cups >= 3 { stepper } else { chip("3+", on: false) { set(3) } }
            }
            Text("When was the last one?")
                .font(StrandFont.body.weight(.semibold))
                .foregroundStyle(StrandPalette.textPrimary)
                .padding(.top, 4)
                .opacity(coffee.cups == 0 ? 0.4 : 1)
            HStack(spacing: 6) {
                chip(String(localized: "Morning"), on: coffee.last == .morning) { set(.morning) }
                chip(String(localized: "Noon"), on: coffee.last == .noon) { set(.noon) }
                chip(String(localized: "Just now"), on: coffee.last == .justNow) { set(.justNow) }
                if case .at(let time)? = coffee.last {
                    DatePicker("", selection: Binding(get: { time }, set: { coffee.last = .at($0) }), displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .accessibilityLabel(Text("Set time"))
                } else {
                    chip(String(localized: "Set time"), on: false) { set(.at(Date())) }
                }
            }
            .disabled(coffee.cups == 0)
            .opacity(coffee.cups == 0 ? 0.4 : 1)
        }
        .animation(NoopMotion.gated(NoopMotion.value, reduced: reduceMotion), value: coffee)
    }

    private func set(_ cups: Int) {
        StrandHaptic.light.play()
        coffee.cups = cups
        if cups == 0 { coffee.last = nil }
    }

    /// A time without a number of cups means one cup, and the row above shows it.
    private func set(_ last: JournalMomentSheet.Coffee.Last) {
        StrandHaptic.light.play()
        coffee.last = last
        if coffee.cups == nil { coffee.cups = 1 }
    }

    private func chip(_ text: String, on: Bool, pick: @escaping () -> Void) -> some View {
        JournalMomentChip(text: text, on: on, tint: tint, pick: pick)
    }

    private var stepper: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return HStack(spacing: 0) {
            step("minus", String(localized: "Fewer")) { set(cups - 1) }
            Text(verbatim: "\(cups)")
                .font(StrandFont.subhead.weight(.semibold).monospacedDigit())
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(minWidth: 20)
            step("plus", String(localized: "One more")) { set(min(12, cups + 1)) }
        }
        .frame(minHeight: 46)
        .background(shape.fill(tint.opacity(0.24)))
        .overlay(shape.strokeBorder(tint.opacity(0.7), lineWidth: 1))
        .layoutPriority(1)
    }

    private func step(_ symbol: String, _ label: String, tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(width: 44, height: 46)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: label))
    }
}

/// One choice out of a few: quiet until chosen, then in the question's colour.
struct JournalMomentChip: View {
    let text: String
    let on: Bool
    let tint: Color
    let pick: () -> Void
    @Environment(\.journalStyle) private var style

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Button(action: pick) {
            Text(verbatim: text)
                .font(StrandFont.subhead.weight(on ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(StrandPalette.textPrimary)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(shape.fill(on ? tint.opacity(0.24) : style.fill))
                .overlay { if on { shape.strokeBorder(tint.opacity(0.7), lineWidth: 1) } }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
