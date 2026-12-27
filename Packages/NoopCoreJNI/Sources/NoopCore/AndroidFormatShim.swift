import Foundation

/// Numbers, dates and lists in the wearer's conventions, for the text the shared code writes on Android.
///
/// Foundation on Android knows no locale but `en_001`: `Locale.current` and `Locale.autoupdatingCurrent` answer it
/// whatever the phone is set to (checked with Swift 6.4.1 on an emulator, 2026-12-23), and `AppleLocale` in the
/// defaults changes nothing. A shared text that formats without naming a locale, which is right on Apple, therefore
/// wrote "Wednesday, 23 December", "1,234.5" and "5:26 AM" into German sentences. The overloads below shadow
/// Foundation's in this module only and replace that unnamed locale; one a caller names stays as it is.
enum CoreFormatLocale {
    /// The locale for `style`'s own: the app's where the caller left it to the device.
    static func resolved(_ locale: Locale, clock: Bool = false) -> Locale {
        guard locale == .autoupdatingCurrent || locale == .current else { return locale }
        return clock ? AppClock.formattingLocale : AppLanguage.activeLocale
    }

    /// The calendar whose weekday and month names are the app language's.
    static func calendar(_ calendar: Calendar = .current) -> Calendar {
        var c = calendar
        c.locale = AppLanguage.activeLocale
        return c
    }
}

extension BinaryInteger {
    func formatted() -> String { formatted(IntegerFormatStyle<Self>()) }

    func formatted(_ style: IntegerFormatStyle<Self>) -> String {
        style.locale(CoreFormatLocale.resolved(style.locale)).format(self)
    }
}

extension BinaryFloatingPoint {
    func formatted() -> String { formatted(FloatingPointFormatStyle<Self>()) }

    func formatted(_ style: FloatingPointFormatStyle<Self>) -> String {
        style.locale(CoreFormatLocale.resolved(style.locale)).format(self)
    }
}

extension Date {
    func formatted(_ style: Date.FormatStyle) -> String {
        style.locale(CoreFormatLocale.resolved(style.locale, clock: true)).format(self)
    }

    func formatted(date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle) -> String {
        formatted(Date.FormatStyle(date: date, time: time))
    }
}

extension Array where Element == String {
    func formatted(_ style: ListFormatStyle<StringStyle, [String]>) -> String {
        style.locale(CoreFormatLocale.resolved(style.locale)).format(self)
    }
}
