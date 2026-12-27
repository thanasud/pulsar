import Foundation
import StrandTraining

/// The words and symbols of the guided way and the board (strength planner, 2026-12-07). Short, everyday words, no
/// method names; the reasons on the cards say what an exercise is for, not how it was picked.
enum PlanBoardText {

    // MARK: Cards

    static func title(_ card: PlanIntake.Card) -> String {
        switch card {
        case .goal: return String(localized: "What are you training for?")
        case .week: return String(localized: "How much time do you have?")
        case .place: return String(localized: "Where do you train?")
        case .body: return String(localized: "Your body")
        case .health: return String(localized: "Two quick health questions")
        case .nutrition: return String(localized: "And your eating?")
        }
    }

    static func line(_ card: PlanIntake.Card) -> String {
        switch card {
        case .goal: return String(localized: "Pick what matters most. You can change it any time.")
        case .week: return String(localized: "A plan you can keep beats a plan that looks good.")
        case .place: return String(localized: "Your plan only uses what you have there.")
        case .body: return String(localized: "Tap what should grow and anything that hurts.")
        case .health: return String(localized: "Asked once, so the plan knows when to hold back.")
        case .nutrition: return String(localized: "Set your daily calories to match. Optional.")
        }
    }

    static func symbol(_ card: PlanIntake.Card) -> String {
        switch card {
        case .goal: return "target"
        case .week: return "calendar"
        case .place: return "mappin.and.ellipse"
        case .body: return "figure.arms.open"
        case .health: return "heart.text.square"
        case .nutrition: return "fork.knife"
        }
    }

    static func symbol(_ goal: PlanIntent.Goal) -> String {
        switch goal {
        case .stronger: return "dumbbell.fill"
        case .muscle: return "figure.strengthtraining.traditional"
        case .healthy: return "heart.fill"
        case .sport: return "figure.run"
        case .everyday: return "figure.walk"
        }
    }

    static func symbol(_ place: PlanIntent.Place) -> String {
        switch place {
        case .gym: return "building.2.fill"
        case .home: return "house.fill"
        case .outside: return "tree.fill"
        }
    }

    /// The place as a tile or chip label: the sentence words ("im Studio") with a capital first letter.
    static func placeTitle(_ place: PlanIntent.Place) -> String {
        let words = PlanIntentText.place(place)
        return words.prefix(1).uppercased(with: AppLanguage.activeLocale) + words.dropFirst()
    }

    static func placeCaption(_ place: PlanIntent.Place) -> String {
        switch place {
        case .gym: return String(localized: "Everything a gym has")
        case .home: return String(localized: "Body weight, dumbbells and bands, or what you saved for home")
        case .outside: return String(localized: "Body weight and a bar, or what you saved for away")
        }
    }

    // A plain key on purpose: Android's core reads no plural variations from the catalogue.
    static func daysAWeek(_ n: Int) -> String { String(localized: "\(n) training days a week") }
    static func minutesEach(_ n: Int) -> String { String(localized: "About \(n) min each") }
    static func minutes(_ n: Int) -> String { String(localized: "\(n) min") }

    static var growPrompt: String { String(localized: "What should grow?") }
    static var hurtPrompt: String { String(localized: "Does anything hurt?") }
    static var hurtNote: String {
        String(localized: "The plan then uses gentler exercises there. Pain that stays or gets worse should be looked at.")
    }
    static var front: String { String(localized: "Front") }
    // Own keys: plain "Back" is the navigation action and translates to "Zurück".
    static var back: String { String(localized: "body.side.back", defaultValue: "Back") }

    static func region(_ r: TrainingBodyRegion) -> String {
        switch r {
        case .chest: return String(localized: "Chest")
        case .back: return String(localized: "body.region.back", defaultValue: "Back")
        case .shoulders: return String(localized: "Shoulders")
        case .arms: return String(localized: "Arms")
        case .core: return String(localized: "Core")
        case .legs: return String(localized: "Legs")
        case .other: return String(localized: "Other")
        }
    }

    /// A body part the plan spares, in the words the sparing setting uses (`BodyCare`, one list for every planner).
    static func part(_ p: BodyCare.Part) -> String { TrainingFlagshipText.part(p) }

