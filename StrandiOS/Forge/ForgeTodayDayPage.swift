#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

// Yesterday and the days before, from Today's header (tester report 2026-12-24: the date opened the timeline and nothing
// led to an earlier day). Android turns Today itself to the day (`ForgeToday.kt`); here a past day is a page of its own,
// with its three scores, what was measured and its workouts. Analysis migration required: no (stored values, read only).

private struct ForgeOpenKey: EnvironmentKey {
    static let defaultValue: ((ForgeRoute) -> Void)? = nil
}

private struct ForgeOpenTabKey: EnvironmentKey {
    static let defaultValue: ((TabRoute) -> Void)? = nil
}

extension EnvironmentValues {
    /// Pushes a page on the tab's stack, for an action that is not a link (a picked day, a swipe). A closure never
    /// compares equal, so only small views read it.
    var forgeOpen: ((ForgeRoute) -> Void)? {
        get { self[ForgeOpenKey.self] }
        set { self[ForgeOpenKey.self] = newValue }
    }

    /// The same for the pages the redesign shares with the shipped one.
    var forgeOpenTab: ((TabRoute) -> Void)? {
        get { self[ForgeOpenTabKey.self] }
        set { self[ForgeOpenTabKey.self] = newValue }
    }
}

/// The calendar days beside a day key.
enum ForgeDayStep {
    static func shifted(_ day: String, by days: Int) -> String {
        guard let date = StoreReader.localDay(fromKey: day),
              let moved = Calendar.current.date(byAdding: .day, value: days, to: date) else { return day }
        return Repository.localDayKey(moved)
    }
}

/// Today's date in the header: the arrow or a swipe to the right goes to yesterday, a tap opens the calendar.
struct ForgeTodayDate: View {
    let text: String

    @EnvironmentObject private var repo: Repository
    @Environment(\.forgeOpen) private var open
    @State private var picking = false
    @State private var firstDay: String?

    var body: some View {
        let today = Repository.logicalDayKey(Date())
        let yesterday = ForgeDayStep.shifted(today, by: -1)
        HStack(spacing: 0) {
            NavigationLink(value: ForgeRoute.day(yesterday)) {
                Image(systemName: "chevron.left").font(.system(.footnote, weight: .semibold))
                    .frame(width: 32, height: 36, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: ScoreDayText.previous))
            Button { picking = true } label: {
                HStack(spacing: 4) {
                    Text(verbatim: text).font(.system(.footnote, design: .rounded, weight: .medium)).lineLimit(1)
                    Image(systemName: "calendar").font(.system(.caption2, weight: .semibold)).accessibilityHidden(true)
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: ScoreDayText.pick))
            .accessibilityValue(Text(verbatim: text))
        }
        .foregroundStyle(ForgeColor.text.opacity(0.75))
        // Beside the page's scroll, never instead of it: a drag up that starts on the date still scrolls Today.
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            guard drag.translation.width > 40, abs(drag.translation.height) < drag.translation.width else { return }
            open?(.day(yesterday))
        })
        .task(id: picking) {
            guard picking, firstDay == nil else { return }
            firstDay = await repo.scoreDayNavigation(.charge, day: nil)?.firstDay
        }
        .sheet(isPresented: $picking) {
            ForgeDayPickerSheet(day: today, firstDay: firstDay ?? "2000-01-01") { day in
                if day < today { open?(.day(day)) }
            }
        }
    }
}

/// One past day: its three scores, what was measured and its workouts. The arrows turn it in place; the arrow past
/// yesterday goes back to Today.
struct ForgeTodayDayPage: View {
    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    @State private var day: String
    @State private var read: DayRead?
    @State private var firstDay: String?
    @State private var scrolledPast = false

    private struct DayRead {
        let day: String
        let scores: [ScoreDay.Kind: ScoreDay]
        let steps: Double?
        let workouts: [WorkoutRow]
    }

    init(day: String) { _day = State(initialValue: day) }

