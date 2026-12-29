import Foundation

// MARK: - One morning advice for every surface
//
// Before phase 2 the morning had three rules for one statement: the Effort target came from Charge alone
// (three fixed bands in app code on each platform), the coach's prompt mapped the readiness level to a
// prescription of its own, and the coach's suggestion chips had their own Charge cut-offs. They could
// disagree: Charge 80 said "plenty of room" while the cardio lane sat well above usual.
//
// `MorningAdvice.resolve` is now the one decision (Training Load plan, §8, Q22 to Q24). Today, the Effort
// target, the Training tab, the coach and the morning notification only show what it says. It needs no
// language model, so it works without a coach key (Q29).

/// The four ways a day can lean (Q4, Q32).
public enum AdviceStance: String, Sendable, Codable, Equatable, CaseIterable {
    /// "Gas geben" / Push.
    case push
    /// "Normal" / Steady.
    case steady
    /// "Locker" / Easy.
    case easy
    /// "Schonen" / Rest.
    case rest
}

/// The rule that decided the advice, so every surface can give the same reason.
public enum AdviceReason: String, Sendable, Codable, Equatable {
    /// A warning sign is open (`TrainingSafety`, Q67): rest, and a doctor should look.
    case safety
    case illness
    case strainedRecovery
    case lowCharge
    /// The wearer said today that they feel tired.
    case feltTired
    case strengthWellAbove
    case cardioWellAbove
    /// Both lanes well above usual: easy for both.
    case bothWellAbove
    case planned
    case plannedShorter
    case behindGoal
    case steady
    /// No night was measured: the advice reads the week alone and never pushes.
    case noNight
}

/// Whether the advice can be given yet.
public enum AdviceState: String, Sendable, Codable, Equatable {
    /// Last night is not scored yet ("wartet auf die Nacht").
    case waitingForNight
    case ready
    /// A session is already done today: the advice stays, the room left is what changes (Q15).
    case done
}

/// The night behind today's Charge.
public enum AdviceNight: String, Sendable, Codable, Equatable {
    case scored
    /// Not synced or not scored yet.
    case pending
    /// Nothing was measured (the strap was off).
    case missing
}

public struct MorningAdviceInput: Equatable, Sendable {
    public var charge: Double?
    public var night: AdviceNight
    /// The illness signal is raised, the wearer set themselves sick or injured, or a goal is paused for
    /// illness or pain (Q22 rule 1).
    public var unwell: Bool
    public var recovery: RecoveryState
    public var strengthBand: RelativeLoadBand?
    public var cardioBand: RelativeLoadBand?
    /// A session the plan has for today, hard or not.
    public var plannedToday: Bool
    /// This week is behind the goal's minutes (`EnoughWeek.minutesToGo > 0` past the middle of the week).
    public var behindGoal: Bool
    /// Complete food days well under plan during a heavy week (Q38): never push.
    public var ateTooLittle: Bool
    public var trainedToday: Bool
    /// A warning sign is open (`TrainingSafety.Constraints.stop`): rest before every other rule.
    public var safetyStop: Bool
    /// The safety layer holds pushing back (pregnancy, postpartum, RED-S): never "push".
    public var noPush: Bool
    /// The wearer answered today that they feel tired.
    public var feltTired: Bool

    public init(charge: Double?, night: AdviceNight, unwell: Bool = false, recovery: RecoveryState = .unknown,
                strengthBand: RelativeLoadBand? = nil, cardioBand: RelativeLoadBand? = nil,
                plannedToday: Bool = false, behindGoal: Bool = false, ateTooLittle: Bool = false,
                trainedToday: Bool = false, safetyStop: Bool = false, noPush: Bool = false, feltTired: Bool = false) {
        self.charge = charge; self.night = night; self.unwell = unwell; self.recovery = recovery
        self.strengthBand = strengthBand; self.cardioBand = cardioBand; self.plannedToday = plannedToday
        self.behindGoal = behindGoal; self.ateTooLittle = ateTooLittle; self.trainedToday = trainedToday
        self.safetyStop = safetyStop; self.noPush = noPush; self.feltTired = feltTired
    }
}

