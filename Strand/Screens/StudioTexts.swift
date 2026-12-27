import Foundation
import StrandCore
import StrandAnalytics
import StrandTraining
#if os(iOS)
import SwiftUI
import StrandDesign
#endif

// The Training Studio's words, shared by the iPhone and Android: every name, line and sentence a Studio page shows
// for a goal, a session, a step, a finding or an offer. Moved out of the iPhone's Studio views (2026-12-11) so the
// Android screens read the same text through the core instead of a second copy. Colours stay with the iPhone views.
//
// Analysis migration required: no.

/// A Studio colour as a token: a sport's colour from the one sport-colour source, or one of the Forge roles. The iPhone
/// resolves it to a `Color` (`StudioTint.color`), Android to its palette (`studioTint` in ForgeStudioKit.kt); the
/// token is what crosses to Android.
enum StudioTint: Equatable, Hashable {
    case sport(String)
    case charge, rest, trainingAccent, food

    /// The token Android reads: "sport:<key>" or the role's name.
    var token: String {
        switch self {
        case .sport(let key): return "sport:" + key
        case .charge: return "charge"
        case .rest: return "rest"
        case .trainingAccent: return "trainingAccent"
        case .food: return "food"
        }
    }
}

#if os(iOS)
extension StudioTint {
    var color: Color {
        switch self {
        case .sport(let key): return AppleInspiredColors.role(forSport: key).color
        case .charge: return ForgeColor.charge
        case .rest: return ForgeColor.rest
        case .trainingAccent: return ForgeColor.trainingAccent
        case .food: return ForgeColor.food
        }
    }
}
#endif

/// Words and numbers of the athlete profile, shared with the coach's explanations.
enum StudioProfileText {
    static func basis(_ e: StudioEstimate) -> String {
        switch e.basis {
        case .measured: return String(localized: "Measured")
        case .personal where e.observations == 0: return String(localized: "Your own value")
        case .personal: return String(localized: "Yours, from \(e.observations) sessions")
        case .population: return String(localized: "Typical value, not yet yours")
        }
    }

    static func kg(_ e: StudioEstimate) -> String {
        let f: (Double) -> String = { StudioUnitText.bodyWeight($0) }
        return e.high - e.low < 1 ? f(e.value) : "\(f(e.low)) – \(f(e.high))"
    }

    static func percent(_ e: StudioEstimate) -> String {
        e.value.formatted(.percent.precision(.fractionLength(0...1)))
    }

    static func bpm(_ e: StudioEstimate) -> String { String(localized: "\(Int(e.value.rounded())) bpm") }

    static func hours(_ e: StudioEstimate) -> String {
        let low = Int(e.low.rounded()), high = Int(e.high.rounded())
        return low == high ? String(localized: "\(low) h") : String(localized: "\(low) to \(high) h")
    }

    /// A pace at a share of critical speed (m/s), as min:ss per km.
    static func pace(_ cs: StudioEstimate, share: Double) -> String {
        guard cs.value > 0 else { return "–" }
        let seconds = Int((1000 / (cs.value * share)).rounded())
        return StudioStepText.pace(seconds) + " /km"
    }

    /// Watts, whole numbers.
    static func watts(_ e: StudioEstimate) -> String { String(localized: "\(Int(e.value.rounded())) W") }

    /// A critical swim speed (m/s) as min:ss per 100 m.
    static func swimPace(_ css: StudioEstimate) -> String {
        guard css.value > 0 else { return "–" }
        return StudioStepText.pace(Int((100 / css.value).rounded())) + " /100 m"
    }

    static func story(_ sentence: StudioProfileStory.Sentence) -> String {
        switch sentence {
        case let .recovers(fast, fastHours, slow, slowHours):
            return String(localized: "You recover faster after \(storyKind(fast)) than after \(storyKind(slow)) (\(fastHours) h against \(slowHours) h).")
        case let .bestDays(days):
            let names = days.map { StudioWeekdayText.name($0) }.formatted(.list(type: .and))
            return String(localized: "Your best days are \(names).")
        case let .keepsLength(percent):
            return String(localized: "You usually do \(percent) % of a planned session.")
        }
    }

    static func storySymbol(_ sentence: StudioProfileStory.Sentence) -> String {
        switch sentence {
        case .recovers: return "leaf.fill"
        case .bestDays: return "calendar"
        case .keepsLength: return "timer"
        }
    }

    static func storyTint(_ sentence: StudioProfileStory.Sentence) -> StudioTint {
        switch sentence {
        case .recovers: return .charge
        case .bestDays: return .rest
        case .keepsLength: return .trainingAccent
        }
    }

    /// A kind of session inside the recovery sentence ("after …").
    private static func storyKind(_ kind: StudioRecoveryKind) -> String {
        switch kind {
        case .heavyLowerBody: return String(localized: "studio.story.kind.heavyLowerBody", defaultValue: "heavy leg days")
        case .heavyUpperBody: return String(localized: "studio.story.kind.heavyUpperBody", defaultValue: "heavy upper-body days")
        case .intervals: return String(localized: "studio.story.kind.intervals", defaultValue: "intervals")
        case .longEndurance: return String(localized: "studio.story.kind.longEndurance", defaultValue: "long sessions")
        case .easyEndurance: return String(localized: "studio.story.kind.easyEndurance", defaultValue: "easy sessions")
        }
    }

    static func recoveryKind(_ kind: StudioRecoveryKind) -> String {
        switch kind {
        case .heavyLowerBody: return String(localized: "After heavy leg days")
        case .heavyUpperBody: return String(localized: "After heavy upper-body days")
        case .intervals: return String(localized: "After intervals")
        case .longEndurance: return String(localized: "After long sessions")
        case .easyEndurance: return String(localized: "After easy sessions")
        }
    }
}

enum StudioRegionText {
    /// The one region name every plan screen uses (`PlanReviewCard.regionName` reads it).
    static func name(_ region: TrainingBodyRegion) -> String {
        switch region {
        case .chest: String(localized: "Chest")
        case .back: TrainingDisplayNames.region(.back)
        case .shoulders: String(localized: "Shoulders")
        case .arms: String(localized: "Arms")
        case .core: String(localized: "Core")
        case .legs: String(localized: "Legs")
        case .other: String(localized: "Other")
        }
    }
}

/// An AgeLess measure's name, the one `HealthspanSection.componentName` shows, here for both platforms.
enum HealthspanComponentText {
    static func name(_ c: HealthspanEngine.Component) -> String {
        switch c {
        case .sleepDuration: return String(localized: "Hours of sleep")
        case .sleepConsistency: return String(localized: "Sleep consistency")
        case .dailySteps: return String(localized: "Daily steps")
        // Named for what the studies measured, not "zones": the app's own zones are % of maximum heart rate,
        // these follow the heart-rate reserve.
        case .zone13: return String(localized: "Moderate activity")
        case .zone45: return String(localized: "Vigorous activity")
        case .strength: return String(localized: "Strength activity")
        case .vo2max: return String(localized: "VO₂max")
        // Not the app's resting HR (the night's lowest five minutes): the whole-sleep mean the method uses.
        case .restingHR: return String(localized: "Average sleeping heart rate")
        case .leanMass: return String(localized: "Lean body mass")
        }
    }
}

/// What the wearer answered on the screen after a session; every answer is optional.
struct StudioCompletionAnswers: Equatable {
    var effort: Int?
    var feeling: Int?
    var length: Int?
    var sore: Set<BodyCare.Part> = []
    /// "Tell me more" for strength: exercise id → liked (true) or not (false) (round-2 plan B.2.4).
    var liked: [String: Bool] = [:]
}

/// Offers the wearer answered, so a taken or declined offer does not come back. The ids carry their day, so the list
/// only needs to remember the recent ones.
enum StudioOfferMemory {
    private static let key = "studio.answeredOffers"
    private static let keep = 60

    static func answered(_ id: String, defaults: UserDefaults = .standard) -> Bool {
        (defaults.stringArray(forKey: key) ?? []).contains(id)
    }

    static func answer(_ id: String, defaults: UserDefaults = .standard) {
        var ids = (defaults.stringArray(forKey: key) ?? []).filter { $0 != id }
        ids.append(id)
        defaults.set(Array(ids.suffix(keep)), forKey: key)
    }
}

enum StudioOriginText {
    static func line(_ o: StudioOrigin) -> String {
        switch o {
        case .coach: return String(localized: "Written by the coach")
        case .imported: return String(localized: "Brought in by the coach from your plan")
        case .template: return String(localized: "A proven system")
        case .engine: return String(localized: "Built from your answers")
        case .hand: return String(localized: "Built by you")
        }
    }
}

/// Words for steps, shared by the editor, the board's VoiceOver text and the guided session.
enum StudioStepText {
    static func role(_ role: StudioStep.Role) -> String {
        switch role {
        case .warmup: return String(localized: "Warm up")
        case .work: return String(localized: "Work")
        case .recover: return String(localized: "Recover")
        case .cooldown: return String(localized: "Cool down")
        case .steady: return String(localized: "studio.step.steady", defaultValue: "Steady")
        case .strides: return String(localized: "Strides")
        case .drill: return String(localized: "studio.step.drill", defaultValue: "Drill")
        }
    }

    /// The symbol a step's tile carries.
    static func symbol(_ role: StudioStep.Role) -> String {
        switch role {
        case .warmup: return "sunrise.fill"
        case .work: return "flame.fill"
        case .recover: return "wind"
        case .cooldown: return "sunset.fill"
        case .steady: return "waveform.path"
        case .strides: return "bolt.fill"
        case .drill: return "figure.pool.swim"
        }
    }

    /// How a ride or run step is done (`StudioCue`), nil for any other cue.
    static func hint(_ key: String?) -> String? {
        switch key {
        case StudioCue.uphill: return String(localized: "Uphill")
        case StudioCue.slowPedals: return String(localized: "Slow, heavy gear")
        case StudioCue.fastPedals: return String(localized: "Light gear, fast legs")
        case StudioCue.treadmill: return String(localized: "Treadmill, slight incline")
        case StudioCue.treadmillHill: return String(localized: "Treadmill, steep incline")
        case StudioCue.sighting: return String(localized: "Looking ahead")
        case StudioCue.swimExit: return String(localized: "Leaving the water")
        case StudioCue.offTheBike: return String(localized: "Straight off the bike")
        case StudioCue.raceEffort: return String(localized: "Race effort")
        default: return nil
        }
    }

