import SwiftUI
import StrandAnalytics
import StrandDesign
import StrandCore
import WhoopStore

/// The journal for one day (journal plan 2026-12-07, section 2): a large calm header with the day and a ring of
/// what is answered, the day check as five large faces per feeling, then every entry as a tile to tap, grouped by
/// category, "Mostly the same" folded at the bottom, and one large button for the two taps a normal day needs.
/// Shared by the iPhone and the Mac; every rule is the core's.
///
/// Analysis migration required: no.
struct JournalDayCard: View {
    @ObservedObject var model: JournalBookModel
    /// 0 is today, 1 yesterday, up to `JournalBookModel.daysBack`.
    @Binding var dayOffset: Int
    /// The host's live "today", so a page left open over midnight re-reads.
    var dayAnchor: String = JournalBookModel.today
<<<<<<< HEAD
=======
    /// A title in place of the day's name, for a host that asks a question ("How was yesterday?").
    var title: String?
    /// One short line under the title, in place of the date.
    var subtitle: String?
    /// Entries the host asks itself, right beside this card: they count in the ring but are not asked again here.
    var askedElsewhere: Set<String> = []
>>>>>>> v13.2.0-dx

    @State private var editing: JournalEditTarget?
    @State private var showCatalog = false
    @State private var catalogMode = JournalCatalogSheet.Mode.all
    @State private var showTidyUp = false
    @State private var editingStack: JournalStack?
    @State private var showMostlySame = false
    /// Another day takes long enough to load that the old one steps back.
    @State private var dimmed = false
    /// The day that offered both big buttons: their place is kept until it is done.
    @State private var twoStepDay: String?
    @Environment(\.journalStyle) private var style
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let day = JournalBookModel.day(offset: dayOffset)
        // The old day stays in view, without taking taps, until the chosen one is read.
        let switching = model.page.map { $0.day != day } ?? false
        VStack(alignment: .leading, spacing: 12) {
            JournalCard {
                header(day)
                dayChoice
            }
            LoadingFade(loaded: model.page != nil) {
                skeleton
            } content: {
                if let page = model.page {
                    VStack(alignment: .leading, spacing: 12) { content(page) }
                        .opacity(dimmed ? 0.45 : 1)
                        .allowsHitTesting(!switching)
                        .animation(NoopMotion.gated(NoopMotion.value, reduced: reduceMotion), value: dimmed)
                }
<<<<<<< HEAD
=======
                JournalCard { dayCheck(page) }
                if !model.stacks.isEmpty { JournalCard { stackRow } }
                ForEach(page.groups, id: \.category) { group in
                    let rows = group.rows.filter { !askedElsewhere.contains($0.id) }
                    if !rows.isEmpty { groupSection(group, rows: rows, page: page) }
                }
                if !page.mostlySame.isEmpty { mostlySame(page) }
                // Below the questions: the morning's task comes first, and the hint sits beside the actions that
                // act on it (what to ask about).
                hintCard
                actions(page)
                footer
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
>>>>>>> v13.2.0-dx
            }
        }
        .task(id: switching) {
            if switching { try? await Task.sleep(nanoseconds: 120_000_000) }
            if !Task.isCancelled { dimmed = switching }
        }
        .modifier(JournalPageLoader(model: model, day: day, dayAnchor: dayAnchor))
        .sheet(item: $editing) { target in
            JournalEntryEditor(model: model, row: target.row, focus: target.focus)
        }
        .sheet(isPresented: $showCatalog) { JournalCatalogSheet(model: model, mode: catalogMode) }
        .sheet(isPresented: $showTidyUp) { JournalTidyUpSheet(model: model) }
        .sheet(item: $editingStack) { stack in JournalStackEditor(model: model, stack: stack) }
    }

    @ViewBuilder private func content(_ page: JournalBook.DayPage) -> some View {
        JournalCard { dayCheck(page) }
        if !model.stacks.isEmpty { JournalCard { stackRow } }
        ForEach(page.groups, id: \.category) { group in groupSection(group, page: page) }
        if !page.mostlySame.isEmpty { mostlySame(page) }
        actions(page)
        footer
        // Last: it arrives after the page and changes with the answers, and must not move a button about to be tapped.
        hintCard
    }

    /// The page's usual shape while the first day is read: the day check and a few rows.
    private var skeleton: some View {
        VStack(alignment: .leading, spacing: 12) {
            JournalCard {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(0..<3, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 8) {
                            Capsule().fill(style.fill).frame(width: 96, height: 20)
                            HStack(spacing: 6) {
                                ForEach(0..<5, id: \.self) { _ in
                                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(style.fill).frame(height: 44)
                                }
                            }
                        }
                    }
                }
            }
            VStack(spacing: 8) {
                ForEach(0..<6, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: style.cardRadius - 4, style: .continuous).fill(style.card)
                        .frame(height: 52)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Reading your journal"))
    }

    // MARK: - Header

    private func header(_ day: String) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: Self.dayTitle(dayOffset))
                    .font(.system(.title, design: .rounded).weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: Self.headerLine(day))
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            JournalProgressRing(answered: model.page?.answered ?? 0, asked: model.page?.asked ?? 0)
        }
    }

    static func dayTitle(_ offset: Int, anchor: String = JournalBookModel.today) -> String {
        switch offset {
        case 0: return String(localized: "Today")
        case 1: return String(localized: "Yesterday")
        default: return pageDate(offset, anchor: anchor).formatted(.dateTime.weekday(.wide))
        }
    }

    /// The date of the page `offset` days back, counted from the journal's own day. Counting from the clock
    /// named the older pages one weekday too late between midnight and 04:00.
    static func pageDate(_ offset: Int, anchor: String) -> Date {
        StoreReader.localDay(fromKey: WeeklyDigestEngine.addDays(anchor, -offset)) ?? Date()
    }

    /// The page's date. After midnight it also says that the page still belongs to the evening.
    static func headerLine(_ day: String, today: String = JournalBookModel.today, now: Date = Date()) -> String {
        guard day == today, day != Repository.localDayKey(now) else { return dateLine(day) }
        return dateLine(day) + "\n" + String(localized: "Still counts for this day until you sleep.")
    }

    static func dateLine(_ day: String) -> String {
        guard let date = StoreReader.localDay(fromKey: day) else { return day }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    static func dayLabel(_ offset: Int, anchor: String = JournalBookModel.today) -> String {
        switch offset {
        case 0: return String(localized: "Today")
        case 1: return String(localized: "Yesterday")
        default: return pageDate(offset, anchor: anchor).formatted(.dateTime.weekday(.abbreviated).day())
        }
    }

    /// The days that can still be filled in, newest first, as quiet pills.
    private var dayChoice: some View {
        HStack(spacing: 8) {
            ForEach(Array(0...JournalBookModel.daysBack), id: \.self) { offset in
                let on = offset == dayOffset
                Button {
                    withAnimation(NoopMotion.gated(NoopMotion.value, reduced: reduceMotion)) { dayOffset = offset }
                } label: {
                    Text(verbatim: Self.dayLabel(offset))
                        .font(StrandFont.footnote.weight(on ? .semibold : .regular))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(Capsule().fill(on ? StrandPalette.textPrimary : style.fill))
                        .foregroundStyle(on ? StrandPalette.surfaceBase : StrandPalette.textSecondary)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        // The pills keep their height in the card; only what takes the finger is taller.
        .padding(.vertical, -6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Journal day"))
    }

    // MARK: - Hints

    /// One hint and the buttons that act on it, so a hint is never only a remark.
    private struct HintItem {
        struct Action { let title: String; let run: () -> Void }
        let text: String
        var actions: [Action] = []
    }

    private var hintCard: some View {
        let items = model.hints.compactMap(hintItem)
        return VStack(spacing: 0) {
            if !items.isEmpty { hintList(items).transition(.opacity) }
        }
        .animation(NoopMotion.gated(NoopMotion.card, reduced: reduceMotion), value: model.hints)
    }

    private func hintList(_ items: [HintItem]) -> some View {
        JournalCard(wash: StrandPalette.metricAmber) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "lightbulb.fill")
                    .font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(StrandPalette.metricAmber)
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(verbatim: item.text)
                                .font(StrandFont.footnote)
                                .foregroundStyle(StrandPalette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            if !item.actions.isEmpty {
                                JournalFlowLayout(spacing: 8) {
                                    ForEach(Array(item.actions.enumerated()), id: \.offset) { index, action in
                                        hintButton(action.title, primary: index == 0, run: action.run)
                                    }
                                }
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func hintButton(_ title: String, primary: Bool, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(verbatim: title)
                .font(StrandFont.subhead.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(Capsule().fill(primary ? StrandPalette.metricAmber.opacity(0.24) : style.fill))
                .foregroundStyle(StrandPalette.textPrimary)
        }
        .buttonStyle(.plain)
    }

    private func openCatalog(_ mode: JournalCatalogSheet.Mode) {
        catalogMode = mode
        showCatalog = true
    }

    private func seen(_ hint: JournalInsights.Hint) {
        model.dismiss(hint)
        model.catalogueSeen()
    }

    private func hintItem(_ hint: JournalInsights.Hint) -> HintItem? {
        let name: (String) -> String = { model.entries[$0]?.name ?? JournalAnswers.label(forStored: $0, languageTag: JournalLanguage.tag) }
        switch hint {
        case .welcomeBack: return HintItem(text: String(localized: "Good to have you back."))
        case .unsorted(let n):
            return HintItem(text: String(localized: "\(n) imported questions fit no entry yet. Sort them once and every answer follows."),
                            actions: [.init(title: String(localized: "Tidy up")) { showTidyUp = true }])
        case .newInCatalogue(let n):
            return HintItem(text: String(localized: "The catalogue has \(n) new entries, each with a source behind it."),
                            actions: [.init(title: String(localized: "Show them")) {
                                openCatalog(.newInCatalogue)
                                seen(hint)
                            }, .init(title: String(localized: "Not now")) { seen(hint) }])
        case .manyQuestions(let n):
            return HintItem(text: String(localized: "\(n) questions a day is a lot. Turn off what you do not need to know about."),
                            actions: [.init(title: String(localized: "Show what tells least")) { openCatalog(.leastDifference) }])
        case .weekdayPattern(let id):
            return HintItem(text: String(localized: "\(name(id)) falls mostly on the same weekdays, so the weekday may be what shows."))
        case .mostlyCarried(let id):
            return HintItem(text: String(localized: "\(name(id)) is mostly confirmed from the day before. Check it still holds."))
        case .unchanged(let id):
            return HintItem(text: String(localized: "\(name(id)) has not changed for 30 days, so no difference can show yet."),
                            actions: [.init(title: String(localized: "Move to Mostly the same")) {
                                model.dismiss(hint)
                                model.setSection(id, mostlySame: true)
                            }])
        case .unchangedSeveral(let n):
            return HintItem(text: String(localized: "\(n) entries have not changed for 30 days, so no difference can show for them yet."),
                            actions: [.init(title: String(localized: "Show them")) { openCatalog(.leastDifference) }])
        }
    }

    // MARK: - Day check

    private func dayCheck(_ page: JournalBook.DayPage) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(page.dayCheck) { row in scaleRow(row, canEdit: page.canEdit) }
        }
    }

    private func scaleRow(_ row: JournalBook.Row, canEdit: Bool) -> some View {
        JournalScaleRow(row: row, entry: model.entries[row.id], canEdit: canEdit) { model.rate(row.id, step: $0) }
            .equatable()
    }

    // MARK: - Sets

    @ViewBuilder private var stackRow: some View {
        VStack(alignment: .leading, spacing: 12) {
            JournalOverline(text: String(localized: "Your sets"), symbol: "square.stack.3d.up.fill", hue: MenuTopic.journal.role)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.stacks) { stack in
                        let logging = model.applyingStacks.contains(stack.id)
                        Button { model.apply(stack) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: stack.name)
                                    .font(StrandFont.body.weight(.semibold))
                                    .foregroundStyle(StrandPalette.textPrimary)
                                Text("\(stack.items.count) entries")
                                    .font(StrandFont.footnote)
                                    .foregroundStyle(StrandPalette.textSecondary)
                            }
                            // The chip keeps its size: its entries appear below once they are stored.
                            .opacity(logging ? 0.35 : 1)
                            .overlay { if logging { ProgressView().controlSize(.small) } }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .frame(minHeight: 44)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(StrandPalette.accent.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Edit") { editingStack = stack }
                            Button("Delete", role: .destructive) { model.deleteStack(stack.id) }
                        }
                        .accessibilityHint(Text("Logs every entry of this set now"))
                    }
                    Button(action: newStack) {
                        Label("New set", systemImage: "plus")
                            .font(StrandFont.body.weight(.medium))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(style.fill))
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func newStack() {
        editingStack = JournalStack(name: "", items: [], sortIndex: model.stacks.count,
                                    updatedTs: Int(Date().timeIntervalSince1970))
    }

    // MARK: - Groups

    private func groupSection(_ group: JournalBook.Group, rows: [JournalBook.Row], page: JournalBook.DayPage) -> some View {
        let tint = JournalTint.category(group.category)
        return VStack(alignment: .leading, spacing: 8) {
            JournalOverline(text: group.name, symbol: JournalTint.symbol(group.category),
                            hue: JournalTint.menuRole(group.category))
                .padding(.horizontal, 4)
                .padding(.top, 8)
            tiles(rows, tint: tint, page: page)
        }
    }

    private func tiles(_ rows: [JournalBook.Row], tint: Color, page: JournalBook.DayPage) -> some View {
        VStack(spacing: 8) {
            ForEach(rows) { row in
                if model.entries[row.id]?.isFeeling == true {
                    // A felt scale (sleep quality, soreness, tiredness) answers with its five steps in its category.
                    scaleRow(row, canEdit: page.canEdit)
                        .padding(12)
                        .background {
                            // The same ground as the entry rows beside it: the card with its category's faint wash.
                            let shape = RoundedRectangle(cornerRadius: style.tileRadius, style: .continuous)
                            ZStack {
                                shape.fill(style.card)
                                shape.fill(LinearGradient(colors: [tint.opacity(0.08), .clear],
                                                          startPoint: .leading, endPoint: .trailing))
                            }
                        }
                } else {
                JournalEntryRow(row: row, entry: model.entries[row.id], intakes: model.intakes[row.id] ?? [], tint: tint,
                                canEdit: page.canEdit,
                                confirm: { tap(row) },
                                answer: { yes in answer(row, yes: yes) },
                                clear: { model.clear(row.id) },
                                open: { focus in editing = JournalEditTarget(row: row, focus: focus) })
                    .equatable()
                }
            }
        }
    }

    /// Confirms a suggestion as it stands; on any other row steps open, yes, no and back to open (the row's
    /// switch calls it only for a suggestion).
    private func tap(_ row: JournalBook.Row) {
        if row.state == "suggested" {
            model.answer(row.id, yes: row.answer ?? true, amount: row.amount, unit: row.unit,
                         minute: row.minuteOfDay, duration: row.durationMinutes,
                         origin: row.basis == "yesterday" ? .yesterday : row.basis == "usual" ? .new : .data)
            return
        }
        switch (row.state, row.answer) {
        case ("answered", true?): answer(row, yes: false)
        case ("answered", false?): model.clear(row.id)
        default: answer(row, yes: true)
        }
    }

    private func answer(_ row: JournalBook.Row, yes: Bool) {
        model.answer(row.id, yes: yes, amount: yes ? row.amount : nil, unit: yes ? row.unit : nil,
                     minute: yes ? row.minuteOfDay : nil, duration: yes ? row.durationMinutes : nil,
                     origin: row.state == "suggested" ? .edited : .new)
    }

    private func mostlySame(_ page: JournalBook.DayPage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(NoopMotion.gated(NoopMotion.card, reduced: reduceMotion)) { showMostlySame.toggle() }
            } label: {
                HStack(spacing: 8) {
                    JournalOverline(text: String(localized: "Mostly the same"), symbol: "equal.circle.fill")
                    Spacer()
                    Text(verbatim: "\(page.mostlySame.count)")
                        .font(StrandFont.subhead.monospacedDigit())
                        .foregroundStyle(StrandPalette.textTertiary)
                    Image(systemName: "chevron.down")
                        .font(.system(.footnote, weight: .semibold))
                        .foregroundStyle(StrandPalette.textTertiary)
                        .rotationEffect(.degrees(showMostlySame ? 180 : 0))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showMostlySame {
                tiles(page.mostlySame, tint: StrandPalette.textSecondary, page: page)
                    .transition(.opacity)
            }
        }
    }

    // MARK: - Actions

    /// The two taps a normal day needs. A page that offers both keeps both in place until the day is done, so the
    /// second is where the thumb expects it; what was tapped only rests.
    private func actions(_ page: JournalBook.DayPage) -> some View {
        let feelings = Set(page.entries.filter(\.isFeeling).map(\.id))
        let suggested = page.rows.contains { $0.state == "suggested" }
        let open = page.rows.contains { $0.state == "open" && !feelings.contains($0.id) }
        let both = (suggested && open) || twoStepDay == page.day
        let done = page.answered >= page.asked
        return VStack(spacing: 4) {
            ZStack(alignment: .top) {
                if !page.canEdit {
                    Text("Days further back stay as they are.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                } else if suggested || open {
                    VStack(spacing: 12) {
                        if both || suggested {
                            Button { model.confirmAll() } label: {
                                Label("Confirm all", systemImage: "checkmark")
                                    .font(StrandFont.headline)
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .background(Capsule().fill(StrandPalette.accent))
                                    .foregroundStyle(StrandPalette.forgeOnAccent)
                            }
                            .buttonStyle(.plain)
                            .disabled(!suggested)
                            .opacity(suggested ? 1 : 0.4)
                        }
                        if both || open {
                            Button { model.restNo() } label: {
                                Text("Everything else: no")
                                    .font(both ? StrandFont.subhead.weight(.medium) : StrandFont.headline)
                                    .foregroundStyle(StrandPalette.textPrimary)
                                    .frame(maxWidth: .infinity, minHeight: both ? 44 : 48)
                                    .background(Capsule().fill(style.card))
                            }
                            .buttonStyle(.plain)
                            .disabled(!open)
                            .opacity(open ? 1 : 0.4)
                        }
                    }
                    .transition(.opacity)
                } else {
                    // Only felt scales can still be open here: they have no "no" and nothing to confirm.
                    Label(done ? String(localized: "All answered") : String(localized: "Only the feelings are left"),
                          systemImage: done ? "checkmark.seal.fill" : "face.smiling")
                        .font(done ? StrandFont.headline : StrandFont.subhead)
                        .foregroundStyle(done ? StrandPalette.chargeColor : StrandPalette.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, minHeight: both && page.canEdit ? 104 : 48, alignment: .top)
            .animation(NoopMotion.gated(NoopMotion.card, reduced: reduceMotion), value: [suggested, open, done])
            saveLine
        }
        .onAppear { if suggested && open { twoStepDay = page.day } }
        .onChangeCompat(of: suggested && open) { if $0 { twoStepDay = page.day } }
    }

    /// Says that storing takes a moment or did not work. Its place is always kept, so it moves nothing.
    private var saveLine: some View {
        ZStack {
            if model.saveFailed {
                JournalSaveError().transition(.opacity)
            } else if model.savingSlowly {
                Text("Saving…").font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary).transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 20)
        .animation(NoopMotion.gated(StrandMotion.fade, reduced: reduceMotion), value: [model.saveFailed, model.savingSlowly])
    }

    private var footer: some View {
        JournalFlowLayout(spacing: 8) {
            footerButton(model.suggestions.isEmpty ? String(localized: "What to ask")
                         : String(localized: "What to ask · \(model.suggestions.count) ideas"),
                         symbol: model.suggestions.isEmpty ? "slider.horizontal.3" : "sparkles") { openCatalog(.all) }
            if model.stacks.isEmpty {
                footerButton(String(localized: "New set"), symbol: "square.stack.3d.up", action: newStack)
            }
            if !model.unsorted.isEmpty {
                footerButton(String(localized: "Tidy up (\(model.unsorted.count))"), symbol: "wand.and.stars") { showTidyUp = true }
            }
        }
    }

    private func footerButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label { Text(verbatim: title) } icon: { Image(systemName: symbol) }
                .font(StrandFont.subhead.weight(.medium))
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(Capsule().fill(style.card))
                .foregroundStyle(StrandPalette.textPrimary)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Parts

/// Loads the page for its day and makes the week's suggestions. The repository and the coach are watched here
/// rather than by the card: the card used to observe the coach engine, so every coach change (a reply streaming
/// in, a background card) ran the whole journal page again, every row included, although only the load needs it.
///
/// Analysis migration required: no.
private struct JournalPageLoader: ViewModifier {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var coach: AICoachEngine
    let model: JournalBookModel
    let day: String
    let dayAnchor: String

    private struct LoadKey: Equatable { let day: String; let anchor: String; let seq: Int }

    func body(content: Content) -> some View {
        content.task(id: LoadKey(day: day, anchor: dayAnchor, seq: repo.refreshSeq)) {
            await model.load(repo: repo, day: day)
            await refreshSuggestions()
        }
    }

    /// This week's suggestions: from the coach's cheap model when the coach is on, otherwise computed. The model
    /// makes a new set at most once a week and keeps it; the chat and goals are only gathered when a set is due.
    private func refreshSuggestions() async {
        let useCoach = CoachFeaturePrefs.isEnabled && coach.isConfigured
        let coach = coach
        await model.refreshSuggestions(
            ask: useCoach ? { system, user in await coach.cheapComplete(system: system, user: user) } : nil,
            goals: { useCoach ? CoachGoalStore.shared.goals.filter { $0.status == .active }.map(\.title) : [] },
            chatMessages: {
                guard useCoach else { return [] }
                let since = Date().addingTimeInterval(-30 * 86_400)
                return Array(coach.conversations.flatMap(\.messages)
                    .filter { $0.role == .user && $0.date >= since }.suffix(200).map(\.text))
            })
    }
}

/// A section header in sentence case (calm chrome, 2026-12-14: no uppercase tracked labels). A section's symbol
/// takes its category's menu hue (menu colours, 2026-12-18); a label without one stays in the secondary colour.
struct JournalOverline: View {
    let text: String
    var symbol: String?
    var hue: AppleInspiredColorRole? = nil
    @AppStorage(AppleInspiredColorsPrefs.enabledKey) private var colouredIcons = AppleInspiredColorsPrefs.defaultEnabled

    var body: some View {
        HStack(spacing: 8) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(hue.map { MenuHues.color($0, enabled: colouredIcons) } ?? StrandPalette.textSecondary)
            }
            Text(verbatim: text)
                .font(StrandFont.subhead.weight(.semibold))
                .foregroundStyle(StrandPalette.textSecondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// How much of the day is answered, as a glowing ring in the journal's colour.
struct JournalProgressRing: View {
    let answered: Int
    /// 0 while the day is still being read: the empty ring, without a count.
    let asked: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var fraction: Double { asked > 0 ? min(1, Double(answered) / Double(asked)) : 0 }
    private var done: Bool { asked > 0 && answered >= asked }

    var body: some View {
        ZStack {
            Circle().stroke(StrandPalette.surfaceInset, lineWidth: 5)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(AngularGradient(colors: [StrandPalette.metricAmber, StrandPalette.effortColor, StrandPalette.metricAmber],
                                        center: .center),
                        style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: StrandPalette.effortColor.opacity(0.5), radius: 6)
                .animation(NoopMotion.gated(NoopMotion.value, reduced: reduceMotion), value: fraction)
            if done {
                Image(systemName: "checkmark")
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .foregroundStyle(StrandPalette.effortColor)
            } else if asked > 0 {
                VStack(spacing: 0) {
                    Text(verbatim: "\(answered)")
                        .font(.system(.headline, design: .rounded, weight: .semibold).monospacedDigit())
                        .contentTransition(.numericText())
                        .foregroundStyle(StrandPalette.textPrimary)
                    Text(verbatim: "/" + String(asked))
                        .font(StrandFont.caption.monospacedDigit())
                        .foregroundStyle(StrandPalette.textTertiary)
                }
            }
        }
        .frame(width: 52, height: 52)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(answered) of \(asked) answered"))
    }
}

<<<<<<< HEAD
=======
/// One entry as a row of its own: a soft round symbol in the section's colour, the name with a short line for
/// amount, time or where a prefill came from, and a switch for no and yes, so what a tap does is always
/// visible. An entry that takes an amount, a time or minutes opens its details from the name.
struct JournalEntryRow: View, Equatable {
    /// Rows compare by what they show, so a render of the page skips every row whose answer did not change. The
    /// closures are left out on purpose: they act on this same row, so an equal row means an equal action.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.row == rhs.row && lhs.entry == rhs.entry && lhs.intakes == rhs.intakes && lhs.tint == rhs.tint
            && lhs.canEdit == rhs.canEdit
    }

    let row: JournalBook.Row
    let entry: JournalBook.Entry?
    /// The day's intakes of this entry, one chip each under a yes.
    let intakes: [JournalBook.Intake]
    let tint: Color
    let canEdit: Bool
    /// Confirms a suggestion as it stands.
    let confirm: () -> Void
    let answer: (Bool) -> Void
    let clear: () -> Void
    /// Opens the entry's sheet on the entry, on one intake or on a new one.
    let open: (JournalEditTarget.Focus) -> Void
    @Environment(\.journalStyle) private var style

    private var isYes: Bool { row.state == "answered" && row.answer == true }
    private var isNo: Bool { row.state == "answered" && row.answer == false }
    private var isSuggested: Bool { row.state == "suggested" }
    private var hasDetails: Bool { !(entry?.captures.isEmpty ?? true) }
    /// Amount, time or minutes to say about each yes.
    private var takesDetails: Bool {
        let c = entry?.captures ?? []
        return c.contains("amount") || c.contains("time") || c.contains("duration")
    }
    /// A yes with something to say about when and how much: the row unfolds into one chip per intake.
    private var showsIntakes: Bool { isYes && takesDetails && canEdit && !intakes.isEmpty }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: style.cardRadius - 4, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            mainLine
            if showsIntakes { intakeChips.transition(.opacity.combined(with: .move(edge: .top))) }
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
        .animation(.easeInOut(duration: 0.18), value: row.state)
        .animation(.easeInOut(duration: 0.18), value: row.answer)
        .animation(.easeInOut(duration: 0.2), value: intakes)
        .contextMenu {
            if canEdit {
                Button { answer(true) } label: { Label("Yes", systemImage: "checkmark") }
                Button { answer(false) } label: { Label("No", systemImage: "xmark") }
                if row.state != "open" { Button(role: .destructive, action: clear) { Label("Clear", systemImage: "arrow.uturn.backward") } }
            }
            Button { open(.entry) } label: { Label("Details", systemImage: "ellipsis.circle") }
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

    /// The entry's symbol on the menu tile in its section's menu hue (menu colours, 2026-12-18), grey and faded once
    /// answered no. It keeps its 32 pt box, so the names and the intake chips below stay where they were.
    private var icon: some View {
        MenuSymbolTile(symbol: entry?.symbol ?? "circle",
                       role: isNo ? MenuTopic.neutral.role : JournalTint.menuRole(entry?.category ?? ""))
            .opacity(isNo ? 0.5 : 1)
            .frame(width: 32, height: 32)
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

>>>>>>> v13.2.0-dx
/// The journal's colours: one per feeling and one per category, so each section has its own and a row never does.
enum JournalTint {
    /// The colour of one step of a feeling scale, from a hard day (rose) over the middle (indigo) to a good one
    /// (green); tension runs the other way, since high tension is the hard end.
    static func step(_ scale: String, _ value: Int) -> Color {
        let ramp = [StrandPalette.metricRose, StrandPalette.metricAmber, StrandPalette.restColor,
                    StrandPalette.metricCyan, StrandPalette.chargeColor]
        let i = max(0, min(4, value - 1))
        return lowIsGood.contains(scale) ? ramp[4 - i] : ramp[i]
    }

    /// Scales whose low end is the good one: their steps run reversed, so the good end sits on the right.
    static let lowIsGood: Set<String> = ["tension", "muscle_soreness", "tiredness"]

    static func scale(_ id: String) -> Color {
        switch id {
        case "mood": return StrandPalette.metricAmber
        case "tension": return StrandPalette.metricCyan
        case "energy": return StrandPalette.chargeColor
        default: return StrandPalette.accent
        }
    }

    static func category(_ category: String) -> Color {
        switch JournalBehaviourCategory(rawValue: category) {
        case .drinks: return StrandPalette.metricAmber
        case .food: return StrandPalette.effortColor
        case .supplements: return StrandPalette.metricCyan
        case .medication, .cycle: return StrandPalette.metricRose
        case .sleepEvening: return StrandPalette.restColor
        case .movement: return StrandPalette.chargeColor
        case .body: return StrandPalette.cardioColor
        case .mind: return StrandPalette.metricPurple
        case .life: return StrandPalette.stressColor
        case .other, nil: return StrandPalette.accent
        }
    }

    /// A category's hue in menus: its section header and its entries' symbols (menu colours, 2026-12-18). The
    /// owner's topics where one fits (drinks water, food, sleep, movement training, body, mind); the others take
    /// the hues left, so the sections of one page never share a colour.
    static func menuRole(_ category: String) -> AppleInspiredColorRole {
        switch JournalBehaviourCategory(rawValue: category) {
        case .drinks: return MenuTopic.water.role
        case .food: return MenuTopic.food.role
        case .supplements: return .cyan
        case .medication: return .blue
        case .cycle: return .red
        case .sleepEvening: return MenuTopic.sleep.role
        case .movement: return MenuTopic.training.role
        case .body: return MenuTopic.body.role
        case .mind: return MenuTopic.mind.role
        case .life: return MenuTopic.goals.role
        case .other, nil: return MenuTopic.neutral.role
        }
    }

    static func symbol(_ category: String) -> String {
        switch JournalBehaviourCategory(rawValue: category) {
        case .drinks: return "cup.and.saucer.fill"
        case .food: return "fork.knife"
        case .supplements: return "pills.fill"
        case .medication: return "cross.case.fill"
        case .sleepEvening: return "moon.fill"
        case .movement: return "figure.walk"
        case .body: return "heart.fill"
        case .mind: return "brain.head.profile"
        case .life: return "person.2.fill"
        case .cycle: return "drop.fill"
        case .other, nil: return "square.grid.2x2.fill"
        }
    }
}

/// Wraps tiles onto as many lines as they need; a tile wider than the line is offered the line's width.
struct JournalFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
        }
        return CGSize(width: width, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}

/// The journal's figures in the reader's words.
enum JournalFormat {
    static func amount(_ value: Double, unit: String?) -> String {
        // Minutes are whole: a measured strength session read "80,6 min" (Android's `JournalFormat.amount` likewise).
        if unit == "min" { return "\(Int(value.rounded())) min" }
        let number = value == value.rounded() ? String(Int(value)) : value.formatted(.number.precision(.fractionLength(0...1)))
        guard let unit, !unit.isEmpty else { return number }
        return "\(number) \(unit)"
    }

    /// An amount with its unit in the number the amount takes ("1 drink", "2 drinks").
    static func amount(_ value: Double, entry: JournalBook.Entry?, fallbackUnit: String? = nil) -> String {
        if let raw = entry?.unit, let unit = JournalUnit(rawValue: raw) {
            return amount(value, unit: JournalBehaviourNames.unitName(unit, count: value, languageTag: JournalLanguage.tag))
        }
        return amount(value, unit: entry?.unitName ?? fallbackUnit)
    }

    static func time(_ minuteOfDay: Int) -> String {
        let m = ((minuteOfDay % 1440) + 1440) % 1440
        let date = Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    static func minutes(_ value: Double) -> String {
        String(localized: "\(Int(value.rounded())) min")
    }
}
