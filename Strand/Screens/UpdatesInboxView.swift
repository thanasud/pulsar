import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - Updates inbox
//
// The sheet behind the Today header's bell. A calm, newest-first log of what's new — release notes,
// "new data arrived" readings, strap heads-ups, and the Today info-cards the user swiped away (which
// can be restored from here). Tapping an actionable row routes via NavRouter; a dismissed-card row
// offers "Restore to Today". Everything is on-device and non-clinical — informational, never a verdict.
//
// Sheet idiom matches WhatsNewView: a FIXED macOS frame (a macOS sheet hosting a ScrollView collapses
// without one) and iOS presentationDetents via `noopSheetPresentation`.
struct UpdatesInboxView: View {
    @EnvironmentObject var updateStore: UpdateStore
    @EnvironmentObject var router: NavRouter
    /// Activity-detection suggestions of the last two weeks lead the inbox (decision 2026-10-31).
    @ObservedObject private var activity = ActivitySuggestionCenter.shared
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var coach: AICoachEngine
    let onClose: () -> Void
    /// The followed plan's questions (strength planner): a lighter week, new weights, a sore spot.
    @State private var planChecks = PlanChecks()
    /// The letter open as a page (`CoachLetterView`), over the inbox.
    @State private var openLetter: AppMessage?
<<<<<<< HEAD
    /// Waiting items are loaded before the inbox chooses empty or the list, so it does not open empty and then grow.
    @State private var inboxReady = false
=======
    /// The year letter asked for here (`YearLetterDelivery.onDemand`): building, or too few days to write one.
    @State private var yearLetterLoading = false
    @State private var yearLetterMissing = false
>>>>>>> v13.2.0-dx

    private var unread: [UpdateItem] { updateStore.sortedItems.filter { !$0.read } }
    private var read: [UpdateItem] { updateStore.sortedItems.filter { $0.read } }

    var body: some View {
        VStack(spacing: 0) {
            header
                .background(NoopChromeSurface())
            Divider().overlay(StrandPalette.hairline)
            content
            if !updateStore.items.isEmpty || !updateStore.messages.isEmpty {
                Divider().overlay(StrandPalette.hairline)
                footer
            }
        }
        #if os(macOS)
        // A fixed frame is mandatory — a macOS sheet hosting a ScrollView collapses to nothing without
        // one (same reason WhatsNewView pins 560×640).
        .frame(width: 460, height: 640)
        #else
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .noopSheetPresentation(largeFirst: true)
        #endif
        // Today's backdrop, so lowering Card transparency reveals the same photo or day-cycle scene here
        // as on Today, instead of a plain canvas that made the cards look as if the setting did nothing.
<<<<<<< HEAD
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
=======
        .background { UpdatesInboxBackdrop() }
>>>>>>> v13.2.0-dx
        .onAppear { updateStore.pruneExpired() }
        #if os(iOS)
        .fullScreenCover(item: $openLetter) { letterPage($0) }
        #else
        .sheet(item: $openLetter) { letterPage($0).frame(width: 520, height: 680) }
        #endif
    }

    private func letterPage(_ message: AppMessage) -> some View {
        CoachLetterView(message: message, onTalk: !coach.canChat ? nil : {
            let current = updateStore.messageInbox.messages.first { $0.id == message.id } ?? message
            let letter = CoachLetter(message: current, coachName: CoachIdentityStore.shared.identity.name)
            coach.openLetter(title: letter.title, text: letter.paragraphs.joined(separator: "\n\n"))
            openLetter = nil
            router.requestedDestination = .coach
            onClose()
        }, onClose: { openLetter = nil })
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                // One name for this page wherever it is reached (the bell, search, a notification): Inbox.
                Text("Inbox")
                    .font(StrandFont.rounded(26, weight: .bold))
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(subtitle).font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(20)
    }

