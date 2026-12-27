import Foundation

// MARK: - FTMS trainer control: who may say what, and when (training overhaul S5.2, G9, G32, G39)
//
// The state machine between a guided ride and the trainer. It decides every byte that is written; the phone only
// carries the actions it returns and feeds back what the trainer sent. Its rules:
//
//   1. Control begins only with the wearer's press on Start (`WearerStart`), a fresh one each time. Connecting,
//      reconnecting, a trainer that comes back or a new step of the session never begin it.
//   2. Stop works in every phase. No target leaves after it; the trainer is stopped and handed back with a reset. A
//      trainer that does not answer is let go by ending the connection, which ends the control on its side too.
//   3. Watts are held to the range the trainer states. A trainer that states none, or cannot hold watts, is refused.
//   4. One command at a time: the next waits for the answer. Of several new targets only the newest is sent.
//   5. Every command, answer code, status and refusal is recorded (`log`), unknown codes with their number.
//   6. A lost connection, the trainer taking the control back, its reset, stop or safety key end the control. Going on
//      needs a new press.
//
// This controls a trainer and never a strap. It has not been run against a real trainer: see the notes on
// `answerTimeoutS` and `finishStarting`.
//
// Pure and clock-free: the caller passes a steadily rising time in seconds, the same clock for every call.
// Analysis migration required: no.

public struct FTMSTrainerControl: Equatable, Sendable {

    // MARK: Types

    /// The wearer's press on Start. Made in the button's own action and nowhere else; it counts once and only while it
    /// is fresh, so a stored one cannot begin the control later.
    public struct WearerStart: Equatable, Sendable {
        public let pressedAt: Double
        public init(pressedAt: Double) { self.pressedAt = pressedAt }
    }

    public enum Phase: String, Codable, CaseIterable, Sendable {
        case disconnected
        /// Connected; the trainer is read and not controlled.
        case ready
        case requestingControl
        case starting
        /// The trainer holds the watts.
        case holding
        case paused
        /// Stopping and handing the trainer back.
        case releasing
    }

    /// Why Start did nothing.
    public enum StartRefusal: String, Error, Codable, CaseIterable, Sendable {
        case notConnected
        /// The press was used before, is too old or lies ahead of the clock.
        case pressNotFresh
        case alreadyControlling
        /// The trainer cannot hold watts.
        case powerNotSupported
        /// It says it can, but not between which watts.
        case powerRangeUnknown
    }

    /// Why the control ended.
    public enum EndReason: String, Codable, CaseIterable, Sendable {
        case stoppedByWearer
        case connectionLost
        /// The trainer gave the control to someone else.
        case controlLost
        case stoppedAtTrainer
        case safetyKey
        case trainerReset
        /// The trainer did not give the control.
        case controlRefused
        /// It gave the control but does not take watts.
        case powerRefused
        case noAnswer
    }

    public enum Action: Equatable, Sendable {
        /// Write to the control point (2AD9), with response.
        case write([UInt8])
        /// End the connection: the last resort that frees a trainer which does not answer.
        case disconnect
    }

    /// One line of the record a wearer can send in when a trainer does not do what it should.
    public struct LogEntry: Equatable, Codable, Sendable {
        public enum Kind: String, Codable, Sendable {
            case connected, startRefused, sent, answer, noAnswer, writeFailed, status, unexpected, ended
        }
        public var at: Double
        public var kind: Kind
        /// The op code, result, status or reason in a fixed word.
        public var what: String
        /// The answer's or the write error's code as it came.
        public var code: Int?
        public var hex: String?

        /// `12.3 answer setTargetPower failed code=4 80 05 04`.
        public var line: String {
            [String(format: "%.1f", at), kind.rawValue, what, code.map { "code=\($0)" }, hex]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        }
    }

    // MARK: Constants (NOOP choices)

    /// How long a command may stay unanswered. The specification leaves a procedure the 30 seconds of a Bluetooth
    /// transaction; a rider waiting for the next interval cannot. NOOP choice, to be checked on real trainers.
    public static let answerTimeoutS = 5.0
    /// How long Stop waits for the answer to the command before it, then it is sent anyway.
    public static let stopPatienceS = 1.0
    /// How long stopping and handing back may take before the connection is ended instead.
    public static let releaseTimeoutS = 5.0
    /// A press on Start older than this is no longer the wearer's present wish.
    public static let pressFreshS = 10.0
    /// This many targets in a row refused or unanswered end the control.
    public static let maxFailedTargets = 3
    public static let maxLogEntries = 500

