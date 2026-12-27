// i18n: data
import Foundation
import StrandAnalytics
import WhoopStore

/// The jet-lag plan (Forge wave 2): when the phone's own time zone moves by two hours or more, Forge offers a day by
/// day plan once, through the conversation ledger; a trip can also be entered ahead. The plan steps the wearer's usual
/// sleep window (from their own nights) toward the new local time at about an hour a day, with light to seek and to
/// avoid, from the published phase-response rule `CircadianEngine.planShift` already carries. General guidance, not a
/// measurement: nothing here reads the body clock.
///
/// No location and no network: the only input about travel is the device's UTC offset, which the host passes in, as it
/// passes the clock. Pure over plain values, so the iPhone and Android (ops `jetlag.*`) read one answer; the store glue
/// is `JetLagBook`. Analysis migration required: no.
public enum JetLag {
    /// A move of at least this many minutes against the zone the phone was last seen in is a trip worth a plan.
    public static let thresholdMinutes = 120
    /// A trip entered ahead needs at least this shift for a plan: less is absorbed within a day.
    public static let minimumPlanMinutes = 60
    /// A planned trip and the detected move it explains may be this many days apart.
    public static let plannedSlackDays = 2
    /// After this many days in a zone its own nights are the usual ones: as many as the usual window reads.
    public static let settledStayDays = UsualSleepWindow.nightsConsidered
    /// The body clock's own pace, as the plan's (`CircadianEngine.planShift`).
    public static let bodyMinutesPerDay = 60

    public enum Source: String, Codable, Sendable { case detected, planned }

    /// Where the body clock stood at the last move, and the nights that still say what is usual. A short stay changes
    /// neither quickly: someone back from three days away has moved about three hours, and their usual nights are
    /// those before they left.
    public struct Body: Codable, Equatable, Sendable {
        /// The UTC offset the body clock was at when the zone changed.
        public let offsetMinutes: Int
        /// The zone and the last moment of the nights the usual window is read from.
        public let usualOffsetMinutes: Int
        public let usualUntil: Int
        /// The day of that move.
        public let day: String
        public init(offsetMinutes: Int, usualOffsetMinutes: Int, usualUntil: Int, day: String) {
            self.offsetMinutes = offsetMinutes; self.usualOffsetMinutes = usualOffsetMinutes
            self.usualUntil = usualUntil; self.day = day
        }
    }

    /// One trip: from the zone the phone was in to the new one, and the day it starts.
    public struct Trip: Codable, Equatable, Sendable {
        public let id: String
        /// UTC offsets in minutes (east positive).
        public let homeOffsetMinutes: Int
        public let destinationOffsetMinutes: Int
        /// The travel day (`yyyy-MM-dd`): the plan's first day, counted in the destination's days.
        public let startDay: String
        /// When the trip was detected or entered (epoch seconds).
        public let createdAt: Int
        public let source: Source
        /// "Don't offer for this trip": Today stays quiet about it; the page still shows it.
        public var declined: Bool
        /// Set when the trip begins during a short stay; nil when the body clock was settled where the trip starts.
        public var body: Body?

        public init(id: String, homeOffsetMinutes: Int, destinationOffsetMinutes: Int, startDay: String, createdAt: Int,
                    source: Source, declined: Bool = false, body: Body? = nil) {
            self.id = id; self.homeOffsetMinutes = homeOffsetMinutes
            self.destinationOffsetMinutes = destinationOffsetMinutes; self.startDay = startDay
            self.createdAt = createdAt; self.source = source; self.declined = declined
            self.body = body
        }

        /// The shortest shift in minutes, east positive, in (-720, 720].
        public var shiftMinutes: Int { JetLag.signedDelta(from: homeOffsetMinutes, to: destinationOffsetMinutes) }

        /// What the body clock still has to move, east positive: less than the clocks moved after a short stay.
        public var bodyShiftMinutes: Int {
            JetLag.signedDelta(from: body?.offsetMinutes ?? homeOffsetMinutes, to: destinationOffsetMinutes)
        }
    }

