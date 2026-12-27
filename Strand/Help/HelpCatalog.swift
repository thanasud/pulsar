import Foundation

/// The one help source (owner 2026-11-28, onboarding round 7): every "where is it, how do I do it" answer the
/// app gives is written here once. The How it works page, the tour, the first-time tips and the coach all read
/// from it, so they cannot tell the wearer two different things and every sentence is translated once. Shared
/// with the Android core, which serves the same topics through `help.topics`.
///
/// A topic names where "Show me" leads as a `HelpTarget`, a platform-neutral key each app maps to its own
/// screens. The text says where a thing is in words, so a topic still helps where a platform cannot jump.
///
/// Analysis migration required: no. Presentation only.
enum HelpTopic: String, CaseIterable, Codable, Sendable {
    // Today
    case editTiles, arrangePages, rings, todayAdvice, momentum, bell, status, logEntry
    // Strap
    case strapWearCharge, packCharge, strapNotConnecting, whoopApp
    // Values
    case firstDays, bedtime, wakeAlarm, fixNight, hrvRestingHR
    #if !NOOP_CORE
    // Android has no scan button, so this topic stays out of the shared core.
    case bodyScan
    #endif
    // Training
    case startWorkout, importWorkouts
    // Goals and coach
    case setGoal, coach
    // Data and help
    case backup, importHistory, reportProblem

    enum Section: String, CaseIterable, Sendable {
        case today, strap, values, training, goalsCoach, data

        var title: String {
            switch self {
            case .today: return String(localized: "Today")
            case .strap: return String(localized: "Your strap")
            case .values: return String(localized: "Your values")
            case .training: return String(localized: "Training")
            case .goalsCoach: return String(localized: "Goals and coach")
            case .data: return String(localized: "Your data and help")
            }
        }
    }

    var section: Section {
        switch self {
        case .editTiles, .arrangePages, .rings, .todayAdvice, .momentum, .bell, .status, .logEntry: return .today
        case .strapWearCharge, .packCharge, .strapNotConnecting, .whoopApp: return .strap
        case .firstDays, .bedtime, .wakeAlarm, .fixNight, .hrvRestingHR: return .values
        #if !NOOP_CORE
        case .bodyScan: return .values
        #endif
        case .startWorkout, .importWorkouts: return .training
        case .setGoal, .coach: return .goalsCoach
        case .backup, .importHistory, .reportProblem: return .data
        }
    }

    var title: String {
        switch self {
        case .editTiles: return String(localized: "Change your Today tiles")
        case .arrangePages: return String(localized: "Arrange Sleep, Training and Health")
        case .rings: return String(localized: "What Charge, Rest and Effort tell you")
        case .todayAdvice: return String(localized: "The advice for today")
        case .momentum: return String(localized: "What Momentum shows")
        case .bell: return String(localized: "The bell and your Inbox")
        case .status: return String(localized: "Sick, injured or taking a break")
        case .logEntry: return String(localized: "Add an entry")
        case .strapWearCharge: return String(localized: "Wear, charge and sync your strap")
        case .packCharge: return String(localized: "See the battery pack's charge")
        case .strapNotConnecting: return String(localized: "When your strap does not connect")
        case .whoopApp: return String(localized: "Why not the official WHOOP app")
        case .firstDays: return String(localized: "Why the first days are not exact yet")
        case .bedtime: return String(localized: "When to go to bed tonight")
        case .wakeAlarm: return String(localized: "Set the wake alarm")
        case .fixNight: return String(localized: "Correct a night")
        case .hrvRestingHR: return String(localized: "HRV and resting heart rate, simply put")
        #if !NOOP_CORE
        case .bodyScan: return String(localized: "Add a body scan")
        #endif
        case .startWorkout: return String(localized: "Start and record a workout")
        case .importWorkouts: return String(localized: "Bring in workouts from Apple Health or Hevy")
        case .setGoal: return String(localized: "Set a goal")
        case .coach: return String(localized: "Connect the coach and ask it")
        case .backup: return String(localized: "Set up a backup and restore it")
        case .importHistory: return String(localized: "Import your history")
        case .reportProblem: return String(localized: "Export the strap log")
        }
    }

