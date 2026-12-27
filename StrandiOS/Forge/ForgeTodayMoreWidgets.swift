#if os(iOS)
import SwiftUI
import WhoopStore
import StrandDesign
import StrandTraining
import StrandAnalytics

// Today's further widgets: each one a doorway to a page that already exists, reading the same source that
// page reads, so a widget and its page never tell two stories.

/// Who the cycle widget is for: a woman, or someone whose body formulas follow the female reference.
enum ForgeCycleAudience {
    static func applies(sex: String, bodyFormulaSex: String) -> Bool {
        sex == "female" || (sex == "nonbinary" && bodyFormulaSex == "female")
    }
}

/// The cycle summary as a widget, shown only to the people it is for and only while cycle tracking is on.
struct ForgeCycleWidget: View {
    @EnvironmentObject private var profile: ProfileStore

    var body: some View {
        if ForgeCycleAudience.applies(sex: profile.sex, bodyFormulaSex: profile.bodyFormulaSex) {
            ForgeCycleSummaryCard(showsLogButtons: false, keepsPlace: true)
        }
    }
}

/// A wide widget's frame, as Energy and Training load draw it: its symbol in its colour, the name and a chevron on
/// top, the graphic and its figures under it, on a card. The whole card opens the page.
struct ForgeWidgetCard<Route: Hashable, Content: View>: View {
    let title: String
    var symbol: String = "square.grid.2x2"
    var tint: Color = ForgeColor.accent
    /// A short figure at the right of the head ("3 of 4"), where the card has one worth reading first.
    var trailing: String? = nil
    let route: Route
    /// False when the body holds its own taps (rows, a start button): then only the header opens the page.
    var bodyOpens = true
    @ViewBuilder let content: () -> Content

    var body: some View {
        if bodyOpens {
            NavigationLink(value: route) {
                VStack(alignment: .leading, spacing: 12) { header; content() }
                    .forgeCard(radius: ForgeRadius.card, padding: 16)
            }
            .buttonStyle(LiquidPressStyle())
        } else {
            VStack(alignment: .leading, spacing: 12) {
                NavigationLink(value: route) { header.contentShape(Rectangle()) }.buttonStyle(.plain)
                content()
            }
            .forgeCard(radius: ForgeRadius.card, padding: 16)
        }
    }

    private var header: some View {
        ForgeTileHeader(symbol: symbol, title: title, tint: tint, trailing: trailing)
    }
}

/// Tonight: when to be in bed for a full night, and beside it the alarm that will ring. Opens Alarms.
struct ForgeTonightWidget: View {
    /// Over two columns: the bedtime, with the alarm at its right.
    var compact: TileSize? = nil

    var body: some View {
<<<<<<< HEAD
        let bed = ForgeToday.plannedBedtime(now: Date())
        let wake = Self.wake
        if let compact {
            return AnyView(ForgeComingNightAlarm { alarmText in
                ForgeCardTile(
                    symbol: "moon.stars.fill", label: String(localized: "Tonight"),
                    value: bed.map { $0.formatted(Date.FormatStyle(date: .omitted, time: .shortened)
                                                      .locale(AppLanguage.activeLocale)) },
                    caption: compact == .medium ? String(localized: "Alarm \(alarmText ?? String(localized: "Off"))") : nil,
                    tint: ForgeColor.rest, route: Optional<ForgeRoute>.none)
            })
        }
        return AnyView(fullBody(bed: bed, wake: wake))
    }