    /// The one thing to think of while doing a step, nil where the step needs no more than its name. A drill names one
    /// point of technique; the points are common coaching practice.
    static func tip(_ key: String?) -> String? {
        switch key {
        case "catch-up": return String(localized: "One hand waits in front until the other one touches it.")
        case "single-arm": return String(localized: "One arm swims, the other stays stretched out in front.")
        case "fingertip-drag": return String(localized: "Your fingertips brush the water and your elbow stays high.")
        case "kick-with-board": return String(localized: "Small kicks from the hip, with loose ankles.")
        case "side-kick": return String(localized: "Lie on your side, lower arm in front, eyes to the bottom of the pool.")
        case "sculling": return String(localized: "Sweep your hands in and out and feel the water press on your palms.")
        case StudioCue.sighting:
            return String(localized: "Every six to nine strokes, lift your eyes just above the water, then turn to breathe.")
        case StudioCue.coldWater:
            return String(localized: "Get in slowly and wait until your breathing is calm.")
        case StudioCue.swimExit:
            return String(localized: "End as in the race: stand up, goggles off, walk to your towel.")
        case StudioCue.offTheBike:
            return String(localized: "Short, quick steps. Heavy legs are normal in the first minutes.")
        case StudioCue.raceEffort: return String(localized: "The effort you want to hold on race day.")
        default: return nil
        }
    }

    /// A step's role with how it is done: "Work · Uphill".
    static func role(_ role: StudioStep.Role, cue: String?) -> String {
        [Self.role(role), hint(cue)].compactMap { $0 }.joined(separator: " · ")
    }

    /// A swim drill's name (`StudioSwim.drills`), nil for any other cue.
    static func swimDrill(_ key: String?) -> String? {
        switch key {
        case "catch-up": return String(localized: "Catch-up")
        case "single-arm": return String(localized: "Single-arm")
        case "fingertip-drag": return String(localized: "Fingertip drag")
        case "kick-with-board": return String(localized: "Kick with a board")
        case "side-kick": return String(localized: "Side kick")
        case "sculling": return String(localized: "Sculling")
        case StudioSwim.sightingDrill: return String(localized: "Looking ahead")
        default: return nil
        }
    }

    /// A swim pace per 100 m from seconds per km.
    static func swimPace(_ secondsPerKm: Int) -> String {
        Duration.seconds(Int((Double(secondsPerKm) / 10).rounded())).formatted(.time(pattern: .minuteSecond))
    }

    static func template(_ role: StudioStep.Role) -> StudioStep {
        switch role {
        case .warmup: return StudioStep(role: .warmup, length: .seconds(600), target: .effort(.easy))
        case .work: return StudioStep(role: .work, length: .seconds(300), target: .effort(.threshold))
        case .recover: return StudioStep(role: .recover, length: .seconds(120), target: .effort(.recovery))
        case .cooldown: return StudioStep(role: .cooldown, length: .seconds(600), target: .effort(.easy))
        case .steady: return StudioStep(role: .steady, length: .seconds(1800), target: .effort(.easy))
        case .strides: return StudioStep(role: .strides, length: .seconds(20), target: .effort(.sprint))
        case .drill: return StudioStep(role: .drill, length: .meters(50), target: .effort(.easy), cue: StudioSwim.drills[0])
        }
    }

    static func length(_ length: StudioStepLength) -> String {
        switch length {
        case .seconds(let s):
            return Duration.seconds(s).formatted(.time(pattern: s >= 3600 ? .hourMinuteSecond : .minuteSecond))
        case .meters(let m):
            return StudioUnitText.metricDistance(m, maxFraction: 2)
        case .untilHeartRateBelow(let bpm, _): return String(localized: "until < \(bpm) bpm")
        case .open: return String(localized: "open")
        }
    }

    static func target(_ target: StudioTarget?, detailed: Bool) -> String {
        guard let target else { return String(localized: "By feel") }
        if !detailed { return StudioKind.effortWord(target.effort) }
        switch target {
        case .effort(let e): return StudioKind.effortWord(e)
        case .zone(let z): return String(localized: "Zone \(z)")
        case .pace(let fast, let slow): return String(localized: "\(pace(fast))–\(pace(slow)) /km")
        case .heartRate(let low, let high): return String(localized: "\(low)–\(high) bpm")
        case .power(let low, let high): return String(localized: "\(low)–\(high) W")
        case .criticalSpeedShare, .criticalPowerShare, .cssShare: return StudioKind.effortWord(target.effort)
        }
    }

    static func pace(_ secondsPerKm: Int) -> String {
        Duration.seconds(secondsPerKm).formatted(.time(pattern: .minuteSecond))
    }
}

enum StudioFindingText {
    static func sentence(_ f: StudioFinding, goals: [StudioGoal]) -> String {
        let v = f.values
        func goalName() -> String {
            v["goal"].flatMap { id in goals.first { $0.id == id } }.map(StudioGoalText.title) ?? ""
        }
        func region() -> String {
            v["region"].flatMap(TrainingBodyRegion.init(rawValue:)).map(StudioRegionText.name) ?? ""
        }
        switch f.code {
        case .unknownExercise:
            if let name = v["replacement"] { return String(localized: "An exercise not in the catalogue was replaced with \(name).") }
            return String(localized: "An exercise not in the catalogue was replaced with a close match.")
        case .exerciseMerged:
            return String(localized: "Two names for the same exercise were merged into one.")
        case .unsafeForLimits:
            return String(localized: "Your health settings ask to hold off training for now, so no plan is built.")
        case .sparedPartLoaded:
            return String(localized: "An exercise that loads a part you asked to spare was swapped for a gentler one.")
        case .missingEquipment:
            return String(localized: "An exercise needed equipment you do not have; it was swapped.")
        case .enduranceJumpCapped:
            return String(localized: "A week grew faster than your body is used to; it was kept to a steadier step.")
        case .sessionTooLongForDay:
            return String(localized: "A session was longer than the time you have that day; it was shortened.")
        case .hardDaysTooClose:
            return String(localized: "Two hard sessions were too close together; one moved.")
        case .legsBeforeKeySession:
            return String(localized: "A heavy leg day sat right before a key session; it moved so your legs are fresh.")
        case .tooManyHardSetsForRegion:
            return region().isEmpty ? String(localized: "One body region had more hard sets than usual for you; extra sets were trimmed.")
                : String(localized: "\(region()) had more hard sets than usual for you; extra sets were trimmed.")
        case .maxStrengthHeldBack:
            return String(localized: "Your health settings hold back maximal lifts, so the lowest repetitions were raised to 6.")
        case .doubleDayNotAllowed:
            return String(localized: "Two sessions fell on a day you wanted only one; one moved.")
        case .easyShareLow:
            return String(localized: "Less of the endurance time is easy than usually works well. More easy minutes help the hard ones count.")
        case .easyShareHigh:
            return String(localized: "Almost all endurance time is easy. That is fine for building a base; a goal with a date may want a bit more pace later.")
        case .regionUnderTarget:
            return region().isEmpty ? String(localized: "One body region gets few hard sets for your goal.")
                : String(localized: "\(region()) gets few hard sets for your goal.")
        case .regionOverTolerance:
            return region().isEmpty ? String(localized: "One body region gets more hard sets than you have handled before.")
                : String(localized: "\(region()) gets more hard sets than you have handled before.")
        case .goalUncovered:
            return goalName().isEmpty ? String(localized: "One goal gets little training in this plan.")
                : String(localized: "\(goalName()) gets little training in this plan.")
        case .noLighterWeek:
            return String(localized: "There is a long stretch without a lighter week. One every few weeks helps the training sink in.")
        case .loadRampSteep:
            return String(localized: "The load rises quickly from one week to the next here.")
        case .monotonousWeek:
            return String(localized: "Every session has the same effort for weeks. A little variety keeps training moving.")
        case .interferenceSameDay:
            return String(localized: "Strength and a hard endurance session share a day with little time between. Strength first, or a few hours apart, works better.")
        case .noRestDay:
            return String(localized: "This week has no day without training.")
        case .pushPullUneven:
            return String(localized: "More pushing than pulling this week. A row or a pull-down would even it out.")
        case .noSingleLegWork:
            return String(localized: "No single-leg work this week. A lunge or split squat now and then helps both legs keep up.")
        case .balanceDaysShort:
            return String(localized: "Fewer than three balance days this week. Three short sessions are recommended by the WHO for people over 65.")
        case .matchEveTooHard:
            return String(localized: "The day before a match holds more than a light day. Up to 30 easy minutes or mobility keeps your legs fresh.")
        case .matchRecoveryShort:
            return String(localized: "The day after a match holds more than a recovery day. Mobility or up to 30 easy minutes helps you recover.")
        case .legLoadSteep:
            return f.severity == .repaired
                ? String(localized: "Your legs would have done much more than the weeks before prepared them for. Some sessions were shortened.")
                : String(localized: "Your legs would do much more here than the weeks before prepared them for.")
        case .dayAfterHardNotEasy:
            return f.severity == .repaired
                ? String(localized: "A heavy leg day came right after a hard session; it moved.")
                : String(localized: "A heavy leg day comes right after a hard session. An easy day in between gives your legs time.")
        case .tooManyHardSessions:
            return String(localized: "This week holds more hard sessions than usually works well. Making one of them easy helps the others count.")
        }
    }
}

enum StudioSportText {
    static func name(_ s: StudioGoal.Sport) -> String {
        switch s {
        case .football: return String(localized: "Football")
        case .basketball: return String(localized: "Basketball")
        case .tennis: return String(localized: "Tennis")
        case .padel: return String(localized: "Padel")
        case .climbing: return String(localized: "Climbing")
        case .skiing: return String(localized: "Skiing")
        case .martialArts: return String(localized: "Martial arts")
        case .hiking: return String(localized: "Hiking")
        case .golf: return String(localized: "Golf")
        case .rugby: return String(localized: "Rugby")
        case .handball: return String(localized: "Handball")
        case .volleyball: return String(localized: "Volleyball")
        case .hockey: return String(localized: "Hockey")
        case .athleticsSprintJump: return String(localized: "Sprints and jumps")
        case .athleticsThrows: return String(localized: "Throwing events")
        case .other: return String(localized: "Another sport")
        }
    }

    /// Why a sport's own exercise is in a strength session (round-2 plan E slice 5). Never an injury promise.
    static func support(_ s: StudioGoal.Sport?) -> String {
        switch s {
        case .climbing?: return String(localized: "Pulling strength and grip for climbing")
        case .golf?: return String(localized: "Rotation and a steady stance for golf")
        case .hiking?: return String(localized: "Legs and carrying for long hikes")
        case .martialArts?: return String(localized: "Power and rounds for your fights")
        case .tennis?, .padel?: return String(localized: "Footwork and rotation for your racket sport")
        default: return String(localized: "For the sport you play")
        }
    }
}

/// Which goals need details before the engine can plan for them, and the short line that shows them.
enum StudioGoalNeeds {
    static func details(_ kind: StudioGoal.Kind) -> Bool {
        switch kind {
        case .race, .endurance, .strength, .weightLoss, .sport: return true
        default: return false
        }
    }

