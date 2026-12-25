import Foundation
import WhoopStore

// JournalPageChange.swift — one tap on the journal page, for the screen and for the store.
//
// A tap changes the page at once and is stored afterwards. Both halves are described by the same value here, so
// what the wearer sees right after the tap is what the page reads back once it is stored.
//
// Analysis migration required: no. The stored events are the ones the journal always wrote.

extension JournalBook {

    /// One change of a journal day. `event` names the stored event, so an intake shown right after the tap keeps
    /// its identity when the page is read again.
    public enum PageChange: Equatable, Sendable {
        /// Yes or no, in place of the wearer's earlier answer.
        case answer(id: String, yes: Bool, amount: Double? = nil, unit: String? = nil, minuteOfDay: Int? = nil,
                    durationMinutes: Double? = nil, origin: JournalEvent.Origin = .new, event: String = UUID().uuidString)
        /// A step (1...5) on a feeling scale.
        case scale(id: String, step: Int)
        /// Takes the wearer's answer back.
        case clear(id: String)
        /// Another intake beside the ones already there.
        case addIntake(id: String, amount: Double?, unit: String?, minuteOfDay: Int?, durationMinutes: Double? = nil,
                       event: String = UUID().uuidString)
        case updateIntake(id: String, event: String, amount: Double?, unit: String?, minuteOfDay: Int?,
                          durationMinutes: Double?)
        case removeIntake(id: String, event: String)
        /// "Confirm all": every suggestion as it stands.
        case confirmAll(batch: String = UUID().uuidString)
        /// "Everything else: no".
        case restNo
    }

