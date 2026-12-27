import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

/// What a new wearer is still waiting for, behind the first-week line on Today: each reading that needs a number of
/// nights, and how many are left. One resolver for both apps (Android reads it through `today.whatIsComing`).
///
/// It asks the engine that owns each reading and copies no threshold: `RecoveryScorer.calibrationNights` over
/// `Baselines.minNightsSeed` for Charge (the count the ring shows), `BedtimeRegularity` for the bedtime, `HRVWeek` for
/// the weekly HRV and the gap AgeLess stored for itself, against `HealthspanWindow.minimumNights`.
///
/// Analysis migration required: no. Presentation of values already stored.
enum WhatIsComing {
    enum Item: String, CaseIterable { case charge, bedtime, weeklyHRV, ageLess }

    enum Progress: Equatable {
        case ready
        case nights(Int)
        /// Nights are not what is missing: the profile has no sex set, which AgeLess compares by.
        case profile
        /// Nights are not what is missing: another measure is, and the AgeLess page names it.
        case onItsPage
    }

    struct Row: Equatable {
        let item: Item
        let progress: Progress
    }

    /// `days` oldest first, back to at least `HRVWeek.usualDays`. `sleeps` as the bedtime card reads them.
    /// `ageLessGap` is what the last analysis stored about its missing age, nil without one; `hasAgeLess` whether an
    /// age is stored. `now` is the one clock.
    static func rows(days: [DailyMetric], sleeps: [CachedSleepSession], ageLessGap: HealthspanWindow.Gap?, hasAgeLess: Bool,
                     hasSex: Bool, now: Date) -> [Row] {
        let today = LogicalDay.key(now)
        let recorded = days.filter { $0.day <= today }
        return Item.allCases.map { item in
            let progress: Progress
            switch item {
            case .charge:
                let nights = RecoveryScorer.calibrationNights(nightlyHrv: recorded.map(\.avgHrv), dayKeys: recorded.map(\.day),
                                                              hasRecovery: recorded.last { $0.day == today }?.recovery != nil)
                progress = nights.map { .nights(Baselines.minNightsSeed - $0) } ?? .ready
            case .bedtime:
                let offset = TimeZone.current.secondsFromGMT(for: now)
                let onsets = BedtimeRegularity.onsets(
                    sessions: sleeps.map { SleepTimingConsistency.Interval(start: $0.effectiveStartTs, end: $0.endTs) },
                    offsetSec: offset) { StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval($0))) }
                let end = StoreReader.localDayKey(now)
                progress = left(BedtimeRegularity.minimumNights, have: onsets.filter { $0.day <= end }.count)
            case .weeklyHRV:
                let nights = recorded.compactMap { day in day.avgHrv.map { (day: day.day, ms: $0) } }
                switch HRVWeek.read(nights, today: today) {
                case .reading: progress = .ready
                case .moreNights(let missing): progress = .nights(missing)
                }
            case .ageLess:
                if hasAgeLess { progress = .ready; break }
                // Before the first analysis stored a gap, the nights with a sleep length stand in for its count.
                let have = ageLessGap?.nights ?? recorded.filter { $0.totalSleepMin != nil }.count
                switch left(HealthspanWindow.minimumNights, have: have) {
                case .nights(let missing): progress = .nights(missing)
                default: progress = hasSex ? .onItsPage : .profile
                }
            }
            return Row(item: item, progress: progress)
        }
    }

    /// The list goes once everything in it is there.
    static func isComplete(_ rows: [Row]) -> Bool { rows.allSatisfy { $0.progress == .ready } }

    private static func left(_ needed: Int, have: Int) -> Progress { have >= needed ? .ready : .nights(needed - have) }

    // MARK: Words

    static var title: String { String(localized: "What is still coming") }
    static var footer: String { String(localized: "Every night with your strap counts.") }

    static func name(_ item: Item) -> String {
        switch item {
        case .charge: return String(localized: "Charge")
        case .bedtime: return String(localized: "Your usual bedtime")
        case .weeklyHRV: return String(localized: "Your HRV over the week")
        case .ageLess: return String(localized: "AgeLess")
        }
    }

    static func detail(_ item: Item) -> String {
        switch item {
        case .charge: return String(localized: "How rested you are, against your own usual")
        case .bedtime: return String(localized: "When you usually fall asleep and how steady that is")
        case .weeklyHRV: return String(localized: "Whether your week is below, in or above your usual range")
        case .ageLess: return String(localized: "How old your sleep, movement and heart make you")
        }
    }

    static func status(_ progress: Progress) -> String {
        switch progress {
        case .ready: return String(localized: "Ready")
        case .nights(let nights): return HRVWeekText.moreNights(nights)
        case .profile: return String(localized: "Needs your sex in your profile")
        case .onItsPage: return String(localized: "Its page says what is missing")
        }
    }
}