    /// What is kept between looks: the zone the phone was last seen in and the one trip.
    public struct State: Codable, Equatable, Sendable {
        public var settledOffsetMinutes: Int?
        public var trip: Trip?
        /// The last move, kept apart from the trip, which the wearer can remove.
        public var body: Body?
        public init(settledOffsetMinutes: Int? = nil, trip: Trip? = nil, body: Body? = nil) {
            self.settledOffsetMinutes = settledOffsetMinutes; self.trip = trip; self.body = body
        }
    }

    /// The signed shortest distance in minutes from one UTC offset to another, in (-720, 720].
    public static func signedDelta(from a: Int, to b: Int) -> Int {
        var d = (b - a) % 1_440
        if d > 720 { d -= 1_440 }
        if d <= -720 { d += 1_440 }
        return d
    }

    // MARK: - The body clock

    /// Where the body clock stands when the wearer leaves `offsetMinutes` on `day`: moved toward it by an hour for each
    /// day since the last move. nil once they stayed long enough to be settled there, or without an earlier move.
    static func body(_ last: Body?, leaving offsetMinutes: Int, on day: String) -> Body? {
        guard let last, let stay = ConversationLedger.dayGap(from: last.day, to: day), stay >= 0,
              stay < settledStayDays else { return nil }
        let left = signedDelta(from: last.offsetMinutes, to: offsetMinutes)
        let moved = min(abs(left), stay * bodyMinutesPerDay) * left.signum()
        return Body(offsetMinutes: last.offsetMinutes + moved, usualOffsetMinutes: last.usualOffsetMinutes,
                    usualUntil: last.usualUntil, day: day)
    }

    // MARK: - Detection

    public struct Observation: Equatable, Sendable {
        public let state: State
        /// The trip this look detected, nil when nothing new happened.
        public let detected: Trip?
    }

    /// One look at the device's zone. The first look only records it; a small move (daylight saving, a border) is
    /// taken over quietly; a move of `thresholdMinutes` or more is a trip, unless it is the trip the wearer entered for
    /// about now.
    public static func observe(_ state: State, deviceOffsetMinutes: Int, today: String, now: Int) -> Observation {
        var next = state
        next.settledOffsetMinutes = deviceOffsetMinutes
        guard let settled = state.settledOffsetMinutes else { return Observation(state: next, detected: nil) }
        let delta = signedDelta(from: settled, to: deviceOffsetMinutes)
        guard abs(delta) >= thresholdMinutes else { return Observation(state: next, detected: nil) }
        let body = body(state.body, leaving: settled, on: today)
        next.body = body ?? Body(offsetMinutes: settled, usualOffsetMinutes: settled, usualUntil: now, day: today)
        if let planned = state.trip, planned.source == .planned,
           signedDelta(from: planned.destinationOffsetMinutes, to: deviceOffsetMinutes) == 0,
           let gap = ConversationLedger.dayGap(from: planned.startDay, to: today), abs(gap) <= plannedSlackDays {
            // From here on the nights are in the new zone: what is usual stays what it was.
            next.trip?.body = next.body
            return Observation(state: next, detected: nil)
        }
        let trip = Trip(id: "\(today).\(settled).\(deviceOffsetMinutes)", homeOffsetMinutes: settled,
                        destinationOffsetMinutes: deviceOffsetMinutes, startDay: today, createdAt: now, source: .detected, body: body)
        next.trip = trip
        return Observation(state: next, detected: trip)
    }

    /// A trip the wearer enters ahead: from the zone they live in now to `destinationOffsetMinutes`, starting `startDay`.
    public static func planned(homeOffsetMinutes: Int, destinationOffsetMinutes: Int, startDay: String,
                               now: Int, body: Body? = nil) -> Trip {
        Trip(id: "planned.\(startDay).\(homeOffsetMinutes).\(destinationOffsetMinutes)",
             homeOffsetMinutes: homeOffsetMinutes, destinationOffsetMinutes: destinationOffsetMinutes,
             startDay: startDay, createdAt: now, source: .planned, body: body)
    }

