#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import StrandTraining

// Planning in one place (menus 13.8.0): the week, the routines, the exercises and the programs, which stood on four
// pages before. Only the drawing lives here; the sheets, importers and alerts are the shared `TrainingHubView`'s.

/// The part of the planner a page shows.
enum ForgePlanPart {
    /// Training's Plan tab: the week, the routines and the doors to the rest.
    case plan
    case routines, programs, transfer
}

/// What a row of the planner opens; `TrainingHubView` owns every sheet behind them.
enum ForgePlanDoor {
    case day(Date), weeklySchedule
    case routine(TrainingRoutine), newRoutine, routineTemplate
    case buildProgram, programTemplates, emptyProgram
    case sharePlan, planPDF, importPlan, importHistory, importHevy, importOpenGym, importFiles
}

struct ForgePlanContent: View {
    let part: ForgePlanPart
    @ObservedObject var hub: TrainingHubModel
    let trainedDays: Set<String>
    let weekDates: [Date]
    let programs: [TrainingProgram]
    let subtitle: (TrainingProgram) -> String
    let coachContext: CoachCardContext?
    let importing: Bool
    let open: (ForgePlanDoor) -> Void
    @EnvironmentObject private var repo: Repository

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !hub.loaded {
                ForgePageLoading(cards: 2)
            } else {
                switch part {
                case .plan:
                    week
                    routines(titled: true)
                    library
                case .routines:
                    routines(titled: false)
                    ForgeGroup { weeklySchedule }.buttonStyle(.plain)
                case .programs: programsPage
                case .transfer: transfer
                }
            }
        }
    }

    // MARK: Week

    @ViewBuilder private var week: some View {
        HStack(alignment: .firstTextBaseline) {
            ForgeSectionTitle(title: "This week")
            Text("Tap a day to change it").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                .padding(.trailing, 4)
        }
        ForgeGroup {
            ForgePlanWeekStrip(days: weekDates, trained: trainedDays, isPlanned: { !hub.routines(on: $0).isEmpty },
                           onDay: { open(.day($0)) })
                .padding(16)
            ForgeRowDivider()
            NavigationLink(value: ForgeRoute.weekPlan) {
                ForgeRow(systemImage: "calendar", tint: ForgeColor.secondary, title: AppPages.title(.weekPlan),
                         subtitle: String(localized: "Day by day, done and planned"))
            }
            ForgeRowDivider()
            weeklySchedule
        }
        .buttonStyle(.plain)
    }

    private var weeklySchedule: some View {
        Button { open(.weeklySchedule) } label: {
            ForgeRow(systemImage: "repeat", tint: ForgeColor.secondary, title: String(localized: "Every week"),
                     subtitle: String(localized: "Which routine on which weekday"))
        }
    }

    // MARK: Routines

    @ViewBuilder private func routines(titled: Bool) -> some View {
        if titled {
            HStack(alignment: .firstTextBaseline) {
                ForgeSectionTitle(title: "Routines")
                if let coachContext { CoachCardButton(context: coachContext) }
            }
        }
        ForgeGroup {
            ForEach(hub.plan.routines) { routine in
                Button { open(.routine(routine)) } label: { routineRow(routine) }
                ForgeRowDivider()
            }
            Menu {
                Button("Empty routine") { open(.newRoutine) }
                Button("A routine from a template") { open(.routineTemplate) }
            } label: {
                ForgeRow(systemImage: "plus", tint: ForgeColor.trainingAccent, title: String(localized: "New routine"),
                         subtitle: String(localized: "Empty or from a template"), showsChevron: false)
            }
        }
        .buttonStyle(.plain)
    }

    private func routineRow(_ routine: TrainingRoutine) -> some View {
        HStack(spacing: 12) {
            TrainingMusclePicture(values: TrainingMuscleProjection.routine(routine, exercises: hub.exerciseById))
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(routine.title).font(.system(.callout, weight: .semibold)).foregroundStyle(ForgeColor.text)
                Text(routine.exercises.count == 1 ? String(localized: "1 exercise")
                                                  : String(localized: "\(routine.exercises.count) exercises"))
                    .font(.system(.footnote)).foregroundStyle(ForgeColor.secondary)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.system(.footnote, weight: .semibold))
                .foregroundStyle(ForgeColor.tertiary).accessibilityHidden(true)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: Exercises and programs

    /// The programs followed now, without the empty holder every store starts with.
    private var inUse: Int {
        hub.programs.filter { $0.isActive && !$0.isUntouchedHolder(among: hub.plan.routines) }.count
    }

    @ViewBuilder private var library: some View {
        ForgeSectionTitle(title: "Exercises and programs")
        ForgeGroup {
            door(.exercises, .exercises, String(localized: "Look up or create one"))
            ForgeRowDivider()
            NavigationLink(value: ForgeRoute.programs) {
                ForgeRow(systemImage: AppPages.ID.programs.symbol, tint: ForgeColor.secondary, title: AppPages.title(.programs),
                         subtitle: String(localized: "In use, paused and ready-made"),
                         value: inUse > 0 ? inUse.formatted() : nil, unit: inUse > 0 ? String(localized: "in use") : nil)
            }
            ForgeRowDivider()
            door(.trainingStudio, .trainingStudio, String(localized: "All your training in one plan"))
            ForgeRowDivider()
            door(.race, .race, String(localized: "Target time, course and fuelling"))
            ForgeRowDivider()
            door(.trainingImport, .trainingImport, String(localized: "Your plan, other apps and watch files"))
            ForgeRowDivider()
            door(.trainingSettings, .settings(.training), ForgeSettingsPage.training.subtitle)
        }
        .buttonStyle(.plain)
    }

    private func door(_ page: AppPages.ID, _ route: ForgeRoute, _ subtitle: String) -> some View {
        NavigationLink(value: route) {
            ForgeRow(systemImage: page.symbol, tint: ForgeColor.secondary, title: AppPages.title(page), subtitle: subtitle)
        }
    }

    // MARK: Programs

    @ViewBuilder private var programsPage: some View {
        ForgeGroup {
            ForEach(Array(programs.enumerated()), id: \.element.id) { index, program in
                if index > 0 { ForgeRowDivider() }
                NavigationLink {
                    TrainingProgramDetailView(program: program, model: hub).environmentObject(repo)
                } label: {
                    ForgeRow(systemImage: AppPages.ID.programs.symbol,
                             tint: program.isActive ? ForgeColor.trainingAccent : ForgeColor.secondary,
                             title: program.displayName,
                             subtitle: ([program.isActive ? String(localized: "In use") : nil, subtitle(program)]
                                .compactMap { $0 }.filter { !$0.isEmpty }).joined(separator: " · "))
                }
            }
            ForgeLadderRows(leadingDivider: !programs.isEmpty)
        }
        .buttonStyle(.plain)
        ForgeSectionTitle(title: "New program")
        ForgeGroup {
            action(.buildProgram, "wand.and.stars", String(localized: "Build a plan"),
                   String(localized: "From your goal, days and equipment"))
            ForgeRowDivider()
            action(.programTemplates, "square.grid.2x2", String(localized: "Ready-made plans"),
                   String(localized: "Proven programs to start from"))
            ForgeRowDivider()
            action(.emptyProgram, "plus", String(localized: "Empty plan"),
                   String(localized: "Fill it with your own routines"))
        }
        .buttonStyle(.plain)
        Text("A new plan rests until you follow it.").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            .padding(.horizontal, 4)
    }

    // MARK: Import and export

    @ViewBuilder private var transfer: some View {
        ForgeSectionTitle(title: "Export")
        ForgeGroup {
            action(.sharePlan, "square.and.arrow.up", String(localized: "Share training plan"),
                   String(localized: "A file another phone can import"))
            ForgeRowDivider()
            action(.planPDF, "doc.richtext", String(localized: "Export plan as PDF"),
                   String(localized: "To print or to read"))
        }
        .buttonStyle(.plain)
        ForgeSectionTitle(title: "Import plans and routines")
        ForgeGroup {
            action(.importPlan, "square.and.arrow.down", String(localized: "Import training plan"),
                   String(localized: "A plan file shared from this app"))
            ForgeRowDivider()
            action(.importHevy, "list.bullet.rectangle", String(localized: "Import Hevy routines"),
                   String(localized: "Read from your Hevy account"))
            ForgeRowDivider()
            action(.importOpenGym, "doc.badge.arrow.up", String(localized: "Import OpenGym plan"),
                   String(localized: "An OpenGym plan file"))
        }
        .buttonStyle(.plain)
        ForgeSectionTitle(title: "Import past workouts")
        ForgeGroup {
            action(.importHistory, "clock.arrow.circlepath", String(localized: "Import FitNotes or Strong history"),
                   String(localized: "A CSV file with your sets"))
            ForgeRowDivider()
            action(.importFiles, "figure.run", importing ? String(localized: "Importing…") : String(localized: "Import workout files"),
                   String(localized: "GPX, TCX and FIT files from watches and apps"))
                .disabled(importing)
        }
        .buttonStyle(.plain)
    }

    private func action(_ door: ForgePlanDoor, _ symbol: String, _ title: String, _ subtitle: String) -> some View {
        Button { open(door) } label: {
            ForgeRow(systemImage: symbol, tint: ForgeColor.secondary, title: title, subtitle: subtitle)
        }
    }
}

