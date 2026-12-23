import Foundation
import StrandCore

/// The language used for every user-visible Coach completion.
///
/// `Locale.current` describes formatting conventions and can disagree with the language selected for
/// this app. `Bundle.preferredLocalizations` is already resolved by the OS against the localizations the
/// app actually ships, so an unsupported phone language naturally falls back to English and an
/// app-specific language choice wins.
struct CoachReplyLanguage: Equatable, Sendable {
    let identifier: String
    let englishName: String
    let strict: Bool

    init(identifier: String, englishName: String, strict: Bool = true) {
        self.identifier = identifier
        self.englishName = englishName
        self.strict = strict
    }

    static let english = CoachReplyLanguage(identifier: "en", englishName: "English")

    static var current: CoachReplyLanguage {
        // The wearer can give the coach its own language in Coach settings; it wins over the app's.
        if let chosen = CoachChatPrefs.replyLanguageOverride {
            return resolve(preferredLocalizations: [chosen], strict: true)
        }
        #if os(Android)
        // On Android the app's language is not something this process can read: `Bundle.main` describes
        // an executable with no localizations in it, so asking it answered English for every wearer and
        // the coach told a Spanish wearer with a Spanish app, in English, that English was the app's
        // language (reported 2026-11-22). The host names it in the same call that installs the core's
        // translation table, so the text the core writes and the language it asks the model for are one
        // fact resolved in one place. A host that never named it still falls back to the bundle.
        // No bundle fallback here. `Bundle.main` is the very thing that cannot answer on this
        // platform, so reading it would look like a resolution and only ever yield English. A host
        // that has not named a language is told so in plain English instead.
        return CoreLocalization.language.map { resolve(preferredLocalizations: [$0], strict: false) }
            ?? CoachReplyLanguage(identifier: "en", englishName: "English", strict: false)
        #else
        return resolve(preferredLocalizations: Bundle.main.preferredLocalizations, strict: false)
        #endif
    }

    /// Pure resolver used by tests and by `current`. The supported set is the app's OWN language list
    /// (`AppLanguage`), which `CoachLanguagePromptTests` holds it to. It used to be described as
    /// mirroring the upstream String Catalog, and drifted: this fork offers Polish in Settings while
    /// the coach had no case for it, so a Polish wearer was promised Polish by the app and answered in
    /// English by the coach, on both phones.
    static func resolve(preferredLocalizations: [String], strict: Bool = true) -> CoachReplyLanguage {
        let fallback = strict
            ? CoachReplyLanguage.english
            : CoachReplyLanguage(identifier: "en", englishName: "English", strict: false)
        guard let raw = preferredLocalizations.first else { return fallback }
        let tag = raw.replacingOccurrences(of: "_", with: "-")
        let parts = tag.split(separator: "-").map { String($0).lowercased() }
        guard let language = parts.first else { return fallback }

        switch language {
        case "en": return fallback
        // One line, because there is nothing to decide: the OS tag's language subtag already names
        // these, and what they are CALLED comes from the catalogue.
        case "de", "es", "fr", "it", "pl", "ru": return named(language, strict: strict)
        // Thai is offered for Coach replies without shipping a full Thai app UI localization.
        case "th": return named("th", strict: strict)
        // Portuguese only as European Portuguese. Brazilian is a different language to write in and
        // the app does not have it, so it falls to English rather than being answered in the wrong one.
        case "pt": return parts.dropFirst().first == "pt" ? named("pt-PT", strict: strict) : fallback
        case "zh":
            let subtags = Set(parts.dropFirst())
            if subtags.contains("hant") || !subtags.isDisjoint(with: ["tw", "hk", "mo"]) {
                return named("zh-Hant", strict: strict)
            }
            if subtags.contains("hans") || subtags.isEmpty
                || !subtags.isDisjoint(with: ["cn", "sg"]) {
                return named("zh-Hans", strict: strict)
            }
            return fallback
        default:
            return fallback
        }
    }

    /// Coach-only reply languages that are not offered as app UI languages in `AppLanguageCatalog`.
    private static let coachOnlyLanguages: [String: String] = [
        "th": "Thai"
    ]

    /// The offered language the catalogue spells this way, named as the catalogue names it.
    ///
    /// The switch above decides WHICH language an OS tag means, which is Apple's script and region
    /// rules and belongs here; it no longer decides what that language is called, which was a second
    /// list of names beside the core's and drifted from it (Polish was in one and not the other).
    /// A code with no entry can only mean the two have come apart, which
    /// `CoachLanguagePromptTests` and `Tools/test_coach_reply_language_handover.py` both fail on.
    private static func named(_ appleCatalogCode: String, strict: Bool) -> CoachReplyLanguage {
        if let language = AppLanguageCatalog.language(appleCatalogCode: appleCatalogCode) {
            return CoachReplyLanguage(identifier: appleCatalogCode, englishName: language.englishName, strict: strict)
        }
        if let englishName = coachOnlyLanguages[appleCatalogCode] {
            return CoachReplyLanguage(identifier: appleCatalogCode, englishName: englishName, strict: strict)
        }
        return strict
            ? CoachReplyLanguage.english
            : CoachReplyLanguage(identifier: "en", englishName: "English", strict: false)
    }

    /// Kept in English because this is an instruction to the model, not UI text. Strict when the
    /// wearer picked a coach language override; otherwise follows the user's latest chat message and
    /// falls back to the app's UI language for app-generated requests.
    var promptClause: String {
        if strict {
            return """
            Always reply in \(englishName) (\(identifier)), the app's active UI language. Do not switch \
            languages because the user writes in another language or because earlier messages use another \
            language. If the user explicitly requests a translation or quotation, only that requested \
            passage may use the requested language; keep the explanation in \(englishName).

            This covers every word the user will READ, not only your reply: text you write into a tool's \
            arguments is shown to them on cards, in their plan and in notifications, so a rationale, a \
            title, a note or the name of an activity goes in \(englishName) too. Values the app itself \
            reads stay as the schema defines them: identifiers, dates, numbers and enum values are never \
            translated.
            """
        }
        return """
        Reply in the language of the user's latest chat message. For app-generated requests where there \
        is no user chat message (coaching briefs, post-workout or evening notes, daily letters, card \
        analyses and notifications), reply in \(englishName) (\(identifier)), the app's active UI \
        language. If the user explicitly requests a translation or quotation, only that requested \
        passage may use the requested language; keep the explanation in that same reply language.

        This covers every word the user will READ, not only your reply: text you write into a tool's \
        arguments is shown to them on cards, in their plan and in notifications, so a rationale, a \
        title, a note or the name of an activity goes in that same reply language too. Values the app \
        itself reads stay as the schema defines them: identifiers, dates, numbers and enum values are \
        never translated.
        """
    }
}