    private var subtitle: String {
        let n = updateStore.unreadCount
        if updateStore.items.isEmpty, updateStore.messages.isEmpty {
            return String(localized: "What's new in the app and your data")
        }
        return n == 0 ? String(localized: "All caught up") : String(localized: "\(n) unread")
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if !inboxReady {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .task {
                    await activity.reload()
                    planChecks = await PlanChecks.load(repo: repo)
                    inboxReady = true
                }
        } else if updateStore.items.isEmpty, updateStore.messages.isEmpty, activity.inbox.isEmpty, planChecks.isEmpty,
           !YesterdayCheckInboxSection.isShown(repo.trainingGuidance) {
            emptyState
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                    VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                        if waitingShown, showsSectionLabels {
                            InboxSectionLabel(text: "Waiting for you")
                        }
                        YesterdayCheckInboxSection()
                        ActivitySuggestionInboxSection()
                        if !planChecks.isEmpty {
                            PlanChecksView(checks: planChecks) { planChecks = await PlanChecks.load(repo: repo) }
                        }
                    }
                    if !updateStore.messages.isEmpty {
                        messagesSection
                    }
                    if !unread.isEmpty {
                        section("New", items: unread)
                    }
                    if !read.isEmpty {
                        section("Earlier", items: read)
                    }
                }
                .padding(20)
            }
            #if os(iOS)
            // #697/#horizontal-swipe parity, see ScreenScaffold.
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            #endif
        }
    }

    /// Whether the "Waiting for you" group has anything in it.
    private var waitingShown: Bool {
        YesterdayCheckInboxSection.isShown(repo.trainingGuidance) || !activity.inbox.isEmpty || !planChecks.isEmpty
    }

    /// A group is named only when the sheet holds more than one: a sheet of messages alone needs no "Your messages"
    /// over them (unslop 2026-12-18).
    private var showsSectionLabels: Bool {
        let lettersOn = CoachLetterMode.current() != .off
        let letters = lettersOn && updateStore.messages.contains { $0.kind.isLetter }
        let others = lettersOn ? updateStore.messages.contains { !$0.kind.isLetter } : !updateStore.messages.isEmpty
        return [waitingShown, letters, others, !unread.isEmpty, !read.isEmpty].filter { $0 }.count > 1
    }

    /// What the app raised by itself (`AppMessages.swift`): a strap running low, an early sign of illness, a goal.
    /// The coach's letters lead as their own section while letters are on; with letters off a weekly review is an
    /// ordinary message and sits among the others.
    private var messagesSection: some View {
        let lettersOn = CoachLetterMode.current() != .off
        let letters = lettersOn ? updateStore.messages.filter { $0.kind.isLetter } : []
        let others = lettersOn ? updateStore.messages.filter { !$0.kind.isLetter } : updateStore.messages
        return VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            if !letters.isEmpty {
                if showsSectionLabels { InboxSectionLabel(text: "Letters from the coach") }
                ForEach(letters) { message in messageRow(message) }
            }
            if !others.isEmpty {
                if showsSectionLabels {
                    InboxSectionLabel(text: "Your messages")
                        .padding(.top, letters.isEmpty ? 0 : 4)
                }
                let now = Int(Date().timeIntervalSince1970)
                let groups = AppMessageGroup.allCases.map { group in
                    (group, others.filter { $0.group(now: now) == group })
                }.filter { !$0.1.isEmpty }
                ForEach(groups, id: \.0) { group, messages in
                    // A heading only where the page holds more than one group.
                    if groups.count > 1 {
                        Text(group.title).font(StrandFont.footnote.weight(.semibold))
                            .foregroundStyle(StrandPalette.textSecondary)
                            .padding(.top, 4)
                    }
                    ForEach(messages) { message in messageRow(message) }
                }
            }
            yearLetterRow
            MessageTopicSwitches()
        }
    }

    /// "Your year": the year letter on demand, built from what is stored and opened as a letter (wave 2, the long
    /// view). Offered by itself only once a year (`YearReviewRead.annual`); here any day.
    private var yearLetterRow: some View {
        Button {
            guard !yearLetterLoading else { return }
            yearLetterLoading = true
            Task {
                let letter = await YearLetterDelivery.onDemand(repo: repo)
                yearLetterLoading = false
                if let letter { openLetter = letter } else { yearLetterMissing = true }
            }
        } label: {
            Label("Your year in a letter", systemImage: "envelope")
                .font(StrandFont.subhead.weight(.semibold))
                .foregroundStyle(StrandPalette.accent)
        }
        .buttonStyle(.plain)
        .disabled(yearLetterLoading)
        .padding(.top, 4)
        .alert(Text("Not enough days yet"), isPresented: $yearLetterMissing) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("A letter about your year needs at least \(YearReview.soFarMinimumDays) days with data in this year.")
        }
    }

    private func messageRow(_ message: AppMessage) -> some View {
        AppMessageRow(message: message,
                      onTap: { openMessage(message) },
                      onDismiss: {
                          StrandHaptic.selection.play()
                          withAnimation(StrandMotion.interactive) { updateStore.dismissMessage(message.id) }
                      },
                      onAccept: { openMessage(message, accepted: true) },
                      onAnswer: { feedback in
                          StrandHaptic.selection.play()
                          coach.answerCoachMessage(id: message.id, feedback: feedback)
                          withAnimation(StrandMotion.interactive) { updateStore.dismissMessage(message.id) }
                      })
    }

    /// Marks it read and goes where it leads, if anywhere. A coach message opens a chat that starts with it.
    private func openMessage(_ message: AppMessage, accepted: Bool = false) {
        StrandHaptic.selection.play()
        withAnimation(StrandMotion.interactive) { updateStore.markMessageRead(message.id) }
        // The table a tapped notification reads too (`NotificationRoute`). With letters off, a weekly review is an
        // ordinary message.
        let page = NotificationRoute.page(message: message.kind, lettersOn: CoachLetterMode.current() != .off)
        if page == .letter { openLetter = message; return }
        if let target = HelpTips.topic(ofMessage: message)?.target {
            router.open(help: target)
            onClose()
            return
        }
        if message.kind.fromCoach {
            guard coach.openCoachMessage(id: message.id, accepted: accepted) else { return }
            if accepted { updateStore.dismissMessage(message.id) }
        }
        // `.updates` is this list itself: nowhere else to go.
        guard let dest = NavRouter.Destination(deepLinkKey: page.rawValue) else { return }
        router.requestedDestination = dest
        onClose()
    }

    private func section(_ label: LocalizedStringKey, items: [UpdateItem]) -> some View {
        // Items still awaiting a decision (`actionRequired`) lead the section — a pending session
        // suggestion shouldn't bury under a pile of informative hints. Stable sort preserves the existing
        // newest-first order within each half.
        let ordered = items.sorted { $0.actionRequired && !$1.actionRequired }
        return VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            if showsSectionLabels { InboxSectionLabel(text: label) }
            ForEach(ordered) { item in
                UpdateRow(item: item, onTap: { handleTap(item) }, onRestore: { restore(item) },
                          onCloseForChange: onClose)
            }
        }
    }

    /// This layout used to be hand-built here because `ComingSoon` could only draw the compact card.
    /// It was the better of the two, so it became `ComingSoon`'s `.spacious` presentation rather than
    /// staying a second empty-state idiom sitting next to the shared one. Identical rendering; the
    /// glyph, headline and centred body are the same.
    @ViewBuilder private var emptyState: some View {
        #if os(iOS)
        // On iOS a photograph heads the empty inbox, decorative only; the picture lives in the iOS catalogue.
        VStack(spacing: 14) {
            GoalHeroImage(name: "emptyInbox")
                .frame(height: 200)
                .clipShape(RoundedRectangle(cornerRadius: ForgeRadius.card, style: .continuous))
            emptyMessage
        }
        .padding(.horizontal, NoopMetrics.screenPadding)
        #else
        emptyMessage
        #endif
    }

    private var emptyMessage: some View {
        ComingSoon(what: "New release notes and fresh data will land here.",
                   symbol: "bell.slash",
                   title: "You're all caught up.",
                   presentation: .spacious)
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            // It removes every message and note at once, so it wears the destructive role and colour.
            Button(role: .destructive) {
                StrandHaptic.selection.play()
                withAnimation(StrandMotion.interactive) { updateStore.clearAll() }
            } label: {
                Label("Clear all", systemImage: "trash")
                    .font(StrandFont.subhead)
            }
            .buttonStyle(.plain)
            .foregroundStyle(StrandPalette.statusCritical)
            .disabled(updateStore.items.isEmpty && updateStore.messages.isEmpty)

            Spacer()

            Button {
                StrandHaptic.selection.play()
                withAnimation(StrandMotion.interactive) { updateStore.markAllRead() }
            } label: {
                Text("Mark all read").frame(minWidth: 120).padding(.vertical, 4)
            }
            .buttonStyle(.noopProminent)
            .appleInspiredTint("updates")
            .disabled(updateStore.unreadCount == 0)
        }
        .padding(16)
    }

    // MARK: Actions

    /// Tapping a row marks it read, then routes if it carries a known deep link (else just stays open).
    private func handleTap(_ item: UpdateItem) {
        StrandHaptic.selection.play()
        withAnimation(StrandMotion.interactive) { updateStore.markRead(item.id) }
        guard let key = item.deepLink, let dest = NavRouter.Destination(deepLinkKey: key) else { return }
        // Route via the shell, then close this sheet so the destination is visible.
        router.requestedDestination = dest
        onClose()
    }

    /// Restore a dismissed Today card: flip its `@AppStorage` flag back (so it reappears), drop the
    /// inbox item, and close so the card is on screen.
    private func restore(_ item: UpdateItem) {
        StrandHaptic.selection.play()
        if let payload = item.restorePayload {
            // Clear the dismissed flag directly using the SAME key TodayView writes, so a Today that's
            // already mounted under the sheet picks the card back up immediately.
            UserDefaults.standard.set(false, forKey: TodayCardDismissal.flagKey(payload))
        }
        updateStore.requestRestore(item)
        onClose()
    }
}

