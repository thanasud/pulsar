#if os(iOS)
import SwiftUI
import StrandAnalytics
import StrandCore
import StrandDesign
import StrandTraining

// The Training Studio and the race as pages of their own (navigation round 2026-12-23): from Training's list and the
// search, where both could only be reached through the followed plan's card. With a plan each shows what is there; without
// one it says what it is for and leads into the builder.
//
// Analysis migration required: no.

struct StudioHomePage: View {
    enum Kind { case studio, race }
    let kind: Kind
    let onAsk: (String) -> Void

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var wearer: ProfileStore
    @EnvironmentObject private var session: ActiveSessionController
    @AppStorage(CoachFeaturePrefs.enabledKey) private var coachFeatureEnabled = false
    @StateObject private var studio = StudioController()
    @State private var choosing = false
    @State private var picked: StudioStartChoice?
    @State private var building: StudioBuildRequest?
    @State private var photoGone = false

    private var safety: TrainingSafety.Constraints { repo.trainingGuidance?.safety ?? TrainingSafety.Constraints() }
    private var limits: PlanLimits { PlanSafety.limits(safety) }

    var body: some View {
        page
            .task(id: repo.refreshSeq) {
                if repo.trainingGuidance == nil { await repo.refreshTrainingGuidance() }
                await studio.load(repo: repo)
                await studio.loadAgeLess(repo: repo, age: wearer.exactAge, sexValue: wearer.sex)
            }
            .sheet(isPresented: $choosing, onDismiss: openPicked) {
                StudioStartSheet(hasCoach: coachFeatureEnabled, offerWalk: false, offerRun: false, offerSingle: false) {
                    picked = $0
                    choosing = false
                }
            }
            .sheet(item: $building) { request in
                StudioBuilderView(studio: studio, limits: limits, system: request.system, quick: request.quick,
                                  fromRace: request.race)
                    .environmentObject(repo)
            }
    }

    @ViewBuilder private var page: some View {
        if let plan = studio.active, kind == .studio {
            StudioPlanView(studio: studio, plan: plan, limits: limits, todayRoutines: studio.todayRoutines,
                           onStartRoutine: { session.requestStrength(routines: [$0], closingSheet: true) })
        } else if let plan = studio.active, let race = studio.shownRace(plan) {
            RacePageView(studio: studio, plan: plan, goalId: race.id)
        } else {
            start
        }
    }

    private var title: String { AppPages.title(kind == .studio ? .trainingStudio : .race) }

    private var start: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StudioPhotoHeader(photo: kind == .studio ? "studioPhoto_hybrid" : "studioPhoto_race", title: title, height: 340)
                    .studioPhotoGone($photoGone)
                VStack(alignment: .leading, spacing: 16) {
                    if studio.loaded { offer } else { ForgeLinesLoading(lines: 3).forgeCard() }
                }
                .padding(16)
                .padding(.top, 8)
            }
        }
        .ignoresSafeArea(edges: .top)
        .background(ForgeColor.canvas.ignoresSafeArea())
        .studioPhotoPage(title: title, photoGone: photoGone)
        .tint(ForgeColor.trainingAccent)
    }

    @ViewBuilder private var offer: some View {
        Text(kind == .studio
             ? String(localized: "One plan for all your training, fitted to your goals and your week.")
             : String(localized: "Put a race into your training plan. This page then shows what time you can reach, how to pace it, what to eat and what weather to expect."))
            .font(ForgeFont.body).foregroundStyle(ForgeColor.text)
            .fixedSize(horizontal: false, vertical: true)
        if safety.stop {
            // The safety layer has stopped training: its own note says why, and nothing new is offered.
            TrainingSafetyNotes(constraints: safety)
        } else {
            if studio.active != nil {
                Text(String(localized: "Your current plan has no race. It stays as it is until you start a new one."))
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                if kind == .studio { choosing = true } else { building = StudioBuildRequest(system: nil, race: true) }
            } label: {
                Text(kind == .studio ? TrainingFlagshipText.newPlan : String(localized: "Plan a race"))
                    .font(.system(.headline)).foregroundStyle(ForgeColor.onTrainingAccent)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Capsule().fill(ForgeColor.trainingAccent))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        if kind == .studio {
            StudioDraftRows(studio: studio, limits: limits, onAsk: coachFeatureEnabled ? onAsk : nil)
        }
    }

    /// The chooser closes first, then the builder or the coach opens: two sheets never stack.
    private func openPicked() {
        guard let choice = picked else { return }
        picked = nil
        switch choice {
        case .compose: building = StudioBuildRequest(system: nil)
        case .quick: building = StudioBuildRequest(system: nil, quick: true)
        case .system(let system): building = StudioBuildRequest(system: system)
        case .coach: onAsk(StudioCoachTexts.build)
        case .importText(let text): onAsk(StudioCoachTexts.importing(text))
        case .strength, .walk, .run: break   // not offered here (`offerSingle`)
        }
    }
}

/// The coach's two Studio requests, one wording for every place that starts a plan.
enum StudioCoachTexts {
    static var build: String {
        String(localized: "Let us build a new training plan in the Training Studio together. Look at my data first and only ask me what you cannot find there.")
    }
    static func importing(_ text: String) -> String {
        String(localized: "Import this training plan into the Training Studio as a draft:") + "\n\n" + text
    }
}

/// Plans kept as drafts, each a row into its review.
struct StudioDraftRows: View {
    @ObservedObject var studio: StudioController
    let limits: PlanLimits
    var onAsk: ((String) -> Void)?

    var body: some View {
        ForEach(studio.drafts) { draft in
            NavigationLink {
                StudioDraftReview(studio: studio, plan: draft, limits: limits, onAsk: onAsk)
            } label: {
                HStack(spacing: 12) {
                    ForgeSymbolTile(symbol: draft.origin == .coach || draft.origin == .imported ? "sparkles" : "doc.text",
                                    tint: ForgeColor.tabTint(.training), size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(StudioPlanText.title(draft)).font(.system(.callout, weight: .semibold)).foregroundStyle(ForgeColor.text)
                        Text(StudioOriginText.line(draft.origin)).font(ForgeFont.caption)
                            .foregroundStyle(ForgeColor.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.system(.footnote, weight: .semibold))
                        .foregroundStyle(ForgeColor.tertiary).accessibilityHidden(true)
                }
                .padding(.horizontal, 16).frame(minHeight: 56)
                .background(ForgeCardSurface(radius: ForgeRadius.card))
            }
            .buttonStyle(.plain)
        }
    }
}
#endif
