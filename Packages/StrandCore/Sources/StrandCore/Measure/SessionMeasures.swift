import Foundation
import GRDB
import StrandTraining
import WhoopProtocol
import WhoopStore

// SessionMeasures.swift: what sensors measured, by physical session (training overhaul, stage 3).
//
// A ride can arrive more than once: recorded by NOOP with a power meter, exported by the bicycle computer as a FIT file
// and copied into Apple Health. Each copy keeps its own workout row and its own measurements in the store. This is the
// one place that makes them one session again: the rows that are the same ride by the rules the workout list already
// uses, one series per kind (the most complete, then the one closest to the sensor), its source named, nothing added up.
//
// Everything here reads. The only writes are the wearer's own answers to a threshold.
//
// Analysis migration required: no. Computed when asked for; no stored derived value changes.

/// One physical session with everything measured in it.
public struct MeasuredSession: Sendable {
    /// Every stored copy; the first is the one the workout list shows.
    public let keys: [WorkoutKey]
    public let row: WorkoutRow
    public let family: PlannedDay.Family
    /// Local day of its start.
    public let day: String
    /// One series per kind, each with the source it came from.
    public let series: [MeasuredKind: SessionSeries]
    /// The copies that were not used, so a screen can say that another device measured it too.
    public let unused: [SessionSeries]
    public let lengths: [PoolLength]
    public let lengthSource: MeasureSource?

    public var startTs: Int { row.startTs }
    public var endTs: Int { row.endTs }
}

public enum SessionMeasures {

    /// A stored workout with its key.
    public struct Stored: Sendable {
        public let key: WorkoutKey
        public let row: WorkoutRow
        public init(key: WorkoutKey, row: WorkoutRow) { self.key = key; self.row = row }
    }

    // MARK: - One session from several copies

    static func family(_ row: WorkoutRow) -> PlannedDay.Family { AthleteModelPass.family(sport: row.sport, kind: .other) }

    /// Whether two rows are the same ride: the workout list's own two rules, and the same kind of endurance sport under
    /// two names ("Road Cycling" in a file, "Cycling" in Health) with more than half of the shorter one in common. Two
    /// people do not ride at once on one wearer.
    static func same(_ a: WorkoutRow, _ b: WorkoutRow) -> Bool {
        if WorkoutSource.sameActivity(a, b) || WorkoutSource.crossSportSameSession(a, b) { return true }
        let endurance: Set<PlannedDay.Family> = [.running, .cycling, .swimming, .rowing, .hiking, .walking]
        let kind = family(a)
        return endurance.contains(kind) && kind == family(b) && WorkoutSource.overlapsInTime(a, b)
    }

    /// Rows sorted into physical sessions, oldest first; the row the list keeps comes first in each.
    public static func group(_ rows: [Stored]) -> [[Stored]] {
        var open: [[Stored]] = [], done: [[Stored]] = []
        for next in rows.sorted(by: { ($0.row.startTs, $0.key.deviceId) < ($1.row.startTs, $1.key.deviceId) }) {
            done += open.filter { group in group.allSatisfy { $0.row.endTs <= next.row.startTs } }
            open.removeAll { group in group.allSatisfy { $0.row.endTs <= next.row.startTs } }
            let hits = open.indices.filter { i in open[i].contains { same($0.row, next.row) } }
            guard let first = hits.first else { open.append([next]); continue }
            open[first].append(next)
            for i in hits.dropFirst().reversed() { open[first] += open[i]; open.remove(at: i) }
        }
        return (done + open).map { group in
            let kept = group.dropFirst().reduce(group[0].row) { WorkoutSource.preferred($0, $1.row) }
            let first = group.firstIndex { $0.row == kept } ?? 0
            return [group[first]] + group.enumerated().filter { $0.offset != first }.map(\.element)
        }.sorted { $0[0].row.startTs < $1[0].row.startTs }
    }

