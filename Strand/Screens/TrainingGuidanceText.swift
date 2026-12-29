import Foundation
import StrandAnalytics
import StrandCore

/// The words of Training Load phase 2 (docs/fork/TRAINING_LOAD_PLAN.md §8), one place for Today, the Training tab,
/// Training Load and the morning notification, so the same advice always reads the same (Q5). Plain everyday
/// words, no method names (Q2).
enum TrainingGuidanceText {
    static func title(_ stance: AdviceStance) -> String {
        switch stance {
        case .push: return String(localized: "Push today")
        case .steady: return String(localized: "Steady today")
        case .easy: return String(localized: "Easy today")
        case .rest: return String(localized: "Rest today")
        }
    }

    static func symbol(_ stance: AdviceStance) -> String {
        switch stance {
        case .push: return "flame.fill"
        case .steady: return "figure.walk"
        case .easy: return "leaf.fill"
        case .rest: return "bed.double.fill"
        }
    }

    /// The advice as one sentence saying what to do today (owner 2026-11-28: one word such as "Easy" said too little).
    /// Where the reason names the lane, the headline does too, so "Easy" on a cardio-heavy week reads "Strength rather
    /// than cardio today". Shared with the Android core, so both apps say the same in every language.
    static func headline(_ advice: MorningAdviceReading) -> String {
        if advice.state == .waitingForNight { return String(localized: "Last night isn't in yet") }
        switch advice.reason {
        case .safety: return String(localized: "Rest today and have it checked")
        case .illness, .strainedRecovery: return String(localized: "Recover today")
        case .lowCharge, .feltTired, .bothWellAbove: return String(localized: "Take it easy today")
        case .cardioWellAbove: return String(localized: "Strength rather than cardio today")
        case .strengthWellAbove: return String(localized: "Cardio rather than strength today")
        case .planned: return String(localized: "Your plan fits today")
        case .plannedShorter: return String(localized: "Your plan fits, a little shorter")
        case .behindGoal: return String(localized: "A longer session fits today")
        // Said to someone with a plan and to someone without one; a finished day is only described.
        case .steady: return advice.state == .done ? String(localized: "A normal training day")
                                                   : String(localized: "Train as usual today")
        case .noNight:
            switch advice.stance {
            case .push: return String(localized: "A longer session fits today")
            case .steady: return String(localized: "A normal training day")
            case .easy: return String(localized: "Take it easy today")
            case .rest: return String(localized: "Recover today")
            }
        }
    }

    /// Why, in everyday words: what the body or the week shows, and what today's choice does about it. Written the
    /// way a coach would say it (owner 2026-11-28), no method names, no figures.
    static func reason(_ advice: MorningAdviceReading) -> String {
        switch advice.state {
        case .waitingForNight: return String(localized: "Your advice follows as soon as your night and your Charge are in.")
        case .done, .ready: break
        }
        switch advice.reason {
        case .safety:
            // The note below says what was reported and what happens next; this only says where (one statement once).
            return String(localized: "A rest day is planned for today. The note below says what happens next.")
        case .illness:
            // An observation, not a diagnosis (Forge round 2026-12-17, item 10): what moved and what it often goes with.
            return String(localized: "Your night values moved away from your usual. That often goes together with your body fighting something, so rest helps you more today than training.")
        case .strainedRecovery:
            return String(localized: "You trained a lot more than usual and your body hasn't caught up. A rest day gives it the time.")
        case .lowCharge:
            return String(localized: "Your body hasn't fully recovered yet. A walk does you good, the hard session can wait until tomorrow.")
        case .feltTired:
            return String(localized: "You said you feel tired. An easier day gives you time to recover.")
        case .strengthWellAbove:
            return String(localized: "Your muscles have already had a lot to do this week. An easy round of cardio keeps you moving and gives them time.")
        case .cardioWellAbove:
            return String(localized: "You have already done a lot more cardio than usual this week. Strength works well today without overloading you.")
        case .bothWellAbove:
            return String(localized: "You trained a lot more than usual this week. A quiet day now keeps you in balance.")
        case .planned: return String(localized: "You are recovered enough for what you set out to do.")
        case .plannedShorter:
            return String(localized: "You are only partly recovered. Do your session, just a little shorter or lighter.")
        case .behindGoal:
            return String(localized: "You are well recovered and behind your goal this week. Today is the easiest day to catch up.")
        case .steady: return String(localized: "Nothing speaks against training as planned.")
        case .noNight: return String(localized: "No night was measured last night, so this advice reads your week only.")
        }
    }

    /// Whether the headline alone says it all: on an ordinary day the reason only repeats it. A planned session, a
    /// shorter one or a missing night keep their reason.
    static func saysItAll(_ advice: MorningAdviceReading) -> Bool { advice.reason == .steady && advice.state == .ready }

