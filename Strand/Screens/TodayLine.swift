import Foundation
import StrandAnalytics

/// The line above Today's rings (owner, 2026-12-29): it follows the time of day and what was really measured, and each
/// day brings another one. A quote stands there at midday. The advice itself is unchanged: a tap opens it, and wherever
/// it has something to say that must be read as written (a warning sign, a body fighting something, a night that is not
/// in yet, a plan for today) its own headline stays.
struct TodayLine: Equatable {
    let text: String
    /// Whose words a quote is.
    var by: String? = nil

    enum Moment: Int, CaseIterable { case waking, morning, midday, afternoon, evening, bedtime, late }

    struct Input {
        var now: Date
        var advice: MorningAdviceReading
        /// Today's own scores; nil when none or carried over from another day.
        var recovery: Double?
        var sleep: Double?
        /// Strain and its target on the stored axis.
        var strain: Double?
        var target: ClosedRange<Double>?
        /// When last night ended, and tonight's planned bedtime.
        var woke: Date?
        var bedtime: Date?
        /// The Recovery of the thirteen days before today, yesterday first, nil for a day without one. Asked for only
        /// after waking.
        var earlierRecovery: () -> [Double?] = { [] }
        var calendar = Calendar.current
    }

    static func resolve(_ input: Input) -> TodayLine {
        let advice = TodayLine(text: TrainingGuidanceText.headline(input.advice))
        let moment = moment(input)
        guard !keepsAdvice(input.advice, at: moment) else { return advice }
        let lines = lines(input, at: moment)
        guard !lines.isEmpty else { return advice }
        // Counted by day, so the lines of a list take turns, and shifted by moment, so one list says two things a day.
        let day = input.calendar.ordinality(of: .day, in: .era, for: input.now.addingTimeInterval(-4 * 3_600)) ?? 0
        return lines[(day + moment.rawValue * 3) % lines.count]
    }

    // MARK: When

    static func moment(_ input: Input) -> Moment {
        let hour = input.calendar.component(.hour, from: input.now)
        // The first two hours after waking, whenever that is.
        if let woke = input.woke, (0..<7_200).contains(input.now.timeIntervalSince(woke)) { return .waking }
        // From an hour and a quarter before the planned bedtime to an hour past it.
        let left = input.bedtime?.timeIntervalSince(input.now)
        if let left, (-3_600..<4_500).contains(left) { return .bedtime }
        if hour < 5 || (hour >= 20 && (left ?? 0) < -3_600) { return .late }
        if left == nil, hour >= 22 { return .bedtime }
        switch hour {
        case ..<11: return .morning
        case ..<14: return .midday
        case ..<18: return .afternoon
        default: return .evening
        }
    }

    // MARK: Which

    /// Where the advice's own words stay. A warning sign, an illness and a strained week keep them all day.
    private static func keepsAdvice(_ advice: MorningAdviceReading, at moment: Moment) -> Bool {
        switch advice.reason {
        case .safety, .illness, .strainedRecovery: return true
        default: break
        }
        let early = moment == .waking || moment == .morning
        if advice.state == .waitingForNight { return early }
        // Once trained, what to train is settled.
        guard advice.state != .done else { return false }
        switch advice.reason {
        case .noNight: return early
        case .planned, .plannedShorter, .behindGoal, .cardioWellAbove, .strengthWellAbove:
            return moment == .morning || moment == .afternoon
        default: return false
        }
    }

    private static func lines(_ input: Input, at moment: Moment) -> [TodayLine] {
        // One lane alone well above usual leaves the other free, so that day is not a gentle one.
        let gentle = (input.recovery ?? 100) < MorningAdvice.lowCharge
            || (input.advice.stance != .steady && input.advice.stance != .push && input.advice.limitedLane == nil)
        let easy = (input.recovery ?? 100) < MorningAdvice.lowCharge ? easy + lowBattery : easy
        let done = input.advice.state == .done
        let weekday = input.calendar.component(.weekday, from: input.now)
        switch moment {
        case .waking: return plain(gentle ? easy : waking(input))
        case .morning:
            if done { return plain(trained) }
            return plain(gentle ? easy : weekday == 2 ? monday : weekday == 1 || weekday == 7 ? weekend : morning)
        case .midday: return quotes
        case .afternoon:
            if let after = afterStrain(input, done: done, gentle: gentle) { return plain(after) }
            return plain(gentle ? easy : afternoon)
        case .evening:
            if let strain = input.strain, let target = input.target, strain > target.upperBound {
                return plain(gentle ? enough : enough + above)
            }
            if done { return plain(trained + trainedEvening) }
            return plain(weekday == 6 ? friday : gentle ? evening : evening + stillTime)
        case .bedtime: return plain(bedtime)
        case .late: return plain(late)
        }
    }

