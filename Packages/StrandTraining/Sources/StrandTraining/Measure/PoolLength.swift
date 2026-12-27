import Foundation

// MARK: - Pool lengths (stage 3, S3.1)
//
// One swum length of the pool: how long it took, how many strokes, which style. A watch counts these; NOOP keeps them
// as they came and works out the rest. SWOLF is the usual sum of seconds and strokes for one length. It is computed,
// never stored, so it cannot disagree with the two numbers beside it, and it only compares lengths of the same pool:
// a 50 m length has about twice the SWOLF of a 25 m one.
//
// Analysis migration required: no.

public enum SwimStyle: String, Codable, CaseIterable, Sendable {
    case freestyle, backstroke, breaststroke, butterfly, drill, mixed, kickboard

    /// FIT `swim_stroke`: 0 freestyle, 1 backstroke, 2 breaststroke, 3 butterfly, 4 drill, 5 mixed, 6 individual
    /// medley (public FIT profile).
    public init?(fit value: Int) {
        switch value {
        case 0: self = .freestyle
        case 1: self = .backstroke
        case 2: self = .breaststroke
        case 3: self = .butterfly
        case 4: self = .drill
        case 5, 6: self = .mixed
        default: return nil
        }
    }

    /// `HKSwimmingStrokeStyle`: 1 mixed, 2 freestyle, 3 backstroke, 4 breaststroke, 5 butterfly, 6 kickboard
    /// (HKMetadataEnums.h). 0 is unknown.
    public init?(healthKit value: Int) {
        switch value {
        case 1: self = .mixed
        case 2: self = .freestyle
        case 3: self = .backstroke
        case 4: self = .breaststroke
        case 5: self = .butterfly
        case 6: self = .kickboard
        default: return nil
        }
    }
}

public struct PoolLength: Codable, Equatable, Hashable, Sendable {
    /// Unix second the length began.
    public var startTs: Double
    public var seconds: Double
    /// Length of the pool, metres.
    public var meters: Double
    public var strokes: Int?
    public var style: SwimStyle?

    public init(startTs: Double, seconds: Double, meters: Double, strokes: Int? = nil, style: SwimStyle? = nil) {
        self.startTs = startTs; self.seconds = seconds; self.meters = meters; self.strokes = strokes; self.style = style
    }

    public var endTs: Double { startTs + seconds }

    /// A length that can have been swum: a pool of 10 to 100 m at 0.2 to 3 m/s, strokes below 200 (NOOP's limits; the
    /// 50 m freestyle world record is about 2.4 m/s).
    public var isValid: Bool {
        startTs.isFinite && startTs > 0 && seconds.isFinite && seconds > 0 && (10...100).contains(meters)
            && (0.2...3).contains(meters / seconds) && (strokes.map { (0..<200).contains($0) } ?? true)
    }

    /// Seconds plus strokes. nil without a stroke count.
    public var swolf: Double? {
        guard let strokes, strokes > 0 else { return nil }
        return seconds + Double(strokes)
    }

    /// Metres per stroke. nil without a stroke count.
    public var metersPerStroke: Double? {
        guard let strokes, strokes > 0 else { return nil }
        return meters / Double(strokes)
    }
}

/// The lengths of one swim, summed up.
public struct PoolSwim: Codable, Equatable, Sendable {
    public struct StyleTotal: Codable, Equatable, Sendable {
        public let style: SwimStyle?
        public let lengths: Int
        public let meters: Double
        public let secondsPer100: Double
        /// Mean over the lengths with a stroke count; nil when the swim mixed pools or none was counted.
        public let swolf: Double?
        public let strokesPerLength: Double?
    }

    public let lengths: Int
    public let meters: Double
    /// Time spent swimming, without the rests at the wall.
    public let swimSeconds: Double
    public let restSeconds: Double
    public let secondsPer100: Double
    public let strokes: Int?
    public let swolf: Double?
    /// The pool, when every length was the same.
    public let poolMeters: Double?
    /// By style, most metres first.
    public let styles: [StyleTotal]

    /// nil without a valid length.
    public init?(_ raw: [PoolLength]) {
        let all = raw.filter(\.isValid).sorted { $0.startTs < $1.startTs }
        guard let first = all.first, let end = all.map(\.endTs).max() else { return nil }
        let pools = Set(all.map(\.meters))
        let onePool = pools.count == 1
        lengths = all.count
        meters = all.reduce(0) { $0 + $1.meters }
        swimSeconds = all.reduce(0) { $0 + $1.seconds }
        restSeconds = max(0, end - first.startTs - swimSeconds)
        secondsPer100 = swimSeconds / meters * 100
        let counted = all.compactMap(\.strokes)
        strokes = counted.isEmpty ? nil : counted.reduce(0, +)
        poolMeters = onePool ? pools.first : nil
        swolf = onePool ? Self.mean(all.compactMap(\.swolf)) : nil
        styles = Dictionary(grouping: all, by: \.style).map { style, part in
            let m = part.reduce(0) { $0 + $1.meters }
            return StyleTotal(style: style, lengths: part.count, meters: m,
                              secondsPer100: part.reduce(0) { $0 + $1.seconds } / m * 100,
                              swolf: onePool ? Self.mean(part.compactMap(\.swolf)) : nil,
                              strokesPerLength: onePool ? Self.mean(part.compactMap { $0.strokes.map(Double.init) }) : nil)
        }.sorted { ($0.meters, $1.style?.rawValue ?? "") > ($1.meters, $0.style?.rawValue ?? "") }
    }

    static func mean(_ xs: [Double]) -> Double? { xs.isEmpty ? nil : xs.reduce(0, +) / Double(xs.count) }
}