// MARK: - Section label

/// The name of a group in the inbox: sentence case on a small card-coloured capsule, so it reads over the photo
/// behind the sheet instead of sitting on it in tracked capitals (unslop 2026-12-18).
private struct InboxSectionLabel: View {
    let text: LocalizedStringKey

    var body: some View {
        Text(text)
            .font(StrandFont.footnote.weight(.semibold))
            .foregroundStyle(StrandPalette.textSecondary)
            .padding(.horizontal, NoopMetrics.space2)
            .padding(.vertical, NoopMetrics.space1)
            .background(NoopVisualStyle.surface, in: Capsule())
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Message row

/// One message from the app's list: its symbol, words, when, an unread dot and a way to put it away.
/// One switch per topic for its notifications (`AppMessageTopics`): a topic switched off keeps its messages on this
/// page and never notifies. Folded away until opened. Android twin: `MessageTopicSwitches` in UpdatesInboxScreen.
private struct MessageTopicSwitches: View {
    @State private var open = false
    @AppStorage(WeekRecapRule.notifyKey) private var weekRecapNotify = false
    @AppStorage(CoachLetterMode.key) private var letterMode = CoachLetterMode.popup.rawValue
    @State private var off: Set<String> = Set(AppMessageTopics.all.filter {
        UserDefaults.standard.bool(forKey: AppMessageTopics.offKey($0))
    })

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            VStack(spacing: 8) {
                ForEach(AppMessageTopics.all, id: \.self) { topic in
                    Toggle(isOn: Binding(get: { !off.contains(topic) }, set: { on in
                        if on { off.remove(topic) } else { off.insert(topic) }
                        UserDefaults.standard.set(!on, forKey: AppMessageTopics.offKey(topic))
                    })) {
                        Text(AppMessageTopics.label(topic)).font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textPrimary)
                    }
                    .toggleStyle(.switch)
                }
                Toggle(isOn: $weekRecapNotify) {
                    Text("The weekly review on Mondays").font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                // How the coach's letters arrive (2026-12-12): opening by themselves, in this list only, or not at all.
                Picker(selection: $letterMode) {
                    ForEach(CoachLetterMode.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                } label: {
                    Text("Letters from the coach").font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .pickerStyle(.menu)
                Text("The weekly review comes as a letter from the coach. With a key, the coach writes it in its own words.")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("A topic switched off stays on this page and sends no notifications.")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.top, 8)
        } label: {
            // What the fold holds, named in full: one switch per topic for its notifications.
            Text("Notifications").font(StrandFont.subhead.weight(.semibold))
                .foregroundStyle(StrandPalette.textSecondary)
        }
        .tint(StrandPalette.textSecondary)
        .padding(.top, 8)
    }
}

private struct AppMessageRow: View {
    let message: AppMessage
    let onTap: () -> Void
    let onDismiss: () -> Void
    /// The plan offer taken (plan C3), and the wearer's answer to a coach message (plan C).
    var onAccept: () -> Void = {}
    var onAnswer: (CoachMessagePlan.Feedback) -> Void = { _ in }

    /// Whether tapping opens the letter page; with letters off it is an ordinary message, read here in full.
    private var opensAsLetter: Bool { message.kind.isLetter && CoachLetterMode.current() != .off }

    private var tint: Color {
        switch message.kind.priority {
        case .urgent: return StrandPalette.statusCritical
        case .important: return StrandPalette.statusWarning
        case .progress: return StrandPalette.accent
        case .info: return StrandPalette.textSecondary
        }
    }

    var body: some View {
        NoopCard(tint: message.isRead ? nil : tint) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: message.kind.symbol)
                    .font(StrandFont.headline)
                    .foregroundStyle(tint)
                    .frame(width: 24)
                    .padding(.top, 1)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(message.shownTitle)
                        .font(StrandFont.headline.weight(.semibold))
                        .foregroundStyle(StrandPalette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    // A letter is read on its page, so its row only starts it.
                    Text(message.shownBody)
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .lineLimit(opensAsLetter ? 3 : nil)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        // Where it came from: the app's own reckoning, or the coach's words.
                        Text(message.kind.fromCoach ? LocalizedStringKey("Coach") : LocalizedStringKey("App"))
                            .font(StrandFont.footnote.weight(.semibold))
                            .foregroundStyle(message.kind.fromCoach ? StrandPalette.accent : StrandPalette.textTertiary)
                        Text(Date(timeIntervalSince1970: TimeInterval(message.updatedAt)),
                             format: .relative(presentation: .named))
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textTertiary)
                        if message.kind.fromCoach {
                            Spacer(minLength: 0)
                            notHelpfulMenu
                        }
                    }
                    .padding(.top, 1)
                    if message.kind == .coachPlan { planActions.padding(.top, 6) }
                }
                Spacer(minLength: 0)
                VStack(spacing: 10) {
                    if !message.isRead {
                        Circle().fill(StrandPalette.statusCritical)
                            .frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                    }
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(StrandFont.footnote.weight(.semibold))
                            .foregroundStyle(StrandPalette.textTertiary)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Put away")
                }
                .padding(.top, 2)
            }
        }
        .contentShape(Rectangle())
        // No `.strandPressable()` here: its zero-distance drag, inside this sheet's ScrollView, kept the list from
        // scrolling at all (photo round 2026-12-08), so the cards below the first screen were out of reach.
        .onTapGesture { onTap() }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(message.isRead ? "\(message.shownTitle). \(message.shownBody)"
                                           : "Unread. \(message.shownTitle). \(message.shownBody)")
    }
}