    private static func waking(_ input: Input) -> [String] {
        guard let recovery = input.recovery else { return morning }
        // From here on the ring under it calls the night good.
        let sleptWell = (input.sleep ?? 0) >= 70
        guard recovery >= MorningAdvice.highCharge else { return sleptWell ? middle + goodNight : middle }
        // What stands out against the days before is said first.
        let earlier = input.earlierRecovery()
        let known = earlier.compactMap { $0 }
        if known.count >= 10, let best = known.max(), recovery > best { return twoWeekBest }
        let row = earlier.prefix { ($0 ?? 0) >= MorningAdvice.highCharge }.count + 1
        // Said on the third, the fifth and the seventh, so it stays news.
        if row == 3 || row == 5 || row == 7 { return [String(localized: "\(row) strong mornings in a row")] }
        return sleptWell ? prime : recovered
    }

    /// What the day's Strain says once there is something to say.
    private static func afterStrain(_ input: Input, done: Bool, gentle: Bool) -> [String]? {
        if let strain = input.strain, let target = input.target {
            if strain > target.upperBound { return gentle ? enough : enough + above }
            if strain >= target.lowerBound { return within }
        }
        return done ? trained : nil
    }

    private static func plain(_ texts: [String]) -> [TodayLine] { texts.map { TodayLine(text: $0) } }

    // MARK: After waking

    /// Recovery green and a good night.
    static var prime: [String] { [
        String(localized: "You're in prime"),
        String(localized: "All systems go"),
        String(localized: "Fully charged, no cable needed"),
        String(localized: "Your body says yes"),
        String(localized: "Main character energy"),
        String(localized: "Somebody slept properly"),
        String(localized: "Slept well, recovered well. Show-off."),
        String(localized: "Today has your name on it"),
        String(localized: "Factory settings restored"),
        String(localized: "Ready before the coffee"),
        String(localized: "The good version of you showed up"),
        String(localized: "Green light, top to bottom"),
        String(localized: "You woke up like this"),
        String(localized: "Pick something fun today"),
    ] }

    /// Recovery green, the night not outstanding or not known.
    static var recovered: [String] { [
        String(localized: "Recovered and ready"),
        String(localized: "Your body did its homework"),
        String(localized: "Green morning. Use it."),
        String(localized: "Good to go"),
        String(localized: "Plenty in the tank today"),
        String(localized: "Strong start"),
        String(localized: "Your heart had a good night"),
        String(localized: "Today can take a bit more"),
        String(localized: "Legs loaded, head clear"),
        String(localized: "The green suits you"),
    ] }

    static var twoWeekBest: [String] { [
        String(localized: "Your best Recovery in two weeks"),
        String(localized: "Two-week high. Enjoy it."),
        String(localized: "Best morning in two weeks. What did you do?"),
    ] }

    /// Recovery in the middle.
    static var middle: [String] { [
        String(localized: "Solid, not spectacular. That works."),
        String(localized: "Steady hands today"),
        String(localized: "Half full is still full enough"),
        String(localized: "Warm up first, decide later"),
        String(localized: "Middle gear is a gear too"),
        String(localized: "Not every day is a record day"),
        String(localized: "Enough in the tank for a normal day"),
        String(localized: "Slow start, fair finish"),
        String(localized: "Ease in, then see"),
        String(localized: "A good day to be consistent"),
        String(localized: "Cruise control is allowed"),
    ] }

    /// Beside `middle` when the night was good.
    static var goodNight: [String] { [
        String(localized: "The sleep was good. That's the hard part."),
        String(localized: "Good night banked, steady day ahead"),
    ] }

    /// The advice is to go easy: said kindly, and it stays the same advice.
    static var easy: [String] { [
        String(localized: "Go gently today"),
        String(localized: "Today is for small wins"),
        String(localized: "Be the tortoise today"),
        String(localized: "Rest is part of the training"),
        String(localized: "Soft day. No apologies."),
        String(localized: "A walk, some water, an early night"),
        String(localized: "Your only job today: take it easy"),
        String(localized: "Slow is a speed too"),
        String(localized: "No medals for pushing through today"),
        String(localized: "Save the heroics for another day"),
    ] }