public struct MorningAdviceReading: Equatable, Sendable, Codable {
    public let stance: AdviceStance
    public let reason: AdviceReason
    public let state: AdviceState
    /// A lane held back on its own while the other stays free (rule 4). Nil when the stance holds for both.
    public let limitedLane: TrainingLaneKind?
    /// Today's Effort target on WHOOP's 0 to 21 day scale: Charge's band, capped by the advice (Q14). Every
    /// readout of today's target reads this one band: the ring, the target notification, the coupled view.
    public let effortBand21: ClosedRange<Int>?
    /// A short food hint went with the advice (Q38).
    public let ateTooLittle: Bool

    /// The same target on the stored 0 to 100 axis.
    public var effortTarget: ClosedRange<Double>? { effortBand21.map(EffortTargetBand.stored) }

    public init(stance: AdviceStance, reason: AdviceReason, state: AdviceState, limitedLane: TrainingLaneKind?,
                effortBand21: ClosedRange<Int>?, ateTooLittle: Bool) {
        self.stance = stance; self.reason = reason; self.state = state; self.limitedLane = limitedLane
        self.effortBand21 = effortBand21; self.ateTooLittle = ateTooLittle
    }

    /// The same advice in another state.
    public func with(state: AdviceState) -> MorningAdviceReading {
        MorningAdviceReading(stance: stance, reason: reason, state: state, limitedLane: limitedLane,
                             effortBand21: effortBand21, ateTooLittle: ateTooLittle)
    }
}

/// Charge's Effort band, on WHOOP's 0 to 21 day scale: the rule that sat in `CoupledView.optimalStrainRange`
/// and its Kotlin copy, now in the core.
public enum EffortTargetBand {
    public static func forCharge(_ charge: Double?) -> ClosedRange<Int>? {
        guard let r = charge else { return nil }
        switch r {
        case 67...: return 14...18
        case 34..<67: return 10...14
        default: return 4...10
        }
    }

    /// A 0 to 21 band on the stored 0 to 100 axis.
    public static func stored(_ band: ClosedRange<Int>) -> ClosedRange<Double> {
        (Double(band.lowerBound) * 100 / 21)...(Double(band.upperBound) * 100 / 21)
    }
}

public enum MorningAdvice {
    /// Charge below this is a red morning (rule 3).
    public static let lowCharge = 34.0
    /// Charge from this on may push (rule 6).
    public static let highCharge = 67.0

    /// The day's advice. The first rule that applies decides (Q22):
    /// 0. a warning sign is open (`TrainingSafety`): rest; 1. unwell: rest; 2. recovery strained while a lane is well above usual: rest; 3. Charge under 34: easy; then, the wearer feels tired: easy, with the target one band lower;
    /// 4. one lane well above usual: easy for that lane, the other stays free; 5. a planned session: steady,
    /// shorter or lighter at a middle Charge; 6. behind the goal with Charge from 67, recovery not strained:
    /// push; 7. otherwise steady. Without a measured night the advice never pushes and never calls the wearer recovered.
    public static func resolve(_ input: MorningAdviceInput) -> MorningAdviceReading {
        let state: AdviceState = input.trainedToday ? .done : (input.night == .pending ? .waitingForNight : .ready)
        let anyWellAbove = input.strengthBand == .muchHigher || input.cardioBand == .muchHigher
        let chargeKnown = input.night == .scored ? input.charge : nil

        let stance: AdviceStance
        let reason: AdviceReason
        var limited: TrainingLaneKind? = nil
        if input.safetyStop {
            (stance, reason) = (.rest, .safety)
        } else if input.unwell {
            (stance, reason) = (.rest, .illness)
        } else if input.recovery == .strained && anyWellAbove {
            (stance, reason) = (.rest, .strainedRecovery)
        } else if let c = chargeKnown, c < lowCharge {
            (stance, reason) = (.easy, .lowCharge)
        } else if input.feltTired {
            (stance, reason) = (.easy, .feltTired)
        } else if input.cardioBand == .muchHigher && input.strengthBand != .muchHigher {
            (stance, reason) = (.easy, .cardioWellAbove); limited = .cardio
        } else if input.strengthBand == .muchHigher && input.cardioBand != .muchHigher {
            (stance, reason) = (.easy, .strengthWellAbove); limited = .strength
        } else if anyWellAbove {
            (stance, reason) = (.easy, .bothWellAbove)
        } else if input.plannedToday {
            // `.planned` says "you are recovered enough", which only a measured night can say. Without one the plan
            // stands and the reason names the missing night. While the night is still awaited the state speaks.
            if let c = chargeKnown { (stance, reason) = (.steady, c < highCharge ? .plannedShorter : .planned) }
            else { (stance, reason) = (.steady, state == .waitingForNight ? .planned : .noNight) }
        } else if input.behindGoal, let c = chargeKnown, c >= highCharge, input.recovery != .strained,
                  !input.ateTooLittle, !input.noPush {
            (stance, reason) = (.push, .behindGoal)
        } else if input.night == .missing {
            (stance, reason) = (.steady, .noNight)
        } else {
            (stance, reason) = (.steady, .steady)
        }
        // Feeling tired takes the target one band down from Charge's own, so the day asks for less at a middle Charge too.
        let bandCharge = reason == .feltTired ? chargeKnown.map { $0 < highCharge ? 0 : lowCharge } : chargeKnown
        return MorningAdviceReading(stance: stance, reason: reason, state: state, limitedLane: limited,
                                    effortBand21: effortBand(stance: stance, charge: bandCharge),
                                    ateTooLittle: input.ateTooLittle)
    }