    static func detailLine(_ goal: StudioGoal) -> String? {
        var parts: [String] = []
        if let due = goal.dueDay { parts.append(StudioDateText.dayOfMonth(due)) }
        if let tier = goal.tier, goal.kind == .race { parts.append(StudioConflictText.tier(tier)) }
        if let target = goal.targetTimeS { parts.append(Duration.seconds(target).formatted(.time(pattern: .hourMinuteSecond))) }
        if !goal.lifts.isEmpty { parts.append(String(localized: "\(goal.lifts.count) lifts")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

enum StudioConflictText {
    static func sentence(_ conflict: StudioGoalConflict, goals: [StudioGoal]) -> String {
        switch conflict.code {
        case .muscleWhileLosing:
            return String(localized: "Building muscle while losing weight is slow; the plan keeps the muscle you have and adds where it can.")
        case .strengthPeakNearRace:
            return String(localized: "Peak strength and the race are close; heavy lifting eases off before the race.")
        case .tooLittleTime where goals.count <= 1:
            return String(localized: "The plan cannot give this goal everything it could use; it builds what fits safely.")
        case .tooLittleTime:
            return String(localized: "The week is short for all goals; the lower ones get what keeps them.")
        case .dateTooClose:
            return String(localized: "The date is close; the plan builds what fits in the time left.")
        case .twoPeaksTooClose:
            return String(localized: "Two main events are close together; the second gets a shorter build.")
        case .twoEnduranceSports:
            return String(localized: "Two endurance sports share the easy work; the race sport gets the key sessions.")
        }
    }

    static func why(_ code: StudioGoalConflict.Code) -> String {
        switch code {
        case .muscleWhileLosing:
            return String(localized: "Muscle grows best with a small energy surplus. While eating less, beginners still gain some; trained people mostly keep what they have. Strength training stays in the plan so the weight lost is fat, not muscle.")
        case .strengthPeakNearRace:
            return String(localized: "A taper cuts volume to arrive fresh. Heavy, hard leg sessions in those weeks would leave tired legs on race day, so strength work drops to a short maintenance dose.")
        case .tooLittleTime:
            return String(localized: "Each goal needs a minimum amount of training to move. When the week has less, the first goal gets what it needs and the others get the smallest dose that holds them.")
        case .dateTooClose:
            return String(localized: "Fitness grows over weeks. With little time to the date, the plan builds carefully instead of fast, and keeps the last days light.")
        case .twoPeaksTooClose:
            return String(localized: "A full build and taper take several weeks. Two main events less than six weeks apart leave room for only one full peak.")
        case .twoEnduranceSports:
            return String(localized: "Both sports train the same heart and lungs. The plan shares the easy minutes and keeps the hard, specific sessions for the race sport.")
        }
    }

    static func tier(_ tier: StudioGoal.EventTier) -> String {
        switch tier {
        case .a: return String(localized: "Main event")
        case .b: return String(localized: "Important")
        case .c: return String(localized: "Training race")
        }
    }
}

/// How a guided session ended: its active seconds, its wall-clock window and the two optional answers from the screen
/// after it.
struct StudioGuidedFinish: Equatable {
    var seconds: Int
    var startTs: Int
    var endTs: Int
    var effort: Int?
    var feeling: Int?
    /// "Tell me more": −1 too short, +1 too long (round-2 plan B.2.6).
    var length: Int? = nil
    /// "Something hurt?": the parts to spare (B.2.5).
    var sore: Set<BodyCare.Part> = []
    /// "Tell me more" for strength: exercise id → liked or not (B.2.4).
    var liked: [String: Bool] = [:]
    /// The sensors were recorded for this session, so what they measured is saved with it.
    var sensors = false
}

/// Live pacing in words: what the power meter or foot pod says, what to do about it, and ahead or behind.
struct StudioPacingLine: Codable, Equatable {
    var value: String
    var advice: String
    var standing: String?

    /// nil while nothing measures what the step is held by. The pulse has its own gauge.
    static func make(_ p: LivePacing) -> StudioPacingLine? {
        guard !p.paused, !p.finished, let band = p.band, band.measure != .heartRate, let value = p.value, let position = p.position else {
            return nil
        }
        let shown: String
        switch band.measure {
        case .power: shown = "\(value) W"
        case .pace: shown = p.swim ? StudioStepText.swimPace(value) + " /100 m" : StudioStepText.pace(value) + " /km"
        case .heartRate: return nil
        }
        let advice: String
        switch position {
        case .below: advice = String(localized: "A little harder")
        case .inside: advice = String(localized: "Good, hold this")
        case .above: advice = String(localized: "Ease off a little")
        }
        let standing = p.standing.map { s -> String in
            let time = Duration.seconds(p.standingSeconds ?? 0).formatted(.time(pattern: .minuteSecond))
            switch s {
            case .ahead: return String(localized: "\(time) ahead of the plan")
            case .behind: return String(localized: "\(time) behind the plan")
            case .onPlan: return String(localized: "On plan")
            }
        }
        return StudioPacingLine(value: shown, advice: advice, standing: standing)
    }
}

/// Words of the guided session: what the step is, the big figure, the aim and the spoken cue.
enum StudioGuidedText {
    static func title(_ step: GuidedStep) -> String {
        if step.role == .drill, let name = StudioStepText.swimDrill(step.cueKey) { return name }
        if let role = step.role, step.exerciseId == nil { return StudioStepText.role(role, cue: step.cueKey) }
        if step.role == .recover { return String(localized: "Recover") }
        if let set = step.setIndex { return String(localized: "Set \(set + 1)") }
        return String(localized: "Next")
    }

    static func big(_ player: GuidedPlayer) -> String {
        if let left = player.secondsLeft { return Duration.seconds(left).formatted(.time(pattern: .minuteSecond)) }
        if let meters = player.metersLeft {
            return StudioUnitText.road(meters)
        }
        if let reps = player.step?.reps {
            return reps.lowerBound == reps.upperBound ? "\(reps.lowerBound)" : "\(reps.lowerBound)–\(reps.upperBound)"
        }
        return Duration.seconds(player.stepSeconds).formatted(.time(pattern: .minuteSecond))
    }

    static func aim(_ step: GuidedStep) -> String? {
        if let band = step.paceBand, step.swim == true {
            return String(localized: "Pace \(StudioStepText.swimPace(band.lowerBound))–\(StudioStepText.swimPace(band.upperBound)) /100 m")
        }
        if let band = step.paceBand {
            return String(localized: "Pace \(StudioStepText.pace(band.lowerBound))–\(StudioStepText.pace(band.upperBound)) /km")
        }
        if let band = step.powerBand {
            return String(localized: "Hold \(band.lowerBound) to \(band.upperBound) watts")
        }
        if let band = step.heartRateBand { return String(localized: "Pulse \(band.lowerBound)–\(band.upperBound)") }
        if let kg = step.suggestedKg {
            return StudioUnitText.kilograms(kg)
        }
        return step.effort.map(StudioKind.effortWord)
    }

    static func spoken(_ cue: GuidedStep.Cue, step: GuidedStep?) -> String {
        switch cue {
        case .start, .next, .nextExercise, .setReady, .restOver:
            guard let step else { return "" }
            let words = [title(step), aim(step)].compactMap { $0 }.joined(separator: ". ")
            return StudioStepText.tip(step.cueKey).map { "\(words). \($0)" } ?? words
        case .halfway: return String(localized: "Halfway")
        case .tenSecondsLeft: return String(localized: "Ten seconds")
        case .lastOne: return String(localized: "Last one")
        case .slowDown: return String(localized: "Ease off a little")
        case .speedUp: return String(localized: "A little faster")
        case .holdIt: return String(localized: "Good, hold this")
        case .recoverUntilHeartRate: return String(localized: "Recover until your pulse comes down")
        case .done: return String(localized: "Done. Well trained.")
        }
    }
}

/// A session kind's colour, symbol and name.
enum StudioKind {
    static func tint(_ family: PlannedDay.Family) -> StudioTint { .sport(sportKey(family)) }

    /// The word the sport-colour source understands for a family.
    static func sportKey(_ family: PlannedDay.Family) -> String {
        switch family {
        case .running: return "running"
        case .cycling: return "cycling"
        case .walking: return "walking"
        case .hiking: return "hiking"
        case .strength: return "strength"
        case .mobility: return "mobility"
        case .swimming: return "swimming"
        case .rowing: return "rowing"
        case .hiit: return "interval"
        case .other: return "ball"
        }
    }

    /// Rowing and swimming share the water colour; their symbols tell them apart.
    static func symbol(_ family: PlannedDay.Family) -> String {
        switch family {
        case .running: return "figure.run"
        case .walking: return "figure.walk"
        case .hiking: return "figure.hiking"
        case .cycling: return "figure.outdoor.cycle"
        case .strength: return "dumbbell.fill"
        case .swimming: return "figure.pool.swim"
        case .rowing: return "figure.rower"
        case .mobility: return "figure.flexibility"
        case .hiit: return "bolt.heart.fill"
        case .other: return "sportscourt.fill"
        }
    }

    static func name(_ family: PlannedDay.Family) -> String {
        switch family {
        case .running: return String(localized: "studio.family.running", defaultValue: "Running")
        case .walking: return String(localized: "Walking")
        case .hiking: return String(localized: "Hiking")
        case .cycling: return String(localized: "Cycling")
        case .strength: return String(localized: "Strength")
        case .swimming: return String(localized: "Swimming")
        case .rowing: return String(localized: "Rowing")
        case .mobility: return String(localized: "Mobility")
        case .hiit: return String(localized: "Intervals")
        case .other: return String(localized: "Sport")
        }
    }

    /// An effort in plain words (Simple mode), the way the session cards and the step sheet say it.
    static func effortWord(_ effort: StudioEffort) -> String {
        switch effort {
        case .recovery: return String(localized: "Very easy")
        case .easy: return String(localized: "Easy, you can talk")
        case .steady: return String(localized: "studio.effort.steady", defaultValue: "Steady")
        case .tempo: return String(localized: "Comfortably hard")
        case .threshold: return String(localized: "Hard, short sentences")
        case .hard: return String(localized: "Very hard")
        case .sprint: return String(localized: "All out")
        }
    }
}

/// One drawn step of an endurance profile: its share of the session's width and its height by effort.
extension StudioKind {
    /// The photo a session of `family` stands on: the kind's own where the app has one.
    static func photo(_ family: PlannedDay.Family) -> String {
        switch family {
        case .running: return "trainingPlanRun"
        case .cycling: return "goalPhoto_ride"
        case .swimming: return "goalPhoto_swim"
        case .strength: return "goalPhoto_strength"
        case .walking: return "trainingPlanWalk"
        case .hiking: return "goalPhoto_fitness"
        case .mobility: return "studioPhoto_mobility"
        default: return "goalPhoto_fitness"
        }
    }
}

struct StudioProfileBar: Equatable, Identifiable {
    let id: Int
    let start: Double
    let width: Double
    let height: Double
    let role: StudioStep.Role

    /// Effort to height: seven levels from a low floor to full height, so a recovery jog stays visible.
    static func height(_ effort: StudioEffort) -> Double {
        let order: [StudioEffort] = [.recovery, .easy, .steady, .tempo, .threshold, .hard, .sprint]
        let index = Double(order.firstIndex(of: effort) ?? 1)
        return 0.22 + 0.78 * index / Double(order.count - 1)
    }

    /// Seconds a step is drawn with. Distance steps use a pace for their effort (`metersPerSecond`), open steps and
    /// heart-rate recoveries their cap or a short default, so every step has a width.
    static func seconds(_ step: StudioStep, metersPerSecond: (StudioEffort) -> Double) -> Double {
        switch step.length {
        case .seconds(let s): return Double(max(s, 1))
        case .meters(let m): return m / max(metersPerSecond(step.target?.effort ?? .easy), 0.5)
        case .untilHeartRateBelow(_, let cap): return Double(max(cap, 30))
        case .open: return 300
        }
    }

    /// The bars of a session, left to right, widths summing to 1: a swim's lengths at swim speeds from the core
    /// (`StudioDuration.drawnSwimSeconds`), every other kind at the typical paces below. Empty for non-endurance work.
    static func bars(for session: StudioSession, profile: AthleteProfile? = nil) -> [StudioProfileBar] {
        guard case .endurance(let endurance) = session.content else { return [] }
        if let durations = StudioDuration.drawnSwimSeconds(session, profile: profile) {
            return bars(endurance.flattened, durations: durations)
        }
        return bars(endurance)
    }

    /// The bars of an endurance session, left to right, widths summing to 1.
    static func bars(_ endurance: StudioEndurance,
                     metersPerSecond: (StudioEffort) -> Double = StudioProfileBar.typicalPace) -> [StudioProfileBar] {
        let steps = endurance.flattened
        return bars(steps, durations: steps.map { seconds($0, metersPerSecond: metersPerSecond) })
    }

    private static func bars(_ steps: [StudioStep], durations: [Double]) -> [StudioProfileBar] {
        let total = max(durations.reduce(0, +), 1)
        var start = 0.0
        return steps.enumerated().map { index, step in
            let width = durations[index] / total
            defer { start += width }
            let effort = step.target?.effort ?? (step.role == .recover ? .recovery : .easy)
            return StudioProfileBar(id: index, start: start, width: width, height: height(effort), role: step.role)
        }
    }

    /// A drawing pace when the profile has no critical speed: a recreational runner's speeds by effort. Only the
    /// widths of distance steps depend on it; no number on screen comes from it.
    static func typicalPace(_ effort: StudioEffort) -> Double {
        switch effort {
        case .recovery: return 2.4
        case .easy: return 2.8
        case .steady: return 3.1
        case .tempo: return 3.4
        case .threshold: return 3.6
        case .hard: return 4.0
        case .sprint: return 5.0
        }
    }
}

/// A session's title as the wearer reads it: the engine's names (`StudioSessionTitle`) in the wearer's language,
/// any other title as written.
enum StudioSessionText {
    /// A Studio plan's routines named the way the plan names their sessions. A routine stores the engine's English
    /// title ("Full body A"); the logger, the running-workout bar, the history and the watch show the routine's
    /// own title, so the wearer's language is put on it where the routine is handed out to start.
    static func routines(_ routines: [TrainingRoutine], of plan: StudioPlan?) -> [TrainingRoutine] {
        guard let plan else { return routines }
        return routines.map { routine in
            guard let (_, session) = StudioMaterialize.session(ofRoutine: routine.id, in: plan) else { return routine }
            var named = routine
            named.title = title(session)
            return named
        }
    }

    static func title(_ session: StudioSession) -> String {
        if let (day, letter) = StudioSessionTitle.strengthDay(session) {
            let name: String
            switch day {
            case .fullBody: name = String(localized: "Full body")
            case .upper: name = String(localized: "Upper body")
            case .lower: name = String(localized: "Lower body")
            case .push: name = String(localized: "Push")
            case .pull: name = String(localized: "Pull")
            case .legs: name = String(localized: "Legs")
            }
            return [name, letter].compactMap { $0 }.joined(separator: " ")
        }
        guard let name = StudioSessionTitle.match(session) else { return session.title }
        let f = session.family
        switch name {
        case .long: return f == .running ? String(localized: "Long run") : String(localized: "Long \(StudioKind.name(f))")
        case .easy: return f == .running ? String(localized: "Easy run") : String(localized: "Easy \(StudioKind.name(f))")
        case .brisk: return String(localized: "Brisk \(StudioKind.name(f))")
        case .easyWithStrides: return String(localized: "Easy run with strides")
        case .threshold: return String(localized: "Threshold \(StudioKind.name(f))")
        case .intervals: return String(localized: "studio.session.intervals", defaultValue: "Intervals")
        case .mobility: return String(localized: "studio.family.mobility", defaultValue: "Mobility")
        case .race: return String(localized: "studio.session.race", defaultValue: "Race")
        case .fieldTest: return String(localized: "Field test")
        case .balance: return String(localized: "studio.session.balance", defaultValue: "Balance")
        case .technique: return String(localized: "Technique swim")
        case .tempo: return String(localized: "Tempo ride")
        case .surges: return String(localized: "Threshold ride with surges")
        case .shortIntervals: return String(localized: "Short intervals")
        case .hardRepeats: return String(localized: "Hard repeats")
        case .sprints: return String(localized: "Sprint ride")
        case .heavyGear: return String(localized: "Heavy gear ride")
        case .strongFinish: return String(localized: "Long ride with a strong finish")
        case .fastLegs: return String(localized: "Easy ride with fast legs")
        case .hills: return String(localized: "Hill run")
        case .fartlek: return String(localized: "Fartlek run")
        case .progression: return String(localized: "Run that gets faster")
        case .offTheBike: return String(localized: "Run off the bike")
        case .openWater: return String(localized: "Open water swim")
        case .raceLeg:
            switch f {
            case .swimming: return String(localized: "Race swim")
            case .cycling: return String(localized: "Race ride")
            default: return String(localized: "Race run")
            }
        }
    }

    /// The line a session that belongs to the one before it carries on its card; nil for every other session.
    static func follows(_ session: StudioSession) -> String? {
        guard session.brickAfter != nil else { return nil }
        return session.isRace ? String(localized: "Right after the leg before") : String(localized: "Right after the ride")
    }

    /// What to know before a session of this kind, in the session's sheet; nil for most.
    static func tip(_ session: StudioSession) -> String? {
        if session.reasons.contains(.openWater) {
            return String(localized: "Never swim alone in open water. Wear a bright cap.")
        }
        if session.brickAfter != nil, !session.isRace {
            return String(localized: "Lay your running shoes out before you ride and change without a break.")
        }
        if session.brickAfter == nil, StudioSessionTitle.match(session) == .raceLeg {
            return String(localized: "Nothing new today: clothes, shoes and food you know from training.")
        }
        return nil
    }
}

enum StudioMotiveText {
    static func group(_ g: StudioMotive.Group) -> String {
        switch g {
        case .everyday: return String(localized: "Everyday")
        case .feeling: return String(localized: "Feeling")
        case .body: return String(localized: "Body")
        case .health: return String(localized: "Health")
        case .performance: return String(localized: "Performance")
        case .together: return String(localized: "Together")
        }
    }

    static func title(_ m: StudioMotive) -> String {
        switch m {
        case .stairs: return String(localized: "Take the stairs easily")
        case .playWithKids: return String(localized: "Play with my kids")
        case .back: return String(localized: "A back that holds up")
        case .energy: return String(localized: "More energy")
        case .mood: return String(localized: "Better mood")
        case .stress: return String(localized: "Less stress")
        case .sleep: return String(localized: "Sleep better")
        case .clothesFit: return String(localized: "Clothes fit better")
        case .feelAttractive: return String(localized: "Feel better and more attractive")
        case .confident: return String(localized: "More confident")
        case .bloodPressure: return String(localized: "Blood pressure")
        case .knees: return String(localized: "Easier on my knees")
        case .breathingPauses: return String(localized: "Fewer breathing pauses at night")
        case .ageLess: return String(localized: "A younger AgeLess")
        case .stronger: return String(localized: "Stronger")
        case .faster: return String(localized: "Faster")
        case .race: return String(localized: "A race")
        case .club: return String(localized: "My club or team")
        case .friends: return String(localized: "Time with friends")
        }
    }

    /// The weekly line for a reason the app cannot read against: the wearer's reason, never a promise.
    static func line(_ motive: StudioMotive?, ownWhy: String?) -> String? {
        if let motive { return String(localized: "Your reason: “\(title(motive)).”") }
        guard let ownWhy else { return nil }
        return String(localized: "Your reason: “\(ownWhy)”")
    }

    /// "You wanted to sleep better: 7h 10m a night this week, 25m more than in your first plan week." (S48)
    static func sleepLine(_ r: StudioMotiveReading) -> String {
        let f: (Double) -> String = { StudioUnitText.hoursMinutes(seconds: $0) }
        let now = f((r.now * 3_600).rounded())
        guard let change = r.change else {
            return String(localized: "You wanted to sleep better: \(now) a night this week.")
        }
        let by = f((abs(change) * 3_600 / 60).rounded() * 60)
        return change > 0
            ? String(localized: "You wanted to sleep better: \(now) a night this week, \(by) more than in your first plan week.")
            : String(localized: "You wanted to sleep better: \(now) a night this week, \(by) less than in your first plan week.")
    }

    /// "You wanted less stress: day stress 42 on average this week, 5 lower than in your first plan week." (S48)
    static func stressLine(_ r: StudioMotiveReading) -> String {
        let now = Int(r.now.rounded())
        guard let change = r.change else {
            return String(localized: "You wanted less stress: day stress \(now) on average this week.")
        }
        let by = Int(abs(change).rounded())
        return change < 0
            ? String(localized: "You wanted less stress: day stress \(now) on average this week, \(by) lower than in your first plan week.")
            : String(localized: "You wanted less stress: day stress \(now) on average this week, \(by) higher than in your first plan week.")
    }

    /// "Your race: 23 days to go." (S48)
    static func raceLine(days: Int) -> String {
        let left = StudioUnitText.days(days)
        return String(localized: "Your race: \(left) to go.")
    }
}

enum StudioOfferText {
    static func symbol(_ kind: StudioOffer.Kind) -> String {
        switch kind {
        case .lighterToday, .compress: return "leaf.fill"
        case .swap, .replanMissed: return "arrow.left.arrow.right"
        case .lighterWeek: return "calendar.badge.minus"
        case .travel: return "suitcase.fill"
        case .comeback: return "arrow.uturn.up"
        case .fieldTest: return "stopwatch.fill"
        case .nextWeek: return "calendar"
        case .otherKind: return "figure.mixed.cardio"
        case .spare: return "bandage.fill"
        case .length: return "clock.arrow.circlepath"
        }
    }

    static func title(_ offer: StudioOffer) -> String {
        switch offer.kind {
        case .lighterToday: return String(localized: "A lighter session today?")
        case .swap: return String(localized: "Swap today with a later day?")
        case .replanMissed:
            // Named by the session and the day it would move to; an offer without them keeps the short question.
            guard let to = offer.values["to"], let moved = offer.changes[to]?.first(where: { $0.id == offer.values["session"] })
            else { return String(localized: "Move the key session?") }
            let name = StudioSessionText.title(moved)
            return to == offer.day ? String(localized: "Do \(name) today?")
                                   : String(localized: "Move \(name) to \(StudioDateText.weekday(to))?")
        case .compress: return String(localized: "A shorter version?")
        case .lighterWeek:
            return offer.because.contains(PlanAdaptation.Because.planB.rawValue) ? String(localized: "The smallest week that works?")
                                                   : String(localized: "A lighter week?")
        case .travel: return String(localized: "Train with what you have there?")
        case .comeback: return String(localized: "Ease back in?")
        case .fieldTest: return String(localized: "Time for a short test?")
        case .nextWeek: return String(localized: "Next week is ready")
        case .otherKind:
            return offer.values["to"] == nil ? String(localized: "Take it by feel this week?")
                                             : String(localized: "Swap the easy sessions this week?")
        case .spare: return String(localized: "Spare it for two weeks?")
        case .length:
            return offer.because.contains(PlanFeedback.Because.wearerSaidTooShort.rawValue)
                ? String(localized: "A little longer?") : String(localized: "A little shorter?")
        }
    }

    /// The reason in a sentence, from the offer's codes (`PlanAdaptation.Because`), most telling first.
    static func because(_ offer: StudioOffer) -> String {
        if let said = answerBecause(offer) { return said }
        let codes = Set(offer.because.compactMap(PlanAdaptation.Because.init(rawValue:)))
        if codes.contains(.illness) {
            return String(localized: "Your body is fighting something. Rest today, then a gentle week to get going again.")
        }
        if codes.contains(.comeback) {
            return String(localized: "After a break the first week starts gentler, so the body can catch up.")
        }
        if codes.contains(.adviceRest) {
            return String(localized: "Your morning advice says hold back today. The hard part moves to a day you are fresher.")
        }
        if codes.contains(.journalAlcohol) {
            return String(localized: "Your journal says alcohol last night. Same kind of session today, gentler and shorter?")
        }
        if codes.contains(.journalStress) {
            return String(localized: "Your journal says a stressful day. A gentler session can do more good today.")
        }
        if codes.contains(.cycleSymptoms) {
            return String(localized: "You noted cramps, back pain or tiredness. A lighter session today, if you like.")
        }
        if codes.contains(.sleepDebt) {
            return String(localized: "You have slept less than you need for a few nights. A lighter session helps you catch up.")
        }
        if codes.contains(.adviceEasy) || codes.contains(.laneLimited) {
            return String(localized: "Your morning advice says take it easy. Same kind of session, gentler and shorter.")
        }
        if codes.contains(.missedSession), let from = offer.values["from"] {
            let open = String(localized: "\(StudioDateText.weekday(from)) did not work out. That is fine, it still fits.")
            let room = codes.contains(.easyDropped) ? String(localized: "An easy session makes room for it.")
                : codes.contains(.easyShortened) ? String(localized: "An easy session gets a little shorter for it.") : nil
            return [open, room].compactMap { $0 }.joined(separator: " ")
        }
        if codes.contains(.keyKept) || codes.contains(.missedSession) {
            return String(localized: "This week's key session is still open. It fits on a later day; an easy one makes room.")
        }
        if codes.contains(.planB) || codes.contains(.fitToWeek) {
            return String(localized: "A full week looks hard to fit. These sessions keep your goals moving with the least time.")
        }
        if codes.contains(.lowEnergy) {
            return String(localized: "You have eaten little while training a lot. A lighter week, if you like. Training a lot while eating little for a while can hurt health and performance. If it lasts, talk to a doctor or sports dietitian.")
        }
        if codes.contains(.lighterWeekSignal) {
            return String(localized: "Your recent weeks were demanding. A lighter week now helps the training sink in.")
        }
        if codes.contains(.fieldTestDue) {
            return String(localized: "A short test keeps your paces and weights matched to where you are now.")
        }
        if codes.contains(.travel) || codes.contains(.equipmentSwapped) {
            return String(localized: "The exercises are swapped for what you have with you; the training effect stays.")
        }
        if codes.contains(.movedForCalendar) {
            return String(localized: "Your calendar is busy then. The session moves to a free time.")
        }
        return String(localized: "The plan can fit this week better. Have a look before anything changes.")
    }

    /// The sentence of an offer from the wearer's own answers (round-2 plan B.2), nil for the other offers.
    static func answerBecause(_ offer: StudioOffer) -> String? {
        let codes = Set(offer.because.compactMap(PlanFeedback.Because.init(rawValue:)))
        if codes.contains(.wearerFeltRough) {
            let from = offer.values["from"].flatMap(PlannedDay.Family.init(rawValue:)).map(StudioKind.name) ?? ""
            if let to = offer.values["to"].flatMap(PlannedDay.Family.init(rawValue:)).map(StudioKind.name) {
                if offer.values["liked"] != nil {
                    return String(localized: "\(from) has felt rough three times. \(to) felt good. The easy sessions this week as \(to), same minutes.")
                }
                return String(localized: "\(from) has felt rough three times. The easy sessions this week as \(to), same minutes.")
            }
            return String(localized: "\(from) has felt rough three times. No pace to hold this week, just a pace you enjoy.")
        }
        if codes.contains(.wearerSaidHurts) {
            let parts = (offer.values["parts"] ?? "").split(separator: ",")
                .compactMap { BodyCare.Part(rawValue: String($0)) }.map(TrainingFlagshipText.part)
                .formatted(.list(type: .and))
            let until = offer.values["until"].map(StudioDateText.dayOfMonth) ?? ""
            if codes.contains(.stepsHeld) {
                return String(localized: "Because you said your \(parts) hurt: no exercises that load it and rides instead of runs until \(until).")
            }
            return String(localized: "Because you said your \(parts) hurt: no exercises that load it until \(until).")
        }
        if codes.contains(.wearerSaidTooLong) || codes.contains(.wearerSaidTooShort) {
            let title = offer.changes.values.flatMap { $0 }.first { $0.id == offer.values["session"] }
                .map(StudioSessionText.title) ?? offer.values["title"] ?? ""
            let percent = offer.values["percent"] ?? "10"
            if codes.contains(.wearerSaidTooLong) {
                return String(localized: "Because you said \(title) was too long twice: \(percent) % shorter for the rest of this block.")
            }
            return String(localized: "Because you said \(title) was too short twice: a little longer for the rest of this block, within what your body is used to.")
        }
        return nil
    }
}

enum StudioOutlookText {
    static func line(_ o: StudioGoalOutlook) -> String {
        guard let expected = o.expected else {
            return String(localized: "Too little of your own data for a forecast yet. The plan still trains this goal.")
        }
        let low = value(expected.low, o.measure), high = value(expected.high, o.measure)
        if let now = o.now {
            return String(localized: "Now \(value(now, o.measure)); after the plan likely \(low) to \(high).")
        }
        return String(localized: "After the plan likely \(low) to \(high).")
    }

    static func value(_ x: Double, _ m: StudioGoalOutlook.Measure) -> String {
        switch m {
        case .raceTimeS:
            return Duration.seconds(x).formatted(.time(pattern: x >= 3600 ? .hourMinuteSecond : .minuteSecond))
        case .oneRepMaxKg:
            return StudioUnitText.bodyWeight(x)
        case .criticalSpeed:
            return StudioStepText.pace(Int((1000 / max(x, 0.1)).rounded())) + " /km"
        case .hardSetsPerWeek:
            return String(localized: "\(x.formatted(.number.precision(.fractionLength(0...1)).locale(AppLanguage.activeLocale))) hard sets a week")
        case .activeMinutesPerWeek:
            return String(localized: "\(Int(x.rounded())) active minutes a week")
        }
    }
}

/// One week of the band, computed once from the plan's one week reader.
struct StudioSeasonWeek: Identifiable, Equatable {
    let id: Int
    /// Planned minutes of one kind.
    struct Part: Hashable { let family: PlannedDay.Family; let minutes: Int }
    /// Planned minutes per kind, in a fixed kind order so stacks read the same every week.
    let minutes: [Part]
    let phase: StudioPhase.Kind?
    let lighter: Bool
    let start: String

    var total: Int { minutes.reduce(0) { $0 + $1.minutes } }

    /// Kind order bottom to top: strength first, then endurance from slow to fast, then the rest.
    static let order: [PlannedDay.Family] = [.strength, .walking, .hiking, .running, .cycling, .swimming, .rowing,
                                             .hiit, .mobility, .other]

    static func weeks(of plan: StudioPlan) -> [StudioSeasonWeek] {
        (0..<plan.totalWeeks).map { index in
            var byFamily: [PlannedDay.Family: Int] = [:]
            for session in plan.week(index) { byFamily[session.family, default: 0] += session.minutes }
            return StudioSeasonWeek(id: index,
                                    minutes: order.compactMap { f in byFamily[f].map { Part(family: f, minutes: $0) } },
                                    phase: plan.phase(ofWeek: index)?.phase.kind,
                                    lighter: plan.isLighterWeek(index),
                                    start: plan.weekStart(index))
        }
    }
}

/// The Studio's page names in warm words, each with its own key (round-2 plan B.4.5).
enum StudioWarmText {
    static var auditTitle: String { String(localized: "studio.audit.title", defaultValue: "Why this plan works") }
    static var forecastTitle: String { String(localized: "studio.forecast.title", defaultValue: "Where this takes you") }
    static var systemsTitle: String { String(localized: "studio.systems.title", defaultValue: "Tried and tested plans") }
}

enum StudioPhaseText {
    static func name(_ kind: StudioPhase.Kind) -> String {
        switch kind {
        // Warm words with their own keys (round-2 plan B.4.5), so no old translation keeps an old meaning.
        case .base: return String(localized: "studio.phase.warm.base", defaultValue: "Groundwork")
        case .build: return String(localized: "studio.phase.warm.build", defaultValue: "Build-up")
        case .peak: return String(localized: "studio.phase.warm.peak", defaultValue: "Sharpening")
        case .taper: return String(localized: "studio.phase.warm.taper", defaultValue: "Freshening up")
        case .race: return String(localized: "Race week")
        case .recovery: return String(localized: "studio.phase.warm.recovery", defaultValue: "Easy weeks")
        case .maintenance: return String(localized: "studio.phase.warm.maintenance", defaultValue: "Keeping it")
        case .accumulation: return String(localized: "studio.phase.warm.accumulation", defaultValue: "More reps")
        case .intensification: return String(localized: "studio.phase.warm.intensification", defaultValue: "Heavier")
        case .realization: return String(localized: "studio.phase.warm.realization", defaultValue: "Heaviest")
        }
    }

    /// A phase by its season part when a sport's season shapes it (round-2 plan E slice 4b), else by its kind.
    static func name(_ phase: StudioPhase) -> String {
        switch phase.season {
        case .offSeason?: return String(localized: "Off-season")
        case .preSeason?: return String(localized: "Pre-season")
        case .inSeason?: return String(localized: "Season")
        case nil: return name(phase.kind)
        }
    }
}

enum StudioDrillText {
    static func name(_ d: StudioDrill, exerciseName: (String) -> String) -> String {
        if let id = d.exerciseId { return exerciseName(id) }
        guard let key = d.key else { return String(localized: "Drill") }
        return keyName(key) ?? key.replacingOccurrences(of: "-", with: " ").capitalized
    }

    /// The engine's fixed drill keys in the app's language (the mobility set and the Otago balance moves).
    static func keyName(_ key: String) -> String? {
        switch key {
        case "hip-90-90": return String(localized: "Hip 90/90")
        case "thoracic-rotation": return String(localized: "Upper back rotation")
        case "worlds-greatest-stretch": return String(localized: "World's greatest stretch")
        case "ankle-rocks": return String(localized: "Ankle rocks")
        case "couch-stretch": return String(localized: "Couch stretch")
        case "cat-cow": return String(localized: "Cat and cow")
        case "knee-bend": return String(localized: "Knee bends")
        case "sit-to-stand": return String(localized: "Sit to stand")
        case "heel-raise": return String(localized: "Heel raises")
        case "toe-raise": return String(localized: "Toe raises")
        case "tandem-stand": return String(localized: "Heel-to-toe stand")
        case "one-leg-stand": return String(localized: "Stand on one leg")
        case "sideways-walk": return String(localized: "Sideways walking")
        case "backward-walk": return String(localized: "Backwards walking")
        case "heel-walk": return String(localized: "Heel walking")
        case "toe-walk": return String(localized: "Toe walking")
        case "tandem-walk": return String(localized: "Heel-to-toe walking")
        case "walk-and-turn": return String(localized: "Walk and turn around")
        case "wall-slide": return String(localized: "Wall slides")
        case "hip-circles": return String(localized: "Hip circles")
        case "wrist-circles": return String(localized: "Wrist and finger circles")
        case "side-lunge-stretch": return String(localized: "Side lunge stretch")
        default: return nil
        }
    }

    static func dose(_ d: StudioDrill) -> String {
        let time = d.seconds >= 60 ? String(localized: "\(d.seconds / 60) min") : String(localized: "\(d.seconds) s")
        let side = d.perSide ? String(localized: " per side") : ""
        return d.rounds > 1 ? "\(d.rounds) × \(time)\(side)" : "\(time)\(side)"
    }
}

/// The balance levels' words (round-2 plan E slice 6).
enum StudioBalanceText {
    static func level(_ level: Int) -> String {
        switch level {
        case 2: return String(localized: "Level 2: hold on with one hand only, as lightly as you can.")
        case 3: return String(localized: "Level 3: hold the standing moves longer, 90 seconds each.")
        default: return String(localized: "Level 4: while you balance, turn your head and look around now and then.")
        }
    }

    static func cue(_ key: String) -> String? {
        switch key {
        case "one-hand": return String(localized: "One hand on the counter, lightly")
        case "eyes": return String(localized: "Turn your head and look around")
        default: return nil
        }
    }
}

/// The sentences behind `StudioNutrition.SessionLine`.
enum StudioNutritionText {
    static func line(_ l: StudioNutrition.SessionLine) -> String {
        switch l {
        case .lowEnergy:
            return String(localized: "Training a lot while eating little for a while can hurt health and performance. If it lasts, talk to a doctor or sports dietitian.")
        case .raceLoading(let days):
            return String(localized: "Race in \(days) days: more carbohydrate for the last 36 to 48 hours, about 10 to 12 g per kg.")
        case .longTomorrow:
            return String(localized: "Long session tomorrow: a carbohydrate-rich dinner helps.")
        case .fuelOnTheWay(let grams):
            return grams.upperBound > 60
                ? String(localized: "Up to 90 g an hour, from mixed sugars.")
                : String(localized: "On the way: 30 to 60 g of carbohydrate an hour.")
        case .protein:
            return String(localized: "A strength day: reach your protein target. Above about 1.6 g per kg, more protein adds little muscle.")
        }
    }
}

enum StudioSystemText {
    static func name(_ s: StudioSystem) -> String {
        switch s.id {
        case "first-5k": return String(localized: "First 5 km")
        case "10k-12-weeks": return String(localized: "10 km in 12 weeks")
        case "half-marathon": return String(localized: "Half marathon")
        case "marathon": return String(localized: "Marathon")
        case "polarized-base": return String(localized: "Endurance 80/20")
        case "ride-stronger": return String(localized: "Ride stronger")
        case "linear-full-body": return String(localized: "Full body, three days")
        case "upper-lower-muscle": return String(localized: "Upper and lower body")
        case "strength-blocks": return String(localized: "Strength in blocks")
        case "hybrid": return String(localized: "Strong and fit")
        case "lean-and-healthy": return String(localized: "Lean and healthy")
        case "short-daily": return String(localized: "Twenty minutes a day")
        default: return s.id
        }
    }

    /// How the method works, in two plain sentences.
    static func method(_ s: StudioSystem) -> String {
        switch s.id {
        case "first-5k":
            return String(localized: "Running and walking in turns, a little more running each week, three days a week, until 5 km in one go.")
        case "10k-12-weeks":
            return String(localized: "Mostly easy running, one faster session a week and a long run that grows. Lighter weeks give your body time to catch up.")
        case "half-marathon":
            return String(localized: "Easy running as the base, faster work in the middle weeks and a long run that grows towards the distance. A lighter stretch before the race.")
        case "marathon":
            return String(localized: "Training in blocks: first more running, then pace, then the race. Five days a week with one long run.")
        case "polarized-base":
            return String(localized: "About four fifths of the time very easy, the rest really hard, little in between. Many endurance athletes train this way.")
        case "ride-stronger":
            return String(localized: "Long easy rides at the weekend and two shorter rides in the week, one of them with intervals.")
        case "linear-full-body":
            return String(localized: "Your whole body three times a week with the big lifts. A little more weight each week while the reps hold.")
        case "upper-lower-muscle":
            return String(localized: "Four days, split into upper and lower body. Heavier and lighter days take turns within the week.")
        case "strength-blocks":
            return String(localized: "Blocks of a few weeks: first more sets, then heavier ones, then your strongest weeks, then a lighter one.")
        case "hybrid":
            return String(localized: "Strength and running in one week, placed so that heavy legs never come right before a hard run.")
        case "lean-and-healthy":
            return String(localized: "Strength to keep your muscle, plenty of easy movement, nothing that wears you out.")
        case "short-daily":
            return String(localized: "Short sessions on most days: easy endurance, strength with your own weight, mobility.")
        default: return ""
        }
    }

    /// Who the system suits, as one line.
    static func suits(_ s: StudioSystem) -> String {
        switch s.id {
        case "first-5k": return String(localized: "You run little or not at all yet.")
        case "10k-12-weeks": return String(localized: "You can run easily for about 45 minutes.")
        case "half-marathon": return String(localized: "You run regularly and want a longer goal.")
        case "marathon": return String(localized: "You have run a half marathon or more.")
        case "polarized-base": return String(localized: "You want more endurance without a race.")
        case "ride-stronger": return String(localized: "You ride and want more stamina.")
        case "linear-full-body": return String(localized: "You are starting with weights or coming back.")
        case "upper-lower-muscle": return String(localized: "You train already and want more muscle.")
        case "strength-blocks": return String(localized: "You have trained with weights for a year or longer.")
        case "hybrid": return String(localized: "You want both and have five days.")
        case "lean-and-healthy": return String(localized: "You want to lose weight and feel better.")
        case "short-daily": return String(localized: "You have little time, but on most days.")
        default: return ""
        }
    }

    static func area(_ area: StudioSystem.Area) -> String {
        switch area {
        // The sport names of the kinds, so "Running" reads as the sport and not as a state.
        case .running: return StudioKind.name(.running)
        case .cycling: return StudioKind.name(.cycling)
        case .strength: return StudioKind.name(.strength)
        case .hybrid: return String(localized: "Strength and endurance")
        case .health: return String(localized: "Health")
        }
    }

    static func photo(_ s: StudioSystem) -> String {
        switch s.id {
        case "first-5k": return "trainingPlanRunFemale"
        case "10k-12-weeks": return "goalPhoto_run"
        case "half-marathon": return "trainingPlanRun"
        case "marathon": return "goalPhoto_run"
        case "polarized-base": return "trainingPlanRun"
        case "ride-stronger": return "goalPhoto_ride"
        case "linear-full-body": return "goalPhoto_strength"
        case "upper-lower-muscle": return "dietGoal_recomp_m"
        case "strength-blocks": return "dietGoal_gain_m"
        case "hybrid": return "studioPhoto_hybrid"
        case "lean-and-healthy": return "trainingPlanWalkFemale"
        default: return "trainingPlanWalk"
        }
    }

    static func tint(_ area: StudioSystem.Area) -> StudioTint {
        switch area {
        case .running: return StudioKind.tint(.running)
        case .cycling: return StudioKind.tint(.cycling)
        case .strength: return StudioKind.tint(.strength)
        case .hybrid: return .trainingAccent
        case .health: return .charge
        }
    }

    /// Hours and minutes as a clock figure ("3:15"), short enough to stand as one large number.
    static func clock(_ minutes: Int) -> String {
        String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    static func hours(_ minutes: Int) -> String { "\(clock(minutes)) h" }
}

/// What the wearer picked on the start sheet.
enum StudioStartChoice {
    case coach
    case compose
    /// The quick path (round-2 plan B.4.3): goals, time and place, then the plan.
    case quick
    case system(StudioSystem)
    /// Text of a plan to import, read on the device from a photo, a PDF or pasted.
    case importText(String)
    case strength, walk, run
}

/// A goal's name, symbol and colour, shared by the goal stack, the grid and the audit.
enum StudioGoalText {
    static func title(_ goal: StudioGoal) -> String {
        switch goal.kind {
        case .race:
            if let m = goal.multisport { return StudioMultisportText.name(m.format) }
            if let d = goal.distanceM { return String(localized: "Race over \(distance(d))") }
            return String(localized: "Race")
        case .endurance:
            // The sport alone, as on its tile ("Cycling"): short enough for one line in the stack.
            return goal.family.map(StudioKind.name) ?? String(localized: "More endurance")
        case .strength: return String(localized: "Get stronger")
        case .muscle: return String(localized: "Build muscle")
        case .weightLoss: return String(localized: "Lose weight")
        case .health: return String(localized: "Stay healthy")
        case .mobility: return String(localized: "Move better")
        case .sport: return goal.sport.map(StudioSportText.name) ?? String(localized: "Fit for my sport")
        case .maintain: return String(localized: "Keep what I have")
        }
    }

    static func symbol(_ goal: StudioGoal) -> String {
        switch goal.kind {
        case .race: return "flag.checkered"
        case .endurance: return goal.family.map(StudioKind.symbol) ?? "figure.run"
        case .strength: return "dumbbell.fill"
        case .muscle: return "figure.strengthtraining.traditional"
        case .weightLoss: return "scalemass.fill"
        case .health: return "heart.fill"
        case .mobility: return "figure.flexibility"
        case .sport: return "sportscourt.fill"
        case .maintain: return "equal.circle.fill"
        }
    }

    /// The title of a picker tile: an endurance tile names its sport ("Cycling"), the others their goal.
    static func tileTitle(_ tile: StudioGoal.Tile) -> String {
        if tile.isMultisport { return StudioMultisportText.tile }
        if let family = tile.family { return StudioKind.name(family) }
        return title(StudioGoal(kind: tile.kind))
    }

    /// The photo of a picker tile: running and cycling each their own.
    static func photo(_ tile: StudioGoal.Tile) -> String {
        if tile.isMultisport { return "studioPhoto_quick" }
        if tile.kind == .race { return "studioPhoto_race" }
        switch tile.family {
        case .swimming?: return "goalPhoto_swim"
        case .running?: return "trainingPlanRunFemale"
        case .cycling?: return "goalPhoto_ride"
        default: return photo(tile.kind)
        }
    }

    /// A goal's photo: its sport where it has one, else its kind's.
    static func photo(_ goal: StudioGoal) -> String {
        if goal.kind == .sport, let sport = goal.sport, sport != .football {
            return "studioPhoto_quick"
        }
        switch goal.family {
        case .running?: return "goalPhoto_run"
        case .cycling?: return "goalPhoto_ride"
        case .swimming?: return "goalPhoto_swim"
        case .walking?: return "trainingPlanWalk"
        case .hiking?: return "goalPhoto_fitness"
        default: return photo(goal.kind)
        }
    }

    static func photo(_ kind: StudioGoal.Kind) -> String {
        switch kind {
        case .strength: return "goalPhoto_strength"
        case .muscle: return "dietGoal_recomp_m"
        case .race: return "goalPhoto_run"
        case .endurance: return "trainingPlanRunFemale"
        case .weightLoss: return "goalPhoto_daily"
        case .health: return "trainingPlanWalk"
        case .mobility: return "studioPhoto_mobility"
        case .sport: return "studioPhoto_sport"
        case .maintain: return "goalPhoto_habits"
        }
    }

    static func tint(_ goal: StudioGoal) -> StudioTint {
        switch goal.kind {
        case .race, .endurance: return StudioKind.tint(goal.family ?? .running)
        case .strength, .muscle, .maintain: return StudioKind.tint(.strength)
        case .weightLoss: return .food
        case .health: return .charge
        case .mobility: return StudioKind.tint(.mobility)
        case .sport: return StudioKind.tint(.other)
        }
    }

    static func distance(_ meters: Double) -> String {
        switch meters {
        case 42_000...42_300: return String(localized: "marathon distance")
        case 21_000...21_200: return String(localized: "half marathon distance")
        default:
            return StudioUnitText.kilometers(meters / 1000, maxFraction: 1)
        }
    }

    /// Coverage in a word: what share of what the goal could use this way of training gives it.
    static func coverageWord(_ coverage: Double) -> String {
        switch coverage {
        case 0.9...: return String(localized: "Full")
        case 0.65..<0.9: return String(localized: "Most")
        case 0.35..<0.65: return String(localized: "Some")
        default: return String(localized: "Held")
        }
    }
}

/// Words for triathlon and duathlon (`StudioMultisport`).
enum StudioMultisportText {
    static var tile: String { String(localized: "Triathlon or duathlon") }

    static func name(_ f: StudioMultisport.Format) -> String {
        switch f {
        case .triSprint: return String(localized: "Sprint triathlon")
        case .triOlympic: return String(localized: "Olympic triathlon")
        case .triHalf: return String(localized: "Half distance triathlon")
        case .triFull: return String(localized: "Full distance triathlon")
        case .duSprint: return String(localized: "Sprint duathlon")
        case .duStandard: return String(localized: "Standard duathlon")
        }
    }

    /// The race's legs in order: "Swimming 1.5 km · Cycling 40 km · Running 10 km".
    static func legs(_ f: StudioMultisport.Format) -> String {
        f.legs.map { "\(StudioKind.name($0.family)) \(StudioUnitText.metricDistance($0.distanceM, maxFraction: 1))" }
            .joined(separator: " · ")
    }

    /// How the week's hours divide: "Swimming 20 % · Cycling 45 % · Running 35 %".
    static func shares(_ m: StudioMultisport) -> String {
        m.format.families.map { family in
            "\(StudioKind.name(family)) \((m.shares[family] ?? 0).formatted(.percent.precision(.fractionLength(0))))"
        }.joined(separator: " · ")
    }

    static var openWaterNote: String {
        String(localized: "From the middle of the plan the long swim moves outdoors. Never swim alone in open water.")
    }
}

enum StudioStrategyText {
    static func name(_ kind: StudioStrategy.Kind) -> String {
        switch kind {
        case .primaryFirst: return String(localized: "Goal 1 first")
        case .balanced: return String(localized: "Balanced")
        case .minimal: return String(localized: "studio.strategy.minimal", defaultValue: "Short on time")
        }
    }

    /// Weekly minutes as hours, one decimal at most.
    static func hours(_ minutes: Int) -> String {
        (Double(minutes) / 60).formatted(.number.precision(.fractionLength(0...1)).locale(AppLanguage.activeLocale)) + " h"
    }

    /// A length as people say it: minutes up to an hour and a half ("45 min"), hours past it ("2,5 h"), so a short
    /// session never reads as "0,3 h".
    static func duration(_ minutes: Int) -> String {
        minutes < 90 ? String(localized: "\(minutes) min") : hours(minutes)
    }

    /// The reason under the way's photo, where the week's time already stands as a figure: without the hours, and
    /// with the leading goal said by name.
    static func heroReason(_ candidate: StudioCandidate, leading: String?) -> String? {
        if PlanSolver.coversEveryGoal(candidate) {
            return String(localized: "Every goal gets most of what it needs.")
        }
        if candidate.strategy == .primaryFirst, candidate.outlooks.count > 1, let leading {
            return String(localized: "\(leading) gets the most; the others keep going.")
        }
        return nil
    }
}

/// What a plan does to AgeLess, in words (round-2 plan C.P2.2). The years always say "by the numbers": AgeLess is a
/// model, not a promise.
enum StudioAgeLessText {
    static func number(_ years: Double) -> String {
        abs(years).formatted(.number.precision(.fractionLength(1)).locale(AppLanguage.activeLocale))
    }

    /// One strategy's cell.
    static func cell(_ gain: StudioAgeLess.Gain) -> String {
        if gain.isAboutTheSame { return String(localized: "About the same") }
        return gain.years < 0 ? String(localized: "\(number(gain.years)) years younger")
                              : String(localized: "Less than now")
    }

    /// The plan page's line.
    static func headline(_ gain: StudioAgeLess.Gain) -> String {
        if gain.isAboutTheSame {
            return String(localized: "If you train like this, AgeLess stays about the same by the numbers.")
        }
        return gain.years < 0
            ? String(localized: "If you train like this: AgeLess about \(number(gain.years)) years younger by the numbers.")
            : String(localized: "Your current training counts for more in AgeLess than this plan.")
    }

    static func basis(_ gain: StudioAgeLess.Gain) -> String {
        switch gain.level {
        case .measured: return String(localized: "From your own AgeLess.")
        case .yours: return String(localized: "From your answers.")
        case .typical: return String(localized: "For people your age who already do the recommended amount.")
        }
    }

    /// The line under the basis: how far the wearer is from an AgeLess of their own (round-2 plan C.P2.4).
    static func countdown(_ c: StudioAgeLess.Countdown) -> String {
        switch c {
        case .nights(let n): return String(localized: "Your own AgeLess in \(n) nights.")
        case .needs(let parts):
            let names = parts.map { HealthspanComponentText.name($0).lowercased() }
            return String(localized: "Your own AgeLess needs \(names.formatted(.list(type: .and))) first.")
        case .settling: return String(localized: "Your AgeLess is still settling until it has half a year of data.")
        }
    }

    /// The detailed mode's numbers behind the line.
    static func minutes(_ gain: StudioAgeLess.Gain) -> String {
        func m(_ v: Double) -> Int { Int(v.rounded()) }
        return String(localized: "Moderate \(m(gain.before.zone13)) → \(m(gain.after.zone13)) min, hard \(m(gain.before.zone45)) → \(m(gain.after.zone45)) min, strength \(m(gain.before.strength)) → \(m(gain.after.strength)) min a week.")
    }

    static var footnote: String {
        String(localized: "By the numbers, if this were your usual week for half a year. Only your training minutes change; sleep, steps and fitness stay as they are.")
    }
}

/// A plan's title as the wearer reads it. The engine names a plan after its first two goals in English
/// (`PlanSolver.title`); while the title is still that name, it is read in the wearer's language from the same goals.
/// A title the wearer or the coach gave stays as written.
enum StudioPlanText {
    static func title(_ plan: StudioPlan) -> String {
        if let first = plan.firstSteps {
            return first.stage == .workout ? StudioFirstText.planWorkout : StudioFirstText.planWeeks
        }
        guard plan.title == PlanSolver.title(plan.goals) else { return plan.title }
        let names = plan.goals.goals.prefix(2).map(name)
        return names.isEmpty ? String(localized: "Training plan") : names.formatted(.list(type: .and))
    }

    /// A goal's short name in a plan title, the same words `PlanSolver.name` uses, in the wearer's language.
    private static func name(_ goal: StudioGoal) -> String {
        switch goal.kind {
        case .race:
            if let m = goal.multisport { return StudioMultisportText.name(m.format) }
            guard let d = goal.distanceM else { return String(localized: "studio.title.race", defaultValue: "Race") }
            if PlanSolver.marathonDistance.contains(d) { return String(localized: "Marathon") }
            if PlanSolver.halfMarathonDistance.contains(d) { return String(localized: "Half marathon") }
            return String(localized: "\(Int((d / 1000).rounded())) km race")
        case .strength: return String(localized: "studio.title.strength", defaultValue: "Strength")
        case .muscle: return String(localized: "studio.title.muscle", defaultValue: "Muscle")
        case .endurance: return String(localized: "studio.title.endurance", defaultValue: "Endurance")
        case .weightLoss: return String(localized: "Weight loss")
        case .health: return String(localized: "studio.title.health", defaultValue: "Health")
        case .mobility: return String(localized: "studio.family.mobility", defaultValue: "Mobility")
        case .sport: return String(localized: "studio.title.sport", defaultValue: "Sport")
        case .maintain: return String(localized: "studio.title.maintain", defaultValue: "Maintain")
        }
    }
}

enum StudioSetText {
    static func kind(_ kind: StudioSet.Kind) -> String {
        switch kind {
        case .warmup: return String(localized: "Warm-up")
        case .working: return String(localized: "Working")
        case .top: return String(localized: "Top set")
        case .backoff: return String(localized: "Back-off")
        case .amrap: return String(localized: "As many as you can")
        }
    }

    static func reps(_ set: StudioSet) -> String {
        switch (set.repsMin, set.repsMax) {
        case let (lo?, hi?) where lo != hi: return "\(lo)–\(hi)"
        case let (lo?, _): return "\(lo)"
        case let (nil, hi?): return "\(hi)"
        default: return set.durationS.map { StudioStepText.length(.seconds($0)) } ?? "–"
        }
    }

    static func reserve(_ rir: Double, detailed: Bool) -> String {
        let n = Int(rir.rounded())
        return detailed ? String(localized: "RIR \(n)") : String(localized: "\(n) in the tank")
    }
}

enum StudioStrengthText {
    static func style(_ s: StudioStrengthStyle) -> String {
        switch s {
        case .mixed: String(localized: "Mixed")
        case .freeWeights: String(localized: "Free weights")
        case .machines: String(localized: "Machines")
        case .bodyweight: String(localized: "Body weight")
        }
    }

    static func styleCaption(_ s: StudioStrengthStyle) -> String {
        switch s {
        case .mixed: String(localized: "Main lifts with a barbell or dumbbells, the extras on machines and cables.")
        case .freeWeights: String(localized: "Barbell and dumbbells first; machines only where nothing else fits.")
        case .machines: String(localized: "Machines and cables first: guided, quick to set up, easy to load in small steps.")
        case .bodyweight: String(localized: "Your own body first; harder variations and more repetitions instead of more weight.")
        }
    }

    static func length(_ l: StudioSessionLength) -> String {
        switch l {
        case .short: String(localized: "Short")
        case .standard: String(localized: "Standard")
        case .long: String(localized: "Long")
        }
    }

    static func supersets(_ u: StudioSupersetUse) -> String {
        switch u {
        case .never: String(localized: "Never")
        case .whenShort: String(localized: "When time is short")
        case .often: String(localized: "Often")
        }
    }

    static func rotation(_ r: StudioRotation) -> String {
        switch r {
        case .keep: String(localized: "Keep them")
        case .accessories: String(localized: "Change the extras")
        case .accessoriesAndVariants: String(localized: "Change extras and variations")
        }
    }

    static func reason(_ r: StudioExerciseReason) -> String {
        switch r {
        case .mainLift: String(localized: "Main lift")
        case .goalLift: String(localized: "Your goal lift")
        case .focus(let region): String(localized: "Extra work for \(StudioRegionText.name(region))")
        case .spares(let part): String(localized: "Gentler on your \(TrainingFlagshipText.part(part))")
        case .chosen: String(localized: "Your choice")
        case .style: String(localized: "Fits how you like to train")
        case .rotated: String(localized: "New this block")
        case .pairedForTime: String(localized: "Paired to fit your time")
        case .programme(let id): String(localized: "Part of \(StudioProgrammes.programme(id)?.name ?? id)")
        case .supportsMainLifts: String(localized: "Supports the main lifts")
        case .sport(let raw): StudioSportText.support(StudioGoal.Sport(rawValue: raw))
        }
    }

    static func variant(_ v: StudioLiftVariant) -> String {
        switch v {
        case .paused: String(localized: "Paused: hold 2 seconds at the bottom")
        case .slowLowering: String(localized: "Slow lowering: 4 seconds down")
        case .deficit: String(localized: "Deficit: stand on a low plate")
        }
    }
}

/// What a swap asks: the replacement, where it applies and whether the old exercise may come back.
struct StudioSwapChoice {
    let exerciseId: String
    let scope: StudioSwap.Scope
    let neverAgain: Bool
}

/// Day strings of the Studio ("yyyy-MM-dd", UTC Gregorian like `StudioDay`) as the board shows them.
enum StudioDateText {
    private static func date(_ day: String) -> Date? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: day)
    }

    private static func format(_ day: String, _ template: String) -> String {
        guard let date = date(day) else { return day }
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = AppLanguage.activeLocale
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: date)
    }

    /// A day key as a local date (midnight where the wearer is), for date pickers.
    static func localDate(_ day: String) -> Date? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: day)
    }