    /// One or two sentences: where it is and how it goes, in plain words.
    var body: String {
        switch self {
        case .editTiles:
            return String(localized: "Hold any tile on Today until the page switches to editing. Drag tiles to move them, use the corner buttons to resize or remove one. Add more with Add a widget.")
        case .arrangePages:
            return String(localized: "Hold a section on Sleep, Training or Health for a moment. The page turns into cards: drag one onto another to move it, the minus hides it and Done ends. Hidden sections wait at the bottom with a plus.")
        case .rings:
            return String(localized: "Charge says how ready your body is today, Rest how well you slept and Effort how much you have done so far. Tap a ring to see what shaped it.")
        case .todayAdvice:
            return String(localized: "The card under the rings says what suits today and why, measured against your week and your goal. When it suggests a session you can accept it, change it or pick another.")
        case .momentum:
            return String(localized: "Momentum gathers what stands out about you right now, such as a better night or a goal coming closer. Swipe a row on the tile to put it away for today; the Momentum page keeps everything.")
        case .bell:
            return String(localized: "The bell at the top of Today glows orange when something new is waiting. Tap it to open your Inbox.")
        case .status:
            return String(localized: "Tap the status under the date on Today to say you are sick, injured or on a break. NOOP then stops pushing you to train and reads your values with that in mind.")
        case .logEntry:
            return String(localized: "Tap the plus at the top of Today and choose Add entry for weight, food, water, a nap or anything else you want to note.")
        case .strapWearCharge:
            return String(localized: "Wear the strap snug above the wrist bone, day and night. Charge it once it runs low, ideally in the morning. Keep NOOP nearby so it can collect what the strap stored.")
        case .packCharge:
            return String(localized: "Open Devices while the battery pack sits on the strap. Its charge stands beside the strap's own, and appears a few minutes after the pack is attached.")
        case .strapNotConnecting:
            return String(localized: "Make sure Bluetooth is on and the strap has charge, then open Devices and tap Connect. If no other app is holding the strap, it usually connects within a minute.")
        case .whoopApp:
            return String(localized: "Keep your strap away from the official WHOOP app. It can install new firmware that locks the strap for NOOP. That cannot be undone.")
        case .firstDays:
            return String(localized: "NOOP learns your usual values from your own nights. After four nights Charge has a first baseline, after two weeks it is fully settled.")
        case .bedtime:
            return String(localized: "Open the Sleep tab and scroll to Tonight: Bedtime is the time to be in bed for a full night. The Tonight tile on Today shows it too. It counts back from the wake time set in Alarms. The Sleep ring only explains last night.")
        case .wakeAlarm:
            return String(localized: "Open the Sleep tab and tap the Tonight card to reach Alarms. The strap buzzes at the time you set; it does not look for light sleep. Night test there checks whether your phone could do that.")
        case .fixNight:
            return String(localized: "Open Sleep, pick the night and change when you went to bed or woke up. NOOP then scores that night again.")
        case .hrvRestingHR:
            return String(localized: "HRV is how much your heartbeat varies at rest; higher than your usual means you are well recovered. Resting heart rate is your lowest calm pulse at night; lower than usual is a good sign.")
        #if !NOOP_CORE
        case .bodyScan:
            return String(localized: "The Body page has \"Import a scan\", which reads a PDF or photo on the phone, shows the values to check, then saves them.")
        #endif
        case .startWorkout:
            return String(localized: "Tap the plus at the top of Today and choose Start workout. Your strap records heart rate and effort while you train.")
        case .importWorkouts:
            return String(localized: "Open Data Sources and connect Apple Health or Hevy. Workouts recorded there then show up in NOOP by themselves.")
        case .setGoal:
            return String(localized: "Open Goals and choose what you want to reach, such as a weight, more strength days or better sleep. NOOP shows each day how close you are.")
        case .coach:
            return String(localized: "The coach needs a key from an AI provider. Add it in the coach settings, then tap the coach button at the top of any page and ask what you like.")
        case .backup:
            return String(localized: "Everything NOOP stores stays on this phone. Choose a backup folder under Backup so a lost or new phone does not mean lost data.")
        case .importHistory:
            return String(localized: "Open Data Sources to bring in your past from a WHOOP export, Apple Health and other apps. NOOP then has your history from the first day.")
        case .reportProblem:
            return String(localized: "When something goes wrong, open Settings, then Help, and export the strap log. It helps find the cause.")
        }
    }

    /// A symbol for the row. SF Symbols on Apple; Android maps the same names to its own icons.
    var symbol: String {
        switch self {
        case .editTiles: return "square.grid.2x2"
        case .arrangePages: return "hand.tap"
        case .rings: return "circle.circle"
        case .todayAdvice: return "lightbulb"
        case .momentum: return "sparkle"
        case .bell: return "bell"
        case .status: return "cross.case"
        case .logEntry: return "square.and.pencil"
        case .strapWearCharge: return "battery.75percent"
        case .packCharge: return "battery.100percent.bolt"
        case .strapNotConnecting: return "antenna.radiowaves.left.and.right"
        case .whoopApp: return "exclamationmark.shield"
        case .firstDays: return "calendar"
        case .bedtime: return "moon.stars"
        case .wakeAlarm: return "alarm"
        case .fixNight: return "bed.double"
        case .hrvRestingHR: return "heart"
        #if !NOOP_CORE
        case .bodyScan: return "figure.stand"
        #endif
        case .startWorkout: return "figure.run"
        case .importWorkouts: return "arrow.down.circle"
        case .setGoal: return "flag"
        case .coach: return "sparkles"
        case .backup: return "externaldrive"
        case .importHistory: return "clock.arrow.circlepath"
        case .reportProblem: return "square.and.arrow.up"
        }
    }