    // MARK: - The usual window

    /// The wearer's usual sleep window in the home zone's clock, and the main nights it rests on. With fewer than
    /// `UsualSleepWindow.minimumNights` nights it is the standard 23:00 to 07:00 and `nights` is 0.
    public struct UsualWindow: Codable, Equatable, Sendable {
        public let bedMinute: Int
        public let wakeMinute: Int
        public let nights: Int
        public init(bedMinute: Int, wakeMinute: Int, nights: Int) {
            self.bedMinute = bedMinute; self.wakeMinute = wakeMinute; self.nights = nights
        }
    }

    /// The window from the main nights (start and end, epoch seconds) that ended by `cutoff`, read on the home zone's
    /// clock: the shared `UsualSleepWindow` rule (the longest night per wake day, the last 14, the clock median).
    public static func usualWindow(nights: [(start: Int, end: Int)], endingBy cutoff: Int,
                                   homeOffsetMinutes: Int) -> UsualWindow {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: homeOffsetMinutes * 60) ?? TimeZone(identifier: "UTC")!
        guard let measured = UsualSleepWindow.measured(nights: nights, endingBy: cutoff, calendar: calendar) else {
            let standard = UsualSleepWindow.fallback
            return UsualWindow(bedMinute: standard.startMinute, wakeMinute: standard.endMinute, nights: 0)
        }
        // The same nights the window was read from: one per wake day, at least the minimum length, the last 14.
        let wakeDays = Set(nights.filter { $0.end <= cutoff && $0.end - $0.start >= UsualSleepWindow.minimumNightSeconds }
            .map { calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval($0.end))) })
        return UsualWindow(bedMinute: measured.startMinute, wakeMinute: measured.endMinute,
                           nights: min(wakeDays.count, UsualSleepWindow.nightsConsidered))
    }

    // MARK: - The plan

    public enum Direction: String, Codable, Sendable { case earlier, later, none }

    /// One day of the plan, every time on the destination's local clock (minutes after midnight).
    public struct Day: Codable, Equatable, Sendable {
        /// 1-based.
        public let index: Int
        /// `yyyy-MM-dd`, in the destination's days.
        public let day: String
        public let bedMinute: Int
        public let wakeMinute: Int
        /// Bright light, ideally daylight, helps here.
        public let lightStartMinute: Int
        public let lightEndMinute: Int
        /// Keep the light low here.
        public let dimStartMinute: Int
        public let dimEndMinute: Int
        /// The last coffee that is mostly gone by bedtime, from the caffeine log's own decay model; nil without one.
        public let caffeineCutoffMinute: Int?
    }

    public struct Plan: Codable, Equatable, Sendable {
        public let trip: Trip
        public let direction: Direction
        /// The trip's shift, east positive, for the words. The days follow the body clock's own (`bodyShiftMinutes`).
        public let shiftMinutes: Int
        /// What it rests on.
        public let usual: UsualWindow
        public let days: [Day]
        public var endDay: String? { days.last?.day }
    }

    /// The day by day plan for `trip` from the wearer's usual window. Day 1 is the travel day; the last day is the
    /// usual window on local time. `CircadianEngine.planShift` decides the steps (about an hour a day) and where the
    /// light goes; this places them on the destination's clock and dates. `caffeineLeadMinutes` is the caffeine
    /// model's lead before bedtime (`CaffeineDecay.cutoffLeadHours`, which this package cannot see), nil for none.
    public static func plan(trip: Trip, usual: UsualWindow, caffeineLeadMinutes: Int?) -> Plan {
        let shift = trip.bodyShiftMinutes
        guard abs(shift) >= minimumPlanMinutes else {
            return Plan(trip: trip, direction: .none, shiftMinutes: trip.shiftMinutes, usual: usual, days: [])
        }
        let engine = CircadianEngine.planShift(shiftHours: Double(shift) / 60,
                                               currentSleepHour: Double(usual.bedMinute) / 60,
                                               currentWakeHour: Double(usual.wakeMinute) / 60)
        let earlier = engine.direction == .advance
        // The engine steps the home clock; the destination's clock is that plus the shift.
        func local(_ hour: Double) -> Int { wrap(Int((hour * 60).rounded()) + shift) }
        let days = engine.days.map { d -> Day in
            let bed = local(d.targetSleepHour)
            let wake = local(d.targetWakeHour)
            // Advancing: the evening before bed stays dim. Delaying: the first hours after waking do.
            let dimStart = earlier ? local(d.dimFromHour) : wake
            let dimEnd = earlier ? bed : wrap(wake + 120)
            return Day(index: d.dayIndex, day: ConversationLedger.day(trip.startDay, minus: -(d.dayIndex - 1)),
                       bedMinute: bed, wakeMinute: wake,
                       lightStartMinute: local(d.brightLightStartHour), lightEndMinute: local(d.brightLightEndHour),
                       dimStartMinute: dimStart, dimEndMinute: dimEnd,
                       caffeineCutoffMinute: caffeineLeadMinutes.map { wrap(bed - $0) })
        }
        return Plan(trip: trip, direction: earlier ? .earlier : .later, shiftMinutes: trip.shiftMinutes, usual: usual, days: days)
    }

    // MARK: - Today

    /// What Today's card shows on `today`: the plan's day, nil when no plan day falls on it or the trip was declined.
    public struct Card: Codable, Equatable, Sendable {
        public let plan: Plan
        public let day: Day
        public var totalDays: Int { plan.days.count }
    }

    public static func card(plan: Plan, today: String) -> Card? {
        guard !plan.trip.declined, let day = plan.days.first(where: { $0.day == today }) else { return nil }
        return Card(plan: plan, day: day)
    }

    /// The ledger's view of the card: a task the wearer can act on, about travel, said once per trip (an entry that
    /// was said keeps its place across the plan's days; one put away stays away).
    public static let cardKind = "jetLag"
    public static func cardID(_ trip: Trip) -> String { "jetLag.\(trip.id)" }
    public static func cardCandidate(_ trip: Trip) -> ConversationLedger.Candidate {
        ConversationLedger.Candidate(id: cardID(trip), kind: cardKind, topic: "travel", moment: .day, channel: .card,
                                     priority: .progress, sort: .task)
    }

    /// The one notification per trip: a sleep notice, at the progress stage, so "important only" holds it.
    public static func pushID(_ trip: Trip) -> String { "jetLag.push.\(trip.id)" }
    public static func pushCandidate(_ trip: Trip) -> ConversationLedger.Candidate {
        NotificationVoice.sleepNotices.candidate(id: pushID(trip), priority: .progress)
    }

    /// Wraps minutes into [0, 1440).
    static func wrap(_ minute: Int) -> Int { ((minute % 1_440) + 1_440) % 1_440 }
}

