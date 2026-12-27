import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining

/// The words of the flagship training parts (Training Load plan §9.7): the safety notes, the way back after a break,
/// the moments worth celebrating and the walking and running plans' sessions. Shared with the Android core, so both
/// apps say the same in every language. Everyday words, no method names (plain language for users).
enum TrainingFlagshipText {

    // MARK: Safety (Q67, Q68)

    static func warningSign(_ sign: TrainingSafety.WarningSign) -> String {
        switch sign {
        case .chestPain: return String(localized: "Chest pain or pressure")
        case .dizziness: return String(localized: "Dizziness")
        case .palpitations: return String(localized: "A racing or uneven heartbeat")
        case .breathlessness: return String(localized: "Unusual shortness of breath")
        case .fainting: return String(localized: "Fainting or nearly fainting")
        case .swollenCalf: return String(localized: "A swollen, painful calf")
        }
    }

    static var unwellTitle: String { String(localized: "Not feeling well?") }
    /// The sheet's footer: what saving a sign does (said before anything is reported).
    static var unwellFooter: String {
        String(localized: "If you tick one of these, training advice, step ups and tests pause until a doctor has looked at it or it has gone. If it is severe or does not stop, call emergency services.")
    }
    static var unwellPrompt: String {
        String(localized: "Did you notice any of these during or after training?")
    }

    /// The note shown while a warning sign is open.
    static var doctorNoteTitle: String { String(localized: "Please have this checked") }
    static var doctorNoteBody: String {
        String(localized: "You reported a warning sign. Training advice, progress and tests pause until a doctor has looked at it or it has gone. If it is severe or does not stop, call emergency services.")
    }
    static var clearWarnings: String { String(localized: "It has been checked or it has gone") }

    static var pregnancyTitle: String { String(localized: "Training while pregnant") }
    static var postpartumTitle: String { String(localized: "Training after the birth") }
    /// The signs to stop and call a doctor or midwife, ACOG's list (Committee Opinion 804; checked against the
    /// guideline comparison of Evenson et al. 2014, PMC4206837, table of warning signs, on 2026-11-30).
    static var pregnancyWarningSigns: String {
        String(localized: "Stop and call your doctor or midwife if you notice bleeding, fluid leaking, regular painful contractions, the baby moving less, dizziness, chest pain, a headache, breathlessness before you start, calf pain or swelling, or muscle weakness that affects your balance.")
    }
    static var pregnancyHolds: String {
        String(localized: "No step ups, no pace targets, no tests and no advice to eat less while this is set.")
    }
    static var clearanceNote: String {
        String(localized: "Before you start or step up, ask your doctor whether this training suits you.")
    }
    static var postpartumClearance: String {
        String(localized: "Before you return to running, ask your doctor or midwife whether you are ready.")
    }
    static var professionalNoteTitle: String { String(localized: "Look after your energy") }
    static var professionalNoteBody: String {
        String(localized: "Eating less, training a lot and a late period together can mean your body is short of energy. Please talk to a doctor or a sports dietitian. Until then there are no celebrations and no advice to eat less.")
    }
    static var pulseQuestionTitle: String { String(localized: "Does a medication change your pulse?") }
    static var pulseQuestionBody: String {
        String(localized: "Your pulse during the day is often much higher than at night, and some medicines raise or lower it. If you take one, Effort is counted from how hard it feels and from your steps. The answer stays on this phone.")
    }

    // MARK: The way back (Q73)

    static func comeback(_ reading: TrainingComeback.Reading) -> String? {
        if reading.away {
            return String(localized: "You are taking a break. Your usual waits for you, nothing is lost.")
        }
        if reading.lightWeek {
            return String(localized: "Welcome back. This week is lighter, so you get going again gently.")
        }
        return nil
    }

    // MARK: Moments (§9.7)

    static func moment(_ m: TrainingMoments.Moment) -> String {
        switch m.kind {
        case .firstSession: return String(localized: "Your first training day. A great start!")
        case .firstEnoughWeek: return String(localized: "Your first week with enough movement. Well done!")
        case .comeback: return String(localized: "You are back. That is the hardest step.")
        case .walkStepUp:
            return String(localized: "Walking plan: on to step \(m.step ?? 0) of \(m.of ?? 0)")
        case .runStepUp:
            return String(localized: "Running plan: on to step \(m.step ?? 0) of \(m.of ?? 0)")
        case .walkPlanDone: return String(localized: "You reached the last step of your walking plan!")
        case .runPlanDone: return String(localized: "You reached the last step of your running plan!")
        }
    }

    // MARK: Load at a glance (Paket 1)

    static var loadCalendarTitle: String { String(localized: "This week's load") }
    /// The calendar's title: "This week's load" for the current week, else the week by its first day.
    static func calendarTitle(start: String, current: Bool) -> String {
        current ? loadCalendarTitle : String(localized: "Week of \(shortDate(start))")
    }
    static var previousWeek: String { String(localized: "Previous week") }
    static var nextWeek: String { String(localized: "Next week") }
    static var strengthLane: String { String(localized: "Strength") }
    static var cardioLane: String { String(localized: "Cardio") }
    static var usualZone: String { String(localized: "Your usual day") }
    static var emptyWeek: String { String(localized: "Nothing logged in this calendar week.") }
    static var emptyNextWeek: String { String(localized: "Nothing planned for next week yet.") }

    /// How one lane's day compares with the wearer's usual, in words for VoiceOver and TalkBack.
    static func loadWord(_ load: Double?, low: Double?, high: Double?) -> String {
        guard let load, load > 0 else { return String(localized: "no training") }
        guard let low, let high else { return String(localized: "trained") }
        if load > high { return String(localized: "more than usual") }
        if load >= low { return String(localized: "about usual") }
        return String(localized: "lighter than usual")
    }

    static func daySpoken(weekday: String, strength: String, cardio: String) -> String {
        String(localized: "\(weekday): strength \(strength), cardio \(cardio)")
    }

    static func learning(lane: TrainingLaneKind, day: Int, of total: Int) -> String {
        lane == .strength
            ? String(localized: "Strength: getting to know you, day \(day) of \(total)")
            : String(localized: "Cardio: getting to know you, day \(day) of \(total)")
    }

