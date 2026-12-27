import Foundation
import StrandImport
import StrandTraining
import WhoopStore

// MARK: - What belongs to races beside the plan: courses, shoes, sweat tests
//
// Reads and writes `raceRecord` (GRDB v131). A race's own answers are in its goal (`StudioGoal.race`).
//
// Analysis migration required: no. The wearer's input; the distance of a pair is added up when it is shown.

/// Why a file is not a course.
public enum CourseFileError: String, Error, Codable, CaseIterable, Sendable {
    case unreadable, tooShort, tooLong
}

/// A pair of running shoes.
public struct RaceShoe: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var kind: ShoeMileage.Kind
    /// Metres it already had when it was added.
    public var startM: Double
    public var addedAt: Int
    /// Since when runs count for this pair unless another was named. nil when it is not the everyday pair.
    public var everydaySince: Int?
    public var retired: Bool

    public init(id: String = UUID().uuidString, name: String, kind: ShoeMileage.Kind = .daily, startM: Double = 0,
                addedAt: Int, everydaySince: Int? = nil, retired: Bool = false) {
        self.id = id; self.name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        self.kind = kind; self.startM = startM.isFinite ? min(5_000_000, max(0, startM)) : 0
        self.addedAt = addedAt; self.everydaySince = everydaySince; self.retired = retired
    }
}

/// One run as the shoe page needs it.
public struct ShoeRun: Equatable, Sendable {
    public var startTs: Int
    public var distanceM: Double
    public init(startTs: Int, distanceM: Double) { self.startTs = startTs; self.distanceM = distanceM }

    /// The runs with a distance among workout rows, newest first.
    public static func from(_ rows: [WorkoutRow]) -> [ShoeRun] {
        rows.filter { SessionMeasures.family($0) == .running && ($0.distanceM ?? 0) > 0 }
            .map { ShoeRun(startTs: $0.startTs, distanceM: $0.distanceM ?? 0) }
            .sorted { $0.startTs > $1.startTs }
    }
}

public struct SavedSweatTest: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    /// yyyy-MM-dd
    public var day: String
    public var test: SweatTest
    public init(id: String = UUID().uuidString, day: String, test: SweatTest) {
        self.id = id; self.day = day; self.test = test
    }
}

public enum RaceLibrary {

    // MARK: Courses

    /// Reads a GPX file into a course and stores it. The file itself is not kept.
    public static func addCourse(_ data: Data, name: String, store: WhoopStore, now: Int) async throws -> StoredCourse {
        guard let file = CourseFile.read(data) else { throw CourseFileError.unreadable }
        let route: CourseRoute
        do {
            route = try CourseRoute.build(file.points.map { CoursePoint(lat: $0.lat, lon: $0.lon, elevationM: $0.elevationM) })
        } catch CourseRouteError.tooShort { throw CourseFileError.tooShort
        } catch CourseRouteError.tooLong { throw CourseFileError.tooLong
        } catch { throw CourseFileError.unreadable }
        let clean = name.replacingOccurrences(of: ".gpx", with: "", options: [.caseInsensitive, .anchored, .backwards])
            .replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let course = StoredCourse(id: UUID().uuidString, name: String(clean.prefix(80)), addedAt: now, route: route)
        try await write(.course, id: course.id, course, store: store, now: now)
        return course
    }

    public static func course(_ id: String?, store: WhoopStore) async -> StoredCourse? {
        guard let id, let row = try? await store.raceRecord(.course, id: id) else { return nil }
        return read(row)
    }

    /// Removes courses no plan names any more: a replaced file, a discarded draft. A course added within the last day
    /// stays, because the builder's plan is not stored before its end.
    public static func dropUnusedCourses(store: WhoopStore, now: Int) async {
        guard let rows = try? await store.raceRecords(.course), !rows.isEmpty,
              let plans = try? await store.studioPlans() else { return }
        // A plan that cannot be read may still name one.
        guard plans.allSatisfy({ $0.plan != nil }) else { return }
        let used = Set(plans.compactMap(\.plan).flatMap(\.goals.goals).compactMap { $0.race?.courseId })
        for row in rows where !used.contains(row.id) && row.updatedAt < now - 86_400 {
            try? await store.deleteRaceRecord(.course, id: row.id)
        }
    }

    /// Puts a course into a race. The race's distance follows the course unless both name the same race: an official
    /// distance and a GPS track differ by up to a few percent (assumption: 3).
    public static func attach(_ course: StoredCourse?, to goal: inout StudioGoal) {
        var setup = goal.race ?? RaceSetup()
        setup.courseId = course?.id
        // Marks and stations belong to the course they were set on.
        if let route = course?.route {
            setup.setPlace(lat: route.start.lat, lon: route.start.lon)
            if abs((goal.distanceM ?? 0) - route.lengthM) > route.lengthM * 0.03 { goal.distanceM = route.lengthM }
            setup.stations.removeAll { $0.distanceM > route.lengthM * 1.02 }
        }
        setup.terrain = []
        goal.race = setup
    }

