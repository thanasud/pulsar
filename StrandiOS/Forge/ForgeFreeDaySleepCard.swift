#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore

// Analysis migration required: no. Presentation of stored sleep sessions through `FreeDaySleepRead`; nothing is
// stored or rescored. Android: `ForgeFreeDaySleepCard.kt`.

/// Nights before free days against nights before work days: the difference in words, both usual nights as bars on one
/// clock axis, and the wearer's own free days to choose for a week that is not Monday to Friday. Not there until both
/// kinds have a usual time.
struct ForgeFreeDaySleepCard: View {
    @EnvironmentObject private var repo: Repository
    @AppStorage(FreeDaySleep.settingsKey) private var stored: String?
    @State private var editing = false

    private struct Key: Equatable { let refresh: Int; let stored: String? }
    @State private var loaded: FreeDaySleep.Summary?

    var body: some View {
        // A container that is always there: an empty view would never run the task that fills it.
        VStack(spacing: 0) {
            // Worked out from the nights in memory for the first frame, so the card does not push the page down later.
            let s = loaded ?? summary
            if FreeDaySleepText.isShown(s, stored: stored) || editing { card(s) }
        }
        .task(id: Key(refresh: repo.refreshSeq, stored: stored)) {
            loaded = summary
        }
    }

    private var summary: FreeDaySleep.Summary {
        FreeDaySleepRead.summary(sessions: repo.sleeps, freeWeekdays: FreeDaySleep.weekdays(stored: stored))
    }

    private func card(_ s: FreeDaySleep.Summary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(FreeDaySleepText.title).font(ForgeFont.cardTitle).foregroundStyle(ForgeColor.text)
                .accessibilityAddTraits(.isHeader)
            if let c = s.comparison {
                Text(FreeDaySleepText.headline(c)).font(ForgeFont.body).foregroundStyle(ForgeColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                ForgeFreeDayBars(comparison: c)
                Text(FreeDaySleepText.measured + " " + FreeDaySleepText.basis(s))
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(FreeDaySleepText.waiting(s)).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(FreeDaySleepText.basis(s)).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Rectangle().fill(ForgeColor.separator).frame(height: 0.5)
            freeDays
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

    // MARK: The wearer's free days

    @ViewBuilder private var freeDays: some View {
        let chosen = FreeDaySleep.weekdays(stored: stored)
        let order = Self.weekOrder
        Button { withAnimation(.easeInOut(duration: 0.2)) { editing.toggle() } } label: {
            HStack(spacing: 8) {
                Text(FreeDaySleepText.editTitle).font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                Spacer(minLength: 8)
                Text(order.filter(chosen.contains).map { Self.calendar.shortWeekdaySymbols[$0 - 1] }.joined(separator: ", "))
                    .font(.system(.subheadline)).foregroundStyle(ForgeColor.secondary)
                    .multilineTextAlignment(.trailing)
                Image(systemName: "chevron.down").font(.system(.caption, weight: .semibold))
                    .foregroundStyle(ForgeColor.tertiary).rotationEffect(.degrees(editing ? 180 : 0))
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        if editing {
            HStack(spacing: 6) {
                ForEach(order, id: \.self) { day in
                    let on = chosen.contains(day)
                    Button { stored = FreeDaySleep.stored(FreeDaySleep.toggled(day, in: chosen)) } label: {
                        Text(verbatim: Self.calendar.veryShortStandaloneWeekdaySymbols[day - 1])
                            .font(.system(.caption, weight: .semibold))
                            .foregroundStyle(on ? StrandPalette.forgeOnAccent : ForgeColor.secondary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Circle().fill(on ? StrandPalette.forgeAccent : StrandPalette.surfaceInset))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: Self.calendar.weekdaySymbols[day - 1]))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Text(FreeDaySleepText.editNote).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = AppLanguage.activeLocale
        return c
    }

    /// 1 Sunday to 7 Saturday, from the day the reader's week starts on.
    private static var weekOrder: [Int] {
        let first = TrainingPreferences.weekCalendar.firstWeekday
        return (0..<7).map { (first - 1 + $0) % 7 + 1 }
    }
}

/// The two usual nights on one clock axis with its hours under it.
private struct ForgeFreeDayBars: View {
    let comparison: FreeDaySleep.Comparison

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row(FreeDaySleepText.freeDays, comparison.free, ForgeColor.rest)
            row(FreeDaySleepText.workDays, comparison.work, ForgeColor.rest.opacity(0.5))
            axis.accessibilityHidden(true)
        }
    }

    private func fraction(_ minute: Int) -> CGFloat {
        CGFloat(minute - comparison.axisFromMin) / CGFloat(max(comparison.axisToMin - comparison.axisFromMin, 1))
    }

    private func row(_ label: String, _ night: FreeDaySleep.Usual, _ colour: Color) -> some View {
        let from = Self.clock(night.onsetMin), to = Self.clock(night.wakeMin)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                Spacer(minLength: 8)
                Text(FreeDaySleepText.range(from, to)).font(.system(.caption)).foregroundStyle(ForgeColor.secondary)
            }
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    ForEach(comparison.ticks, id: \.self) { tick in
                        Rectangle().fill(ForgeColor.separator).frame(width: 0.5, height: geo.size.height)
                            .offset(x: geo.size.width * fraction(tick))
                    }
                    Capsule().fill(colour)
                        .frame(width: max(8, geo.size.width * (fraction(night.wakeMin) - fraction(night.onsetMin))),
                               height: 12)
                        .offset(x: geo.size.width * fraction(night.onsetMin), y: (geo.size.height - 12) / 2)
                }
            }
            .frame(height: 20)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private var axis: some View {
        GeometryReader { geo in
            let ticks = comparison.ticks
            ForEach(Array(ticks.enumerated()), id: \.element) { i, tick in
                let width: CGFloat = 60
                let x = geo.size.width * fraction(tick)
                // The outer two labels stay inside the card, the rest sit centred under their line.
                let left = i == 0 ? 0 : i == ticks.count - 1 ? geo.size.width - width : x - width / 2
                Text(Self.hour(tick)).font(.system(.caption2)).foregroundStyle(ForgeColor.secondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: width, alignment: i == 0 ? .leading : i == ticks.count - 1 ? .trailing : .center)
                    .offset(x: left)
            }
        }
        .frame(height: 16)
    }

    private static func date(_ minute: Int) -> Date {
        let day = Calendar.current.startOfDay(for: Date())
        let m = ((minute % 1_440) + 1_440) % 1_440
        return Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: day) ?? day
    }

    private static func clock(_ minute: Int) -> String {
        date(minute).formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(AppClock.formattingLocale))
    }

    private static func hour(_ minute: Int) -> String {
        date(minute).formatted(.dateTime.hour().locale(AppClock.formattingLocale))
    }
}
#endif
