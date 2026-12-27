import Foundation

/// Single source of truth for the in-app "What's New" screen and the expectation-setting copy used
/// in onboarding. Mirrored byte-for-byte by the Android `AppChangelog.kt` and the repo CHANGELOG.md
/// so every surface tells the same story.
enum AppChangelog {

    /// Bump this when you add a release below. The "What's New" sheet shows automatically when the
    /// stored last-seen version is behind this. (Decoupled from the bundle version on purpose.)
<<<<<<< HEAD
    static let currentVersion = "13.1.6"
=======
    static let currentVersion = "13.2.0"
>>>>>>> v13.2.0-dx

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
<<<<<<< HEAD
            version: "13.1.6",
            title: "Smooth pages and readable coach answers",
=======
            version: "13.2.0",
            title: "Beyond the strap",
            date: "December 2026",
            items: [
                "**NOOP without a strap (Beta).** An Apple Watch, or a watch or ring through Health Connect on Android, can stand in for the strap: its heart rate, HRV and sleep are scored like a strap's.",
                "**intervals.icu.** Send your workouts and morning wellness there, bring its activities back and train its planned workouts as guided intervals.",
                "**Train first, plan later.** Three questions give you a workout for today, four gentle weeks can follow, and a guided view shows one set at a time.",
                "**Food in fewer taps.** Paste a list of what you ate, log a pot once and eat it in portions, and undo any delete from the bar at the bottom.",
                "**Snappier pages.** Sleep, Health and Training open without the long pauses, and a page reloads only when its own data changed.",
            ]
        ),
        Release(
            version: "13.1.1",
            title: "Calmer, with your phone's alarm",
>>>>>>> v13.2.0-dx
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
<<<<<<< HEAD
=======
            icon: "checkmark.seal",
            title: String(localized: "WHOOP 4.0 is the supported path"),
            body: String(localized: "WHOOP 4.0 is tested and works end to end. WHOOP 5.0/MG is newer: live heart rate works today, but deeper metrics (recovery, strain, sleep) for 5/MG are still being figured out. NOOP always tells you what's live versus still building.")),
        // NOOP without a strap (2026-12-09): a watch is a full device, and its scores are close, not equal.
        Expectation(
            icon: "applewatch",
            title: String(localized: "A watch works too"),
            body: String(localized: "Without a strap, NOOP takes your watch's sleep and readings from Apple Health. The scores use the same formulas and come close to a strap's, they are not the same.")),
        Expectation(
>>>>>>> v13.2.0-dx
            icon: "hourglass",
            title: String(localized: "Your scores build over a few nights"),
            body: String(localized: "Live heart rate is instant. Recovery, strain and sleep sharpen as NOOP learns your baseline over your first nights of wear. Want your history now? Import your WHOOP export in Data Sources and it backfills in about a minute.")),
        Expectation(
            icon: "lock.shield",
            title: String(localized: "Everything stays on your device"),
            body: String(localized: "No account, no cloud, no sync. NOOP reads only your strap or watch and keeps everything local. Your data is yours alone.")),
    ]
}
