import Foundation
import StrandCore

/// The words of "How accurate is Forge?" (wave 2 of the Forge round of 2026-12-17), one text for both phones: the
/// iPhone and the Mac read it in `AccuracyView`, Android through the core op `accuracy.page` (`CoreAccuracy`). The
/// facts, figures and lab sets are the core's (`AccuracyClaims`); this file only says them in plain words, so the
/// two pages cannot disagree on a number.
///
/// Figures are rounded to whole numbers here and nowhere else. Every sleep figure names the lab set it rests on;
/// a heart figure has no lab check behind it and says so. No sentence names or compares another app.
///
/// Analysis migration required: no. Presentation only.
enum AccuracyText {
    struct Row: Equatable, Encodable {
        /// `AccuracyClaims.Claim` raw value.
        let id: String
        let title: String
        let text: String
        /// One line per lab set the figure rests on: its name and size.
        let basis: [String]
        /// What the figure does not cover, when there is more to say than the section's own limits.
        let limit: String?
        /// A web page the row opens (the open source code).
        let link: String?
    }

    struct Section: Equatable, Encodable {
        /// `AccuracyClaims.Section` raw value.
        let id: String
        let title: String
        let note: String?
        let rows: [Row]
        /// The lab sets the section's rows rest on, once each, every line naming the rows it stands behind. The page
        /// shows these at the section's end instead of repeating a row's `basis` under every row (unslop 2026-12-18).
        let sources: [String]
    }

    struct Page: Equatable, Encodable {
        let title: String
        let intro: String
        let sections: [Section]
        let footer: String
    }

    static func page() -> Page {
        Page(title: title,
             intro: String(localized: "What was checked against a sleep lab and what was not. Every figure says what it rests on."),
             sections: AccuracyClaims.Section.allCases.map(section),
             footer: String(localized: "Forge is not a medical device. These figures say how well its calculation matched a sleep lab, nothing more."))
    }

    /// The page's name, also the label of the rows that open it.
    static var title: String { String(localized: "How accurate is Forge?") }

    /// The line on the onboarding page that introduces the scores.
    static var onboardingLink: String { String(localized: "How accurate is this? Read more here") }

    /// The Settings row's second line.
    static var settingsDetail: String { String(localized: "What was checked in a sleep lab and what was not.") }

    static func section(_ s: AccuracyClaims.Section) -> Section {
        let title: String, note: String?
        switch s {
        case .sleep:
            title = String(localized: "Sleep")
            note = String(localized: "People scored each lab night from brain waves. Forge's own sleep calculation ran over the same recordings and was compared with them night by night.")
        case .heart:
            title = String(localized: "Heart")
            note = String(localized: "What each heart figure is. None of them was compared with a lab measurement here.")
        case .unknowns:
            title = String(localized: "What we don't know")
            note = nil
        case .yourData:
            title = String(localized: "Your data")
            note = nil
        }
        let claims = AccuracyClaims.claims(in: s)
        let rows = claims.map(row)
        return Section(id: s.rawValue, title: title, note: note, rows: rows, sources: sources(claims, rows))
    }

    /// One line per lab set that any of [claims] rests on, in the order of `AccuracyClaims.Dataset`: the set as a row
    /// names it, then the titles of the rows it stands behind, so every figure still says what it rests on.
    static func sources(_ claims: [AccuracyClaims.Claim], _ rows: [Row]) -> [String] {
        AccuracyClaims.Dataset.allCases.compactMap { set -> String? in
            let titles = zip(claims, rows).filter { $0.0.datasets.contains(set) }.map { $0.1.title }
            guard !titles.isEmpty else { return nil }
            let list = titles.joined(separator: ", ")
            return String(localized: "\(basis(set)). Used for: \(list)")
        }
    }

