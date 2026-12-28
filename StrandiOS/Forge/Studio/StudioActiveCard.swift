#if os(iOS)
import SwiftUI
import StrandDesign
import StrandTraining
import StrandAnalytics

// The followed Studio plan at the top of "Your plans" (ui-brief.md §1): its name and week, the season as a compact
// band with this week lit, and today's sessions with one Start each. Strength starts the routine the plan wrote for
// today (the logger, progression and watch stay as they are); endurance starts the guided session. Tapping the card
// opens the plan.
//
// Analysis migration required: no.

struct StudioActiveCard: View {
    @ObservedObject var studio: StudioController
    let plan: StudioPlan
    let limits: PlanLimits
    /// Today's open strength routines, read by the plans card from the one week the core wrote.
    let todayRoutines: [TrainingRoutine]
    var onStartRoutine: (TrainingRoutine) -> Void = { _ in }
    var onStartRoutineFromSheet: ((TrainingRoutine) -> Void)? = nil
    /// Today's morning advice, for the living plan's offer.
    var advice: MorningAdviceReading? = nil
    @EnvironmentObject private var appModel: AppModel
    @EnvironmentObject private var repo: Repository
    @State private var selected = 0
    @State private var guided: StudioSession?
    /// The plan whose cards are read: until then none shows, so they appear together and not one by one.
    @State private var readPlan: String?

    private var current: Int? { studio.currentWeekIndex(of: plan) }
    /// Today's sessions through the one reader the watch pack uses too (`StudioPlan.sessions(on:)`).
    private var today: [StudioSession] { plan.sessions(on: studio.today) }

    var body: some View {
        // One card for the plan (its photo edge to edge, the season, today), then "Your week" and any offer as
        // cards of their own beside it, never inside it.
        VStack(alignment: .leading, spacing: 12) {
            planCard
            if readPlan == plan.id {
                if let behind = studio.weekBehind { yourWeek(behind) }
                if let lighter = studio.lighterWeek {
                    StudioOfferCard(offer: lighter.offer, before: nil, exerciseName: studio.exerciseName,
                                    onTake: { Task { await studio.answerLighter(lighter, take: true, plan: plan, limits: limits,
                                                                                repo: repo) } },
                                    onKeep: { Task { await studio.answerLighter(lighter, take: false, plan: plan,
                                                                                limits: limits, repo: repo) } })
                        .transition(.opacity)
                }
                if let offer = studio.morningOffer(for: plan, advice: advice,
                                                   illness: TrainingGuidancePrefs.illnessRaised) {
                    StudioOfferCard(offer: offer, before: today.first { offer.changes[offer.day]?.contains($0) != true },
                                    exerciseName: studio.exerciseName,
                                    onTake: { Task { await studio.take(offer, plan: plan, limits: limits, repo: repo) } },
                                    onKeep: { studio.keep(offer) })
                        .transition(.opacity)
                }
                if let offer = studio.missedOffer(for: plan, advice: advice, illness: TrainingGuidancePrefs.illnessRaised) {
                    StudioOfferCard(offer: offer, before: nil, exerciseName: studio.exerciseName,
                                    onTake: { Task { await studio.take(offer, plan: plan, limits: limits, repo: repo) } },
                                    onKeep: { studio.keep(offer) })
                        .transition(.opacity)
                }
                ForEach(studio.answerOffers(for: plan)) { offer in
                    StudioOfferCard(offer: offer, before: offer.changes[offer.day] == nil ? nil
                                        : today.first { offer.changes[offer.day]?.contains($0) != true },
                                    exerciseName: studio.exerciseName,
                                    onTake: { Task { await studio.take(offer, plan: plan, limits: limits, repo: repo) } },
                                    onKeep: { studio.keep(offer) })
                        .transition(.opacity)
                }
            }
        }
        .onAppear { selected = current ?? 0 }
        .task(id: "\(plan.id)|\(plan.updatedAt)|\(studio.today)") {
            await studio.loadWeekBehind(plan, repo: repo)
            await studio.loadLighterWeek(plan, repo: repo)
            await studio.loadFeedback(repo: repo)
            await studio.loadAppSignals(repo: repo)
            await studio.loadMissed(plan, repo: repo)
            readPlan = plan.id
            // "Your week" opens at 17:00 on the week's last day (`StudioWeekRecap.showing`): a tab already open then
            // reads it again at that moment instead of waiting for the next day.
            guard let opens = Calendar.current.date(bySettingHour: 17, minute: 0, second: 0, of: Date()),
                  opens > Date() else { return }
            try? await Task.sleep(for: .seconds(opens.timeIntervalSinceNow + 1))
            guard !Task.isCancelled else { return }
            await studio.loadWeekBehind(plan, repo: repo)
        }
        .fullScreenCover(item: $guided) { session in
            StudioGuidedSessionView(session: session, profile: plan.setup.effectiveProfile(studio.profile), heartRate: { appModel.bpm },
                                    recap: { player in await studio.recap(session, plan: plan, player: player, repo: repo) },
                                    onFinish: { finish in
                                        Task { await studio.recordGuided(session, plan: plan, finish: finish, repo: repo) }
                                    },
                                    exerciseName: studio.exerciseName)
        }
    }

