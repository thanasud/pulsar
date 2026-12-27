import Foundation
import StrandAnalytics
import WhoopStore

// YearLetterText.swift: the words of the year letter (wave 2, package W2-4), written once for both phones from the
// figures `YearReview` builds. Shared with the core (`NoopCoreJNI/Sources/NoopCore/Shared`), so Android's inbox and
// letter page show the same letter. The page is `YearLetterPage`: key figures, a chart per area and few words. The
// sentences of `prose` are for the coach, whose chat about the letter starts from them; each states a figure with what
// it rests on (days, nights, sessions). Nothing praises, judges or diagnoses. Analysis migration required: no.

enum YearLetterText {
    /// The letter's title and one short line of figures for the inbox; the letter itself is `YearLetterPage`.
    static func words(_ n: [String: Double]) -> AppMessageText.Words {
        let year = String(Int(n["year"] ?? 0))
        let full = (n["full"] ?? 0) == 1
        let title = full ? String(localized: "Your year with Forge: \(year)")
                         : String(localized: "Your year so far: \(year)")
        let days = int(n, "dataDays") ?? 0
        var line = [String(localized: "Days with data: \(days).")]
        if let night = n["sleepMedian"] { line.append(String(localized: "Typical night: \(AppMessageText.clock(night)).")) }
        if let sessions = int(n, "sessions"), sessions > 0 { line.append(String(localized: "Training sessions: \(sessions).")) }
        return AppMessageText.Words(title: title, body: line.joined(separator: " "))
    }

    /// The letter in sentences, one paragraph each: what the coach reads when the wearer talks about it.
    static func prose(_ n: [String: Double]) -> [String] {
        let year = String(Int(n["year"] ?? 0))
        let full = (n["full"] ?? 0) == 1
        let paragraphs = [basis(n, year: year, full: full), sleep(n), charge(n), effort(n), training(n), change(n),
                          goals(n), String(localized: "These are the figures as Forge stored them. They describe the year; they are no verdict on it.")]
        return paragraphs.compactMap { $0 }
    }

    static func int(_ n: [String: Double], _ key: String) -> Int? { n[key].map { Int($0.rounded()) } }

    /// The month's name in the language in force, standing alone ("January").
    static func monthName(_ month: Int) -> String {
        let f = DateFormatter()
        f.locale = AppLanguage.activeLocale
        let names = f.standaloneMonthSymbols ?? []
        return (1...names.count).contains(month) ? names[month - 1] : ""
    }

    private static func basis(_ n: [String: Double], year: String, full: Bool) -> String {
        let days = int(n, "dataDays") ?? 0, nights = int(n, "nights") ?? 0
        let held = full
            ? String(localized: "Days of \(year) with data in Forge: \(days). Nights recorded among them: \(nights).")
            : String(localized: "Days of \(year) so far with data in Forge: \(days). Nights recorded among them: \(nights).")
        return held + " " + String(localized: "Every figure below comes from those days.")
    }

    private static func sleep(_ n: [String: Double]) -> String? {
        guard let median = n["sleepMedian"], let nights = int(n, "nights") else { return nil }
        var text = String(localized: "A typical night lasted \(AppMessageText.clock(median)), the middle of \(nights) recorded nights.")
        if let fm = int(n, "sleepFromMonth"), let fv = n["sleepFromMin"], let fc = int(n, "sleepFromNights"),
           let tm = int(n, "sleepToMonth"), let tv = n["sleepToMin"], let tc = int(n, "sleepToNights") {
            text += " " + String(localized: "In \(monthName(fm)) it was \(AppMessageText.clock(fv)) (\(fc) nights), in \(monthName(tm)) \(AppMessageText.clock(tv)) (\(tc) nights).")
        }
        return text
    }

