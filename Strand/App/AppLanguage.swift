import Foundation
import StrandCore

/// The language NOOP uses for app-owned copy. Region-specific measurement and clock preferences remain
/// separate: this changes words, not the user's unit-system choice or time zone.
///
/// Apple chooses a bundle's localization once, when the process launches. `apply(_:)` therefore writes
/// the standard `AppleLanguages` override and Settings tells the user to reopen NOOP. Applying only a
/// SwiftUI `locale` live would be incorrect: `Text` would switch immediately while `String(localized:)`
/// messages, notifications, and strings owned by `StrandDesign.module` stayed in the old language.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case english = "en"
    case thai = "th"

    static let storageKey = "noop.appLanguage"

    var id: String { rawValue }

    /// Language names are autonyms on purpose, so the picker remains understandable while changing from
    /// an unfamiliar language. The system choice is localized at its call site, so it has none here.
    var autonym: String {
        switch self {
        case .system: return ""
        case .english: return "English"
        case .thai: return "ไทย"
        }
    }

    /// What the picker lists. Thai shows up by itself once the app carries Thai text; until then choosing it
    /// would change nothing.
    static var selectable: [AppLanguage] {
        allCases.filter { $0 != .thai || Bundle.main.localizations.contains($0.rawValue) }
    }

    static func resolve(_ raw: String) -> AppLanguage {
        AppLanguage(rawValue: raw) ?? .system
    }

    /// Persist the bundle-language override. Foundation observes it on the next process launch.
    static func apply(_ raw: String, defaults: UserDefaults = .standard) {
        let language = resolve(raw)
        if language == .system {
            defaults.removeObject(forKey: "AppleLanguages")
        } else {
            defaults.set([language.rawValue], forKey: "AppleLanguages")
        }
    }

    /// Locale used by SwiftUI format styles for the language that the currently-running bundles chose.
    /// This deliberately follows `Bundle`, not the pending picker value, so changing the setting cannot
    /// produce a half-new/half-old UI before the requested reopen.
    ///
    /// Memoised in `AppClock`, which drops it when the device locale changes. Built afresh it cost a bundle
    /// lookup and a new `Locale` on every read, and the root views and hundreds of formatters read it on every
    /// pass while live heart rate redraws them.
    static var activeLocale: Locale { AppClock.activeLocale }

    /// `activeLocale` built afresh; only `AppClock`'s memo calls it.
    static func bundleLocale() -> Locale {
        #if os(Android)
        // The Android process bundle carries no localizations; the host names the wearer's language with the
        // catalogue it loads (`CoreLocalization.load`), so month and weekday words follow the app language.
        let bundleLanguage = CoreLocalization.language ?? "en"
        #else
        let bundleLanguage = Bundle.main.preferredLocalizations.first ?? "en"
        #endif
        let language = bundleLanguage.split(separator: "-").first.map(String.init) ?? bundleLanguage
        // Preserve the device's regional conventions (24-hour clock, date order, decimal separator) while
        // taking month/weekday words from the app language: English on a German device becomes `en_DE`.
        if let region = Locale.autoupdatingCurrent.region?.identifier {
            return Locale(identifier: "\(language)_\(region)")
        }
        return Locale(identifier: language)
    }
}
