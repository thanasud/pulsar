import Foundation

/// One night as the strap recorded it, in five-minute stretches: where it found a pulse, where it recorded without one,
/// where it said it was off the wrist, where nothing was recorded and what has not arrived yet. Pure; the strip and the
/// skin contact line of the Strap Health page and its next step all read this one value.
///
/// Analysis migration required: no. A readout of stored samples.
public struct StrapNight: Equatable, Sendable {
    public enum State: String, Codable, Sendable, CaseIterable {
        case pulse, noPulse, offWrist, empty, pending
    }

    public struct Segment: Equatable, Sendable {
        public let state: State
        public let start: Int
        public let end: Int

        public init(state: State, start: Int, end: Int) { self.state = state; self.start = start; self.end = end }
    }

    public let start: Int
    public let end: Int
    /// Whether the bounds are a night the app found; false when they are the usual sleep window.
    public let isSleep: Bool
    /// Neighbouring stretches of one state joined, oldest first, covering start to end.
    public let segments: [Segment]
    /// Why the night holds hardly any pulse, by `MissingNightRule`, so this page and the missing-night message agree.
    public let reason: MissingNightRule.Reason?
    /// More than half of the night has not arrived: nothing can be said about it. Also for a night another source found
    /// (a watch, an import), since this is about the strap.
    public var mostlyPending: Bool { seconds(.pending) * 2 > end - start }

    public func seconds(_ state: State) -> Int {
        segments.reduce(0) { $0 + ($1.state == state ? $1.end - $1.start : 0) }
    }

    /// The stretches the strap was recording in, with or without a pulse.
    public var recordedSeconds: Int { seconds(.pulse) + seconds(.noPulse) }

    /// Of the time it was recording, the share in which it found a pulse; nil below an hour of recording.
    public var pulseShare: Double? {
        let recorded = recordedSeconds
        return recorded >= 3_600 ? Double(seconds(.pulse)) / Double(recorded) : nil
    }

    /// `arrivedUntil` is the newest moment of the strap's history in the store, nil when none reached this night.
    /// `pulse` and `motion` are the starts of the stretches (`MissingNightRule.coverageBucket`) holding each.
    public static func resolve(start: Int, end: Int, isSleep: Bool, arrivedUntil: Int?, pulse: Set<Int>, motion: Set<Int>,
                               offWrist: [(start: Int, end: Int)]) -> StrapNight? {
        guard end > start else { return nil }
        let bucket = MissingNightRule.coverageBucket
        let arrived = arrivedUntil ?? start
        var segments: [Segment] = []
        var covered = 0
        for at in stride(from: (start / bucket) * bucket, to: end, by: bucket) {
            let from = max(at, start), to = min(at + bucket, end), middle = (from + to) / 2
            let state: State
            if pulse.contains(at) {
                state = .pulse
                if from < arrived { covered += bucket }
            } else if from < arrived, offWrist.contains(where: { $0.start <= middle && middle < $0.end }) {
                state = .offWrist
            } else if motion.contains(at) {
                state = .noPulse
            } else {
                state = from < arrived ? .empty : .pending
            }
            if let last = segments.last, last.state == state {
                segments[segments.count - 1] = Segment(state: state, start: last.start, end: to)
            } else {
                segments.append(Segment(state: state, start: from, end: to))
            }
        }
        let reason = isSleep ? nil : arrivedUntil.flatMap {
            MissingNightRule.reason(night: (start, end), arrivedUntil: $0, coveredSeconds: covered, offWrist: offWrist)
        }
        return StrapNight(start: start, end: end, isSleep: isSleep, segments: segments, reason: reason)
    }
}
