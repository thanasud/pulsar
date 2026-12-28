import Foundation
import StrandAnalytics
import WhoopStore

// JournalMoment.swift — time-of-day prompt windows (PLAN_smooth.C.md, C1 + R1-R15).
//
// Pure rules only: no store, no UserDefaults, no wall clock inside. The app layer
// (`JournalMomentStore`) feeds plain values in and persists `Memory`.
//
// Analysis migration required: no. Reads journal state and effects; computes no stored derived values.

public enum JournalMoment {

    // MARK: - Types

    public enum Slot: String, Codable, CaseIterable, Hashable, Sendable {
        case morning
        case afternoon
        case workout
        case evening
    }

    public struct Question: Equatable, Sendable, Identifiable {
        public enum Kind: Equatable, Sendable {
            case yesNo
            case scale
            case cups(presetId: String, mg: Double)
            case take(presets: [JournalBook.Preset])
        }

        public enum Reason: Equatable, Sendable {
            case needsDays(Int)
        }

        public let id: String
        public let day: String
        public let kind: Kind
        public let reason: Reason?
        public let offerStop: Bool
        /// Behaviour ids represented by this block (`[id]` for single entries, open day-check ids for the evening block).
        public let ids: [String]

        public init(id: String, day: String, kind: Kind, reason: Reason? = nil,
                    offerStop: Bool = false, ids: [String]? = nil) {
            self.id = id
            self.day = day
            self.kind = kind
            self.reason = reason
            self.offerStop = offerStop
            self.ids = ids ?? [id]
        }
    }

    public struct WorkoutAsk: Equatable, Sendable {
        public struct Part: Equatable, Codable, Sendable {
            public let startTs: Int
            public let endTs: Int

            public init(startTs: Int, endTs: Int) {
                self.startTs = startTs
                self.endTs = endTs
            }
        }

        public let sessionId: String
        public let sport: String
        public let startTs: Int
        public let endTs: Int
        public let durationS: Int
        public let parts: [Part]
        public let editable: Bool

        public init(sessionId: String, sport: String, startTs: Int, endTs: Int,
                    durationS: Int, parts: [Part] = [], editable: Bool = true) {
            self.sessionId = sessionId
            self.sport = sport
            self.startTs = startTs
            self.endTs = endTs
            self.durationS = durationS
            self.parts = parts
            self.editable = editable
        }
    }

    public struct Ask: Equatable, Sendable {
        public enum Content: Equatable, Sendable {
            case questions([Question])
            case workout(WorkoutAsk)
            case keepAsking(Slot)
        }

        public let slot: Slot
        /// Key for `shownOn`: the calendar day for morning, the session id for a workout (two sessions on one day are
        /// each asked once), the journal day otherwise (R4).
        public let day: String
        public let content: Content

        public var questions: [Question] {
            if case .questions(let qs) = content { return qs }
            return []
        }

        public init(slot: Slot, day: String, content: Content) {
            self.slot = slot
            self.day = day
            self.content = content
        }
    }

    /// Persisted window memory. Codable and tolerant of missing keys (R9).
    public struct Memory: Codable, Equatable, Sendable {
        public var lastShownTs: Int?
        public var shownOn: [Slot: String]
        public var closedInRow: [Slot: Int]
        public var stopped: Set<Slot>
        public var keepAsking: Set<String>
        public var notYet: [String: String]
        public var lastClosedTs: Int?
        public var lastOpenedTs: Int?
        public var skippedWorkouts: Set<String>

        public init(lastShownTs: Int? = nil,
                    shownOn: [Slot: String] = [:],
                    closedInRow: [Slot: Int] = [:],
                    stopped: Set<Slot> = [],
                    keepAsking: Set<String> = [],
                    notYet: [String: String] = [:],
                    lastClosedTs: Int? = nil,
                    lastOpenedTs: Int? = nil,
                    skippedWorkouts: Set<String> = []) {
            self.lastShownTs = lastShownTs
            self.shownOn = shownOn
            self.closedInRow = closedInRow
            self.stopped = stopped
            self.keepAsking = keepAsking
            self.notYet = notYet
            self.lastClosedTs = lastClosedTs
            self.lastOpenedTs = lastOpenedTs
            self.skippedWorkouts = skippedWorkouts
        }