    // MARK: Observable state

    public private(set) var phase: Phase = .disconnected
    public private(set) var features: FTMSFeatures?
    public private(set) var powerRange: FTMSPowerRange?
    /// The watts asked for, already inside the trainer's range.
    public private(set) var targetWatts: Int?
    /// The watts the trainer last accepted.
    public private(set) var acceptedWatts: Int?
    /// The watts the trainer last said it holds (its status), nil when it never does.
    public private(set) var reportedWatts: Int?
    /// The last answer that was not a success, for the screen's plain sentence; cleared by a new Start.
    public private(set) var lastRefusal: FTMSControlResponse?
    /// How the last control ended; nil while none has, cleared by a new Start.
    public private(set) var ended: EndReason?
    /// False when the trainer had to be let go by ending the connection.
    public private(set) var handedBack = true
    public private(set) var log: [LogEntry] = []

    // MARK: Internals

    private struct Pending: Equatable, Sendable { var command: FTMSCommand; var sentAt: Double }
    private enum Outcome: Equatable { case result(FTMSResult), noAnswer, writeFailed }

    private var pending: Pending?
    private var queue: [FTMSCommand] = []
    /// The watts last sent, whatever came of them, so a refused value is not sent again and again.
    private var attemptedWatts: Int?
    private var failedTargets = 0
    private var lastPress: Double?
    private var pausedAtTrainer = false
    private var releaseStartedAt: Double?
    private var releaseReason: EndReason?

    public init() {}

    /// Whether NOOP controls the trainer, or is about to or still handing it back.
    public var isActive: Bool {
        switch phase {
        case .disconnected, .ready: return false
        case .requestingControl, .starting, .holding, .paused, .releasing: return true
        }
    }

    /// Why Start would be refused for this trainer, before any press; nil when it can begin.
    public var startBlocker: StartRefusal? {
        if phase == .disconnected { return .notConnected }
        if isActive { return .alreadyControlling }
        guard features?.holdsPower == true else { return .powerNotSupported }
        return powerRange == nil ? .powerRangeUnknown : nil
    }

    // MARK: The connection

    /// The trainer is connected and its feature and power range were read (nil when it has none). Nothing is written.
    public mutating func connected(features: FTMSFeatures?, powerRange: FTMSPowerRange?, now: Double) {
        if phase != .disconnected { disconnected(now: now) }
        self.features = features; self.powerRange = powerRange
        phase = .ready
        record(now, .connected, features?.holdsPower == true ? "holdsPower" : "readOnly",
               hex: powerRange.map { Self.hex($0.encoded) })
    }

    /// The connection is gone, for whatever reason. The control is over and does not come back by itself.
    public mutating func disconnected(now: Double) {
        guard phase != .disconnected else { return }
        if isActive { finish(releaseReason ?? .connectionLost, now: now) }
        phase = .disconnected
        features = nil; powerRange = nil; reportedWatts = nil
    }

    // MARK: The wearer

    /// Begins the control: asks for it, starts the trainer, then sets `watts`.
    public mutating func start(_ press: WearerStart, watts: Int, now: Double) -> Result<[Action], StartRefusal> {
        var refusal = startBlocker
        if refusal == nil {
            let age = now - press.pressedAt
            if !(age >= 0 && age <= Self.pressFreshS) || lastPress.map({ press.pressedAt <= $0 }) == true {
                refusal = .pressNotFresh
            }
        }
        if let refusal {
            record(now, .startRefused, refusal.rawValue)
            return .failure(refusal)
        }
        guard let range = powerRange else { return .failure(.powerRangeUnknown) }
        lastPress = press.pressedAt
        ended = nil; lastRefusal = nil; handedBack = true
        acceptedWatts = nil; reportedWatts = nil; attemptedWatts = nil; failedTargets = 0
        targetWatts = range.clamp(watts)
        phase = .requestingControl
        queue = [.requestControl]
        return .success(pump(now))
    }

    /// The watts to hold from now on. Does nothing while NOOP does not control the trainer.
    public mutating func setTarget(watts: Int, now: Double) -> [Action] {
        guard isActive, phase != .releasing, let range = powerRange else { return [] }
        targetWatts = range.clamp(watts)
        return pump(now)
    }

