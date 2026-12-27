import Foundation
import StrandAnalytics
import StrandImport

/// The planned workouts of the next days, read from the wearer's intervals.icu calendar (direction 4 of
/// `docs/fork/intervals-icu/PLAN.md`). Reads only; what Forge puts on that calendar is `IntervalsICUPlanOut`.
///
/// The raw events are kept (`IntervalsICUPlanCache`), not the converted templates: heart-rate targets are read
/// against the wearer's zone set at the moment the start sheet opens, so a changed zone set or max HR applies to the
/// kept plan as well, and the sheet can show the plan offline after the last fetch.
///
/// Analysis migration required: no. Nothing here is stored in the database or derived.
public enum IntervalsICUPlan {
    /// The days read from today on, today included.
    public static let defaultDays = 14

    /// Reads the planned workouts from today to `today + days - 1`, converts them against `zones` and returns them
    /// today first (by day, then start, then event id). When a cache is given, the events it read are kept there.
    /// Throws `IntervalsICUError`: `.unauthorized`, `.rateLimited`, `.server`, `.network` or `.decode`.
    public static func fetchPlan(transport: IntervalsICUTransport, credentials: IntervalsICUCredentials,
                                 today: Date = Date(), days: Int = defaultDays, zones: HRZoneSet?,
                                 cache: IntervalsICUPlanCache? = nil,
                                 calendar: Calendar = .current) async throws -> [IntervalsICUPlannedWorkout] {
        let snapshot = try await fetchSnapshot(transport: transport, credentials: credentials, today: today, days: days,
                                               calendar: calendar)
        await cache?.store(snapshot)
        return items(snapshot.events, from: snapshot.oldest, zones: zones)
    }

    /// The events of the window, unconverted, with the window and the moment they were read.
    public static func fetchSnapshot(transport: IntervalsICUTransport, credentials: IntervalsICUCredentials,
                                     today: Date = Date(), days: Int = defaultDays,
                                     calendar: Calendar = .current) async throws -> IntervalsICUPlanSnapshot {
        guard !credentials.athleteID.isEmpty, !credentials.apiKey.isEmpty else { throw IntervalsICUError.notConnected }
        let (oldest, newest) = window(today: today, days: days, calendar: calendar)
        let request = IntervalsICUEvents.request(athleteID: credentials.athleteID, oldest: oldest, newest: newest)
        let response: IntervalsICUResponse
        do {
            response = try await transport.send(request)
        } catch let error as IntervalsICUError {
            throw error
        } catch {
            throw IntervalsICUError.network
        }
        let events = try IntervalsICUEvents.parse(try IntervalsICU.checked(response))
        return IntervalsICUPlanSnapshot(fetchedAt: today, oldest: oldest, newest: newest, events: events)
    }

    /// The kept plan from today on, converted against `zones`; empty before the first fetch.
    public static func cachedPlan(cache: IntervalsICUPlanCache, today: Date = Date(), zones: HRZoneSet?,
                                  calendar: Calendar = .current) async -> [IntervalsICUPlannedWorkout] {
        guard let snapshot = await cache.snapshot() else { return [] }
        return items(snapshot.events, from: IntervalsICUEvents.dayKey(today, calendar: calendar), zones: zones)
    }

    /// The guided templates planned for one day, in plan order: what the start sheet offers as "from intervals.icu".
    public static func templates(for day: Date, in plan: [IntervalsICUPlannedWorkout],
                                 calendar: Calendar = .current) -> [IntervalTemplate] {
        let key = IntervalsICUEvents.dayKey(day, calendar: calendar)
        return plan.filter { $0.day == key }.compactMap(\.template)
    }

    /// The same from the kept plan, so it works offline.
    public static func templates(for day: Date, cache: IntervalsICUPlanCache, zones: HRZoneSet?,
                                 calendar: Calendar = .current) async -> [IntervalTemplate] {
        templates(for: day, in: await cachedPlan(cache: cache, today: day, zones: zones, calendar: calendar),
                  calendar: calendar)
    }

    /// One template of the kept plan by its `icu.<event id>` id, for a workout started from it; nil when the plan no
    /// longer has it or it is not guided.
    public static func template(id: String, cache: IntervalsICUPlanCache, zones: HRZoneSet?) async -> IntervalTemplate? {
        guard IntervalsICUPlannedWorkout.isPlanTemplateID(id), let snapshot = await cache.snapshot() else { return nil }
        return snapshot.events.lazy.compactMap { IntervalsICUPlannedWorkout.from($0, zones: zones) }
            .first { $0.id == id }?.template
    }

    /// Converted and sorted, events before `from` (a day key) left out.
    static func items(_ events: [IntervalsICUEvent], from: String, zones: HRZoneSet?) -> [IntervalsICUPlannedWorkout] {
        events.compactMap { IntervalsICUPlannedWorkout.from($0, zones: zones) }
            .filter { $0.day >= from }
            .sorted { a, b in
                if a.day != b.day { return a.day < b.day }
                if a.startLocal != b.startLocal { return a.startLocal < b.startLocal }
                return a.eventID < b.eventID
            }
    }

    /// The first and last day of the window, both inclusive; `days` is held to 1...42.
    static func window(today: Date, days: Int, calendar: Calendar) -> (String, String) {
        let span = min(max(days, 1), 42)
        let start = calendar.startOfDay(for: today)
        // Noon of the last day, so a daylight-saving change in between cannot land on the day before.
        let noon = calendar.date(byAdding: .hour, value: 12, to: start) ?? start
        let last = calendar.date(byAdding: .day, value: span - 1, to: noon) ?? noon
        return (IntervalsICUEvents.dayKey(today, calendar: calendar), IntervalsICUEvents.dayKey(last, calendar: calendar))
    }
}

/// The events of one fetch, with the window it covered and when it was read.
public struct IntervalsICUPlanSnapshot: Codable, Equatable, Sendable {
    public var fetchedAt: Date
    public var oldest: String
    public var newest: String
    public var events: [IntervalsICUEvent]

    public init(fetchedAt: Date, oldest: String, newest: String, events: [IntervalsICUEvent]) {
        self.fetchedAt = fetchedAt; self.oldest = oldest; self.newest = newest; self.events = events
    }
}

/// The last fetched plan, in memory and, when a directory is given, as one JSON file there
/// (`intervals-icu-plan.json`), like `ProjectPageStore` keeps the project page. The host passes a caches directory:
/// the file is a copy of the wearer's calendar, never a backup's business, and needs no migration. A file that cannot
/// be read counts as no plan.
public actor IntervalsICUPlanCache {
    public static let fileName = "intervals-icu-plan.json"

    private let file: URL?
    private var memory: IntervalsICUPlanSnapshot?
    private var loaded = false

    public init(directory: URL? = nil) {
        file = directory?.appendingPathComponent(Self.fileName, isDirectory: false)
        if let directory { try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
    }

    public func snapshot() -> IntervalsICUPlanSnapshot? {
        if !loaded {
            loaded = true
            if let file, let data = try? Data(contentsOf: file) {
                memory = try? JSONDecoder().decode(IntervalsICUPlanSnapshot.self, from: data)
            }
        }
        return memory
    }

    public func store(_ snapshot: IntervalsICUPlanSnapshot) {
        memory = snapshot
        loaded = true
        if let file, let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: file, options: .atomic) }
    }

    /// Forgets the plan, for a disconnect.
    public func clear() {
        memory = nil
        loaded = true
        if let file { try? FileManager.default.removeItem(at: file) }
    }
}