        private enum CodingKeys: String, CodingKey {
            case lastShownTs, shownOn, closedInRow, stopped, keepAsking
            case notYet, lastClosedTs, lastOpenedTs, skippedWorkouts
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            lastShownTs = try c.decodeIfPresent(Int.self, forKey: .lastShownTs)
            let rawShown = try c.decodeIfPresent([String: String].self, forKey: .shownOn) ?? [:]
            shownOn = Dictionary(uniqueKeysWithValues: rawShown.compactMap { k, v in
                Slot(rawValue: k).map { ($0, v) }
            })
            let rawClosed = try c.decodeIfPresent([String: Int].self, forKey: .closedInRow) ?? [:]
            closedInRow = Dictionary(uniqueKeysWithValues: rawClosed.compactMap { k, v in
                Slot(rawValue: k).map { ($0, v) }
            })
            let rawStopped = try c.decodeIfPresent([String].self, forKey: .stopped) ?? []
            stopped = Set(rawStopped.compactMap(Slot.init(rawValue:)))
            keepAsking = try c.decodeIfPresent(Set<String>.self, forKey: .keepAsking) ?? []
            notYet = try c.decodeIfPresent([String: String].self, forKey: .notYet) ?? [:]
            lastClosedTs = try c.decodeIfPresent(Int.self, forKey: .lastClosedTs)
            lastOpenedTs = try c.decodeIfPresent(Int.self, forKey: .lastOpenedTs)
            skippedWorkouts = try c.decodeIfPresent(Set<String>.self, forKey: .skippedWorkouts) ?? []
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encodeIfPresent(lastShownTs, forKey: .lastShownTs)
            try c.encode(Dictionary(uniqueKeysWithValues: shownOn.map { ($0.key.rawValue, $0.value) }), forKey: .shownOn)
            try c.encode(Dictionary(uniqueKeysWithValues: closedInRow.map { ($0.key.rawValue, $0.value) }), forKey: .closedInRow)
            try c.encode(stopped.map(\.rawValue).sorted(), forKey: .stopped)
            try c.encode(keepAsking.sorted(), forKey: .keepAsking)
            try c.encode(notYet, forKey: .notYet)
            try c.encodeIfPresent(lastClosedTs, forKey: .lastClosedTs)
            try c.encodeIfPresent(lastOpenedTs, forKey: .lastOpenedTs)
            try c.encode(skippedWorkouts.sorted(), forKey: .skippedWorkouts)
        }

        // MARK: - Mutations

        public mutating func recordOpened(at nowTs: Int) {
            lastOpenedTs = nowTs
        }

        public mutating func recordShown(_ ask: Ask, at nowTs: Int) {
            lastShownTs = nowTs
            shownOn[ask.slot] = ask.day
        }

        /// Records closing a window. Closing with at least one answer resets `closedInRow[slot]`;
        /// closing without an answer increments it.
        public mutating func recordClosed(slot: Slot, answered: Bool, at nowTs: Int) {
            lastClosedTs = nowTs
            if answered {
                closedInRow[slot] = 0
            } else {
                closedInRow[slot] = (closedInRow[slot] ?? 0) + 1
            }
        }

        public mutating func recordAnswered(slot: Slot) {
            closedInRow[slot] = 0
        }

        /// "Not yet" on coffee: remembered for the evening, never counted as closing (R9).
        public mutating func recordNotYet(id: String, day: String) {
            notYet[id] = day
        }

        /// "Skip" on workout: never asks that session again, never counted as closing (R9).
        public mutating func recordSkipWorkout(_ sessionId: String) {
            skippedWorkouts.insert(sessionId)
        }

        /// "Keep" on the 30-day unchanged prompt (R10).
        public mutating func recordKeepAsking(_ id: String) {
            keepAsking.insert(id)
        }

        /// Response to the "Should this window still come up?" prompt after 3 unanswered closes (R9).
        public mutating func recordKeepWindowResponse(slot: Slot, keep: Bool) {
            if keep {
                closedInRow[slot] = 0
            } else {
                stopped.insert(slot)
            }
        }