    // MARK: How was yesterday? (Q72) and the modes

    static var yesterdayTitle: String { String(localized: "How was yesterday?") }
    static func yesterdayEffort(_ sport: String) -> String { String(localized: "How hard did \(sport) feel?") }
    static func effort(_ e: YesterdayCheck.Effort) -> String {
        switch e {
        case .easy: return String(localized: "Easy")
        case .moderate: return String(localized: "Medium")
        case .hard: return String(localized: "Hard")
        }
    }
    static var sorenessQuestion: String { String(localized: "Sore muscles today?") }
    static func soreness(_ s: YesterdayCheck.Soreness) -> String {
        switch s {
        case .none: return String(localized: "No")
        case .some: return String(localized: "A little")
        case .alot: return String(localized: "A lot")
        }
    }
    static var modeTitle: String { String(localized: "Training view") }
    static func modeName(_ m: TrainingDetailMode) -> String {
        m == .simple ? String(localized: "Simple") : String(localized: "Detailed")
    }
    static var modeCaption: String {
        String(localized: "Simple shows what to do today and why. Detailed adds the bands, the method and the Lab.")
    }
    static var offerDetailed: String {
        String(localized: "You have trained for four weeks. Want to see more detail about your training?")
    }
    static var showDetailed: String { String(localized: "Show more detail") }
    static var keepSimple: String { String(localized: "Keep it simple") }

    // MARK: Body care (Q73)

    static func part(_ p: BodyCare.Part) -> String {
        switch p {
        case .knee: return String(localized: "Knee")
        case .hip: return String(localized: "Hip")
        case .ankle: return String(localized: "Ankle")
        // Its own key: plain "Back" is the navigation action ("Zurück").
        case .back: return String(localized: "body.region.back", defaultValue: "Back")
        case .shoulder: return String(localized: "Shoulder")
        case .elbow: return String(localized: "Elbow")
        case .wrist: return String(localized: "Wrist")
        case .neck: return String(localized: "Neck")
        }
    }

    static func sparing(_ m: BodyCare.Mark) -> String {
        if let until = m.until {
            return String(localized: "Going easy on: \(part(m.part)), until \(shortDate(until))")
        }
        return String(localized: "Going easy on: \(part(m.part))")
    }

