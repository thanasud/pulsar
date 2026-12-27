import Foundation
import StrandCore
import StrandTraining

/// The wearer's language for text the shared code writes itself (a goal's reason, a Momentum line), read from the
/// Apple String Catalog the Android build ships per language (`core-l10n/<language>.l10n`, generated from
/// `Localizable.xcstrings` by `buildCoreLocalization`). Empty, every text stays the English source, as before.
public enum CoreLocalization {
    /// One entry of a language's table.
    enum Entry: Decodable, Equatable {
        /// `"translation"`: a text that reads the same for every number, the only shape tables had before plurals.
        case text(String)
        /// `{"one": "…", "few": "…", "other": "…"}`: the catalogue's `variations.plural`, keyed by CLDR plural
        /// category. The build keeps a plural only with its `other` form, which stands in for a category the
        /// catalogue left out, as it does on Apple.
        case plural([String: String])

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                self = .text(text)
            } else {
                self = .plural(try container.decode([String: String].self))
            }
        }
    }

    nonisolated(unsafe) private static var table: [String: Entry] = [:]
    nonisolated(unsafe) private static var tag: String?
    nonisolated(unsafe) private static var hostRegion: String?
    nonisolated(unsafe) private static var hostUses24Hour: Bool?
    private static let lock = NSLock()

    /// The language tag the host last named, or nil for English, which ships no table.
    ///
    /// Held beside the table and set by the same call, because the two are one fact and a reader that
    /// resolves it for itself gets it wrong. `CoachReplyLanguage` was that reader: on Android it asked
    /// `Bundle.main.preferredLocalizations`, which describes a process bundle with no localizations in
    /// it, so the coach told a Spanish wearer with a Spanish app to expect English and answered in
    /// English (reported 2026-11-22). Nothing else on this platform knew the language either, since
    /// the table is keyed by English source text and says nothing about which language it holds.
    public static var language: String? {
        lock.lock(); defer { lock.unlock() }
        return tag
    }

    /// The region whose decimal mark and date order the app shows ("DE", "US"), as the host's own screens use it; nil
    /// where the host's language has none. Foundation cannot say it here (`CoreFormatLocale`).
    static var region: String? {
        lock.lock(); defer { lock.unlock() }
        return hostRegion
    }

    /// The locale of the text the core writes: the host's language and script with the host's region. Without a region
    /// it is the language alone, never Foundation's "001", which gives a German text English marks.
    static var locale: Locale {
        let parts = (language ?? "en").split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init)
        let script = parts.dropFirst().first { $0.count == 4 }
        return Locale(identifier: ([parts.first ?? "en"] + [script, region].compactMap { $0 }).joined(separator: "_"))
    }

    /// Whether the app writes times with 24 hours: the wearer's choice, or the phone's own switch, both of which only
    /// the host can read; nil until it said so.
    static var uses24Hour: Bool? {
        lock.lock(); defer { lock.unlock() }
        return hostUses24Hour
    }

    /// The host's number, date and clock conventions, sent beside the language and again when one of them changes.
    static func setConventions(region: String?, uses24Hour: Bool?) {
        lock.lock()
        hostRegion = region?.isEmpty == false ? region : nil
        hostUses24Hour = uses24Hour
        lock.unlock()
        AppClock.invalidate()
    }

    /// Loads one language's table (`{"source key": "translation"}`, a text that varies by number as
    /// `{"source key": {"one": "…", "other": "…"}}`); nil or an unreadable file clears it.
    ///
    /// [language] is the tag that table belongs to, supplied rather than guessed, and required even when
    /// there is no table: English has none, and "no table" and "we were never told" must not look alike.
    /// It also chooses the plural rule a text that varies by number is read with (`CorePluralRules`).
    public static func load(_ url: URL?, language: String?) {
        let decoded = url.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
        lock.lock(); table = decoded; tag = language?.isEmpty == false ? language : nil; lock.unlock()
        // The food catalogue names its German table by this, as the iPhone sets it at launch. Left at its German
        // default, "steak" found only German names on an English phone (DX23876/noop discussion 70).
        let code = language?.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { String($0).lowercased() }
        FoodCatalog.nameLanguage = code ?? "en"
        JournalLanguage.tag = language?.isEmpty == false ? language! : "en"
        // The exercise names (`ExerciseTitles`) read the same tag: Android has no localized bundle to ask.
        ExerciseTitles.languageTag = language?.isEmpty == false ? language! : "en"
        // `AppLanguage.activeLocale` is memoised and reads this tag on Android: a language chosen after a first read
        // must reach the date and weekday words too.
        AppClock.invalidate()
    }

    /// The translation of a key that takes no values (a sport's name); for a text that varies by number, its
    /// `other` form.
    static func lookup(_ key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        switch table[key] {
        case .text(let text): return text
        case .plural(let forms): return forms[CorePluralRules.Category.other.rawValue]
        case nil: return nil
        }
    }

    /// The translation of `key` for these values, nil without an entry. A text that varies by number takes the
    /// form the language's plural rule picks for its first numeric value, which is the value Apple's catalogue
    /// varies a plural by when the text has one placeholder, as every core plural does. A `zero` form, where
    /// the catalogue has one, is used for 0 whatever the language's rule says, as Apple's stringsdict does.
    static func translation(_ key: String, _ args: [AndroidLocalizedString.Argument]) -> String? {
        lock.lock(); defer { lock.unlock() }
        switch table[key] {
        case .text(let text):
            return text
        case .plural(let forms):
            let other = CorePluralRules.Category.other.rawValue
            guard let value = args.first(where: \.isNumber) else { return forms[other] }
            if value.isZero, let zero = forms[CorePluralRules.Category.zero.rawValue] { return zero }
            let category = CorePluralRules.category(of: value, language: tag)
            return forms[category.rawValue] ?? forms[other]
        case nil:
            return nil
        }
    }

    /// Fills a catalog format the way `String(localized:)` does on Apple: `%lld`, `%llu`, `%lf`, `%f`, `%d` and
    /// `%@`, in order or by position (`%2$@`), and `%%`. Written out rather than handed to `String(format:)`,
    /// which on Android has no bridge for a Swift `String` behind `%@`.
    static func format(_ format: String, _ args: [AndroidLocalizedString.Argument]) -> String {
        var out = ""
        var next = 0
        var i = format.startIndex
        while i < format.endIndex {
            let c = format[i]
            guard c == "%" else { out.append(c); i = format.index(after: i); continue }
            var j = format.index(after: i)
            guard j < format.endIndex else { out.append(c); break }
            if format[j] == "%" { out.append("%"); i = format.index(after: j); continue }
            var position: Int?
            var digits = ""
            var k = j
            while k < format.endIndex, format[k].isNumber { digits.append(format[k]); k = format.index(after: k) }
            if !digits.isEmpty, k < format.endIndex, format[k] == "$" {
                position = Int(digits).map { $0 - 1 }
                j = format.index(after: k)
            }
            // Flags, width, precision and length modifiers up to the conversion character.
            var spec = ""
            while j < format.endIndex {
                let ch = format[j]
                spec.append(ch)
                if "@dfiuxs".contains(ch) || spec.count > 8 { break }
                j = format.index(after: j)
            }
            guard j < format.endIndex else { out += String(format[i...]); break }
            let index = position ?? next
            if position == nil { next += 1 }
            out += index < args.count ? args[index].text(spec) : ""
            i = format.index(after: j)
        }
        return out
    }
}

