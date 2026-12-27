import SwiftUI
import StrandCore
import StrandDesign

/// A letter from the coach (2026-12-12, "Briefe"): the weekly review and the coach's longer messages, opened from an
/// envelope as a full page with the coach's picture, the words and, for a week, its figures beside the week before.
/// The words are the coach's own when it wrote them (`AppMessage.letter`), the app's otherwise. Twin of the Android
/// `CoachLetterPage`.
struct CoachLetterView: View {
    let message: AppMessage
    /// "Talk about it", nil while the coach is off or not connected: then nobody would answer.
    var onTalk: (() -> Void)? = nil
    var onClose: () -> Void = {}

    @ObservedObject private var identity = CoachIdentityStore.shared
    @ObservedObject private var updates = UpdateStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var opened = false
<<<<<<< HEAD
    @State private var answering = false
    @State private var answerFailed = false
=======
    /// "Doesn't fit", as the conversation ledger holds it for this letter (forge rounds 2026-12-17, item 3).
    @State private var misfit = false
>>>>>>> v13.2.0-dx

    /// The letter as the inbox holds it now: the coach's words written after the page opened replace the app's.
    private var live: AppMessage { updates.messageInbox.messages.first { $0.id == message.id } ?? message }
    private var content: CoachLetter { CoachLetter(message: live, coachName: identity.identity.name) }

