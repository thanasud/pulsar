import Foundation

/// What is known about a WHOOP 4.0's own clock, and since when. One reading for every screen and log line that says
/// anything about it: a strap whose clock is wrong sends live heart rate and stores nothing, so it looks fine while
/// every sync comes back empty (DX23876/noop#165).
///
/// A strap that acknowledges a set clock has only received it. `good` therefore always rests on a time the strap
/// itself gave afterwards.
public struct StrapClockVerdict: Codable, Equatable, Sendable {
    public enum Standing: String, Codable, Sendable { case good, wrong, unknown }

    /// What the standing rests on.
    public enum Evidence: String, Codable, Sendable {
        /// The strap answered a question for its time.
        case readBack
        /// The strap dated something it reported by itself just now.
        case liveTime
        /// The newest entry in the strap's memory is from the last few minutes.
        case newestRecord
        /// The strap was asked and gave no time.
        case noAnswer
        /// Nothing has been asked yet, or the strap is a 5.0/MG, where this check does not run.
        case notChecked
    }

    public var standing: Standing
    public var evidence: Evidence
    /// When this was observed, unix seconds; 0 for `notChecked`.
    public var observedAt: Int
    /// The time the strap gave, unix seconds; nil when it gave none.
    public var strapTime: Int?

    public init(standing: Standing, evidence: Evidence, observedAt: Int, strapTime: Int? = nil) {
        self.standing = standing
        self.evidence = evidence
        self.observedAt = observedAt
        self.strapTime = strapTime
    }

    public static let unchecked = StrapClockVerdict(standing: .unknown, evidence: .notChecked, observedAt: 0)

    /// The verdict as the phones keep it per strap between links; `unchecked` for anything unreadable.
    public init(stored: String?) {
        self = stored.flatMap { try? JSONDecoder().decode(StrapClockVerdict.self, from: Data($0.utf8)) } ?? .unchecked
    }

    public var stored: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