/// A localizable text with its interpolated values, built by the compiler from `String(localized: "…\(x)…")` the
/// way Apple's `String.LocalizationValue` is: the catalog key carries `%lld` for an integer, `%lf` for a `Double`
/// and `%@` for everything else, so the same key finds the same translation on both platforms.
public struct AndroidLocalizedString: ExpressibleByStringInterpolation {
    public enum Argument {
        case int(Int64), uint(UInt64), double(Double), text(String)

        func text(_ spec: String) -> String {
            switch self {
            case .int(let v): return String(v)
            case .uint(let v): return String(v)
            case .double(let v):
                // A catalog format with a precision ("%.1f") keeps it; a bare "%lf" prints as Apple does.
                let precision = spec.split(separator: ".").dropFirst().first.flatMap { Int($0.filter(\.isNumber)) }
                return precision.map { String(format: "%.\($0)f", v) } ?? String(format: "%f", v)
            case .text(let s): return s
            }
        }
    }

    public struct StringInterpolation: StringInterpolationProtocol {
        var key = ""
        var plain = ""
        var args: [Argument] = []

        public init(literalCapacity: Int, interpolationCount: Int) {}

        public mutating func appendLiteral(_ literal: String) {
            key += literal.replacingOccurrences(of: "%", with: "%%")
            plain += literal
        }

