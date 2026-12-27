#if os(iOS)
import SwiftUI
import StrandDesign
import StrandCore
import StrandTraining

// Train first, plan afterwards (`StudioFirstSteps`): the sheet with three questions and the one workout they give, and
// the cards that stand on the Training tab until there is a plan: the workout waiting, the question for the days once it
// is done, and what the wearer can do after four weeks. Every word and rule is shared with Android
// (`StudioFirstText`, `StudioController+FirstSteps`, `CoreStudioFirst`).
//
// Analysis migration required: no.

// MARK: - The sheet

struct StudioFirstWorkoutSheet: View {
    @ObservedObject var studio: StudioController
    let limits: PlanLimits
    /// The workout was accepted: the sheet closes itself, then the caller takes the plan up and starts it.
    let onStart: (StudioPlan) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var wish: StudioFirstSteps.Wish?
    @State private var minutes = 30
    @State private var place = PlanIntent.Place.gym
    @State private var plan: StudioPlan?
    @State private var searching = false
    @State private var nothing = false

    private var session: StudioSession? { plan?.sessions(on: studio.today).first }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let session { found(session) } else { questions }
                }
                .padding(16)
            }
            .safeAreaInset(edge: .bottom) { footer }
            .background(ForgeColor.canvas.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { dismiss() }
                }
            }
        }
        .tint(ForgeColor.trainingAccent)
        .sensoryFeedback(.selection, trigger: wish)
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(.title2, design: .rounded, weight: .bold)).foregroundStyle(ForgeColor.text)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Questions

    private var questions: some View {
        Group {
            VStack(alignment: .leading, spacing: 12) {
                heading(StudioFirstText.whatQuestion)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : 2),
                          spacing: 12) {
                    ForEach(StudioFirstSteps.Wish.allCases, id: \.self) { tile($0) }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                heading(StudioFirstText.timeQuestion)
                Picker(StudioFirstText.timeQuestion, selection: $minutes) {
                    ForEach(StudioFirstSteps.minuteOptions, id: \.self) { Text(String(localized: "\($0) min")).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            if wish?.asksPlace == true {
                VStack(alignment: .leading, spacing: 12) {
                    heading(StudioFirstText.placeQuestion)
                    Picker(StudioFirstText.placeQuestion, selection: $place) {
                        ForEach(StudioFirstText.places, id: \.self) { Text(StudioFirstText.place($0)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                .transition(.opacity)
            }
            if nothing {
                Text(StudioFirstText.nothing).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func tile(_ w: StudioFirstSteps.Wish) -> some View {
        let chosen = wish == w
        let shape = RoundedRectangle(cornerRadius: ForgeRadius.card, style: .continuous)
        return Button {
            withAnimation(reduceMotion ? nil : .snappy) { wish = w; nothing = false }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: StudioFirstText.symbol(w)).font(.system(.title2, weight: .semibold))
                    .foregroundStyle(StudioKind.tint(StudioFirstText.family(w)).color)
                    .frame(height: 28)
                    .accessibilityHidden(true)
                Text(StudioFirstText.wish(w)).font(.system(.headline)).foregroundStyle(ForgeColor.text)
                Text(StudioFirstText.wishLine(w)).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(16)
            .background(ForgeCardSurface(radius: ForgeRadius.card))
            .overlay(shape.strokeBorder(ForgeColor.trainingAccent, lineWidth: chosen ? 2 : 0))
            .contentShape(shape)
        }
        .buttonStyle(StudioPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    // MARK: The workout

    private func found(_ session: StudioSession) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            heading(StudioFirstText.yourWorkout)
            StudioSessionCard(session: session, exerciseName: studio.exerciseName)
            Text(StudioFirstText.hint(session)).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .transition(.opacity)
    }

    private var footer: some View {
        VStack(spacing: 4) {
            if let plan {
                StudioFirstButton(title: StudioFirstText.start, symbol: "play.fill") { onStart(plan); dismiss() }
                Button(StudioFirstText.change) {
                    withAnimation(reduceMotion ? nil : .snappy) { self.plan = nil }
                }
                .font(.system(.subheadline, weight: .semibold)).frame(minHeight: 44)
            } else {
                StudioFirstButton(title: StudioFirstText.show, busy: searching) { Task { await search() } }
                    .disabled(wish == nil || searching)
                    .opacity(wish == nil ? 0.5 : 1)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(ForgeColor.canvas)
    }

    private func search() async {
        guard let wish else { return }
        searching = true
        defer { searching = false }
        let steps = StudioFirstSteps(wish: wish, minutes: minutes, place: wish.asksPlace ? place : .outside,
                                     startedOn: studio.today)
        let found = await studio.firstWorkout(steps, weekStart: .stored(), limits: limits,
                                              equipmentProfiles: UserDefaults.standard.string(forKey: EquipmentProfiles.settingsKey),
                                              painReports: UserDefaults.standard.string(forKey: ExerciseSwap.settingsKey))
        withAnimation(reduceMotion ? nil : .snappy) { plan = found; nothing = found == nil }
    }
}

/// Training's one strong button, as on the first-plan card.
struct StudioFirstButton: View {
    let title: String
    var symbol: String? = nil
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy { ProgressView().tint(ForgeColor.onTrainingAccent) }
                else if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
                Text(title)
            }
            .font(.system(.headline)).foregroundStyle(ForgeColor.onTrainingAccent)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Capsule().fill(ForgeColor.trainingAccent))
        }
        .buttonStyle(StudioPressStyle())
    }
}

// MARK: - The cards on the Training tab

/// The card a followed first plan shows instead of the plan's own: the workout waiting, the question for the days, or
/// the look back. In the four weeks themselves the plan's own card stands.
struct StudioFirstCard: View {
    @ObservedObject var studio: StudioController
    let plan: StudioPlan
    let state: StudioFirstState
    let limits: PlanLimits
    var onStart: () -> Void
    /// The quick builder, filled with what the four weeks were.
    var onGoOn: () -> Void
    @EnvironmentObject private var repo: Repository
    @State private var days: Set<TrainingWeekday> = []
    @State private var working = false
    @State private var nothing = false

    /// Whether this card stands for the plan; in the four weeks the plan's own card does.
    static func stands(_ state: StudioFirstState?, for plan: StudioPlan) -> Bool {
        guard let state, state.planId == plan.id else { return false }
        switch state.standing {
        case .workout, .askDays, .through: return true
        case .lapsed, .week: return false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch state.standing {
            case .workout: waiting
            case .askDays: askDays
            case .through: through
            case .lapsed, .week: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard(radius: ForgeRadius.card, padding: 16)
        .disabled(working)
        .sensoryFeedback(.selection, trigger: days)
    }

    private func words(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(.title3, weight: .bold)).foregroundStyle(ForgeColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(body).font(.system(.subheadline)).foregroundStyle(ForgeColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func quiet(_ title: String) -> some View {
        Button(title) { Task { await studio.rest(plan, repo: repo) } }
            .font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.trainingAccent)
            .frame(maxWidth: .infinity, minHeight: 44).buttonStyle(.plain)
    }

    @ViewBuilder private var waiting: some View {
        words(StudioFirstText.planWorkout, StudioFirstText.waiting)
        if let session = plan.phases.first?.template.first {
            StudioSessionCard(session: session, exerciseName: studio.exerciseName)
        }
        VStack(spacing: 4) {
            StudioFirstButton(title: StudioFirstText.start, symbol: "play.fill", action: onStart)
            quiet(StudioFirstText.notNow)
        }
    }

    @ViewBuilder private var askDays: some View {
        words(StudioFirstText.daysTitle, StudioFirstText.daysBody)
        HStack(spacing: 6) {
            ForEach(StudioWeekCardLogic.order(.stored()), id: \.self) { day in
                let on = days.contains(day)
                Button {
                    if on { days.remove(day) } else if days.count < StudioFirstSteps.dayRange.upperBound { days.insert(day) }
                } label: {
                    Text(StudioWeekdayText.short(day)).font(.system(.footnote, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(on ? ForgeColor.onTrainingAccent : ForgeColor.text)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Capsule().fill(on ? ForgeColor.trainingAccent : ForgeColor.fill))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(StudioWeekdayText.name(day))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .onAppear {
            if days.isEmpty { days = Set(StudioFirstSteps.suggestedDays(today: studio.today, count: 3)) }
        }
        if nothing {
            Text(StudioFirstText.nothing).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        VStack(spacing: 4) {
            StudioFirstButton(title: StudioFirstText.daysStart, busy: working) { Task { await make() } }
                .disabled(days.isEmpty).opacity(days.isEmpty ? 0.5 : 1)
            quiet(StudioFirstText.notNow)
        }
    }

    @ViewBuilder private var through: some View {
        words(StudioFirstText.throughTitle, state.gains.isEmpty ? StudioFirstText.throughNothing : StudioFirstText.throughBody)
        if !state.gains.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(state.gains.enumerated()), id: \.offset) { _, gain in
                    Label {
                        Text(StudioFirstText.gain(gain)).font(.system(.body, weight: .semibold)).foregroundStyle(ForgeColor.text)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: StudioFirstText.gainSymbol(gain)).foregroundStyle(ForgeColor.trainingAccent)
                            .frame(width: 24)
                    }
                }
            }
        }
        VStack(spacing: 4) {
            StudioFirstButton(title: StudioFirstText.goOn, action: onGoOn)
            quiet(StudioFirstText.enough)
        }
    }

    private func make() async {
        working = true
        defer { working = false }
        let made = await studio.startFourWeeks(after: plan, days: days, weekStart: .stored(), limits: limits,
                                               equipmentProfiles: UserDefaults.standard.string(forKey: EquipmentProfiles.settingsKey),
                                               painReports: UserDefaults.standard.string(forKey: ExerciseSwap.settingsKey),
                                               repo: repo)
        nothing = !made
    }
}
#endif
