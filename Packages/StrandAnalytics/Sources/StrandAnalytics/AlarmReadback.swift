import Foundation

/// Whether the alarm time a strap reports back can be compared with the one we sent (#1706).
///
/// The two halves are persisted under flat, device-less keys — `alarm.lastArmSentEpoch` and
/// `alarm.lastReportedEpoch`. On an install with more than one strap registered they can therefore
/// describe DIFFERENT devices, and comparing them then produces a confident "strap didn't accept the
/// time" about a strap that was never asked. On Android the readback is written only on the WHOOP 4.0
/// path, so a 5.0-active install could only ever be comparing across straps.
///
/// That verdict is not cosmetic here: it also drives `alarm.rejectStreak`, which raises a warning in
/// SmartAlarmView at two. A cross-strap comparison could climb that streak forever.
///
/// So attribution is required, not assumed: unless both halves are known to come from the same strap,
/// this refuses to judge. Refusing is the same stance `WindowedStreamPlan` takes — a diagnosis that
/// cannot be proven is worse than none, because it sends the reader after the wrong device.
///
/// #2322 extends that from the same strap to the same ARM. `alarm.lastReportedEpoch` is written ONLY when
/// the readback frame decodes; the decode-failure branch logs raw hex and leaves the old value standing.
/// So an arm whose readback never decoded leaves a FRESH sent epoch beside a STALE reported one, and the
/// export then prints a confident "strap didn't accept the time" assembled from two different arms.
/// Decode failures are not hypothetical: the strap log attached to issue #2302 carries one on a
/// neighbouring frame, which is where this was noticed. That issue is about HRV, not alarms.
///
/// The arrival times were already persisted for both halves (`alarm.lastArmAt`, `alarm.lastReportedAt`) and
/// simply were not consulted; comparing them is the whole guard.
///
/// Twin of Kotlin `AlarmReadback`.
public enum AlarmReadback {

    /// Seconds of slack allowed between what we armed and what the strap reports back.
    public static let toleranceS = 120

    public enum Verdict: Equatable {
        /// Same strap, and the readback agrees within `toleranceS`.
        case matches
        /// Same strap, and it does not. This is the only value that means the strap refused.
        case mismatch
        /// The two halves came from different straps. Nothing can be concluded about either.
        case differentStrap
        /// One or both halves predate device attribution, so they cannot be tied to a strap.
        case unattributed
        /// The readback on hand is OLDER than the arm it is being compared against, so it answered an
        /// EARLIER arm. Same strap, but not the same question, and nothing can be concluded.
        case staleReadback
        /// Same strap, same arm, and the strap answers that it has NO alarm stored at all (the epoch
        /// field decodes to 0). The plainest refusal a strap can give — it kept nothing — and it is
        /// counted as one. It arrives on its own branch because there is no reported time to compare:
        /// treating the sentinel as a time would make it a 1970 "mismatch", which reads as a strap that
        /// stored the wrong moment rather than one that stored nothing.
        case reportsNoAlarm
    }

    /// Whether this pair can be compared at all, and why not when it cannot. ONE place, because every
    /// entry point below has to ask the same three questions in the same order; a second copy is how the
    /// two start answering differently (#1635, #2322).
    private static func unusable(sentDeviceId: String?, reportedDeviceId: String?,
                                 sentAt: Double?, reportedAt: Double?) -> Verdict? {
        guard let sentDeviceId, !sentDeviceId.isEmpty,
              let reportedDeviceId, !reportedDeviceId.isEmpty else { return .unattributed }
        guard sentDeviceId == reportedDeviceId else { return .differentStrap }
        // Ordered AFTER attribution on purpose: a cross-strap pair is unusable whether or not it is also
        // stale, and naming the strap problem first sends the reader to the real one.
        if let sentAt, let reportedAt, sentAt > 0, reportedAt > 0, reportedAt < sentAt {
            return .staleReadback
        }
        return nil
    }

    /// The verdict for a strap that answered the readback with its "nothing stored" sentinel.
    ///
    /// Same guards as every other readback: without attribution, from another strap, or older than the
    /// arm it would be judging, it concludes nothing. A diagnosis may only assert what it can attribute,
    /// and "this strap refused the alarm you just set" is exactly such an assertion.
    public static func noAlarmVerdict(sentDeviceId: String?, reportedDeviceId: String?,
                                      sentAt: Double? = nil, reportedAt: Double? = nil) -> Verdict {
        unusable(sentDeviceId: sentDeviceId, reportedDeviceId: reportedDeviceId,
                 sentAt: sentAt, reportedAt: reportedAt) ?? .reportsNoAlarm
    }

