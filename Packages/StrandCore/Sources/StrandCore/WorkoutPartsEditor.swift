import Foundation
import WhoopStore

/// The state behind the workout editor: the parts of one workout, which one is open, and the steps back.
/// Every rule about parts is `WorkoutParts`; this only remembers what the wearer did. Pure, so the whole editor
/// can be tested without a screen.
///
/// Analysis migration required: no.
public struct WorkoutPartsEditor: Equatable, Sendable {

    public struct Part: Equatable, Sendable, Identifiable {
        public let id: Int
        public fileprivate(set) var row: WorkoutRow
        /// The row this part was opened or added with; nil for one the wearer made here.
        fileprivate let origin: WorkoutRow?
        /// Whether what was measured over the part no longer fits its times.
        public var isRetimed: Bool { origin.map { $0.startTs != row.startTs || $0.endTs != row.endTs } ?? true }
    }

    /// Why the parts cannot be saved as they stand.
    public enum Problem: Equatable, Sendable {
        case tooShort
        case inFuture
        case overlapping
    }

    /// Length of a workout nobody has given times yet: it ends now.
    public static let newWorkoutSeconds = 45 * 60
    /// Setting one time of a guess must not turn it into a workout of half a day: past this length the other,
    /// never chosen, time follows.
    static let longestGuessSeconds = 3 * 3600
    /// A time of day on the far side of midnight is meant only when it lies this close to the part.
    static let acrossMidnightSeconds = 6 * 3600

    fileprivate struct State: Equatable, Sendable {
        var parts: [Part]
        var openID: Int?
        var isGuess: Bool
    }

    private struct Nudge: Equatable, Sendable {
        let id: Int
        let edge: WorkoutParts.Edge
    }

    private var state: State
    private var history: [State] = []
    /// The state a drag or a turn of the time wheel began at. Every position is worked out from it, so an edge
    /// pushed against a neighbour comes back when the finger does, and the whole movement is one step to undo.
    private var began: State?
    private var lastNudge: Nudge?
    private var nextID: Int
    private let opened: [WorkoutRow]
    private let isStored: Bool

    /// `isStored`: the rows are in the store already. `isGuess`: the times are the app's guess for a new workout,
    /// so the first found stretch the wearer takes replaces them.
    public init(parts rows: [WorkoutRow], isStored: Bool, isGuess: Bool = false) {
        let sorted = rows.sorted { $0.startTs < $1.startTs }
        let parts = sorted.enumerated().map { Part(id: $0.offset, row: $0.element, origin: isGuess ? nil : $0.element) }
        state = State(parts: parts, openID: parts.count == 1 ? parts[0].id : nil, isGuess: isGuess)
        nextID = parts.count
        opened = sorted
        self.isStored = isStored
    }

    /// A new workout of 45 minutes that ends now.
    public static func new(sport: String = "", nowTs: Int) -> WorkoutPartsEditor {
        WorkoutPartsEditor(parts: [WorkoutRow(
            startTs: nowTs - newWorkoutSeconds, endTs: nowTs, sport: sport, source: "manual",
            durationS: Double(newWorkoutSeconds), energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
            distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)], isStored: false, isGuess: true)
    }

    // MARK: - Reading

    public var parts: [Part] { state.parts }
    public var rows: [WorkoutRow] { state.parts.map(\.row) }
    public var openID: Int? { state.openID }
    public var openIndex: Int? { state.parts.firstIndex { $0.id == state.openID } }
    public var isGuess: Bool { state.isGuess }
    public var startTs: Int { state.parts.first?.row.startTs ?? 0 }
    public var endTs: Int { state.parts.map(\.row.endTs).max() ?? 0 }
    /// The time without the rests, as the parts are shown.
    public var playedMinutes: Int { rows.reduce(0) { $0 + WorkoutParts.shownMinutes($1) } }
    public var canUndo: Bool { !history.isEmpty || (began.map { $0.parts != state.parts } ?? false) }
    /// Whether the parts differ from the ones the editor opened with.
    public var hasChanges: Bool { rows != opened }

    /// The rest after a part in minutes, nil after the last one or when the next follows at once.
    public func restMinutes(after id: Int) -> Int? {
        guard let i = index(id), i + 1 < state.parts.count else { return nil }
        let rest = WorkoutParts.shownMinutes(from: state.parts[i].row.endTs, to: state.parts[i + 1].row.startTs)
        return rest > 0 ? rest : nil
    }

