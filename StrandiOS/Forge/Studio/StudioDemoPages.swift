#if os(iOS) && DEBUG
import SwiftUI
import StrandTraining

// Screenshots only (DEBUG): `--demo-studio <page>` opens one Studio page over the Training tab once the followed plan
// has loaded, so a photo round needs no taps. Pages: plan, audit, forecast, profile, guided, builder, completion
// (the screen after a guided session), strength (a strength session's editor), triathlon (the plan of one), triathlonRace
// (the race page of one in nine days), and of a plan with a race: race, raceSetup, shoes, sweat and weather (the switch
// in Settings).
//
// Analysis migration required: no. Nothing outside DEBUG changes.

enum StudioDemoPage: String, Identifiable {
    case plan, audit, forecast, profile, guided, builder, completion, strength
    /// The plan of a triathlon and the race page of one; the demo's are written when they are asked for.
    case triathlon, triathlonRace
    case race, raceSetup, shoes, sweat, weather
    var id: String { rawValue }
    /// These pages need a race; the demo's is written when they are asked for.
    var showsRace: Bool { [.race, .raceSetup, .shoes, .sweat, .weather].contains(self) }

    /// Opens once per launch.
    @MainActor private static var opened = false

    @MainActor static var requested: StudioDemoPage? {
        guard !opened else { return nil }
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--demo-studio"), i + 1 < args.count else { return nil }
        opened = true
        return StudioDemoPage(rawValue: args[i + 1])
    }
}

struct StudioDemoPageView: View {
    let page: StudioDemoPage
    @ObservedObject var studio: StudioController
    let limits: PlanLimits
    @EnvironmentObject private var appModel: AppModel
    @EnvironmentObject private var repo: Repository
    @State private var recap: StudioSessionRecap?

    var body: some View {
        if let plan = studio.active {
            switch page {
            case .plan, .triathlon:
                NavigationStack { StudioPlanView(studio: studio, plan: plan, limits: limits) }
                .tint(ForgeColor.trainingAccent)
            case .audit:
                NavigationStack {
                    StudioAuditView(plan: plan, audit: studio.audit(plan, limits: limits),
                                    experience: studio.profile.experience)
                }
                .tint(ForgeColor.trainingAccent)
            case .forecast:
                NavigationStack { StudioForecastPage(studio: studio, plan: plan) }
                .tint(ForgeColor.trainingAccent)
            case .profile:
                NavigationStack {
                    StudioAthleteProfileView(profile: plan.setup.effectiveProfile(studio.profile),
                                             detailed: plan.setup.detailed,
                                             exerciseName: studio.exerciseName, setup: plan.setup)
                }
                .tint(ForgeColor.trainingAccent)
            case .guided:
                let week = studio.currentWeekIndex(of: plan) ?? 0
                if let session = plan.week(week).first(where: { if case .endurance = $0.content { return true }; return false }) {
                    StudioGuidedSessionView(session: session, profile: studio.profile, heartRate: { appModel.bpm })
                }
            case .completion:
                let week = studio.currentWeekIndex(of: plan) ?? 0
                if let session = plan.week(week).first(where: { if case .endurance = $0.content { return true }; return false }) {
                    StudioCompletionView(session: session, seconds: 41 * 60, recap: recap,
                                         tint: StudioKind.tint(session.family).color, onSave: { _ in }, onNotNow: {},
                                         exerciseName: studio.exerciseName)
                        .padding(24)
                        .background(ForgeColor.guidedStage.ignoresSafeArea())
                        .environment(\.colorScheme, .dark)
                        .task { recap = await studio.recap(session, plan: plan, week: week, player: nil, repo: repo) }
                }
            case .strength:
                let strength = (0..<plan.totalWeeks).lazy.flatMap { plan.week($0) }
                    .first { if case .strength = $0.content { return true }; return false }
                if let strength {
                    StudioSessionSheet(session: strength, detailed: plan.setup.detailed, exercises: studio.exercises,
                                       onSave: { _ in }, onRemove: {}, setup: plan.setup)
                }
            case .race, .triathlonRace:
                if let race = studio.leadingRace(plan) {
                    NavigationStack { RacePageView(studio: studio, plan: plan, goalId: race.id) }.tint(ForgeColor.trainingAccent)
                }
            case .raceSetup:
                if let race = studio.leadingRace(plan) {
                    RaceSetupView(studio: studio, goal: race, setup: plan.setup, followed: false) { _, _ in true }
                }
            case .shoes: NavigationStack { RaceShoesView(studio: studio) }.tint(ForgeColor.trainingAccent)
            case .sweat: NavigationStack { RaceSweatView(studio: studio) }.tint(ForgeColor.trainingAccent)
            case .weather: NavigationStack { WeatherSettingsView() }
            case .builder:
                EmptyView()
            }
        }
    }
}
#endif
