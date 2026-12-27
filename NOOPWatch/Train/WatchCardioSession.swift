import SwiftUI
import WatchKit
import StrandDesign
import StrandWatchLink
#if canImport(HealthKit)
import HealthKit
#endif

// MARK: - Cardio on the wrist
//
// Any sport the phone lists in the training pack (or a short built-in list before the first pack),
// indoors or out, recorded by `WatchWorkoutSession`: distance, pace, energy, heart rate in the phone's
// zones, elevation from the altimeter and, outdoors, the route. The pages follow Apple's Workout app:
// controls on the left, the numbers in the middle, Now Playing on the right. The finished session is
// saved to HealthKit and handed to the phone by the session itself.

/// A cardio sport the watch can record.
struct WatchCardioSport: Identifiable, Hashable {
    var id: String
    var name: String
    var symbol: String
    var activityTypeRaw: UInt
    /// The sport is done outdoors (a route and the altimeter are recorded).
    var isOutdoor: Bool
    var tracksDistance: Bool

    init(id: String, name: String, symbol: String, activityTypeRaw: UInt, isOutdoor: Bool, tracksDistance: Bool) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.activityTypeRaw = activityTypeRaw
        self.isOutdoor = isOutdoor
        self.tracksDistance = tracksDistance
    }

    init(_ sport: WatchTrainingPack.CardioSport) {
        self.init(id: sport.id, name: sport.name, symbol: sport.symbol, activityTypeRaw: sport.activityTypeRaw,
                  isOutdoor: sport.isOutdoor, tracksDistance: sport.tracksDistance)
    }

    /// The pack's sports, or the built-in list before the phone sent one.
    static func available(pack: WatchTrainingPack?) -> [WatchCardioSport] {
        guard let sports = pack?.cardioSports, !sports.isEmpty else { return builtIn }
        return sports.map(WatchCardioSport.init)
    }

    #if canImport(HealthKit)
    static var builtIn: [WatchCardioSport] {
        [
            .init(id: "run", name: String(localized: "Run"), symbol: "figure.run",
                  activityTypeRaw: HKWorkoutActivityType.running.rawValue, isOutdoor: true, tracksDistance: true),
            .init(id: "walk", name: String(localized: "Walk"), symbol: "figure.walk",
                  activityTypeRaw: HKWorkoutActivityType.walking.rawValue, isOutdoor: true, tracksDistance: true),
            .init(id: "ride", name: String(localized: "Ride"), symbol: "figure.outdoor.cycle",
                  activityTypeRaw: HKWorkoutActivityType.cycling.rawValue, isOutdoor: true, tracksDistance: true),
            .init(id: "hike", name: String(localized: "Hike"), symbol: "figure.hiking",
                  activityTypeRaw: HKWorkoutActivityType.hiking.rawValue, isOutdoor: true, tracksDistance: true),
            .init(id: "row", name: String(localized: "Row"), symbol: "figure.rower",
                  activityTypeRaw: HKWorkoutActivityType.rowing.rawValue, isOutdoor: false, tracksDistance: false),
            .init(id: "elliptical", name: String(localized: "Elliptical"), symbol: "figure.elliptical",
                  activityTypeRaw: HKWorkoutActivityType.elliptical.rawValue, isOutdoor: false,
                  tracksDistance: false),
            .init(id: "hiit", name: String(localized: "HIIT"), symbol: "figure.highintensity.intervaltraining",
                  activityTypeRaw: HKWorkoutActivityType.highIntensityIntervalTraining.rawValue, isOutdoor: false,
                  tracksDistance: false),
        ]
    }

    /// Sports done in water: the controls offer Water Lock.
    var isWaterSport: Bool {
        let water: [HKWorkoutActivityType] = [.swimming, .surfingSports, .paddleSports, .waterSports, .waterPolo,
                                              .waterFitness, .sailing]
        return water.map(\.rawValue).contains(activityTypeRaw)
    }

    /// Sports that are just as often done inside (treadmill, indoor bike): the start offers both.
    var offersIndoorChoice: Bool {
        let both: [HKWorkoutActivityType] = [.running, .walking, .cycling, .swimming]
        return isOutdoor && both.map(\.rawValue).contains(activityTypeRaw)
    }
    #else
    static var builtIn: [WatchCardioSport] { [] }
    var isWaterSport: Bool { false }
    var offersIndoorChoice: Bool { false }
    #endif

    func descriptor(outdoor: Bool) -> WatchSessionDescriptor {
        WatchSessionDescriptor(id: UUID(), purpose: .cardio, activityTypeRaw: activityTypeRaw, isOutdoor: outdoor,
                               sportId: id, title: name, symbol: symbol, tracksDistance: tracksDistance,
                               isWaterSport: isWaterSport, startedAt: Date())
    }
}

// MARK: - Start