        public mutating func setStopped(_ slot: Slot, _ isStopped: Bool) {
            if isStopped {
                stopped.insert(slot)
            } else {
                stopped.remove(slot)
            }
        }
    }

    // MARK: - Constants

    public static let minGapSeconds = 3 * 3_600
    public static let workoutWindowSeconds = 6 * 3_600
    public static let maxQuestions = 3
    public static let closeLimit = 3
    public static let dayCheckBlockId = "day_check"
    public static let coffeePresetId = "coffee_cup"
    public static let coffeePresetMg = 80.0

    /// Night-related questions asked in the morning under yesterday's journal day (C1).
    public static let morningNightOrder: [String] = [
        "sleep_quality_felt",
        "bedroom_warm",
        "screen_in_bed",
        "noisy_night",
        "light_while_sleeping",
        "sleep_mask",
        "earplugs",
        "sleep_sounds",
        "pet_in_bed",
        "shared_bed",
        "slept_elsewhere",
        "read_in_bed",
        "worried_in_bed",
        "went_to_bed_upset",
        "sleep_medication",
    ]

    /// Supplements reserved for the evening rather than the afternoon (R8).
    public static let eveningSupplements: Set<String> = [
        "melatonin", "glycine", "l_theanine", "valerian", "cbd",
    ]

    /// Taken when needed, so no window asks about it (R8).
    public static let neverAsked: Set<String> = ["pain_relief"]

    /// The only medication asked about in the afternoon (R8).
    public static let afternoonMedications: Set<String> = ["adhd_medication"]

    // MARK: - Slot

    /// Time slot for `minuteOfDay`, counted from midnight of `journalDay` (R2, R3).
    /// - Same day (`journalDay == calendarDay`):
    ///   - 04:00-11:59 (240...719): `.morning` once `nightStored` or from 07:00 (420).
    ///   - 12:00-16:59 (720...1019): `.afternoon`.
    ///   - 17:00-20:59 (1020...1259): nil (workout only).
    ///   - 21:00+ (1260+): `.evening`.
    /// - After midnight while `journalDay != calendarDay`:
    ///   - 21:00-03:59 (1260...1679): `.evening`.
    ///   - 04:00+ (1680+): nil (no time window while journal day is still yesterday).
    public static func slot(minuteOfDay: Int, journalDay: String, calendarDay: String,
                            nightStored: Bool = false) -> Slot? {
        if journalDay == calendarDay {
            switch minuteOfDay {
            case 240..<420: return nightStored ? .morning : nil
            case 420..<720: return .morning
            case 720..<1020: return .afternoon
            case 1260...: return .evening
            default: return nil
            }
        }
        // Journal day is still yesterday: evening until 03:59 (1679), then no time window.
        if (1260..<1680).contains(minuteOfDay) { return .evening }
        return nil
    }

    // MARK: - Coffee

    /// Whether coffee is still open for `page`'s journal day: the wearer's journal asks it, the day has no answer and
    /// no caffeine from any source, and a "Not yet" of that day holds it back until the evening. From noon on; the
    /// question windows and Today's "Coffee today?" row both ask this.
    public static func coffeeOpen(page: JournalBook.DayPage, memory: Memory, caffeineLogged: Bool,
                                  hasHistory: Bool, minuteOfDay: Int) -> Bool {
        guard hasHistory, !caffeineLogged, page.canEdit, minuteOfDay >= 720,
              let entry = entryMap(page)["caffeine"], isEligibleEntry(entry),
              entry.askWhenSet != JournalAskWhen.morning.rawValue else { return false }
        let evening = minuteOfDay >= 1260
        let notYet = memory.notYet["caffeine"] == page.day
        if !evening, notYet || entry.askWhenSet == JournalAskWhen.evening.rawValue { return false }
        if eligibleRows(on: page)["caffeine"] != nil { return true }
        return notYet && !(page.dayCheck + page.groups.flatMap(\.rows))
            .contains { $0.id == "caffeine" && $0.state == "answered" }
    }

    // MARK: - Due

