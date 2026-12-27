// i18n: data
import Foundation
import StrandAnalytics

/// "How accurate is Forge?" (wave 2 of the Forge round of 2026-12-17): what was measured, against what, on how many
/// nights or people, and what is not known, as one table both phones read. The words live in the app layer
/// (`AccuracyText`, compiled into the Apple apps and into the Android core), the facts here, so the two pages cannot
/// state a different figure or a different lab set.
///
/// Every figure below is copied from a written measurement in this repository, with its lab set; nothing is
/// rounded here and nothing is measured anew. A figure that is not written down with its set does not belong in
/// this table. Sources:
///
/// - Detection (where a night starts and ends, sleep time, awake share), `Tools/SleepPSG --section edges`, recorded
///   in `docs/fork/decisions.md` under 2026-12-17 ("Heart rate does not move a night's edges; detection is now scored
///   against the lab"), the shipped detector without the rejected heart-rate trim.
/// - Deep sleep share, `Tools/SleepPSG/README.md` sections 2 to 3 and 7: the mean of per-subject shares on sleep-accel
///   (15.16 % against 14.76 %), and the mean per-subject deep error at the shipped prior 0.15 (7.99 points).
/// - REM share, `docs/fork/decisions.md` 2026-11-27: on Wearanize+ the standard recipe's REM share bias is +6.0 points.
///
/// No figure on this page names or compares another app or another wearable's own scores. The lab sets used other
/// wrist devices; Forge's own computation was replayed over their recordings, which the "not this strap" limit says.
///
/// Analysis migration required: no. A page that presents existing measurements; no derived value changes.
public enum AccuracyClaims {

    /// The page's four parts, in the order they are shown.
    public enum Section: String, CaseIterable, Codable, Sendable {
        case sleep
        case heart
        /// What is not known, said as plainly as what is.
        case unknowns
        /// Where the data stays, and that the code is open.
        case yourData
    }

    /// A sleep-lab set a figure was measured on. Names are proper nouns and stay untranslated.
    public enum Dataset: String, CaseIterable, Codable, Sendable {
        /// PhysioNet sleep-accel v1.0.0 (Walch et al., SLEEP 2019): wrist movement and heart rate beside a scored lab
        /// night, no beat-to-beat intervals.
        case sleepAccel
        /// Wearanize+ OA (Radboud University): a wrist device with beat-to-beat intervals beside a scored lab night.
        case wearanize

        /// The set's name as the page prints it.
        public var name: String {
            switch self {
            case .sleepAccel: return "sleep-accel (PhysioNet)"
            case .wearanize: return "Wearanize+ (Radboud University)"
            }
        }

        /// Lab nights scored by people.
        public var nights: Int {
            switch self {
            case .sleepAccel: return 31
            case .wearanize: return 88
            }
        }

        /// Separate people, where the set's write-up in this repository counts them (sleep-accel: one night each).
        /// Nil where only nights are written down.
        public var people: Int? {
            switch self {
            case .sleepAccel: return 31
            case .wearanize: return nil
            }
        }

        /// Whether the set carries the time between heartbeats, the signal a WHOOP strap sends.
        public var beatToBeat: Bool { self == .wearanize }
    }

    /// One entry of the page. The order of `allCases` is the order on the page.
    public enum Claim: String, CaseIterable, Codable, Sendable {
        // Sleep, against the lab.
        case sleepStart, wakeUp, sleepTime, awakeInNight, deepSleep, remSleep
        // Heart: what each figure is, and that no lab check of the strap's own readings exists here.
        case restingHeartRate, heartRateVariability, bloodOxygen
        // What is not known.
        case stagesLessCertain, stillAwake, notThisStrap, whoop40Movement, smallGroups, ownScores
        // Your data.
        case staysOnDevice, noAccount, openSource, buildYourself

        public var section: Section {
            switch self {
            case .sleepStart, .wakeUp, .sleepTime, .awakeInNight, .deepSleep, .remSleep: return .sleep
            case .restingHeartRate, .heartRateVariability, .bloodOxygen: return .heart
            case .stagesLessCertain, .stillAwake, .notThisStrap, .whoop40Movement, .smallGroups, .ownScores: return .unknowns
            case .staysOnDevice, .noAccount, .openSource, .buildYourself: return .yourData
            }
        }

        /// The lab sets the claim's figure rests on; empty for a claim with no lab figure.
        public var datasets: [Dataset] {
            switch self {
            case .sleepStart, .wakeUp, .sleepTime: return [.sleepAccel, .wearanize]
            case .awakeInNight, .remSleep: return [.wearanize]
            case .deepSleep: return [.sleepAccel]
            case .smallGroups: return [.sleepAccel, .wearanize]
            default: return []
            }
        }

        /// A web page the entry opens: the open source code.
        public var link: String? { self == .openSource ? AccuracyClaims.sourceURL : nil }
    }

    /// The claims of one section, in page order.
    public static func claims(in section: Section) -> [Claim] {
        Claim.allCases.filter { $0.section == section }
    }

    /// The open source code: the repository the About page links as the project home.
    public static let sourceURL = "https://github.com/DX23876/noop_forge"

    /// The measured figures, as written down (see the type's sources). The words round them.
    public enum Figures {
        /// Median minutes the night starts before the lab's sleep onset, on both sets with heart rate (2026-12-17).
        public static let onsetEarlyMedianMinutes = 9.0
        /// The final awakening, against the lab's, in median minutes: "right to the minute" (2026-12-17).
        public static let wakeUpMedianMinutesOff = 0.0
        /// Mean minutes of sleep counted beyond the lab's, per set (2026-12-17).
        public static let sleepOvercountMinutes: [Dataset: Double] = [.sleepAccel: 22, .wearanize: 8.2]
        /// Mean absolute sleep-time error of one night, minutes, Wearanize+ (2026-12-17).
        public static let sleepTimeNightErrorMinutes = 25.1
        /// Mean absolute error of one night's awake share, points of the night, Wearanize+ (2026-12-17).
        public static let awakeShareNightErrorPoints = 5.3
        /// Deep sleep's share of the night, mean of per-subject shares on sleep-accel: Forge and the lab (README §3).
        public static let deepShareForge = 15.16
        public static let deepShareLab = 14.76
        /// Mean per-subject distance of the deep share from the lab's, points of the night, sleep-accel (README §7).
        public static let deepShareNightErrorPoints = 7.99
        /// REM share above the lab's, points of the night, Wearanize+, standard recipe (2026-11-27).
        public static let remExtraPoints = 6.0
        /// The resting heart rate is the calmest stretch of this many minutes asleep (`SleepStager.sessionRestingHR`,
        /// whose window is a local `5 * 60`).
        public static let restingWindowMinutes = 5
        /// A beat further than this share from its neighbours is dropped before HRV, the analyzer's own threshold.
        public static var beatJumpFraction: Double { HRVAnalyzer.ectopicThreshold }
    }
}