// MARK: - The store

/// The jet-lag state over one store, kept in the conversation's own preferences (no table of its own): the zone the
/// phone was last seen in and the one trip. Both phones go through here.
public struct JetLagBook: Sendable {
    public let store: WhoopStore
    public init(store: WhoopStore) { self.store = store }

    public static let stateKey = "jetLag.state"

    public func state() async -> JetLag.State {
        guard let raw = (try? await store.conversationPreferences())?[Self.stateKey],
              let data = raw.data(using: .utf8),
              let state = try? JSONDecoder().decode(JetLag.State.self, from: data) else { return JetLag.State() }
        return state
    }

    public func save(_ state: JetLag.State) async {
        guard let data = try? JSONEncoder().encode(state), let raw = String(data: data, encoding: .utf8) else { return }
        try? await store.setConversationPreference(Self.stateKey, raw)
    }

    /// One look at the device's zone (`JetLag.observe`), kept. Returns the trip it detected, if any.
    @discardableResult
    public func observe(deviceOffsetMinutes: Int, today: String, now: Int) async -> JetLag.Trip? {
        let before = await state()
        let seen = JetLag.observe(before, deviceOffsetMinutes: deviceOffsetMinutes, today: today, now: now)
        if seen.state != before { await save(seen.state) }
        return seen.detected
    }