    /// Where "Show me" leads, or nil when the topic is a piece of advice with no place of its own.
    var target: HelpTarget? {
        switch self {
        case .editTiles: return .todayEdit
        case .rings, .todayAdvice, .firstDays: return .today
        case .momentum: return .momentum
        case .bell: return .updates
        case .status: return .status
        case .logEntry, .startWorkout: return .add
        case .strapWearCharge, .packCharge, .strapNotConnecting: return .devices
        case .whoopApp: return nil
        case .bedtime, .fixNight, .arrangePages: return .sleep
        case .wakeAlarm: return .alarms
        case .hrvRestingHR: return .metricHRV
        #if !NOOP_CORE
        case .bodyScan: return .body
        #endif
        case .importWorkouts, .importHistory: return .dataSources
        case .setGoal: return .goals
        case .coach: return .coachSettings
        case .backup: return .backupSync
        case .reportProblem: return .settingsHelp
        }
    }
}

/// A place in the app, named the same on both platforms. Each app maps it to its own navigation.
enum HelpTarget: String, CaseIterable, Codable, Sendable {
    case today, todayEdit, momentum, updates, status, add
    case devices, sleep, alarms, metricHRV, dataSources, goals, coachSettings, backupSync, settingsHelp
    #if !NOOP_CORE
    /// The Body page. Absent from the shared core, like the scan topic.
    case body
    #endif
}

enum HelpCatalog {
    /// The topics in the order the page lists them, section by section.
    static var topics: [HelpTopic] { HelpTopic.allCases }

    /// The topics whose title or text contains every word of `query`, ignoring case and accents. An empty query
    /// returns every topic.
    static func search(_ query: String, in topics: [HelpTopic] = HelpTopic.allCases) -> [HelpTopic] {
        let words = query.split(whereSeparator: \.isWhitespace).map { fold(String($0)) }.filter { !$0.isEmpty }
        guard !words.isEmpty else { return topics }
        return topics.filter { topic in
            let haystack = fold(topic.title + " " + topic.body + " " + topic.section.title)
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    // MARK: - The coach

    /// The marker the coach ends a reply with when one topic answers the wearer's question.
    static let markerPrefix = "[[show:"

    /// The coach's part of the help source: the topics in the wearer's language, and the rule to end an
    /// answer about the app with the marker for the one topic that fits, so the chat can offer "Show me".
    static var coachClause: String {
        let list = HelpTopic.allCases.map { "- \($0.rawValue): \($0.title). \($0.body)" }.joined(separator: "\n")
        return """
        APP GUIDE. When the wearer asks where something is in NOOP or how to do something in the app, answer \
        from this guide in one or two sentences and never describe a screen or button that is not in it. If \
        one topic fits, end the reply with a line holding only [[show:TOPIC]] with that topic's id, so the app \
        can offer a button that leads there. Use at most one such line and only for questions about the app, \
        never for health advice. PAGES names every page. You may cite a page from that list.
        \(list)
        \(pagesBlock)
        """
    }

    /// Page names for the coach, one line per tab, from `AppPages`. Actions and pages off by default are
    /// left out. Apple Health and Siri are left out of the shared core. This block alone stays under
    /// 2,500 characters.
    static var pagesBlock: String {
        let switches = AppPages.Switches()
        var lines = [String(localized: "PAGES")]
        var inATab = Set<AppPages.ID>()
        for tab in AppPages.Tab.allCases {
            let ids = AppPages.list(tab, switches).flatMap(\.rows).map(\.id).filter { !$0.isAction }
            inATab.formUnion(ids)
            lines.append("\(tab.title): \(ids.map { AppPages.title($0) }.joined(separator: ", "))")
        }
        var search = AppPages.searchable(switches).filter { !inATab.contains($0) }
        #if NOOP_CORE
        search.removeAll { $0 == .appleHealth || $0 == .siri }
        #endif
        lines.append("\(String(localized: "Search")): \(search.map { AppPages.title($0) }.joined(separator: ", "))")
        return lines.joined(separator: "\n")
    }

    /// Splits a coach reply into the text to show and the topic its marker names. The marker is removed even
    /// when it names no known topic, so a mistyped one never reaches the screen.
    static func split(_ reply: String) -> (text: String, topic: HelpTopic?) {
        guard reply.contains(markerPrefix) else { return (reply, nil) }
        var topic: HelpTopic?
        var text = reply
        while let start = text.range(of: markerPrefix) {
            guard let end = text.range(of: "]]", range: start.upperBound..<text.endIndex) else {
                // A marker still streaming in: hide it from where it starts.
                text = String(text[..<start.lowerBound])
                break
            }
            let id = text[start.upperBound..<end.lowerBound].trimmingCharacters(in: .whitespaces)
            if topic == nil { topic = HelpTopic(rawValue: id) }
            text.removeSubrange(start.lowerBound..<end.upperBound)
        }
        return (text.trimmingCharacters(in: .whitespacesAndNewlines), topic)
    }
}