    /// A stored day key ("yyyy-MM-dd") as a date, for pickers that start from a saved day.
    static func dayDate(_ day: String) -> Date? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: day)
    }

    /// A day key as a short date in the app's language ("6 Dec").
    static func shortDate(_ day: String) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        guard let date = f.date(from: day) else { return day }
        f.locale = AppLanguage.activeLocale
        f.setLocalizedDateFormatFromTemplate("dMMM")
        return f.string(from: date)
    }

    static var goEasyOn: String { String(localized: "Go easy on a body part") }
    static var goEasyRowCaption: String {
        String(localized: "A sore knee, back or shoulder keeps its weights and plan steps")
    }
    static var bodyPart: String { String(localized: "Body part") }
    static var howLong: String { String(localized: "How long") }
    static var goEasyCaption: String {
        String(localized: "Exercises for this part keep their weight, and a knee, hip or ankle keeps the walking and running plans on their step.")
    }
    static var oneWeek: String { String(localized: "One week") }
    static var twoWeeks: String { String(localized: "Two weeks") }
    static var untilRemoved: String { String(localized: "Until I remove it") }
    static var remove: String { String(localized: "Remove") }
    static var painCheck: String {
        String(localized: "Your sessions hurt more than once in two weeks. Please have it looked at before you step up again.")
    }

    // MARK: Plans (Q37, Q69)

    static func planName(_ kind: LadderPlan.Kind) -> String {
        kind == .walk ? String(localized: "Walking plan") : String(localized: "Running plan")
    }

    static func tierName(_ tier: LadderPlan.Tier) -> String {
        switch tier {
        case .beginner: return String(localized: "Run and walk")
        case .leisure: return String(localized: "Easy runs")
        case .ambitious: return String(localized: "Towards a race")
        }
    }

    // MARK: The race plan (release B)

    static var raceDay: String { String(localized: "Race day") }
    static var raceDistanceTitle: String { String(localized: "Distance") }
    static var weeklyMinutesNow: String { String(localized: "Running minutes a week now") }
    static func weeklyMinutes(_ m: Int) -> String { String(localized: "\(m) min a week") }
    static var raceIntro: String {
        String(localized: "Weeks built towards your race: mostly easy runs, one or two harder sessions, a long run, and two lighter weeks before the start.")
    }
    static func weeksToRace(_ n: Int) -> String {
        n == 0 ? String(localized: "Race week") : String(localized: "\(n) weeks to your race")
    }
    static var howItGrowsRace: String {
        String(localized: "Each week grows by about a tenth, never more than a fifth. Every fourth week is lighter, and the last two weeks get shorter so you start fresh.")
    }

    /// The plan's line under its name: the stage on a ladder, the weeks to the race on the race plan.
    static func planProgress(_ plan: LadderPlan, step: Int, today: String) -> String {
        if plan.tier == .ambitious { return weeksToRace(plan.weeksToRace(from: today) ?? 0) }
        return stepOf(step, plan.ladder.count)
    }

    static func stepOf(_ step: Int, _ count: Int) -> String {
        String(localized: "Stage \(step + 1) of \(count)")
    }

    private static func minutes(_ m: Double) -> String {
        m.formatted(.number.precision(.fractionLength(0...1)).locale(AppLanguage.activeLocale))
    }

    private static func block(_ b: LadderBlock) -> String {
        let m = minutes(b.minutes)
        switch b.kind {
        case .walk: return String(localized: "\(m) min easy walking")
        case .briskWalk: return String(localized: "\(m) min brisk walking")
        case .incline: return String(localized: "\(m) min uphill")
        case .easyRun: return String(localized: "\(m) min easy running")
        case .steadyRun: return String(localized: "\(m) min steady running")
        case .hardRun: return String(localized: "\(m) min hard running")
        }
    }

    /// The session in one line: "5 min easy walking, then 8 × 1 min easy running and 2 min easy walking".
    static func session(_ step: LadderStep) -> String {
        var parts: [String] = []
        var i = 0
        let blocks = step.blocks
        while i < blocks.count {
            let b = blocks[i]
            if b.repeats > 1, i + 1 < blocks.count, blocks[i + 1].repeats == b.repeats {
                parts.append(String(localized: "\(b.repeats) × \(block(b)) and \(block(blocks[i + 1]))"))
                i += 2
            } else {
                parts.append(block(b))
                i += 1
            }
        }
        return parts.joined(separator: String(localized: ", then "))
    }

    /// The weekday's name in the app's language (Calendar's symbols start on Sunday).
    static func weekdayName(_ day: TrainingWeekday) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = AppLanguage.activeLocale
        return calendar.weekdaySymbols[day.rawValue % 7]
    }

    /// The weekday on a small button, 0 for Sunday: "Mo", "จ". The first letters of a Thai weekday say only "day".
    static func weekdayShort(_ index: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = AppLanguage.activeLocale
        return AppLanguage.activeLocale.language.languageCode == .thai
            ? calendar.veryShortStandaloneWeekdaySymbols[index]
            : String(calendar.shortStandaloneWeekdaySymbols[index].prefix(2))
    }

    static var yourPlan: String { String(localized: "Your plan") }
    static var yourBody: String { String(localized: "Your body") }
    static var walkPlanPitch: String { String(localized: "Short walks that grow a little, step by step") }
    static var runPlanPitch: String { String(localized: "From walking breaks to easy runs, at your pace") }
    static var walkPlanIntro: String {
        String(localized: "Short walks on the days you pick. After two sessions that felt fine, the next stage adds a little more.")
    }
    static var runPlanIntro: String {
        String(localized: "Short bits of running between walking at first, longer runs later. After two sessions that felt fine, the next stage adds a little more.")
    }
    static var planKind: String { String(localized: "How you start") }
    static var daysCaption: String {
        String(localized: "Three days with a rest day between them suit most people.")
    }
    static var otherAnswer: String { String(localized: "It went differently") }
    static var doneToday: String { String(localized: "Done for today") }
    static var skippedToday: String { String(localized: "Skipped today") }
    static var noSessionThisWeek: String { String(localized: "No session in the coming days") }
    static var comingDays: String { String(localized: "Coming days") }
    static var howItGrowsTitle: String { String(localized: "How the plan grows") }
    static var howItGrows: String {
        String(localized: "After two sessions that felt fine, the next stage adds a little more. A session that hurt does not count. A week without a session repeats the stage, two weeks go back two stages.")
    }
    static var endPlanQuestion: String { String(localized: "End the plan?") }
    static var endPlanDetail: String {
        String(localized: "The planned days ahead are removed. The sessions you did stay in your history.")
    }
    static var unwellRowCaption: String { String(localized: "Chest pain, dizziness or a racing heart") }

    /// "Running plan · 9 weeks to your race" or "Walking plan · Stage 2 of 12".
    static func planLine(_ plan: LadderPlan, step: Int, today: String) -> String {
        "\(planName(plan.kind)) · \(planProgress(plan, step: step, today: today))"
    }

    // MARK: Your plans (design round 2026-12-02)

    static var yourPlans: String { String(localized: "Your plans") }
    static var startTraining: String { String(localized: "Start training") }
    static var newPlan: String { String(localized: "New plan") }
    /// The card in place of "New plan" while no plan is followed: the short way to a first week.
    static var firstPlanTitle: String { String(localized: "A week that fits you") }
    static var firstPlanStart: String { String(localized: "Build my first week") }
    static var firstPlanOther: String { String(localized: "Other ways to start") }
    static var newPlanQuestion: String { String(localized: "Which plan?") }
    static var strengthPlan: String { String(localized: "Strength plan") }
    static var strengthPlanPitch: String {
        String(localized: "Exercises, sets and how they grow, built around your days")
    }
    static var planSettings: String { String(localized: "Plan settings") }
    static var moreToday: String { String(localized: "More for today") }
    static var trainingSettings: String { String(localized: "Training settings") }
    static var fitnessProgress: String { String(localized: "Fitness & progress") }

    /// The strength plan's progress in words, from the one block rule (`TrainingBlockState`): the block's week, a
    /// lighter week or a finished block; a plan without a block says how many days it trains.
    static func strengthProgress(_ program: TrainingProgram, today: String) -> String {
        let line: String
        if let state = TrainingBlockState.shown(program: program, today: today) {
            line = state.isFinished ? String(localized: "Block finished")
                : String(localized: "Week \(state.week) of \(state.weeks)")
        } else {
            // "3 training days a week" rather than "Training days a week: 3", which broke before its number.
            let days = program.schedule.filter { !$0.value.isEmpty }.count
            line = String(localized: "\(days) training days a week")
        }
        // A lighter week, the block's own or one the wearer took, from the funnel the sessions are prescribed by.
        guard TrainingBlockState.lighterWeekFactor(program: program, today: today) != nil else { return line }
        return "\(line) · \(String(localized: "lighter week"))"
    }

    static var startWalkPlan: String { String(localized: "Start a walking plan") }
    static var startRunPlan: String { String(localized: "Start a running plan") }
    static var endPlan: String { String(localized: "End the plan") }
    static var today: String { String(localized: "Today") }
    static var days: String { String(localized: "Days") }
    static var startAt: String { String(localized: "Start at") }
    static var startPlan: String { String(localized: "Start") }
    static var cancel: String { String(localized: "Cancel") }
    static var save: String { String(localized: "Save") }

    // MARK: Settings (Q67, Q68)

    static var healthAndSafety: String { String(localized: "Health and safety") }
    static var pregnancy: String { String(localized: "Pregnancy") }
    static var notPregnant: String { String(localized: "Not pregnant") }
    static var pregnant: String { String(localized: "Pregnant") }
    static var afterBirth: String { String(localized: "After the birth") }
    static var knownCondition: String { String(localized: "A known heart, metabolic or kidney condition") }
    static var knownConditionCaption: String {
        String(localized: "Then NOOP suggests asking your doctor before you start or step up.")
    }
    static var pulseCaption: String {
        String(localized: "If yes, Effort is counted by how hard it feels and by your steps. No name is stored.")
    }
    static var notAnswered: String { String(localized: "Not answered") }
    static var yes: String { String(localized: "Yes") }
    static var no: String { String(localized: "No") }

    static var markDone: String { String(localized: "Done") }
    static var markPainful: String { String(localized: "Done, but it hurt") }
    static var markSkipped: String { String(localized: "Skipped") }
    static var undo: String { String(localized: "Undo") }
    static var painNote: String {
        String(localized: "A session that hurt does not count toward the next step. If pain lasts three days or more, have it looked at.")
    }
}

