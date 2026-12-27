import Foundation

/// A FIT workout file (a planned session, not a recorded activity) read back: its `workout` message and its steps.
/// Reads through the same record walk as the activity import (`FitParser`), so a file Forge writes is checked by code
/// that did not write it. Numbers stay as the file holds them (milliseconds, centimetres, watts + 1000, beats + 100).
///
/// Analysis migration required: no.
public struct FitWorkoutFile: Equatable, Sendable {
    public struct Step: Equatable, Sendable {
        public var durationType: Int?
        public var durationValue: Int?
        public var targetType: Int?
        public var targetValue: Int?
        public var low: Int?
        public var high: Int?
        public var intensity: Int?
        public var name: String?
    }

    public var name: String?
    public var sport: Int?
    public var subSport: Int?
    public var poolLengthCm: Int?
    public var steps: [Step]
    /// Whether both checksums and the declared step count hold.
    public var intact: Bool

    /// Nil when the data is no FIT file or one of another type than a workout.
    public static func read(_ data: Data) -> FitWorkoutFile? {
        guard let messages = FitParser.rawMessages(data: data, globals: [0, 26, 27]),
              messages.first(where: { $0.global == 0 })?.number(0) == 5,
              let workout = messages.first(where: { $0.global == 26 }) else { return nil }
        let steps = messages.filter { $0.global == 27 }
            .sorted { ($0.number(254) ?? 0) < ($1.number(254) ?? 0) }
            .map { Step(durationType: $0.number(1), durationValue: $0.number(2), targetType: $0.number(3),
                        targetValue: $0.number(4), low: $0.number(5), high: $0.number(6), intensity: $0.number(7),
                        name: $0.text(0)) }
        let bytes = [UInt8](data)
        let header = Int(bytes[0])
        // A CRC-16 over data followed by its own little-endian CRC is zero.
        let whole = bytes.count == header + Int(FitParser.readU32LE(bytes, 4)) + 2 && RouteExporter.fitCrc(bytes) == 0
        let head = header < 14 || RouteExporter.fitCrc(Array(bytes[0..<14])) == 0
        return FitWorkoutFile(name: workout.text(8), sport: workout.number(4), subSport: workout.number(11),
                              poolLengthCm: workout.number(14), steps: steps,
                              intact: whole && head && workout.number(6) == steps.count)
    }
}