/// Indoor or outdoor, for a sport that is done both ways.
struct WatchCardioStartView: View {
    @Environment(WatchWorkoutSession.self) private var workout
    let sport: WatchCardioSport

    var body: some View {
        ScrollView {
            VStack(spacing: ForgeWatchPalette.Metrics.spacing) {
                Image(systemName: sport.symbol)
                    .font(.system(size: 34))
                    .foregroundStyle(ForgeWatchPalette.training)
                Text(sport.name)
                    .font(ForgeWatchPalette.Font.value)
                    .foregroundStyle(ForgeWatchPalette.primaryText)
                startButton(title: String(localized: "Outdoor"), symbol: "sun.max.fill", outdoor: true)
                startButton(title: String(localized: "Indoor"), symbol: "house.fill", outdoor: false)
            }
            .scenePadding(.horizontal)
        }
        .navigationTitle(sport.name)
        .watchCanvas()
    }

    private func startButton(title: String, symbol: String, outdoor: Bool) -> some View {
        Button {
            WatchTrainingLauncher.shared.startCardio(sport, outdoor: outdoor)
        } label: {
            Label(title, systemImage: symbol)
                .font(ForgeWatchPalette.Font.label)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.watchAction(ForgeWatchPalette.training, filled: outdoor))
        .disabled(workout.isBusy && workout.phase != .saved)
    }
}

// MARK: - Live

/// The running cardio session: controls, numbers, Now Playing.
struct WatchCardioLiveView: View {
    @Environment(WatchWorkoutSession.self) private var workout
    @State private var page = 1

    var body: some View {
        switch workout.phase {
        case .denied, .unavailable:
            WatchHealthAccessView()
        case .requesting, .idle:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .watchCanvas()
        default:
            TabView(selection: $page) {
                WatchCardioControlsPage(onAction: { page = 1 }).tag(0)
                WatchCardioViewsPage().tag(1)
                if workout.options.showsMedia { WatchNowPlayingPage().tag(2) }
            }
            .tabViewStyle(.page)
            .toolbar(.hidden, for: .navigationBar)
            .watchCanvas()
            // A finished kilometre (or mile) shows its time for a few seconds over any page.
            .overlay {
                if let split = workout.announcedSplit {
                    WatchSplitCard(split: split)
                        .transition(.opacity)
                        .onTapGesture { workout.announcedSplit = nil }
                }
            }
            .animation(.easeInOut(duration: 0.25), value: workout.announcedSplit)
            .task(id: workout.announcedSplit?.index) {
                guard workout.announcedSplit != nil else { return }
                try? await Task.sleep(for: .seconds(4))
                workout.announcedSplit = nil
            }
        }
    }
}

/// HealthKit refused or missing: say so, offer to ask again, and a way out.
struct WatchHealthAccessView: View {
    @Environment(WatchWorkoutSession.self) private var workout

    var body: some View {
        ScrollView {
            VStack(spacing: ForgeWatchPalette.Metrics.spacing) {
                Image(systemName: "heart.text.square")
                    .font(.title2)
                    .foregroundStyle(ForgeWatchPalette.heart)
                Text("Grant Health access")
                    .font(ForgeWatchPalette.Font.value)
                    .foregroundStyle(ForgeWatchPalette.primaryText)
                Text("Workouts, routes and heart rate are recorded on your wrist and saved to Health. They stay on your devices.")
                    .font(ForgeWatchPalette.Font.caption)
                    .foregroundStyle(ForgeWatchPalette.secondaryText)
                    .multilineTextAlignment(.center)
                if workout.phase != .unavailable {
                    Button("Allow access") { workout.requestAuthorization() }
                        .buttonStyle(.watchAction(ForgeWatchPalette.training))
                }
                Button("Close", role: .cancel) { workout.reset() }
            }
            .scenePadding(.horizontal)
        }
        .watchCanvas()
    }
}