/// The load calendar's drawing (Training Load plan §9.3 Paket 1), resolved once for both apps: each lane's bar as a
/// share of the chart's height, measured against that lane's own usual day so one line marks "your usual day" for
/// both, the words VoiceOver and TalkBack read for each day, and the sentence shown instead of bars in a week with
/// nothing logged.
struct LoadCalendarLayout: Equatable {
    struct Day: Equatable {
        /// Heights as a share of the chart, nil where the lane has nothing that day.
        let strength: Double?
        let cardio: Double?
        let spoken: String
    }

    let days: [Day]
    /// Where "your usual day" lies, as a share of the chart; nil while neither lane knows its usual yet.
    let usualLine: Double?
    /// The sentence shown instead of the bars, nil once the week holds any training.
    let empty: String?

    /// Headroom above the usual line, so a day a little over the usual still fits.
    static let headroom = 1.4

    /// One lane's week: each day's load and the wearer's usual day, nil while still learning it.
    struct Lane {
        let loads: [Double?]
        let usualLow: Double?
        let usualHigh: Double?
    }

    init(_ w: TrainingWeek) {
        self.init(weekdays: w.days.map(\.weekday), allFuture: w.days.allSatisfy(\.isFuture),
                  strength: Lane(loads: w.days.map(\.strengthLoad), usualLow: w.strength.usualLowPerDay,
                                 usualHigh: w.strength.usualHighPerDay),
                  cardio: Lane(loads: w.days.map(\.cardioLoad), usualLow: w.cardio.usualLowPerDay,
                               usualHigh: w.cardio.usualHighPerDay))
    }

    init(weekdays: [TrainingWeekday], allFuture: Bool, strength: Lane, cardio: Lane) {
        typealias T = TrainingFlagshipText
        func norm(_ lane: Lane) -> [Double?] {
            let reference = lane.usualHigh ?? lane.loads.compactMap { $0 }.max() ?? 1
            return lane.loads.map { l in l.flatMap { $0 > 0 && reference > 0 ? $0 / reference : nil } }
        }
        let s = norm(strength)
        let c = norm(cardio)
        let knowsUsual = strength.usualHigh != nil || cardio.usualHigh != nil
        let top = max(knowsUsual ? Self.headroom : 1, (s + c).compactMap { $0 }.max() ?? 1)
        days = weekdays.indices.map { i in
            Day(strength: s[i].map { $0 / top }, cardio: c[i].map { $0 / top },
                spoken: T.daySpoken(weekday: T.weekdayName(weekdays[i]),
                                    strength: T.loadWord(strength.loads[i], low: strength.usualLow, high: strength.usualHigh),
                                    cardio: T.loadWord(cardio.loads[i], low: cardio.usualLow, high: cardio.usualHigh)))
        }
        usualLine = knowsUsual ? 1 / top : nil
        let trained = (s + c).contains { $0 != nil }
        empty = trained ? nil : (allFuture ? T.emptyNextWeek : T.emptyWeek)
    }
}

/// The words of "Your running times" (Q35, Q36, Q40), shared with the Android core.
enum RunTimesText {
    static func source(_ anchor: RunAnchor.Anchor) -> String {
        let day = TrainingFlagshipText.shortDate(anchor.day)
        switch anchor.source {
        case .race: return String(localized: "From your race on \(day)")
        case .test: return String(localized: "From your test on \(day)")
        case .gps: return String(localized: "From your run on \(day)")
        case .measuredVO2: return String(localized: "From your measured fitness")
        }
    }

    static func distance(_ d: RunAnchor.RaceDistance) -> String {
        switch d {
        case .fiveK: return String(localized: "5 km")
        case .tenK: return String(localized: "10 km")
        case .half: return String(localized: "Half marathon")
        case .marathon: return String(localized: "Marathon")
        }
    }