    /// Beside `easy` when Recovery itself is low.
    static var lowBattery: [String] { [
        String(localized: "Low battery mode, and that's fine"),
        String(localized: "Recharge first, conquer later"),
    ] }

    // MARK: Through the day

    static var morning: [String] { [
        String(localized: "The day is wide open"),
        String(localized: "Water first, world second"),
        String(localized: "Go find some daylight"),
        String(localized: "The hardest part is your shoes"),
        String(localized: "Just do the first ten minutes"),
        String(localized: "Nobody regrets the walk"),
        String(localized: "Start before you feel ready"),
        String(localized: "One good decision before noon"),
        String(localized: "Coffee is not a warm-up"),
        String(localized: "Make it a day worth measuring"),
        String(localized: "Your strap is watching. Kindly."),
        String(localized: "Small steps still count as steps"),
        String(localized: "Stretch like nobody's filming"),
        String(localized: "Move a little, brag a lot"),
    ] }

    static var monday: [String] { [
        String(localized: "Monday, meet your match"),
        String(localized: "New week, clean page"),
        String(localized: "Monday is just a warm-up day"),
        String(localized: "Start the week on your feet"),
        String(localized: "Be the reason Monday is nervous"),
    ] }

    static var weekend: [String] { [
        String(localized: "Weekend legs are the best legs"),
        String(localized: "No meetings, just movement"),
        String(localized: "Weekend: all yours"),
        String(localized: "Take yourself outside today"),
        String(localized: "Pancakes first, plans second"),
    ] }

    static var afternoon: [String] { [
        String(localized: "The afternoon is still yours"),
        String(localized: "Ten minutes beats zero"),
        String(localized: "Stairs count. Just saying."),
        String(localized: "Your shoes miss you"),
        String(localized: "A walk would look good on you"),
        String(localized: "Window open, shoulders down"),
        String(localized: "Plenty of day left"),
        String(localized: "Beat the slump on foot"),
        String(localized: "Your legs are asking what's next"),
        String(localized: "Sitting is not a sport. Yet."),
        String(localized: "There's a workout-shaped hole in today"),
        String(localized: "Snack, stretch, repeat"),
    ] }

    static var trained: [String] { [
        String(localized: "Work done"),
        String(localized: "Session in the books"),
        String(localized: "That counts"),
        String(localized: "You showed up. That's the trick."),
        String(localized: "Done beats perfect"),
        String(localized: "Sweat now, smug later"),
        String(localized: "Signed, sealed, sweated"),
        String(localized: "Now eat something good"),
        String(localized: "One more brick laid"),
        String(localized: "Future you says thanks"),
        String(localized: "You did the thing"),
        String(localized: "Excuses: 0. You: 1."),
    ] }

    /// Strain inside today's target.
    static var within: [String] { [
        String(localized: "Right on target"),
        String(localized: "Sweet spot found"),
        String(localized: "That's the dose for today"),
        String(localized: "Not too much, not too little"),
        String(localized: "Nicely judged"),
        String(localized: "Bullseye. Everything else is a bonus."),
        String(localized: "Exactly what today asked for"),
        String(localized: "Goldilocks would be proud"),
    ] }

    /// Strain past today's target: enough for today.
    static var enough: [String] { [
        String(localized: "That was plenty"),
        String(localized: "The rest of today is for recovery"),
        String(localized: "You emptied the tank. Now refill it."),
        String(localized: "Big day, big dinner, big sleep"),
    ] }

    /// Beside `enough` on a day that was not meant to be a gentle one.
    static var above: [String] { [
        String(localized: "More than today asked for. Respect."),
        String(localized: "Big day in the books"),
        String(localized: "Your legs filed for overtime"),
        String(localized: "Okay, we get it. You're fit."),
    ] }

    static var evening: [String] { [
        String(localized: "You did enough today"),
        String(localized: "Slow down, the day is done"),
        String(localized: "Dim the lights, keep the mood"),
        String(localized: "Tomorrow starts with tonight"),
        String(localized: "Nothing left to prove today"),
        String(localized: "Take the long way home"),
        String(localized: "Be boring tonight. In a good way."),
        String(localized: "Shoulders down, day over"),
        String(localized: "Dinner is a team sport"),
        String(localized: "The sofa has been patient"),
    ] }

