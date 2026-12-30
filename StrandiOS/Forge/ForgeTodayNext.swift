#if os(iOS)
import SwiftUI
import StrandCore
import StrandDesign
import StrandTraining

// "Next" on Today (13.5.0, Today design A): today's planned session, the strap when it needs a charge or is not
// connected, and tonight's bedtime with the alarm.
//
// Analysis migration required: no. Reads only.

/// The page gives the margins. Tonight's row is always there, so the section never stands empty.
struct ForgeTodayNext: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var session: ActiveSessionController
    @EnvironmentObject private var router: NavRouter
    @ObservedObject private var plan = CoachPlanStore.shared
    /// Today's planned routine that no workout of today was run from.
    @State private var routine: TrainingRoutine?
    /// Told by the leaf that watches the strap, so a heartbeat never redraws this section.
    @State private var strapNeeded = false
    /// The bedtime of a running time zone plan, which the trip card above names; this row says the same one.
    @State private var tripBedMinute: Int?

    init() {}

    /// Rest and easy days keep the hard session off this card. Bedtime and the strap stay.
    private var holdTheHardSession: Bool {
        let stance = repo.trainingGuidance?.advice.stance
        return stance == .rest || stance == .easy
    }

    /// The coach's agreed session of today, while no routine stands for it. A logged one is completed and leaves.
    private var coachSession: PlanProposal? {
        plan.proposals(forDay: Repository.localDayKey(Date()))
            .first { $0.status.isCommitment && $0.status != .completed && $0.intent != .rest }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            ForgeSectionTitle(title: "Next")
            VStack(spacing: 0) {
                // A rest or easy day does not offer the hard session beside advice that says to wait.
                if !holdTheHardSession, let routine {
                    sessionRow(title: routine.title, detail: String(localized: "\(routine.exercises.count) exercises")) {
                        session.requestStrength(routines: [routine])
                    }
                    ForgeTodayDivider()
                } else if !holdTheHardSession, let proposal = coachSession {
                    sessionRow(title: WorkoutSource.localizedDisplaySport(proposal.sport),
                               detail: proposal.durationMin.map { String(localized: "From your coach, \($0) min") }
                                   ?? String(localized: "From your coach")) { start(proposal) }
                    ForgeTodayDivider()
                }
                if strapNeeded {
                    ForgeTodayStrapRow()
                    ForgeTodayDivider()
                }
                bedRow
            }
            .forgeCard(radius: ForgeRadius.card, padding: 0)
        }
        .background(ForgeTodayStrapWatch(needed: $strapNeeded))
        .task(id: repo.reloadKey(.strength, .workouts, .profile)) { await load() }
        .task(id: repo.refreshSeq) { await loadTrip() }
    }

    private func loadTrip() async {
        guard let store = await repo.storeHandle() else { return }
        let now = Date()
        let card = await JetLagBook(store: store).card(reader: repo.storeReader(store), today: Repository.localDayKey(now),
                                                       now: Int(now.timeIntervalSince1970),
                                                       caffeineLeadMinutes: JetLagWatch.caffeineLeadMinutes)
        tripBedMinute = card?.day.bedMinute
    }

    private func load() async {
        let day = Repository.localDayKey(Date())
        async let planRead = repo.nativeTrainingPlan()
        async let workoutsRead = repo.nativeWorkouts(days: 2)
        let (training, workouts) = await (planRead, workoutsRead)
        var skipped: Set<UUID> = []
        if let store = await repo.storeHandle() { skipped = await PlanSkipping.skipped(store: store, day: day) }
        guard !Task.isCancelled else { return }
        let planned = TrainingHubModel.routines(in: training, on: Date())
        let open = Set(PlannedToday.openRoutineIds(planned.map(\.id), day: day, workouts: workouts))
        routine = planned.first { open.contains($0.id) && !skipped.contains($0.id) }
    }

    private func start(_ proposal: PlanProposal) {
        if proposal.sportFamily == .strength || PlanProposal.inferredFamily(sport: proposal.sport) == .strength {
            session.chooseStrengthStart()
        } else {
            session.requestCardio(sport: proposal.sport, targetZone: proposal.zone)
        }
    }

    private func sessionRow(title: String, detail: String, start: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            ForgeTodayRowLead(symbol: "dumbbell.fill", tint: ForgeColor.secondary, title: title, detail: detail)
            Spacer(minLength: 4)
            Button(action: start) { ForgeTodayButtonLabel(title: String(localized: "Start"), prominent: true) }
                .buttonStyle(.plain)
                .fixedSize()
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private var bedRow: some View {
        NextAlarmMoment { fire, now in
            let bed = ForgeToday.plannedBedtime(now: now)
            Button { router.openAlarms() } label: {
                HStack(spacing: 12) {
                    // The page it opens comes first, the bedtime that follows from it below (13.8.0).
                    ForgeTodayRowLead(
                        symbol: "alarm", tint: ForgeColor.secondary,
                        title: fire.map { String(localized: "Alarm \(NextStrapAlarm.Style.app.format($0))") }
                            ?? String(localized: "Alarm off"),
                        detail: tripBedMinute.map { String(localized: "Bed around \(JetLagText.clock($0))") }
                            ?? bed.map { String(localized: "Bed around \(NextStrapAlarm.Style.app.format($0))") }
                            ?? String(localized: "Set a wake time to plan the night."))
                    Spacer(minLength: 4)
                    ForgeTodayChevron()
                }
                .frame(minHeight: 44)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

private struct ForgeTodayChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(.footnote, weight: .semibold))
            .foregroundStyle(ForgeColor.tertiary)
            .accessibilityHidden(true)
    }
}

/// Whether the strap has something to say: not connected, or `needsAttention` off the charger.
private struct ForgeTodayStrapWatch: View {
    @Binding var needed: Bool
    @EnvironmentObject private var live: LiveState

    var body: some View {
        let state = DashboardBatteryButton.state(live)
        let yes: Bool
        switch state {
        case .charge(_, true, _), .pending: yes = false
        default: yes = state.needsAttention(hoursRemaining: live.batteryEstimate?.hoursRemaining)
        }
        return Color.clear
            .onAppear { needed = yes }
            .onChangeCompat(of: yes) { needed = $0 }
    }
}

private struct ForgeTodayStrapRow: View {
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var router: NavRouter

    var body: some View {
        Button { router.openDevices() } label: {
            HStack(spacing: 12) {
                if case .charge(let percent, _, _) = DashboardBatteryButton.state(live) {
                    ForgeTodayRowLead(symbol: "battery.25percent", tint: StrandPalette.metricAmber,
                                      title: String(localized: "Charge the strap"),
                                      // Without an estimate only the level is known, and it stands beside this.
                                      detail: live.batteryEstimate == nil ? nil
                                          : String(localized: "Not enough for the night"))
                    Spacer(minLength: 4)
                    Text(verbatim: StrapBatteryCopy.percentText(percent))
                        .font(ForgeFont.rowLabel).monospacedDigit()
                        .foregroundStyle(StrandPalette.metricAmber)
                } else {
                    ForgeTodayRowLead(symbol: "antenna.radiowaves.left.and.right.slash", tint: StrandPalette.metricAmber,
                                      title: String(localized: "Strap not connected"), detail: nil)
                    Spacer(minLength: 4)
                    ForgeTodayChevron()
                }
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
#endif