    /// A time as h:mm:ss, or m:ss under an hour.
    static func time(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    static func range(_ p: RunAnchor.Prediction) -> String {
        String(localized: "\(time(p.fastest)) to \(time(p.slowest))")
    }

    static var marathonNote: String { String(localized: "Only with regular long runs") }
    static var agedNote: String {
        String(localized: "Your last hard run was a while ago, so the range is wider. A new race or a hard run sharpens it.")
    }
    static var pacesTitle: String { String(localized: "Your paces") }
    static var pacesCaption: String {
        String(localized: "Most of your running belongs in the easy pace. The faster ones are for one or two sessions a week.")
    }

    static func zone(_ z: RunAnchor.Zone) -> String {
        switch z {
        case .easy: return String(localized: "Easy")
        case .marathon: return String(localized: "Steady")
        case .threshold: return String(localized: "Comfortably hard")
        case .interval: return String(localized: "Hard")
        }
    }

    /// Two formatted paces as a range ("5:10 to 5:40 /km"); each platform formats its own units.
    static func paceRange(fast: String, slow: String) -> String {
        String(localized: "\(fast) to \(slow)")
    }
}

/// The words of the fitness test with the strap (Q78), shared with the Android core.
enum FitnessTestText {
    static var title: String { String(localized: "Fitness test") }
    static var offer: String { String(localized: "Walk a mile or run 12 minutes to measure your fitness") }
    static func last(_ r: FitnessFieldTests.Result) -> String {
        let value = r.vo2max.formatted(.number.precision(.fractionLength(1)).locale(AppLanguage.activeLocale))
        return String(localized: "Last test on \(TrainingFlagshipText.shortDate(r.day)): \(value)")
    }
    static var walkName: String { String(localized: "Walk a mile") }
    static var runName: String { String(localized: "Run 12 minutes") }
    static var walkHow: String {
        String(localized: "Walk one mile (1.6 km) on flat ground as briskly as you can, without running. NOOP measures the mile, takes your pulse at the end and buzzes.")
    }
    static var runHow: String {
        String(localized: "Run as far as you can in 12 minutes on flat ground. NOOP measures the distance and buzzes when the time is up.")
    }
    static var strapNeeded: String { String(localized: "Wear your strap and allow your location.") }
    static var start: String { String(localized: "Start the test") }
    static func done(_ v: Double) -> String {
        let value = v.formatted(.number.precision(.fractionLength(1)).locale(AppLanguage.activeLocale))
        return String(localized: "Fitness test done: \(value). Carry on or end the workout.")
    }
    static var noPulse: String {
        String(localized: "No pulse at the end, so the walk test could not be counted. Wear your strap and try again.")
    }
    static var noRoute: String { String(localized: "No route was recorded, so the test could not be counted.") }
    static func metersLeft(_ m: Int) -> String { String(localized: "Fitness test: \(m) m to go") }
    /// The six-minute walk's result line in the logger.
    static func walkDone(_ meters: Double) -> String {
        String(localized: "Six-minute walk done: \(Int(meters.rounded())) m. Carry on or end the workout.")
    }
    /// A finished test's line, by its kind.
    static func finished(_ kind: FitnessFieldTests.Kind, _ value: Double) -> String {
        kind == .sixMinuteWalk ? walkDone(value) : done(value)
    }
    static func timeLeft(_ t: String) -> String { String(localized: "Fitness test: \(t) to go") }
    static var warning: String {
        String(localized: "Stop if you feel dizzy, sick or pain in your chest. With a known heart condition, ask your doctor first. The walk test tends to read high when fitness is low.")
    }
    static var paused: String {
        String(localized: "Tests pause while a warning sign is open, during pregnancy and after the birth.")
    }
}

/// The words of the strength-and-running week (Q73), shared with the Android core.
enum HybridWeekText {
    static func conflict(_ c: HybridWeek.Conflict) -> String {
        let heavy = TrainingFlagshipText.weekdayName(c.strengthDay), run = TrainingFlagshipText.weekdayName(c.runDay)
        if let to = c.moveTo {
            return String(localized: "Heavy legs on \(heavy) come close before your key run on \(run). \(TrainingFlagshipText.weekdayName(to)) would suit better.")
        }
        return String(localized: "Heavy legs on \(heavy) come close before your key run on \(run). Two days between them suit your legs better.")
    }
}

/// The words of "Your fitness" (Q74), shared with the Android core.
enum FitnessProfileText {
    static var title: String { String(localized: "Your fitness") }
    static func name(_ d: FitnessProfile.Dimension) -> String {
        switch d {
        case .endurance: return String(localized: "Endurance")
        case .strength: return String(localized: "Strength")
        case .movement: return String(localized: "Everyday movement")
        case .body: return String(localized: "Body")
        }
    }
    static func direction(_ d: FitnessProfile.Direction) -> String {
        switch d {
        case .better: return String(localized: "Better than 8 weeks ago")
        case .same: return String(localized: "About the same as 8 weeks ago")
        case .worse: return String(localized: "Lower than 8 weeks ago")
        case .unknown: return String(localized: "Not enough measurements yet")
        }
    }
    /// The short word on a dimension's chip; the card says once what it is compared with (`comparedWith`).
    static func shortDirection(_ d: FitnessProfile.Direction) -> String {
        switch d {
        case .better: return String(localized: "Better")
        case .same: return String(localized: "About the same")
        case .worse: return String(localized: "Lower")
        case .unknown: return String(localized: "Too few measurements")
        }
    }
    static var comparedWith: String { String(localized: "Compared with 8 weeks ago") }
    /// The headline: the change that leads, or that nothing moved beyond what can be told apart.
    /// The direction the headline stands for, so its symbol and its words come from one decision: "steady" needs at
    /// least two measured dimensions, since one alone says too little to call the whole steady (critique 2026-12-01).
    static func headlineDirection(_ p: FitnessProfile.Profile) -> FitnessProfile.Direction {
        if let h = p.headline { return h.direction }
        return p.changes.filter { $0.direction != .unknown }.count >= 2 ? .same : .unknown
    }

    static func headline(_ p: FitnessProfile.Profile) -> String {
        guard let h = p.headline else {
            return headlineDirection(p) == .same
                ? String(localized: "Steady: nothing moved more than can be measured")
                : String(localized: "Your fitness shows here once there are measurements from eight weeks ago")
        }
        return h.direction == .better ? String(localized: "\(name(h.dimension)) is better than 8 weeks ago")
                                      : String(localized: "\(name(h.dimension)) is lower than 8 weeks ago")
    }
}

/// The words of "What works for you" (Paket 5, Q50 to Q52): each pair's factor and outcome, where it stands and what
/// was seen, in everyday words. Shared with the Android core.
enum WhatWorksText {
    static var title: String { String(localized: "What works for you") }
    static var intro: String {
        String(localized: "NOOP compares sessions with and without something, each against your own usual level. Most comparisons stay unclear for a long time. A clear answer needs about 40 sessions.")
    }

    /// The two ends of the scale under a finding.
    static var worseEnd: String { String(localized: "Worse") }
    static var betterEnd: String { String(localized: "Better") }

    static func factor(_ id: WhatWorksFeed.PairId) -> String {
        switch id {
        case .alcoholRecovery: return String(localized: "Alcohol the evening before")
        case .sleepDebtStrength: return String(localized: "Three short nights in a row")
        case .sleepEffort: return String(localized: "A short night before strength training")
        case .caffeineStrength: return String(localized: "Caffeine on the day")
        case .lateTrainingSleep: return String(localized: "Training from 8 pm")
        case .sleepHeartCost: return String(localized: "A short night before endurance training")
        case .carbsLongSession: return String(localized: "Carbohydrates before a long session")
        }
    }

    static func outcome(_ id: WhatWorksFeed.PairId) -> String {
        switch id {
        case .alcoholRecovery: return String(localized: "Your Charge the next morning")
        case .sleepDebtStrength: return String(localized: "Your strength in the session")
        case .sleepEffort: return String(localized: "How hard the sets felt")
        case .caffeineStrength: return String(localized: "Your strength in the session")
        case .lateTrainingSleep: return String(localized: "Your sleep that night")
        case .sleepHeartCost, .carbsLongSession: return String(localized: "Your heartbeats per kilometre")
        }
    }

