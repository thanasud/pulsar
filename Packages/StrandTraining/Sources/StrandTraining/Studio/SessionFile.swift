import Foundation

// MARK: - A planned session as a file (training overhaul S5.3, R9)
//
// One planned endurance session written in the formats other devices and apps open:
//
//   format | sport              | values                                   | opened by
//   zwo    | bike, run          | share of the threshold                   | Zwift
//   erg    | bike               | watts                                    | trainer software
//   mrc    | bike               | percent of the threshold                 | trainer software
//   fit    | every endurance    | watts, pace and pulse, or percent for    | Garmin, Wahoo
//          |                    | power and pulse (a pace has no percent)  |
//
// The threshold is the wearer's own: critical power on the bike, critical speed running, critical swim speed in the
// pool. A plan that already states shares needs none for a percent file. What a format cannot hold is not dropped in
// silence: it is refused (`Refusal`) or named (`Note`), as codes the screens word.
//
// Whether a given device accepts a file can only be checked by opening it there; the FIT file is read back with the
// repository's own reader in the tests.
//
// Analysis migration required: no.

public enum SessionFile {
    public enum Format: String, Codable, CaseIterable, Sendable {
        case zwo, fit, erg, mrc

        /// The values the format can be written in, the usual one first.
        public var values: [Values] {
            switch self {
            case .zwo, .mrc: return [.percent]
            case .erg: return [.absolute]
            case .fit: return [.absolute, .percent]
            }
        }

        public var families: Set<PlannedDay.Family> {
            switch self {
            case .zwo: return [.cycling, .running]
            case .erg, .mrc: return [.cycling]
            case .fit: return [.running, .cycling, .swimming, .walking, .hiking, .rowing]
            }
        }

        public var mimeType: String {
            switch self {
            case .zwo: return "application/xml"
            case .fit: return "application/octet-stream"
            case .erg, .mrc: return "text/plain"
            }
        }
    }

    public enum Values: String, Codable, CaseIterable, Sendable { case percent, absolute }

    /// Why no file is written.
    public enum Refusal: String, Error, Codable, CaseIterable, Sendable {
        /// Strength, mobility, a fixed session or rest.
        case notEndurance
        case empty
        case sportNotInFormat
        case valuesNotInFormat
        /// The wearer's threshold is needed for these values and unknown.
        case thresholdMissing
        /// A step's pulse or pace target cannot be read as a load, and the format needs one for every step.
        case targetUnreadable
        /// The format counts time and a step's distance cannot be turned into one.
        case distanceWithoutPace
        /// More steps than the format can number.
        case tooLong
    }

    /// What the file says differently from the plan.
    public enum Note: String, Codable, CaseIterable, Sendable {
        /// A step without a target got the value its kind stands for.
        case valueFromEffort
        /// A pulse or pace target became the threshold share of the same effort.
        case targetAsEffort
        /// A step without a readable target is ridden or run freely.
        case targetLeftOut
        /// An open step was given `openStepSeconds`.
        case openStepTimed
        /// A recovery "until the pulse is down" was given its longest time.
        case recoveryAtItsLongest
        /// It ends at the pulse alone; the longest time is not in the file.
        case recoveryWithoutLimit
        /// A distance became the time it takes at the middle of the pace range.
        case distanceAsTime
        /// Percent was asked for and this value stays absolute.
        case staysAbsolute
    }

    public struct Options: Equatable, Sendable {
        /// Nil writes the format's usual values.
        public var values: Values?
        /// The title in the wearer's language; nil uses the session's own.
        public var name: String?
        public var about: String?
        /// What each step is called, by `StudioStep.id`, in the wearer's language.
        public var stepText: [String: String]
        public var poolLengthM: Int
        /// Unix seconds, written into the FIT file.
        public var createdAt: Int
        public var populationMaxHeartRate: Double?

        public init(values: Values? = nil, name: String? = nil, about: String? = nil, stepText: [String: String] = [:],
                    poolLengthM: Int = 25, createdAt: Int, populationMaxHeartRate: Double? = nil) {
            self.values = values; self.name = name; self.about = about; self.stepText = stepText
            self.poolLengthM = poolLengthM; self.createdAt = createdAt
            self.populationMaxHeartRate = populationMaxHeartRate
        }
    }

    public struct Output: Equatable, Sendable {
        public var filename: String
        public var bytes: [UInt8]
        public var format: Format
        public var values: Values
        public var notes: Set<Note>
    }

    /// NOOP choice: the length an open step gets in a format that counts time.
    public static let openStepSeconds = 300
    /// NOOP choice: more steps than any session has.
    static let maxWrittenSteps = 1_000

    /// The formats that can hold this session at all, whatever the threshold.
    public static func formats(for session: StudioSession) -> [Format] {
        guard case .endurance(let e) = session.content, !e.steps.isEmpty else { return [] }
        return Format.allCases.filter { $0.families.contains(session.family) }
    }