    public func canSplit(_ id: Int) -> Bool {
        index(id).map { state.parts[$0].row.endTs - state.parts[$0].row.startTs >= WorkoutParts.minSplitSeconds } ?? false
    }

    public func canAddPart(nowTs: Int) -> Bool {
        WorkoutParts.adding(to: rows, nowTs: nowTs).count > state.parts.count
    }

    public func problem(nowTs: Int) -> Problem? {
        if rows.contains(where: { $0.endTs - $0.startTs < WorkoutParts.minPartSeconds }) { return .tooShort }
        if endTs > nowTs { return .inFuture }
        if zip(rows, rows.dropFirst()).contains(where: { $0.endTs > $1.startTs }) { return .overlapping }
        return nil
    }

    /// The found stretches the parts do not hold yet. One inside a rest is offered; while the times are still the
    /// app's guess, every one is.
    public func unused(_ found: [ActivitySuggestions.Suggestion]) -> [ActivitySuggestions.Suggestion] {
        state.isGuess ? found : found.filter { !ActivitySuggestions.isCovered($0, by: rows) }
    }

    /// The rows to save, all under one sport. `distanceM` and `avgHr` are nil when the wearer left the field alone
    /// and `.some(nil)` when they emptied it: a typed distance is shared by minutes, an average is only ever typed
    /// for a single part. `clearsKcal`: the wearer emptied the calories. The note belongs to the first part. A part that is not in the store yet and got other
    /// times drops what was measured over the old ones; for a stored one `WorkoutParts.write` decides.
    public func rowsToSave(sport: String, distanceM: Double?? = nil, avgHr: Int?? = nil,
                           clearsKcal: Bool = false, notes: String?? = nil) -> [WorkoutRow] {
        let shares = distanceM.map { $0.map { WorkoutParts.shares(of: $0, over: rows) } }
        return state.parts.enumerated().map { i, part in
            let row = part.row
            let stale = !isStored && part.isRetimed
            let typedAvg = state.parts.count == 1 ? avgHr : nil
            return WorkoutRow(
                startTs: row.startTs, endTs: row.endTs, sport: sport, source: row.source, durationS: row.durationS,
                energyKcal: stale || clearsKcal ? nil : row.energyKcal, avgHr: typedAvg ?? (stale ? nil : row.avgHr),
                maxHr: stale ? nil : row.maxHr, strain: stale ? nil : row.strain,
                distanceM: shares.map { $0?[i] } ?? row.distanceM, zonesJSON: stale ? nil : row.zonesJSON,
                notes: i == 0 ? notes ?? row.notes ?? opened.first?.notes : row.notes, steps: stale ? nil : row.steps)
        }
    }

    // MARK: - Changing

    /// Opens a part for editing, or closes the open one. A single part is always open.
    public mutating func open(_ id: Int?) {
        endChange()
        guard state.parts.count > 1 else { return }
        state.openID = id == state.openID ? nil : id
    }

    /// The finger went down on an edge, or the time wheel opened.
    public mutating func beginChange() {
        endChange()
        began = state
    }

    public mutating func endChange() {
        lastNudge = nil
        guard let from = began else { return }
        began = nil
        if from.parts != state.parts { history.append(from) }
    }

    /// Moves one edge to `ts`. Only that edge moves; it stops at the neighbour, at now and one minute before the
    /// part would vanish.
    public mutating func move(_ edge: WorkoutParts.Edge, of id: Int, to ts: Int, nowTs: Int) {
        let from = began ?? state
        guard let i = from.parts.firstIndex(where: { $0.id == id }) else { return }
        let moved = WorkoutParts.moving(edge: edge, of: i, in: from.parts.map(\.row), to: ts, nowTs: nowTs)[i]
        guard moved != from.parts[i].row else {
            state = from
            return
        }
        var next = from
        next.setTimes(of: i, start: moved.startTs, end: moved.endTs)
        apply(next)
    }

    /// The - and + beside a time: to the next whole minute. Several in a row on one time are one step to undo.
    public mutating func nudge(_ edge: WorkoutParts.Edge, of id: Int, by minutes: Int, nowTs: Int) {
        guard let i = index(id) else { return }
        let step = Nudge(id: id, edge: edge)
        let repeated = lastNudge == step
        if !repeated { endChange() }
        let before = history
        let row = state.parts[i].row
        let shown = Int((Double(edge == .start ? row.startTs : row.endTs) / 60).rounded(.down)) * 60
        move(edge, of: id, to: shown + minutes * 60, nowTs: nowTs)
        if repeated { history = before }
        // Back where it began: nothing left to undo.
        if history.last?.parts == state.parts {
            history.removeLast()
        } else {
            lastNudge = step
        }
    }

