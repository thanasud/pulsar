import Foundation
import StrandImport
import WhoopProtocol
import WhoopStore

/// Exported workout files (GPX, TCX or FIT, from any brand) into the store, the same way on every platform: the
/// iPhone's Training tab and Data Sources call it directly, Android through the core's `import.file` with kind
/// `activity`. One file becomes one workout row under `ActivityFileImporter.sourceId`, with the climb the file
/// carries, its timestamped heart rate, what its sensors measured and, for foot sports, the day's summed steps. Registering the source as a
/// device stays with each app's registry.
///
/// Analysis migration required: no. The rows are the ones the single-file import already wrote; nothing derived
/// changes meaning.
public enum ActivityFileImport {

    /// What became of one file.
    public enum Outcome: Equatable, Sendable {
        /// Stored as a workout of this sport, starting at this unix second.
        case imported(sport: String, startTs: Int)
        /// Over `ActivityFileImporter.maxBytes`.
        case tooLarge
        /// Parsed, but no workout with a duration in it.
        case noActivity
        /// The store refused the write.
        case failed(String)

        public var succeeded: Bool { if case .imported = self { return true } else { return false } }
    }

    /// One picked file: its name (for format detection and the summary) and its bytes.
    public struct File: Sendable {
        public let name: String
        public let data: Data
        public init(name: String, data: Data) { self.name = name; self.data = data }
    }

    /// A finished batch: what became of every file, in the order given.
    public struct Batch: Sendable {
        public let results: [(name: String, outcome: Outcome)]
        public var importedCount: Int { results.filter { $0.outcome.succeeded }.count }
        public var failedNames: [String] { results.filter { !$0.outcome.succeeded }.map(\.name) }
    }

    /// Import every file, one after the other. A file that fails leaves the others untouched.
    public static func importFiles(_ files: [File], store: WhoopStore, calendar: Calendar = .current) async -> Batch {
        var results: [(name: String, outcome: Outcome)] = []
        for file in files {
            results.append((file.name, await importFile(file, store: store, calendar: calendar)))
        }
        return Batch(results: results)
    }

    /// Import one file. Re-importing the same file replaces its row rather than adding a second one (the row is
    /// keyed on start and sport, the heart rate on its timestamps).
    ///
    /// `provenance` is what the row's `source` column says. The row is always stored in the activity-file
    /// namespace, so every reader of the workout union, the heart rate and the cross-source dedup sees it the same
    /// way; a file fetched from intervals.icu passes `WorkoutSource.intervalsICUSource` so it is never sent back.
    public static func importFile(_ file: File, store: WhoopStore, calendar: Calendar = .current,
                                  provenance: String = ActivityFileImporter.sourceId) async -> Outcome {
        if file.data.count > ActivityFileImporter.maxBytes { return .tooLarge }
        let parsed = ActivityFileImporter.parse(data: file.data, filename: file.name)
        guard let activity = parsed.activity, let seconds = activity.durationS, seconds > 0 else { return .noActivity }
        let source = ActivityFileImporter.sourceId
        let sport = ActivityFileImporter.workoutSport(from: activity.sport)
        let row = WorkoutRow(
            startTs: Int(activity.start.timeIntervalSince1970),
            endTs: Int(activity.end.timeIntervalSince1970),
            sport: sport,
            source: provenance,
            durationS: activity.durationS,
            energyKcal: activity.energyKcal,
            avgHr: activity.avgHr,
            maxHr: activity.maxHr,
            strain: nil,                         // never a fabricated cardiovascular strain
            distanceM: activity.distanceM,
            zonesJSON: nil,
            notes: activity.importNote(),
            steps: activity.steps
        )
        do {
            try await store.upsertDevice(id: source, mac: nil, name: "Workout files")
            try await upsertKeepingDaySteps(row, start: activity.start, heartRate: activity.hrSamples, store: store,
                                            calendar: calendar)
            let key = WorkoutKey(deviceId: source, startTs: row.startTs, sport: row.sport)
            if let ascent = activity.ascentM {
                try await store.upsertWorkoutElevations([WorkoutElevationRow(
                    key: key, ascentM: ascent, descentM: nil, source: WorkoutElevationSource.file,
                    updatedAtTs: Int(Date().timeIntervalSince1970))])
            }
            // The route for Android's map (Apple keeps its routes in files and never reads the column).
            if activity.route.count >= 2 {
                try await store.setWorkoutRoutePolyline(encodePolyline(activity.route), key: key)
            }
            // What the file's sensors measured, beside its own row (`SessionMeasures` decides which copy of a ride counts).
            // A corrected file replaces all of it: a channel or length it no longer has goes too.
            try await store.replaceSessionMeasures(activity.series, poolLengths: activity.poolLengths, source: .file, for: key)
            return .imported(sport: sport, startTs: row.startTs)
        } catch {
            return .failed(String(describing: error))
        }
    }

