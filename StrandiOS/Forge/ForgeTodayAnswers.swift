#if os(iOS)
import SwiftUI
import StrandCore
import StrandDesign
import WhoopStore

// "To answer" on Today: every question that waits for a tap, in one card (13.5.0, Today design A). The page hands in
// its own questions; the found naps and today's coffee are read here, and the detected activities stand under the card.
//
// Analysis migration required: no. A nap goes through the hand-entered path and coffee through the journal's own model.

/// One question with its answers.
struct ForgeTodayQuestion: Identifiable {
    let id: String
    var symbol: String
    var tint: Color
    var title: String
    var detail: String?
    /// Up to three, side by side.
    var answers: [Answer]
    /// What a tap on the question itself opens.
    var open: (() -> Void)?

    struct Answer {
        var title: String
        var prominent: Bool
        var run: () -> Void
    }
}

/// Draws nothing while there is nothing to answer and no note to read; the page gives the margins.
struct ForgeTodayAnswers: View {
    let questions: [ForgeTodayQuestion]
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var naps = NapReviewModel.shared
    @ObservedObject private var activities = ActivitySuggestionCenter.shared
    @ObservedObject private var moments = JournalMomentStore.shared
    @ObservedObject private var caffeine = CaffeineLogStore.shared
    /// The page of the day coffee is still open for, nil when it is not asked.
    @State private var coffee: JournalBookModel?
    @State private var answeringCoffee = false
    @State private var window: JournalMomentWindow?
    /// Moves when the hour that changes the coffee question has passed.
    @State private var hours = 0

    init(questions: [ForgeTodayQuestion]) { self.questions = questions }

    private struct Key: Equatable {
        let data: Repository.DataReloadKey
        let memory: JournalMoment.Memory
        let intakes: Int
        let phase: ScenePhase
        let hours: Int
        let sheet: Bool
    }

    var body: some View {
        let rows = questions + napQuestions + coffeeQuestions
        let count = rows.count + activities.toAsk.count
        Group {
            if count > 0 || naps.note != nil { section(rows, count: count) }
        }
        .taskEvenWhileEmpty(id: Key(data: repo.reloadKeyWithCaches(.journal, .food), memory: moments.memory,
                                    intakes: caffeine.allIntakes.count, phase: phase, hours: hours,
                                    sheet: window != nil)) { await load() }
    }

    private func load() async {
        if phase == .background { naps.note = nil }
        naps.attach(repo)
        await naps.reload()
        activities.attach(repo)
        await activities.reload()
        // Not while the coffee window is up: it hangs on this section, which must not empty under it.
        guard window == nil else { return }
        let open = await moments.openCoffee(repo: repo)
        guard !Task.isCancelled else { return }
        coffee = open
        // The row comes at noon, and in the evening after a "Not yet".
        let next = [12, 21].compactMap {
            Calendar.current.nextDate(after: Date(), matching: DateComponents(hour: $0), matchingPolicy: .nextTime)
        }.min()
        guard let next else { return }
        do { try await Task.sleep(nanoseconds: UInt64(next.timeIntervalSinceNow * 1_000_000_000)) } catch { return }
        hours += 1
    }

    private var napQuestions: [ForgeTodayQuestion] {
        naps.naps.map { nap in
            ForgeTodayQuestion(
                id: "nap:" + nap.id, symbol: "moon", tint: ForgeColor.secondary,
                title: String(localized: "Did you nap?"), detail: Self.span(nap),
                answers: [
                    .init(title: String(localized: "No"), prominent: false) { naps.decline(nap) },
                    .init(title: String(localized: "Yes"), prominent: false) {
                        Task { await naps.keep(nap, model: model) }
                    },
                ])
        }
    }

    private static func span(_ nap: PendingNap) -> String {
        let start = Date(timeIntervalSince1970: TimeInterval(nap.start))
        let end = NextStrapAlarm.Style.app.format(Date(timeIntervalSince1970: TimeInterval(nap.end)))
        let from = NextStrapAlarm.Style.app.format(start)
        if Calendar.current.isDateInToday(start) { return String(localized: "\(from) to \(end)") }
        if Calendar.current.isDateInYesterday(start) { return String(localized: "Yesterday, \(from) to \(end)") }
        // Older than yesterday only just after midnight: the weekday stands with the time.
        return String(localized: "\(NextStrapAlarm.Style.app.format(start, skeleton: "EEE")) to \(end)")
    }

