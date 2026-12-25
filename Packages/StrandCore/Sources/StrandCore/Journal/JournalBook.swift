import Foundation
import StrandAnalytics
import WhoopStore

// JournalBook.swift — the journal as both apps show and edit it (journal plan 2026-12-07, sections 2 and 3H).
//
// Everything a journal screen needs is built here, once, so the iPhone and Android pages render the same rows from
// the same rules: which behaviours are asked and in which section, what is prefilled and why, the order of the
// categories, the names in the app's language, and every write (an answer, another intake, confirming the day,
// "the rest is no", a stack, sorting a wording). The values are Codable so `NoopCoreJNI` hands them to Android
// unchanged; the screens hold no journal logic of their own.
//
// Analysis migration required: no. It reads and writes the wearer's inputs; the effects are derived elsewhere.

public enum JournalBook {

    // MARK: - Entries

    public struct Step: Codable, Equatable, Sendable {
        public let value: Int
        public let emoji: String
        public let word: String
    }

    public struct Preset: Codable, Equatable, Sendable {
        public let id: String
        public let amount: Double
        public let name: String
    }

    /// One behaviour, catalogue or own, with the wearer's settings applied and named in the app's language.
    public struct Entry: Codable, Equatable, Sendable, Identifiable {
        public let id: String
        public let custom: Bool
        public let category: String
        public let categoryName: String
        public let kind: String
        /// `amount`, `time`, `duration`, `scale`, in that order where captured.
        public let captures: [String]
        public let unit: String?
        public let unitName: String?
        public let presets: [Preset]
        public let section: String
        public let askWhen: String
        /// The wearer's explicit `JournalAskWhen` choice, or nil when unset (`askWhen` still defaults to `"morning"`).
        public var askWhenSet: String? = nil
        public let symbol: String
        public let name: String
        public let isFeeling: Bool
        public let steps: [Step]
        public let active: Bool
        public let archived: Bool
        public let coachPrivate: Bool
        public let autoMissingIsNo: Bool
        public let autoSources: [String]
        public let derived: Bool
        public let sortIndex: Int
        /// The entry this one was merged into; it is archived meanwhile and "Separate" brings it back.
        public var mergedInto: String? = nil
        /// The step its amount is compared in, written with its unit ("200 mg", "10 min"), for the effect lines.
        public var effectStep: String? = nil
        /// The unit for exactly one ("drink" beside `unitName`'s "drinks"), so "1 drink" reads right on both phones.
        public var unitNameOne: String? = nil

        /// The unit word for `count`: the one form for exactly one, `unitName` otherwise.
        public func unitName(count: Double) -> String? { count == 1 ? (unitNameOne ?? unitName) : unitName }
    }