    public static func write(_ session: StudioSession, as format: Format, profile: AthleteProfile?,
                             options: Options) -> Result<Output, Refusal> {
        do {
            guard case .endurance(let endurance) = session.content else { throw Refusal.notEndurance }
            guard format.families.contains(session.family) else { throw Refusal.sportNotInFormat }
            let values = options.values ?? format.values[0]
            guard format.values.contains(values) else { throw Refusal.valuesNotInFormat }
            var reader = Reader(session: session, profile: profile, options: options)
            let steps = endurance.steps.compactMap { reader.item($0) }
            guard !steps.isEmpty else { throw Refusal.empty }
            // FIT keeps a group as a group; the others write every round out.
            guard format == .fit || steps.reduce(0, { $0 + $1.count }) <= maxWrittenSteps else { throw Refusal.tooLong }
            let name = plain(options.name ?? session.title, limit: 80, fallback: "NOOP Forge")
            let bytes: [UInt8]
            switch format {
            case .zwo:
                bytes = Array(try zwo(steps, name: name, about: options.about ?? "", family: session.family,
                                      notes: &reader.notes).utf8)
            case .erg, .mrc:
                bytes = Array(try course(steps, name: name, about: options.about ?? "", percent: format == .mrc,
                                         threshold: reader.threshold, notes: &reader.notes).utf8)
            case .fit:
                bytes = try fit(steps, name: name, session: session, percent: values == .percent, options: options,
                                maxHeartRate: reader.maxHeartRate, notes: &reader.notes)
            }
            return .success(Output(filename: filename(name, format), bytes: bytes, format: format, values: values,
                                   notes: reader.notes))
        } catch let refusal as Refusal {
            return .failure(refusal)
        } catch {
            return .failure(.empty)
        }
    }

    // MARK: The session, read against the athlete

    /// A plain step or a repeated group.
    enum Item: Equatable {
        case step(Step)
        case group(repeats: Int, [Item])

        /// Steps with every round counted, held to a number no plan reaches so an absurd repeat cannot overflow.
        var count: Int {
            switch self {
            case .step: return 1
            case .group(let n, let items):
                return min(min(n, 100_000) * min(items.reduce(0) { $0 + $1.count }, 100_000), 1_000_000)
            }
        }

        var flattened: [Step] {
            switch self {
            case .step(let s): return [s]
            case .group(let n, let items): return (0..<n).flatMap { _ in items.flatMap(\.flattened) }
            }
        }
    }

    struct Step: Equatable {
        var role: StudioStep.Role
        var length: StudioStepLength
        var text: String?
        /// The step had no target of its own; its shares are those of the effort its kind stands for.
        var untargeted: Bool
        /// `share` is of the critical power, not of a speed.
        var onBike: Bool
        /// The target is a pulse or a zone, so a format with pulse targets keeps it as one.
        var pulseFirst: Bool
        /// Of the critical power on the bike, of the critical speed running and swimming.
        var share: ClosedRange<Double>?
        /// Whether `share` stands in for a target of another kind.
        var shareFromEffort: Bool
        var watts: ClosedRange<Int>?
        /// Seconds per kilometre, fastest first.
        var pace: ClosedRange<Int>?
        var pulse: ClosedRange<Int>?

        /// A typed value that only the wearer's threshold turns into a share.
        var needsThreshold: Bool { share == nil && (onBike ? watts != nil : pace != nil) }
    }

    struct Reader {
        let session: StudioSession
        let profile: AthleteProfile?
        let options: Options
        var notes: Set<Note> = []

        /// Watts on the bike, metres per second running and swimming.
        var threshold: Double? {
            let estimate: StudioEstimate?
            switch session.family {
            case .cycling: estimate = profile?.criticalPower
            case .running: estimate = profile?.criticalSpeed
            case .swimming: estimate = profile?.criticalSwimSpeed
            default: estimate = nil
            }
            return estimate.flatMap { $0.value > 0 && $0.value.isFinite ? $0.value : nil }
        }

        var maxHeartRate: Double? {
            (profile?.maxHeartRate?.value ?? options.populationMaxHeartRate).flatMap { $0 > 0 ? $0 : nil }
        }

        private var shares: [StudioEffort: ClosedRange<Double>] {
            switch session.family {
            case .cycling: return StudioTargetResolver.criticalPowerShare
            case .running: return StudioTargetResolver.criticalSpeedShare
            case .swimming: return StudioTargetResolver.cssShare
            default: return [:]
            }
        }