    private var scale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }
    /// The day on screen once it is read; an arrow never leaves the last day's figures under the new date.
    private var shown: DayRead? { read?.day == day ? read : nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForgeDetailHeader(overline: nil, title: String(localized: "Your day"), scrolledPast: $scrolledPast)
                rings
                if let shown {
                    let rows = measured(shown)
                    if !rows.isEmpty { card(rows) }
                    if !shown.workouts.isEmpty { workouts(shown.workouts) }
                    if rows.isEmpty, shown.workouts.isEmpty, shown.scores.values.allSatisfy({ $0.score == nil }) {
                        Text("Nothing was recorded on this day.").font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                            .padding(.horizontal, 4)
                    }
                } else {
                    LoadingBar(width: 240, height: 12).padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .background(ForgeBackground(tab: .today))
        .forgeDetailBar(title: ForgeScoreDayBar.title(day), showsTitle: scrolledPast)
        .environment(\.forgeScoreDay, control)
        .task(id: "\(day)|\(repo.refreshSeq)") { await load(day) }
        .sensoryFeedback(.selection, trigger: day)
    }

    /// Every calendar day, not only the scored ones: a day without a night still has steps and workouts.
    private var control: ForgeScoreDayControl {
        let today = Repository.logicalDayKey(Date())
        let before = ForgeDayStep.shifted(day, by: -1)
        let navigation = ScoreDayNavigation(day: day, today: today,
                                            scored: [before, ForgeDayStep.shifted(day, by: 1)]
                                                .filter { key in firstDay.map { key >= $0 } ?? true },
                                            firstDay: firstDay)
        return ForgeScoreDayControl(title: ForgeScoreDayBar.title(day), day: day, navigation: navigation) { picked in
            if picked >= today { dismiss() } else { day = picked }
        }
    }

    private func load(_ day: String) async {
        var scores: [ScoreDay.Kind: ScoreDay] = [:]
        for kind in ScoreDay.Kind.allCases { scores[kind] = await repo.scoreDay(kind, day: day) }
        let steps = await repo.steps(on: day)
        let workouts = await repo.workouts(on: day)
        if firstDay == nil { firstDay = await repo.scoreDayNavigation(.charge, day: day)?.firstDay }
        guard !Task.isCancelled else { return }
        read = DayRead(day: day, scores: scores, steps: steps, workouts: workouts)
    }

    // MARK: The three scores

    private var rings: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach([ScoreDay.Kind.charge, .effort, .rest], id: \.self) { kind in
                NavigationLink(value: ForgeRoute.scoreDay(kind, day: day)) {
                    VStack(spacing: 8) {
                        OrganicScoreHeroClock(dataReady: shown != nil) { frame in
                            ForgeDayRing(kind: kind, score: shown?.scores[kind]?.score, scale: scale, frame: frame,
                                         diameter: 96)
                                .frame(width: 96, height: 96)
                        }
                        Text(verbatim: ForgeDayRing.name(kind)).font(.system(.footnote, weight: .semibold))
                            .foregroundStyle(ForgeColor.text).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .legibleOnPhoto()
    }

    // MARK: What was measured

    private struct Reading {
        let label: String
        let value: String
        var detail: String?
        /// The page Today's own row of this measure opens. It has no past day, so it opens as usual.
        var metric: String?
        /// Sleep has a page for the day.
        var opensSleep = false
    }

    private func measured(_ read: DayRead) -> [Reading] {
        let row = read.scores[.charge]?.row
        func number(_ v: Double, _ digits: Int) -> String {
            v.formatted(.number.precision(.fractionLength(digits)).locale(AppLanguage.activeLocale))
        }
        var rows: [Reading] = []
        if let night = read.scores[.rest]?.night {
            func clock(_ ts: Int) -> String {
                Date(timeIntervalSince1970: TimeInterval(ts)).formatted(.dateTime.hour().minute().locale(AppClock.formattingLocale))
            }
            rows.append(Reading(label: String(localized: "Sleep"), value: ForgeNightNeed.durationWords(Int(night.asleepMin.rounded())),
                                detail: String(localized: "\(clock(night.onsetTs)) to \(clock(night.wakeTs))"),
                                opensSleep: true))
        }
        if let v = row?.avgHrv { rows.append(Reading(label: String(localized: "Heart rate variability"), value: "\(number(v, 0)) ms", metric: "hrv")) }
        if let v = row?.restingHr { rows.append(Reading(label: String(localized: "Resting heart rate"), value: "\(v) bpm", metric: "rhr")) }
        if let v = row?.respRateBpm {
            rows.append(Reading(label: String(localized: "Breathing rate"),
                                value: "\(number(v, 1)) \(String(localized: "/min"))"))
        }
        if let v = read.steps { rows.append(Reading(label: String(localized: "Steps"), value: number(v, 0), metric: "steps")) }
        return rows
    }

    private func card(_ rows: [Reading]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 { hairline }
                if row.opensSleep {
                    NavigationLink(value: ForgeRoute.scoreDay(.rest, day: day)) { line(row, opens: true) }
                        .buttonStyle(.plain)
                } else if let key = row.metric {
                    NavigationLink(value: ForgeMeasureReading.route(key: key, metric: nil, source: Repository.whoopSource)) {
                        line(row, opens: true)
                    }
                    .buttonStyle(.plain)
                } else {
                    line(row, opens: false)
                }
            }
        }
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

    private func line(_ row: Reading, opens: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: row.label).font(.system(.callout)).foregroundStyle(ForgeColor.secondary)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(verbatim: row.value).font(ForgeFont.figure(17)).foregroundStyle(ForgeColor.text)
                if let detail = row.detail {
                    Text(verbatim: detail).font(.system(.footnote)).foregroundStyle(ForgeColor.secondary)
                }
            }
            .multilineTextAlignment(.trailing)
            if opens {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ForgeColor.tertiary).accessibilityHidden(true)
            }
        }
        .padding(.vertical, 11)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func workouts(_ rows: [WorkoutRow]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Workouts").font(ForgeFont.section).foregroundStyle(ForgeColor.text).legibleOnPhoto()
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 4)
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { hairline }
                    NavigationLink(value: ForgeRoute.workout(startTs: row.startTs, sport: row.sport)) {
                        ForgeDayWorkoutRow(row: row, scale: scale)
                    }
                    .buttonStyle(.plain)
                }
            }
            .forgeCard(radius: ForgeRadius.card, padding: 16)
        }
    }

    private var hairline: some View { Rectangle().fill(ForgeColor.separator).frame(height: 0.5) }
}
#endif