    /// Pauses the trainer. One that cannot pause is eased to its lowest watts instead.
    public mutating func pause(now: Double) -> [Action] {
        guard phase == .holding || phase == .starting else { return [] }
        phase = .paused
        pausedAtTrainer = false
        queue = [.pause]
        return pump(now)
    }

    public mutating func resume(now: Double) -> [Action] {
        guard phase == .paused else { return [] }
        phase = .starting
        pausedAtTrainer = false
        attemptedWatts = nil
        queue = [.startOrResume]
        return pump(now)
    }

    /// Ends the control in any phase and hands the trainer back.
    public mutating func stop(now: Double) -> [Action] {
        guard isActive, phase != .releasing else { return [] }
        return beginRelease(.stoppedByWearer, commands: [.stop, .reset], now: now)
    }

    // MARK: The trainer

    /// An indication of the control point.
    public mutating func received(controlPoint data: [UInt8], now: Double) -> [Action] {
        guard let answer = FTMSControlResponse(data) else {
            record(now, .unexpected, "controlPoint", hex: Self.hex(data))
            return []
        }
        let word = answer.opCode.map { "\($0)" } ?? "op\(answer.requestCode)"
        guard let waiting = pending, waiting.command.opCode.rawValue == answer.requestCode else {
            record(now, .unexpected, "\(word) \(answer.result.name)", code: Int(answer.result.code), hex: Self.hex(data))
            return []
        }
        record(now, .answer, "\(word) \(answer.result.name)", code: Int(answer.result.code), hex: Self.hex(data))
        if answer.result != .success { lastRefusal = answer }
        pending = nil
        return resolved(waiting.command, .result(answer.result), now: now)
    }

    /// The write itself failed on the Bluetooth layer, with its error code when there is one.
    public mutating func writeFailed(code: Int?, now: Double) -> [Action] {
        guard let waiting = pending else { return [] }
        record(now, .writeFailed, "\(waiting.command.opCode)", code: code)
        pending = nil
        return resolved(waiting.command, .writeFailed, now: now)
    }

    /// A Fitness Machine Status notification.
    public mutating func received(status data: [UInt8], now: Double) -> [Action] {
        guard let status = FTMSStatus(data) else {
            record(now, .unexpected, "status", hex: Self.hex(data))
            return []
        }
        record(now, .status, "\(status)", hex: Self.hex(data))
        if case .targetPower(let watts) = status { reportedWatts = watts }
        guard isActive else { return [] }
        if status == .controlLost { return finish(phase == .releasing ? releaseReason ?? .controlLost : .controlLost, now: now) }
        guard phase != .releasing else { return [] }
        switch status {
        case .reset: return finish(.trainerReset, now: now)
        case .stopped: return beginRelease(.stoppedAtTrainer, commands: [.reset], now: now)
        case .safetyKey: return beginRelease(.safetyKey, commands: [.reset], now: now)
        case .paused where phase != .paused:
            phase = .paused
            pausedAtTrainer = true
            queue = []
            return []
        case .started where phase == .paused && pausedAtTrainer:
            // The wearer went on at the trainer itself, within the session they started.
            phase = .holding
            pausedAtTrainer = false
            attemptedWatts = nil
            return pump(now)
        case .paused, .started, .targetPower, .controlLost, .other: return []
        }
    }

    /// To be called about once a second while the trainer is connected: notices answers that never come.
    public mutating func tick(now: Double) -> [Action] {
        if phase == .releasing {
            if let began = releaseStartedAt, now - began >= Self.releaseTimeoutS { return letGo(now: now) }
            if let waiting = pending, now - waiting.sentAt >= Self.stopPatienceS, waiting.command != .reset {
                record(now, .noAnswer, "\(waiting.command.opCode)")
                pending = nil
                return pump(now)
            }
            return []
        }
        guard let waiting = pending, now - waiting.sentAt >= Self.answerTimeoutS else { return [] }
        record(now, .noAnswer, "\(waiting.command.opCode)")
        pending = nil
        return resolved(waiting.command, .noAnswer, now: now)
    }

    // MARK: Transitions