    /// The card shows this many comparisons until it is opened (the plan's "compact plus own page").
    static let compactCount = 2
    static func showAll(_ n: Int) -> String { String(localized: "Show all (\(n))") }
    static var showFewer: String { String(localized: "Show fewer") }

    static func stage(_ s: WhatWorks.Stage) -> String {
        switch s {
        case .notEnough: return String(localized: "Too early")
        case .firstImpression: return String(localized: "First impression")
        case .unclear: return String(localized: "No clear difference yet")
        case .clear: return String(localized: "Clear for you")
        }
    }

    /// What was seen, then how far it can be trusted.
    static func detail(_ f: WhatWorks.Finding) -> String {
        guard let id = WhatWorksFeed.PairId(rawValue: f.id) else { return "" }
        guard let diff = f.difference, f.stage != .notEnough else {
            return String(localized: "Counted so far: \(f.sessionsWith) with, \(f.sessionsWithout) without. Each side needs at least 8.")
        }
        let n = Int(abs(diff).rounded())
        let seen: String
        if n == 0 {
            seen = String(localized: "About the same so far.")
        } else {
            switch id {
            case .alcoholRecovery:
                seen = diff < 0 ? String(localized: "Your Charge was about \(n) lower the morning after.")
                                : String(localized: "Your Charge was about \(n) higher the morning after.")
            case .sleepDebtStrength, .caffeineStrength:
                seen = diff < 0 ? String(localized: "Your strength was about \(n)% lower.")
                                : String(localized: "Your strength was about \(n)% higher.")
            case .sleepEffort:
                seen = diff < 0 ? String(localized: "The sets felt harder.") : String(localized: "The sets felt easier.")
            case .sleepHeartCost, .carbsLongSession:
                seen = diff < 0 ? String(localized: "Each kilometre cost about \(n)% more heartbeats.")
                                : String(localized: "Each kilometre cost about \(n)% fewer heartbeats.")
            case .lateTrainingSleep:
                seen = diff < 0 ? String(localized: "Your sleep was about \(n) min shorter.")
                                : String(localized: "Your sleep was about \(n) min longer.")
            }
        }
        let trust: String
        switch f.stage {
        case .firstImpression: trust = String(localized: "Not certain yet.")
        case .unclear: trust = String(localized: "Too small to tell apart from chance.")
        case .clear: trust = String(localized: "This has held for four weeks.")
        case .notEnough: trust = ""
        }
        return seen + " " + trust
    }
}

/// The strength half of the block report in words (Q27, Q46, Q50): how the main lifts moved from the block's start
/// to its end, the suggestion for the next block, and protein over the block. One readout for both apps: iOS calls
/// `readout` with its strength history, the Android core calls it with the same history read in the core.
enum BlockStrengthText {
    struct Lift: Encodable, Equatable { var name: String, text: String, direction: String }
    struct Readout: Encodable, Equatable {
        var title: String, headline: String, direction: String, lifts: [Lift], suggestion: String, protein: String?
    }

    static func readout(history: ResolvedStrengthHistory, from: String, to: String, done: Int, planned: Int?,
                        proteinPerKg: Double?) -> Readout {
        let ids = Set(history.workouts.flatMap { $0.exercises.compactMap(\.templateId) }).sorted()
        let offset = TimeZone.current.secondsFromGMT()
        let lifts = ids.map { StrengthSession.exerciseHistory(templateId: $0, workouts: history.workouts,
                                                              templates: history.templates, tzOffsetSeconds: offset) }
        let verdict = BlockStrength.verdict(lifts, from: from, to: to)
        let suggestion = BlockStrength.suggestion(verdict, done: done, planned: planned)
        return Readout(title: String(localized: "Strength in this block"), headline: headline(verdict.direction),
                       direction: verdict.direction.rawValue,
                       lifts: verdict.lifts.map { l in
                           Lift(name: history.templates[ids[l.index]]?.title ?? ids[l.index], text: liftText(l),
                                direction: l.direction.rawValue)
                       },
                       suggestion: self.suggestion(suggestion), protein: proteinPerKg.map(protein))
    }

    static func headline(_ d: BlockStrength.Direction) -> String {
        switch d {
        case .stronger: return String(localized: "Stronger than at the start of the block")
        case .same: return String(localized: "About as strong as at the start of the block")
        case .weaker: return String(localized: "Weaker than at the start of the block")
        case .unclear: return String(localized: "Unclear: too few sessions with weight and repetitions")
        }
    }

    static func liftText(_ l: BlockStrength.Lift) -> String {
        guard let r = l.relative else { return String(localized: "Unclear") }
        let n = Int((abs(r) * 100).rounded())
        switch l.direction {
        case .stronger: return String(localized: "About \(n)% stronger")
        case .weaker: return String(localized: "About \(n)% weaker")
        default: return String(localized: "About the same")
        }
    }

    static func suggestion(_ s: BlockStrength.Suggestion) -> String {
        switch s {
        case .carryOn: return String(localized: "Next block: carry on with this plan. The weights keep stepping up as before.")
        case .adjustWeek: return String(localized: "Next block: plan fewer days. A plan that fits your real week beats one that gets skipped.")
        case .adjustStimulus: return String(localized: "Next block: change one thing, a few more sets or a new variation of a main lift.")
        case .adjustRecovery: return String(localized: "Next block: start a little lighter and look at your sleep and rest days.")
        case .measure: return String(localized: "Next block: log weight and repetitions on the main lifts, so the next report can tell.")
        case .newGoal: return String(localized: "Your strength goal is reached. Time to set a new one.")
        }
    }

    static func protein(_ perKg: Double) -> String {
        let value = perKg.formatted(.number.precision(.fractionLength(1)))
        return String(localized: "Protein over the block: about \(value) g per kg of body weight a day on the days you logged food. Protein works over weeks, not single days.")
    }
}

/// The words of a guided workout (phases, their zone and pace, the pace coach), shared with the Android core so a
/// phase is announced the same on both phones. `imperial` picks minutes per mile.
enum GuidedWorkoutText {
    static func title(_ kind: WorkoutGuidance.Phase.Kind) -> String {
        switch kind {
        case .warmup: String(localized: "Warm-up")
        case .work: String(localized: "Work interval")
        case .recovery: String(localized: "Recovery interval")
        case .cooldown: String(localized: "Cool-down")
        }
    }

