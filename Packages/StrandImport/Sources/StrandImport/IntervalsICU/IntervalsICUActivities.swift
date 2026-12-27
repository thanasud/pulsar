import Foundation
import ZIPFoundation

/// The activity half of the intervals.icu wire: the list of the wearer's activities, the original file of one, and
/// the upload of a Forge workout as a FIT file. Pure request building and parsing; the host only carries the bytes
/// (`IntervalsICUTransport`). Plan: `docs/fork/intervals-icu/PLAN.md`, directions 2 and 3.
public enum IntervalsICUActivities {

    /// The `device_name` every upload carries.
    public static let deviceName = "NOOP Forge"

    /// Where an activity reached intervals.icu (the spec's `Activity.source` enum). A value the spec adds later
    /// arrives as `.other` rather than failing the list.
    public enum Source: Equatable, Hashable, Sendable {
        case strava, upload, manual, garminConnect, oauthClient, dropbox, polar, suunto, coros, wahoo, zwift, zepp
        case concept2, huawei, hevy
        case other(String)

        public init(rawValue: String) {
            switch rawValue.uppercased() {
            case "STRAVA": self = .strava
            case "UPLOAD": self = .upload
            case "MANUAL": self = .manual
            case "GARMIN_CONNECT": self = .garminConnect
            case "OAUTH_CLIENT": self = .oauthClient
            case "DROPBOX": self = .dropbox
            case "POLAR": self = .polar
            case "SUUNTO": self = .suunto
            case "COROS": self = .coros
            case "WAHOO": self = .wahoo
            case "ZWIFT": self = .zwift
            case "ZEPP": self = .zepp
            case "CONCEPT2": self = .concept2
            case "HUAWEI": self = .huawei
            case "HEVY": self = .hevy
            default: self = .other(rawValue)
            }
        }
    }

    /// One item of the activity list, with only the fields `listFields` asks for. Every field but the id is
    /// optional: the list hands out an empty stub for a Strava activity, and `fields` drops nulls.
    public struct Activity: Equatable, Sendable {
        public var id: String
        /// Local wall-clock start as intervals.icu writes it, `2026-12-01T07:30:00`.
        public var startDateLocal: String?
        public var type: String?
        public var name: String?
        public var source: Source?
        public var externalID: String?
        /// The original file's type as intervals.icu names it (`fit`, `tcx`, `gpx`), nil when there is none.
        public var fileType: String?
        public var movingTime: Int?
        public var distance: Double?
        public var averageHeartrate: Int?

        public init(id: String, startDateLocal: String? = nil, type: String? = nil, name: String? = nil,
                    source: Source? = nil, externalID: String? = nil, fileType: String? = nil,
                    movingTime: Int? = nil, distance: Double? = nil, averageHeartrate: Int? = nil) {
            self.id = id; self.startDateLocal = startDateLocal; self.type = type; self.name = name
            self.source = source; self.externalID = externalID; self.fileType = fileType
            self.movingTime = movingTime; self.distance = distance; self.averageHeartrate = averageHeartrate
        }

        /// The local day (`yyyy-MM-dd`) the activity started on, nil when the start is missing or malformed.
        public var localDay: String? {
            guard let start = startDateLocal, start.count >= 10 else { return nil }
            let day = String(start.prefix(10))
            let parts = day.split(separator: "-")
            guard parts.count == 3, parts.allSatisfy({ $0.allSatisfy(\.isNumber) }) else { return nil }
            return day
        }
    }

    /// The fields the list asks for, so a year of activities stays a small response.
    public static let listFields = ["id", "start_date_local", "type", "name", "source", "external_id", "file_type",
                                    "moving_time", "distance", "average_heartrate"]

    // MARK: - Requests

    /// `GET /api/v1/athlete/{id}/activities?oldest=…&newest=…&fields=…`. `oldest` and `newest` are local ISO dates
    /// (`2026-12-01`); `newest` nil means "until now".
    public static func listRequest(athleteID: String, oldest: String, newest: String? = nil) -> IntervalsICURequest {
        var query = ["oldest": oldest, "fields": listFields.joined(separator: ",")]
        if let newest { query["newest"] = newest }
        return IntervalsICURequest(method: .get, path: "/api/v1/athlete/\(pathSegment(athleteID))/activities",
                                   query: query)
    }

