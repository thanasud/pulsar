#if os(iOS)
import SwiftUI
import StrandCore
import StrandDesign
import StrandTraining

// The race page (G36): how long, how to pace it, what to eat, the weather and what to do this week. Every word, number
// and order comes from `RacePage` in the shared code, which Android draws too; this file only loads and lays out.
//
// Analysis migration required: no.

struct RacePageView: View {
    @ObservedObject var studio: StudioController
    let plan: StudioPlan
    let goalId: String
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var wearer: ProfileStore
    @State private var page: RacePageModel?
    /// What is still missing for this race, nil without a target time.
    @State private var radar: RadarCard?
    @State private var failed = false
    @State private var weatherBusy = false
    @State private var photoGone = false
    @State private var setup: Setup?
    @State private var opened: Pushed?
    @State private var notice: String?

    private struct Setup: Identifiable { let step: RaceSetupStep; var id: Int { step.rawValue } }
    private enum Pushed: String, Identifiable, Hashable { case shoes, sweat; var id: String { rawValue } }

    /// The plan as stored now, so an answer given here shows without leaving the page.
    private var current: StudioPlan {
        if let a = studio.active, a.id == plan.id { return a }
        return studio.drafts.first { $0.id == plan.id } ?? plan
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let page {
                    StudioPhotoHeader(photo: page.photo, eyebrow: page.subtitle, title: page.title,
                                      figures: page.figures.map { ($0.value, $0.label) }, height: 340)
                        .studioPhotoGone($photoGone)
                    content(page)
                } else if failed {
                    Text(String(localized: "This race could not be read. Go back and open it again.")).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary).padding(16).padding(.top, 120)
                } else {
                    ForgeLinesLoading(lines: 6).forgeCard().padding(16).padding(.top, 120)
                }
            }
        }
        .ignoresSafeArea(edges: .top)
        .background(ForgeColor.canvas.ignoresSafeArea())
        .studioPhotoPage(title: page?.title ?? "", photoGone: photoGone || page == nil)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { edit } }
        .task(id: "\(current.updatedAt)|\(studio.today)") { await load(); await readWeather() }
        // It reads many workouts, so it does not hold up the page.
        .task(id: "\(current.updatedAt)|\(studio.today)|radar") {
            let units = UnitPrefs.resolveDistance(system: UnitPrefs.currentSystem(),
                                                  override: UserDefaults.standard.string(forKey: UnitPrefs.distanceSystemKey) ?? "")
            let read = await TrainingRadarCard.read(plan: current, goalId: goalId, today: studio.today, repo: repo,
                                                    maxHeartRate: Double(wearer.hrMax), weightKg: wearer.weightKg, units: units)
            if !Task.isCancelled { radar = read }
        }
        .sheet(item: $setup, onDismiss: { Task { await load(); await readWeather() } }) { item in
            if let goal = current.goals.goals.first(where: { $0.id == goalId }) {
                RaceSetupView(studio: studio, goal: goal, setup: current.setup, followed: true, step: item.step) { saved, power in
                    let before = current
                    return await studio.saveRace(saved, powerW: power, plan: before, repo: repo).updatedAt > before.updatedAt
                }
            }
        }
        .navigationDestination(item: $opened) { where_ in
            switch where_ {
            case .shoes: RaceShoesView(studio: studio).onDisappear { Task { await load() } }
            case .sweat: RaceSweatView(studio: studio).onDisappear { Task { await load() } }
            }
        }
    }

    private func content(_ page: RacePageModel) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if let notice {
                Label(notice, systemImage: "info.circle").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            }
            ForEach(page.cards) { card in
                if card.kind == .radar { if let radar { TrainingRadarCard(card: radar) } } else { RaceCardView(card: card, onAction: act, onChoice: choose) }
            }
        }
        .padding(16).padding(.top, 8)
        .animation(.easeOut(duration: 0.2), value: page)
    }

    private var edit: some View {
        Button { setup = Setup(step: .course) } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(.body, weight: .bold))
                .foregroundStyle(photoGone || page == nil ? ForgeColor.trainingAccent : ForgeColor.onDarkPhoto)
        }
        .accessibilityLabel(Text(String(localized: "Change race details")))
    }

    // MARK: Reading and answering

    private func load() async {
        let read = await studio.racePage(goalId: goalId, plan: current, repo: repo, weatherBusy: weatherBusy)
        guard !Task.isCancelled else { return }
        page = read
        failed = read == nil
    }

    private func readWeather() async {
        guard !weatherBusy else { return }
        if await RaceWeatherClient.refresh(studio, repo: repo) { await load() }
    }

    private func choose(_ id: String) {
        Task { _ = await studio.chooseStrategy(id, goalId: goalId, plan: current, repo: repo) }
    }

    private func act(_ action: RaceAction) {
        switch action.kind {
        case .setup: setup = Setup(step: action.step.flatMap(RaceSetupStep.init(rawValue:)) ?? .course)
        case .allowWeather, .denyWeather: Task { await allow(action.kind == .allowWeather) }
        case .fetchWeather: Task { await fetch() }
        case .trainingPlace: Task { await place() }
        case .share: if let sheet = page?.sheet { RaceSheetPDF.share(sheet) }
        case .shoes: opened = .shoes
        case .sweat: opened = .sweat
        }
    }

    private func allow(_ on: Bool) async {
        await studio.setWeather(on, repo: repo)
        if on { await fetch() } else { await load() }
    }

    private func fetch() async {
        weatherBusy = true
        await load()
        await RaceWeatherClient.refresh(studio, repo: repo)
        weatherBusy = false
        await load()
    }

    private func place() async {
        if await studio.placeRaceNearTraining(goalId: goalId, plan: current, repo: repo) == nil {
            notice = String(localized: "No recorded route yet. Record one with GPS, or add the race's GPX file.")
        } else {
            notice = nil
            await fetch()
        }
    }
}

