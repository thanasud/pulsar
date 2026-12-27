import Foundation

// MARK: - A learned threshold as an offer (stage 3, S3.2)
//
// The rule in one place: a learned value is offered, the wearer says yes or no, and only a yes reaches the plan
// (`applied(to:)`). Every answer is kept with its date, so a "no" is not asked again for the same number and a value
// can be taken back. Nothing here is written by the learning itself.
//
// Analysis migration required: no.

public enum ThresholdKind: String, Codable, CaseIterable, Sendable {
    /// Watts.
    case cyclingPower
    /// Metres per second.
    case swimSpeed
}

/// What the wearer said about an offer.
public struct ThresholdDecision: Codable, Equatable, Hashable, Sendable {
    public enum Answer: String, Codable, CaseIterable, Sendable {
        case accepted, declined
        /// An accepted value taken back. The plan falls back to what the wearer typed in, or to effort.
        case cleared
    }
    public var kind: ThresholdKind
    public var answer: Answer
    public var value: Double
    public var low: Double
    public var high: Double
    public var method: ThresholdMethod
    /// Unix second of the answer.
    public var decidedAt: Int

    public init(kind: ThresholdKind, answer: Answer, value: Double, low: Double, high: Double, method: ThresholdMethod,
                decidedAt: Int) {
        self.kind = kind; self.answer = answer; self.value = value; self.low = low; self.high = high
        self.method = method; self.decidedAt = decidedAt
    }
}

public struct ThresholdOffer: Codable, Equatable, Sendable {
    public var kind: ThresholdKind
    public var learned: LearnedThreshold
    /// The value in force today, nil when there is none.
    public var current: Double?

    /// The answer to store.
    public func decision(_ answer: ThresholdDecision.Answer, at now: Int) -> ThresholdDecision {
        ThresholdDecision(kind: kind, answer: answer, value: learned.value, low: learned.low, high: learned.high,
                          method: learned.method, decidedAt: now)
    }
}

public enum ThresholdOffers {
    /// A new value is worth a question only when it differs by more than the method's own error: 5 % for a power meter
    /// (Karsten et al. 2015), 10 % for climbs (Millet et al. 2014), 3.2 % in the pool (Dekerle et al. 2002).
    static func noise(_ method: ThresholdMethod) -> Double {
        switch method {
        case .powerMeter: return ThresholdLearning.powerBand
        case .climbs: return ThresholdLearning.climbBand
        case .poolLengths: return ThresholdLearning.swimBand
        }
    }

    /// How long an answer stands before a lower value, or the declined one, may be offered: the learning window. Quiet
    /// weeks hold no hard efforts, and that is not a lost threshold. Assumption.
    static let restSeconds = ThresholdLearning.windowDays * 86_400

    /// The value in force: the last accepted one, unless it was cleared since.
    public static func current(_ kind: ThresholdKind, in decisions: [ThresholdDecision]) -> ThresholdDecision? {
        let last = decisions.filter { $0.kind == kind && $0.answer != .declined }.max { $0.decidedAt < $1.decidedAt }
        return last?.answer == .accepted ? last : nil
    }

    /// The offer to show, or nil when there is nothing new to say. `stated` is a value the wearer typed in for the plan.
    public static func offer(_ kind: ThresholdKind, learned: LearnedThreshold, decisions: [ThresholdDecision],
                             stated: Double? = nil, now: Int) -> ThresholdOffer? {
        guard learned.value.isFinite, learned.value > 0 else { return nil }
        let noise = noise(learned.method)
        let accepted = current(kind, in: decisions)
        // A measured value is never questioned by an estimate.
        if accepted?.method == .powerMeter, learned.method == .climbs { return nil }
        let declined = decisions.filter { $0.kind == kind && $0.answer == .declined }
        if declined.contains(where: { now - $0.decidedAt < restSeconds && abs(learned.value / $0.value - 1) < noise }) {
            return nil
        }
        if let value = accepted?.value ?? stated, value > 0 {
            let change = learned.value / value - 1
            guard abs(change) >= noise else { return nil }
            if change < 0 {
                // "At least" can never lower anything, and a lower one needs the old answer to have aged.
                guard !learned.atLeast, let accepted, now - accepted.decidedAt >= restSeconds else { return nil }
            }
        }
        return ThresholdOffer(kind: kind, learned: learned, current: accepted?.value ?? stated)
    }

    /// The profile the plan is made from, with the accepted values in it. The stored profile itself is never changed.
    public static func applied(_ decisions: [ThresholdDecision], to profile: AthleteProfile) -> AthleteProfile {
        var p = profile
        func estimate(_ kind: ThresholdKind) -> StudioEstimate? {
            current(kind, in: decisions).map {
                StudioEstimate(value: $0.value, low: $0.low, high: $0.high, basis: .personal, observations: 1)
            }
        }
        if let power = estimate(.cyclingPower) { p.criticalPower = power }
        if let swim = estimate(.swimSpeed) { p.criticalSwimSpeed = swim }
        return p
    }
}

extension StudioSetup {
    /// What the wearer typed in for the plan, so that the same number is not offered back.
    public var statedThresholds: [ThresholdKind: Double] {
        let p = effectiveProfile(AthleteProfile(computedFor: ""))
        var out: [ThresholdKind: Double] = [:]
        out[.cyclingPower] = p.criticalPower?.value
        out[.swimSpeed] = p.criticalSwimSpeed?.value
        return out
    }
}