    private static func charge(_ n: [String: Double]) -> String? {
        var parts: [String] = []
        if let hm = int(n, "chargeHighMonth"), let hv = int(n, "chargeHighMean"), let hd = int(n, "chargeHighDays"),
           let lm = int(n, "chargeLowMonth"), let lv = int(n, "chargeLowMean"), let ld = int(n, "chargeLowDays") {
            parts.append(String(localized: "Charge was highest in \(monthName(hm)), \(hv) on average over \(hd) days, and lowest in \(monthName(lm)), \(lv) over \(ld) days."))
        }
        if let lo = int(n, "chargeLow"), let hi = int(n, "chargeHigh"), let days = int(n, "chargeDays") {
            parts.append(String(localized: "On half of the \(days) days with a Charge it lay between \(lo) and \(hi)."))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private static func effort(_ n: [String: Double]) -> String? {
        guard let lo = n["effortLow"], let hi = n["effortHigh"], let days = int(n, "effortDays") else { return nil }
        let scale = UnitPrefs.currentEffortScale()
        let low = UnitFormatter.effortWithScale(lo, scale: scale), high = UnitFormatter.effortWithScale(hi, scale: scale)
        return String(localized: "On half of the \(days) days with an Effort it lay between \(low) and \(high).")
    }

    private static func training(_ n: [String: Double]) -> String? {
        guard let sessions = int(n, "sessions") else { return nil }
        guard sessions > 0 else { return String(localized: "No training session was recorded.") }
        let hours = Int(((n["trainingMin"] ?? 0) / 60).rounded())
        return String(localized: "Training sessions recorded: \(sessions), about \(hours) hours in all.")
    }

    private static func change(_ n: [String: Double]) -> String? {
        guard let raw = int(n, "changeMeasure"), let measure = YearReview.ChangeMeasure(rawValue: raw),
              let fm = int(n, "changeFromMonth"), let from = int(n, "changeFrom"), let fc = int(n, "changeFromCount"),
              let tm = int(n, "changeToMonth"), let to = int(n, "changeTo"), let tc = int(n, "changeToCount") else { return nil }
        let a = monthName(fm), b = monthName(tm)
        switch measure {
        case .restingHR:
            return String(localized: "The biggest change was in resting heart rate: \(from) beats a minute in \(a) (\(fc) nights), \(to) in \(b) (\(tc) nights).")
        case .hrv:
            return String(localized: "The biggest change was in heart rate variability: \(from) ms in \(a) (\(fc) nights), \(to) ms in \(b) (\(tc) nights).")
        case .trainingMinutesPerWeek:
            return String(localized: "The biggest change was in training time: about \(from) minutes a week in \(a) (\(fc) sessions), about \(to) in \(b) (\(tc) sessions).")
        }
    }

    private static func goals(_ n: [String: Double]) -> String? {
        let achieved = int(n, "goalsAchieved") ?? 0, waypoints = int(n, "waypoints") ?? 0
        guard achieved > 0 || waypoints > 0 else { return nil }
        return String(localized: "Goals reached: \(achieved). Waypoints passed on the way: \(waypoints).")
    }

    /// The goals closed as reached in `year` and the waypoints first passed in it, from the stored goals.
    static func goals(_ goals: [CoachGoal], year: Int, calendar: Calendar = .current) -> YearReview.Goals {
        let calendar = calendar.gregorianForDayKeys
        func inYear(_ date: Date?) -> Bool { date.map { calendar.component(.year, from: $0) == year } ?? false }
        let achieved = goals.filter { $0.closure?.kind == .achieved && inYear($0.closure?.date) }.count
        let waypoints = goals.flatMap(\.milestones).filter { inYear($0.achievedAt) }.count
        return YearReview.Goals(achieved: achieved, waypoints: waypoints)
    }
}

/// The year letter as its page lays it out, the same on both phones: four key figures, an area each for sleep, Charge
/// and training with a bar per month on a labelled scale, the biggest change and the goals. Every word and figure is
/// written here; the phones only draw. Built from `YearReview.Letter.numbers`.
struct YearLetterPage: Equatable, Encodable {
    struct Tile: Equatable, Encodable { let id: String, label: String, value: String }
    struct Fact: Equatable, Encodable { let label: String, value: String, detail: String? }
    /// One month: its letter under the axis and its height as a share of the scale; nil leaves a gap.
    struct Bar: Equatable, Encodable { let label: String, share: Double?, highest: Bool }
    struct Chart: Equatable, Encodable {
        let caption: String
        let bars: [Bar]
        /// The scale from the top to nought: top, middle, bottom.
        let axis: [String]
        /// The caption and the months with their figures in words, for a screen reader.
        let spoken: String
    }
    /// `id` ("sleep", "charge", "training") picks the colour.
    struct Section: Equatable, Encodable { let id: String, title: String, chart: Chart?, facts: [Fact] }
    struct Change: Equatable, Encodable {
        let title: String, measure: String, fromMonth: String, from: String, toMonth: String, to: String, unit: String
    }

    let year: String
    let heading: String
    let tiles: [Tile]
    let sections: [Section]
    let change: Change?
    let goals: [Fact]
    let basis: String

    init(_ n: [String: Double]) {
        func int(_ key: String) -> Int? { YearLetterText.int(n, key) }
        let full = (n["full"] ?? 0) == 1
        year = String(int("year") ?? 0)
        heading = full ? String(localized: "Your year with Forge") : String(localized: "Your year so far")

        let sessions = int("sessions") ?? 0
        func hours(_ minutes: Double) -> String { String(localized: "\(Int((minutes / 60).rounded())) h") }
        var tiles = [Tile(id: "days", label: String(localized: "Days with data"), value: "\(int("dataDays") ?? 0)")]
        if let night = n["sleepMedian"] {
            tiles.append(Tile(id: "sleep", label: String(localized: "Typical night"), value: AppMessageText.clock(night)))
        }
        if sessions > 0 {
            tiles.append(Tile(id: "training", label: String(localized: "Training sessions"), value: "\(sessions)"))
            tiles.append(Tile(id: "training", label: String(localized: "Training time"), value: hours(n["trainingMin"] ?? 0)))
        }
        self.tiles = tiles

        // One span of months for all charts, so a month stands at the same place in each: the whole year in a full
        // letter, the first to the last month with figures in one so far.
        func months(_ key: String) -> [Int: Double] {
            var found: [Int: Double] = [:]
            for m in 1...12 { found[m] = n["\(key)\(m)"] }
            return found
        }
        let sleep = months(YearReview.MonthKey.sleep), charge = months(YearReview.MonthKey.charge)
        let training = months(YearReview.MonthKey.trainingMin)
        let known = Array(sleep.keys) + Array(charge.keys) + Array(training.keys)
        let span = full ? 1...12 : (known.min() ?? 1)...(known.max() ?? 1)

        func chart(_ caption: String, _ values: [Int: Double], axis: (Double) -> String,
                   spoken: (Double) -> String, steps: [Double]) -> Chart? {
            guard values.count >= 2, let most = values.values.max(), most > 0 else { return nil }
            let top = steps.first { $0 >= most } ?? most
            return Chart(caption: caption,
                         bars: span.map { m in
                             Bar(label: Self.monthLetter(m), share: values[m].map { max(0, $0) / top }, highest: values[m] == most)
                         },
                         axis: [axis(top), axis(top / 2), axis(0)],
                         spoken: caption + ". " + values.keys.sorted().map { "\(YearLetterText.monthName($0)) \(spoken(values[$0] ?? 0))" }
                            .joined(separator: ", "))
        }
        /// The months with the most and the least, nil when they are the same or read the same.
        func ends(_ values: [Int: Double]) -> (high: Int, low: Int)? {
            let months = values.keys.sorted()
            guard let high = months.max(by: { values[$0]! < values[$1]! }), let low = months.min(by: { values[$0]! < values[$1]! }),
                  high != low, values[high]!.rounded() != values[low]!.rounded() else { return nil }
            return (high, low)
        }

        var sections: [Section] = []
        if n["sleepMedian"] != nil {
            let facts = ends(sleep).map { e in [
                Fact(label: String(localized: "Longest: \(YearLetterText.monthName(e.high))"),
                     value: AppMessageText.clock(sleep[e.high] ?? 0), detail: nil),
                Fact(label: String(localized: "Shortest: \(YearLetterText.monthName(e.low))"),
                     value: AppMessageText.clock(sleep[e.low] ?? 0), detail: nil),
            ] } ?? []
            let drawn = chart(String(localized: "Typical night per month"), sleep,
                              axis: { String(localized: "\(Int($0 / 60)) h") }, spoken: { AppMessageText.clock($0) },
                              steps: stride(from: 120.0, through: 1440, by: 120).map { $0 })
            if drawn != nil || !facts.isEmpty {
                sections.append(Section(id: "sleep", title: String(localized: "Sleep"), chart: drawn, facts: facts))
            }
        }
        var chargeFacts: [Fact] = []
        if let hm = int("chargeHighMonth"), let hv = int("chargeHighMean"), let hd = int("chargeHighDays"),
           let lm = int("chargeLowMonth"), let lv = int("chargeLowMean"), let ld = int("chargeLowDays") {
            chargeFacts.append(Fact(label: String(localized: "Highest: \(YearLetterText.monthName(hm))"), value: "\(hv)",
                                    detail: String(localized: "\(hd) days")))
            chargeFacts.append(Fact(label: String(localized: "Lowest: \(YearLetterText.monthName(lm))"), value: "\(lv)",
                                    detail: String(localized: "\(ld) days")))
        }
        if let lo = int("chargeLow"), let hi = int("chargeHigh") {
            chargeFacts.append(Fact(label: String(localized: "On half of all days"),
                                    value: String(localized: "\(String(lo)) to \(String(hi))"), detail: nil))
        }
        if !chargeFacts.isEmpty {
            sections.append(Section(id: "charge", title: String(localized: "Charge"),
                                    chart: chart(String(localized: "Average per month"), charge, axis: { "\(Int($0))" },
                                                 spoken: { "\(Int($0.rounded()))" }, steps: [20, 40, 60, 80, 100]),
                                    facts: chargeFacts))
        }
        var trainingFacts: [Fact] = []
        if let most = ends(training)?.high {
            trainingFacts.append(Fact(label: String(localized: "Most: \(YearLetterText.monthName(most))"),
                                      value: hours(training[most] ?? 0),
                                      detail: int("\(YearReview.MonthKey.sessions)\(most)").map { String(localized: "\($0) sessions") }))
        }
        if let lo = n["effortLow"], let hi = n["effortHigh"] {
            let scale = UnitPrefs.currentEffortScale()
            trainingFacts.append(Fact(label: String(localized: "Effort"),
                                      value: String(localized: "\(UnitFormatter.effortDisplay(lo, scale: scale)) to \(UnitFormatter.effortDisplay(hi, scale: scale))"),
                                      detail: String(localized: "On half of all days")))
        }
        if sessions > 0 || !trainingFacts.isEmpty {
            let drawn = chart(String(localized: "Hours per month"), training, axis: { String(localized: "\(Int($0 / 60)) h") },
                              spoken: hours,
                              steps: [2, 4, 6, 8, 10, 20, 30, 40, 50, 60, 80, 100, 150, 200, 300].map { $0 * 60 })
            if drawn != nil || !trainingFacts.isEmpty {
                sections.append(Section(id: "training", title: String(localized: "Training"), chart: drawn, facts: trainingFacts))
            }
        }
        self.sections = sections

        if let raw = int("changeMeasure"), let measure = YearReview.ChangeMeasure(rawValue: raw),
           let fm = int("changeFromMonth"), let from = int("changeFrom"), let tm = int("changeToMonth"), let to = int("changeTo") {
            let name: String, unit: String
            switch measure {
            case .restingHR: name = String(localized: "Resting heart rate"); unit = String(localized: "bpm")
            case .hrv: name = String(localized: "Heart rate variability"); unit = String(localized: "ms")
            case .trainingMinutesPerWeek: name = String(localized: "Training time"); unit = String(localized: "min/week")
            }
            change = Change(title: String(localized: "Biggest change"), measure: name, fromMonth: YearLetterText.monthName(fm),
                            from: "\(from)", toMonth: YearLetterText.monthName(tm), to: "\(to)", unit: unit)
        } else { change = nil }

        let achieved = int("goalsAchieved") ?? 0, waypoints = int("waypoints") ?? 0
        goals = [achieved > 0 ? Fact(label: String(localized: "Goals reached"), value: "\(achieved)", detail: nil) : nil,
                 waypoints > 0 ? Fact(label: String(localized: "Waypoints passed"), value: "\(waypoints)", detail: nil) : nil]
            .compactMap { $0 }
        basis = String(localized: "Every figure comes from the days with data in Forge. A month with fewer than ten days of data has no bar.")
    }

    /// The month's single letter under the axis ("J").
    private static func monthLetter(_ month: Int) -> String {
        let f = DateFormatter()
        f.locale = AppLanguage.activeLocale
        let names = f.veryShortStandaloneMonthSymbols ?? []
        return (1...max(1, names.count)).contains(month) && !names.isEmpty ? names[month - 1] : ""
    }
}
