import Foundation
import StrandTraining
import WhoopStore

// SessionAnalysis.swift: everything the measured values of one session say, in one answer for the session page on both
// platforms (training overhaul, stage 3, R8). Every part is a value or the reason there is none, never both.
//
// Analysis migration required: no.

/// A value, or why there is none.
public struct Insight<Value: Codable & Sendable>: Codable, Sendable {
    public var value: Value?
    public var reason: InsightRefusal?
    init(_ result: Result<Value, InsightRefusal>) {
        switch result { case .success(let v): value = v; case .failure(let r): reason = r }
    }
}

public struct SessionAnalysis: Codable, Sendable {
    /// One measured series in brief: the screen names the source and may draw `points`.
    public struct Series: Codable, Sendable {
        public var kind: MeasuredKind
        public var source: MeasureSource
        /// Another device measured it too and is not shown.
        public var alsoFrom: [MeasureSource]
        public var measuredSeconds: Int
        public var mean: Double
        public var highest: Double
        /// Means over equal stretches of the session for a chart, nil where nothing was measured.
        public var points: [Double?]
    }

    public var startTs: Int
    public var endTs: Int
    public var family: PlannedDay.Family
    public var series: [Series]
    /// Of power, or running power on foot; speed when neither was measured.
    public var bestEfforts: [SessionInsights.BestEffort]
    public var bestEffortsOf: MeasuredKind?
    public var decoupling: Insight<Decoupling>
    /// Runs only.
    public var longRun: Insight<LongRunDrift>?
    public var form: Insight<SessionInsights.RunningForm>?
    public var swim: PoolSwim?
    public var lengths: [Length]

    /// One length with its SWOLF worked out.
    public struct Length: Codable, Sendable {
        public var startTs: Double
        public var seconds: Double
        public var meters: Double
        public var strokes: Int?
        public var style: SwimStyle?
        public var swolf: Double?
    }
}

extension SessionMeasures {

    /// Points a chart of a session gets.
    public static let chartPoints = 240

    /// The analysis of the session a stored workout belongs to. nil when the workout is gone.
    public static func analysis(for key: WorkoutKey, reader: StoreReader, maxHeartRate: Double?) async -> SessionAnalysis? {
        guard let s = await session(store: reader.store, key: key) else { return nil }
        return analysis(s, trace: await trace(s, reader: reader), maxHeartRate: maxHeartRate)
    }

    static func analysis(_ s: MeasuredSession, trace t: SessionTrace, maxHeartRate: Double?) -> SessionAnalysis {
        let order = MeasuredKind.allCases
        let series = order.compactMap { kind -> SessionAnalysis.Series? in
            guard let one = s.series[kind] else { return nil }
            let values = one.grid.measured(from: t.startTs, to: t.endTs)
            guard let highest = values.max() else { return nil }
            return SessionAnalysis.Series(
                kind: kind, source: one.source, alsoFrom: s.unused.filter { $0.kind == kind }.map(\.source),
                measuredSeconds: values.count, mean: values.reduce(0, +) / Double(values.count), highest: highest,
                points: points(one.grid, from: t.startTs, to: t.endTs))
        }
        let effortKind = [MeasuredKind.power, .runningPower, .speed].first { s.series[$0] != nil }
        return SessionAnalysis(
            startTs: t.startTs, endTs: t.endTs, family: s.family, series: series,
            bestEfforts: effortKind.flatMap { s.series[$0] }.map { SessionInsights.bestEfforts($0.grid) } ?? [],
            bestEffortsOf: effortKind,
            decoupling: Insight(SessionInsights.decoupling(t, maxHeartRate: maxHeartRate)),
            longRun: s.family == .running ? Insight(SessionInsights.longRunDrift(t)) : nil,
            form: s.family == .running ? Insight(SessionInsights.runningForm(t)) : nil,
            swim: PoolSwim(s.lengths),
            lengths: s.lengths.map {
                SessionAnalysis.Length(startTs: $0.startTs, seconds: $0.seconds, meters: $0.meters, strokes: $0.strokes,
                                       style: $0.style, swolf: $0.swolf)
            })
    }

    static func points(_ grid: SecondGrid, from: Int, to: Int) -> [Double?] {
        let n = min(chartPoints, max(1, to - from))
        return (0..<n).map { i in grid.mean(from: from + (to - from) * i / n, to: from + (to - from) * (i + 1) / n) }
    }

    // MARK: - The same route again

    /// This session against every other one on the same route. `routes` holds the line of each stored workout (the iPhone
    /// keeps them in files, Android in the store). nil without a line, or when the route was never done before or since.
    public static func sameRoute(_ key: WorkoutKey, routes: [WorkoutKey: [RouteFix]], store: WhoopStore)
        async -> RouteComparison? {
        guard let line = routes[key], let own = await session(store: store, key: key) else { return nil }
        let kind = own.family
        let others = routes.filter { !own.keys.contains($0.key) && family(sport: $0.key.sport) == kind }.map { $0 }
        let hits = RouteMatch.matches(line, in: others.map(\.value)).map { others[$0].key }
        var attempts: [Int: RouteAttempt] = [:]
        for hit in hits {
            // Two copies of one ride are one attempt.
            guard let s = await session(store: store, key: hit), s.startTs != own.startTs else { continue }
            attempts[s.startTs] = attempt(s, line: routes[hit] ?? [])
        }
        return RouteComparison(attempt(own, line: line), others: Array(attempts.values))
    }

    /// The same from encoded lines: the store's own (Android, imports) and `files`, the iPhone's route files by
    /// "start|sport". Looks two years back.
    public static func sameRoute(_ key: WorkoutKey, files: [String: String] = [:], store: WhoopStore) async -> RouteComparison? {
        let reach = 730 * 86_400
        let from = key.startTs - reach, to = key.startTs + reach
        var lines = (try? await store.workoutRoutePolylines(from: from, to: to)) ?? [:]
        if !files.isEmpty {
            for r in await rows(store: store, from: from, to: to) where lines[r.key] == nil {
                lines[r.key] = files["\(r.key.startTs)|\(r.key.sport)"]
            }
        }
        guard lines[key] != nil else { return nil }
        return await sameRoute(key, routes: lines.compactMapValues(RouteMatch.decode), store: store)
    }

    /// The stored workout that began at `startTs`, for a page that knows only the shown row: the one of that sport, else
    /// an endurance one, else the first.
    public static func key(startTs: Int, sport: String?, store: WhoopStore) async -> WorkoutKey? {
        let found = await rows(store: store, from: startTs, to: startTs)
        return (found.first { $0.key.sport == sport } ?? found.first { family($0.row) != .other } ?? found.first)?.key
    }

    public static func family(sport: String) -> PlannedDay.Family { AthleteModelPass.family(sport: sport, kind: .other) }

    private static func attempt(_ s: MeasuredSession, line: [RouteFix]) -> RouteAttempt {
        let power = (s.series[.power] ?? s.series[.runningPower])?.grid
        return RouteAttempt(startTs: s.startTs, day: s.day, seconds: s.row.durationS ?? Double(s.endTs - s.startTs),
                            meters: s.row.distanceM ?? RouteMatch.length(line), heartRate: s.row.avgHr.map(Double.init),
                            power: power?.mean(from: s.startTs, to: s.endTs, share: SessionInsights.minMeasuredShare))
    }
}