    /// The line under the day's advice that says what it stands on (Forge round 2026-12-17, item 9): the nights
    /// measured in the baseline window (`TodaySnapshot.basisNights`). The state line above the advice already
    /// dates a carried score. Nil without a single night.
    static func basisLine(nights: Int, lastNight: TodaySnapshot.LastNight?) -> String? {
        guard nights > 0 else { return nil }
        switch lastNight {
        case .measured:
            return nights == 1 ? String(localized: "Based on 1 night, last night measured.")
                : String(localized: "Based on \(nights) nights, last night measured.")
        case .carried, nil:
            return nights == 1 ? String(localized: "Based on 1 night.") : String(localized: "Based on \(nights) nights.")
        }
    }

    /// The key of one piece of advice, so words written for it (the coach's) are shown only while it still holds.
    static func adviceKey(_ advice: MorningAdviceReading) -> String {
        "\(advice.stance.rawValue)|\(advice.reason.rawValue)|\(advice.state == .waitingForNight ? "waiting" : "ready")"
    }

    static func easierFits(_ title: String) -> String {
        String(localized: "An easier session fits today better than \(title).")
    }
    static let moveToTomorrow = String(localized: "Move to tomorrow")
    static let doneLine = String(localized: "Done for today. The advice holds for the rest of the day.")
    static let ateTooLittle = String(localized: "You ate well under your plan this week. Eat enough before you train hard.")
    static let overline = String(localized: "Today's advice")

    static func offer(_ offer: TrainingOffer) -> String {
        switch offer {
        case .planned(let title): return title
        case .cardio(let sport, let minutes):
            // The sport arrives as its stored name; the one sport-name resolver translates it (a bare
            // "Running" key is the state word "Läuft", so a direct catalogue lookup read wrong).
            let name = WorkoutSource.localizedDisplaySport(sport)
            return String(localized: "\(minutes) min \(name)")
        case .strength(let group, let sets): return String(localized: "Strength for \(muscleGroup(group)): \(sets) hard sets")
        case .easyMovement: return String(localized: "Easy walk or stretching")
        case .startWalk(let minutes): return String(localized: "\(minutes) min brisk walk")
        }
    }

    static func offerSymbol(_ offer: TrainingOffer) -> String {
        switch offer {
        case .planned: return "calendar"
        case .cardio: return "heart.fill"
        case .strength: return "dumbbell.fill"
        case .easyMovement: return "figure.cooldown"
        case .startWalk: return "figure.walk"
        }
    }

    static func muscleGroup(_ raw: String) -> String {
        switch raw {
        case "abdominals": return String(localized: "Abs")
        case "shoulders": return String(localized: "Shoulders")
        case "biceps": return String(localized: "Biceps")
        case "triceps": return String(localized: "Triceps")
        case "forearms": return String(localized: "Forearms")
        case "quadriceps": return String(localized: "Quads")
        case "hamstrings": return String(localized: "Hamstrings")
        case "calves": return String(localized: "Calves")
        case "glutes": return String(localized: "Glutes")
        case "abductors": return String(localized: "Abductors")
        case "adductors": return String(localized: "Adductors")
        case "lats": return String(localized: "Lats")
        case "upper_back": return String(localized: "Upper back")
        case "traps": return String(localized: "Traps")
        case "lower_back": return String(localized: "Lower back")
        case "chest": return String(localized: "Chest")
        case "neck": return String(localized: "Neck")
        case "full_body": return String(localized: "Full body")
        default: return raw
        }
    }

    // MARK: Enough

    static let enoughTitle = String(localized: "Enough this week?")
    static var activeMinutesLabel: String { String(localized: "Active minutes") }
    static var strengthDaysLabel: String { String(localized: "Strength days") }

    static func minutesLine(_ week: EnoughWeek) -> String {
        String(localized: "\(week.equivalentMinutes) of \(week.target.minutesLow) active minutes")
    }

    static func strengthLine(_ week: EnoughWeek) -> String {
        String(localized: "\(week.strengthDays) of \(week.target.strengthDaysLow) strength days")
    }

    static func everydayLine(_ week: EnoughWeek) -> String? {
        week.everydayMinutes > 0 ? String(localized: "\(week.everydayMinutes) of them from everyday movement") : nil
    }

    static func ratedLine(_ week: EnoughWeek) -> String? {
        week.ratedMinutes > 0 ? String(localized: "\(week.ratedMinutes) of them counted by your rating") : nil
    }

    static let enoughCaption = String(localized: "Minutes count from 40 % of your heart-rate range, measured against your own heart, so the same rule holds for every body. Vigorous minutes count double. The targets are for adults and are not adjusted for pregnancy.")
    static let balanceHint = String(localized: "From 65, the WHO also recommends balance and strength work on three days a week.")
    static let carried = String(localized: "You reached your minutes in three of the last four weeks.")