/// "Your race in 45 days" on the plan's page and the Training tab: the way to the race page.
struct RaceLineCard: View {
    @ObservedObject var studio: StudioController
    let plan: StudioPlan
    /// Inside another card the line draws no card of its own.
    var bare = false

    var body: some View {
        if let line = studio.raceLine(plan) {
            NavigationLink { RacePageView(studio: studio, plan: plan, goalId: line.id) } label: {
                HStack(spacing: 12) {
                    Image(systemName: line.symbol ?? "flag.checkered")
                        .font(.system(.body, weight: .semibold)).foregroundStyle(ForgeColor.trainingAccent)
                        .frame(width: 28).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.title).font(ForgeFont.rowLabel).foregroundStyle(ForgeColor.text)
                        if let d = line.detail { Text(d).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary).monospacedDigit() }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.system(.footnote, weight: .semibold))
                        .foregroundStyle(ForgeColor.tertiary).accessibilityHidden(true)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
            .modifier(RaceLineSurface(bare: bare))
        }
    }
}

private struct RaceLineSurface: ViewModifier {
    let bare: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if bare { content } else { content.forgeCard() }
    }
}

/// Today's weather for an outdoor session of the followed plan (G27). Nothing without the wearer's yes.
struct TrainingWeatherLine: View {
    @ObservedObject var studio: StudioController
    @EnvironmentObject private var repo: Repository
    @State private var line: RaceLine?

    var body: some View {
        Group {
            if let line {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.title).font(ForgeFont.body).foregroundStyle(ForgeColor.text)
                        if let d = line.detail { Text(d).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: line.symbol ?? "cloud.sun.fill").foregroundStyle(ForgeColor.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .taskEvenWhileEmpty(id: "\(studio.today)|\(studio.active?.updatedAt ?? 0)") {
            line = await studio.trainingWeather(repo: repo)
            if await RaceWeatherClient.refresh(studio, repo: repo) { line = await studio.trainingWeather(repo: repo) }
        }
    }
}
#endif