    /// The day's advice as it stands once given (Q15): the first ready advice holds for the rest of the day, and
    /// later only its state moves to done. Two things may still replace it, because both are new facts about the
    /// body rather than a day that went on: a raised illness signal (rule 1), and last night arriving after an
    /// advice that had to do without it. A night that grew significantly before noon replaces a ready advice too.
    public static func held(_ computed: MorningAdviceReading, given: MorningAdviceReading?,
                            nightGrew: Bool = false) -> MorningAdviceReading {
        guard let given, computed.state != .waitingForNight else { return computed }
        if nightGrew && computed.state == .ready { return computed }
        if computed.reason == .illness && given.reason != .illness { return computed }
        if computed.reason == .safety && given.reason != .safety { return computed }
        // A stop that has been lifted (checked, or gone) takes its advice with it: the held "have it checked" would
        // otherwise point at a note that is no longer there (two readouts of one fact, simulator pass 2026-11-30).
        if given.reason == .safety && computed.reason != .safety { return computed }
        if given.reason == .noNight && computed.reason != .noNight { return computed }
        // What the wearer says they feel is a new fact too, and taking it back returns to the computed advice. A
        // given rest day stays one.
        if computed.reason == .feltTired && given.reason != .feltTired && given.stance != .rest { return computed }
        if given.reason == .feltTired && computed.reason != .feltTired { return computed }
        return given.with(state: computed.state)
    }

    /// Whether `after` asks for less than `before`, as far as the screen can say it: not while the night is awaited.
    public static func isEasier(_ after: MorningAdviceReading, than before: MorningAdviceReading) -> Bool {
        func rank(_ stance: AdviceStance) -> Int {
            switch stance {
            case .rest: return 0
            case .easy: return 1
            case .steady: return 2
            case .push: return 3
            }
        }
        guard after.state != .waitingForNight else { return false }
        if rank(after.stance) != rank(before.stance) { return rank(after.stance) < rank(before.stance) }
        if let now = after.effortBand21, let was = before.effortBand21, now != was { return now.upperBound < was.upperBound }
        // Easy for one lane only became easy for both.
        return before.limitedLane != nil && after.limitedLane == nil
    }

    /// Whether a session planned for the advice's day goes against it (Q28): anything above easy on a rest day, a
    /// hard session or an Effort above the target on an easy day. The app marks it and the wearer decides;
    /// nothing is blocked.
    public static func conflicts(_ advice: MorningAdviceReading, hard: Bool, moderate: Bool, targetEffort: Double?) -> Bool {
        switch advice.stance {
        case .rest:
            return hard || moderate || (targetEffort.map { $0 > (advice.effortTarget?.upperBound ?? 48) } ?? false)
        case .easy:
            if hard { return true }
            guard let effort = targetEffort, let upper = advice.effortTarget?.upperBound else { return false }
            return effort > upper
        case .steady, .push:
            return false
        }
    }