    static func weekday(_ day: String) -> String { format(day, "EEE") }
    static func dayOfMonth(_ day: String) -> String { format(day, "d MMM") }
    /// Day and month in digits ("14.12." in German), for the board's narrow day column.
    static func numericDay(_ day: String) -> String { format(day, "dM") }
    static func range(_ first: String, _ last: String) -> String { "\(format(first, "d MMM")) – \(format(last, "d MMM"))" }
}

enum StudioWeekdayText {
    /// The wearer's calendar in the app language, so the names follow the language picked in NOOP, not the device's.
    private static var calendar: Calendar {
        var c = Calendar.current
        c.locale = AppLanguage.activeLocale
        return c
    }

    static func name(_ weekday: TrainingWeekday) -> String {
        // Calendar weekday numbers start at Sunday = 1; TrainingWeekday at Monday = 1.
        let symbols = calendar.weekdaySymbols
        let index = weekday == .sunday ? 0 : weekday.rawValue
        return symbols.indices.contains(index) ? symbols[index] : "\(weekday)"
    }

    /// The short name ("Mo", "Mon") for narrow columns.
    static func short(_ weekday: TrainingWeekday) -> String {
        let symbols = calendar.shortWeekdaySymbols
        let index = weekday == .sunday ? 0 : weekday.rawValue
        return symbols.indices.contains(index) ? symbols[index] : "\(weekday)"
    }
}