    /// Decides whether a moment window should open right now (C1 + R1-R11).
    public static func due(
        now: Date,
        journalDay: String,
        calendarDay: String,
        pageToday: JournalBook.DayPage,
        pageYesterday: JournalBook.DayPage,
        unrated: WorkoutAsk?,
        effects: [BehaviourEffectRow],
        memory: Memory,
        isBusy: Bool,
        hasHistory: Bool,
        sleepAnswered: Bool,
        caffeineLoggedToday: Bool = false,
        nightStored: Bool = false,
        sleepQualitySwitchedOff: Bool = false,
        calendar: Calendar = .current
    ) -> Ask? {
        guard !isBusy else { return nil }
        let nowTs = Int(now.timeIntervalSince1970)
        if let lastShown = memory.lastShownTs, nowTs - lastShown < minGapSeconds {
            return nil
        }

        // Workout wins over every time slot and is available even when `hasHistory` is false.
        if let workout = unrated,
           !memory.stopped.contains(.workout),
           memory.shownOn[.workout] != workout.sessionId,
           !memory.skippedWorkouts.contains(workout.sessionId),
           isWorkoutDue(workout, nowTs: nowTs, lastOpenedTs: memory.lastOpenedTs) {
            if (memory.closedInRow[.workout] ?? 0) >= closeLimit {
                return Ask(slot: .workout, day: workout.sessionId, content: .keepAsking(.workout))
            }
            return Ask(slot: .workout, day: workout.sessionId, content: .workout(workout))
        }

        guard hasHistory,
              let minute = JournalBook.minuteOfDay(for: now, journalDay: journalDay, calendar: calendar),
              let timeSlot = slot(minuteOfDay: minute, journalDay: journalDay, calendarDay: calendarDay,
                                  nightStored: nightStored) else {
            return nil
        }

        let slotDay = timeSlot == .morning ? calendarDay : journalDay
        guard !memory.stopped.contains(timeSlot),
              memory.shownOn[timeSlot] != slotDay else {
            return nil
        }

        if (memory.closedInRow[timeSlot] ?? 0) >= closeLimit {
            return Ask(slot: timeSlot, day: slotDay, content: .keepAsking(timeSlot))
        }

        let coffee = coffeeOpen(page: pageToday, memory: memory, caffeineLogged: caffeineLoggedToday,
                                hasHistory: hasHistory, minuteOfDay: minute)
        let questions: [Question]
        switch timeSlot {
        case .morning:
            questions = morningQuestions(pageYesterday: pageYesterday, pageToday: pageToday,
                                         effects: effects, memory: memory,
                                         sleepAnswered: sleepAnswered,
                                         sleepQualitySwitchedOff: sleepQualitySwitchedOff)
        case .afternoon:
            questions = afternoonQuestions(pageToday: pageToday, effects: effects, memory: memory, coffee: coffee)
        case .evening:
            questions = eveningQuestions(pageToday: pageToday, effects: effects, memory: memory, coffee: coffee)
        case .workout:
            return nil
        }

        guard !questions.isEmpty else { return nil }
        return Ask(slot: timeSlot, day: slotDay, content: .questions(questions))
    }

    // MARK: - Migration

    /// One-time migration from legacy morning-sheet defaults (R15). Runs only when `existingData` is nil.
    public static func migrate(existingData: Data?, morningEnabled: Bool?, morningShownOn: String?,
                               today: String) -> Memory {
        if let existingData, let decoded = try? JSONDecoder().decode(Memory.self, from: existingData) {
            return decoded
        }
        var memory = Memory()
        if morningEnabled == false {
            memory.stopped.insert(.morning)
        }
        if let shownOn = morningShownOn, shownOn == today {
            memory.shownOn[.morning] = today
        }
        return memory
    }

    // MARK: - Private helpers

    private static func isWorkoutDue(_ w: WorkoutAsk, nowTs: Int, lastOpenedTs: Int?) -> Bool {
        guard w.endTs <= nowTs else { return false }
        if nowTs - w.endTs <= workoutWindowSeconds { return true }
        if let opened = lastOpenedTs, w.endTs >= opened { return true }
        return false
    }