    /// `sentAt` and `reportedAt` are WALL-CLOCK arrival stamps for the two halves, in whatever unit this
    /// platform's store already holds (Apple: `Date().timeIntervalSince1970`). Only their ORDER is read,
    /// never their difference, so the unit does not have to match the Kotlin twin's; both sides compare
    /// two stamps taken from their OWN clock. `nil` on either means "not recorded" (an install that
    /// predates the keys), and staleness is then not judged rather than guessed.
    public static func verdict(
        sentEpoch: Int,
        reportedEpoch: Int,
        sentDeviceId: String?,
        reportedDeviceId: String?,
        // Ordered to match the Kotlin twin, where `toleranceS` has to keep its historical position
        // because Kotlin permits positional calls. Labels make the order harmless here; matching it
        // keeps the two signatures readable side by side.
        toleranceS: Int = AlarmReadback.toleranceS,
        sentAt: Double? = nil,
        reportedAt: Double? = nil
    ) -> Verdict {
        if let unusable = unusable(sentDeviceId: sentDeviceId, reportedDeviceId: reportedDeviceId,
                                   sentAt: sentAt, reportedAt: reportedAt) { return unusable }
        return abs(reportedEpoch - sentEpoch) > toleranceS ? .mismatch : .matches
    }

    /// The suffix the debug export appends after the reported time. Byte-identical to the Kotlin twin.
    public static func suffix(_ verdict: Verdict) -> String {
        switch verdict {
        case .matches: return "  ✓ matches"
        case .mismatch: return "  ⚠️ MISMATCH — strap didn't accept the time"
        case .differentStrap: return "  (readback is from a different strap — not comparable)"
        case .unattributed: return "  (no strap recorded for one of these — not comparable)"
        case .staleReadback: return "  (readback predates this arm — not comparable)"
        case .reportsNoAlarm: return "  ⚠️ strap reports NO alarm stored"
        }
    }

    /// Whether this verdict may advance the consecutive-rejection streak. Only a proven same-strap,
    /// same-arm disagreement counts: an unattributed, cross-strap or stale reading must leave the streak
    /// untouched rather than reset it, since none of the three is evidence either way.
    /// `reportsNoAlarm` counts for the same reason `mismatch` does, and more plainly: the strap was asked
    /// what it has armed and answered "nothing". Before this it fell outside the streak entirely, so the
    /// Alarms screen's warning — built for a strap that will not keep an alarm — never appeared to the
    /// people whose straps say so outright (#2893, reported 2026-11-17).
    public static func countsAsRejection(_ verdict: Verdict) -> Bool {
        verdict == .mismatch || verdict == .reportsNoAlarm
    }

    /// How often one arm is sent again after the strap answered with another time, or with none.
    public static let maxRepeats = 2

    /// Whether an arm is sent once more, the old alarm cleared first (DX23876/noop_forge#165). A 4.0 kept an
    /// earlier 11:00 when 07:00 followed it: no answer to the second arm, the readback still said 11:00, and
    /// nothing asked again, so the strap stayed silent at seven. Only a refusal the streak also counts is
    /// repeated, only while the wake time is still ahead, and only `maxRepeats` times, so a strap that never
    /// takes an alarm costs a few writes and then reaches the warning on the Alarms page.
    /// The Kotlin transport carries the same rule as `WhoopBleClient.shouldRepeatAlarmArm`.
    public static func shouldRepeatArm(_ verdict: Verdict, sentEpoch: Int, now: Int, repeats: Int) -> Bool {
        countsAsRejection(verdict) && repeats < maxRepeats && sentEpoch > now + 60
    }

    /// How long after the strap rang a repeat stays back, in seconds.
    public static let quietAfterRinging = 180

    /// Seconds a repeat waits before it clears the old alarm. The next day's time goes out the moment the strap
    /// reports it rang; whether clearing an alarm stops a 4.0 that is still buzzing is not known, so the repeat stays
    /// back until the wearer has been woken. `lastFired` is 0 when it never rang.
    /// The Kotlin transport carries the same rule as `WhoopBleClient.alarmRepeatHoldSeconds`.
    public static func repeatHold(lastFired: Int, now: Int) -> Int {
        let since = now - lastFired
        return lastFired > 0 && since >= 0 && since < quietAfterRinging ? quietAfterRinging - since : 0
    }

