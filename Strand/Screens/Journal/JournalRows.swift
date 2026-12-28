import SwiftUI
import StrandCore
import StrandDesign

// The journal's rows, shared by the day page and the windows that ask by time of day: a feeling as five steps and an
// entry with its switch. They show what they are given and hand each tap to their host.
//
// Analysis migration required: no.

/// One feeling as its five steps, the good end on the right. Tapping the chosen step takes it back (`pick(nil)`).
struct JournalScaleRow: View, Equatable {
    /// As `JournalEntryRow`: an equal row means an equal action, so the closure is left out.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.row == rhs.row && lhs.entry == rhs.entry && lhs.canEdit == rhs.canEdit
    }

    let row: JournalBook.Row
    let entry: JournalBook.Entry?
    let canEdit: Bool
    let pick: (Int?) -> Void
    @Environment(\.journalStyle) private var style
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The good end sits on the right on every scale: tension's calm end is its lowest step, so it runs reversed.
        let steps = JournalTint.lowIsGood.contains(row.id) ? Array((entry?.steps ?? []).reversed()) : (entry?.steps ?? [])
        let chosen = steps.first { $0.value == row.scale }
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: entry?.name ?? row.id)
                    .font(StrandFont.body.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                Spacer()
                if let chosen {
                    Text(verbatim: chosen.word)
                        .font(StrandFont.footnote.weight(.semibold))
                        .foregroundStyle(JournalTint.step(row.id, chosen.value))
                        .transition(.opacity)
                }
            }
            HStack(spacing: 6) {
                ForEach(steps, id: \.value) { step in button(step) }
            }
            // What the two end faces stand for.
            HStack {
                Text(verbatim: steps.first?.word ?? "")
                Spacer()
                Text(verbatim: steps.last?.word ?? "")
            }
            .font(StrandFont.footnote)
            .foregroundStyle(StrandPalette.textTertiary)
            .accessibilityHidden(true)
        }
        .animation(NoopMotion.gated(NoopMotion.value, reduced: reduceMotion), value: row.scale)
    }

    private func button(_ step: JournalBook.Step) -> some View {
        let on = row.scale == step.value
        let dim = row.scale != nil && !on
        // Colour only on the chosen step: before a choice the five steps are one quiet set, after it the
        // choice is the one thing in colour.
        let color = on ? JournalTint.step(row.id, step.value) : StrandPalette.textSecondary
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button { pick(on ? nil : step.value) } label: {
            JournalScaleGlyph(scale: row.id, step: step.value, color: color)
                .opacity(dim ? 0.5 : 1)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(shape.fill(on ? color.opacity(0.24) : style.fill))
                .overlay { if on { shape.strokeBorder(color.opacity(0.7), lineWidth: 1) } }
        }
        .buttonStyle(.plain)
        .disabled(!canEdit)
        .accessibilityLabel(Text(verbatim: "\(entry?.name ?? row.id): \(step.word)"))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// One entry as a row of its own: a soft round symbol in the section's colour, the name with a short line for
/// amount, time or where a prefill came from, and a switch for no and yes, so what a tap does is always
/// visible. An entry that takes an amount, a time or minutes opens its details from the name.
struct JournalEntryRow: View, Equatable {
    /// Rows compare by what they show, so a render of the page skips every row whose answer did not change. The
    /// closures are left out on purpose: they act on this same row, so an equal row means an equal action.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.row == rhs.row && lhs.entry == rhs.entry && lhs.intakes == rhs.intakes && lhs.tint == rhs.tint
            && lhs.canEdit == rhs.canEdit && lhs.note == rhs.note && lhs.asksOnly == rhs.asksOnly
    }

    let row: JournalBook.Row
    let entry: JournalBook.Entry?
    /// The day's intakes of this entry, one chip each under a yes.
    let intakes: [JournalBook.Intake]
    let tint: Color
    let canEdit: Bool
    /// Said under the name instead of the amount or time, until the row is answered.
    var note: String?
    /// A question alone, as the windows ask it: yes or no, without a way into its amount and time.
    var asksOnly = false
    /// Confirms a suggestion as it stands.
    let confirm: () -> Void
    let answer: (Bool) -> Void
    let clear: () -> Void
    /// Opens the entry's sheet on the entry, on one intake or on a new one.
    var open: (JournalEditTarget.Focus) -> Void = { _ in }
    @Environment(\.journalStyle) private var style
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isYes: Bool { row.state == "answered" && row.answer == true }
    private var isNo: Bool { row.state == "answered" && row.answer == false }
    private var isSuggested: Bool { row.state == "suggested" }
    private var hasDetails: Bool { !asksOnly && !(entry?.captures.isEmpty ?? true) }
    /// Amount, time or minutes to say about each yes.
    private var takesDetails: Bool {
        let c = entry?.captures ?? []
        return c.contains("amount") || c.contains("time") || c.contains("duration")
    }
    /// A yes with something to say about when and how much: the row unfolds into one chip per intake.
    private var showsIntakes: Bool { !asksOnly && isYes && takesDetails && canEdit && !intakes.isEmpty }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: style.cardRadius - 4, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            mainLine
            if showsIntakes { intakeChips.transition(.opacity) }
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .frame(minHeight: 52)
        .background {
            ZStack {
                shape.fill(style.card)
                shape.fill(LinearGradient(colors: [tint.opacity(isYes ? 0.24 : 0.08), .clear],
                                          startPoint: .leading, endPoint: .trailing))
            }
        }
        .animation(NoopMotion.gated(NoopMotion.value, reduced: reduceMotion), value: row)
        .animation(NoopMotion.gated(NoopMotion.card, reduced: reduceMotion), value: intakes)
        .contextMenu {
            if canEdit {
                Button { answer(true) } label: { Label("Yes", systemImage: "checkmark") }
                Button { answer(false) } label: { Label("No", systemImage: "xmark") }
                if row.state != "open" { Button(role: .destructive, action: clear) { Label("Clear", systemImage: "arrow.uturn.backward") } }
            }
            if !asksOnly {
                Button { open(.entry) } label: { Label("Details", systemImage: "ellipsis.circle") }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: [entry?.name ?? row.id, stateWord, detail].compactMap { $0 }.joined(separator: ", ")))
    }

    /// One chip per intake (time, amount, minutes), tapping one changes it; a plain yes asks for its details;
    /// the plus adds another intake.
    private var intakeChips: some View {
        JournalFlowLayout(spacing: 6) {
            ForEach(intakes) { intake in
                let figures = JournalEntryEditor.figures(intake, entry: entry)
                let time = intake.minuteOfDay.map(JournalFormat.time)
                let plain = figures == nil && time == nil
                Button { if intake.editable { open(.intake(intake.id)) } } label: {
                    // The time leads each chip on its own; a clock beside it only pushed the plus onto a second line.
                    HStack(spacing: 4) {
                        if plain {
                            Image(systemName: "plus").font(.system(size: 11, weight: .bold))
                        }
                        Text(verbatim: plain ? Self.askFor(entry) : [time, figures].compactMap { $0 }.joined(separator: " · "))
                            .font(StrandFont.footnote.weight(.semibold).monospacedDigit())
                    }
                    .foregroundStyle(plain ? StrandPalette.textSecondary : tint)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 28)
                    .background {
                        let capsule = Capsule()
                        if plain {
                            capsule.strokeBorder(StrandPalette.textTertiary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        } else {
                            capsule.fill(tint.opacity(0.16))
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            if intakes.contains(where: { $0.amount != nil || $0.minuteOfDay != nil || $0.durationMinutes != nil }) {
                Button { open(.new) } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(tint)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(tint.opacity(0.16)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Add another"))
            }
        }
        .padding(.leading, 44)
        .padding(.bottom, 4)
    }

    /// What a plain yes is still missing, in the entry's own terms.
    static func askFor(_ entry: JournalBook.Entry?) -> String {
        let c = entry?.captures ?? []
        if c.contains("amount") { return String(localized: "Amount and time") }
        if c.contains("duration") { return String(localized: "When and how long") }
        return String(localized: "What time")
    }

    private var mainLine: some View {
        HStack(spacing: 12) {
            Button { open(.entry) } label: {
                HStack(spacing: 12) {
                    icon
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(verbatim: entry?.name ?? row.id)
                                .font(StrandFont.body.weight(.semibold))
                                .foregroundStyle(isNo ? StrandPalette.textSecondary : StrandPalette.textPrimary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            if hasDetails && canEdit {
                                Image(systemName: "chevron.right")
                                    .font(.system(.caption2, weight: .bold))
                                    .foregroundStyle(StrandPalette.textTertiary)
                            }
                        }
                        if let detail {
                            Text(verbatim: detail)
                                .font(StrandFont.footnote)
                                .foregroundStyle(row.askStillTrue ? StrandPalette.accent : (isYes ? tint : StrandPalette.textSecondary))
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Not `disabled`: that would grey the name of every entry without details.
            .allowsHitTesting(hasDetails && canEdit)
            JournalAnswerSwitch(state: switchState, suggested: isSuggested, tint: tint) { choice in
                switch choice {
                case .no: isNo ? clear() : (isSuggested && row.answer == false ? confirm() : answer(false))
                case .open: if row.state == "answered" { clear() }
                case .yes: isYes ? clear() : (isSuggested && row.answer == true ? confirm() : answer(true))
                }
            }
            .disabled(!canEdit)
        }
    }

    private var switchState: JournalAnswerSwitch.Choice {
        if row.state == "answered" || isSuggested {
            if row.answer == true { return .yes }
            if row.answer == false { return .no }
        }
        return .open
    }

    /// The entry's symbol in a soft circle of its section's colour.
    private var icon: some View {
        Image(systemName: entry?.symbol ?? "circle")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(isNo ? StrandPalette.textTertiary : tint)
            .frame(width: 32, height: 32)
            .background(Circle().fill((isNo ? StrandPalette.textTertiary : tint).opacity(0.18)))
            .accessibilityHidden(true)
    }

    private var stateWord: String? {
        if isYes { return String(localized: "Yes") }
        if isNo { return String(localized: "No") }
        if isSuggested { return String(localized: "Suggested") }
        return nil
    }

    /// Amount, time and where a prefill came from, in one short line.
    private var detail: String? {
        if row.askStillTrue { return String(localized: "Still true?") }
        if let note, row.state != "answered" { return note }
        if isNo { return nil }
        var parts: [String] = []
        // The chips under a yes carry its amounts and times; the line does not say them a second time.
        if showsIntakes { return nil }
        if let amount = row.amount, row.answer != false {
            parts.append(JournalFormat.amount(amount, entry: entry, fallbackUnit: row.unit))
        }
        if row.count > 1 { parts.append(String(localized: "\(row.count) times")) }
        if let minute = row.minuteOfDay, row.answer != false { parts.append(JournalFormat.time(minute)) }
        if let minutes = row.durationMinutes, row.answer != false { parts.append(JournalFormat.minutes(minutes)) }
        if isSuggested {
            switch row.basis {
            case "yesterday": parts.append(String(localized: "like yesterday"))
            case "usual": parts.append(String(localized: "Default"))
            case "measured": parts.append(String(localized: "from your data"))
            case "derived": parts.append(String(localized: "from the times"))
            default: break
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