/// The Studio's unit words in one place. Apple formats them with Foundation's measurement and duration styles; the
/// Android core runs on swift-corelibs-foundation, which has neither `Measurement.formatted` nor
/// `DateComponentsFormatter`, so there the same words are spelled from the catalogue, following the wearer's body
/// and distance units as the Apple `.personWeight` and `.road` usages follow the locale.
enum StudioUnitText {
    /// A body weight or a lift in the wearer's body units, no decimals ("82 kg", "181 lb").
    static func bodyWeight(_ kg: Double) -> String {
        #if os(Android) || os(Linux)
        if UnitPrefs.bodySystem == .imperial { return String(localized: "\(number(kg * 2.204_622_6, maxFraction: 0)) lb") }
        return String(localized: "\(number(kg, maxFraction: 0)) kg")
        #else
        Measurement(value: kg, unit: UnitMass.kilograms)
            .formatted(.measurement(width: .abbreviated, usage: .personWeight,
                                    numberFormatStyle: .number.precision(.fractionLength(0))))
        #endif
    }

    /// Kilograms as given (a suggested load), with the locale's default decimals.
    static func kilograms(_ kg: Double) -> String {
        #if os(Android) || os(Linux)
        String(localized: "\(number(kg, maxFraction: 2)) kg")
        #else
        Measurement(value: kg, unit: UnitMass.kilograms).formatted(.measurement(width: .abbreviated, usage: .asProvided))
        #endif
    }

