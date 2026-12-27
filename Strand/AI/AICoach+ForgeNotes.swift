import Foundation
import UserNotifications
import WhoopStore
import StrandCore

/// The redesign's proactive notes (coach phase b, see `ForgeCoachNotes`): one note after a finished
/// workout and one evening recap, written through the same seeded turn as the nudges and the weekly
/// review, so consent, model, transcript and the Stop button all behave the same.
///
/// Analysis migration required: no. Coach messages only.
extension AICoachEngine {

    @MainActor private static var forgeNotesRunning = false

    /// Coach-initiated messages written today (the budget's input). The weekly review does not count.
    func forgeInitiatedToday(now: Date = Date()) -> Int {
        let today = LogicalDay.key(now)
        return conversations.reduce(0) { total, conversation in
            total + conversation.messages.filter {
                $0.role == .assistant && $0.origin.isCoachInitiated && $0.origin != .weeklyReview
                    && LogicalDay.key($0.date) == today
            }.count
        }
    }

    /// Whether the coach is allowed to speak unasked right now (feature on, proactive, configured, consented, acknowledged).
    var forgeNotesAllowed: Bool {
        CoachFeaturePrefs.isEnabled && proactiveLevel != .off && isConfigured && dataConsent
            && UserDefaults.standard.bool(forKey: CoachFirstUse.acknowledgedKey)
    }

    /// True while today's morning letter is ready to write except that the wearer is not yet up.
    func morningLetterWaitsForWake(now: Date = Date(), eveningStart: Date,
                                   defaults: UserDefaults = .standard) async -> Bool {
        let today = LogicalDay.key(now)
        let eveningStart = CoachDailyLetters.eveningStart(eveningStart, quietStartMinutes: ForgeCoachNotes.night.start,
                                                          day: now)
        guard forgeNotesAllowed,
              CoachDailyLetters.isEnabled(.morning, defaults: defaults),
              CoachDailyLetters.morningDue(now: now,
                                           earliestMinutes: CoachDailyLetters.earliestMinutes(defaults: defaults),
                                           nightScored: dailyNightScored,
                                           lastDay: defaults.string(forKey: CoachDailyLetters.Kind.morning.lastDayKey),
                                           today: today, eveningStart: eveningStart),
              await unconfirmedWakeNeedingReview(now: now) == nil else {
            return false
        }
        return await !repo.wearerIsUp(now: now, defaults: defaults)
    }

