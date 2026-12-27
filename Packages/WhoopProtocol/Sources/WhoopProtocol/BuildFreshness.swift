import Foundation

/// How old an installed build is, and whether a published release is newer than it.
///
/// The build stamp (`NOOPBuildStamp` on Apple, `BuildConfig.BUILD_STAMP` on Android) reads
/// `"<channel> <commit> <yyyy-MM-dd>"`, written by the workflows that build for other people
/// (`fork-testing-build.yml`, `fork-release.yml`, `publish-ios-release.yml`, `android-release.yml`).
/// The date is the UTC day the build was made.
///
/// Why this exists (2026-12-19): a tester kept a testing build from 12 Dec for a week after the release that
/// fixed the bug they were reporting. A testing build carries the version of the release it leads up to,
/// so the testing build of 12 Dec and the release of 14 Dec both read "13.1.0" and the update check, which
/// compared only version numbers, told that tester they were up to date. A testing build therefore also
/// compares its own day with the day the release was published, and says how old it is in plain words.
///
/// One resolver for both platforms: Android reaches it through `build.freshness` in NoopCoreJNI.
public enum BuildFreshness {

    /// From this age on a testing build says it may be out of date.
    public static let staleAfterDays = 14

    public struct Stamp: Equatable, Sendable {
        /// `testing`, `release`, or whatever channel word the builder supplied.
        public let channel: String
        public let commit: String
        /// The UTC day the build was made, `yyyy-MM-dd`.
        public let day: String

        public var isTesting: Bool { channel == "testing" }
    }

    /// The stamp's parts, or nil for a stamp without a channel, a commit and a day (a local build stamps a
    /// bare commit, which has no date to read).
    public static func parse(_ stamp: String?) -> Stamp? {
        guard let stamp else { return nil }
        let parts = stamp.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard parts.count == 3, dayNumber(parts[2]) != nil else { return nil }
        return Stamp(channel: parts[0], commit: parts[1], day: parts[2])
    }

    /// Whole days from `buildDay` to `today` (both `yyyy-MM-dd`), never below zero: a device clock behind
    /// the build reads as a build from today rather than one from the future.
    public static func ageDays(buildDay: String, today: String) -> Int? {
        guard let built = dayNumber(buildDay), let now = dayNumber(today) else { return nil }
        return max(0, now - built)
    }

    /// Should the app say this build may be out of date? Only a testing build, and only from
    /// `staleAfterDays` on: a release is replaced by the next release, which the update check reports.
    public static func isStale(_ stamp: Stamp?, today: String) -> Bool {
        guard let stamp, stamp.isTesting, let age = ageDays(buildDay: stamp.day, today: today) else { return false }
        return age >= staleAfterDays
    }

    /// Is the published release newer than what is installed?
    ///
    /// A higher version always is. A testing build also counts a release of the SAME version as newer when
    /// it was published on a later day than the build was made, because the testing build only led up to it.
    /// Same day is not enough: the stamp has no time, and the testing build may have come after the release.
    /// `publishedAt` is GitHub's `published_at` (ISO 8601, UTC); only its day is read.
    public static func releaseIsNewer(latestVersion: String, publishedAt: String?,
                                      currentVersion: String, stamp: Stamp?) -> Bool {
        if VersionCheck.isNewer(latestVersion, than: currentVersion) { return true }
        guard let stamp, stamp.isTesting, !VersionCheck.isNewer(currentVersion, than: latestVersion),
              let publishedAt, let published = dayNumber(String(publishedAt.prefix(10))),
              let built = dayNumber(stamp.day) else { return false }
        return published > built
    }

    /// Whether a testing build was made on a later UTC day than the release was published, nil when either day is
    /// unknown. The same day is not later: a stamp carries no time of day, so a build of that day may predate the
    /// release, and an "update available" row about it must not be dropped on a guess.
    public static func builtAfterRelease(publishedAt: String?, stamp: Stamp?) -> Bool? {
        guard let stamp, let publishedAt, let published = dayNumber(String(publishedAt.prefix(10))),
              let built = dayNumber(stamp.day) else { return nil }
        return built > published
    }

    /// Today's UTC day as `yyyy-MM-dd`, the calendar the stamp is written in.
    public static func utcDay(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }

    /// Days since 1970-01-01 for a `yyyy-MM-dd` string, or nil when it is not one.
    public static func dayNumber(_ day: String) -> Int? {
        let parts = day.split(separator: "-")
        guard day.count == 10, parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        // Civil-from-days inverse (Howard Hinnant), exact for the proleptic Gregorian calendar.
        let yy = m <= 2 ? y - 1 : y
        let era = (yy >= 0 ? yy : yy - 399) / 400
        let yoe = yy - era * 400
        let mp = (m + 9) % 12
        let doy = (153 * mp + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }
}
