#if os(iOS)
import SwiftUI
import StrandCore
import StrandDesign
import StrandTraining

// One session opened from the week board (ui-brief.md §4): its day, its length and its content in the editor of its
// kind. Done hands the edited session back; the plan page writes it as that week's override and the validator judges
// it like any other change. Remove leaves a rest day.
//
// Analysis migration required: no.

struct StudioSessionSheet: View {
    @State var session: StudioSession
    let detailed: Bool
    let exercises: [TrainingExercise]
    var onSave: (StudioSession) -> Void
    var onRemove: () -> Void
    var onStart: ((StudioSession) -> Void)? = nil
    /// Starts this strength session's routine in the logger; nil when it has none open today.
    var onStartStrength: (() -> Void)? = nil
    /// The plan's setup, for swaps; nil offers none.
    var setup: StudioSetup? = nil
    /// A swap for every week of the plan.
    var onSwapWholePlan: ((StudioExercise, StudioSwapChoice) -> Void)? = nil
    var onRate: ((String, Bool) -> Void)? = nil
    /// The session's one nutrition line (round-2 plan C.P3.4), nil when none applies.
    var nutrition: StudioNutrition.SessionLine? = nil
    /// The thresholds the other rides aim at and a file of this session is written with (`SessionFileSheet`); nil offers
    /// neither.
    var profile: AthleteProfile? = nil
    @State private var filesOpen = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content
                .scrollContentBackground(.hidden)
                .background(ForgeColor.canvas.ignoresSafeArea())
                // The photo carries the title; the bar keeps only Cancel and Done.
                .navigationTitle(isEditor ? "" : StudioSessionText.title(session))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(String(localized: "Cancel")) { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "Done")) { onSave(session); dismiss() }
                            .fontWeight(.semibold)
                    }
                }
                .safeAreaInset(edge: .bottom) { actions }
        }
        .sheet(isPresented: $filesOpen) {
            SessionFileSheet(session: session, profile: profile, poolLengthM: setup?.poolLengthM ?? 25)
        }
        // Training's one control colour, as on the Training page; the kinds keep their colours for data.
        .tint(ForgeColor.trainingAccent)
    }

    @ViewBuilder private var content: some View {
        switch session.content {
        case .strength:
            StudioStrengthEditor(session: $session, detailed: detailed, exercises: exercises, setup: setup,
                                 onSwapWholePlan: onSwapWholePlan, onRate: onRate, top: AnyView(header))
        case .endurance:
            StudioEnduranceEditor(session: $session, detailed: detailed, top: AnyView(header))
        case .mobility(let drills):
            List {
                Section { dayAndLength }
                if session.reasons.contains(.balance) {
                    Section {
                        Label(String(localized: "Stand next to a counter or a sturdy chair."), systemImage: "hand.raised.fill")
                            .foregroundStyle(ForgeColor.text)
                        Text(String(localized: "Recommended by the WHO for people over 65."))
                            .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    }
                }
                Section(String(localized: "Drills")) {
                    ForEach(Array(drills.enumerated()), id: \.offset) { _, drill in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(StudioDrillText.name(drill, exerciseName: exerciseName))
                                if let cue = drill.cue.flatMap(StudioBalanceText.cue) {
                                    Text(cue).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                                }
                            }
                            Spacer()
                            Text(StudioDrillText.dose(drill)).foregroundStyle(ForgeColor.secondary).monospacedDigit()
                        }
                    }
                    .onDelete { offsets in
                        var copy = drills
                        copy.remove(atOffsets: offsets)
                        session.content = .mobility(copy)
                    }
                }
            }
        default:
            List { Section { dayAndLength } }
        }
    }

    /// The session's photo with its title and figures, then day and length, at the head of the kind's editor
    /// (design round 2026-12-11).
    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            StudioPhotoHeader(photo: StudioKind.photo(session.family),
                              eyebrow: StudioWeekdayText.name(session.weekday),
                              title: StudioSessionText.title(session),
                              figures: figures, height: 210)
                .clipShape(RoundedRectangle(cornerRadius: ForgeRadius.card, style: .continuous))
            details
                .padding(.top, 12)
        }
    }

    /// Minutes and the count of exercises or steps, as the plan's photo shows its week.
    private var figures: [(value: String, label: String)] { StudioSessionSheetLogic.figures(session) }

    /// Day and length, and the session's nutrition line.
    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            dayAndLength
            variants
            if let tip = StudioSessionText.tip(session) {
                Label {
                    Text(tip).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "lightbulb.fill").foregroundStyle(ForgeColor.trainingAccent)
                }
            }
            if let nutrition {
                Label {
                    Text(StudioNutritionText.line(nutrition)).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "fork.knife").foregroundStyle(ForgeColor.nutritionInk)
                }
            }
            if profile != nil, !SessionFile.formats(for: session).isEmpty {
                Button { filesOpen = true } label: {
                    HStack {
                        Text("Save as a file").foregroundStyle(ForgeColor.text)
                        Spacer()
                        Image(systemName: "chevron.right").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(ForgeColor.card, in: RoundedRectangle(cornerRadius: ForgeRadius.card, style: .continuous))
    }

    /// The same session another way: another ride of its kind, or the run on a treadmill.
    @ViewBuilder private var variants: some View {
        let rides = profile.map { StudioSessionSheetLogic.rides(for: session, profile: $0) } ?? []
        if !rides.isEmpty {
            HStack {
                Text(String(localized: "Another ride"))
                Spacer()
                Menu {
                    ForEach(rides, id: \.label) { ride in
                        Button(ride.label) { session = ride.session }
                    }
                } label: {
                    Label(String(localized: "Choose"), systemImage: "chevron.up.chevron.down")
                        .frame(minHeight: 44)
                }
                .tint(ForgeColor.trainingAccent)
            }
        }
        if let onTreadmill = StudioSessionSheetLogic.treadmill(session) {
            Toggle(String(localized: "On a treadmill"), isOn: Binding { onTreadmill } set: {
                session = StudioSessionSheetLogic.setTreadmill(session, $0)
            })
        }
    }

    private var dayAndLength: some View {
        VStack(spacing: 10) {
            HStack {
                Text(String(localized: "Day"))
                Spacer()
                Picker(String(localized: "Day"), selection: $session.weekday) {
                    ForEach(TrainingWeekday.allCases, id: \.self) { Text(StudioWeekdayText.name($0)).tag($0) }
                }
                .labelsHidden()
                .tint(ForgeColor.trainingAccent)
            }
            if !isEndurance {
                Stepper(value: $session.minutes, in: 10...240, step: 5) {
                    HStack {
                        Text(String(localized: "Length"))
                        Spacer()
                        Text(String(localized: "\(session.minutes) min")).monospacedDigit()
                            .foregroundStyle(ForgeColor.secondary)
                    }
                }
            }
        }
    }

    /// One filled button per sheet: the start, in the session's colour. Removing stays quiet, a red symbol beside it
    /// (or a red word on a plain capsule when there is nothing to start), so it is never the button the eye finds first.
    private var actions: some View {
        HStack(spacing: 12) {
            if let start = startAction {
                Button(role: .destructive) { onRemove(); dismiss() } label: {
                    Image(systemName: "trash")
                        .font(.system(.body, weight: .semibold))
                        .foregroundStyle(ForgeColor.destructive)
                        .frame(width: 52, height: 52)
                        .background(Circle().fill(ForgeColor.fill))
                }
                .buttonStyle(StudioPressStyle())
                .accessibilityLabel(Text(String(localized: "Remove")))
                Button(action: start.run) {
                    Label(start.title, systemImage: "play.fill")
                        .font(.system(.headline, design: .rounded, weight: .bold))
                        .foregroundStyle(ForgeColor.onTrainingAccent)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        // The one colour to press on every Studio page; the kind's colour stays with the data.
                        .background(Capsule().fill(ForgeColor.trainingAccent))
                        .contentShape(Capsule())
                }
                .buttonStyle(StudioPressStyle())
            } else {
                Button(role: .destructive) { onRemove(); dismiss() } label: {
                    Label(String(localized: "Remove"), systemImage: "trash")
                        .font(.system(.body, weight: .semibold))
                        .foregroundStyle(ForgeColor.destructive)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Capsule().fill(ForgeColor.fill))
                        .contentShape(Capsule())
                }
                .buttonStyle(StudioPressStyle())
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.bar)
    }

    /// The sheet's start, if this session can start from here.
    private var startAction: (title: String, run: () -> Void)? {
        if let onStart, isEndurance {
            return (String(localized: "Start guided"), { onStart(session); dismiss() })
        }
        if let onStartStrength, case .strength = session.content {
            return (String(localized: "Start"), { dismiss(); onStartStrength() })
        }
        return nil
    }

    private var isEndurance: Bool { if case .endurance = session.content { return true } else { return false } }
    private var isEditor: Bool {
        switch session.content {
        case .strength, .endurance: return true
        default: return false
        }
    }

    private func exerciseName(_ id: String) -> String {
        StudioSessionSheetLogic.exerciseName(id, exercises: exercises)
    }
}

#endif