extension AppMessageRow {
    /// A plan offer to take or leave (plan C3).
    fileprivate var planActions: some View {
        HStack(spacing: 8) {
            Button(action: onAccept) {
                Text("Adjust plan").font(StrandFont.footnote.weight(.semibold))
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 10).padding(.vertical, 5)
            }
            .buttonStyle(.noopProminent)
            Button(action: onDismiss) {
                Text("Not now").font(StrandFont.footnote.weight(.semibold))
                    .foregroundStyle(StrandPalette.textSecondary)
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 10).padding(.vertical, 5)
            }
            .buttonStyle(.plain)
        }
    }

    /// A thumbs down with its reason, beside the time on every coach message.
    fileprivate var notHelpfulMenu: some View {
            Menu {
                Button("Comes too often") { onAnswer(.annoying) }
                Button("That's not right") { onAnswer(.notTrue) }
            } label: {
                Image(systemName: "hand.thumbsdown")
                    .font(StrandFont.footnote.weight(.semibold))
                    .foregroundStyle(StrandPalette.textTertiary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Not helpful")
    }
}

// MARK: - Row

private struct UpdateRow: View {
    let item: UpdateItem
    let onTap: () -> Void
    let onRestore: () -> Void
    /// Closes the inbox sheet — used by `.actionable`'s "Change", which hands off to
    /// `MorningSuggestionCard`'s own full Change flow on Today rather than opening a second sheet
    /// (`CoachPlanView`) on top of this one, the stacked-sheet pattern this codebase already has scars
    /// from elsewhere. The proposal stays `.proposed`, so the Today card is still there once this closes.
    let onCloseForChange: () -> Void
    @ObservedObject private var planStore = CoachPlanStore.shared

    var body: some View {
        NoopCard(tint: item.read ? nil : tint) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: symbol)
                        .font(StrandFont.headline)
                        .foregroundStyle(tint)
                        .frame(width: 24)
                        .padding(.top, 1)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(UpdatesInboxText.shown(item.title))
                            .font(StrandFont.headline.weight(.semibold))
                            .foregroundStyle(StrandPalette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(UpdatesInboxText.shown(item.message))
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(relativeDate)
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .padding(.top, 1)
                    }
                    Spacer(minLength: 0)
                    if !item.read {
                        Circle().fill(StrandPalette.statusCritical)
                            .frame(width: 8, height: 8)
                            .padding(.top, 5)
                            .accessibilityHidden(true)
                    }
                }
                actions
            }
        }
        .contentShape(Rectangle())
        // No `.strandPressable()` here: its zero-distance drag, inside this sheet's ScrollView, kept the list from
        // scrolling at all (photo round 2026-12-08), so the cards below the first screen were out of reach.
        .onTapGesture { onTap() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(item.read ? "\(UpdatesInboxText.shown(item.title)). \(UpdatesInboxText.shown(item.message))"
                                       : "Unread. \(UpdatesInboxText.shown(item.title)). \(UpdatesInboxText.shown(item.message))")
    }

    /// Per-category actions — the behavioural fix: an informative hint gets no Accept/Change/Decline,
    /// only `.actionable` does.
    @ViewBuilder private var actions: some View {
        switch item.category {
        case .actionable:
            if let proposal = planStore.proposals.first(where: { $0.id == item.planProposalId }) {
                if proposal.status == .proposed {
                    HStack(spacing: 8) {
                        rowActionButton(icon: "checkmark", prominent: true) { planStore.accept(proposal.id) } label: {
                            Text("Accept")
                        }
                        rowActionButton(icon: "arrow.triangle.2.circlepath", run: onCloseForChange) {
                            Text("Change")
                        }
                        rowActionButton(icon: "xmark") { planStore.decline(proposal.id) } label: {
                            Text("Not this one")
                        }
                    }
                } else {
                    Text(decidedStatusLine(proposal.status))
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
            }
        case .statusReminder:
            if item.kind == .dismissedCard {
                Button(action: onRestore) {
                    Label("Restore to Today", systemImage: "arrow.uturn.up")
                        .font(StrandFont.subhead)
                }
                .buttonStyle(.plain)
                .foregroundStyle(StrandPalette.accent)
            }
        case .informative:
            EmptyView()
        }
    }

    private func rowActionButton<L: View>(
        icon: String, prominent: Bool = false, run: @escaping () -> Void, @ViewBuilder label: () -> L
    ) -> some View {
        Button(action: run) {
            HStack(spacing: 5) {
                Image(systemName: icon).accessibilityHidden(true)
                label()
            }
            .font(StrandFont.footnote)
            .foregroundStyle(prominent ? .white : StrandPalette.textSecondary)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(prominent ? StrandPalette.accent : StrandPalette.surfaceInset,
                        in: RoundedRectangle(cornerRadius: CoachRadius.field, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private func decidedStatusLine(_ status: PlanProposal.Status) -> String {
        switch status {
        case .proposed:       return String(localized: "Waiting for your decision")
        case .accepted:       return String(localized: "Accepted")
        case .declined:       return String(localized: "Declined")
        case .modifiedByUser: return String(localized: "Changed")
        case .completed:      return String(localized: "Completed")
        case .skipped:        return String(localized: "Skipped")
        case .paused:         return String(localized: "Paused")
        case .rescheduled:    return String(localized: "Rescheduled")
        }
    }

    private var symbol: String {
        switch item.category {
        case .actionable:     return "sparkles"
        case .informative:
            if item.kind == .newVersion { return "arrow.down.circle" }
            return item.kind == .whatsNew ? "sparkles" : "waveform.path.ecg"
        case .statusReminder:
            return item.kind == .dismissedCard ? "rectangle.on.rectangle" : "bell.badge.fill"
        }
    }

    /// A per-category tint so each row reads in its own colour world; `.informative` additionally leans
    /// on `priority` since a high-priority hint (e.g. a body-concern signal) should read differently from
    /// a release note.
    private var tint: Color {
        switch item.category {
        case .actionable:     return StrandPalette.chargeColor
        case .informative:    return item.priority == .high ? StrandPalette.statusWarning : StrandPalette.accent
        case .statusReminder: return StrandPalette.textSecondary
        }
    }

    private var relativeDate: String {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return f.localizedString(for: item.date, relativeTo: Date())
    }
}

// MARK: - Today card dismissal keys (shared)
//
// The Today info-cards persist their dismissed state in `@AppStorage` under a stable per-card key. The
// inbox restores a card by clearing that same key, so the key shape lives in ONE place both sides use.
enum TodayCardDismissal {
    /// The `@AppStorage` bool key for a Today info-card's dismissed flag, by stable card id.
    static func flagKey(_ cardID: String) -> String { "noop.todayCard.\(cardID).dismissed" }
}

<<<<<<< HEAD
=======
/// The inbox's page backdrop: the custom background photo when one is set, else the day-cycle scene
/// when that switch is on, else the plain canvas. The same order Today uses.
private struct UpdatesInboxBackdrop: View {
    @AppStorage(SceneBackgroundPrefs.enabledKey) private var showDayCycleBackground = SceneBackgroundPrefs.defaultEnabled
    @AppStorage(SkyBehindCardsPrefs.enabledKey) private var skyBehindCards = false
    @ObservedObject private var backgroundStore = BackgroundImageStore.shared

    var body: some View {
        #if os(iOS)
        // Letters are pages of small text: over the day-cycle mountains they could not be read (photo round
        // 2026-12-22). The new design's own page ground, which still carries the wearer's photo when one is set.
        if NoopVisualStyle.skin == .forge { ForgeSharedScreenBackground().ignoresSafeArea() } else { scene }
        #else
        scene
        #endif
    }

    private var scene: some View {
        ZStack(alignment: .top) {
            StrandPalette.surfaceBase
            if backgroundStore.isActive {
                BackgroundImageBackdrop(veil: true)
            } else if showDayCycleBackground {
                SceneScreenBackground(height: skyBehindCards ? 1100 : 600)
            }
        }
        .ignoresSafeArea()
    }
}

>>>>>>> v13.2.0-dx
/// An inbox entry stores its words as written, in the language of that moment (an entry from before a translation
/// existed, or from before the wearer switched language, kept its English). When the stored text is itself a
/// catalogue key, it is shown in the current language; any other text, a coach's own words, stays as it is.
enum UpdatesInboxText {
    static func shown(_ stored: String) -> String {
        Bundle.main.localizedString(forKey: stored, value: stored, table: nil)
    }
}
