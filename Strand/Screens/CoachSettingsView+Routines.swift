// Consent, persona, morning suggestion and brief, daily check-in, memory and system prompt of the Coach settings, split out of CoachSettingsView.swift.
// Members are internal so the rest of CoachSettingsView reaches them.

import SwiftUI
import StrandDesign
import StrandCore
import SemanticMemory

extension CoachSettingsView {
    // MARK: - Consent

    /// One choice for what the coach may read, from Off to Expert. Off is the sharing switch turned off;
    /// every other step turns sharing on with that level's areas, the same table the Data access page
    /// writes. The areas stay adjustable one by one behind "Data access".
    var dataLevelBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: coach.dataConsent ? "lock.open.fill" : "lock.fill")
                        .foregroundStyle(coach.dataConsent ? StrandPalette.accent : StrandPalette.textTertiary)
                        .accessibilityHidden(true)
                    Text("What the coach may read")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    Spacer(minLength: 8)
                    Picker("What the coach may read", selection: dataLevelBinding) {
                        Text("Off").tag(CoachDataAccessMode?.none)
                        Text("Essentials").tag(CoachDataAccessMode?.some(.essentials))
                        Text("Personal").tag(CoachDataAccessMode?.some(.personal))
                        Text("Deep insights").tag(CoachDataAccessMode?.some(.deepInsights))
                        Text("Expert").tag(CoachDataAccessMode?.some(.expert))
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
                Text(coach.dataConsent
                     ? LocalizedStringKey(dataAccessModeDetail)
                     : "Off: the coach answers generally and sends none of your metrics.")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    var dataLevelBinding: Binding<CoachDataAccessMode?> {
        Binding(
            get: { coach.dataConsent ? shownAccessMode : nil },
            set: { level in
                guard let level else { coach.dataConsent = false; return }
                coach.dataConsent = true
                dataAccessModeBinding.wrappedValue = level
            }
        )
    }

    var onDeviceSignalsBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            HStack(spacing: 10) {
                Image(systemName: coach.includeOnDeviceSignals ? "checklist.checked" : "checklist")
                    .foregroundStyle(coach.includeOnDeviceSignals ? StrandPalette.accent : StrandPalette.textTertiary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Also share my patterns & health records")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    Text(coach.includeOnDeviceSignals
                         ? "On: a short summary of your strongest patterns and logged health numbers is added. Summaries only, never raw readings."
                         : "Off: only your core metrics are shared, not your patterns or health records.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: $coach.includeOnDeviceSignals)
                    .labelsHidden().toggleStyle(.switch).appleInspiredTint("coach")
                    .accessibilityLabel("Also share my patterns and health records with the coach")
            }
        }
    }

    // MARK: - Persona

    var personaBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: coach.persona.symbol)
                        .foregroundStyle(appleHealthColors
                                        ? CoachIconColors.color(for: "coach.persona.\(coach.persona.rawValue)")
                                        : StrandPalette.accent)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Coaching style")
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        Text(LocalizedStringKey(coach.persona.subtitle))
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                }
                Picker("Coaching style", selection: Binding(
                    get: { coach.persona },
                    set: { coach.persona = $0 }
                )) {
                    ForEach(CoachPersona.allCases) { p in
                        Text(LocalizedStringKey(p.title)).tag(p)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .accessibilityLabel("Coaching style")
            }
        }
    }

    // MARK: - Morning suggestion (Today-triggered)

    /// A plain opt-in toggle, NOT a `CoachCheckIn.setEnabled` case: no notification authorization is
    /// involved (the generation happens on open, foreground), so there's no `.denied` outcome and no
    /// async gate. Gated on a configured coach with data consent, so the card never has to render a
    /// no-key state.
    var morningSuggestionBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: morningSuggestionOn ? "sun.max.fill" : "sun.max")
                        .foregroundStyle(morningSuggestionOn ? StrandPalette.accent : StrandPalette.textTertiary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Morning suggestion on Today")
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        Text(morningSuggestionOn
                             ? "On: opening Today generates one workout suggestion a day to accept, change or decline."
                             : "Off: the coach suggests a session only when you ask in chat.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Toggle("", isOn: $morningSuggestionOn)
                        .labelsHidden().toggleStyle(.switch).appleInspiredTint("coach")
                        .accessibilityLabel("Morning suggestion on Today")
                }
                if !(coach.isConfigured && coach.dataConsent) {
                    Text("Needs a connected provider and data access, so the coach has something to suggest from.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .disabled(!(coach.isConfigured && coach.dataConsent))
    }

    /// The coach's daily letters (2026-12-12): a morning briefing once the night is scored, never before the chosen
    /// time, and an evening one at wind-down with one question from the journal. Each on its own switch; one length
    /// for both (2026-12-13).
    var dailyLettersBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: $morningLetterOn) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Morning letter").font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        Text("Your coach goes through the night and your values and says what today should be. Comes once the night is scored.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch).appleInspiredTint("coach")
                if morningLetterOn {
                    HStack {
                        Text("Not before").font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                        Spacer(minLength: 8)
                        DatePicker("Not before", selection: $briefTime, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .onChangeCompat(of: briefTime) { newValue in
                                CoachBriefScheduler.setTimeMinutes(
                                    CoachBriefScheduler.minutes(from: newValue),
                                    generateBrief: { [weak coach] in await coach?.generateBriefText() })
                            }
                    }
                }
                Divider()
                Toggle(isOn: $eveningLetterOn) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Evening letter").font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        Text("Your coach looks back on the day, says what tonight needs and asks one journal question. Takes the wind-down reminder's place.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch).appleInspiredTint("coach")
                .onChangeCompat(of: eveningLetterOn) { _ in WindDownNudge.applyLetterSwitch() }
                if coach.proactiveLevel == .off {
                    Text("Letters are only written while proactive messages are on.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if morningLetterOn || eveningLetterOn {
                    Divider()
                    Text("Length of the letters").font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    Picker("Length of the letters", selection: $letterLength) {
                        ForEach(CoachDailyLetters.Length.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }
        }
    }

    // MARK: - Scheduled morning brief

    /// The brief, generated on a schedule instead of when you open Coach.
    ///
    /// iOS-only and deliberately honest about what it can promise: it submits a `BGAppRefreshTask` for
    /// NO EARLIER THAN the chosen time and iOS decides when — or whether — the wake lands. It is not a
    /// timer, and a phone that stays asleep gets the brief on the next foreground instead
    /// (`catchUpIfDue`, from `StrandiOSApp`). Triple-gated: default off, needs notification permission,
    /// and generates nothing without a configured Coach and data consent.
    ///
    /// It shares ONE generation with the chat — `generateBriefText` stamps the day and appends to the
    /// transcript — so the notification, the Lock Screen widget and the conversation all quote the same
    /// brief rather than three model runs disagreeing about the same morning.
    @ViewBuilder
    var morningBriefBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: briefOn ? "sun.horizon.fill" : "sun.horizon")
                        .foregroundStyle(briefOn ? StrandPalette.accent : StrandPalette.textTertiary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Morning brief")
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        Text(briefOn
                             ? "On: today's brief is generated in the background and waiting when you open Coach."
                             : "Off: nothing is generated or sent on a schedule.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Toggle("", isOn: $briefOn)
                        .labelsHidden().toggleStyle(.switch).appleInspiredTint("coach")
                        .accessibilityLabel("Scheduled morning brief")
                        .onChangeCompat(of: briefOn) { on in
                            CoachBriefScheduler.setEnabled(
                                on,
                                generateBrief: { [weak coach] in await coach?.generateBriefText() }
                            ) { outcome in
                                if outcome == .denied {
                                    briefOn = false
                                    briefDenied = true
                                } else {
                                    briefDenied = false
                                }
                            }
                        }
                }
                if briefOn {
                    HStack {
                        Text("Time").font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                        Spacer(minLength: 8)
                        DatePicker("Morning brief time", selection: $briefTime,
                                   displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .onChangeCompat(of: briefTime) { newValue in
                                CoachBriefScheduler.setTimeMinutes(
                                    CoachBriefScheduler.minutes(from: newValue),
                                    generateBrief: { [weak coach] in await coach?.generateBriefText() })
                            }
                    }
                    // Said plainly rather than implied: a background wake is the system's call, and a
                    // setting that quietly means "sometime around then, maybe" should say so.
                    Text("iOS decides when a background wake happens, so the brief may arrive later than this — or on your next open.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if briefDenied {
                    Text("Notifications are off for NOOP, so a scheduled brief could not be delivered. Turn them on in Settings.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.recovery000)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Daily check-in

    var checkInBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: checkInOn ? "bell.badge.fill" : "bell")
                        .foregroundStyle(checkInOn ? StrandPalette.accent : StrandPalette.textTertiary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Daily check-in")
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        Text(checkInOn
                             ? "On: a daily reminder to open your coaching brief."
                             : "Off: the coach only responds when you ask.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Toggle("", isOn: $checkInOn)
                        .labelsHidden().toggleStyle(.switch).appleInspiredTint("coach")
                        .accessibilityLabel("Daily coach check-in")
                        .onChangeCompat(of: checkInOn) { on in
                            CoachCheckIn.setEnabled(on) { outcome in
                                if outcome == .denied {
                                    checkInOn = false
                                    checkInDenied = true
                                } else {
                                    checkInDenied = false
                                }
                            }
                        }
                }
                if checkInOn {
                    Picker("When", selection: $checkInMode) {
                        Text("Fixed time").tag(CoachCheckIn.Mode.fixed)
                        Text("When I wake up").tag(CoachCheckIn.Mode.afterWake)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel("Check-in timing")
                    .onChangeCompat(of: checkInMode) { newValue in
                        CoachCheckIn.setMode(newValue)
                        // Learn the wake time now rather than waiting for the next foreground, so the
                        // readout below fills in immediately when there's enough sleep history.
                        if newValue == .afterWake {
                            Task {
                                await coach.refreshCoachCheckInSchedule()
                                checkInResolvedWake = CoachCheckIn.resolvedWakeMinutes
                            }
                        }
                    }

                    switch checkInMode {
                    case .fixed:
                        HStack {
                            Text("Time").font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                            Spacer(minLength: 8)
                            DatePicker("Check-in time", selection: $checkInTime, displayedComponents: .hourAndMinute)
                                .labelsHidden()
                                .onChangeCompat(of: checkInTime) { newValue in
                                    CoachCheckIn.setTime(from: newValue)
                                }
                                .accessibilityLabel("Check-in time")
                        }
                    case .afterWake:
                        Text(checkInWakeReadout)
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if checkInDenied {
                    Text("Notifications are off. Enable them for NOOP in Settings to use check-ins.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.recovery000)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// The `.afterWake` explanation line: the learned wake time once there's enough sleep history, or a
    /// says that it is still learning and uses the fixed time meanwhile — so the mode never looks
    /// broken on a fresh install with no nights recorded yet.
    var checkInWakeReadout: String {
        if let minutes = checkInResolvedWake {
            let clock = String(format: "%02d:%02d", minutes / 60, minutes % 60)
            return String(localized: "Tracks your wake time — around \(clock) lately. Refreshes each time you open NOOP.")
        }
        let fallback = String(format: "%02d:%02d", CoachCheckIn.timeMinutes / 60, CoachCheckIn.timeMinutes % 60)
        return String(localized: "Learning your wake time from your sleep. Until there's enough, it uses your fixed time (\(fallback)).")
    }

    /// Opt-in local reminder for a committed, timed plan session — a plan with a time is a plan you
    /// keep, made real. On-device only; no AI call fires it, and no notification exists until a session
    /// actually has a time (`PlanReminder.schedule` no-ops otherwise).
    var planReminderBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: planReminderOn ? "bell.badge.fill" : "bell")
                        .foregroundStyle(planReminderOn ? StrandPalette.accent : StrandPalette.textTertiary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Plan reminders")
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        Text(planReminderOn
                             ? "On: a reminder at the time you set for a planned session."
                             : "Off: sessions with a time don't remind you.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Toggle("", isOn: $planReminderOn)
                        .labelsHidden().toggleStyle(.switch).appleInspiredTint("coach")
                        .accessibilityLabel("Plan session reminders")
                        .onChangeCompat(of: planReminderOn) { on in
                            PlanReminder.setEnabled(on) { outcome in
                                if outcome == .denied {
                                    planReminderOn = false
                                    planReminderDenied = true
                                } else {
                                    planReminderDenied = false
                                }
                            }
                        }
                }
                if planReminderDenied {
                    Text("Notifications are off. Enable them for NOOP in Settings to use reminders.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.recovery000)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Goal

    // MARK: - Memory

    var memoryBar: some View {
        let footprint = CoachMemoryFootprint.estimate(conversations: coach.conversations, facts: memory.facts)
        return NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            VStack(alignment: .leading, spacing: memoryExpanded ? 10 : 0) {
                Button {
                    withAnimation(StrandMotion.fade) { memoryExpanded.toggle() }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "brain")
                            .foregroundStyle(memory.facts.isEmpty ? StrandPalette.textTertiary
                                : (appleHealthColors ? CoachIconColors.color(for: "coach.settings.memoryBar")
                                                      : StrandPalette.accent))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Coach memory")
                                .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                            // What these facts actually DO, rather than the old blanket claim that the
                            // coach "uses these in every reply" — which held for none of them: a normal
                            // fact rides only when it matches the question, and an unconfirmed one is
                            // barred from the always-on block however it was pinned.
                            Text(memory.facts.isEmpty
                                 ? String(localized: "What the coach remembers about you, across conversations.")
                                 : memoryReachSummary)
                                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 7) {
                                Label(CoachMemoryFootprint.formatted(footprint.totalBytes), systemImage: "internaldrive")
                                Label("\(coach.conversations.count)", systemImage: "bubble.left.and.bubble.right")
                                Label("\(memory.facts.count)", systemImage: "brain")
                            }
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: memoryExpanded ? "chevron.up" : "chevron.down")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(memoryExpanded ? "Collapse coach memory" : "Show coach memory")

                if memoryExpanded {
                    if !memory.facts.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            // Grouped by what a fact IS, in the order that matches how much it needs the
                            // user: anything waiting on them first, then what frames every reply, then
                            // the rest. A flat 120-row list would give all of them the same weight.
                            ForEach(memoryGroups, id: \.title) { group in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(LocalizedStringKey(group.title)).strandOverline()
                                    ForEach(group.facts) { fact in factRow(fact) }
                                }
                            }
                            memoryListActions
                        }
                    } else {
                        // Expanding onto nothing at all reads as a broken control (#coach-bugs): an empty
                        // memory is a normal state and has to SAY it's empty, and say how it fills.
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Memory is empty").strandOverline()
                            Text("The coach hasn't saved anything about you yet. It adds a fact when you tell it something durable — an injury, a constraint, how you like to train — and \"Summarise past chats\" below distils older conversations into facts too. You can also add one yourself.")
                                .font(StrandFont.footnote)
                                .foregroundStyle(StrandPalette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            addFactButton
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    /// The card's one-line honesty about how these facts reach the model. Split by actual reach rather
    /// than by a bare count, which never told anyone whether any of them were being used at all.
    var memoryReachSummary: String {
        let reach = CoachMemory.reach(of: memory.facts)
        var parts: [String] = []
        if reach.alwaysOn > 0 {
            parts.append(String(localized: "\(reach.alwaysOn) frame every reply"))
        }
        if reach.whenRelevant > 0 {
            parts.append(String(localized: "\(reach.whenRelevant) come up when they're relevant"))
        }
        if reach.awaitingConfirmation > 0 {
            parts.append(String(localized: "\(reach.awaitingConfirmation) waiting for you to confirm"))
        }
        if reach.expired > 0 {
            parts.append(String(localized: "\(reach.expired) expired"))
        }
        guard !parts.isEmpty else {
            return String(localized: "What the coach remembers about you, across conversations.")
        }
        return parts.joined(separator: " · ")
    }

    /// One section per kind of fact. Unconfirmed first (they're waiting on the user), then the ones that
    /// frame every reply, then everything else by category, then expired — so the list leads with what
    /// needs the user rather than treating all 120 rows as equals.
    var memoryGroups: [(title: String, facts: [CoachMemory.MemoryFact])] {
        let all = memory.facts
        let pending = all.filter { $0.verification == .pendingConfirmation && memory.isActive($0) }
        let expired = all.filter { !memory.isActive($0) }
        let alwaysOn = all.filter {
            memory.isActive($0) && $0.importance == .pinned && $0.verification == .confirmed
        }
        let handled = Set(pending.map(\.id)).union(expired.map(\.id)).union(alwaysOn.map(\.id))
        let rest = all.filter { !handled.contains($0.id) }

        var groups: [(String, [CoachMemory.MemoryFact])] = []
        if !pending.isEmpty { groups.append(("Waiting for your confirmation", pending)) }
        if !alwaysOn.isEmpty { groups.append(("Frames every reply", alwaysOn)) }
        for category in CoachMemory.Category.allCases {
            let inCategory = rest.filter { $0.category == category }
            if !inCategory.isEmpty { groups.append((category.label, inCategory)) }
        }
        if !expired.isEmpty { groups.append(("Expired", expired)) }
        return groups
    }

    @ViewBuilder
    func factRow(_ fact: CoachMemory.MemoryFact) -> some View {
        let isExpanded = expandedFactIDs.contains(fact.id)
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: fact.category.symbol)
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .accessibilityHidden(true)
                Text(fact.text)
                    .font(StrandFont.footnote)
                    .foregroundStyle(memory.isActive(fact)
                                     ? StrandPalette.textSecondary : StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if fact.verification != .confirmed {
                    Button {
                        memory.confirm(fact.id)
                    } label: {
                        Image(systemName: "checkmark.seal")
                            .foregroundStyle(StrandPalette.accent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Confirm: \(fact.text)")
                }
                // Pinning was the model's decision alone: `importance` had no control anywhere, so a
                // user who knew a constraint must frame every reply couldn't say so.
                Button {
                    memory.setImportance(fact.id, fact.importance == .pinned ? .normal : .pinned)
                } label: {
                    Image(systemName: fact.importance == .pinned ? "pin.fill" : "pin")
                        .foregroundStyle(fact.importance == .pinned
                                         ? StrandPalette.accent : StrandPalette.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(fact.importance == .pinned
                                    ? "Unpin: \(fact.text)" : "Pin: \(fact.text)")
                Button {
                    editingFactText = fact.text
                    editingFactID = fact.id
                } label: {
                    Image(systemName: "pencil")
                        .foregroundStyle(StrandPalette.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit: \(fact.text)")
                Button {
                    memory.remove(fact.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(StrandPalette.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Forget: \(fact.text)")
            }

            // Provenance was recorded from the start — where a fact came from, how many times it's been
            // observed, what it used to say — and shown nowhere, so "why does the coach think this?" had
            // no answer. Behind a disclosure: it's the second question, not the first.
            Button {
                withAnimation(StrandMotion.fade) {
                    if isExpanded { expandedFactIDs.remove(fact.id) } else { expandedFactIDs.insert(fact.id) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(isExpanded ? "Hide details" : "Details")
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .accessibilityHidden(true)
                }
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textTertiary)
            }
            .buttonStyle(.plain)

            if isExpanded { factProvenance(fact) }
        }
    }

    @ViewBuilder
    func factProvenance(_ fact: CoachMemory.MemoryFact) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            factSourceLine(fact.source)
            Text("First saved \(fact.createdAt.formatted(date: .abbreviated, time: .omitted))")
            Text("\(fact.evidenceCount) observation(s)")
            if let previous = fact.revisions.last?.previousText {
                Text("Previously: \(previous)")
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let until = fact.validUntil {
                Text(memory.isActive(fact)
                     ? String(localized: "Expires \(until.formatted(date: .abbreviated, time: .omitted))")
                     : String(localized: "Expired \(until.formatted(date: .abbreviated, time: .omitted))"))
            }
            if fact.sensitivity == .health {
                Text("Treated as health information.")
            }
            // The expiry is editable here rather than only by the coach: a fact the user knows is over
            // shouldn't need a conversation to retire.
            HStack(spacing: 12) {
                if fact.validUntil != nil {
                    Button("Remove expiry") { memory.setValidUntil(fact.id, nil) }
                        .buttonStyle(.plain)
                        .foregroundStyle(StrandPalette.accent)
                }
                Button("Expire today") { memory.setValidUntil(fact.id, Date()) }
                    .buttonStyle(.plain)
                    .foregroundStyle(StrandPalette.accent)
            }
            .font(StrandFont.caption)
            .padding(.top, 2)
        }
        .font(StrandFont.caption)
        .foregroundStyle(StrandPalette.textTertiary)
        .padding(.leading, 22)
    }

    /// Where a fact came from, in the user's terms — literal `Text` per case for the i18n scanner.
    @ViewBuilder
    func factSourceLine(_ source: CoachMemory.Source) -> some View {
        switch source {
        case .user:                Text("You told the coach this.")
        case .coachTool:           Text("The coach saved this during a conversation.")
        case .conversationSummary: Text("Distilled from a past conversation.")
        case .legacy:              Text("Saved before the coach recorded where facts came from.")
        }
    }

    var addFactButton: some View {
        Button {
            newFactText = ""
            newFactCategory = .other
            addingFact = true
        } label: {
            Label("Add a fact", systemImage: "plus.circle")
                .font(StrandFont.footnote)
                .labelStyle(.titleAndIcon)
        }
        .buttonStyle(.plain)
        .foregroundStyle(StrandPalette.accent)
        .accessibilityLabel("Add a fact to coach memory")
    }

    var memoryListActions: some View {
        HStack {
            addFactButton
            Spacer()
            Button {
                showForgetAllConfirm = true
            } label: {
                Label("Forget everything", systemImage: "trash")
                    .font(StrandFont.footnote)
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.plain)
            .foregroundStyle(StrandPalette.accent)
            .accessibilityLabel("Forget all remembered facts")
            // Up to 120 facts, gone for good, on a single tap — the only other irreversible control on
            // this screen ("Forget saved key") has asked first all along.
            .confirmationDialog("Forget everything the coach remembers?",
                                isPresented: $showForgetAllConfirm,
                                titleVisibility: .visible) {
                Button("Forget everything", role: .destructive) { showForgetAllFinalConfirm = true }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("\(memory.facts.count) fact(s) will be deleted. This can't be undone — the coach will have to learn them again.")
            }
        }
        // The second ask, on the enclosing row rather than on the button: two presentations from one
        // view fight over the same slot, and the first has to be gone before this one arrives.
        //
        // It is not a repeat of the first. Nothing here is recoverable — there is no archive for facts
        // as there is for conversations — so the last step names what is actually at stake rather than
        // asking the same question twice: the facts that frame every reply are injuries and hard
        // constraints, the ones the coach cannot rebuild from data and the user would have to remember
        // to say again.
        .alert("Really forget everything?", isPresented: $showForgetAllFinalConfirm) {
            Button("Forget permanently", role: .destructive) { memory.clearAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(forgetAllFinalWarning)
        }
    }

    /// The last warning before the memory is gone. Leads with the always-on facts when there are any,
    /// because those are the costly half — a preference the coach can pick up again from the next
    /// conversation, an injury it cannot.
    var forgetAllFinalWarning: String {
        let alwaysOn = CoachMemory.reach(of: memory.facts).alwaysOn
        guard alwaysOn > 0 else {
            return String(localized: "There is no undo, and no archive. The coach starts again from nothing.")
        }
        return String(localized: "\(alwaysOn) of them frame every reply — injuries and hard constraints you'd have to tell the coach again. There is no undo, and no archive.")
    }

    // MARK: - System prompt

    var systemPromptBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            VStack(alignment: .leading, spacing: promptExpanded ? 10 : 0) {
                Button {
                    withAnimation(StrandMotion.fade) {
                        promptExpanded.toggle()
                        if promptExpanded { promptDraft = coach.customSystemPrompt }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "text.alignleft")
                            .foregroundStyle(!coach.hasCustomSystemPrompt ? StrandPalette.textTertiary
                                : (appleHealthColors ? CoachIconColors.color(for: "coach.settings.systemPrompt")
                                                      : StrandPalette.accent))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Coach instructions")
                                .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                            Text(coach.hasCustomSystemPrompt
                                 ? "Customised. Your edited instructions frame every reply."
                                 : "Edit how the coach thinks and talks. Takes effect on your next message.")
                                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: promptExpanded ? "chevron.up" : "chevron.down")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(promptExpanded ? "Collapse coach instructions" : "Edit coach instructions")

                if promptExpanded {
                    TextEditor(text: $promptDraft)
                        .font(SettingsRowFont.title)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 140, maxHeight: 240)
                        .padding(8)
                        .background(StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: CoachRadius.field, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: CoachRadius.field, style: .continuous)
                            .strokeBorder(StrandPalette.hairline, lineWidth: 1))
                        .onChangeCompat(of: promptDraft) { newValue in
                            coach.customSystemPrompt = newValue
                        }
                        .accessibilityLabel("Coach instructions editor")

                    HStack {
                        Spacer()
                        Button {
                            coach.resetSystemPrompt()
                            promptDraft = coach.customSystemPrompt
                        } label: {
                            Label("Reset to default", systemImage: "arrow.uturn.backward")
                                .font(StrandFont.footnote)
                                .labelStyle(.titleAndIcon)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(StrandPalette.accent)
                        .disabled(!coach.hasCustomSystemPrompt)
                        .accessibilityLabel("Reset coach instructions to default")
                    }
                }
            }
        }
    }
}