    /// What the voice says at a phase's start: its name, its zone when it has one, then its pace.
    static func announcement(_ phase: WorkoutGuidance.Phase, imperial: Bool) -> String {
        let named = phase.targetZone.map { String(localized: "\(title(phase.kind)), zone \($0)") } ?? title(phase.kind)
        guard let pace = phase.targetPace else { return named }
        return String(localized: "\(named), pace \(paceRange(pace, imperial: imperial))")
    }

    /// A pace range in the wearer's unit, "5:00 to 5:20 /km".
    static func paceRange(_ p: WorkoutGuidance.PaceTarget, imperial: Bool) -> String {
        let factor = imperial ? 1.609344 : 1
        return RunTimesText.paceRange(fast: RunTimesText.time(p.fastSecPerKm * factor),
                                      slow: RunTimesText.time(p.slowSecPerKm * factor) + (imperial ? " /mi" : " /km"))
    }

    static var planComplete: String { String(localized: "Plan complete. End the workout when ready.") }

    // MARK: Pacer (a goal time for a distance), the same keys as the iPhone's `LiveWorkoutPacerView`

    static var pacerTitle: String { String(localized: "Pacer") }
    static func pacerGoal(meters: Double, seconds: Double, imperial: Bool) -> String {
        let distance = imperial ? meters / 1609.344 : meters / 1000
        let d = distance.formatted(.number.precision(.fractionLength(0...1))) + (imperial ? " mi" : " km")
        return String(localized: "\(d) in \(RunTimesText.time(seconds))")
    }
    static func pacerDelta(_ ahead: Double) -> String {
        ahead >= 0 ? String(localized: "Ahead by \(RunTimesText.time(ahead))")
                   : String(localized: "Behind by \(RunTimesText.time(-ahead))")
    }
    static var pacerWaiting: String { String(localized: "Pacer waiting for fresh GPS.") }

    // MARK: Distance splits, the same keys as the iPhone's `WorkoutRecordingSectionsView`

    static var splitsTitle: String { String(localized: "Distance splits") }
    static var measurementGap: String { String(localized: "Measurement gap") }
    static var lastSection: String { String(localized: "Last section") }
    static func bpm(_ value: Int) -> String { String(localized: "\(value) bpm") }

    /// The pace coach's words.
    static func cue(_ c: WorkoutPaceCoach.Cue) -> String {
        switch c {
        case .faster: return String(localized: "A little faster.")
        case .slower: return String(localized: "A little slower.")
        }
    }
}

/// The words of a plan's goal, urgency and if-then plan (Q46, Q61), shared with the Android core.
enum PlanIntentText {
    static var goalTitle: String { String(localized: "Your goal") }
    static var whenTitle: String { String(localized: "When and where") }

    static func goal(_ g: PlanIntent.Goal) -> String {
        switch g {
        case .stronger: return String(localized: "Get stronger")
        case .muscle: return String(localized: "Build muscle")
        case .healthy: return String(localized: "Stay fit and healthy")
        case .sport: return String(localized: "Support my sport")
        case .everyday: return String(localized: "Move easier in everyday life")
        }
    }

    static func cue(_ c: PlanIntent.Cue) -> String {
        switch c {
        case .beforeWork: return String(localized: "Before work")
        case .lunchBreak: return String(localized: "In my lunch break")
        case .afterWork: return String(localized: "After work")
        case .evening: return String(localized: "In the evening")
        case .weekendMorning: return String(localized: "On weekend mornings")
        }
    }

    static func place(_ p: PlanIntent.Place) -> String {
        switch p {
        case .home: return String(localized: "at home")
        case .gym: return String(localized: "at the gym")
        case .outside: return String(localized: "outside")
        }
    }

    /// The if-then plan as one sentence, "After work, I train at home.", nil until both parts are chosen.
    static func ifThen(_ i: PlanIntent) -> String? {
        guard let c = i.cue, let p = i.place else { return nil }
        return String(localized: "\(cue(c)), I train \(place(p)).")
    }

    /// The goal with its urgency, "Get stronger, by 1 Mar 2027, important to you".
    static func goalLine(_ i: PlanIntent) -> String {
        guard let day = i.dueDay, let date = TrainingBlockState.date(day) else {
            return String(localized: "\(goal(i.goal)), long-term")
        }
        // The day key is read in UTC, so it is shown in UTC too and cannot slip a day west of Greenwich.
        let d = date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: TimeZone(identifier: "UTC")!))
        return i.important ? String(localized: "\(goal(i.goal)), by \(d), important to you")
                           : String(localized: "\(goal(i.goal)), by \(d)")
    }

    static var ifThenNote: String {
        String(localized: "Naming when and where you train makes a session more likely to happen.")
    }
}

/// Last week of a plan in two sentences (Q46), toned by the plan's urgency (Q61). Shared with the Android core.
enum WeekReviewText {
    static var title: String { String(localized: "Last week") }

    static func first(_ f: WeekReview.First) -> String {
        switch f {
        case .all: return String(localized: "Last week went to plan.")
        case .some(let done, let planned): return String(localized: "Last week: \(done) of \(planned) done.")
        case .none: return String(localized: "Last week had no session from the plan.")
        case .unplanned(let done): return String(localized: "Last week: \(done) done.")
        }
    }

    static func second(_ s: WeekReview.Second) -> String {
        switch s {
        case .keepGoing: return String(localized: "Keep the same rhythm this week.")
        case .weeksLeft(let w): return String(localized: "Weeks left until your date: \(w).")
        case .missedImportant(let w):
            return String(localized: "Weeks left until your date: \(w). It matters to you, so fit the plan to the days you really have.")
        case .fitToWeek: return String(localized: "If the week is full, plan fewer days. A smaller plan that happens beats a bigger one that does not.")
        case .dateReached: return String(localized: "Your date is here. Time to look back and set the next goal.")
        }
    }