    /// Stores one activity-file session and its day's step total together (#1058). The total is the sum over all
    /// of that day's sessions, so a second file adds to the first; it is written after every import, whatever
    /// the file carried, because a re-import replaces its session's steps: a corrected file without steps takes
    /// its old steps out of the day, and a day left with no steps has its total cleared instead of keeping the old
    /// one. The file's heart rate goes in with it, in place of what an earlier import of the session left. One
    /// transaction (`WhoopStore.upsertWorkoutKeepingDaySteps`), so when this write fails nothing changes, and only the
    /// day's `steps` column is written.
    ///
    /// The transaction ends here. Elevation, route and the measured series are written after it, each on its own: when
    /// one of those fails, the session is already stored, and importing the file again adds the rest.
    public static func upsertKeepingDaySteps(_ row: WorkoutRow, start: Date, heartRate: [ActivityHRSample] = [],
                                             store: WhoopStore, calendar: Calendar = .current) async throws {
        let span = daySpan(containing: start, calendar: calendar)
        try await store.upsertWorkoutKeepingDaySteps(row, deviceId: ActivityFileImporter.sourceId, day: span.key,
                                                     dayFrom: Int(span.start.timeIntervalSince1970),
                                                     dayTo: Int(span.end.timeIntervalSince1970),
                                                     heartRate: heartRate.map { HRSample(ts: $0.ts, bpm: $0.bpm) })
    }

    /// The local day holding `date` in `calendar`'s time zone: its `yyyy-MM-dd` key and its [start, end) span, both
    /// from ONE Gregorian calendar in that zone. The key and the span used to come from two clocks (the key from
    /// the process's zone, the span from `calendar`), so a caller's zone that differs from the process's stored
    /// the day's total under the neighbouring key. Gregorian whatever `calendar`'s own system, because day keys
    /// are always Gregorian (`StoreReader.localDayKey`); the span is a calendar day, so 23 or 25 h across a
    /// daylight-saving change. With the default `.current` calendar the key is the one `localDayKey` gives.
    static func daySpan(containing date: Date, calendar: Calendar) -> (key: String, start: Date, end: Date) {
        calendar.dayKeySpan(containing: date)
    }

    /// Google's encoded polyline at five decimals, the format Android's `RouteMath.decode` reads.
    static func encodePolyline(_ points: [RoutePoint]) -> String {
        var out = ""
        var previousLat = 0, previousLon = 0
        func append(_ delta: Int) {
            var value = delta < 0 ? ~(delta << 1) : delta << 1
            while value >= 0x20 {
                out.unicodeScalars.append(Unicode.Scalar(UInt8((0x20 | (value & 0x1f)) + 63)))
                value >>= 5
            }
            out.unicodeScalars.append(Unicode.Scalar(UInt8(value + 63)))
        }
        for point in points {
            let lat = Int((point.lat * 1e5).rounded()), lon = Int((point.lon * 1e5).rounded())
            append(lat - previousLat); append(lon - previousLon)
            previousLat = lat; previousLon = lon
        }
        return out
    }
}