    var body: some View {
        ZStack {
            StrandPalette.surfaceBase.ignoresSafeArea()
            if opened {
                ScrollView {
                    VStack(spacing: 16) {
                        #if os(iOS)
                        // The year letter heads itself with a photograph, decorative only; it lives in the iOS
                        // catalogue, so the Mac shows the letter alone.
                        if message.kind == .yearLetter {
                            GoalHeroImage(name: "yearLetterHero")
                                .frame(height: 200)
                                .clipShape(RoundedRectangle(cornerRadius: ForgeRadius.card, style: .continuous))
                                .overlay(alignment: .topTrailing) { photoClose }
                        }
                        #endif
                        if let year = content.year { yearLetter(year) } else { paper }
                    }
                    .padding(.horizontal, NoopMetrics.screenPadding)
                    .padding(.vertical, 24)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                envelope
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
        .task { misfit = await Self.readMisfit(message.id) }
        .onAppear {
            if reduceMotion { opened = true; return }
            withAnimation(StrandMotion.interactive.delay(0.35)) { opened = true }
        }
    }

    /// The closed letter: an envelope sealed with the coach's picture. Tapping opens it at once.
    private var envelope: some View {
        Button {
            withAnimation(StrandMotion.interactive) { opened = true }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: NoopMetrics.groupedRadius, style: .continuous)
                    .fill(StrandPalette.surfaceRaised)
                    .frame(width: 260, height: 170)
                    .shadow(color: .black.opacity(0.12), radius: 16, y: 8)
                EnvelopeFlap()
                    .stroke(StrandPalette.textTertiary.opacity(0.5), lineWidth: 1)
                    .frame(width: 260, height: 170)
                CoachAvatarView(size: 54)
                    .offset(y: 4)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Open the letter from \(identity.identity.name)"))
    }

    /// The evening letter's journal question (2026-12-12): yes or no here becomes the day's journal answer.
    private func questionBlock(_ question: LetterQuestion) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(question.asked)
                .font(StrandFont.headline)
                .foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                answerButton(String(localized: "Yes"), yes: true, chosen: question.answer)
                answerButton(String(localized: "No"), yes: false, chosen: question.answer)
            }
            .disabled(answering)
            if answerFailed { SaveFailedNote() }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: NoopMetrics.cardRadius, style: .continuous)
            .fill(StrandPalette.surfaceBase))
    }

    @ViewBuilder
    private func answerButton(_ title: String, yes: Bool, chosen: Bool?) -> some View {
        let picked = chosen == yes
        Button {
            answer(yes)
        } label: {
            Label(title, systemImage: picked ? "checkmark.circle.fill" : "circle")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(picked ? StrandPalette.accent : StrandPalette.textSecondary)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    /// Written to the journal for the day the letter asked about, and only then shown as chosen on the letter.
    private func answer(_ yes: Bool) {
        guard let q = content.question, !answering else { return }
        answering = true
        answerFailed = false
        Task { @MainActor in
            defer { answering = false }
            guard let repo = JournalReminder.repository, let store = await repo.storeHandle(),
                  (try? await JournalBook.answer(store: store, day: q.day, id: q.id, answer: yes)) != nil else {
                answerFailed = true
                return
            }
            _ = UpdateStore.shared.answerLetterQuestion(message.id, answer: yes)
            repo.journalWritten(day: q.day)
        }
    }

    /// "Doesn't fit": the letter read the night or the week wrong. Recorded in the conversation ledger, read by the
    /// next letters' prompts and listed on the learned page, where it can be taken back. Only while the coach is on:
    /// nothing else reads it.
    private var misfitRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                let next = !misfit
                misfit = next
                Task { await Self.writeMisfit(next, message: message) }
            } label: {
                Label(misfit ? CoachLetterFeedback.markedTitle : CoachLetterFeedback.askTitle,
                      systemImage: misfit ? "checkmark.circle" : "hand.thumbsdown")
                    .font(StrandFont.subhead)
            }
            .buttonStyle(.plain)
            .foregroundStyle(misfit ? StrandPalette.textSecondary : StrandPalette.accent)
            .frame(minHeight: 44)
            .accessibilityHint(misfit ? Text("Takes it back.")
                               : Text("Tells \(identity.identity.name) this letter did not match how it was for you."))
            if misfit {
                Text(CoachLetterFeedback.markedNote)
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private static func readMisfit(_ id: String) async -> Bool {
        guard CoachFeaturePrefs.isEnabled, let repo = JournalReminder.repository,
              let store = await repo.storeHandle() else { return false }
        return await CoachLetterFeedback.doesNotFit(messageId: id, store: store)
    }

    private static func writeMisfit(_ on: Bool, message: AppMessage) async {
        guard let repo = JournalReminder.repository, let store = await repo.storeHandle() else { return }
        await CoachLetterFeedback.setDoesNotFit(on, messageId: message.id, kind: message.kind, store: store)
    }

    #if os(iOS)
    /// The year letter runs over several screens, so it also closes at its top, not only below the last card.
    private var photoClose: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(StrandFont.subhead.weight(.semibold))
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(width: 32, height: 32)
                .background(.regularMaterial, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(6)
        .accessibilityLabel("Close")
    }
    #endif

    private var closingButtons: some View {
        HStack(spacing: 10) {
            if let onTalk {
                Button(action: onTalk) {
                    Label("Talk about it", systemImage: "bubble.left.and.bubble.right")
                }
                .buttonStyle(.noopProminent)
            }
            Button("Close", action: onClose)
                .buttonStyle(.bordered)
        }
        .padding(.top, 4)
    }

    /// The year letter is a page of figures rather than a sheet of paper (`YearLetterPageView`).
    private func yearLetter(_ page: YearLetterPage) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            YearLetterPageView(page: page, from: String(localized: "From \(identity.identity.name)"),
                               date: Date(timeIntervalSince1970: TimeInterval(message.createdAt)))
            if CoachFeaturePrefs.isEnabled { misfitRow }
            closingButtons
        }
    }

    private var paper: some View {
        VStack(alignment: .leading, spacing: 18) {
            // The coach large at the top, as someone writing in person (owner 2026-12-13).
            VStack(spacing: 8) {
                CoachAvatarView(size: 120)
                Text("From \(identity.identity.name)")
                    .font(StrandFont.headline.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(Date(timeIntervalSince1970: TimeInterval(message.createdAt)),
                     format: .dateTime.weekday(.wide).day().month(.wide))
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            .frame(maxWidth: .infinity)
            Text(content.title)
                .font(StrandFont.title2.weight(.bold))
                .foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            // Models write bold words and headings even when asked for plain text, so the letter reads as a reply does.
            CoachSettledMarkdown(text: content.paragraphs.joined(separator: "\n\n")).equatable()
            if !content.figures.isEmpty { figures }
            if let question = content.question { questionBlock(question) }
            Text(content.signature)
                .font(StrandFont.headline.italic())
                .foregroundStyle(StrandPalette.textSecondary)
            if CoachFeaturePrefs.isEnabled { misfitRow }
            closingButtons
        }
        .padding(22)
        .background(
            RoundedRectangle(cornerRadius: NoopMetrics.groupedRadius, style: .continuous)
                .fill(StrandPalette.surfaceRaised)
                .shadow(color: .black.opacity(0.08), radius: 12, y: 6)
        )
    }

    /// The week's figures, each beside the week before: a bar for this week and a thin one for the last.
    private var figures: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(content.figures) { figure in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(figure.label)
                            .font(StrandFont.subhead.weight(.semibold))
                            .foregroundStyle(StrandPalette.textPrimary)
                        Spacer(minLength: 8)
                        Text(figure.valueText)
                            .font(StrandFont.subhead).monospacedDigit()
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                    GeometryReader { geo in
                        VStack(alignment: .leading, spacing: 3) {
                            Capsule().fill(StrandPalette.accent)
                                .frame(width: max(6, geo.size.width * figure.share), height: 8)
                            if let before = figure.beforeShare {
                                Capsule().fill(StrandPalette.textTertiary.opacity(0.5))
                                    .frame(width: max(6, geo.size.width * before), height: 4)
                            }
                        }
                    }
                    .frame(height: 15)
                    .accessibilityHidden(true)
                    if let change = figure.changeText {
                        Text(change)
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(StrandPalette.surfaceInset))
    }
}

/// The flap of the envelope: a V from the top corners to the middle.
private struct EnvelopeFlap: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + 6, y: rect.minY + 6))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.midY + 6))
        path.addLine(to: CGPoint(x: rect.maxX - 6, y: rect.minY + 6))
        return path
    }
}