    private mutating func resolved(_ command: FTMSCommand, _ outcome: Outcome, now: Double) -> [Action] {
        if phase == .releasing {
            switch (command, outcome) {
            case (.reset, .result(.success)): return finish(releaseReason ?? .stoppedByWearer, now: now)
            // A reset without the control: there is nothing left to hand back.
            case (.reset, .result(.controlNotPermitted)): return finish(releaseReason ?? .stoppedByWearer, now: now)
            case (.reset, _): return letGo(now: now)
            // The control was never given.
            case (.requestControl, .result(let r)) where r != .success:
                return finish(releaseReason ?? .stoppedByWearer, now: now)
            default: return pump(now)
            }
        }
        if outcome == .result(.controlNotPermitted) {
            return finish(command == .requestControl ? .controlRefused : .controlLost, now: now)
        }
        switch command {
        case .requestControl:
            guard outcome == .result(.success) else {
                if case .result = outcome { return finish(.controlRefused, now: now) }
                return finish(.noAnswer, now: now)
            }
            phase = .starting
            queue = [.startOrResume]
            return pump(now)
        case .startOrResume:
            return finishStarting(now: now)
        case .setTargetPower(let watts):
            if outcome == .result(.success) {
                acceptedWatts = watts; failedTargets = 0
                return pump(now)
            }
            failedTargets += 1
            if outcome == .result(.notSupported) || failedTargets >= Self.maxFailedTargets {
                if case .result = outcome { return beginRelease(.powerRefused, commands: [.stop, .reset], now: now) }
                return beginRelease(.noAnswer, commands: [.stop, .reset], now: now)
            }
            // An unanswered target may never have arrived; a refused one is not sent again.
            if case .result = outcome {} else { attemptedWatts = nil }
            return pump(now)
        case .pause:
            if outcome != .result(.success), phase == .paused, let range = powerRange {
                queue = [.setTargetPower(range.minimum)]
            }
            return pump(now)
        case .stop, .reset:
            return pump(now)
        }
    }

    /// Start or resume was answered. A trainer that holds watts without being started answers "not supported" here, so
    /// anything but a missing permission goes on to the target; what it answered stays in the log. Unchecked on real
    /// trainers.
    private mutating func finishStarting(now: Double) -> [Action] {
        if phase == .starting { phase = .holding }
        return pump(now)
    }

    /// Sends the next command when none waits for its answer: what is queued, then a target that is new.
    private mutating func pump(_ now: Double) -> [Action] {
        guard pending == nil else { return [] }
        let command: FTMSCommand
        if !queue.isEmpty {
            command = queue.removeFirst()
        } else if phase == .holding, let targetWatts, targetWatts != attemptedWatts {
            command = .setTargetPower(targetWatts)
        } else {
            return []
        }
        if case .setTargetPower(let watts) = command { attemptedWatts = watts }
        pending = Pending(command: command, sentAt: now)
        let bytes = command.encoded
        record(now, .sent, "\(command)", hex: Self.hex(bytes))
        return [.write(bytes)]
    }

    private mutating func beginRelease(_ reason: EndReason, commands: [FTMSCommand], now: Double) -> [Action] {
        phase = .releasing
        releaseReason = reason
        releaseStartedAt = now
        queue = commands
        return pump(now)
    }

    /// The trainer did not take the hand-back: ending the connection frees it.
    private mutating func letGo(now: Double) -> [Action] {
        finish(releaseReason ?? .stoppedByWearer, now: now)
        handedBack = false
        return [.disconnect]
    }

    @discardableResult
    private mutating func finish(_ reason: EndReason, now: Double) -> [Action] {
        phase = .ready
        ended = reason
        pending = nil; queue = []
        targetWatts = nil; acceptedWatts = nil; attemptedWatts = nil
        pausedAtTrainer = false; failedTargets = 0
        releaseStartedAt = nil; releaseReason = nil
        record(now, .ended, reason.rawValue)
        return []
    }

    // MARK: The record

    /// The record as text, oldest first, for the Test Centre and a report. Holds no name, address or measurement.
    public var logText: String { log.map(\.line).joined(separator: "\n") }

    private mutating func record(_ at: Double, _ kind: LogEntry.Kind, _ what: String, code: Int? = nil,
                                 hex: String? = nil) {
        log.append(LogEntry(at: at, kind: kind, what: what, code: code, hex: hex))
        if log.count > Self.maxLogEntries { log.removeFirst(log.count - Self.maxLogEntries) }
    }

    static func hex(_ bytes: [UInt8]) -> String {
        bytes.prefix(20).map { String(format: "%02x", $0) }.joined(separator: " ")
    }
}