    private var coffeeQuestions: [ForgeTodayQuestion] {
        guard let coffee else { return [] }
        return [ForgeTodayQuestion(
            id: "coffee", symbol: "cup.and.saucer", tint: ForgeColor.secondary,
            title: String(localized: "Coffee today?"), detail: nil,
            answers: [
                .init(title: String(localized: "No"), prominent: false) {
                    guard !answeringCoffee else { return }
                    answeringCoffee = true
                    Task {
                        if await moments.answerNoCoffee(coffee) { self.coffee = nil }
                        answeringCoffee = false
                    }
                },
                .init(title: String(localized: "Yes"), prominent: false) {
                    guard !answeringCoffee else { return }
                    answeringCoffee = true
                    Task {
                        window = await moments.coffeeWindow(day: coffee.day, repo: repo)
                        answeringCoffee = false
                    }
                },
            ])]
    }

    private func section(_ rows: [ForgeTodayQuestion], count: Int) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            HStack(spacing: 8) {
                Text("To answer").font(ForgeFont.section).foregroundStyle(ForgeColor.text)
                    .accessibilityAddTraits(.isHeader)
                if count > 0 {
                    Text(verbatim: "\(count)")
                        .font(.system(.footnote, weight: .bold)).monospacedDigit()
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 22, minHeight: 22)
                        .background(Capsule().fill(StrandPalette.metricAmber))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            .padding(.top, 12)
            if !rows.isEmpty || naps.note != nil {
                VStack(spacing: 0) {
                    ForEach(rows) { question in
                        if question.id != rows.first?.id { ForgeTodayDivider() }
                        ForgeTodayQuestionRow(question: question)
                    }
                    if let note = naps.note {
                        Text(verbatim: note)
                            .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16).padding(.vertical, 12)
                    }
                }
                .forgeCard(radius: ForgeRadius.card, padding: 0)
            }
            if !activities.toAsk.isEmpty { ActivitySuggestionPrompt(compact: true) }
        }
        // empty-card: opened from the coffee row, which stays until this has closed
        .sheet(item: $window) { window in
            JournalMomentSheet(window: window) { _ in }
                .environment(\.journalStyle, ForgeJournalView.style(opacity: 1))
                .environmentObject(repo)
                .presentationBackground(ForgeColor.canvas)
        }
    }
}

/// The line between two rows of a Today card, starting under the text.
struct ForgeTodayDivider: View {
    var body: some View { Divider().overlay(ForgeColor.separator).padding(.leading, 52) }
}

/// Symbol, title and detail of a Today row.
struct ForgeTodayRowLead: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(.body)).foregroundStyle(tint)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(ForgeFont.body).foregroundStyle(ForgeColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(verbatim: detail).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The capsule of an answer or a start, 44 points high.
struct ForgeTodayButtonLabel: View {
    let title: String
    let prominent: Bool

    var body: some View {
        Text(verbatim: title)
            .font(.system(.subheadline, weight: .semibold))
            .foregroundStyle(prominent ? StrandPalette.forgeOnAccent : ForgeColor.text)
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .background(Capsule().fill(prominent ? ForgeColor.accent : ForgeColor.fill))
            .contentShape(Capsule())
    }
}

/// The answers beside the question, or under it where they do not fit.
private struct ForgeTodayQuestionRow: View {
    let question: ForgeTodayQuestion

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                lead
                Spacer(minLength: 4)
                HStack(spacing: 8) { buttons }.fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                lead
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { buttons }
                    VStack(alignment: .leading, spacing: 8) { buttons }
                }
                .padding(.leading, 36)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    @ViewBuilder private var lead: some View {
        let lead = ForgeTodayRowLead(symbol: question.symbol, tint: question.tint,
                                     title: question.title, detail: question.detail)
        if let open = question.open {
            Button(action: open) { lead.frame(minHeight: 44).contentShape(Rectangle()) }
                .buttonStyle(.plain)
        } else {
            lead
        }
    }

    private var buttons: some View {
        ForEach(Array(question.answers.enumerated()), id: \.offset) { _, answer in
            Button(action: answer.run) { ForgeTodayButtonLabel(title: answer.title, prominent: answer.prominent) }
                .buttonStyle(.plain)
        }
    }
}
#endif
