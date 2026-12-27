import Foundation

// WristAlerts.swift — which notification may buzz the wrist, and how a repeating buzz runs and stops (PR #124 by
// @Partixel, moved into the core). The hosts supply facts (the strap's state, the stored switches, what kind of post
// arrived, whether a call rings) and keep the timers, the notification listener and the strap command; every rule is
// here, so Android and the iPhone answer the same way.

/// How a wrist alert buzzes: once, or repeating until the strap is double-tapped or the notification goes away.
public enum WristBuzzKind: String, Sendable, Codable, CaseIterable {
    case once = "Once"
    case untilTapped = "UntilTapped"
    case untilDismissed = "UntilDismissed"
}

/// Where an alert came from. A direct cue and a test have no notification that could be dismissed.
public enum WristAlertSource: String, Sendable, Codable, CaseIterable {
    case external, own, phone, direct, test
}

/// The repeat rule: a small state machine the host drives with its own timer.
public enum WristAlertRepeat {
    /// No pattern repeats longer than this, whatever its stored timeout says: a buzz the wearer cannot stop (a
    /// strap off the wrist, a phone in another room) ends on its own.
    public static let hardStopSeconds = 300
    /// The most whole patterns one buzz command asks for.
    public static let maxPulses = 8
    /// A repeating pattern's defaults, as the Android picker and the iPhone's "until tapped" switch use them.
    public static let defaultDelaySeconds = 4
    public static let defaultTimeoutSeconds = 30

    /// What a new alert does.
    public struct Plan: Equatable, Sendable, Codable {
        /// Whole buzz patterns per pulse.
        public let pulses: Int
        /// False: one pulse now and nothing more.
        public let repeats: Bool
        /// Between two pulses, in milliseconds.
        public let intervalMs: Int
        /// From the first pulse to the forced end, in milliseconds (at most `hardStopSeconds`).
        public let timeoutMs: Int
        /// A strap double tap stops it ("until tapped").
        public let stopsOnTap: Bool
        /// A strap double tap also clears the phone notification (the pattern's dismiss switch).
        public let dismissesOnTap: Bool
    }

    public static func plan(kind: WristBuzzKind, loops: Int, delaySeconds: Int, timeoutSeconds: Int, dismiss: Bool,
                            source: WristAlertSource) -> Plan {
        let pulses = min(max(loops, 1), maxPulses)
        // A cue or a test has no post to wait for, so "until dismissed" plays once there.
        let oneShot = kind == .once || (kind == .untilDismissed && (source == .direct || source == .test))
        let timeout = min(max(timeoutSeconds, 1), hardStopSeconds)
        let delay = min(max(delaySeconds, 1), timeout)
        return Plan(pulses: pulses, repeats: !oneShot, intervalMs: delay * 1000, timeoutMs: timeout * 1000,
                    stopsOnTap: !oneShot && kind == .untilTapped, dismissesOnTap: !oneShot && dismiss)
    }

    /// One tick of a repeating alert.
    public enum Step: Equatable, Sendable {
        /// Buzz now; the next tick is due at `nextDueMs` (the host's monotonic clock).
        case buzz(nextDueMs: Int)
        /// The forced end came: stop and remember the alert was silenced, so an update does not restart it.
        case timedOut
        /// The post went away, its channel was switched off or the strap can no longer buzz: stop and forget it.
        case gone
    }

    /// The tick due at `dueMs`, run at `nowMs`, with `remainingMs` to the forced end and `valid` whether the alert
    /// may still buzz (the host asked the policy and the post is still there).
    public static func step(dueMs: Int, nowMs: Int, remainingMs: Int, intervalMs: Int, valid: Bool) -> Step {
        if remainingMs <= 0 { return .timedOut }
        guard valid else { return .gone }
        return .buzz(nextDueMs: min(nextPulseAt(dueMs: dueMs, nowMs: nowMs, intervalMs: intervalMs), nowMs + remainingMs))
    }

    /// The next beat after a tick due at `dueMs` ran at `nowMs`: the closest beat on the original rhythm, so a late
    /// callback never produces an immediate echo.
    public static func nextPulseAt(dueMs: Int, nowMs: Int, intervalMs: Int) -> Int {
        let interval = max(intervalMs, 1)
        let late = max(nowMs - dueMs, 0)
        let missed = (late + interval / 2) / interval
        return dueMs + (missed + 1) * interval
    }

    /// Whether a silenced alert is remembered, so an in-place update of the same post with the same pattern does not
    /// start it again: posts that are updated in place (other apps', a ringing phone, NOOP's own service posts).
    public static func remembersSilence(source: WristAlertSource, fresh: Bool) -> Bool {
        switch source {
        case .external, .phone: return true
        case .own: return !fresh
        case .direct, .test: return false
        }
    }