    /// One series per kind out of all copies, and the ones left over.
    static func choose(_ all: [SessionSeries]) -> (used: [MeasuredKind: SessionSeries], unused: [SessionSeries]) {
        var used: [MeasuredKind: SessionSeries] = [:]
        for s in all { used[s.kind] = used[s.kind].map { SessionSeries.better($0, s) } ?? s }
        return (used, all.filter { used[$0.kind] != $0 })
    }

    // MARK: - Reading

    /// Every session starting in `[from, to]`, oldest first. `families` leaves the others out before anything is read.
    public static func sessions(store: WhoopStore, from: Int, to: Int,
                                families: Set<PlannedDay.Family>? = nil) async -> [MeasuredSession] {
        // A copy may have started a little earlier than the row asked for.
        let rows = await rows(store: store, from: from - 86_400, to: to)
        var out: [MeasuredSession] = []
        for group in group(rows) where group[0].row.startTs >= from {
            if let families, !families.contains(family(group[0].row)) { continue }
            out.append(await measured(group, store: store))
        }
        return out
    }

    /// The session a stored workout belongs to, whichever copy is asked for.
    public static func session(store: WhoopStore, key: WorkoutKey) async -> MeasuredSession? {
        let rows = await rows(store: store, from: key.startTs - 86_400, to: key.startTs + 86_400)
        guard let group = group(rows).first(where: { $0.contains { $0.key == key } }) else { return nil }
        return await measured(group, store: store)
    }

    static func rows(store: WhoopStore, from: Int, to: Int) async -> [Stored] {
        let devices = (try? await store.registryWriter.read { db in
            try String.fetchAll(db, sql: "SELECT DISTINCT deviceId FROM workout WHERE startTs >= ? AND startTs <= ?",
                                arguments: [from, to])
        }) ?? []
        var out: [Stored] = []
        for device in devices.sorted() {
            let rows = (try? await store.workouts(deviceId: device, from: from, to: to, limit: 100_000)) ?? []
            out += rows.map { Stored(key: WorkoutKey(deviceId: device, startTs: $0.startTs, sport: $0.sport), row: $0) }
        }
        return out
    }