    // MARK: Weekly goal sheet (design round 2026-12-02)

    /// Where this week's target comes from, in one sentence, so the card's figures are never unexplained.
    static func targetSource(_ target: EnoughTarget, focus: TrainingFocus) -> String {
        if target.fromOwnGoal { return String(localized: "This is your own weekly goal.") }
        switch focus {
        case .loseWeight:
            return String(localized: "Higher than the WHO recommendation, because your focus is losing weight.")
        case .strength:
            return String(localized: "The WHO recommendation for adults. With a strength focus a third strength day counts as well.")
        case .fitness, .health:
            return String(localized: "The WHO recommendation for adults.")
        }
    }
    static var weeklyGoalTitle: String { String(localized: "Weekly goal") }
    /// The last seven days' training against the wearer's usual, in words: what the percent beside a verdict used
    /// to say alone.
    static func loadChange(_ percent: Double) -> String {
        let n = Int(abs(percent).rounded())
        if percent >= 15 { return String(localized: "Last seven days: \(n) % more training than usual") }
        if percent <= -15 { return String(localized: "Last seven days: \(n) % less training than usual") }
        return String(localized: "Last seven days: about as much training as usual")
    }
    static var ownGoalShort: String { String(localized: "Your goal") }
    static var recommendedShort: String { String(localized: "Recommended") }
    static var ownGoalToggle: String { String(localized: "Set my own goal") }
    static var ownGoalCaption: String {
        String(localized: "Your own goal replaces the recommendation in this card. Your focus still guides the advice.")
    }
    static func ownMinutes(_ m: Int) -> String { String(localized: "Active minutes a week: \(m)") }
    static func ownStrengthDays(_ d: Int) -> String { String(localized: "Strength days a week: \(d)") }
    static var done: String { String(localized: "Done") }

    // MARK: The verdict against the goal

    static func note(_ note: LaneGoalNote) -> String {
        switch note {
        case .carriesWeightLoss: return String(localized: "Carries your weight loss")
        case .strengthHeld: return String(localized: "Your strength is holding up")
        case .meetsGuideline: return String(localized: "Meets the guideline")
        case .goalTooNew: return String(localized: "Your goal is new: this is only described for two weeks.")
        case .paused: return String(localized: "Your goal is paused, so the verdict rests.")
        case .checkLoadOrDeficit:
            return String(localized: "Strength is falling fast while your weight drops fast. Look at your training load or your deficit.")
        }
    }

    static let ateOverPlan = String(localized: "Your weight has stalled while your complete food days were over plan. That is the food, not the cardio.")
    static let proteinLow = String(localized: "Protein was under 80 % of your goal on your complete food days, a possible reason for the strength.")

    // MARK: Settings

    static func focus(_ focus: TrainingFocus?) -> String {
        switch focus {
        case nil: return String(localized: "Automatic")
        case .loseWeight: return String(localized: "Lose weight")
        case .fitness: return String(localized: "Fitness")
        case .strength: return String(localized: "Strength")
        case .health: return String(localized: "Health")
        }
    }

    static let focusTitle = String(localized: "Focus")
    static let focusCaption = String(localized: "Training Load judges your training against this. Automatic reads your diet plan and your goals.")
    static let pulseTitle = String(localized: "My pulse doesn't show my effort")
    static let pulseCaption = String(localized: "For example with medication that slows the heart, or a pacemaker. Minutes then count by duration and your rating.")
    static let morningTitle = String(localized: "Morning advice")
    static let morningCaption = String(localized: "One notification in the morning with today's advice. None while the coach's morning brief is on.")
    static let labTitle = String(localized: "New fitness markers")
    static let labCaption = String(localized: "Three markers from your walks and runs. They only inform you until they have passed their check.")

    // MARK: Lab

    static func instrumentTitle(_ kind: String) -> String {
        switch kind {
        case "cadence": return String(localized: "Pulse at your usual walking pace")
        case "recovery": return String(localized: "Pulse drop after hard sessions")
        default: return String(localized: "Pulse at your usual pace on flat ground")
        }
    }

    static func direction(_ d: InstrumentDirection) -> String {
        switch d {
        case .improving: return String(localized: "Getting better")
        case .worsening: return String(localized: "Getting worse")
        case .unclear: return String(localized: "No clear direction")
        case .unknown: return String(localized: "Not enough sessions yet")
        }
    }

    static func check(passes: Bool, pairs: Int?) -> String {
        if passes { return String(localized: "Check passed") }
        return String(localized: "Check: \(pairs ?? 0) of 8 weekly comparisons so far")
    }

    static let everydayFitness = String(localized: "Losing weight lowers this pulse too. That is real everyday fitness, not VO₂max.")
}