    /// Write whichever redesign note is due right now, at most one per call: the morning note, then a note
    /// after a workout, then the evening recap. Called when Today loads.
    @discardableResult
    func runForgeNotesIfDue(workouts: [WorkoutRow], now: Date = Date(), includeMorning: Bool = true) async -> Bool {
        // Never before the person has read the coach's first-use note (what it is, what it sends): the
        // notes are the coach speaking unasked, so they wait for the same acknowledgement the chat does.
        guard forgeNotesAllowed, !sending, !Self.forgeNotesRunning else {
            return false
        }
        // Today hands over the rows it shows, Strava's among them; the notes speak only about what the coach may see.
        let spoken = await CoachWorkouts.read(workouts, store: await repo.storeHandle()).rows
        // One note run at a time: Today reloads when a note lands and would otherwise start a second run
        // while the first is still finishing.
        Self.forgeNotesRunning = true
        defer { Self.forgeNotesRunning = false }
        let defaults = UserDefaults.standard
        let used = forgeInitiatedToday(now: now)
        // Notes are short; they use the cheap card model rather than the chat model.
        noteTurn = true
        defer { noteTurn = false }

        // The daily letters (2026-12-12) take the place of the morning note and the evening recap while they are on:
        // the morning once the night is scored, the evening at wind-down, each announced with its first sentence.
        if let draft = await dailyLetterIfDue(now: now, eveningStart: ForgeToday.eveningLetterStart(now: now),
                                              quiet: ForgeCoachNotes.isQuiet(now),
                                              previous: UpdateStore.shared.messageInbox.recentDailyLetters()) {
            // The letter always lands on the page; its notification asks the conversation ledger first, so a morning
            // the app already spoke inside (the morning talk) gets no push (plan "lebendig").
            let pushes = await AppMessageNotifier.letterMayPush(draft, store: await repo.storeHandle(), now: now)
            AppMessageNotifier.raiseLetter(draft, now: now, push: pushes)
            return true
        }

        // The morning note first: the day's first word, once the night has settled. `startBriefIfNeeded`
        // owns the once-a-day stamp and stays silent while the wake time still needs review. It is not
        // announced: whoever wakes opens the app, and a notification each morning would teach to ignore them.
        if includeMorning, !CoachDailyLetters.isEnabled(.morning), ForgeCoachNotes.mayPost(.morning, now: now, enabled: ForgeCoachNotes.isEnabled(.morning),
                                   initiatedToday: used),
           !lessOftenHolds(.morning, origin: .brief, now: now),
           CoachBriefStamp.lastBriefDay() != LogicalDay.key(now) {
            // The morning note is the day's main text and runs once: it gets the chat model, not the cheap
            // note model the shorter notes below use.
            noteTurn = false
            return await startBriefIfNeeded()
        }

        if ForgeCoachNotes.mayPost(.afterWorkout, now: now, enabled: ForgeCoachNotes.isEnabled(.afterWorkout),
                                   initiatedToday: used),
           !lessOftenHolds(.afterWorkout, origin: .afterWorkout, now: now),
           let workout = ForgeCoachNotes.workoutDue(
               spoken.filter { row in
                   ForgeCoachNotes.isWorthANote(sport: row.sport, minutes: Self.noteMinutes(row),
                                                isDetected: WorkoutSource.classify(row.source) == .detected)
               },
               now: now, lastNotedId: defaults.string(forKey: ForgeCoachNotes.lastWorkoutNoteKey),
               end: { Date(timeIntervalSince1970: TimeInterval($0.endTs)) },
               id: { "\($0.startTs)|\($0.sport)" }) {
            let workoutId = "\(workout.startTs)|\(workout.sport)"
            let ended = Date(timeIntervalSince1970: TimeInterval(workout.endTs)).formatted(date: .omitted, time: .shortened)
            let spoke = await runSeededTurnCancellable(
                instruction: ForgeCoachNotes.workoutInstruction(
                    sport: WorkoutSource.localizedDisplaySport(workout.sport),
                    minutes: Self.noteMinutes(workout), ended: ended),
                prefix: String(localized: "After your workout"),
                stampKey: ForgeCoachNotes.lastWorkoutNoteKey,
                stampValue: workoutId, workoutId: workoutId, origin: .afterWorkout)
            if spoke { announceLatestNote(now: now, afterWorkoutStart: workout.startTs) }
            return spoke
        }

        if !CoachDailyLetters.isEnabled(.evening), !lessOftenHolds(.evening, origin: .evening, now: now),
           ForgeCoachNotes.mayPost(.evening, now: now, enabled: ForgeCoachNotes.isEnabled(.evening),
                                   initiatedToday: used,
                                   eveningStart: ForgeToday.eveningStart(now: now, bedtime: ForgeToday.plannedBedtime(now: now))),
           defaults.string(forKey: ForgeCoachNotes.lastEveningDayKey) != LogicalDay.key(now) {
            let spoke = await runSeededTurnCancellable(
                instruction: ForgeCoachNotes.eveningInstruction(),
                prefix: String(localized: "Evening recap"),
                stampKey: ForgeCoachNotes.lastEveningDayKey, origin: .evening)
            if spoke { announceLatestNote(now: now) }
            return spoke
        }
        return false
    }

