import Foundation

/// Single source of truth for the in-app "What's New" screen and the expectation-setting copy used
/// in onboarding. Mirrored byte-for-byte by the Android `AppChangelog.kt` and the repo CHANGELOG.md
/// so every surface tells the same story.
enum AppChangelog {

    /// Bump this when you add a release below. The "What's New" sheet shows automatically when the
    /// stored last-seen version is behind this. (Decoupled from the bundle version on purpose.)
    static let currentVersion = "13.1.3"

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
            body: String(localized: "NOOP is a personal, open project: not the WHOOP app, and not affiliated with WHOOP. It reads a strap you own, on your own device. Treat it as a capable work-in-progress rather than a finished product.")),
        Expectation(
            icon: "hourglass",
            title: String(localized: "Your scores build over a few nights"),
            body: String(localized: "Live heart rate is instant. Recovery, strain and sleep sharpen as NOOP learns your baseline over your first nights of wear. Want your history now? Import your WHOOP export in Data Sources and it backfills in about a minute.")),
        Expectation(
            icon: "lock.shield",
            title: String(localized: "Everything stays on your device"),
            body: String(localized: "No account, no cloud, no sync. NOOP talks only to your strap and keeps everything local. Your data is yours alone.")),
    ]
}