    @ViewBuilder private func fullBody(bed: Date?, wake: Date) -> some View {
        ForgeWidgetCard(title: String(localized: "Tonight"), symbol: "moon.stars.fill", tint: ForgeColor.rest,
                        route: MoreDestination.alarms) {
            if let bed {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(bed, format: .dateTime.hour().minute().locale(AppLanguage.activeLocale))
                        .font(ForgeFont.figure(28)).foregroundStyle(ForgeColor.text)
                    Text("in bed").font(.system(.subheadline)).foregroundStyle(ForgeColor.secondary)
                    Spacer(minLength: 0)
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(verbatim: ForgeTodayView.hoursMinutes(max(0, wake.timeIntervalSince(bed)) / 60))
                        Text("h")
                    }
                    .font(.system(.subheadline, weight: .semibold).monospacedDigit()).foregroundStyle(ForgeColor.restInk)
                }
                // The night as one band from bedtime to the alarm.
                HStack(spacing: 8) {
                    Image(systemName: "moon.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(ForgeColor.rest)
                    Capsule().fill(LinearGradient(colors: [ForgeColor.rest, ForgeColor.rest.opacity(0.45), ForgeColor.effort.opacity(0.7)],
                                                  startPoint: .leading, endPoint: .trailing))
                        .frame(height: 8)
                        .shadow(color: ForgeColor.rest.opacity(ForgeGlow.opacity(scheme)), radius: ForgeGlow.radius - 1)
                    Image(systemName: "sun.max.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(ForgeColor.effort)
                }
                .accessibilityHidden(true)
                HStack {
                    Text(verbatim: Self.countdown(to: bed)).font(ForgeFont.caption.weight(.semibold))
                        .foregroundStyle(ForgeColor.restInk)
                    Spacer(minLength: 8)
                    ForgeComingNightAlarm { alarmText in
                        Text("Alarm \(alarmText ?? String(localized: "Off"))")
                            .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    }
                }
=======
        NextAlarmMoment { fire, now in
            let bed = ForgeToday.plannedBedtime(now: now)
            if let compact {
                let alarm = NextStrapAlarm.statement(for: fire, now: now)
                // Without a bedtime there is no figure for the alarm to stand beside: it takes the line, unless none is set.
                ForgeCardTile(symbol: "moon.stars.fill", label: String(localized: "Tonight"),
                              value: bed.map { Self.clock($0) },
                              caption: bed != nil ? String(localized: "Bedtime")
                                  : fire != nil ? alarm : String(localized: "Set a wake time to plan the night."),
                              tint: ForgeColor.rest, route: nil, more: .alarms,
                              trailing: compact == .medium ? alarm : nil)
>>>>>>> v13.2.0-dx
            } else {
                full(bed: bed, wake: ForgeToday.plannedWake(now: now), fire: fire, now: now)
            }
        }
    }

    private func full(bed: Date?, wake: Date?, fire: Date?, now: Date) -> some View {
        ForgeWidgetCard(title: String(localized: "Tonight"), symbol: "moon.stars.fill", tint: ForgeColor.rest,
                        route: MoreDestination.alarms) {
            HStack(alignment: .top, spacing: 16) {
                if let bed {
                    half(String(localized: "Bedtime"), figure: Self.clock(bed), line: Self.bedLine(bed: bed, wake: wake, now: now))
                } else {
                    half(String(localized: "Bedtime"), figure: nil, line: String(localized: "Set a wake time to plan the night."))
                }
                Divider().overlay(ForgeColor.hairline)
                // The alarm that will ring, or that none is set: never the planned wake time.
                if let fire {
                    half(String(localized: "Alarm"), figure: NextStrapAlarm.Style.app.format(fire), line: Self.alarmLine(fire, now: now))
                } else {
                    half(String(localized: "Alarm"), figure: String(localized: "Off"), line: String(localized: "Set an alarm"))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func half(_ title: String, figure: String?, line: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            if let figure {
                Text(verbatim: figure).font(ForgeFont.figure(28)).foregroundStyle(ForgeColor.text)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            Text(verbatim: line).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private static func clock(_ date: Date) -> String { NextStrapAlarm.Style.app.format(date) }

    /// In the evening how long until bed, past it that it is time; earlier in the day the sleep the time makes room for.
    private static func bedLine(bed: Date, wake: Date?, now: Date) -> String {
        let minutes = Int(bed.timeIntervalSince(now) / 60)
        if minutes <= 0 { return String(localized: "Time for bed") }
        if minutes < 60 { return String(localized: "In \(minutes) min") }
        if minutes <= 4 * 60 { return String(localized: "In \(ForgeTodayView.hoursMinutes(Double(minutes))) h") }
        guard let wake else { return String(localized: "Bedtime for a full night") }
        let sleep = ForgeTodayView.hoursMinutes(max(0, wake.timeIntervalSince(bed)) / 60)
        return String(localized: "for \(sleep) h of sleep")
    }

    /// The day it rings: a time alone would read as tomorrow's when the next alarm is days away.
    private static func alarmLine(_ fire: Date, now: Date) -> String {
        if Calendar.current.isDate(fire, inSameDayAs: now) { return String(localized: "Today") }
        if let next = Calendar.current.date(byAdding: .day, value: 1, to: now), Calendar.current.isDate(fire, inSameDayAs: next) {
            return String(localized: "Tomorrow")
        }
        return fire.formatted(.dateTime.weekday(.wide).locale(AppLanguage.activeLocale))
    }
}

/// Two calm minutes as a small tile beside the measures. Opens the breathing exercise.
struct ForgeBreatheWidget: View {
    @EnvironmentObject private var router: NavRouter

    var body: some View {
        Button { router.openBreathe() } label: {
            ForgeTodayTile(label: String(localized: "Breathe"), symbol: "wind", value: "2", unit: String(localized: "min"),
                           caption: String(localized: "Tap to start"), tint: ForgeColor.charge)
        }
        .buttonStyle(LiquidPressStyle())
    }
}

/// The next planned routine and the coming week's planned days, with Start when it is today.
struct ForgeNextSessionWidget: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var session: ActiveSessionController
    /// The coming week as the last read found it, kept for the next build of the card (`ForgeLastValues`).
    @State private var week: [(day: Date, routine: TrainingRoutine?)] = ForgeNextSessionWidget.kept?.week ?? []
    @State private var names: [String: String] = ForgeNextSessionWidget.kept?.names ?? [:]
    @State private var loaded = ForgeNextSessionWidget.kept != nil

    private struct Kept { let week: [(day: Date, routine: TrainingRoutine?)]; let names: [String: String] }
    private static var kept: Kept? { ForgeLastValues.value(ForgeLastValues.dayKey("nextSession")) }

    private var next: (day: Date, routine: TrainingRoutine)? {
        week.lazy.compactMap { entry in entry.routine.map { (entry.day, $0) } }.first
    }

    var body: some View {
        let title = next.map { String(localized: "Next up · \(Self.dayText($0.day))") } ?? String(localized: "Next session")
        ForgeWidgetCard(title: title, symbol: "dumbbell.fill", tint: ForgeColor.trainingAccent,
                        route: ForgeRoute.strength, bodyOpens: false) {
            if let next {
                HStack(spacing: 12) {
                    TrendsChangeSummary.categoryMark("dumbbell.fill", tint: ForgeColor.trainingData, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: next.routine.title).font(.system(.headline)).foregroundStyle(ForgeColor.text).lineLimit(1)
                        Text("\(next.routine.exercises.count) exercises").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    }
                    Spacer(minLength: 8)
                    if Calendar.current.isDateInToday(next.day) {
                        Button { session.requestStrength(routines: [next.routine]) } label: {
                            Label("Start", systemImage: "play.fill")
                                .font(.system(.subheadline, weight: .semibold))
                                .foregroundStyle(ForgeColor.onTrainingAccent)
                                .padding(.horizontal, 16).frame(minHeight: 40)
                                .background(Capsule().fill(ForgeColor.trainingAccent))
                        }
                        .buttonStyle(.plain)
                    }
                }
                // The first exercises by name, so the day reads as a workout and not as a title.
                let titles = next.routine.exercises.compactMap { names[$0.exerciseId] }
                if !titles.isEmpty {
                    FlowRows(spacing: 6) {
                        ForEach(Array(titles.prefix(3).enumerated()), id: \.offset) { _, name in
                            Text(verbatim: name).font(.system(.caption, weight: .medium)).foregroundStyle(ForgeColor.text)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Capsule().fill(ForgeColor.fill))
                        }
                        if titles.count > 3 {
                            Text(verbatim: "+" + String(titles.count - 3)).font(.system(.caption, weight: .medium))
                                .foregroundStyle(ForgeColor.secondary)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Capsule().fill(ForgeColor.fill))
                        }
                    }
                }
            } else if loaded {
                ForgeTileEmpty(symbol: "calendar.badge.plus", text: String(localized: "No routine planned for the coming days."),
                               tint: ForgeColor.trainingAccent)
                NavigationLink(value: ForgeRoute.weekPlan) {
                    Label("Plan this week", systemImage: "plus")
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(ForgeColor.onTrainingAccent)
                        .padding(.horizontal, 16).frame(minHeight: 40)
                        .background(Capsule().fill(ForgeColor.trainingAccent))
                }
                .buttonStyle(.plain)
            } else {
                // Still reading: the routine's place held by quiet bars, never "No routine planned" (W2-7).
                VStack(alignment: .leading, spacing: 8) {
                    LoadingBar(width: 160, height: 16)
                    LoadingBar(width: 90, height: 10)
                }
                .accessibilityElement()
                .accessibilityLabel(Text("loading"))
            }
            // The coming seven days: a column per day, ringed where a routine is planned. Without any planned day
            // seven empty columns say nothing the line above does not.
            if week.contains(where: { $0.routine != nil }) {
                ForgeWeekStrip(days: week.map { entry in
                    ForgeWeekDay(id: entry.day.ISO8601Format(),
                                 letter: entry.day.formatted(.dateTime.weekday(.narrow).locale(AppLanguage.activeLocale)),
                                 state: entry.routine == nil ? .open : .planned,
                                 isToday: Calendar.current.isDateInToday(entry.day))
                }, tint: ForgeColor.trainingData)
            }
        }
        .task(id: repo.reloadKey(.strength, .workouts, .profile)) {
            // The plan and the exercise names do not depend on each other.
            async let planRead = repo.nativeTrainingPlan()
            async let exercisesRead = repo.nativeTrainingExercises()
            let (plan, exercises) = await (planRead, exercisesRead)
            guard !Task.isCancelled else { return }
            names = Dictionary(exercises.map { ($0.id, ExerciseNameText.title($0)) }, uniquingKeysWith: { a, _ in a })
            let cal = Calendar.current
            let today = cal.startOfDay(for: Date())
            week = (0..<7).compactMap { offset in
                guard let day = cal.date(byAdding: .day, value: offset, to: today) else { return nil }
                return (day, TrainingHubModel.routines(in: plan, on: day).first)
            }
            loaded = true
            ForgeLastValues.keep(Kept(week: week, names: names), ForgeLastValues.dayKey("nextSession"))
        }
    }

    private static func dayText(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return String(localized: "Today") }
        if Calendar.current.isDateInTomorrow(day) { return String(localized: "Tomorrow") }
        return day.formatted(.dateTime.weekday(.wide).locale(AppLanguage.activeLocale))
    }
}

/// The strap as a small tile beside the measures: its level, and the last sync under it. Opens the
/// battery page.
struct ForgeStrapWidget: View {
    /// Over two columns: the wrist or charging state and the last sync together.
    var detailed = false
    @EnvironmentObject private var live: LiveState

    var body: some View {
        NavigationLink(value: TabRoute.battery) {
            ForgeTodayTile(label: String(localized: "Strap"), symbol: live.charging == true ? "battery.100percent.bolt" : "battery.75percent",
                           value: live.batteryPct.map { "\(Int($0.rounded()))" }, unit: "%",
                           caption: caption, tint: live.connected ? ForgeColor.charge : ForgeColor.secondary)
        }
        .buttonStyle(LiquidPressStyle())
    }

    /// The wrist only from an event on this link (the stored default says nothing), then the sync.
    private var caption: String {
        let state: String? = live.wristEventThisLink == false ? String(localized: "Off the wrist")
            : live.charging == true ? String(localized: "Charging") : nil
        let sync: String = live.lastSyncedAt.map {
            String(localized: "Synced \(Date(timeIntervalSince1970: $0).formatted(.relative(presentation: .named).locale(AppLanguage.activeLocale)))")
        } ?? String(localized: "Not synced yet")
        guard let state else { return sync }
        return detailed ? state + " · " + sync : state
    }
}
#endif