    static var trainedEvening: [String] { [
        String(localized: "You earned the sofa"),
        String(localized: "Trained today. Feet up tonight."),
    ] }

    static var stillTime: [String] { [
        String(localized: "An evening walk still counts"),
        String(localized: "Lace up or lie down, both are fine"),
        String(localized: "Still time for a short one"),
    ] }

    static var friday: [String] { [
        String(localized: "Friday. You made it."),
        String(localized: "Friday night, early night? Radical."),
        String(localized: "Friday. Finish it well."),
        String(localized: "Week done. Exhale."),
    ] }

    // MARK: Night

    static var bedtime: [String] { [
        String(localized: "Your pillow is calling"),
        String(localized: "Tomorrow's Recovery starts now"),
        String(localized: "Land the plane"),
        String(localized: "Go be horizontal"),
        String(localized: "Sleep is free. Take lots."),
        String(localized: "The comeback happens overnight"),
        String(localized: "Close the tabs, also the ones in your head"),
        String(localized: "Cool room, dark room, good night"),
        String(localized: "Your dreams are buffering"),
        String(localized: "Phone down, eyes shut"),
        String(localized: "Bed is the best gym tonight"),
        String(localized: "Nothing good is on after this"),
        String(localized: "Go to bed like you mean it"),
    ] }

    static var late: [String] { [
        String(localized: "Still up? Your bed misses you"),
        String(localized: "The moon has this covered"),
        String(localized: "This can wait until daylight"),
        String(localized: "Bed. Now. With love."),
        String(localized: "Tomorrow you is writing a complaint"),
        String(localized: "It's never just one more scroll"),
        String(localized: "Even your phone charges at night"),
        String(localized: "Only owls are impressed"),
        String(localized: "Whatever it is, it looks better after sleep"),
        String(localized: "The fridge is closed. So are you."),
    ] }

    // MARK: Quote of the day

    /// Old enough to belong to everyone, and only lines whose source is known. Names are not translated.
    static var quotes: [TodayLine] { [
        TodayLine(text: String(localized: "“A journey of a thousand miles begins with a single step.”"), by: "Lao Tzu"),
        TodayLine(text: String(localized: "“Little strokes fell great oaks.”"), by: "Benjamin Franklin"),
        TodayLine(text: String(localized: "“Energy is eternal delight.”"), by: "William Blake"),
        TodayLine(text: String(localized: "“Fall seven times, stand up eight.”"), by: String(localized: "Japanese proverb")),
        TodayLine(text: String(localized: "“The readiness is all.”"), by: "William Shakespeare"),
        TodayLine(text: String(localized: "“Make haste slowly.”"), by: "Augustus"),
        TodayLine(text: String(localized: "“The best way out is always through.”"), by: "Robert Frost"),
        TodayLine(text: String(localized: "“Well begun is half done.”"), by: String(localized: "Greek proverb")),
        TodayLine(text: String(localized: "“I am large, I contain multitudes.”"), by: "Walt Whitman"),
        TodayLine(text: String(localized: "“Fortune favours the bold.”"), by: "Virgil"),
        TodayLine(text: String(localized: "“Nothing great was ever achieved without enthusiasm.”"), by: "Ralph Waldo Emerson"),
        TodayLine(text: String(localized: "“To strive, to seek, to find, and not to yield.”"), by: "Alfred Tennyson"),
        TodayLine(text: String(localized: "“A sound mind in a sound body.”"), by: "Juvenal"),
        TodayLine(text: String(localized: "“Slow and steady wins the race.”"), by: String(localized: "Aesop's tortoise")),
        TodayLine(text: String(localized: "“I dwell in Possibility.”"), by: "Emily Dickinson"),
        TodayLine(text: String(localized: "“The drop hollows the stone.”"), by: "Ovid"),
        TodayLine(text: String(localized: "“Rome wasn't built in a day.”"), by: String(localized: "French proverb")),
        TodayLine(text: String(localized: "“Seize the day.”"), by: "Horace"),
        TodayLine(text: String(localized: "“He that can have patience can have what he will.”"), by: "Benjamin Franklin"),
        TodayLine(text: String(localized: "“Smooth seas never made a skilled sailor.”"), by: String(localized: "Proverb")),
        TodayLine(text: String(localized: "“If you want to go far, go together.”"), by: String(localized: "Proverb")),
    ] }
}