    /// The catalogue plus the wearer's own behaviours. Pulsar asks the day check and what the wearer turned on,
    /// nothing else: an answer alone does not make a question come back.
    public static func entries(settings: [JournalBehaviourSetting], languageTag: String) -> [Entry] {
        JournalAnswers.rememberOwnNames(settings)
        let byId = Dictionary(settings.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
        var out: [Entry] = []
        for (index, def) in JournalBehaviourCatalog.all.enumerated() {
            let s = byId[def.id]
            let category = s?.category.flatMap(JournalBehaviourCategory.init(rawValue:)) ?? def.category
            out.append(Entry(
                id: def.id, custom: false, category: category.rawValue,
                categoryName: JournalBehaviourNames.categoryName(category, languageTag: languageTag),
                kind: def.kind.rawValue, captures: captureNames(def.captures), unit: def.unit?.rawValue,
                unitName: def.unit.map { JournalBehaviourNames.unitName($0, languageTag: languageTag) },
                presets: def.presets.map {
                    Preset(id: $0.id, amount: $0.amount, name: JournalBehaviourNames.presetName($0.id, languageTag: languageTag) ?? "")
                },
                section: s?.section ?? def.section.rawValue, askWhen: s?.askWhen ?? JournalAskWhen.morning.rawValue,
                askWhenSet: s?.askWhen,
                symbol: def.symbol,
                name: s?.nameOverride.flatMap { $0.isEmpty ? nil : $0 }
                    ?? JournalBehaviourNames.name(def.id, languageTag: languageTag) ?? def.id,
                isFeeling: def.isFeeling,
                steps: def.isFeeling ? steps(def.id, languageTag: languageTag) : [],
                active: s?.active ?? JournalBehaviourCatalog.dayCheck.contains(def.id), archived: s?.archived ?? false,
                coachPrivate: s?.coachPrivate ?? category.isCoachPrivateByDefault,
                autoMissingIsNo: s?.autoMissingIsNo ?? false, autoSources: def.autoSources.map(\.rawValue),
                derived: def.kind == .derived, sortIndex: s?.sortIndex ?? index, mergedInto: s?.mergedInto))
        }
        for s in settings where s.custom {
            let category = s.category.flatMap(JournalBehaviourCategory.init(rawValue:)) ?? .other
            let captures = s.capturesJSON.flatMap { Int($0) }.map(JournalCaptures.init(rawValue:)) ?? []
            let unit = s.unit.flatMap(JournalUnit.init(rawValue:))
            let presets = (s.presetsJSON.flatMap { try? JSONDecoder().decode([JournalPreset].self, from: Data($0.utf8)) }) ?? []
            out.append(Entry(
                id: s.id, custom: true, category: category.rawValue,
                categoryName: JournalBehaviourNames.categoryName(category, languageTag: languageTag),
                kind: captures.contains(.amount) ? JournalBehaviourKind.logged.rawValue : JournalBehaviourKind.asked.rawValue,
                captures: captureNames(captures), unit: unit?.rawValue,
                unitName: unit.map { JournalBehaviourNames.unitName($0, languageTag: languageTag) } ?? s.unit,
                presets: presets.map { Preset(id: $0.id, amount: $0.amount, name: $0.id) },
                section: s.section ?? JournalSection.daily.rawValue, askWhen: s.askWhen ?? JournalAskWhen.morning.rawValue,
                askWhenSet: s.askWhen,
                symbol: "square.and.pencil", name: s.nameOverride ?? s.id, isFeeling: false, steps: [],
                active: s.active, archived: s.archived,
                coachPrivate: s.coachPrivate ?? category.isCoachPrivateByDefault, autoMissingIsNo: s.autoMissingIsNo,
                autoSources: [], derived: false, sortIndex: s.sortIndex ?? 10_000, mergedInto: s.mergedInto))
        }
        for i in out.indices where out[i].captures.contains("amount") || out[i].captures.contains("duration") {
            let unit = out[i].unit ?? (out[i].captures.contains("duration") ? JournalUnit.minutes.rawValue : nil)
            out[i].effectStep = JournalInsights.stepText(out[i].id, unit: unit, languageTag: languageTag)
        }
        for i in out.indices {
            if let unit = out[i].unit.flatMap(JournalUnit.init(rawValue:)) {
                out[i].unitNameOne = JournalBehaviourNames.unitName(unit, count: 1, languageTag: languageTag)
            }
        }
        rememberHabits(out)
        return out
    }

    /// The keys a habit goal can count as of the latest entries build: active, not a feeling, not derived.
    public static var latestHabits: [String] {
        habitsLock.lock(); defer { habitsLock.unlock() }
        return habitsValue
    }
    static func rememberHabits(_ entries: [Entry]) {
        let ids = entries.filter { $0.active && !$0.archived && !$0.isFeeling && !$0.derived }.map(\.id)
        habitsLock.lock(); habitsValue = ids; habitsLock.unlock()
    }
    private static let habitsLock = NSLock()
    nonisolated(unsafe) private static var habitsValue: [String] = []

    /// The habit key a coach's or a goal's text names: an id, a catalogue name in any language, an own entry's
    /// name or an old question text. Nil when it names nothing the journal has.
    public static func habitKey(named text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = JournalAnswers.stableKey(trimmed)
        if JournalBehaviourCatalog.behaviour(key) != nil || JournalAnswers.ownNames[key] != nil { return key }
        if let id = JournalBehaviourNames.id(forName: trimmed) { return id }
        let folded = JournalBehaviourNames.fold(trimmed)
        return JournalAnswers.ownNames.first { JournalBehaviourNames.fold($0.value.nameOverride ?? "") == folded }?.key
    }

    /// The entries as the wearer has them now.
    public static func entries(reader: StoreReader, today: String, languageTag: String) async -> [Entry] {
        entries(settings: (try? await reader.store.journalBehaviourSettings()) ?? [], languageTag: languageTag)
    }

    /// The page's hints from the stored effects, the wearer's last own answer, the unsorted imported questions
    /// and whether the catalogue grew since the wearer started.
    public static func hints(reader: StoreReader, page: DayPage, today: String) async -> [JournalInsights.Hint] {
        let rows = (try? await reader.store.behaviourEffects(window: "all")) ?? []
        let last = (try? await reader.store.journalEvents(from: "2000-01-01", to: today))?
            .filter { $0.source == JournalEvent.Source.manual && $0.day < today }.map(\.day).max()
        let observations = await JournalObservations.read(reader: reader, from: "2000-01-01", to: today)
        let settings = (try? await reader.store.journalBehaviourSettings()) ?? []
        let answered = Set(observations.filter { $0.provenance != .derived }.map(\.behaviourId))
        let fresh = await newInCatalogueCount(store: reader.store, settings: settings, answered: answered)
        return JournalInsights.hints(rows, dailyQuestionCount: page.groups.flatMap(\.rows).count,
                                     lastAnsweredDay: last, today: today,
                                     unsortedCount: unsorted(observations).count, newInCatalogue: fresh)
    }

    static let catalogueSeenCursor = "journal.catalogueSeen"

    /// How many entries the "New in the catalogue" hint offers: those of the newest generation the wearer has
    /// not turned on, once, for someone who started on an older one. A wearer starting now gets the recommended
    /// set and no hint, so the generation is recorded as seen for them right away.
    static func newInCatalogueCount(store: WhoopStore, settings: [JournalBehaviourSetting],
                                    answered: Set<String>) async -> Int {
        let seen = (try? await store.cursor(catalogueSeenCursor)) ?? 0
        guard seen < JournalBehaviourCatalog.generation else { return 0 }
        if settings.isEmpty && answered.isEmpty {
            try? await store.setCursor(catalogueSeenCursor, JournalBehaviourCatalog.generation)
            return 0
        }
        let on = Set(settings.filter { $0.active && !$0.archived }.map(\.id)).union(answered)
        return JournalBehaviourCatalog.newInGeneration2.filter { !on.contains($0) }.count
    }

    /// The wearer saw "New in the catalogue" (opened it or put it away); it does not come back.
    public static func catalogueSeen(store: WhoopStore) async throws {
        try await store.setCursor(catalogueSeenCursor, JournalBehaviourCatalog.generation)
    }

    /// The asked entries for "too many questions", least difference first.
    public static func leastDifferenceFirst(reader: StoreReader, page: DayPage) async -> [String] {
        let rows = (try? await reader.store.behaviourEffects(window: "all")) ?? []
        let ids = page.groups.flatMap(\.rows).map(\.id)
        return JournalInsights.leastDifferenceFirst(ids, rows: rows)
    }

    /// The weekly look for the seven days ending on `to`.
    public static func week(reader: StoreReader, to: String) async -> JournalInsights.WeekSummary {
        let observations = await JournalObservations.read(reader: reader, from: WeeklyDigestEngine.addDays(to, -6), to: to)
        let rows = (try? await reader.store.behaviourEffects(window: String(JournalEffectsPass.recentDays))) ?? []
        return JournalInsights.week(to: to, observations: observations, effects: rows)
    }

    static func captureNames(_ c: JournalCaptures) -> [String] {
        var out: [String] = []
        if c.contains(.amount) { out.append("amount") }
        if c.contains(.time) { out.append("time") }
        if c.contains(.duration) { out.append("duration") }
        if c.contains(.scale) { out.append("scale") }
        return out
    }

    public static func steps(_ id: String, languageTag: String) -> [Step] {
        (1...5).map {
            Step(value: $0, emoji: JournalBehaviourNames.scaleEmoji(id, step: $0) ?? "",
                 word: JournalBehaviourNames.scaleStep(id, step: $0, languageTag: languageTag) ?? "\($0)")
        }
    }

    // MARK: - Day page

    /// One row of the day page.
    public struct Row: Codable, Equatable, Sendable, Identifiable {
        public let id: String
        /// `answered`, `suggested` (prefilled, not yet counted) or `open`.
        public let state: String
        public let answer: Bool?
        public let amount: Double?
        public let unit: String?
        /// Minutes after the day's midnight; past 1440 for after midnight before sleep.
        public let minuteOfDay: Int?
        public let durationMinutes: Double?
        public let scale: Int?
        public let count: Int
        /// For a suggestion: `measured`, `derived` or `yesterday`. For an answer: how it was entered.
        public let basis: String?
        public let sources: [String]
        /// Confirmed unchanged from yesterday for two weeks: ask once whether it still holds.
        public let askStillTrue: Bool
    }

    public struct Group: Codable, Equatable, Sendable {
        public let category: String
        public let name: String
        public let rows: [Row]
    }

    public struct DayPage: Codable, Equatable, Sendable {
        public let day: String
        /// Whether the day can still be filled in (three days back).
        public let canEdit: Bool
        public let dayCheck: [Row]
        public let groups: [Group]
        public let mostlySame: [Row]
        /// Rows answered or suggested over all rows asked, for "two taps on a normal day".
        public let answered: Int
        public let asked: Int
        public let entries: [Entry]

        /// Every row, in the page's order.
        public var rows: [Row] { dayCheck + groups.flatMap(\.rows) + mostlySame }
    }

    /// Whether the morning sheet opens over Today: once a day, from 4:00 until noon, for a wearer who has used the
    /// journal before (`hasHistory`) and only while yesterday's page still asks something. A day already answered
    /// in the evening stays closed.
    public static func morningDue(yesterday page: DayPage, today: String, shownOn: String?, hour: Int,
                                  hasHistory: Bool) -> Bool {
        guard hasHistory, shownOn != today, (4..<12).contains(hour), page.canEdit else { return false }
        let rows = page.dayCheck + page.groups.flatMap(\.rows)
        return rows.contains { $0.state == "open" || $0.state == "suggested" }
    }

    /// The page for `day`. `today` is the current journal day.
    public static func dayPage(reader: StoreReader, day: String, today: String, languageTag: String) async -> DayPage {
        let from = WeeklyDigestEngine.addDays(day, -(JournalPrefill.stillTrueAfterDays + 1))
        let observations = await JournalObservations.read(reader: reader, from: from, to: day)
        let settings = (try? await reader.store.journalBehaviourSettings()) ?? []
        let entries = entries(settings: settings, languageTag: languageTag)
        return page(day: day, today: today, observations: observations, entries: entries)
    }

    /// The page from already-read observations. Pure, so the rules are tested without a store.
    public static func page(day: String, today: String, observations: [JournalObservation], entries: [Entry]) -> DayPage {
        var byDay: [String: [String: JournalObservation]] = [:]
        for o in observations { byDay[o.day, default: [:]][o.behaviourId] = o }
        // Something the wearer logged on this day (a set, the Log sheet) is shown on it, chosen as a question or not.
        let asked = entries.filter {
            ($0.active || byDay[day]?[$0.id]?.provenance == .wearer) && !$0.archived && !$0.derived
        }
        let items = asked.map { JournalPrefill.Item(id: $0.id, isFeeling: $0.isFeeling,
                                                    section: JournalSection(rawValue: $0.section) ?? .daily,
                                                    defaultNo: $0.autoMissingIsNo) }
        var recent: [[String: JournalObservation]] = []
        var d = WeeklyDigestEngine.addDays(day, -1)
        for _ in 0..<JournalPrefill.stillTrueAfterDays { recent.append(byDay[d] ?? [:]); d = WeeklyDigestEngine.addDays(d, -1) }
        let plan = JournalPrefill.plan(day: day, items: items, today: byDay[day] ?? [:],
                                       yesterday: byDay[WeeklyDigestEngine.addDays(day, -1)] ?? [:], recent: recent)
        let midnight = StoreReader.localDay(fromKey: day).map { Int($0.timeIntervalSince1970) }
        func row(_ e: Entry) -> Row {
            if let o = plan.answered[e.id] {
                return answeredRow(o, midnight: midnight, askStillTrue: plan.askStillTrue.contains(e.id))
            }
            if let s = plan.suggestions[e.id] {
                return Row(id: e.id, state: "suggested", answer: s.answer, amount: s.amount, unit: s.unit,
                           minuteOfDay: s.minuteOfDay, durationMinutes: nil, scale: nil, count: 0,
                           basis: s.basis.rawValue, sources: byDay[day]?[e.id]?.sources ?? [],
                           askStillTrue: plan.askStillTrue.contains(e.id))
            }
            return openRow(e)
        }
        return assemble(day: day, canEdit: JournalPrefill.canFillIn(day: day, today: today),
                        rows: Dictionary(asked.map { ($0.id, row($0)) }, uniquingKeysWith: { a, _ in a }), entries: entries)
    }

    /// An entry nobody answered yet.
    public static func openRow(_ e: Entry) -> Row {
        Row(id: e.id, state: "open", answer: nil, amount: nil, unit: e.unit, minuteOfDay: nil,
            durationMinutes: nil, scale: nil, count: 0, basis: nil, sources: [], askStillTrue: false)
    }

    /// The row of an answered entry, as its observation says it.
    static func answeredRow(_ o: JournalObservation, midnight: Int?, askStillTrue: Bool) -> Row {
        Row(id: o.behaviourId, state: "answered", answer: o.answer, amount: o.amount, unit: o.unit,
            minuteOfDay: minute(o.lastTs ?? o.firstTs, midnight), durationMinutes: o.durationMinutes,
            scale: o.scale, count: o.count, basis: o.prefillOrigin?.rawValue ?? o.provenance.rawValue,
            sources: o.sources, askStillTrue: askStillTrue)
    }

    /// Puts rows in the page's order: the day check, the categories, then "Mostly the same". Shared by the page as
    /// read and the page as changed by a tap (`applying`), so both always order alike.
    static func assemble(day: String, canEdit: Bool, rows: [String: Row], entries: [Entry]) -> DayPage {
        let asked = entries.filter { rows[$0.id] != nil }
        func row(_ e: Entry) -> Row { rows[e.id]! }
        let feelings = JournalBehaviourCatalog.dayCheck.compactMap { id in asked.first { $0.id == id } }.map(row)
        // Felt scales the wearer chose are listed in their category like any entry; only the day check stands apart.
        let daily = asked.filter { !JournalBehaviourCatalog.dayCheck.contains($0.id) && $0.section == JournalSection.daily.rawValue }
        var groups: [Group] = []
        for category in JournalBehaviourCategory.displayOrder {
            let members = daily.filter { $0.category == category.rawValue }.sorted { ($0.sortIndex, $0.name) < ($1.sortIndex, $1.name) }
            guard let first = members.first else { continue }
            groups.append(Group(category: category.rawValue, name: first.categoryName, rows: members.map(row)))
        }
        let mostly = asked.filter { !JournalBehaviourCatalog.dayCheck.contains($0.id) && $0.section == JournalSection.mostlySame.rawValue }
            .sorted { ($0.sortIndex, $0.name) < ($1.sortIndex, $1.name) }.map(row)
        let all = feelings + groups.flatMap(\.rows) + mostly
        return DayPage(day: day, canEdit: canEdit, dayCheck: feelings, groups: groups, mostlySame: mostly,
                       answered: all.filter { $0.state == "answered" }.count, asked: all.count, entries: entries)
    }

    static func minute(_ ts: Int?, _ midnight: Int?) -> Int? {
        guard let ts, let midnight else { return nil }
        let m = (ts - midnight) / 60
        return m >= -360 && m < 2 * 1440 ? m : nil
    }

    /// Minutes elapsed from midnight of `journalDay` to `instant`, so 00:30 after midnight of the
    /// previous journal day returns 1470. Returns nil if `journalDay` cannot be parsed.
    public static func minuteOfDay(for instant: Date, journalDay: String,
                                   calendar: Calendar = .current) -> Int? {
        let parts = journalDay.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let midnight = calendar.gregorianForDayKeys.date(
                  from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        return Int((instant.timeIntervalSince(midnight) / 60).rounded(.down))
    }

    /// The hour at which a new journal day begins (04:00 local time).
    public static let logicalDayRolloverHour = 4

    /// Interprets a clock time picked for `journalDay`: after midnight (or when editing a time already past
    /// midnight), hours before the 04:00 rollover belong to the end of `journalDay` (+1440).
    public static func pickedMinuteOfDay(time: Date, journalDay: String, now: Date = Date(),
                                         wasAfterMidnight: Bool = false, calendar: Calendar = .current) -> Int {
        let comps = calendar.dateComponents([.hour, .minute], from: time)
        let clockMinute = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        let isPastMidnight = wasAfterMidnight || (minuteOfDay(for: now, journalDay: journalDay, calendar: calendar) ?? 0) >= 1440
        return isPastMidnight && clockMinute < logicalDayRolloverHour * 60 ? clockMinute + 1440 : clockMinute
    }

    // MARK: - Writes

    /// Key prefix for coffee intakes written by the moment window (`moment-coffee:<day>:<n>`).
    public static let momentCoffeePrefix = "moment-coffee:"

    /// Replaces the moment-window coffee rows for `day` (`moment-coffee:<day>:<n>`), leaving all other
    /// manual and `caffeine-log:` rows untouched. Writes `count` intakes of `amount` mg, giving only the
    /// last cup `lastMinuteOfDay`. `count <= 0` removes any existing moment-coffee rows for `day`.
    public static func setCups(store: WhoopStore, day: String, count: Int, lastMinuteOfDay: Int? = nil,
                               amount: Double = 80, unit: String = JournalUnit.mg.rawValue,
                               now: Date = Date()) async throws {
        let prefix = "\(momentCoffeePrefix)\(day):"
        let existing = try await store.journalEvents(from: day, to: day, behaviourId: "caffeine")
            .filter { $0.source == JournalEvent.Source.manual && ($0.externalId?.hasPrefix(prefix) == true) }
        try await store.deleteJournalEvents(ids: existing.map(\.id))
        guard count > 0 else { return }
        let midnight = StoreReader.localDay(fromKey: day).map { Int($0.timeIntervalSince1970) }
        let stamp = Int(now.timeIntervalSince1970)
        let events = (1...count).map { n -> JournalEvent in
            let isLast = n == count
            let ts: Int?
            if isLast, let midnight, let m = lastMinuteOfDay { ts = midnight + m * 60 } else { ts = nil }
            let key = "\(prefix)\(n)"
            return JournalEvent(id: intakeEventId(key), behaviourId: "caffeine", day: day, ts: ts,
                                amount: amount, unit: unit, answer: true, source: JournalEvent.Source.manual,
                                externalId: key, prefillOrigin: .new, createdTs: stamp, updatedTs: stamp)
        }
        try await store.upsertJournalEvents(events)
    }

    /// An answer for one behaviour on one day, replacing the wearer's earlier answer for it. `minuteOfDay` past
    /// 1440 lands after midnight; `origin` says how it was entered (typed, confirmed from yesterday, from data).
    public static func answer(store: WhoopStore, day: String, id: String, answer: Bool, amount: Double? = nil,
                              unit: String? = nil, minuteOfDay: Int? = nil, durationMinutes: Double? = nil,
                              scale: Int? = nil, origin: JournalEvent.Origin = .new, note: String? = nil,
                              eventId: String? = nil, now: Date = Date()) async throws {
        let existing = try await store.journalEvents(from: day, to: day, behaviourId: id)
            .filter { $0.source == JournalEvent.Source.manual }
        let event = makeEvent(day: day, id: id, answer: answer, amount: amount, unit: unit, minuteOfDay: minuteOfDay,
                              durationMinutes: durationMinutes, scale: scale, origin: origin, now: now, note: note,
                              eventId: eventId)
        try await store.upsertJournalEvents([event])
        let staleIds = existing.map(\.id).filter { $0 != event.id }
        if !staleIds.isEmpty { try await store.deleteJournalEvents(ids: staleIds) }
        try await mirrorMood(store: store, day: day, id: id, scale: answer ? scale : nil)
    }

    /// The day check's mood is also kept as the `noop-mood` series the mood tile, the explorer and the coach's
    /// mood readers chart. Written only here, from the journal's own answer, so the two can never disagree.
    static func mirrorMood(store: WhoopStore, day: String, id: String, scale: Int?) async throws {
        guard id == "mood" else { return }
        if let scale {
            _ = try await store.upsertMetricSeries([MetricPoint(day: day, key: JournalAdoption.moodKey, value: Double(scale))],
                                                   deviceId: JournalAdoption.moodSource)
        } else {
            _ = try await store.deleteMetricSeriesPoint(deviceId: JournalAdoption.moodSource, day: day,
                                                        key: JournalAdoption.moodKey)
        }
    }

    /// Another intake on the same day (a second coffee), beside the ones already there.
    public static func add(store: WhoopStore, day: String, id: String, amount: Double?, unit: String?,
                           minuteOfDay: Int?, durationMinutes: Double? = nil, eventId: String? = nil,
                           now: Date = Date()) async throws {
        let stale = try await store.journalEvents(from: day, to: day, behaviourId: id)
            .filter { $0.source == JournalEvent.Source.manual && !$0.answer }
        try await store.deleteJournalEvents(ids: stale.map(\.id))
        try await store.upsertJournalEvents([makeEvent(day: day, id: id, answer: true, amount: amount, unit: unit,
                                                       minuteOfDay: minuteOfDay, durationMinutes: durationMinutes,
                                                       scale: nil, origin: .new, now: now, eventId: eventId)])
    }

    /// An intake logged outside the journal page (the caffeine card, the coach's tool), under a stable id so a
    /// removal there removes it here. The day follows the journal's turn of the day.
    public static func logIntake(store: WhoopStore, key: String, id: String, at: Date, amount: Double?, unit: String?,
                                 now: Date = Date()) async throws {
        let ts = Int(at.timeIntervalSince1970)
        let stamp = Int(now.timeIntervalSince1970)
        try await store.upsertJournalEvents([
            JournalEvent(id: intakeEventId(key), behaviourId: id,
                         day: JournalObservations.day(forTimestamp: ts, mainSleepOnset: nil), ts: ts, amount: amount,
                         unit: unit, answer: true, source: JournalEvent.Source.manual, externalId: key,
                         prefillOrigin: .new, createdTs: stamp, updatedTs: stamp),
        ])
    }

    /// One yes of one behaviour on one day: a magnesium at 8:10 and another at 21:30 are two.
    public struct Intake: Codable, Equatable, Sendable, Identifiable {
        public let id: String
        public let behaviourId: String
        public let amount: Double?
        public let unit: String?
        /// Minutes after the day's midnight; past 1440 for after midnight before sleep.
        public let minuteOfDay: Int?
        public let durationMinutes: Double?
        /// Only the wearer's own intakes can be changed here; a measured one (Apple Health) is shown as it is.
        public let editable: Bool
        public let source: String
    }

    /// Every yes of every behaviour on `day`, in the order of the day (untimed ones first, then by time).
    public static func intakes(store: WhoopStore, day: String) async throws -> [String: [Intake]] {
        let midnight = StoreReader.localDay(fromKey: day).map { Int($0.timeIntervalSince1970) }
        let events = try await store.journalEvents(from: day, to: day).filter { $0.answer && $0.scale == nil }
        var out: [String: [Intake]] = [:]
        for e in events.sorted(by: { ($0.ts ?? Int.min, $0.createdTs) < ($1.ts ?? Int.min, $1.createdTs) }) {
            var duration: Double?
            if let ts = e.ts, let end = e.endTs, end > ts { duration = Double(end - ts) / 60 }
            out[e.behaviourId, default: []].append(
                Intake(id: e.id, behaviourId: e.behaviourId, amount: e.amount, unit: e.unit,
                       minuteOfDay: minute(e.ts, midnight), durationMinutes: duration,
                       editable: e.source == JournalEvent.Source.manual, source: e.source))
        }
        return out
    }

    /// Changes one of the wearer's own intakes in place; its day and behaviour stay.
    public static func updateIntake(store: WhoopStore, id: String, amount: Double?, unit: String?, minuteOfDay: Int?,
                                    durationMinutes: Double?, now: Date = Date()) async throws {
        guard let old = try await store.journalEvents(ids: [id]).first, old.source == JournalEvent.Source.manual else { return }
        let fresh = makeEvent(day: old.day, id: old.behaviourId, answer: true, amount: amount, unit: unit,
                              minuteOfDay: minuteOfDay, durationMinutes: durationMinutes, scale: nil,
                              origin: old.prefillOrigin == .new || old.prefillOrigin == nil ? .new : .edited,
                              now: now, note: old.note)
        var event = old
        event.ts = fresh.ts
        event.endTs = fresh.endTs
        event.amount = amount
        event.unit = unit
        event.prefillOrigin = fresh.prefillOrigin
        event.updatedTs = fresh.updatedTs
        try await store.upsertJournalEvents([event])
    }

    /// Removes one of the wearer's own intakes. With the last one gone the behaviour is open again for the day.
    public static func removeIntake(store: WhoopStore, id: String) async throws {
        guard let old = try await store.journalEvents(ids: [id]).first, old.source == JournalEvent.Source.manual else { return }
        try await store.deleteJournalEvents(ids: [id])
    }

    /// Removes intakes logged with `logIntake`.
    public static func removeIntakes(store: WhoopStore, keys: [String]) async throws {
        try await store.deleteJournalEvents(ids: keys.map(intakeEventId))
    }

    static func intakeEventId(_ key: String) -> String { "intake:" + key }

    /// An answer given by name (the coach's tool, a goal's question, an older screen): the name resolves to its
    /// behaviour; a feeling end becomes a rating at that end; a name nobody knows becomes an own entry, so the
    /// answer is never lost and counts under one key from then on.
    public static func answer(store: WhoopStore, day: String, named name: String, answer: Bool, amount: Double? = nil,
                              unit: String? = nil, note: String? = nil, now: Date = Date()) async throws {
        let resolver = await JournalWordingResolver.load(store: store)
        let key = JournalAnswers.key(forStored: name, resolver: resolver)
        if let dot = key.lastIndex(of: "."), let qualifier = JournalQualifier(rawValue: String(key[key.index(after: dot)...])),
           JournalBehaviourCatalog.behaviour(String(key[..<dot]))?.isFeeling == true {
            let scale = answer ? (qualifier == .high ? 4 : 2) : 3
            try await self.answer(store: store, day: day, id: String(key[..<dot]), answer: true, scale: scale,
                                  note: note, now: now)
            return
        }
        var id = key
        if JournalBehaviourCatalog.behaviour(key) == nil, !key.hasPrefix("custom."),
           let byName = JournalBehaviourNames.id(forName: name) {
            id = byName
        } else if JournalBehaviourCatalog.behaviour(key) == nil, !key.hasPrefix("custom.") {
            id = JournalAdoption.customId(for: name)
            if try await store.journalBehaviourSettings().first(where: { $0.id == id }) == nil {
                let captures: JournalCaptures = amount == nil ? [] : [.amount]
                try await store.upsertJournalBehaviourSettings([
                    JournalBehaviourSetting(id: id, custom: true, nameOverride: name, category: JournalBehaviourCategory.other.rawValue,
                                            capturesJSON: String(captures.rawValue), unit: unit, active: true,
                                            updatedTs: Int(now.timeIntervalSince1970)),
                ])
            }
        }
        try await self.answer(store: store, day: day, id: id, answer: answer, amount: amount, unit: unit, note: note,
                              now: now)
    }

    /// Clears the wearer's answer for a name on a day.
    public static func clear(store: WhoopStore, day: String, named name: String) async throws {
        let resolver = await JournalWordingResolver.load(store: store)
        var id = JournalAnswers.key(forStored: name, resolver: resolver)
        if let dot = id.lastIndex(of: "."), JournalBehaviourCatalog.behaviour(String(id[..<dot]))?.isFeeling == true {
            id = String(id[..<dot])
        } else if JournalBehaviourCatalog.behaviour(id) == nil, !id.hasPrefix("custom.") {
            id = JournalBehaviourNames.id(forName: name) ?? JournalAdoption.customId(for: name)
        }
        let manual = try await store.journalEvents(from: day, to: day, behaviourId: id)
            .filter { $0.source == JournalEvent.Source.manual }
        try await store.deleteJournalEvents(ids: manual.map(\.id))
        try await mirrorMood(store: store, day: day, id: id, scale: nil)
    }

    /// Removes entered events (a removed mood rating leaves the mood series too).
    public static func remove(store: WhoopStore, eventIds: [String]) async throws {
        let moods = try await store.journalEvents(ids: eventIds).filter { $0.behaviourId == "mood" }
        try await store.deleteJournalEvents(ids: eventIds)
        for event in moods { try await mirrorMood(store: store, day: event.day, id: "mood", scale: nil) }
    }

    /// Confirms every suggestion on the page as it stands ("All correct"). Feelings are never suggested. `batch`
    /// names the stored events (`batchEventId`), for a caller that already shows them.
    @discardableResult
    public static func confirmSuggestions(store: WhoopStore, page: DayPage, batch: String? = nil,
                                          now: Date = Date()) async throws -> Int {
        var events: [JournalEvent] = []
        for row in page.rows where row.state == "suggested" {
            guard let answer = row.answer else { continue }
            events.append(makeEvent(day: page.day, id: row.id, answer: answer, amount: row.amount, unit: row.unit,
                                    minuteOfDay: row.minuteOfDay, durationMinutes: nil, scale: nil,
                                    origin: confirmedOrigin(row), now: now,
                                    eventId: batch.map { batchEventId($0, row.id) }))
        }
        try await store.upsertJournalEvents(events)
        return events.count
    }

    /// How a confirmed suggestion is stored: taken from yesterday, the wearer's own default, or from data.
    static func confirmedOrigin(_ row: Row) -> JournalEvent.Origin {
        switch row.basis {
        case JournalPrefill.Basis.yesterday.rawValue: return .yesterday
        case JournalPrefill.Basis.usual.rawValue: return .new
        default: return .data
        }
    }

    static func batchEventId(_ batch: String, _ id: String) -> String { batch + ":" + id }

    /// The open yes/no rows. Felt scales are left out wherever they are listed: they have no "no", and an event
    /// without a step answered nothing and left an empty row in the store.
    static func openYesNo(_ page: DayPage) -> [Row] {
        let feelings = Set(page.entries.filter(\.isFeeling).map(\.id))
        return (page.groups.flatMap(\.rows) + page.mostlySame).filter { $0.state == "open" && !feelings.contains($0.id) }
    }

    /// Answers every open yes/no row with no ("The rest: no"). Feelings and rows with a suggestion stay.
    @discardableResult
    public static func restNo(store: WhoopStore, page: DayPage, now: Date = Date()) async throws -> Int {
        let events = openYesNo(page).map {
            makeEvent(day: page.day, id: $0.id, answer: false, amount: nil, unit: nil, minuteOfDay: nil,
                      durationMinutes: nil, scale: nil, origin: .new, now: now)
        }
        try await store.upsertJournalEvents(events)
        return events.count
    }

    /// Enters every item of a stack at `minuteOfDay`, replacing earlier manual rows for single-answer entries.
    public static func apply(stack: JournalStack, store: WhoopStore, day: String, minuteOfDay: Int?,
                             now: Date = Date()) async throws {
        var events: [JournalEvent] = []
        var staleIds: [String] = []
        for item in stack.items {
            let event = makeEvent(day: day, id: item.behaviourId, answer: true, amount: item.amount, unit: item.unit,
                                  minuteOfDay: minuteOfDay, durationMinutes: nil, scale: nil, origin: .stack, now: now)
            events.append(event)
            if item.behaviourId != "caffeine" {
                let existing = try await store.journalEvents(from: day, to: day, behaviourId: item.behaviourId)
                    .filter { $0.source == JournalEvent.Source.manual && $0.id != event.id }
                staleIds.append(contentsOf: existing.map(\.id))
            }
        }
        try await store.upsertJournalEvents(events)
        if !staleIds.isEmpty { try await store.deleteJournalEvents(ids: staleIds) }
    }

    static func makeEvent(day: String, id: String, answer: Bool, amount: Double?, unit: String?, minuteOfDay: Int?,
                          durationMinutes: Double?, scale: Int?, origin: JournalEvent.Origin, now: Date,
                          note: String? = nil, eventId: String? = nil) -> JournalEvent {
        let midnight = StoreReader.localDay(fromKey: day).map { Int($0.timeIntervalSince1970) }
        var ts: Int?
        if let midnight, let minuteOfDay { ts = midnight + minuteOfDay * 60 }
        var endTs: Int?
        if let ts, let durationMinutes { endTs = ts + Int(durationMinutes * 60) }
        let stamp = Int(now.timeIntervalSince1970)
        return JournalEvent(id: eventId ?? UUID().uuidString, behaviourId: id, day: day, ts: ts, endTs: endTs,
                            amount: amount, unit: unit, scale: scale,
                            answer: answer, source: JournalEvent.Source.manual, prefillOrigin: origin,
                            note: note, createdTs: stamp, updatedTs: stamp)
    }

    // MARK: - Settings

    /// Changes one behaviour's setting, starting from its current one or the catalogue's default.
    public static func updateSetting(store: WhoopStore, id: String, now: Date = Date(),
                                     _ change: (inout JournalBehaviourSetting) -> Void) async throws {
        let current = try await store.journalBehaviourSettings().first { $0.id == id }
        var setting = current ?? JournalBehaviourSetting(id: id, active: true, updatedTs: 0)
        change(&setting)
        setting.updatedTs = Int(now.timeIntervalSince1970)
        try await store.upsertJournalBehaviourSettings([setting])
    }

    /// The fields the assistant asks for an own entry.
    public struct OwnEntry: Codable, Equatable, Sendable {
        public var name: String
        public var category: String
        /// Any of `amount`, `time`, `duration`, `scale`.
        public var captures: [String]
        public var unit: String?
        public var section: String
        public var askWhen: String

        public init(name: String, category: String, captures: [String], unit: String?, section: String, askWhen: String) {
            self.name = name
            self.category = category
            self.captures = captures
            self.unit = unit
            self.section = section
            self.askWhen = askWhen
        }
    }

    /// Creates an own entry and returns its id. A name that already names a catalogue entry returns that one
    /// instead (turned on), so nothing is counted twice.
    @discardableResult
    public static func create(store: WhoopStore, own: OwnEntry, languageTag: String, now: Date = Date()) async throws -> String {
        let trimmed = own.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let match = JournalBehaviourCatalog.all.first(where: {
            JournalBehaviourNames.name($0.id, languageTag: languageTag)?.caseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            try await updateSetting(store: store, id: match.id, now: now) { $0.active = true; $0.archived = false }
            return match.id
        }
        var captures: JournalCaptures = []
        for c in own.captures {
            switch c {
            case "amount": captures.insert(.amount)
            case "time": captures.insert(.time)
            case "duration": captures.insert(.duration)
            case "scale": captures.insert(.scale)
            default: break
            }
        }
        let id = JournalAdoption.customId(for: trimmed)
        let setting = JournalBehaviourSetting(id: id, custom: true, nameOverride: trimmed, category: own.category,
                                              capturesJSON: String(captures.rawValue), unit: own.unit,
                                              askWhen: own.askWhen, active: true, section: own.section,
                                              updatedTs: Int(now.timeIntervalSince1970))
        try await store.upsertJournalBehaviourSettings([setting])
        return id
    }

    // MARK: - Tidy-up

    public struct Unsorted: Codable, Equatable, Sendable {
        public let wording: String
        public let answers: Int
        public let lastDay: String
    }

    /// Imported wordings nobody has sorted yet, most answered first.
    public static func unsorted(_ observations: [JournalObservation]) -> [Unsorted] {
        let prefix = JournalObservations.unknownKey(for: "")
        var byWording: [String: (Int, String)] = [:]
        for o in observations where o.behaviourId.hasPrefix(prefix) {
            let wording = String(o.behaviourId.dropFirst(prefix.count))
            let (n, last) = byWording[wording] ?? (0, o.day)
            byWording[wording] = (n + 1, max(last, o.day))
        }
        return byWording.map { Unsorted(wording: $0.key, answers: $0.value.0, lastDay: $0.value.1) }
            .sorted { ($1.answers, $0.wording) < ($0.answers, $1.wording) }
    }

    /// Sorts a wording: to a behaviour (with the end of a feeling scale), or nil to ignore it.
    public static func decide(store: WhoopStore, wording: String, behaviourId: String?, qualifier: String? = nil,
                              origin: JournalWordingDecision.Origin = .user, now: Date = Date()) async throws {
        try await decide(store: store, wordings: [wording], behaviourId: behaviourId, qualifier: qualifier,
                         origin: origin, now: now)
    }

    /// Sorts several wordings the same way in one write: leave them all out (nil), or put them all under one
    /// behaviour. The tidy-up's batch actions.
    public static func decide(store: WhoopStore, wordings: [String], behaviourId: String?, qualifier: String? = nil,
                              origin: JournalWordingDecision.Origin = .user, now: Date = Date()) async throws {
        let ts = Int(now.timeIntervalSince1970)
        var seen = Set<String>()
        let decisions = wordings.compactMap { wording -> JournalWordingDecision? in
            let norm = JournalRead.normalize(wording)
            guard !norm.isEmpty, seen.insert(norm).inserted else { return nil }
            return JournalWordingDecision(wordingNorm: norm, wording: wording, behaviourId: behaviourId,
                                          qualifier: qualifier, origin: origin, decidedTs: ts)
        }
        try await store.upsertJournalWordingDecisions(decisions)
    }

    /// Several wordings as one new own entry: creates the entry, then sorts every wording to it. Returns its id.
    @discardableResult
    public static func create(store: WhoopStore, own: OwnEntry, fromWordings wordings: [String], languageTag: String,
                              now: Date = Date()) async throws -> String {
        let id = try await create(store: store, own: own, languageTag: languageTag, now: now)
        try await decide(store: store, wordings: wordings, behaviourId: id, now: now)
        return id
    }

    /// Releases a wording from the entry it was sorted to (by the table, a name, the coach or the wearer): its
    /// answers go back to the tidy-up, where it can be sorted anew. Nothing is deleted.
    public static func release(store: WhoopStore, wording: String, now: Date = Date()) async throws {
        try await decide(store: store, wordings: [wording], behaviourId: nil, origin: .released, now: now)
    }

    /// One wording an entry was asked as, with who sorted it there and how often it was answered.
    public struct AskedAs: Codable, Equatable, Sendable {
        public let wording: String
        public let origin: JournalWordingResolver.Origin
        public let answers: Int
        public let lastDay: String
        /// The entry the wording was sorted to, when that entry was later merged into this one.
        public let mergedFrom: String?
    }

    /// The wordings every entry was asked as, by entry id (after merges), most answered first.
    public static func askedAs(_ observations: [JournalObservation],
                               resolver: JournalWordingResolver) -> [String: [AskedAs]] {
        var counts: [String: [String: (Int, String)]] = [:]
        for o in observations where !o.behaviourId.hasPrefix(JournalObservations.unknownKey(for: "")) {
            for wording in Set(o.wordings) {
                let (n, last) = counts[o.behaviourId]?[wording] ?? (0, o.day)
                counts[o.behaviourId, default: [:]][wording] = (n + 1, max(last, o.day))
            }
        }
        var out: [String: [AskedAs]] = [:]
        for (id, byWording) in counts {
            out[id] = byWording.compactMap { wording, value -> AskedAs? in
                guard let origin = resolver.origin(of: wording) else { return nil }
                var direct: String?
                if case .behaviour(let placed, _) = resolver.unmergedPlace(wording), placed != id { direct = placed }
                return AskedAs(wording: wording, origin: origin, answers: value.0, lastDay: value.1, mergedFrom: direct)
            }.sorted { ($1.answers, $0.wording) < ($0.answers, $1.wording) }
        }
        return out.filter { !$0.value.isEmpty }
    }

    /// The wordings one entry was asked as, read over the whole history.
    public static func askedAs(reader: StoreReader, behaviourId: String, today: String) async -> [AskedAs] {
        let observations = await JournalObservations.read(reader: reader, from: "2000-01-01", to: today)
        return askedAs(observations, resolver: JournalWordingResolver.latest)[behaviourId] ?? []
    }

    // MARK: - Merge

    /// Merges one entry into another the wearer chose to keep: the merged one is archived and points at the
    /// survivor, its answers count there from the next read on (own intakes add up, two imported wordings on one
    /// day keep the larger amount), and nothing of it is rewritten, so `split` undoes it.
    public static func merge(store: WhoopStore, _ id: String, into survivor: String, now: Date = Date()) async throws {
        let resolver = await JournalWordingResolver.load(store: store)
        // Into the end of the survivor's own chain; never into itself or into an entry already merged into it.
        let target = resolver.survivor(survivor)
        guard target != id else { return }
        try await updateSetting(store: store, id: id, now: now) {
            $0.mergedInto = target
            $0.archived = true
            $0.active = false
        }
    }

    /// Undoes a merge: the entry comes back as it was before, asked again, with its own answers.
    public static func split(store: WhoopStore, _ id: String, now: Date = Date()) async throws {
        guard try await store.journalBehaviourSettings().first(where: { $0.id == id })?.mergedInto != nil else { return }
        try await updateSetting(store: store, id: id, now: now) {
            $0.mergedInto = nil
            $0.archived = false
            $0.active = true
        }
    }
}