    /// Whether this verdict is evidence the strap DID accept, which clears the streak.
    public static func clearsRejectionStreak(_ verdict: Verdict) -> Bool { verdict == .matches }

    /// Status of the stored alarm shown on the Alarms screen (WHOOP 5/MG).
    public enum Stored: Equatable {
        case notSent
        case noAnswer
        case kept(epoch: Int)
        case other(epoch: Int)
        case nothing
    }

    /// Resolve what the strap has stored for the expected wake instant.
    /// Zero/negative epochs and timestamps and empty device ids count as absent.
    public static func stored(
        expectedEpoch: Int?,
        sentEpoch: Int?,
        sentAt: Double?,
        sentDeviceId: String?,
        reportedEpoch: Int?,
        reportedAt: Double?,
        noneAt: Double?,
        reportedDeviceId: String?,
        toleranceS: Int = AlarmReadback.toleranceS
    ) -> Stored {
        let validSent = sentEpoch.flatMap { $0 > 0 ? $0 : nil }
        guard let sent = validSent else { return .notSent }
        guard let expected = expectedEpoch, expected > 0,
              abs(sent - expected) <= toleranceS else { return .noAnswer }
        guard let sentDeviceId, !sentDeviceId.isEmpty,
              let reportedDeviceId, !reportedDeviceId.isEmpty,
              sentDeviceId == reportedDeviceId else { return .noAnswer }
        guard let sentAt, sentAt > 0 else { return .noAnswer }

        let freshReportedAt = reportedAt.flatMap { $0 > 0 && $0 >= sentAt ? $0 : nil }
        let freshNoneAt = noneAt.flatMap { $0 > 0 && $0 >= sentAt ? $0 : nil }

        switch (freshReportedAt, freshNoneAt) {
        case (nil, nil):
            return .noAnswer
        case (nil, _?):
            return .nothing
        case (let r?, let n?) where n >= r:
            return .nothing
        case (_?, _):
            guard let reported = reportedEpoch, reported > 0 else { return .noAnswer }
            return abs(reported - expected) <= toleranceS ? .kept(epoch: reported) : .other(epoch: reported)
        }
    }

    /// Honest one-line strap alarm status shared by Alarms (`TopAlarmStrapTruth`) and Sleep (`ForgeComingNightAlarmStatus`).
    public enum StrapTruth: Equatable {
        case off
        case notTonight(Date)
        case onStrap
        case notOnStrapYet
    }

    /// Resolve the single honest strap alarm status for `expected`.
    /// Reports `.onStrap` only when the strap is known to hold `expected` (`AlarmReadback.stored == .kept`)
    /// and is not rejecting alarms (`rejectStreak < 2`).
    public static func strapTruth(
        enabled: Bool,
        willArm: Bool,
        expected: Date?,
        sentEpoch: Int,
        sentAt: Double,
        sentDeviceId: String,
        reportedEpoch: Int,
        reportedAt: Double,
        noneAt: Double,
        reportedDeviceId: String,
        deviceId: String,
        rejectStreak: Int,
        now: Date,
        calendar: Calendar = .current
    ) -> StrapTruth {
        guard enabled else { return .off }
        guard willArm, let expected else { return .notOnStrapYet }
        let wakeDay = calendar.date(byAdding: .day, value: calendar.component(.hour, from: now) < 4 ? 0 : 1,
                                    to: calendar.startOfDay(for: now)) ?? now
        if let noon = calendar.date(byAdding: .hour, value: 12, to: wakeDay), expected >= noon {
            return .notTonight(expected)
        }
        guard rejectStreak < 2 else { return .notOnStrapYet }
        guard Double(sentEpoch) > now.timeIntervalSince1970,
              !deviceId.isEmpty,
              sentDeviceId == deviceId else { return .notOnStrapYet }
        let state = stored(
            expectedEpoch: Int(expected.timeIntervalSince1970),
            sentEpoch: sentEpoch > 0 ? sentEpoch : nil,
            sentAt: sentAt > 0 ? sentAt : nil,
            sentDeviceId: sentDeviceId,
            reportedEpoch: reportedEpoch > 0 ? reportedEpoch : nil,
            reportedAt: reportedAt > 0 ? reportedAt : nil,
            noneAt: noneAt > 0 ? noneAt : nil,
            reportedDeviceId: reportedDeviceId.isEmpty ? nil : reportedDeviceId
        )
        if case .kept = state {
            return .onStrap
        }
        return .notOnStrapYet
    }
}