        func item(_ step: StudioStep) -> Item? {
            if step.isGroup {
                let inner = step.children.compactMap { item($0) }
                return inner.isEmpty ? nil : .group(repeats: step.repeats, inner)
            }
            switch step.length {
            case .seconds(let n) where n <= 0: return nil
            case .meters(let m) where !(m > 0 && m.isFinite): return nil
            case .untilHeartRateBelow(_, let cap) where cap <= 0: return nil
            default: return .step(read(step))
            }
        }

        private func read(_ step: StudioStep) -> Step {
            let target = step.target ?? .effort(GuidedScript.defaultEffort(step.role, session: session))
            let r = StudioTargetResolver.resolve(target, profile: profile, family: session.family,
                                                 populationMaxHeartRate: options.populationMaxHeartRate)
            var share: ClosedRange<Double>?
            var fromEffort = false
            var pulseFirst = false
            switch target {
            case .criticalPowerShare(let low, let high) where session.family == .cycling: share = Self.range(low, high)
            case .criticalSpeedShare(let low, let high) where session.family == .running: share = Self.range(low, high)
            case .cssShare(let low, let high) where session.family == .swimming: share = Self.range(low, high)
            case .effort(let e): share = shares[e]
            case .power(let low, let high) where session.family == .cycling:
                share = threshold.flatMap { Self.range(Double(low) / $0, Double(high) / $0) }
            case .pace(let fast, let slow) where session.family == .running || session.family == .swimming:
                share = threshold.flatMap {
                    fast > 0 && slow > 0 ? Self.range(1000 / (Double(slow) * $0), 1000 / (Double(fast) * $0)) : nil
                }
            case .zone, .heartRate:
                pulseFirst = true
                if r.effortKnown { share = shares[r.effort]; fromEffort = share != nil }
            default:
                if r.effortKnown { share = shares[r.effort]; fromEffort = share != nil }
            }
            var watts = r.powerBand
            if watts == nil, session.family == .cycling, let share, let cp = threshold {
                watts = Int((share.lowerBound * cp).rounded())...Int((share.upperBound * cp).rounded())
            }
            var pace = r.paceBand
            if pace == nil, session.family == .running || session.family == .swimming, let share, let speed = threshold {
                pace = Int((1000 / (speed * share.upperBound)).rounded())...Int((1000 / (speed * share.lowerBound)).rounded())
            }
            return Step(role: step.role, length: step.length, text: options.stepText[step.id].map {
                SessionFile.plain($0, limit: 40, fallback: "")
            }.flatMap { $0.isEmpty ? nil : $0 }, untargeted: step.target == nil, onBike: session.family == .cycling,
                        pulseFirst: pulseFirst, share: share,
                        shareFromEffort: fromEffort, watts: watts, pace: pace, pulse: r.heartRateBand)
        }

        /// A share band a file can hold: positive, ordered and at most ten times the threshold.
        private static func range(_ a: Double, _ b: Double) -> ClosedRange<Double>? {
            let low = min(a, b), high = max(a, b)
            guard low.isFinite, high.isFinite, low > 0, high <= 10 else { return nil }
            return low...high
        }
    }

    // MARK: Shared by the time-counting formats

    /// The seconds a step takes in a format that knows only time.
    static func seconds(_ step: Step, notes: inout Set<Note>) throws -> Int {
        switch step.length {
        case .seconds(let n): return n
        case .untilHeartRateBelow(_, let cap):
            notes.insert(.recoveryAtItsLongest)
            return cap
        case .open:
            notes.insert(.openStepTimed)
            return openStepSeconds
        case .meters(let m):
            guard let pace = step.pace else { throw Refusal.distanceWithoutPace }
            notes.insert(.distanceAsTime)
            let time = m / 1000 * Double(pace.lowerBound + pace.upperBound) / 2
            guard time < 86_400 else { throw Refusal.tooLong }
            return max(1, Int(time.rounded()))
        }
    }

    static func noteShare(_ step: Step, _ notes: inout Set<Note>) {
        if step.untargeted { notes.insert(.valueFromEffort) } else if step.shareFromEffort { notes.insert(.targetAsEffort) }
    }

    /// One line of text without control characters, at most `limit` characters.
    static func plain(_ text: String, limit: Int, fallback: String) -> String {
        let line = String(text.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : Character($0) })
            .split(separator: " ").joined(separator: " ")
        let cut = String(line.prefix(limit)).trimmingCharacters(in: .whitespaces)
        return cut.isEmpty ? fallback : cut
    }

    /// Letters and digits of the title, joined by "-", with the format's ending.
    static func filename(_ name: String, _ format: Format) -> String {
        let words = name.split { !($0.isLetter || $0.isNumber) }.map(String.init)
        let stem = String(words.joined(separator: "-").prefix(60))
        return (stem.isEmpty ? "session" : stem) + "." + format.rawValue
    }

    /// `value` with at most `digits` decimals, a point as the separator and no trailing zeros.
    static func number(_ value: Double, digits: Int) -> String {
        var s = String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s
    }
}