    static func row(_ claim: AccuracyClaims.Claim) -> Row {
        typealias F = AccuracyClaims.Figures
        let title: String, text: String
        var limit: String?
        switch claim {
        case .sleepStart:
            title = String(localized: "Falling asleep")
            text = String(localized: "On a typical night Forge starts your sleep about \(whole(F.onsetEarlyMedianMinutes)) minutes earlier than the lab.")
            limit = String(localized: "Lying still while awake looks like sleep to the wrist.")
        case .wakeUp:
            title = String(localized: "Waking up")
            text = String(localized: "On a typical night Forge's wake-up time matches the lab's to the minute.")
        case .sleepTime:
            let counts = AccuracyClaims.Dataset.allCases.compactMap { F.sleepOvercountMinutes[$0] }.map(whole)
            title = String(localized: "Time asleep")
            text = String(localized: "On average Forge counts \(counts.min() ?? 0) to \(counts.max() ?? 0) minutes more sleep than the lab, depending on the lab set. A single night can be off by about \(whole(F.sleepTimeNightErrorMinutes)) minutes either way.")
        case .awakeInNight:
            title = String(localized: "Awake in the night")
            text = String(localized: "On a single night the time awake is off by about \(whole(F.awakeShareNightErrorPoints)) minutes in every 100.")
        case .deepSleep:
            title = String(localized: "Deep sleep")
            text = String(localized: "On average Forge finds as much deep sleep as the lab, about \(whole(F.deepShareLab)) minutes in every 100. A single night can be off by about \(whole(F.deepShareNightErrorPoints)) minutes in every 100.")
        case .remSleep:
            title = String(localized: "Dream sleep")
            text = String(localized: "Forge counts too much dream sleep: about \(whole(F.remExtraPoints)) minutes in every 100 more than the lab.")
        case .restingHeartRate:
            title = String(localized: "Resting heart rate")
            text = String(localized: "Your calmest \(F.restingWindowMinutes) minutes asleep: the lowest average over any \(F.restingWindowMinutes) minutes of the night.")
        case .heartRateVariability:
            title = String(localized: "Heart rate variability")
            text = String(localized: "Worked out from the time between heartbeats with the standard formula of the 1996 heart rhythm guideline. A beat more than \(whole(F.beatJumpFraction * 100)) percent away from its neighbours is left out first, because such a jump is usually a misread beat.")
        case .bloodOxygen:
            title = String(localized: "Blood oxygen")
            text = String(localized: "The 5.0 and MG measure it themselves during the night. Forge shows it but uses it in no score. The 4.0 does not send it.")
        case .stagesLessCertain:
            title = String(localized: "Sleep stages")
            text = String(localized: "Whether you sleep is measured more reliably than how. Light and deep sleep are the hardest to tell apart.")
        case .stillAwake:
            title = String(localized: "Lying awake and still")
            text = String(localized: "The wrist cannot tell lying still awake from sleep. That is why the night often starts early. When the app sees you use your phone, that time counts as awake.")
        case .notThisStrap:
            title = String(localized: "No lab night with your strap")
            text = String(localized: "Every lab night was recorded with other wrist devices. Forge ran its own calculation over those recordings. The strap's heart readings themselves were not compared with a chest ECG or a medical finger clip.")
        case .whoop40Movement:
            title = String(localized: "WHOOP 4.0")
            text = String(localized: "The 4.0 records movement more coarsely. On it, sleep stages and the line between lying in bed and sleeping are less certain.")
        case .smallGroups:
            let people = AccuracyClaims.Dataset.sleepAccel.people ?? AccuracyClaims.Dataset.sleepAccel.nights
            title = String(localized: "Small groups")
            text = String(localized: "The checks rest on \(people) people in one lab set and \(AccuracyClaims.Dataset.wearanize.nights) nights in the other. That is more than any other check Forge has, yet still few. Your nights can differ.")
        case .ownScores:
            title = String(localized: "Your three daily scores")
            text = String(localized: "They are Forge's own. No lab measures them, so there is nothing to check them against. How each one is worked out is open in the app and in the code.")
        case .staysOnDevice:
            title = String(localized: "Stays on this device")
            text = String(localized: "Your data is stored and worked out on this device. Nothing is uploaded unless you switch on a way out yourself. Your data in Settings lists each one.")
        case .noAccount:
            title = String(localized: "No account")
            text = String(localized: "No sign-in and no profile anywhere but on this device.")
        case .openSource:
            title = String(localized: "Open source code")
            text = String(localized: "Every line of the app can be read on GitHub, the lab checks on this page included.")
        case .buildYourself:
            title = String(localized: "Build it yourself")
            text = String(localized: "You can build the app from that code yourself. The build guide is in the repository. Anyone can run the lab checks again with the same public lab sets.")
        }
        return Row(id: claim.rawValue, title: title, text: text, basis: claim.datasets.map(basis), limit: limit,
                   link: claim.link)
    }

    /// One lab set as the row names it: its name and how many people or nights it holds.
    static func basis(_ set: AccuracyClaims.Dataset) -> String {
        if let people = set.people, people == set.nights {
            return String(localized: "Lab set: \(set.name), \(people) people, one night each")
        }
        return String(localized: "Lab set: \(set.name), \(set.nights) nights")
    }

    /// A figure as the page says it: to the nearest whole number.
    static func whole(_ value: Double) -> Int { Int(value.rounded()) }
}