    private static func measured(_ group: [Stored], store: WhoopStore) async -> MeasuredSession {
        var series: [SessionSeries] = []
        var lengths: (source: MeasureSource, all: [PoolLength])?
        for copy in group {
            series += (try? await store.sessionSeries(for: copy.key)) ?? []
            for (source, all) in (try? await store.poolLengths(for: copy.key)) ?? [:] {
                // The copy with the most lengths; on a tie the one closer to the watch.
                let better = lengths.map { all.count > $0.all.count
                    || (all.count == $0.all.count && MeasureSource.closer(source, $0.source)) } ?? true
                if better { lengths = (source, all) }
            }
        }
        let chosen = choose(series)
        let row = group[0].row
        return MeasuredSession(
            keys: group.map(\.key), row: row, family: family(row),
            day: StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(row.startTs))),
            series: chosen.used, unused: chosen.unused, lengths: lengths?.all ?? [], lengthSource: lengths?.source)
    }

    /// The session on its grids with heart rate: the strap's (WHOOP 4.0 seconds without beats left out, as every other
    /// analysis does), then what a copy brought itself.
    public static func trace(_ s: MeasuredSession, reader: StoreReader) async -> SessionTrace {
        var ids = reader.rawPhysiologyReadIds
        for id in s.keys.map(\.deviceId) where !ids.contains(id) { ids.append(id) }
        let hr = await StoreReader.beatSupportedHRSamples(store: reader.store, ids: ids, from: s.startTs, to: s.endTs,
                                                          limit: SecondGrid.maxSeconds)
        return SessionTrace(family: s.family, startTs: s.startTs, endTs: s.endTs,
                            heartRate: SecondGrid.heartRate(hr.map { MeasuredSample(ts: Double($0.ts), value: Double($0.bpm)) }),
                            series: s.series.mapValues(\.grid))
    }

    /// The sessions of the last `days` as the learning and the radar read them.
    static func radarSessions(reader: StoreReader, days: Int, today: String,
                              families: Set<PlannedDay.Family>) async -> [RadarSession] {
        guard let end = StoreReader.localDay(fromKey: PlannedWeek.addDays(today, 1)),
              let start = StoreReader.localDay(fromKey: PlannedWeek.addDays(today, -(days - 1))) else { return [] }
        var out: [RadarSession] = []
        for s in await sessions(store: reader.store, from: Int(start.timeIntervalSince1970),
                                to: Int(end.timeIntervalSince1970) - 1, families: families) {
            out.append(RadarSession(day: s.day, trace: await trace(s, reader: reader), distanceM: s.row.distanceM,
                                    lengths: s.lengths))
        }
        return out
    }

    /// The endurance sessions starting in `[from, to]`, newest first, each once under the row the workout list keeps.
    /// Reads no series. For the phone's health store, which is asked session by session; the phone remembers which ones
    /// it asked about. One that holds values already is in here too: the wearer may have allowed more since.
    public static func forHealthStore(store: WhoopStore, from: Int, to: Int) async -> [Stored] {
        guard from <= to else { return [] }
        let families: Set<PlannedDay.Family> = [.running, .cycling, .swimming, .rowing, .hiking, .walking]
        var out: [Stored] = []
        for group in group(await rows(store: store, from: from - 86_400, to: to))
        where group[0].row.startTs >= from && families.contains(family(group[0].row)) {
            out.append(group[0])
        }
        return out.reversed()
    }

    // MARK: - Writing what was measured

    /// Stores readings of one source with their workout, in the units of `MeasuredKind`. Android's Health Connect and a
    /// plain Bluetooth power meter say "power" whatever the sport, so on foot it is stored as running power. Readings
    /// more than ten minutes outside the workout are not its own (a day query of Health brings the neighbours along).
    /// Returns the kinds stored.
    @discardableResult
    public static func save(_ readings: [MeasuredKind: [MeasuredSample]], source: MeasureSource, for key: WorkoutKey,
                            endTs: Int, store: WhoopStore) async throws -> [MeasuredKind] {
        let foot = [PlannedDay.Family.running, .walking, .hiking].contains(family(sport: key.sport))
        let window = Double(key.startTs - 600)...Double(max(key.startTs, endTs) + 600)
        let series = readings.compactMap { kind, samples -> SessionSeries? in
            SessionSeries(kind: kind == .power && foot ? .runningPower : kind, source: source,
                          samples: samples.filter { window.contains($0.ts) })
        }
        try await store.saveSessionSeries(series, for: key)
        return series.map(\.kind).sorted { $0.rawValue < $1.rawValue }
    }

    // MARK: - Thresholds: learn, offer, answer

    /// What can be learned today for one threshold.
    public struct Learned: Codable, Equatable, Sendable {
        public var kind: ThresholdKind
        /// nil when there is nothing new to ask.
        public var offer: ThresholdOffer?
        /// The value in force, when the wearer accepted one.
        public var accepted: ThresholdDecision?
        /// Why nothing could be learned; nil when something was.
        public var refusal: ThresholdRefusal?
    }

    /// Both thresholds. Bicycle power comes from the power meter, and from climbs only when no ride in the window had
    /// one. `stated` is what the wearer typed in for the plan, so the same number is not offered back.
    public static func learn(reader: StoreReader, maxHeartRate: Double?, weightKg: Double?,
                             gearKg: Double = ThresholdLearning.defaultGearKg,
                             stated: [ThresholdKind: Double] = [:], now: Date = Date()) async -> [Learned] {
        let today = StoreReader.localDayKey(now)
        let decisions = (try? await reader.store.thresholdDecisions()) ?? []
        let sessions = await radarSessions(reader: reader, days: ThresholdLearning.windowDays, today: today,
                                           families: [.cycling, .swimming])
        let rides = sessions.filter { $0.trace.family == .cycling }.map(\.ride)
        let power = rides.contains { $0.power != nil }
            ? ThresholdLearning.criticalPower(rides: rides, maxHeartRate: maxHeartRate, today: today)
            : ThresholdLearning.climbPower(rides: rides, riderKg: weightKg, gearKg: gearKg, maxHeartRate: maxHeartRate,
                                           today: today)
        let swim = ThresholdLearning.swimSpeed(
            swims: sessions.filter { !$0.lengths.isEmpty }.map { (day: $0.day, lengths: $0.lengths) }, today: today)
        return [(ThresholdKind.cyclingPower, power), (.swimSpeed, swim)].map { kind, result in
            var out = Learned(kind: kind, accepted: ThresholdOffers.current(kind, in: decisions))
            switch result {
            case .failure(let reason): out.refusal = reason
            case .success(let learned):
                out.offer = ThresholdOffers.offer(kind, learned: learned, decisions: decisions, stated: stated[kind],
                                                  now: Int(now.timeIntervalSince1970))
            }
            return out
        }
    }

    /// Stores the wearer's answer to an offer. An accepted value reaches the plan through `AthleteModelPass.latest`.
    @discardableResult
    public static func answer(_ offer: ThresholdOffer, _ answer: ThresholdDecision.Answer, store: WhoopStore,
                              now: Date = Date()) async -> Bool {
        (try? await store.saveThresholdDecision(offer.decision(answer, at: Int(now.timeIntervalSince1970)))) != nil
    }

    /// Takes an accepted value back. Also called when the wearer types a value of their own in the plan, which would
    /// otherwise stay hidden behind the accepted one.
    @discardableResult
    public static func clear(_ kind: ThresholdKind, store: WhoopStore, now: Date = Date()) async -> Bool {
        guard let decisions = try? await store.thresholdDecisions() else { return false }
        guard var last = ThresholdOffers.current(kind, in: decisions) else { return true }
        last.answer = .cleared
        last.decidedAt = max(last.decidedAt + 1, Int(now.timeIntervalSince1970))
        return (try? await store.saveThresholdDecision(last)) != nil
    }

    // MARK: - Radar

    /// The radar of a race today, with the picture of four weeks ago behind it. The thresholds are the ones the plan
    /// uses (`AthleteModelPass.latest` and what the wearer typed in: `setup`).
    public static func radar(_ race: RadarRace, reader: StoreReader, maxHeartRate: Double?, weightKg: Double?,
                             setup: StudioSetup? = nil, weeksLeft: Double? = nil, now: Date = Date()) async -> RadarPicture {
        let today = StoreReader.localDayKey(now), earlier = PlannedWeek.addDays(today, -28)
        let families: Set<PlannedDay.Family>
        switch race.sport {
        case .cycling: families = [.cycling]
        case .running: families = [.running]
        case .trail: families = [.running, .hiking]
        case .swimming: families = [.swimming]
        case .triathlon: families = [.swimming, .cycling, .running]
        }
        let sessions = await radarSessions(reader: reader, days: RaceRadar.historyDays + 28, today: today, families: families)
        let decisions = (try? await reader.store.thresholdDecisions()) ?? []
        func measure(_ day: String) async -> [RadarAxis: Result<RadarMeasurement, RadarGap>] {
            var profile = await AthleteModelPass.stored(store: reader.store, onOrBefore: day)
                ?? AthleteProfile(experience: .beginner, computedFor: day)
            let end = StoreReader.localDay(fromKey: PlannedWeek.addDays(day, 1)).map { Int($0.timeIntervalSince1970) }
            let known = decisions.filter { $0.decidedAt < end ?? .max }
            profile = ThresholdOffers.applied(known, to: profile)
            if let setup { profile = setup.effectiveProfile(profile) }
            let athlete = RadarAthlete(
                weightKg: weightKg, maxHeartRate: maxHeartRate, criticalSpeed: profile.criticalSpeed?.value,
                cyclingPower: profile.criticalPower?.value,
                powerEstimated: ThresholdOffers.current(.cyclingPower, in: known)?.method == .climbs,
                swimSpeed: profile.criticalSwimSpeed?.value)
            return RaceRadar.measure(race.sport, sessions: sessions, athlete: athlete, today: day)
        }
        let current = await measure(today), before = await measure(earlier)
        return RaceRadar.read(race, now: current, before: before, weeksLeft: weeksLeft)
    }
}