    private struct Candidate {
        let id: String
        let day: String
        let kind: Question.Kind
        let ids: [String]
        let sortIndex: Int
        let fixedRank: Int?
    }

    private static func isEligibleRow(_ row: JournalBook.Row) -> Bool {
        if row.state == "open" { return true }
        return row.state == "suggested" && row.basis == JournalPrefill.Basis.yesterday.rawValue
    }

    private static func isEligibleEntry(_ entry: JournalBook.Entry) -> Bool {
        entry.active && !entry.derived && !entry.archived && !neverAsked.contains(entry.id)
            && entry.askWhenSet != JournalAskWhen.whenItHappens.rawValue
    }

    private static func eligibleRows(on page: JournalBook.DayPage) -> [String: JournalBook.Row] {
        guard page.canEdit else { return [:] }
        var out: [String: JournalBook.Row] = [:]
        for row in page.dayCheck + page.groups.flatMap(\.rows) where isEligibleRow(row) {
            out[row.id] = row
        }
        return out
    }

    private static func entryMap(_ pages: JournalBook.DayPage...) -> [String: JournalBook.Entry] {
        var out: [String: JournalBook.Entry] = [:]
        for page in pages {
            for e in page.entries where out[e.id] == nil {
                out[e.id] = e
            }
        }
        return out
    }

    private static func kind(for entry: JournalBook.Entry) -> Question.Kind {
        if entry.id == "caffeine" { return .cups(presetId: coffeePresetId, mg: coffeePresetMg) }
        if entry.isFeeling { return .scale }
        if !entry.presets.isEmpty { return .take(presets: entry.presets) }
        return .yesNo
    }

    private static func morningQuestions(pageYesterday: JournalBook.DayPage, pageToday: JournalBook.DayPage,
                                         effects: [BehaviourEffectRow], memory: Memory,
                                         sleepAnswered: Bool, sleepQualitySwitchedOff: Bool) -> [Question] {
        let yRows = eligibleRows(on: pageYesterday)
        let tRows = eligibleRows(on: pageToday)
        let entries = entryMap(pageYesterday, pageToday)
        var seen = Set<String>()
        var candidates: [Candidate] = []

        // Fixed head: sleep_quality_felt is always asked in morning unless already answered or explicitly switched off.
        if pageYesterday.canEdit, !sleepAnswered, !sleepQualitySwitchedOff {
            let entry = entries["sleep_quality_felt"]
            let askWhen = entry?.askWhenSet
            if askWhen != JournalAskWhen.evening.rawValue && askWhen != JournalAskWhen.whenItHappens.rawValue {
                seen.insert("sleep_quality_felt")
                candidates.append(Candidate(id: "sleep_quality_felt", day: pageYesterday.day, kind: .scale,
                                            ids: ["sleep_quality_felt"],
                                            sortIndex: entry?.sortIndex ?? 0, fixedRank: 0))
            }
        }

        // Answered elsewhere (the rating on the wake day) or switched off: its row may still be open below.
        if sleepAnswered || sleepQualitySwitchedOff { seen.insert("sleep_quality_felt") }

        // Night questions on yesterday's page (R4). The one closest to a first result comes first, the list decides
        // a tie: a fixed place for each would ask the same first two every morning and the later ones never.
        if pageYesterday.canEdit {
            for (idx, id) in morningNightOrder.enumerated() where !seen.contains(id) {
                guard let _ = yRows[id], let entry = entries[id], isEligibleEntry(entry),
                      entry.askWhenSet != JournalAskWhen.evening.rawValue else { continue }
                seen.insert(id)
                candidates.append(Candidate(id: id, day: pageYesterday.day, kind: kind(for: entry),
                                            ids: [id], sortIndex: idx - morningNightOrder.count, fixedRank: nil))
            }
        }

        // Yesterday's day check, missed last evening, is one block here too, not three single questions.
        let openCheck = JournalBehaviourCatalog.dayCheck.compactMap { id -> JournalBook.Entry? in
            guard yRows[id] != nil, let entry = entries[id], isEligibleEntry(entry),
                  entry.askWhenSet != JournalAskWhen.evening.rawValue else { return nil }
            return entry
        }
        if let place = openCheck.map(\.sortIndex).min() {
            openCheck.forEach { seen.insert($0.id) }
            candidates.append(Candidate(id: dayCheckBlockId, day: pageYesterday.day, kind: .scale,
                                        ids: openCheck.map(\.id), sortIndex: place, fixedRank: nil))
        }

        // Remaining eligible rows left open on yesterday. `morning_light` and an own "morning" entry belong to
        // today's page (R4), and the coffee question ("today", "just now") only fits the day it is asked on.
        if pageYesterday.canEdit {
            for (id, _) in yRows where !seen.contains(id) && id != "morning_light" && id != "caffeine" {
                guard let entry = entries[id], isEligibleEntry(entry),
                      entry.askWhenSet != JournalAskWhen.evening.rawValue,
                      !(entry.custom && entry.askWhenSet == JournalAskWhen.morning.rawValue) else { continue }
                seen.insert(id)
                candidates.append(Candidate(id: id, day: pageYesterday.day, kind: kind(for: entry),
                                            ids: [id], sortIndex: entry.sortIndex, fixedRank: nil))
            }
        }

        // Morning-only entries on today's page (R4: morning_light and own morning entries).
        if pageToday.canEdit {
            for (id, _) in tRows where !seen.contains(id) {
                guard let entry = entries[id], isEligibleEntry(entry),
                      entry.askWhenSet != JournalAskWhen.evening.rawValue,
                      id == "morning_light" || (entry.custom && entry.askWhenSet == JournalAskWhen.morning.rawValue) else { continue }
                seen.insert(id)
                candidates.append(Candidate(id: id, day: pageToday.day, kind: kind(for: entry),
                                            ids: [id], sortIndex: entry.sortIndex, fixedRank: nil))
            }
        }

        return finalize(candidates, effects: effects, memory: memory)
    }

