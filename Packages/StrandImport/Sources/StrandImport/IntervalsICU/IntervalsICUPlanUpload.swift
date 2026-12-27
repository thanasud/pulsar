import Foundation

/// One planned session as intervals.icu's calendar takes it. The structure travels as a workout file the site reads
/// itself, so Forge never writes its untyped `workout_doc`.
public struct IntervalsICUPlannedSession: Equatable, Sendable {
    /// Forge's name for the session (`IntervalsICUPlanUpload.uid`): the same session is always the same calendar entry.
    public var uid: String
    /// The local day, `yyyy-MM-dd`, and the minute after midnight when the plan has one.
    public var day: String
    public var startMinute: Int?
    /// intervals.icu's word for the sport (`Ride`, `Run`, `Swim`, ...).
    public var type: String
    public var name: String
    public var about: String?
    public var seconds: Int
    public var file: File?

    public struct File: Equatable, Sendable {
        public var name: String
        public var data: Data
        public init(name: String, data: Data) { self.name = name; self.data = data }
    }

    public init(uid: String, day: String, startMinute: Int? = nil, type: String, name: String, about: String? = nil,
                seconds: Int, file: File? = nil) {
        self.uid = uid; self.day = day; self.startMinute = startMinute; self.type = type; self.name = name
        self.about = about; self.seconds = seconds; self.file = file
    }
}

/// Requests that put planned sessions on the wearer's intervals.icu calendar and take them off, and the reader of the
/// answers. Network-free like the other directions: the host carries a request through `IntervalsICUTransport`, which
/// adds the key; no request holds it. By the official API description (events/bulk, events/bulk-delete); never sent to
/// the live service from here.
///
/// Every entry carries Forge's `uid` and is sent with `upsertOnUid`, so sending a session twice changes the one entry
/// instead of adding a second.
///
/// Analysis migration required: no.
public enum IntervalsICUPlanUpload {
    public static let uidPrefix = "forge-plan-"
    /// NOOP choice, to keep one request small.
    public static let batchSize = 50

    /// The name of one session of one week of a plan.
    public static func uid(planID: String, week: Int, sessionID: String) -> String {
        "\(uidPrefix)\(planID)-\(week)-\(sessionID)"
    }

    public static func isOwn(_ id: String?) -> Bool { id?.hasPrefix(uidPrefix) == true }

    /// `POST …/events/bulk`, at most `batchSize` sessions each; none for an empty list.
    public static func requests(athleteID: String, sessions: [IntervalsICUPlannedSession]) -> [IntervalsICURequest] {
        batches(sessions).map { batch in
            IntervalsICURequest(method: .post, path: path(athleteID) + "/bulk",
                                query: ["upsertOnUid": "true", "updatePlanApplied": "false"],
                                body: json(batch.map(entry)), contentType: "application/json")
        }
    }

    /// `PUT …/events/bulk-delete` for entries Forge made (their event ids, from the ledger).
    public static func deleteRequests(athleteID: String, eventIDs: [Int]) -> [IntervalsICURequest] {
        batches(eventIDs).map { batch in
            IntervalsICURequest(method: .put, path: path(athleteID) + "/bulk-delete", body: json(batch.map { ["id": $0] }),
                                contentType: "application/json")
        }
    }

    /// The event id of every session of Forge's in an answer to `requests`, by uid; foreign entries are left out.
    /// Throws `IntervalsICUError.decode` when the body is not a list.
    public static func parse(_ data: Data) throws -> [String: Int] {
        guard let rows = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { throw IntervalsICUError.decode }
        return rows.reduce(into: [:]) { out, element in
            guard let row = element as? [String: Any], let id = IntervalsICUEvents.integer(row["id"]),
                  let uid = [row["uid"], row["external_id"]].compactMap({ $0 as? String }).first(where: isOwn) else { return }
            out[uid] = id
        }
    }

    private static func entry(_ s: IntervalsICUPlannedSession) -> [String: Any] {
        let minute = min(max(s.startMinute ?? 0, 0), 24 * 60 - 1)
        var row: [String: Any] = [
            "uid": s.uid, "external_id": s.uid, "category": "WORKOUT", "type": s.type, "name": s.name,
            "start_date_local": s.day + String(format: "T%02d:%02d:00", minute / 60, minute % 60),
            "moving_time": max(0, s.seconds),
        ]
        if let about = s.about, !about.isEmpty { row["description"] = about }
        if let file = s.file {
            row["filename"] = file.name
            row["file_contents_base64"] = file.data.base64EncodedString()
        }
        return row
    }

    private static func path(_ athleteID: String) -> String {
        "/api/v1/athlete/\(athleteID.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? athleteID)/events"
    }

    private static func json(_ value: Any) -> Data? {
        try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    private static func batches<T>(_ items: [T]) -> [[T]] {
        stride(from: 0, to: items.count, by: batchSize).map { Array(items[$0..<min($0 + batchSize, items.count)]) }
    }
}