    /// Charge's band capped by the advice: rest keeps to the red band, easy to the middle one at most.
    public static func effortBand(stance: AdviceStance, charge: Double?) -> ClosedRange<Int>? {
        let band = EffortTargetBand.forCharge(charge)
        switch stance {
        case .rest:
            return 4...10
        case .easy:
            guard let band else { return 10...14 }
            return band.upperBound > 14 ? 10...14 : band
        case .steady, .push:
            return band
        }
    }

    /// The capped target on the stored 0 to 100 axis.
    public static func effortTarget(stance: AdviceStance, charge: Double?) -> ClosedRange<Double>? {
        effortBand(stance: stance, charge: charge).map(EffortTargetBand.stored)
    }
}

// MARK: - Offers in everyday units

/// One thing the wearer could do today (Q26). The plan's own session always comes first.
public enum TrainingOffer: Equatable, Sendable {
    case planned(title: String)
    /// Minutes of the wearer's own typical session of `sport`.
    case cardio(sport: String, minutes: Int)
    /// Hard sets for a muscle group that still has room.
    case strength(group: String, sets: Int)
    /// No room or a rest day: walk easily or stretch, with no number.
    case easyMovement
    /// No typical session yet: 30 minutes of brisk walking.
    case startWalk(minutes: Int)
}

public enum TrainingOffers {
    public static let roundingMinutes = 5
    public static let minimumMinutes = 10
    public static let startWalkMinutes = 30
    public static let maximumOffers = 3

    /// The wearer's typical cardio, as the room is converted: the sport's median load per minute.
    public struct Typical: Equatable, Sendable {
        public let sport: String
        public let loadPerMinute: Double
        public init(sport: String, loadPerMinute: Double) { self.sport = sport; self.loadPerMinute = loadPerMinute }
    }

    /// Minutes of `typical` that fit into `room` load units, rounded down to five, nil under ten.
    public static func minutes(room: Double, typical: Typical) -> Int? {
        guard room.isFinite, room > 0, typical.loadPerMinute > 0 else { return nil }
        let raw = Int(room / typical.loadPerMinute)
        let rounded = raw / roundingMinutes * roundingMinutes
        return rounded >= minimumMinutes ? rounded : nil
    }

    /// The day's offers: the planned session first, then cardio and strength sized to the room left, at
    /// most three. A rest day offers easy movement only; a lane held back offers nothing of its own.
    public static func build(advice: MorningAdviceReading, plannedTitle: String?, cardioRoom: Double?,
                             typical: Typical?, strengthGroups: [(group: String, sets: Int)]) -> [TrainingOffer] {
        // An open warning sign (`TrainingSafety`) offers nothing to do, not even easy movement (Q67).
        if advice.reason == .safety { return [] }
        var out: [TrainingOffer] = []
        if let plannedTitle { out.append(.planned(title: plannedTitle)) }
        if advice.stance == .rest {
            out.append(.easyMovement)
            return Array(out.prefix(maximumOffers))
        }
        let cardioFree = advice.limitedLane != .cardio && !(advice.stance == .easy && advice.limitedLane == nil)
        if cardioFree {
            if let typical {
                if let room = cardioRoom, let m = minutes(room: room, typical: typical) {
                    out.append(.cardio(sport: typical.sport, minutes: m))
                }
            } else {
                out.append(.startWalk(minutes: startWalkMinutes))
            }
        }
        if advice.limitedLane != .strength && !(advice.stance == .easy && advice.limitedLane == nil),
           let best = strengthGroups.filter({ $0.sets > 0 }).max(by: { $0.sets < $1.sets }) {
            out.append(.strength(group: best.group, sets: best.sets))
        }
        if !out.contains(where: { if case .planned = $0 { return false }; return true }) {
            out.append(.easyMovement)
        }
        return Array(out.prefix(maximumOffers))
    }
}