    /// A time of day chosen on the wheel. The day is the part's own; a time just across midnight takes the
    /// neighbouring one.
    public mutating func setTime(_ edge: WorkoutParts.Edge, of id: Int, hour: Int, minute: Int, nowTs: Int,
                                 calendar: Calendar = .current) {
        let from = began ?? state
        guard let i = from.parts.firstIndex(where: { $0.id == id }) else { return }
        let ts = Self.timestamp(hour: hour, minute: minute, edge: edge, index: i, parts: from.parts.map(\.row),
                                calendar: calendar)
        let row = from.parts[i].row
        let length = row.endTs - row.startTs
        let guess: (start: Int, end: Int)?
        switch edge {
        case .start where row.endTs - ts > Self.longestGuessSeconds || ts > row.endTs - WorkoutParts.minPartSeconds:
            guess = (ts, min(ts + length, nowTs))
        case .end where ts < row.startTs + WorkoutParts.minPartSeconds:
            guess = (ts - length, ts)
        default:
            guess = nil
        }
        if from.isGuess, from.parts.count == 1, let guess, guess.end - guess.start >= WorkoutParts.minPartSeconds, guess.end <= nowTs {
            var next = from
            next.setTimes(of: i, start: guess.start, end: guess.end)
            apply(next)
        } else {
            move(edge, of: id, to: ts, nowTs: nowTs)
        }
    }

    public mutating func split(_ id: Int) {
        endChange()
        guard let i = index(id), canSplit(id) else { return }
        let whole = state.parts[i].row
        let halves = Array(WorkoutParts.splitting(rows, at: i)[i...(i + 1)])
        // The distance and the calories belong to both halves; `WorkoutParts.write` drops calories nobody typed.
        let distances = whole.distanceM.map { WorkoutParts.shares(of: $0, over: halves) }
        let kcals = whole.energyKcal.map { WorkoutParts.shares(of: $0, over: halves) }
        var next = state
        next.parts[i].row = halves[0].with(distanceM: distances?[0], energyKcal: kcals?[0])
        next.parts.insert(Part(id: nextID, row: halves[1].with(distanceM: distances?[1], energyKcal: kcals?[1]),
                               origin: nil), at: i + 1)
        next.isGuess = false
        nextID += 1
        apply(next)
    }

    /// Takes one part out. The last one stays: a workout without a part is deleted, not edited.
    public mutating func remove(_ id: Int) {
        endChange()
        guard let i = index(id), state.parts.count > 1 else { return }
        var next = state
        next.parts.remove(at: i)
        if next.openID == id { next.openID = nil }
        if next.parts.count == 1 { next.openID = next.parts[0].id }
        apply(next)
    }

    /// Ten minutes after the last part, opened so its times can be set.
    public mutating func addPart(nowTs: Int) {
        endChange()
        let added = WorkoutParts.adding(to: rows, nowTs: nowTs)
        guard added.count > state.parts.count, let row = added.last else { return }
        insert(row, origin: nil, opens: true)
    }

    /// Adds a found stretch, or takes it in place of a guess. Where it reaches into a part already here, only its
    /// longest free stretch is added.
    public mutating func add(_ row: WorkoutRow) {
        endChange()
        if state.isGuess {
            let part = Part(id: nextID, row: row, origin: row)
            nextID += 1
            apply(State(parts: [part], openID: part.id, isGuess: false))
            return
        }
        var free = [(row.startTs, row.endTs)]
        for taken in rows {
            free = free.flatMap { [($0.0, min($0.1, taken.startTs)), (max($0.0, taken.endTs), $0.1)] }
                .filter { $0.1 > $0.0 }
        }
        guard let best = free.max(by: { $0.1 - $0.0 < $1.1 - $1.0 }),
              best.1 - best.0 >= WorkoutParts.minPartSeconds else { return }
        insert(row.with(start: best.0, end: best.1), origin: row, opens: false)
    }