    static func eating(_ g: PlanIntake.EatingGoal) -> String {
        switch g {
        case .lose: return String(localized: "Lose weight")
        case .maintain: return String(localized: "Keep my weight")
        case .gain: return String(localized: "Build up")
        case .recomp: return String(localized: "Less fat, more muscle")
        }
    }

    static func symbol(_ g: PlanIntake.EatingGoal) -> String {
        switch g {
        case .lose: return "arrow.down.right"
        case .maintain: return "equal"
        case .gain: return "arrow.up.right"
        case .recomp: return "arrow.left.arrow.right"
        }
    }

    static var notNow: String { String(localized: "Not now") }
    static var eatingNote: String {
        String(localized: "Your calories and protein are set on the food page from this. Nothing changes until you save.")
    }

    /// A session's name as the plan builder writes it ("Full body A", "Upper B", "Push"), in the wearer's language.
    /// The letter stays; a name the builder does not write (one the wearer typed) is shown as it is.
    static func session(_ title: String) -> String {
        var base = title, letter = ""
        if let last = title.split(separator: " ").last, last.count == 1, title.count > 2 {
            base = String(title.dropLast(2)); letter = " " + last
        }
        let shown: String
        switch base {
        case "Full body": shown = String(localized: "Full body")
        case "Upper": shown = String(localized: "Upper body")
        case "Lower": shown = String(localized: "Lower body")
        case "Push": shown = String(localized: "session.push", defaultValue: "Push")
        case "Pull": shown = String(localized: "session.pull", defaultValue: "Pull")
        case "Legs": shown = String(localized: "Legs")
        default: return title
        }
        return shown + letter
    }

    // MARK: Flow

    static func stepOf(_ n: Int, _ count: Int) -> String { String(localized: "Step \(n) of \(count)") }
    static var next: String { String(localized: "Next") }
    static var showPlan: String { String(localized: "Show my plan") }
    static var backButton: String { String(localized: "Back") }
    static func planSoFar(days: Int, exercises: Int) -> String {
        String(localized: "Your plan: \(days) days, \(exercises) exercises")
    }
    static var boardTitle: String { String(localized: "Your plan") }
    static var saveAndStart: String { String(localized: "Save and follow this plan") }
    static var saveOnly: String { String(localized: "Save for later") }
    static var saveNote: String {
        String(localized: "Saved on its own, a plan rests until you take it up. Everything in it can be edited afterwards.")
    }
    static var noPlan: String {
        String(localized: "No plan could be built from the equipment you have. Add more under Settings, Training.")
    }

    // MARK: Board

    static var myEquipment: String { String(localized: "My equipment") }
    static var bodyLever: String { String(localized: "Body") }
    static func bodyMarked(_ n: Int) -> String { String(localized: "Body, \(n) marked") }
    static func experience(_ e: TrainingExperience) -> String {
        switch e {
        case .beginner: return String(localized: "New to this")
        case .intermediate: return String(localized: "A while")
        case .advanced: return String(localized: "Years")
        }
    }
    static func weeks(_ n: Int) -> String { String(localized: "\(n) weeks") }
    static var noEnd: String { String(localized: "No end") }
    static var whenLever: String { String(localized: "When") }
    static var noDate: String { String(localized: "No date") }

    static func leverTitle(_ lever: PlanIntake.Lever) -> String {
        switch lever {
        case .days, .minutes: return title(.week)
        case .goal: return title(.goal)
        case .place: return title(.place)
        case .body: return title(.body)
        case .experience: return String(localized: "How long you have been training")
        case .emphasis: return String(localized: "Lean towards")
        case .block: return String(localized: "Block")
        case .weightStep: return String(localized: "Weight step")
        case .ifThen: return PlanIntentText.whenTitle
        case .date: return String(localized: "By a date")
        }
    }

    static func symbol(_ lever: PlanIntake.Lever) -> String {
        switch lever {
        case .days: return "calendar"
        case .minutes: return "clock"
        case .goal: return "target"
        case .place: return "mappin.and.ellipse"
        case .body: return "figure.arms.open"
        case .experience: return "chart.line.uptrend.xyaxis"
        case .emphasis: return "scope"
        case .block: return "square.stack.3d.up"
        case .weightStep: return "scalemass"
        case .ifThen: return "calendar.badge.clock"
        case .date: return "flag.checkered"
        }
    }