    static func lines(_ r: WeekReview.Review) -> [String] { [first(r.first), second(r.second)] }

    /// The Monday-to-Sunday days of the week before `today`.
    static func lastWeek(today: String) -> (from: String, to: String) {
        let monday = PlannedWeek.weekStart(containing: today, weekStart: .monday)
        return (PlannedWeek.addDays(monday, -7), PlannedWeek.addDays(monday, -1))
    }
}

/// The words of the first time with an exercise and of a busy station, shared with the Android core.
enum LoggerHelpText {
    static func firstTime(_ hint: FirstTimeGuide.Hint) -> String {
        switch hint {
        case .startWithBar:
            return String(localized: "First time? Do a few with the empty bar, then add weight until the last ones feel like work.")
        case .pickWeight:
            return String(localized: "First time? Pick a weight you could lift a few times more than asked. The first set shows the rest.")
        case .goUp: return String(localized: "That was easy. Add a little weight for the next set.")
        case .goDown: return String(localized: "That was heavy. Take a little less for the next set.")
        case .askYourself:
            return String(localized: "Could you have done four more? Then add a little weight. Not even one more? Take a little less.")
        }
    }

    static var taken: String { String(localized: "Machine is taken") }
    static var takenTitle: String { String(localized: "What do you want to do meanwhile?") }
    static var doLater: String { String(localized: "Do it at the end") }
    static var wait: String { String(localized: "I will wait") }

    /// What to do while the station is taken: `ExerciseSwap.whileTaken` without the exercises a joint report holds back
    /// or the workout already has, and with the ones the wearer knows first.
    static func whileTaken(_ exercise: TrainingExercise, library: [TrainingExercise], equipment: Set<String>,
                           inWorkout: [String], performance: TrainingPerformanceHistory, today: String) -> [TrainingExercise] {
        let reports = ExerciseSwap.decode(UserDefaults.standard.string(forKey: ExerciseSwap.settingsKey))
        return ExerciseSwap.whileTaken(exercise, library: library, equipment: equipment,
                                       leavingOut: ExerciseSwap.held(reports, today: today).union(inWorkout),
                                       doneBefore: Set(library.map(\.id).filter(performance.wasDone)))
    }
}

/// The words of "this joint hurts" (Q24, Q73), shared with the Android core.
enum JointPainText {
    static var action: String { String(localized: "This joint hurts") }
    static var offer: String { String(localized: "Swap it for one that spares the joint?") }
    static var recurring: String { String(localized: "This has hurt twice in two weeks. It is worth having it looked at.") }
    static var library: String { String(localized: "Pick from the library") }
    static var keep: String { String(localized: "Keep it for today") }
}

/// The builder's experience preset from the log (Q16), shared with the Android core.
enum ExperienceCheckText {
    static func line(_ s: ExperienceCheck.Suggestion) -> String {
        String(localized: "Preset from your log. Weeks with at least two sessions: \(s.regularWeeks).")
    }
}

/// The words of the self tests (Q30, Q74), shared with the Android core. Only ever against the wearer's own last time.
enum SelfTestText {
    static var title: String { String(localized: "Your tests") }
    static var note: String {
        String(localized: "Every six to eight weeks, if you like. Each test is compared only with your own last time.")
    }
    static var warning: String {
        String(localized: "Stop if you feel dizzy, sick or pain in your chest. With a known heart condition, ask your doctor first.")
    }

    static func name(_ k: SelfTests.Kind, age: Int?) -> String {
        switch k {
        case .sixMinuteWalk: return String(localized: "Six-minute walk")
        case .chairStand: return String(localized: "Chair stand, 30 seconds")
        case .pushUps:
            return (age ?? 0) >= SelfTests.tableVariantAge ? String(localized: "Push-ups against a table edge")
                                                           : String(localized: "Push-ups")
        }
    }

    static func how(_ k: SelfTests.Kind, age: Int?) -> String {
        switch k {
        case .sixMinuteWalk:
            return String(localized: "Walk as far as you can in six minutes at a pace you can hold. NOOP measures the distance with GPS and ends the test by itself.")
        case .chairStand:
            return String(localized: "Sit on a chair without armrests, arms crossed. Count how often you stand up fully and sit down again in 30 seconds.")
        case .pushUps:
            return (age ?? 0) >= SelfTests.tableVariantAge
                ? String(localized: "Hands on the edge of a sturdy table, body straight. Count clean push-ups until your form breaks.")
                : String(localized: "Count clean push-ups until your form breaks. Knees on the floor is fine; keep the same way next time.")
        }
    }

    static func value(_ k: SelfTests.Kind, _ v: Double) -> String {
        k == .sixMinuteWalk ? String(localized: "\(Int(v.rounded())) m") : String(localized: "Done: \(Int(v.rounded()))")
    }

    static func direction(_ d: SelfTests.Direction) -> String {
        switch d {
        case .better: return String(localized: "Better than last time")
        case .same: return String(localized: "About the same as last time")
        case .lower: return String(localized: "Lower than last time")
        case .first: return String(localized: "Your first time, the start to compare with")
        }
    }

    static var notYet: String { String(localized: "Not done yet") }
    static var start: String { String(localized: "Start") }
    static var enter: String { String(localized: "Enter") }
    static var finishWorkoutFirst: String { String(localized: "Finish the running workout first to start the walk.") }
    static var save: String { String(localized: "Save") }
}

/// The words of equipment places (Q73), shared with the Android core.
enum EquipmentPlaceText {
    static func name(_ p: EquipmentProfiles.Place) -> String {
        switch p {
        case .gym: return String(localized: "Gym")
        case .home: return String(localized: "Home")
        case .away: return String(localized: "Away")
        }
    }
    static var placesTitle: String { String(localized: "Places") }
    static var todayTitle: String { String(localized: "Today") }
    static var usual: String { String(localized: "Usual equipment") }
    static var saveHere: String { String(localized: "Save current") }
    static var use: String { String(localized: "Use") }
    static var nothingSaved: String { String(localized: "Nothing saved yet") }
    static var note: String {
        String(localized: "Save your selection for each place. Today's choice lasts until midnight; the plan, the swaps and the exercise list follow it.")
    }
}