struct WatchCardioMetricsPage: View {
    @Environment(WatchWorkoutSession.self) private var workout
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    var body: some View {
        TimelineView(.periodic(from: .now, by: isLuminanceReduced ? 60 : 1)) { _ in
            let elapsed = workout.liveElapsed()
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    if workout.phase == .paused {
                        Text("Paused")
                            .font(ForgeWatchPalette.Font.label)
                            .foregroundStyle(ForgeWatchPalette.caution)
                    }
                    Spacer(minLength: 0)
                }
                Text(WatchTrainFormat.clock(elapsed))
                    .font(ForgeWatchPalette.Font.large)
                    .foregroundStyle(ForgeWatchPalette.effort)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                if let progress = workout.goalProgress(elapsed: elapsed) {
                    WatchGoalLine(goal: workout.options.goal, progress: progress)
                        .padding(.vertical, 2)
                }
                heartLine
                if workout.descriptor?.tracksDistance == true {
                    metricLine(workout.distanceMeters.map(WatchTrainFormat.distanceValue),
                               unit: WatchTrainFormat.distanceUnit)
                    metricLine(WatchTrainFormat.pace(elapsed: elapsed, meters: workout.distanceMeters),
                               unit: WatchTrainFormat.paceUnit)
                }
                metricLine(workout.activeKcal.map(String.init), unit: String(localized: "kcal"))
                if let gain = workout.elevationGainMeters {
                    metricLine(WatchTrainFormat.elevationValue(gain), unit: WatchTrainFormat.elevationUnit,
                               symbol: "arrow.up.right")
                }
                if let lap = workout.laps.last {
                    Text(lapLine(lap))
                        .font(ForgeWatchPalette.Font.caption)
                        .foregroundStyle(ForgeWatchPalette.tertiaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        // Clear of the lap button in the corner.
                        .padding(.trailing, workout.descriptor?.tracksDistance == true ? 48 : 0)
                        .watchDimmable(hides: true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .scenePadding(.horizontal)
        .overlay(alignment: .bottomTrailing) {
            if workout.descriptor?.tracksDistance == true {
                Button {
                    workout.markLap()
                } label: {
                    Image(systemName: "flag.fill")
                }
                .accessibilityLabel(Text("Lap"))
                .buttonStyle(.borderedProminent)
                .tint(ForgeWatchPalette.training)
                .frame(width: 44, height: 44)
                .watchPrimaryHandGesture()
                .watchDimmable(hides: true)
                .disabled(workout.phase != .active)
            }
        }
        .watchZoneBackdrop(workout.zone)
    }

    private var heartLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(workout.bpm.map(String.init) ?? "–")
                .font(ForgeWatchPalette.Font.value)
                .foregroundStyle(ForgeWatchPalette.primaryText)
            WatchBeatingHeart(bpm: workout.bpm, color: workout.zone.map(ForgeWatchPalette.zone) ?? ForgeWatchPalette.heart)
                .font(ForgeWatchPalette.Font.unit)
            if let zone = workout.zone {
                Text("Zone \(zone)")
                    .font(ForgeWatchPalette.Font.unit)
                    .foregroundStyle(ForgeWatchPalette.zone(zone))
            }
        }
    }

    private func metricLine(_ value: String?, unit: String, symbol: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            if let symbol {
                Image(systemName: symbol)
                    .font(ForgeWatchPalette.Font.unit)
                    .foregroundStyle(ForgeWatchPalette.secondaryText)
            }
            Text(value ?? "–")
                .font(ForgeWatchPalette.Font.value)
                .foregroundStyle(ForgeWatchPalette.primaryText)
            Text(unit.uppercased())
                .font(ForgeWatchPalette.Font.unit)
                .foregroundStyle(ForgeWatchPalette.secondaryText)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private func lapLine(_ lap: WatchLap) -> String {
        let distance = lap.distanceMeters.map { "\(WatchTrainFormat.distanceValue($0)) \(WatchTrainFormat.distanceUnit)" }
        let time = WatchTrainFormat.clock(lap.duration)
        return [String(localized: "Lap \(lap.index)"), distance, time].compactMap { $0 }.joined(separator: " · ")
    }
}

/// End, pause, lap and lock.
struct WatchCardioControlsPage: View {
    @Environment(WatchWorkoutSession.self) private var workout
    var onAction: () -> Void
    @State private var confirmingEnd = false

    var body: some View {
        let columns = [GridItem(.flexible()), GridItem(.flexible())]
        ScrollView {
            LazyVGrid(columns: columns, spacing: ForgeWatchPalette.Metrics.spacing) {
                control(String(localized: "End"), symbol: "xmark", color: ForgeWatchPalette.negative) {
                    confirmingEnd = true
                }
                .disabled(workout.phase == .ending)
                if workout.phase == .paused {
                    control(String(localized: "Resume"), symbol: "play.fill", color: ForgeWatchPalette.positive) {
                        workout.resume()
                        onAction()
                    }
                } else {
                    control(String(localized: "Pause"), symbol: "pause.fill", color: ForgeWatchPalette.caution) {
                        workout.pause()
                    }
                }
                if workout.descriptor?.tracksDistance == true {
                    control(String(localized: "Lap"), symbol: "flag.fill", color: ForgeWatchPalette.training) {
                        workout.markLap()
                        onAction()
                    }
                    .disabled(workout.phase != .active)
                }
                control(String(localized: "Lock"), symbol: "drop.fill", color: ForgeWatchPalette.hydration) {
                    WKInterfaceDevice.current().enableWaterLock()
                    onAction()
                }
            }
            .scenePadding(.horizontal)
        }
        .watchCanvas()
        .confirmationDialog("End workout?", isPresented: $confirmingEnd, titleVisibility: .visible) {
            Button("End", role: .destructive) { workout.end() }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func control(_ title: String, symbol: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.title3)
                Text(title)
                    .font(ForgeWatchPalette.Font.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
        }
        .buttonStyle(.bordered)
        .tint(color)
        .foregroundStyle(color)
    }
}

/// Apple's own Now Playing controls, so music can be changed mid-workout without leaving NOOP.
struct WatchNowPlayingPage: View {
    var body: some View {
        NowPlayingView()
    }
}

// MARK: - Summary

struct WatchCardioSummaryView: View {
    @Environment(WatchWorkoutSession.self) private var workout
    @Environment(WatchLink.self) private var link
    let result: WatchSessionResult

    var body: some View {
        ScrollView {
            VStack(spacing: ForgeWatchPalette.Metrics.spacing + 2) {
                WatchSummaryHero(title: result.descriptor.title, symbol: result.descriptor.symbol,
                                 time: WatchTrainFormat.clock(result.duration),
                                 caption: String(localized: "Total time"))
                WatchSummaryRows(rows: rows)
                if !result.zoneSeconds.isEmpty, !link.heartRateZones.isEmpty {
                    WatchZoneSummary(zones: link.heartRateZones, seconds: result.zoneSeconds)
                }
                if !result.splits.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Splits", systemImage: "flag.checkered")
                            .font(ForgeWatchPalette.Font.label)
                            .foregroundStyle(ForgeWatchPalette.effort)
                            .padding(.leading, 4)
                        WatchSplitRows(splits: result.splits)
                    }
                }
                if result.endedEarly {
                    Text("Your watch ended this recording early. Everything up to that point is saved.")
                        .font(ForgeWatchPalette.Font.caption)
                        .foregroundStyle(ForgeWatchPalette.caution)
                        .multilineTextAlignment(.center)
                }
                WatchSummaryFooter(note: result.healthKitWorkoutId == nil ? Text("Not saved to Health")
                                       : Text("Saved to Health and sent to your iPhone"),
                                   onDone: workout.reset)
            }
            .scenePadding(.horizontal)
        }
        .navigationTitle(Text("Summary"))
        .watchCanvas()
    }

    private var rows: [WatchSummaryRow] {
        var rows: [WatchSummaryRow] = []
        if result.descriptor.tracksDistance {
            rows.append(WatchSummaryRow(String(localized: "Distance"),
                result.distanceMeters.map { "\(WatchTrainFormat.distanceValue($0)) \(WatchTrainFormat.distanceUnit)" }))
            rows.append(WatchSummaryRow(String(localized: "Avg pace"),
                WatchTrainFormat.pace(elapsed: result.duration, meters: result.distanceMeters)
                    .map { "\($0) \(WatchTrainFormat.paceUnit)" }))
        }
        rows.append(WatchSummaryRow(String(localized: "Active energy"), result.activeKcal.map { "\(Int($0)) \(String(localized: "kcal"))" }))
        rows.append(WatchSummaryRow(String(localized: "Avg heart rate"), result.avgBpm.map { "\(Int($0)) \(String(localized: "bpm"))" }))
        rows.append(WatchSummaryRow(String(localized: "Max heart rate"), result.maxBpm.map { "\(Int($0)) \(String(localized: "bpm"))" }))
        if let gain = result.elevationGainMeters {
            rows.append(WatchSummaryRow(String(localized: "Elevation gain"),
                "\(WatchTrainFormat.elevationValue(gain)) \(WatchTrainFormat.elevationUnit)"))
        }
        for lap in result.laps {
            rows.append(WatchSummaryRow(String(localized: "Lap \(lap.index)"),
                [lap.distanceMeters.map { "\(WatchTrainFormat.distanceValue($0)) \(WatchTrainFormat.distanceUnit)" },
                 WatchTrainFormat.clock(lap.duration)].compactMap { $0 }.joined(separator: " · ")))
        }
        return rows
    }
}

/// The session's goal under the clock: what it is, how far along, and a bar that fills.
struct WatchGoalLine: View {
    let goal: WatchWorkoutGoal
    let progress: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: progress >= 1 ? "checkmark.circle.fill" : goal.symbol)
                Text(goal.label)
                Spacer(minLength: 0)
                Text(progress, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
            }
            .font(ForgeWatchPalette.Font.caption)
            .foregroundStyle(progress >= 1 ? ForgeWatchPalette.training : ForgeWatchPalette.secondaryText)
            Capsule()
                .fill(ForgeWatchPalette.training.opacity(0.25))
                .frame(height: 4)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule().fill(ForgeWatchPalette.training)
                            .frame(width: proxy.size.width * progress)
                    }
                }
        }
        .accessibilityElement(children: .combine)
        .watchDimmable(hides: true)
    }
}