    private static func afternoonQuestions(pageToday: JournalBook.DayPage,
                                           effects: [BehaviourEffectRow], memory: Memory,
                                           coffee: Bool) -> [Question] {
        guard pageToday.canEdit else { return [] }
        let rows = eligibleRows(on: pageToday)
        let entries = entryMap(pageToday)
        var seen = Set<String>()
        var candidates: [Candidate] = []

        func allowAfternoon(_ entry: JournalBook.Entry) -> Bool {
            isEligibleEntry(entry)
                && entry.askWhenSet != JournalAskWhen.evening.rawValue
                && entry.askWhenSet != JournalAskWhen.morning.rawValue
        }

        // Fixed head: caffeine (`coffeeOpen`, R1).
        if coffee, let entry = entries["caffeine"] {
            seen.insert("caffeine")
            candidates.append(Candidate(id: "caffeine", day: pageToday.day,
                                        kind: .cups(presetId: coffeePresetId, mg: coffeePresetMg),
                                        ids: ["caffeine"], sortIndex: entry.sortIndex, fixedRank: 0))
        }

        // morning_light if still open.
        if let entry = entries["morning_light"], allowAfternoon(entry), rows["morning_light"] != nil {
            seen.insert("morning_light")
            candidates.append(Candidate(id: "morning_light", day: pageToday.day, kind: .yesNo,
                                        ids: ["morning_light"], sortIndex: entry.sortIndex, fixedRank: 1))
        }

        // Active supplements (excluding evening ones) and allowed medication (R8).
        for (id, _) in rows where !seen.contains(id) {
            guard let entry = entries[id], allowAfternoon(entry) else { continue }
            let isAfternoonSupplement = entry.category == JournalBehaviourCategory.supplements.rawValue
                && !eveningSupplements.contains(id)
            let isAfternoonMedication = entry.category == JournalBehaviourCategory.medication.rawValue
                && afternoonMedications.contains(id)
            guard isAfternoonSupplement || isAfternoonMedication else { continue }
            seen.insert(id)
            candidates.append(Candidate(id: id, day: pageToday.day, kind: kind(for: entry),
                                        ids: [id], sortIndex: entry.sortIndex, fixedRank: nil))
        }

        return finalize(candidates, effects: effects, memory: memory)
    }