    /// `GET /api/v1/activity/{id}/file`: the original file as it was uploaded (FIT, TCX or GPX, possibly gzipped).
    public static func fileRequest(activityID: String) -> IntervalsICURequest {
        IntervalsICURequest(method: .get, path: "/api/v1/activity/\(pathSegment(activityID))/file", accept: "*/*")
    }

    /// `POST /api/v1/athlete/{id}/activities` with the FIT file as the multipart part `file`, and the activity's
    /// name, description, device name and external id as query parameters. `boundary` is injectable so the body
    /// is reproducible in a test; the default is unique per call.
    public static func uploadRequest(athleteID: String, fit: Data, filename: String, name: String,
                                     description: String? = nil, externalID: String,
                                     boundary: String = "NOOPForge-" + UUID().uuidString) -> IntervalsICURequest {
        var query = ["name": name, "device_name": deviceName, "external_id": externalID]
        if let description, !description.isEmpty { query["description"] = description }
        return IntervalsICURequest(
            method: .post, path: "/api/v1/athlete/\(pathSegment(athleteID))/activities", query: query,
            body: multipartBody(boundary: boundary, fieldName: "file", filename: fitFilename(filename),
                                partContentType: "application/octet-stream", data: fit),
            contentType: multipartContentType(boundary: boundary))
    }

    // MARK: - multipart/form-data (RFC 7578)

    /// The request's `Content-Type` header value for a multipart body with `boundary`.
    public static func multipartContentType(boundary: String) -> String {
        "multipart/form-data; boundary=\(boundary)"
    }

    /// One file part, CRLF line ends, closed by the final boundary:
    ///
    ///     --B CRLF
    ///     Content-Disposition: form-data; name="file"; filename="x.fit" CRLF
    ///     Content-Type: application/octet-stream CRLF
    ///     CRLF
    ///     <bytes> CRLF
    ///     --B-- CRLF
    public static func multipartBody(boundary: String, fieldName: String, filename: String,
                                     partContentType: String, data: Data) -> Data {
        var body = Data()
        func line(_ text: String) { body.append(Data((text + "\r\n").utf8)) }
        line("--\(boundary)")
        line("Content-Disposition: form-data; name=\"\(headerSafe(fieldName))\"; filename=\"\(headerSafe(filename))\"") // i18n: ignore a multipart header on the wire
        line("Content-Type: \(partContentType)")
        line("")
        body.append(data)
        line("")
        line("--\(boundary)--")
        return body
    }

    /// A file name intervals.icu reads as FIT: letters, digits, dot, dash and underscore only, ending in `.fit`.
    static func fitFilename(_ name: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        var clean = String(name.map { allowed.contains($0) ? $0 : "-" })
        if clean.lowercased().hasSuffix(".fit") { clean = String(clean.dropLast(4)) }
        if clean.isEmpty { clean = "workout" }
        return clean + ".fit"
    }

    /// No quote, backslash or line break can end the quoted header value early.
    private static func headerSafe(_ value: String) -> String {
        String(value.filter { $0 != "\"" && $0 != "\\" && $0 != "\r" && $0 != "\n" })
    }

    /// An id as one path segment: unreserved characters stay, everything else is percent-encoded.
    static func pathSegment(_ id: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return id.addingPercentEncoding(withAllowedCharacters: allowed) ?? id
    }

    // MARK: - Parsing

    /// The activity list. A body that is not a JSON array throws `IntervalsICUError.decode`; an item without an id
    /// is dropped.
    public static func parseList(_ data: Data) throws -> [Activity] {
        guard let array = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else {
            throw IntervalsICUError.decode
        }
        return array.compactMap { item -> Activity? in
            guard let object = item as? [String: Any], let id = string(object["id"]), !id.isEmpty else { return nil }
            return Activity(id: id, startDateLocal: string(object["start_date_local"]), type: string(object["type"]),
                            name: string(object["name"]), source: string(object["source"]).map(Source.init(rawValue:)),
                            externalID: string(object["external_id"]), fileType: string(object["file_type"]),
                            movingTime: int(object["moving_time"]), distance: double(object["distance"]),
                            averageHeartrate: int(object["average_heartrate"]))
        }
    }