    /// Whether the note after a workout tells the wearer about `row`: it did already, or its rules let it come. The
    /// workout summary says nothing then (`ReportSummary`), so one session is not announced twice. A coach that may
    /// not notify writes its note unheard, and the summary goes out.
    func speaksAfterWorkout(_ row: WorkoutRow, now: Date = Date()) -> Bool {
        guard ForgeDesignPrefs.isEnabled(), CoachFeaturePrefs.isEnabled, proactiveLevel != .off, isConfigured, dataConsent,
              UserDefaults.standard.bool(forKey: CoachFirstUse.acknowledgedKey),
              ForgeCoachNotes.isEnabled(.afterWorkout), VoiceGate.mayPlan(.coachNote, at: now) else { return false }
        if UserDefaults.standard.string(forKey: ForgeCoachNotes.lastWorkoutNoteKey) == "\(row.startTs)|\(row.sport)" { return true }
        return ForgeCoachNotes.isWorthANote(sport: row.sport, minutes: Self.noteMinutes(row),
                                            isDetected: WorkoutSource.classify(row.source) == .detected)
            && forgeInitiatedToday(now: now) < ForgeCoachNotes.dailyBudget
            && !lessOftenHolds(.afterWorkout, origin: .afterWorkout, now: now)
    }

    /// Open the thread an unprompted note lives in, so a reply to it is read with the note in view. A
    /// morning note sits in its own day thread, archived once the day is over; replying brings it back.
    @discardableResult
    func focusConversation(containing messageId: UUID) -> Bool {
        guard let thread = conversations.first(where: { $0.messages.contains { $0.id == messageId } }) else {
            return false
        }
        if thread.archived { setArchived(thread.id, false) }
        switchTo(thread.id)
        return true
    }

    /// A question asked from a chip under a timeline note, answered briefly in the note's own thread: the
    /// question is stored as the reader's turn, the answer as the coach's reply, so both show under the note
    /// and in the chat. Figures in the answer pass the same guard as the notes.
    @discardableResult
    func answerInline(to noteId: UUID, question: String) async -> Bool {
        guard CoachFeaturePrefs.isEnabled, isConfigured, dataConsent else { return false }
        if sending && !liveTurnAsked { supersedeUnaskedTurn() }
        guard !sending, focusConversation(containing: noteId) else { return false }
        let userMessage = ChatMessage(role: .user, text: question)
        appendMessage(userMessage)
        noteTurn = true
        defer { noteTurn = false }
        let spoke = await runSeededTurnCancellable(instruction: ForgeCoachNotes.inlineAnswerInstruction(question),
                                                   prefix: "", stampKey: ForgeCoachNotes.lastInlineAnswerKey,
                                                   origin: .reply, asked: true)
        if !spoke {
            messages.removeAll { $0.id == userMessage.id }
        }
        return spoke
    }

    /// "Explain this" on a notice or a report: two sentences about exactly that entry, from the figures the
    /// device shows with it. The answer's id is kept for the day, so the entry shows it and nothing is asked
    /// twice.
    @discardableResult
    func explainInline(key: String, title: String, figures: String, now: Date = Date()) async -> Bool {
        guard CoachFeaturePrefs.isEnabled, isConfigured, dataConsent else { return false }
        let storeKey = ForgeCoachNotes.explanationKey(key, day: LogicalDay.key(now))
        guard UserDefaults.standard.string(forKey: storeKey) == nil else { return false }
        if sending && !liveTurnAsked { supersedeUnaskedTurn() }
        guard !sending else { return false }
        let userMessage = ChatMessage(role: .user, text: String(localized: "Explain: \(title)"))
        appendMessage(userMessage)
        noteTurn = true
        defer { noteTurn = false }
        let spoke = await runSeededTurnCancellable(
            instruction: ForgeCoachNotes.explainInstruction(title: title, figures: figures),
            prefix: "", stampKey: ForgeCoachNotes.lastInlineAnswerKey, origin: .reply, asked: true)
        if !spoke {
            messages.removeAll { $0.id == userMessage.id }
            return false
        }
        if let thread = conversations.first(where: { $0.messages.contains { $0.id == userMessage.id } }),
           let q = thread.messages.firstIndex(where: { $0.id == userMessage.id }),
           let answer = thread.messages[(q + 1)...].first(where: { $0.role == .assistant }) {
            UserDefaults.standard.set(answer.id.uuidString, forKey: storeKey)
        }
        return spoke
    }