    /// Metres below a kilometre, kilometres from there, as given ("400 m", "5 km").
    static func metricDistance(_ meters: Double, maxFraction: Int) -> String {
        if meters >= 1000 { return kilometers(meters / 1000, maxFraction: maxFraction) }
        #if os(Android) || os(Linux)
        return String(localized: "\(Int(meters.rounded())) m")
        #else
        return Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                    numberFormatStyle: .number.precision(.fractionLength(0...maxFraction))))
        #endif
    }

    /// Kilometres as given, up to `maxFraction` decimals.
    static func kilometers(_ km: Double, maxFraction: Int) -> String {
        #if os(Android) || os(Linux)
        String(localized: "\(number(km, maxFraction: maxFraction)) km")
        #else
        Measurement(value: km, unit: UnitLength.kilometers)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                    numberFormatStyle: .number.precision(.fractionLength(0...maxFraction))))
        #endif
    }

    /// A distance left on the road, in the wearer's distance units.
    static func road(_ meters: Double) -> String {
        #if os(Android) || os(Linux)
        let imperial = UnitSystem(rawValue: UserDefaults.standard.string(forKey: UnitPrefs.distanceSystemKey) ?? "")
            ?? UnitPrefs.bodySystem
        if imperial == .imperial {
            let miles = meters / 1609.344
            return miles < 0.1 ? String(localized: "\(Int((meters * 3.280_84).rounded())) ft")
                               : String(localized: "\(number(miles, maxFraction: 1)) mi")
        }
        return meters < 1000 ? String(localized: "\(Int(meters.rounded())) m")
                             : String(localized: "\(number(meters / 1000, maxFraction: 1)) km")
        #else
        Measurement(value: meters, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
        #endif
    }

    /// Hours and minutes, abbreviated ("7h 10m", "25m").
    static func hoursMinutes(seconds: Double) -> String {
        #if os(Android) || os(Linux)
        let total = max(0, Int(seconds.rounded())) / 60
        let h = total / 60, m = total % 60
        if h == 0 { return String(localized: "\(m)m") }
        return m == 0 ? String(localized: "\(h)h") : String(localized: "\(h)h \(m)m")
        #else
        let f = DateComponentsFormatter()
        f.allowedUnits = [.hour, .minute]
        f.unitsStyle = .abbreviated
        return f.string(from: seconds) ?? ""
        #endif
    }

    /// Whole days, written out ("23 days").
    static func days(_ days: Int) -> String {
        #if os(Android) || os(Linux)
        String(localized: "\(days) days")
        #else
        let f = DateComponentsFormatter()
        f.allowedUnits = [.day]
        f.unitsStyle = .full
        return f.string(from: Double(days) * 86_400) ?? "\(days)"
        #endif
    }

    #if os(Android) || os(Linux)
    private static func number(_ value: Double, maxFraction: Int) -> String {
        let f = NumberFormatter()
        f.locale = AppLanguage.activeLocale
        f.numberStyle = .decimal
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = maxFraction
        return f.string(from: NSNumber(value: value)) ?? "\(value)"
    }
    #endif
}