    private static func eveningQuestions(pageToday: JournalBook.DayPage,
                                         effects: [BehaviourEffectRow], memory: Memory,
                                         coffee: Bool) -> [Question] {
        guard pageToday.canEdit else { return [] }
        let rows = eligibleRows(on: pageToday)
        let entries = entryMap(pageToday)
        var seen = Set<String>()
        var candidates: [Candidate] = []

        // Questions about the night describe the night after this journal day, which has not happened yet.
        func allowEvening(_ entry: JournalBook.Entry) -> Bool {
            isEligibleEntry(entry) && entry.askWhenSet != JournalAskWhen.morning.rawValue
                && (!morningNightOrder.contains(entry.id) || entry.askWhenSet == JournalAskWhen.evening.rawValue)
        }

        // Fixed head 1: mood, tension, energy as ONE block.
        let openCheck = JournalBehaviourCatalog.dayCheck.filter { id in
            guard rows[id] != nil, let entry = entries[id], allowEvening(entry) else { return false }
            return true
        }
        if !openCheck.isEmpty {
            openCheck.forEach { seen.insert($0) }
            candidates.append(Candidate(id: dayCheckBlockId, day: pageToday.day, kind: .scale,
                                        ids: openCheck, sortIndex: -1, fixedRank: 0))
        }

        // Fixed head 2: alcohol.
        if let entry = entries["alcohol"], allowEvening(entry), rows["alcohol"] != nil {
            seen.insert("alcohol")
            candidates.append(Candidate(id: "alcohol", day: pageToday.day, kind: kind(for: entry),
                                        ids: ["alcohol"], sortIndex: entry.sortIndex, fixedRank: 1))
        }

        // Fixed head 3: caffeine (`coffeeOpen`). Closed, it does not come back with the remaining entries either.
        seen.insert("caffeine")
        if coffee, let entry = entries["caffeine"] {
            candidates.append(Candidate(id: "caffeine", day: pageToday.day,
                                        kind: .cups(presetId: coffeePresetId, mg: coffeePresetMg),
                                        ids: ["caffeine"], sortIndex: entry.sortIndex, fixedRank: 2))
        }

        // Remaining eligible open entries on today's page.
        for (id, _) in rows where !seen.contains(id) {
            guard let entry = entries[id], allowEvening(entry) else { continue }
            seen.insert(id)
            candidates.append(Candidate(id: id, day: pageToday.day, kind: kind(for: entry),
                                        ids: [id], sortIndex: entry.sortIndex, fixedRank: nil))
        }

        return finalize(candidates, effects: effects, memory: memory)
    }

    private static func finalize(_ candidates: [Candidate], effects: [BehaviourEffectRow],
                                 memory: Memory) -> [Question] {
        // R10: same resolver as Journal page (`JournalInsights.progress`), only for the first result ("tendency").
        let firstResultDays: [String: Int] = Dictionary(
            JournalInsights.progress(effects)
                .filter { $0.nextStage == "tendency" }
                .map { ($0.behaviourId, $0.daysNeeded) },
            uniquingKeysWith: min
        )
        let unchangedIds = Set(effects.filter { $0.kind == "occurrence" && $0.unchanged30 }.map(\.behaviourId))

        let sorted = candidates.sorted { a, b in
            switch (a.fixedRank, b.fixedRank) {
            case let (ra?, rb?): return ra < rb
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil):
                let da = firstResultDays[a.id] ?? Int.max
                let db = firstResultDays[b.id] ?? Int.max
                if da != db { return da < db }
                if a.sortIndex != b.sortIndex { return a.sortIndex < b.sortIndex }
                return a.id < b.id
            }
        }

        var offeredStop = false
        return sorted.prefix(maxQuestions).map { c in
            let reason = firstResultDays[c.id].map { Question.Reason.needsDays($0) }
            let canOfferStop = !offeredStop && c.ids.count == 1
                && unchangedIds.contains(c.id) && !memory.keepAsking.contains(c.id)
            if canOfferStop { offeredStop = true }
            return Question(id: c.id, day: c.day, kind: c.kind, reason: reason,
                            offerStop: canOfferStop, ids: c.ids)
        }
    }
}
