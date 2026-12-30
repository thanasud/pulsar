import Foundation

/// Single source of truth for the in-app "What's New" screen and the expectation-setting copy used
/// in onboarding. Mirrored byte-for-byte by the Android `AppChangelog.kt` and the repo CHANGELOG.md
/// so every surface tells the same story.
enum AppChangelog {

    /// Bump this when you add a release below. The "What's New" sheet shows automatically when the
    /// stored last-seen version is behind this. (Decoupled from the bundle version on purpose.)
    static let currentVersion = "13.8.0"

    struct Release: Identifiable {
        let version: String
        let title: String
        let date: String
        let items: [String]
        /// An optional button under the items that takes the reader to what the release introduced.
        var link: Link? = nil
        var id: String { version }
    }

    /// A button on a release card. `target` is a `NavRouter` changelog target ("goals.intro") or any
    /// `NavRouter.Destination` deep-link key.
    struct Link: Equatable {
        let title: String
        let target: String
    }

    /// Newest first.
    static let releases: [Release] = [
        Release(
            version: "13.8.0",
            title: "Everything in its place",
            date: "December 2026",
            items: [
                "**Menus you can guess.** Every page has one name and one home. Search lists all pages by tab before you type, so nothing has to be hunted for.",
                "**Training has three parts.** Workout starts one, Plan holds the week, routines, exercises and programs, Progress holds history, muscles and load. Plans and exercises, Training Studio and Race moved into Plan.",
                "**Sleep and Health.** The alarm stands in Sleep, Tonight with its own switch, and the Night test is now Light sleep wake test inside Alarm. Heart rate, live readings and rhythm share one page in Health.",
                "**Today and Settings.** Day log, Journal, Goals and What matters today stand at the foot of Today. Settings shows every group at once, with your strap and your data in groups of their own.",
                "**107 badges, drawn anew.** Each is a window onto a place that grows with you. A new one shows itself when you open the app, and all of them are in Achievements.",
                "**Your year at a glance.** The map of training days counts every workout, and opens from your profile through Achievements.",
                "**A wake test that hears your heart.** The test at night now reads the heart rate this strap sends. Leave it on for two or three nights.",
            ]
        ),
        Release(
            version: "13.7.0",
            title: "Graphs you can open up",
            date: "December 2026",
            items: [
                "**Pinch the heart line.** Spread two fingers on Today to see the hours up close, drag to move, hold to read a value, double tap to go back.",
                "**The same in every graph.** Nights, workouts, Stress, score histories and weight answer to the same fingers, and the page still scrolls under them.",
                "**Pinching twice stays.** The full-day graph no longer jumps back to one day.",
                "**A line with some life.** Above the rings stands something new through the day: how you woke up, how the day goes, a quote at midday. A tap still opens the advice, and warnings keep their plain words.",
                "**A coach that trusts your wake time.** Wearing the strap after you got up is no longer read as a wake time recorded too early. A strap in reach is no longer called out of reach.",
            ]
        ),
        Release(
            version: "13.6.1",
            title: "Three rings and a fuller coach",
            date: "December 2026",
            items: [
                "**Three rings on Today.** Sleep, Recovery and Strain at a glance. The line itself shows the parts of the night, the steps of recovery and the target of the day.",
                "**Coach at the top again.** One tap from Today, next to add and settings.",
                "**When you slept.** The time you fell asleep and the time you woke up stand first and large on Sleep.",
                "**Fuller answers.** The coach explains more, and an analysis comes with headings and your own figures. Short questions still get short answers.",
                "**Your answers count.** Say in the day log that you are tired, sick or ready for more, and today's advice follows. Thumbs reach the coach too.",
            ]
        ),
        Release(
            version: "13.6.0",
            title: "Training made simple",
            date: "December 2026",
            items: [
                "**One page for a workout.** One exercise at a time, the current set large, rest and effort in the same place, and everything else behind one menu.",
                "**Fix a finished workout.** Tap a set of a saved workout to change its weight, reps or effort, or to delete it.",
                "**Adding an exercise.** Search first, the ones you did before with your last weight, one tap to add, and names you can read.",
                "**Training, Sleep and Health, tidied.** Today's plan with one Start; Last night, Tonight and History apart; five vitals in one card.",
                "**Smoother.** Ticking a set, changing tabs and coming back to the app do far less work, and the training plan page no longer freezes.",
                "**Numbers that agree.** One weight, one eaten energy, one protein target, and the alarm says whether the strap really holds it.",
            ]
        ),
        Release(
            version: "13.5.0",
            title: "A new Today and a new Devices page",
            date: "December 2026",
            items: [
                "**A new Today.** Recovery large with the day's advice beside it, your heart rate since last night as one line, then Sleep and Strain, what waits for an answer, what comes next, and your measures against your usual. The background picture is gone.",
                "**A new Devices page.** The strap, its battery and what needs sorting out at the top; everything else one tap further.",
                "**Naps ask on Today.** A nap the strap found waits for your yes or no, and no longer counts the end of the night as a nap.",
                "**Settled.** The heart rate card of a night shows how long after falling asleep your heart rate settled.",
                "**Two scans side by side.** The Body page compares your last two body scans and says when they are too close to tell.",
            ]
        ),
        Release(
            version: "13.4.0",
            title: "One chat a day with your coach",
            date: "December 2026",
            items: [
                "**One chat a day.** The coach's letters land in the day's chat, so you can answer them right there. The chat stays the same when you close the app, and an empty chat offers the way back to the last one.",
                "**Import a body scan.** The Body page has a button that reads a scan from a PDF or photo.",
                "**Moving is easier.** A backup now keeps the coach's language and letters and two more sleep settings.",
                "**Stop the alarm from your wrist.** Double-tap the strap and the loud alarm on your iPhone stops too.",
                "**Battery pack.** Its charge also shows after a sync, not only while it is being read live.",
            ]
        ),
        Release(
            version: "13.3.1",
            title: "Pulsar is now Rhova",
            date: "December 2026",
            items: [
                "**A new name.** Pulsar is now called Rhova, with a new icon. Everything inside works as before.",
                "**TestFlight.** Rhova is installed and updated through Apple's TestFlight app.",
            ]
        ),
        Release(
            version: "13.3.0",
            title: "A loud alarm and a night test",
            date: "December 2026",
            items: [
                "**A loud alarm on your iPhone.** It rings two minutes after the strap, even in Silent mode, and goes on until you stop it. Turn it on in Alarms.",
                "**Night test.** Rhova can measure whether your heart rate reaches the phone at night. That decides if it can wake you in light sleep later.",
                "**Coach chats in your backup.** A new backup brings your chats back, too. Private chats stay out of it.",
            ]
        ),
        Release(
            version: "13.2.0",
            title: "Guided workouts and faster food",
            date: "December 2026",
            items: [
                "**Train first, plan later.** Three questions give you a workout for today, four gentle weeks can follow, and a guided view shows one set at a time.",
                "**Food in fewer taps.** Paste a list of what you ate, log a pot once and eat it in portions, and undo any delete from the bar at the bottom.",
                "**Faster pages.** Sleep, Health and Training open without the long pauses, and a page reloads only when its own data changed.",
            ]
        ),
        Release(
            version: "13.1.6",
            title: "Smooth pages and readable coach answers",
            date: "December 2026",
            items: [
                "**The morning letter waits for you.** It comes once you walk around, or when you tap “I'm up”. A trip to the toilet or opening the app does not count.",
                "**Coach answers read well.** Headings, bold words and lists show properly while the coach writes, and a long answer stays at its first line.",
                "**Lighter pages.** Typing in the chat, Today and Sleep do less work, so they answer faster.",
                "**Strength logging.** Typed weights land on the right set, and the keyboard makes room for the rest timer.",
                "**Food with Undo.** A new meal goes straight onto the day, and a deleted one can come back.",
            ]
        ),
        Release(
            version: "13.1.5",
            title: "Backups that explain themselves, shorter Settings",
            date: "December 2026",
            items: [
                "**Backups say what went wrong.** If a backup cannot be saved, the page names the reason, such as a full phone or a folder that is gone.",
                "**Backups work while the strap syncs.** A sync in progress no longer stops one, and the screen stays on until it is done.",
                "**Settings in eight rows.** Everything fits on one screen, and the search still finds each setting.",
                "**Live sessions from Momentum.** When Momentum suggests one, its button now starts it on iPhone.",
            ]
        ),
        Release(
            version: "13.1.4",
            title: "Smoother, clearer, and it asks at the right time",
            date: "December 2026",
            items: [
                "**Smoother pages.** Pages fade in when they are ready instead of popping, and Sleep and Training no longer redraw with every heartbeat.",
                "**The Coach says what it is doing.** It shows when it is reading, thinking or writing. You can stop it, and questions you send meanwhile wait in line.",
                "**Questions at the right time.** A small window asks about your night, your coffee, your workout or your day when it fits. Each one can be switched off in Settings.",
                "**Workouts in parts.** Matches with breaks between them are one workout. Change, add or remove each part, and the breaks do not count.",
                "**Short and clear, in English and Thai.** Texts are shorter, Thai covers much more of the app, and pages that only served the earlier developers are gone.",
            ]
        ),
        Release(
            version: "13.1.3",
            title: "Your day, your alarm, your food",
            date: "December 2026",
            items: [
                "**Right on a Thai iPhone.** Food, energy, weight goals, workout reminders and widgets now read the right day when the phone counts years in the Buddhist calendar.",
                "**An alarm you can check.** The strap alarm for WHOOP 5.0 has its own switch on the alarm page, and the page shows the time the strap says it stored.",
                "**Clearer vibrations.** Buzzes that follow each other are spaced so a 5.0 keeps them apart, and Calm me buzzes on every second beat.",
                "**Your body scan, read for you.** An Evolt 360 PDF fills in lean mass, muscle, body fat, visceral fat and more, and its weight counts on the weight page.",
                "**Thai food.** Nutrition labels in Thai can be scanned, and Describe a meal splits Thai dishes into their ingredients.",
            ]
        ),
        Release(
            version: "13.1.2",
            title: "Pulsar, with a sharper Coach and a lighter download",
            date: "December 2026",
            items: [
                "**Pulsar.** Built under its own name, bundle ID and repository (thanasud/pulsar), with a smaller iPhone download.",
                "**The Coach sees the whole night.** Bedtimes, wake times, naps and stage timelines reach the Coach, with accurate sleep efficiency and clocks.",
                "**The Coach replies in your language.** Answers follow the language of your message, and Thai is available in Coach settings.",
                "**Widget diagnostics.** The iOS diagnostics log records the App Group status, last publish time and last widget read.",
            ]
        ),
    ]

    /// Expectation-setting points shown during onboarding and at the top of "What's New". This is the
    /// “what is this and what should I expect” story, so people don't have to go read GitHub.
    struct Expectation: Identifiable {
        let icon: String      // SF Symbol
        let title: String
        let body: String
        var id: String { title }
    }

    static let expectations: [Expectation] = [
        Expectation(
            icon: "flask",
            title: String(localized: "Independent, and experimental"),
            body: String(localized: "NOOP is a personal, open project: not the WHOOP app, and not affiliated with WHOOP. It reads a strap or watch you own, on your own device. Treat it as a capable work-in-progress rather than a finished product.")),
        Expectation(
            icon: "hourglass",
            title: String(localized: "Your scores build over a few nights"),
            body: String(localized: "Live heart rate is instant. Recovery, strain and sleep sharpen as NOOP learns your baseline over your first nights of wear. Want your history now? Import your WHOOP export in Data Sources and it backfills in about a minute.")),
        Expectation(
            icon: "lock.shield",
            title: String(localized: "Everything stays on your device"),
            body: String(localized: "No account, no cloud, no sync. NOOP reads only your strap or watch and keeps everything local. Your data is yours alone.")),
    ]
}