    /// Moves every part to the day of `date`, keeping the time of day.
    public mutating func moveToDay(of date: Date, calendar: Calendar = .current) {
        endChange()
        let first = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(startTs)))
        guard let days = calendar.dateComponents([.day], from: first, to: calendar.startOfDay(for: date)).day,
              days != 0 else { return }
        func shifted(_ ts: Int) -> Int {
            let moved = calendar.date(byAdding: .day, value: days, to: Date(timeIntervalSince1970: TimeInterval(ts)))
            return moved.map { Int($0.timeIntervalSince1970) } ?? ts + days * 86_400
        }
        var next = state
        for i in next.parts.indices {
            next.setTimes(of: i, start: shifted(next.parts[i].row.startTs), end: shifted(next.parts[i].row.endTs))
        }
        next.isGuess = state.isGuess
        apply(next)
    }

    /// Takes back the last change.
    public mutating func undo() {
        endChange()
        guard let last = history.popLast() else { return }
        state = last
    }

    // MARK: - Helpers

    private func index(_ id: Int) -> Int? { state.parts.firstIndex { $0.id == id } }

    private mutating func apply(_ next: State) {
        if began == nil, next.parts != state.parts { history.append(state) }
        state = next
    }

    private mutating func insert(_ row: WorkoutRow, origin: WorkoutRow?, opens: Bool) {
        var next = state
        next.isGuess = false
        let part = Part(id: nextID, row: row, origin: origin)
        nextID += 1
        next.parts.insert(part, at: next.parts.firstIndex { $0.row.startTs > row.startTs } ?? next.parts.count)
        if opens {
            next.openID = part.id
        } else if next.parts.count == 2 {
            // The single part was open for editing; as one of several it closes, so the list is in view.
            next.openID = nil
        }
        apply(next)
    }

    /// The moment `hour:minute` means for one edge.
    static func timestamp(hour: Int, minute: Int, edge: WorkoutParts.Edge, index: Int, parts: [WorkoutRow],
                          calendar: Calendar) -> Int {
        func at(_ day: Int, plus days: Int) -> Int {
            let base = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(day)))
            let shifted = calendar.date(byAdding: .day, value: days, to: base) ?? base
            let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: shifted) ?? shifted
            return Int(date.timeIntervalSince1970)
        }
        let row = parts[index]
        if edge == .start, index == 0 {
            // The last such time before the end: a start at 23:50 moved to 00:05 is the next day.
            if let last = [1, 0].map({ at(row.startTs, plus: $0) }).first(where: { $0 < row.endTs }) { return last }
            let before = at(row.startTs, plus: -1)
            return row.endTs - before <= acrossMidnightSeconds ? before : at(row.startTs, plus: 0)
        }
        let floor = edge == .start ? parts[index - 1].endTs : row.startTs
        let same = at(floor, plus: 0)
        guard same <= floor else { return same }
        let next = at(floor, plus: 1)
        return next - floor <= acrossMidnightSeconds ? next : same
    }
}

private extension WorkoutPartsEditor.State {
    /// Sets a part's times. Back on the times it was opened with, it is that row again, measured values and all.
    mutating func setTimes(of index: Int, start: Int, end: Int) {
        let part = parts[index]
        if let origin = part.origin, origin.startTs == start, origin.endTs == end {
            parts[index].row = origin
        } else {
            parts[index].row = part.row.with(start: start, end: end)
        }
        isGuess = false
    }
}

private extension WorkoutRow {
    func with(start: Int, end: Int) -> WorkoutRow {
        let oldSpan = endTs - startTs
        let newSpan = end - start
        let nextDuration: Double
        if let durationS, abs(durationS - Double(oldSpan)) >= 1 {
            nextDuration = min(Double(newSpan), max(Double(WorkoutParts.minPartSeconds), durationS + Double(newSpan - oldSpan)))
        } else {
            nextDuration = Double(newSpan)
        }
        return WorkoutRow(startTs: start, endTs: end, sport: sport, source: source, durationS: nextDuration,
                          energyKcal: energyKcal, avgHr: avgHr, maxHr: maxHr, strain: strain, distanceM: distanceM,
                          zonesJSON: zonesJSON, notes: notes, steps: steps)
    }

    func with(distanceM: Double?, energyKcal: Double?) -> WorkoutRow {
        WorkoutRow(startTs: startTs, endTs: endTs, sport: sport, source: source, durationS: durationS,
                   energyKcal: energyKcal, avgHr: avgHr, maxHr: maxHr, strain: strain, distanceM: distanceM,
                   zonesJSON: zonesJSON, notes: notes, steps: steps)
    }
}