    static func emphasis(_ e: TrainingEmphasis) -> String {
        switch e {
        case .balanced: return String(localized: "Balanced")
        case .strength: return String(localized: "Strength")
        case .hypertrophy: return String(localized: "Size")
        case .upperBody: return String(localized: "Upper body")
        case .lowerBody: return String(localized: "Lower body")
        }
    }

    static func weightStep(_ kg: Double) -> String {
        let unit = TrainingPreferences.weightUnit
        let shown = unit == .pounds ? kg * 2.20462 : kg
        return String(localized: "Steps of \(shown.formatted(.number.precision(.fractionLength(0...1)))) \(unit.symbol)")
    }

    static func reason(_ r: PlanReason) -> String {
        switch r {
        case .focus(let r): return String(localized: "More for: \(PlanBoardText.region(r))")
        case .spares(let p): return String(localized: "Easy on: \(PlanBoardText.part(p))")
        case .chosen: return String(localized: "Your choice")
        }
    }

    static func symbol(_ r: PlanReason) -> String {
        switch r {
        case .focus: return "arrow.up.forward"
        case .spares: return "bandage"
        case .chosen: return "pin.fill"
        }
    }

    static func sets(_ entry: RoutineExercise) -> String {
        let work = entry.sets.filter { $0.phase == .work }
        guard let first = work.first else { return "" }
        if let low = first.repsMin {
            let reps = first.repsMax.map { $0 == low ? "\(low)" : "\(low)–\($0)" } ?? "\(low)+"
            return String(localized: "\(work.count) × \(reps)")
        }
        if let seconds = first.targetDurationS { return String(localized: "\(work.count) × \(seconds) s") }
        return String(localized: "\(work.count) sets")
    }

    // MARK: Safety (Q67)

    static func note(_ n: PlanNote) -> String {
        switch n {
        case .stopped:
            return String(localized: "You reported warning signs. Please see a doctor before training; the plan waits until you mark them cleared.")
        case .holdingWeights:
            return String(localized: "The weights stay where they are for now. Check with your doctor or midwife before training harder.")
        case .noMaxStrength:
            return String(localized: "No very heavy sets: every set has at least six repetitions.")
        case .clearance:
            return String(localized: "With your health answer, a quick check with a doctor before you start is a good idea.")
        case .legsBeforeKeyRun:
            return String(localized: "A leg day sits in the two days before a key run. Move it after the run if you can; the run plan stays as it is.")
        }
    }

    static func symbol(_ n: PlanNote) -> String {
        switch n {
        case .stopped: return "exclamationmark.triangle.fill"
        case .holdingWeights: return "pause.circle.fill"
        case .noMaxStrength: return "gauge.with.dots.needle.33percent"
        case .clearance: return "stethoscope"
        case .legsBeforeKeyRun: return "figure.run"
        }
    }

    static var swapTitle: String { String(localized: "Swap exercise") }
    static var swapHint: String { String(localized: "Shows other exercises for this movement") }
    static var keepNote: String { String(localized: "Tap it to keep it, even when you change the plan.") }
    static var otherExercises: String { String(localized: "Same movement") }

    // MARK: Round 2 and 3 (2026-12-08)