    /// Whether a note of this kind was written on the logical day before `now`. A kind the reader asked to
    /// hear less often skips the day after one.
    func forgeWroteYesterday(_ origin: ChatMessage.Origin, now: Date = Date()) -> Bool {
        guard let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now).map({ LogicalDay.key($0) }) else { return false }
        return conversations.contains { $0.messages.contains { $0.origin == origin && LogicalDay.key($0.date) == yesterday } }
    }

    private func lessOftenHolds(_ kind: ForgeCoachNotes.Kind, origin: ChatMessage.Origin, now: Date) -> Bool {
        ForgeNotices.list(ForgeNotices.lessOftenKey).contains(kind.rawValue) && forgeWroteYesterday(origin, now: now)
    }

    /// After new strap data lands with the app in the background: the note after a workout, the evening recap and
    /// the daily letters, but only where they would be announced. A note nobody is told about can wait for Today to
    /// open, and the morning note is never announced, so it is never written here; the morning letter is.
    func runForgeNotesInBackground(now: Date = Date()) async {
        guard ForgeDesignPrefs.isEnabled() else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized else { return }
        let workouts = await repo.workoutRows(days: 2, reconcileHrCap: 0)
        _ = await runForgeNotesIfDue(workouts: workouts, now: now, includeMorning: false)
    }

    private static func noteMinutes(_ row: WorkoutRow) -> Int {
        Int(((row.durationS ?? Double(row.endTs - row.startTs)) / 60).rounded())
    }

    /// The note just written, as a local notification with its headline. No extra model call: the text
    /// is the transcript's. Only when notifications are already allowed and outside quiet hours.
    /// `afterWorkoutStart`: the session a note after a workout is about. Its note then speaks in that session's
    /// after-workout moment, which the rating question asks in too, so one of the two goes out, not both.
    private func announceLatestNote(now: Date, afterWorkoutStart: Int? = nil) {
        guard !ForgeCoachNotes.isQuiet(now),
              let message = conversations.flatMap(\.messages).last(where: { $0.role == .assistant }) else { return }
        let parts = ForgeTimeline.splitNote(message.text)
        // After a workout the id ends with the session start: the ledger reads the moment's key after the last dot
        // (`ConversationLedger.momentKey(of:)`), as for the rating's own id (`NotificationVoice.ratingEntryID`).
        let id = afterWorkoutStart.map { "coach-note.\(message.id.uuidString).\($0)" }
            ?? "coach-note.\(message.id.uuidString)"
        // The note asks the conversation ledger like every other voice (decision 3, 2026-12-17): the dial, a pause
        // and the moment's one voice decide whether it goes out.
        Task { @MainActor in
            guard await VoiceGate.ask(.coachNote, id: id, momentKey: afterWorkoutStart.map(String.init),
                                      moment: afterWorkoutStart == nil ? nil : .afterWorkout, at: now) else { return }
            let center = UNUserNotificationCenter.current()
            guard await center.notificationSettings().authorizationStatus == .authorized else { return }
            let content = UNMutableNotificationContent()
            content.title = parts.kicker ?? String(localized: "Coach")
            content.body = parts.headline
            VoiceGate.dress(content, .coachNote, id: id)
            try? await center.add(UNNotificationRequest(identifier: "forge-coach-note-\(message.id.uuidString)",
                                                       content: content, trigger: nil))
        }
    }
}