    /// The page and its intakes after `change`, before anything is stored. Pure.
    ///
    /// An answer to an entry the page does not list joins it, as the page read back would list it. `remembered` holds
    /// the rows as they stood before the wearer answered them; a cleared row goes back to that, or to open when it is
    /// not known. The page alone cannot know what an import or a measured source says behind an answer: there the
    /// next read decides.
    public static func applying(_ change: PageChange, to page: DayPage, intakes: [String: [Intake]] = [:],
                                remembered: [String: Row] = [:]) -> (page: DayPage, intakes: [String: [Intake]]) {
        var rows = Dictionary(page.rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var intakes = intakes
        let entries = Dictionary(page.entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let midnight = StoreReader.localDay(fromKey: page.day).map { Int($0.timeIntervalSince1970) }

        func answered(_ o: JournalObservation) {
            guard entries[o.behaviourId] != nil else { return }
            rows[o.behaviourId] = answeredRow(o, midnight: midnight,
                                              askStillTrue: rows[o.behaviourId]?.askStillTrue ?? false)
        }
        func say(_ id: String, yes: Bool, intake: Intake?, origin: JournalEvent.Origin) {
            let measured = (intakes[id] ?? []).filter { !$0.editable }
            setIntakes(id, measured + (yes ? [intake].compactMap { $0 } : []))
            if yes {
                counted(id, origin: origin)
            } else {
                answered(JournalObservation(day: page.day, behaviourId: id, answer: false,
                                            sources: [JournalEvent.Source.manual], provenance: .wearer,
                                            prefillOrigin: origin))
            }
        }
        func setIntakes(_ id: String, _ list: [Intake]) {
            let ordered = list.enumerated()
                .sorted { ($0.element.minuteOfDay ?? Int.min, $0.offset) < ($1.element.minuteOfDay ?? Int.min, $1.offset) }
                .map(\.element)
            intakes[id] = ordered.isEmpty ? nil : ordered
        }
        /// The row of a yes, folded from its intakes by the same rule as the stored events.
        func counted(_ id: String, origin: JournalEvent.Origin) {
            let events = (intakes[id] ?? []).enumerated().map { index, i -> JournalEvent in
                var ts: Int?, end: Int?
                if let midnight, let m = i.minuteOfDay { ts = midnight + m * 60 }
                if let ts, let d = i.durationMinutes { end = ts + Int(d * 60) }
                return JournalEvent(id: i.id, behaviourId: id, day: page.day, ts: ts, endTs: end, amount: i.amount,
                                    unit: i.unit, source: i.source, createdTs: index, updatedTs: index)
            }
            var o = JournalObservations.merged(day: page.day, id: id, events: events, provenance: .wearer)
            o.prefillOrigin = origin
            answered(o)
        }
        func reopen(_ id: String) {
            setIntakes(id, (intakes[id] ?? []).filter { !$0.editable })
            if let before = remembered[id], before.state != "answered" {
                rows[id] = before
            } else if let entry = entries[id], entry.active {
                rows[id] = openRow(entry)
            } else {
                rows[id] = nil
            }
        }
        func own(_ id: String, _ event: String, amount: Double?, unit: String?, minuteOfDay: Int?,
                 durationMinutes: Double?) -> Intake {
            // As stored: minutes need a start to end from, and an odd time is not shown.
            let shown = midnight.flatMap { m in minuteOfDay.flatMap { minute(m + $0 * 60, m) } }
            let lasting = durationMinutes.flatMap { minuteOfDay != nil && $0 > 0 ? Double(Int($0 * 60)) / 60 : nil }
            return Intake(id: event, behaviourId: id, amount: amount, unit: unit, minuteOfDay: shown,
                          durationMinutes: lasting, editable: true, source: JournalEvent.Source.manual)
        }

        switch change {
        case .answer(let id, let yes, let amount, let unit, let minute, let duration, let origin, let event):
            say(id, yes: yes, intake: own(id, event, amount: amount, unit: unit, minuteOfDay: minute,
                                          durationMinutes: duration), origin: origin)
        case .scale(let id, let step):
            answered(JournalObservation(day: page.day, behaviourId: id, answer: nil, count: 1, scale: step,
                                        sources: [JournalEvent.Source.manual], provenance: .wearer, prefillOrigin: .new))
        case .clear(let id):
            reopen(id)
        case .addIntake(let id, let amount, let unit, let minute, let duration, let event):
            setIntakes(id, (intakes[id] ?? []) + [own(id, event, amount: amount, unit: unit, minuteOfDay: minute,
                                                      durationMinutes: duration)])
            counted(id, origin: .new)
        case .updateIntake(let id, let event, let amount, let unit, let minute, let duration):
            guard intakes[id]?.contains(where: { $0.id == event }) == true else { break }
            setIntakes(id, (intakes[id] ?? []).map {
                $0.id == event ? own(id, event, amount: amount, unit: unit, minuteOfDay: minute, durationMinutes: duration) : $0
            })
            let before = rows[id]?.basis
            counted(id, origin: before == nil || before == JournalEvent.Origin.new.rawValue ? .new : .edited)
        case .removeIntake(let id, let event):
            let left = (intakes[id] ?? []).filter { $0.id != event }
            setIntakes(id, left)
            if left.contains(where: \.editable) { counted(id, origin: .new) } else { reopen(id) }
        case .confirmAll(let batch):
            for row in page.rows where row.state == "suggested" {
                guard let yes = row.answer else { continue }
                say(row.id, yes: yes, intake: own(row.id, batchEventId(batch, row.id), amount: row.amount, unit: row.unit,
                                                  minuteOfDay: row.minuteOfDay, durationMinutes: nil),
                    origin: confirmedOrigin(row))
            }
        case .restNo:
            for row in openYesNo(page) { say(row.id, yes: false, intake: nil, origin: .new) }
        }
        return (assemble(day: page.day, canEdit: page.canEdit, rows: rows, entries: page.entries), intakes)
    }

    /// Stores `change`. `page` is the page the wearer tapped on, before the change.
    public static func write(_ change: PageChange, store: WhoopStore, page: DayPage, now: Date = Date()) async throws {
        switch change {
        case .answer(let id, let yes, let amount, let unit, let minute, let duration, let origin, let event):
            try await answer(store: store, day: page.day, id: id, answer: yes, amount: amount, unit: unit,
                             minuteOfDay: minute, durationMinutes: duration, origin: origin, eventId: event, now: now)
        case .scale(let id, let step):
            try await answer(store: store, day: page.day, id: id, answer: true, scale: step, now: now)
        case .clear(let id):
            try await clear(store: store, day: page.day, named: id)
        case .addIntake(let id, let amount, let unit, let minute, let duration, let event):
            try await add(store: store, day: page.day, id: id, amount: amount, unit: unit, minuteOfDay: minute,
                          durationMinutes: duration, eventId: event, now: now)
        case .updateIntake(_, let event, let amount, let unit, let minute, let duration):
            try await updateIntake(store: store, id: event, amount: amount, unit: unit, minuteOfDay: minute,
                                   durationMinutes: duration, now: now)
        case .removeIntake(_, let event):
            try await removeIntake(store: store, id: event)
        case .confirmAll(let batch):
            try await confirmSuggestions(store: store, page: page, batch: batch, now: now)
        case .restNo:
            try await restNo(store: store, page: page, now: now)
        }
    }
}