/// The training week as seven circles: trained is filled, planned is dashed, a day off is a dash.
struct ForgePlanWeekStrip: View {
    let days: [Date]
    /// The days already trained, as day keys.
    let trained: Set<String>
    let isPlanned: (Date) -> Bool
    /// Set where a day can be changed; nil draws the week only.
    var onDay: ((Date) -> Void)?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(days, id: \.self) { day in
                if let onDay {
                    Button { onDay(day) } label: { circle(day) }
                        .buttonStyle(.plain)
                        .accessibilityHint(Text("Change this day"))
                } else {
                    circle(day)
                }
            }
        }
    }

    private func circle(_ day: Date) -> some View {
        let done = trained.contains(Repository.localDayKey(day))
        let planned = isPlanned(day)
        let today = Calendar.current.isDateInToday(day)
        return VStack(spacing: 6) {
            Circle().fill(done ? ForgeColor.trainingAccent : planned ? .clear : ForgeColor.fill)
                .overlay {
                    if !done, planned {
                        Circle().strokeBorder(ForgeColor.trainingAccent, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                    }
                }
                .overlay {
                    if done {
                        Image(systemName: "checkmark").font(.system(size: 14, weight: .bold))
                            .foregroundStyle(ForgeColor.onTrainingAccent)
                    } else if planned {
                        Image(systemName: "dumbbell.fill").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(ForgeColor.trainingAccent)
                    } else {
                        Text(verbatim: "–").font(.system(.caption, weight: .semibold)).foregroundStyle(ForgeColor.tertiary)
                    }
                }
                .frame(width: 36, height: 36)
            Text(day, format: .dateTime.weekday(.narrow).locale(AppLanguage.activeLocale))
                .font(.system(.caption, weight: today ? .bold : .regular))
                .foregroundStyle(today ? ForgeColor.text : ForgeColor.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(day.formatted(.dateTime.weekday(.wide).locale(AppLanguage.activeLocale))))
        .accessibilityValue(Text(done ? String(localized: "Trained")
                                 : planned ? String(localized: "Planned") : String(localized: "No workout")))
    }
}

/// The walking and the running plan among the programs: the one being followed opens, the other can be started.
private struct ForgeLadderRows: View {
    let leadingDivider: Bool
    @EnvironmentObject private var repo: Repository
    @State private var states: [LadderPlan.Kind: TrainingLadderState] = [:]
    @State private var setup: LadderPlan.Kind?

    var body: some View {
        VStack(spacing: 0) { ForEach(LadderPlan.Kind.allCases, id: \.self) { row($0) } }
            .task(id: repo.refreshSeq) { await load() }
            .sheet(item: $setup) { kind in TrainingLadderSetupSheet(kind: kind) { Task { await load() } } }
    }

    @ViewBuilder private func row(_ kind: LadderPlan.Kind) -> some View {
        if leadingDivider || kind != LadderPlan.Kind.allCases.first { ForgeRowDivider() }
        let symbol = kind == .walk ? "figure.walk" : "figure.run"
        if let state = states[kind] {
            NavigationLink { ForgeLadderPlanPage(kind: kind) } label: {
                ForgeRow(systemImage: symbol, tint: ForgeColor.trainingAccent, title: TrainingFlagshipText.planName(kind),
                         subtitle: String(localized: "In use") + " · "
                            + TrainingFlagshipText.planProgress(state.plan, step: state.step, today: Repository.localDayKey(Date())))
            }
        } else {
            Button { setup = kind } label: {
                ForgeRow(systemImage: symbol, tint: ForgeColor.secondary, title: TrainingFlagshipText.planName(kind),
                         subtitle: String(localized: "Not started"))
            }
        }
    }

    private func load() async {
        let hold = repo.trainingGuidance?.safety.noProgression ?? false
        for kind in LadderPlan.Kind.allCases {
            let state = await TrainingLadderState.read(repo: repo, kind: kind, hold: hold)
            guard !Task.isCancelled else { return }
            states[kind] = state
        }
    }
}

/// Routines, Programs, and Import and export as pages of their own.
struct ForgePlanPage: View {
    let part: ForgePlanPart
    @State private var scrolledPast = false

    private var title: String {
        switch part {
        case .plan, .routines: return AppPages.title(.routines)
        case .programs: return AppPages.title(.programs)
        case .transfer: return AppPages.title(.trainingImport)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForgeDetailHeader(overline: nil, title: title, scrolledPast: $scrolledPast)
                TrainingHubView(part: part)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .background(ForgeBackground(tab: .training))
        .forgeDetailBar(title: title, showsTitle: scrolledPast)
    }
}

/// Every exercise as a page: look one up, read its numbers, or create one.
struct ForgeExercisesPage: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var session: ActiveSessionController
    @StateObject private var hub = TrainingHubModel()
    @AppStorage("training.weekStartsOn") private var weekStartRaw = TrainingWeekStart.monday.rawValue

    var body: some View {
        TrainingExerciseLibraryView(
            exercises: hub.exercises, performance: hub.performanceHistory,
            onAddToWorkout: session.strength.map { strength in { strength.addExercise($0) } },
            onSave: { exercise in Task { await hub.saveExercise(exercise, repo: repo) } },
            pushed: true)
            .task(id: repo.refreshSeq) {
                await hub.load(repo: repo, session: session, weekStartsOn: TrainingWeekStart(rawValue: weekStartRaw) ?? .monday)
            }
    }
}
#endif