    // MARK: Shoes

    public static func shoes(_ store: WhoopStore) async -> [RaceShoe] {
        ((try? await store.raceRecords(.shoe)) ?? []).compactMap(read).sorted { ($0.addedAt, $0.id) < ($1.addedAt, $1.id) }
    }

    /// The pair named for single runs, by the run's start.
    public static func shoeUses(_ store: WhoopStore) async -> [Int: String] {
        var out: [Int: String] = [:]
        for row in (try? await store.raceRecords(.shoeUse)) ?? [] {
            if let ts = Int(row.id) { out[ts] = row.json }
        }
        return out
    }

    /// How many days of runs the distances need: back to the oldest pair's first day or the oldest run named for one, and
    /// never under two years, which the list of runs shows.
    public static func runDays(_ shoes: [RaceShoe], uses: [Int: String], now: Int) -> Int {
        let first = (shoes.flatMap { [$0.addedAt, $0.everydaySince ?? $0.addedAt] } + uses.keys).filter { $0 > 0 }.min() ?? now
        return max(730, (now - first) / 86_400 + 2)
    }

    /// The pair a run was in: the one named for it, else the everyday pair since that became one.
    public static func shoe(of run: ShoeRun, shoes: [RaceShoe], uses: [Int: String]) -> String? {
        if let named = uses[run.startTs] { return shoes.contains { $0.id == named } ? named : nil }
        return shoes.first { s in s.everydaySince.map { run.startTs >= $0 } ?? false }?.id
    }

    /// Metres on every pair.
    public static func mileage(_ shoes: [RaceShoe], uses: [Int: String], runs: [ShoeRun]) -> [String: Double] {
        var out = Dictionary(shoes.map { ($0.id, $0.startM) }, uniquingKeysWith: { a, _ in a })
        for run in runs { if let id = shoe(of: run, shoes: shoes, uses: uses) { out[id, default: 0] += run.distanceM } }
        return out
    }

    public static func save(_ shoe: RaceShoe, store: WhoopStore, now: Int) async {
        try? await write(.shoe, id: shoe.id, shoe, store: store, now: now)
    }

    /// Makes a pair the everyday one from now on, or none (nil). Runs that counted for the pair before are written down
    /// for it first, so its distance never changes with the choice.
    public static func setEveryday(_ id: String?, store: WhoopStore, runs: [ShoeRun], now: Int) async {
        let all = await shoes(store), uses = await shoeUses(store)
        for run in runs where uses[run.startTs] == nil {
            if let worn = shoe(of: run, shoes: all, uses: uses) { await use(worn, forRun: run.startTs, store: store, now: now) }
        }
        for var s in all where (s.everydaySince != nil) != (s.id == id) {
            s.everydaySince = s.id == id ? now : nil
            await save(s, store: store, now: now)
        }
    }

    /// Names the pair of one run; an empty id says none of them.
    public static func use(_ shoeId: String, forRun startTs: Int, store: WhoopStore, now: Int) async {
        try? await store.upsertRaceRecord(.shoeUse, RaceRecord(id: String(startTs), json: shoeId, updatedAt: now))
    }

    public static func deleteShoe(_ id: String, store: WhoopStore) async {
        for (ts, worn) in await shoeUses(store) where worn == id {
            try? await store.deleteRaceRecord(.shoeUse, id: String(ts))
        }
        try? await store.deleteRaceRecord(.shoe, id: id)
    }

    // MARK: Sweat tests

    /// Newest first.
    public static func sweatTests(_ store: WhoopStore) async -> [SavedSweatTest] {
        ((try? await store.raceRecords(.sweatTest)) ?? []).compactMap(read).sorted { ($0.day, $0.id) > ($1.day, $1.id) }
    }

    /// Stores a test that can be read; throws `SweatTest.Problem` for one that cannot.
    @discardableResult
    public static func save(_ test: SavedSweatTest, store: WhoopStore, now: Int) async throws -> SweatTest.Result {
        let result = try test.test.result()
        try await write(.sweatTest, id: test.id, test, store: store, now: now)
        return result
    }

    public static func deleteSweatTest(_ id: String, store: WhoopStore) async {
        try? await store.deleteRaceRecord(.sweatTest, id: id)
    }

    // MARK: JSON

    static func read<T: Decodable>(_ row: RaceRecord) -> T? {
        try? JSONDecoder().decode(T.self, from: Data(row.json.utf8))
    }

    static func write<T: Encodable>(_ kind: RaceRecordKind, id: String, _ value: T, store: WhoopStore, now: Int) async throws {
        let json = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        try await store.upsertRaceRecord(kind, RaceRecord(id: id, json: json, updatedAt: now))
    }
}