    /// What a strap double tap does to one running alert.
    public struct Tap: Equatable, Sendable, Codable {
        /// Stop buzzing.
        public let stop: Bool
        /// Clear the phone notification.
        public let dismiss: Bool
        /// The tap was for this alert, so it does not also run the wearer's double-tap action.
        public var handled: Bool { stop || dismiss }
    }

    public static func tap(_ plan: Plan) -> Tap {
        Tap(stop: plan.stopsOnTap, dismiss: plan.dismissesOnTap)
    }
}

/// Whether a notification or cue may buzz the wrist now.
public enum WristAlertPolicy {

    /// In-session cues the wearer started (and the smart alarm); quiet hours never hold these back.
    public static let quietExemptCues: Set<String> = [
        "haptics.breathing", "haptics.intervals", "haptics.liveSession", "haptics.workout", "haptics.targetZone",
        "noop_smart_alarm",
    ]

    /// What the host knows about a post when it arrives.
    public struct Post: Equatable, Sendable {
        /// The same post was already shown (an update in place).
        public var update: Bool
        /// A group summary: the children alert, never the summary.
        public var groupSummary: Bool
        /// Ongoing or a foreground service: progress and status, never news.
        public var ongoing: Bool
        /// The app asked Android to alert only once for it.
        public var onlyAlertOnce: Bool

        public init(update: Bool = false, groupSummary: Bool = false, ongoing: Bool = false, onlyAlertOnce: Bool = false) {
            self.update = update
            self.groupSummary = groupSummary
            self.ongoing = ongoing
            self.onlyAlertOnce = onlyAlertOnce
        }
    }

    public struct Facts: Equatable, Sendable {
        /// The wrist alerts' master switch.
        public var master: Bool
        /// The wearer switched this channel (or this cue) on.
        public var channelEnabled: Bool
        /// Connected and bonded: a buzz command can go out.
        public var strapReady: Bool
        public var worn: Bool
        /// The "only while worn" switch.
        public var onlyWhenWorn: Bool
        /// The quiet hours (`QuietHours.isAlertQuiet`) or the phone's own Do Not Disturb, when followed.
        public var quiet: Bool
        /// The cue or channel (`quietExemptCues`) quiet hours never hold back.
        public var cue: String?
        /// A channel test from the settings: ignores quiet hours, wear and the post rules.
        public var test: Bool
        /// One of NOOP's own channels whose feature is off, so the channel is not offered at all.
        public var hidden: Bool
        /// The post, when the alert mirrors one.
        public var post: Post?

        public init(master: Bool, channelEnabled: Bool, strapReady: Bool, worn: Bool, onlyWhenWorn: Bool = true,
                    quiet: Bool = false, cue: String? = nil, test: Bool = false, hidden: Bool = false,
                    post: Post? = nil) {
            self.master = master
            self.channelEnabled = channelEnabled
            self.strapReady = strapReady
            self.worn = worn
            self.onlyWhenWorn = onlyWhenWorn
            self.quiet = quiet
            self.cue = cue
            self.test = test
            self.hidden = hidden
            self.post = post
        }
    }

    public enum Decision: String, Sendable, Codable, CaseIterable {
        /// Buzz with the channel's pattern.
        case buzz
        /// Leave whatever runs for this post as it is and start nothing (an update that must stay silent).
        case keep
        /// No buzz, and stop one that runs for this post.
        case off, notReady, channelOff, hidden, notWorn, quiet

        public var buzzes: Bool { self == .buzz }
    }

    public static func decide(_ f: Facts) -> Decision {
        guard f.strapReady else { return .notReady }
        guard f.channelEnabled else { return .channelOff }
        guard f.master else { return .off }
        guard !f.hidden else { return .hidden }
        if f.test { return .buzz }
        if let post = f.post {
            // A group summary repeats what its children already said.
            if post.groupSummary { return .keep }
            // Progress and status updates, and posts that asked to alert once, stay silent after the first.
            if post.update && (post.ongoing || post.onlyAlertOnce) { return .keep }
        }
        if !f.worn && f.onlyWhenWorn { return .notWorn }
        if f.quiet && !(f.cue.map(quietExemptCues.contains) ?? false) { return .quiet }
        return .buzz
    }

    /// Whether a call-style post waits for the phone's own ringing state before it buzzes ("call before message"):
    /// an incoming call, or a call post without its type on a channel diallers share, while the phone call alert is
    /// on. The ringing alert then plays the call's own pattern and the post stays silent.
    public static func waitsForPhone(incomingCall: Bool, untypedCall: Bool, phoneCallAlerts: Bool) -> Bool {
        phoneCallAlerts && (incomingCall || untypedCall)
    }

    /// Whether a post that waited may still buzz: not while the phone rings with the call alert on.
    public static func mayBuzzBesideCall(waitedForPhone: Bool, ringing: Bool, phoneCallAlerts: Bool) -> Bool {
        !waitedForPhone || !ringing || !phoneCallAlerts
    }
}