        private mutating func add(_ spec: String, _ arg: Argument, _ shown: String) {
            key += spec; plain += shown; args.append(arg)
        }

        public mutating func appendInterpolation<T: BinaryInteger & SignedInteger>(_ value: T) {
            add("%lld", .int(Int64(value)), String(value))
        }
        public mutating func appendInterpolation<T: BinaryInteger & UnsignedInteger>(_ value: T) {
            add("%llu", .uint(UInt64(value)), String(value))
        }
        public mutating func appendInterpolation(_ value: Double) {
            add("%lf", .double(value), String(format: "%f", value))
        }
        public mutating func appendInterpolation(_ value: Float) {
            add("%f", .double(Double(value)), String(format: "%f", value))
        }
        public mutating func appendInterpolation(_ value: Double, specifier: String) {
            add(specifier, .double(value), String(format: specifier, value))
        }
        public mutating func appendInterpolation(_ value: String) {
            add("%@", .text(value), value)
        }
        public mutating func appendInterpolation(_ value: Substring) {
            add("%@", .text(String(value)), String(value))
        }
        public mutating func appendInterpolation<T>(_ value: T) {
            let shown = String(describing: value)
            add("%@", .text(shown), shown)
        }
    }

    let key: String
    let plain: String
    let args: [Argument]

    public init(stringLiteral value: String) {
        key = value; plain = value; args = []
    }

    /// A key held in a variable, as Apple's `String.LocalizationValue(_:)` takes one: the stored English name of a
    /// sport or a muscle group, looked up in the catalogue at run time.
    public init(_ value: String) {
        key = value; plain = value; args = []
    }

    public init(stringInterpolation: StringInterpolation) {
        // Without values the key is the literal itself, as Apple keeps it ("80 %" stays "80 %").
        key = stringInterpolation.args.isEmpty ? stringInterpolation.plain : stringInterpolation.key
        plain = stringInterpolation.plain
        args = stringInterpolation.args
    }

    var resolved: String {
        guard let translation = CoreLocalization.translation(key, args) else { return plain }
        return args.isEmpty ? translation : CoreLocalization.format(translation, args)
    }
}

extension AndroidLocalizedString.Argument {
    /// Whether a plural form can be chosen by this value: a number, not text.
    var isNumber: Bool {
        if case .text = self { return false }
        return true
    }

    var isZero: Bool {
        switch self {
        case .int(let v): return v == 0
        case .uint(let v): return v == 0
        case .double(let v): return v == 0
        case .text: return false
        }
    }
}

/// CLDR cardinal plural rules for the languages the Android core ships a table for (`buildCoreLocalization`: en, de,
/// fr, es, pt, pl, it, ru, zh), so a text that varies by number reads as Apple's catalogue writes it.
///
/// From CLDR `plurals.xml`, with its operands: `n` the absolute value, `i` its integer digits, `v` the count of
/// visible fraction digits. A whole number counts as `v = 0`, a value with a fraction as `v > 0`; the compact
/// exponent `e` is always 0 here. The Portuguese table is Apple's pt-PT, so `pt` follows pt-PT and not Brazilian
/// Portuguese, which counts 0 as one. A language without a rule here reads every number as `other`.
enum CorePluralRules {
    enum Category: String, CaseIterable { case zero, one, two, few, many, other }