    /// Enters a trip ahead; it replaces any earlier one.
    @discardableResult
    public func planTrip(homeOffsetMinutes: Int, destinationOffsetMinutes: Int, startDay: String,
                         now: Int) async -> JetLag.Trip {
        var s = await state()
        let trip = JetLag.planned(homeOffsetMinutes: homeOffsetMinutes, destinationOffsetMinutes: destinationOffsetMinutes,
                                  startDay: startDay, now: now,
                                  body: JetLag.body(s.body, leaving: homeOffsetMinutes, on: startDay))
        s.trip = trip
        await save(s)
        return trip
    }

    /// "Don't offer for this trip": Today's card goes and stays away, and no notification follows.
    public func decline(now: Int) async {
        var s = await state()
        guard var trip = s.trip else { return }
        trip.declined = true
        s.trip = trip
        await save(s)
        await ConversationLedger.Book(store: store).putAway(JetLag.cardID(trip), now: now)
    }

    /// Removes the trip; the zone the phone was last seen in stays.
    public func removeTrip() async {
        var s = await state()
        s.trip = nil
        await save(s)
    }

    /// The plan for the stored trip, nil without one. The usual window is read from the nights before the trip was
    /// detected (afterwards they are in the new zone and unsettled); for a trip entered ahead, from the nights so far;
    /// after a short stay, from those before the wearer left.
    public func plan(reader: StoreReader, now: Int, caffeineLeadMinutes: Int?) async -> JetLag.Plan? {
        guard let trip = await state().trip else { return nil }
        let cutoff = min(now, trip.body?.usualUntil ?? (trip.source == .detected ? trip.createdAt : now))
        let nights = await EnergyModelRefresh.sleepIntervals(
            reader: reader, from: cutoff - (UsualSleepWindow.nightsConsidered + 2) * 86_400, to: cutoff)
        let usual = JetLag.usualWindow(nights: nights, endingBy: cutoff,
                                       homeOffsetMinutes: trip.body?.usualOffsetMinutes ?? trip.homeOffsetMinutes)
        return JetLag.plan(trip: trip, usual: usual, caffeineLeadMinutes: caffeineLeadMinutes)
    }

    /// Today's card: the plan's day for `today`, when the ledger lets the card speak. Asking records it, so the voices
    /// after it see the day's card.
    public func card(reader: StoreReader, today: String, now: Int, caffeineLeadMinutes: Int?) async -> JetLag.Card? {
        guard let plan = await plan(reader: reader, now: now, caffeineLeadMinutes: caffeineLeadMinutes),
              let card = JetLag.card(plan: plan, today: today) else { return nil }
        let verdict = await ConversationLedger.Book(store: store).ask(JetLag.cardCandidate(plan.trip), today: today, now: now)
        return verdict.speaks ? card : nil
    }

    /// Whether the one notification for `trip` may go out now: not when it went out before or the card already spoke
    /// inside the app, and only when the ledger lets it (the dial, a pause, the sleep notices' switch). Recorded when
    /// it may.
    public func mayNotify(_ trip: JetLag.Trip, today: String, now: Int) async -> Bool {
        // Back from a night away the clocks moved and the body did not: nothing to plan, nothing to say.
        guard !trip.declined, abs(trip.bodyShiftMinutes) >= JetLag.minimumPlanMinutes,
              (try? await store.conversationEntry(id: JetLag.pushID(trip))) == nil,
              (try? await store.conversationEntry(id: JetLag.cardID(trip))) == nil else { return false }
        return await ConversationLedger.Book(store: store).ask(JetLag.pushCandidate(trip), today: today, now: now).speaks
    }
}