    /// The plan: its photo with name and week (the way into the plan), the season as a compact band with this week
    /// lit, and today's sessions with one Start each.
    private var planCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            NavigationLink {
                StudioPlanView(studio: studio, plan: plan, limits: limits, todayRoutines: todayRoutines,
                               onStartRoutine: onStartRoutineFromSheet)
            } label: { header }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 16) {
                if plan.firstSteps != nil, let current {
                    Text(StudioFirstText.week(current + 1)).font(ForgeFont.body).foregroundStyle(ForgeColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                StudioSeasonBand(weeks: StudioSeasonWeek.weeks(of: plan), currentWeek: current,
                                 eventWeek: plan.goals.anchorEvent(today: studio.today)?.dueDay.flatMap(plan.weekIndex(of:)),
                                 selected: $selected, compact: true)
                    .forgeKeepsSideSwipe()
                if today.isEmpty {
                    Label {
                        Text(nextLine).font(ForgeFont.body).foregroundStyle(ForgeColor.text)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "calendar").foregroundStyle(ForgeColor.trainingAccent)
                    }
                } else {
                    ForEach(today) { session in todayRow(session) }
                }
                choices
                TrainingWeatherLine(studio: studio)
                RaceLineCard(studio: studio, plan: plan, bare: true)
            }
            .padding(16)
        }
        .forgeCard(radius: ForgeRadius.card, padding: 0)
    }

    /// "Your week", with the weekly question and the review's smaller week (`StudioYourWeekCard`).
    private func yourWeek(_ behind: StudioController.WeekBehind) -> some View {
        StudioYourWeekCard(
            behind: behind, answered: studio.weekAnswered, pace: studio.weekPace, motive: studio.weekMotive,
            onAnswer: { answer in Task { await studio.answerWeek(behind, answer, plan: plan, repo: repo) } },
            onTakeAnswer: { offer in
                Task {
                    await studio.take(offer, plan: plan, limits: limits, repo: repo)
                    await studio.answer(behind, take: false, plan: plan, limits: limits, repo: repo)
                }
            },
            onKeepAnswer: { offer in
                studio.keep(offer)
                Task { await studio.answer(behind, take: false, plan: plan, limits: limits, repo: repo) }
            },
            onTakeSmaller: { Task { await studio.answer(behind, take: true, plan: plan, limits: limits, repo: repo) } },
            onClose: { Task { await studio.answer(behind, take: false, plan: plan, limits: limits, repo: repo) } })
        .transition(.opacity)
    }

    /// The plan's photo with its name and week on it: the card's way into the plan.
    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            GoalHeroImage(name: plan.goals.goals.first.map(StudioGoalText.photo) ?? "goalPhoto_fitness")
            LinearGradient(stops: [.init(color: .black.opacity(0), location: 0.3),
                                   .init(color: .black.opacity(0.75), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(StudioPlanText.title(plan))
                        .font(.system(.title2, design: .rounded, weight: .bold))
                        .foregroundStyle(ForgeColor.onDarkPhoto)
                        .lineLimit(2)
                    Text(current.map(weekLine) ?? String(localized: "Starts \(StudioDateText.dayOfMonth(plan.startDay))"))
                        .font(.system(.footnote, weight: .semibold))
                        .foregroundStyle(ForgeColor.onDarkPhotoSecondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(.footnote, weight: .bold))
                    .foregroundStyle(ForgeColor.onDarkPhoto)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(.white.opacity(0.2)))
                    .accessibilityHidden(true)
            }
            .padding(16)
        }
        .frame(height: 200)
        .frame(maxWidth: .infinity)
        .clipped()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func weekLine(_ index: Int) -> String {
        // The first four weeks name no training phase: a newcomer reads the week and what counts in it.
        let phase = plan.firstSteps != nil ? nil : plan.phase(ofWeek: index).map { StudioPhaseText.name($0.phase) }
        let week = String(localized: "Week \(index + 1) of \(plan.totalWeeks)")
        return phase.map { "\(week) · \($0)" } ?? week
    }

    /// What comes next: the first session after today, from this week or the next, or from the first week while
    /// the plan has not started yet.
    private var nextLine: String {
        guard let next = plan.nextSession(after: studio.today) else { return String(localized: "Nothing planned today.") }
        if current == nil {
            return String(localized: "First: \(StudioSessionText.title(next.session)), \(StudioDateText.weekday(next.day)) \(StudioDateText.dayOfMonth(next.day))")
        }
        return String(localized: "Nothing today. Next: \(StudioSessionText.title(next.session)), \(StudioDateText.weekday(next.day)).")
    }

    /// "Not feeling it?" (round-2 plan B.2.7): up to two later sessions of this week to do today instead, each one tap.
    @ViewBuilder private var choices: some View {
        let offers = today.isEmpty ? [] : studio.todayChoices(for: plan, advice: advice)
        if !offers.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(String(localized: "Not feeling it? Pick another one this week:"))
                    .font(ForgeFont.caption)
                    .foregroundStyle(ForgeColor.secondary)
                ForEach(offers) { offer in
                    if let chosen = offer.changes[offer.day]?.first(where: { $0.id == offer.values["session"] }) {
                        Button {
                            Task { await studio.take(offer, plan: plan, limits: limits, repo: repo) }
                        } label: {
                            HStack(spacing: 8) {
                                StudioSessionCard(session: chosen, exerciseName: studio.exerciseName, compact: true)
                                Image(systemName: "arrow.uturn.left")
                                    .font(.system(.footnote, weight: .semibold))
                                    .foregroundStyle(ForgeColor.tertiary)
                                    .accessibilityHidden(true)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(String(localized: "Do \(StudioSessionText.title(chosen)) today instead")))
                    }
                }
            }
        }
    }

    private func todayRow(_ session: StudioSession) -> some View {
        HStack(spacing: 12) {
            StudioSessionCard(session: session, exerciseName: studio.exerciseName, compact: true)
            if let start = startAction(session) {
                Button(action: start) {
                    Image(systemName: "play.fill")
                        .font(.system(.body, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(StudioKind.tint(session.family).color))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(String(localized: "Start \(StudioSessionText.title(session))")))
            }
        }
    }

    private func startAction(_ session: StudioSession) -> (() -> Void)? {
        switch session.content {
        case .endurance: return { guided = session }
        case .strength:
            // This session's own routine of this week, never the day's first: two strength sessions on one day each
            // start theirs, and a missing routine shows no start rather than a wrong one.
            guard let week = current,
                  let routine = StudioMaterialize.routine(of: session, planId: plan.id, week: week,
                                                          among: todayRoutines) else { return nil }
            return { onStartRoutine(routine) }
        default: return nil
        }
    }
}
#endif