    /// The languages with a rule here, by primary language subtag.
    static let languages: Set<String> = ["en", "de", "fr", "es", "pt", "pl", "it", "ru", "zh"]

    /// The category of a value: its integer rule for a whole number, its fraction rule otherwise; text is `other`.
    static func category(of argument: AndroidLocalizedString.Argument, language: String?) -> Category {
        switch argument {
        case .int(let v): return category(integer: v.magnitude, language: language)
        case .uint(let v): return category(integer: v, language: language)
        case .double(let v):
            // A whole-valued Double counts as a whole number; no core plural counts with a Double today.
            let n = abs(v)
            if n.isFinite, n == n.rounded(.towardZero), n < 0x1p63 {
                return category(integer: UInt64(n), language: language)
            }
            return category(fraction: n, language: language)
        case .text: return .other
        }
    }

    /// The category of a whole number `n` (`i = n`, `v = 0`).
    static func category(integer n: UInt64, language: String?) -> Category {
        let mod10 = n % 10, mod100 = n % 100
        switch code(language) {
        case "en", "de":
            // one: i = 1 and v = 0
            return n == 1 ? .one : .other
        case "es", "it", "pt":
            // one: n = 1 (es); i = 1 and v = 0 (it, pt-PT). many: e = 0 and i != 0 and i % 1000000 = 0 and v = 0.
            if n == 1 { return .one }
            return n != 0 && n % 1_000_000 == 0 ? .many : .other
        case "fr":
            // one: i = 0,1. many: e = 0 and i != 0 and i % 1000000 = 0 and v = 0.
            if n <= 1 { return .one }
            return n % 1_000_000 == 0 ? .many : .other
        case "pl":
            // one: i = 1 and v = 0. few: v = 0 and i % 10 = 2..4 and i % 100 != 12..14. many: v = 0 and i != 1
            // and i % 10 = 0..1, or v = 0 and i % 10 = 5..9, or v = 0 and i % 100 = 12..14, which is every
            // other whole number.
            if n == 1 { return .one }
            if (2...4).contains(mod10) && !(12...14).contains(mod100) { return .few }
            return .many
        case "ru":
            // one: v = 0 and i % 10 = 1 and i % 100 != 11. few: v = 0 and i % 10 = 2..4 and i % 100 != 12..14.
            // many: v = 0 and i % 10 = 0, or v = 0 and i % 10 = 5..9, or v = 0 and i % 100 = 11..14, which is
            // every other whole number.
            if mod10 == 1 && mod100 != 11 { return .one }
            if (2...4).contains(mod10) && !(12...14).contains(mod100) { return .few }
            return .many
        default:
            // zh, and any language without a rule here.
            return .other
        }
    }

    /// The category of a positive value with a fraction (`v > 0`). Every rule above but French's `one`
    /// (`i = 0,1`) needs `v = 0` or `n = 1`, which such a value never meets, so the rest read it as `other`.
    static func category(fraction n: Double, language: String?) -> Category {
        code(language) == "fr" && n < 2 ? .one : .other
    }

    /// The primary language subtag, lower-cased: "pt-PT" and "pt_BR" are "pt", nil is English.
    static func code(_ language: String?) -> String {
        guard let language, !language.isEmpty else { return "en" }
        return language.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { $0.lowercased() } ?? "en"
    }
}

// Android has no `String(localized:)` for the core: no resource bundle, no catalogue. Linux has none either, and it
// is where the core's tests run without a Mac (`Tools/core-linux.sh`), so it takes the same path: the English
// source, or what a loaded table says. On Apple platforms Foundation's own `String(localized:)` stays in charge.
#if os(Android) || os(Linux)
extension String {
    /// Apple spells the type `String.LocalizationValue`; shared files use that name.
    typealias LocalizationValue = AndroidLocalizedString
    init(localized value: AndroidLocalizedString, comment: StaticString? = nil) { self = value.resolved }
    init(localized value: AndroidLocalizedString, defaultValue: AndroidLocalizedString, comment: StaticString? = nil) {
        self = CoreLocalization.lookup(value.key) != nil ? value.resolved : defaultValue.resolved
    }
}
#endif