    static var experienceTitle: String { String(localized: "How long have you trained?") }
    static var importHint: String {
        String(localized: "Logged in Hevy or Strong before? Import it under Training, and the plan starts where you are.")
    }
    static var provenSystem: String { String(localized: "A proven system") }
    static var provenSystemCaption: String { String(localized: "A published programme, as written") }
    static var templatesTitle: String { String(localized: "Proven systems") }
    static var templatesNote: String {
        String(localized: "A programme keeps its own days and exercises. Spots that hurt still get a gentler swap.")
    }
    static func needs(_ list: String) -> String { String(localized: "Needs \(list)") }
    static func missingAtPlace(_ list: String) -> String {
        String(localized: "This programme needs \(list), which this place does not have. Those exercises are swapped where they can be.")
    }
    static var ownPlanTitle: String { String(localized: "Make it your own plan?") }
    static var ownPlanMessage: String {
        String(localized: "Changing this builds a plan of your own from your answers. The programme's own sessions and order go.")
    }
    static var ownPlanConfirm: String { String(localized: "Make it mine") }
    static var dropTemplate: String { String(localized: "Back to my own plan") }
    static var lifeStateTitle: String { String(localized: "Pregnant, or had a baby in the last year?") }
    static var lifeStateCaption: String {
        String(localized: "Then the plan holds the weights and leaves out very heavy sets.")
    }
    static func coachHeard(_ signs: String) -> String {
        String(localized: "You told the coach about: \(signs). Is that still going on?")
    }
    static var coachHeardCaption: String {
        String(localized: "If yes, the plan waits until a doctor has had a look. Nothing is saved until you save the plan.")
    }
    static func eatingSuggestion(_ goal: String) -> String {
        String(localized: "For this goal most people pick \(goal).")
    }
    static var restDay: String { String(localized: "Rest day") }
    static var keyRun: String { String(localized: "Key run") }
    static var run: String { String(localized: "Run or walk") }
    static var moveHint: String { String(localized: "Hold a day and drag it to move it") }
    static var dropHere: String { String(localized: "Move here") }
    static func lastTime(_ text: String) -> String { String(localized: "Last time \(text)") }
    static func target(_ text: String) -> String { String(localized: "Plan \(text)") }
    /// A plan without a name (an older or imported one) is called the strength plan rather than "".
    static func restsNotice(_ title: String) -> String {
        let title = title.trimmingCharacters(in: .whitespaces).isEmpty ? String(localized: "Strength plan") : title
        return String(localized: "Your current plan \u{201C}\(title)\u{201D} rests. You can follow it again any time.")
    }
    static var adjustTitle: String { String(localized: "Adjust plan") }
    static var saveChanges: String { String(localized: "Save changes") }
    static var adjustNote: String {
        String(localized: "Sessions you already did stay as you logged them. The change starts with your next session.")
    }
    // The coach
    static var tellCoach: String { String(localized: "Tell the coach about you") }
    static var tellCoachCaption: String {
        String(localized: "Say what you want, what you have and what hurts. The coach fills in the cards.")
    }
    static var tellCoachPrompt: String {
        String(localized: "Build me a strength plan. Here is what I want:")
    }
    static var coachDataLine: String {
        String(localized: "What you say goes as text to your coach provider. A voice recording stays on this device.")
    }
    static var coachTitle: String { String(localized: "From your talk with the coach") }
    static var myWish: String { String(localized: "My wish") }
    static var coachRecommendation: String { String(localized: "Your recommendation") }
    static var coachFilled: String { String(localized: "The coach filled in your answers. Check them as you go.") }
    // The plan's checks (round 3)
    static var lighterTitle: String { String(localized: "A lighter week?") }
    static func lighterBody(_ lifts: String) -> String {
        String(localized: "Your last sessions of \(lifts) were below your usual. A lighter week often brings the numbers back.")
    }
    static var lighterTake: String { String(localized: "Take a lighter week") }
    static var testTitle: String { String(localized: "Did the weights fit?") }
    static var testBody: String {
        String(localized: "Your first sessions show some planned weights are off. Take the new ones?")
    }
    static func testChange(_ from: String, _ to: String) -> String { String(localized: "\(from) to \(to)") }
    static var testTake: String { String(localized: "Take the checked weights") }
    static var testKeep: String { String(localized: "Keep them as they are") }
    static func stillHurtsTitle(_ part: String) -> String { String(localized: "Does it still hurt? \(part)") }
    static var stillHurtsBody: String {
        String(localized: "Two weeks ago the plan started sparing it. If it is fine now, the plan uses it again.")
    }
    static var stillHurtsYes: String { String(localized: "Still hurts") }
    static var stillHurtsNo: String { String(localized: "It is fine") }
    static var adjustPlan: String { String(localized: "Adjust plan") }
    // Skipping a planned session (L6)
    static var notToday: String { String(localized: "Not today") }
    static func skipReason(_ r: PlanSkipReason) -> String {
        switch r {
        case .noTime: return String(localized: "No time")
        case .tired: return String(localized: "Too tired")
        case .pain: return String(localized: "Something hurts")
        case .notFeelingIt: return String(localized: "Not feeling it")
        case .ill: return String(localized: "Ill")
        case .travel: return String(localized: "Travelling")
        }
    }
    static func symbol(_ r: PlanSkipReason) -> String {
        switch r {
        case .noTime: return "clock.badge.xmark"
        case .tired: return "battery.25percent"
        case .pain: return "bandage"
        case .notFeelingIt: return "cloud"
        case .ill: return "thermometer.medium"
        case .travel: return "airplane"
        }
    }
    static var noReason: String { String(localized: "Just skip it") }
}