    /// The intervals.icu id of the activity an upload created (`UploadResponse.activities[0].id`, else its `id`).
    public static func parseUploadResponse(_ data: Data) throws -> String {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw IntervalsICUError.decode
        }
        let first = (object["activities"] as? [Any])?.first as? [String: Any]
        guard let id = string(first?["id"]) ?? string(object["id"]), !id.isEmpty else { throw IntervalsICUError.decode }
        return id
    }

    private static func string(_ any: Any?) -> String? {
        switch any {
        case let s as String: return s
        case let n as NSNumber: return n.stringValue
        default: return nil
        }
    }

    private static func double(_ any: Any?) -> Double? {
        guard let n = any as? NSNumber, n.doubleValue.isFinite else { return nil }
        return n.doubleValue
    }

    private static func int(_ any: Any?) -> Int? {
        guard let d = double(any), abs(d) < 1e15 else { return nil }
        return Int(d.rounded())
    }

    // MARK: - The original file

    /// The file bytes the activity-file importer reads: a gzip member is unpacked (intervals.icu accepts and keeps
    /// uploads as `.gz`), anything else passes through. Nil for a gzip that is malformed, fails its checksum or
    /// would unpack past `limit` (a crafted file must not exhaust memory).
    public static func originalFile(_ data: Data, limit: Int = ActivityFileImporter.maxBytes) -> Data? {
        isGzip(data) ? gunzip(data, limit: limit) : data
    }

    static func isGzip(_ data: Data) -> Bool {
        data.count >= 18 && data[data.startIndex] == 0x1F && data[data.startIndex + 1] == 0x8B
    }

    /// One gzip member (RFC 1952): the header with its optional fields, a raw deflate stream, then CRC-32 and the
    /// unpacked size. The deflate stream goes through ZIPFoundation, which the package already carries on every
    /// platform (Apple's Compression, zlib on Android).
    static func gunzip(_ data: Data, limit: Int) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count >= 18, bytes[0] == 0x1F, bytes[1] == 0x8B, bytes[2] == 8 else { return nil }
        let flags = bytes[3]
        var offset = 10
        if flags & 0x04 != 0 {                                   // FEXTRA
            guard offset + 2 <= bytes.count else { return nil }
            offset += 2 + Int(bytes[offset]) + Int(bytes[offset + 1]) << 8
        }
        for flag in [UInt8(0x08), 0x10] where flags & flag != 0 { // FNAME, FCOMMENT: zero-terminated
            while offset < bytes.count, bytes[offset] != 0 { offset += 1 }
            offset += 1
        }
        if flags & 0x02 != 0 { offset += 2 }                     // FHCRC
        let trailer = bytes.count - 8
        guard offset <= trailer else { return nil }
        let expectedCRC = UInt32(bytes[trailer]) | UInt32(bytes[trailer + 1]) << 8
            | UInt32(bytes[trailer + 2]) << 16 | UInt32(bytes[trailer + 3]) << 24
        let expectedSize = Int(bytes[trailer + 4]) | Int(bytes[trailer + 5]) << 8
            | Int(bytes[trailer + 6]) << 16 | Int(bytes[trailer + 7]) << 24
        guard expectedSize <= limit else { return nil }
        let stream = Data(bytes[offset..<trailer])
        var out = Data()
        var overflow = false
        do {
            _ = try Data.decompress(size: Int64(stream.count), bufferSize: 64 * 1024, skipCRC32: true,
                                    provider: { position, size in
                                        let start = Int(position)
                                        return stream.subdata(in: start..<min(start + size, stream.count))
                                    },
                                    consumer: { chunk in
                                        guard out.count + chunk.count <= limit else {
                                            overflow = true
                                            throw IntervalsICUError.decode
                                        }
                                        out.append(chunk)
                                    })
        } catch {
            return nil
        }
        guard !overflow, out.count & 0xFFFF_FFFF == expectedSize,
              out.crc32(checksum: 0) == expectedCRC else { return nil }
        return out
    }
}
