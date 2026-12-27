import Foundation

/// Sets a WHOOP 4.0's clock on connect and finds out whether it took, one command at a time.
///
/// The app used to send the whole connect handshake in one burst: hello, name, version, two SET_CLOCK forms, two
/// GET_CLOCK forms and the data range. A strap that had lost its time could drop the clock commands in it, stayed at
/// 1971 and stored nothing, while live heart rate worked (DX23876/noop#165, ryanbr/noop#2869). Here each command waits
/// for the strap's reply or for a short timeout before the next goes out, and the offload waits until the exchange is
/// over.
///
/// A pure state machine: the caller passes the time in, writes what `Output` lists and reports what comes back. The
/// iPhone and the Mac drive it from `BLEManager`, Android through `strap.clock` (`CoreStrap`), which is why it is
/// `Codable`. It knows no command the handshake did not send before.
///
/// Which payload form a firmware takes is not settled. Reports so far: 41.17.x ignores the 8-byte SET_CLOCK and
/// latches the 9-byte one, newer firmware the reverse while still acknowledging the 9-byte form; GET_CLOCK is
/// answered with an empty payload on newer firmware and with `[0]` on 41.17.x. So both forms are always tried and only
/// a time read afterwards counts. The waits are estimates from those logs, not measured limits.
///
/// The design follows ryanbr/noop#2976 by @xdozh: the pacing, the read-back after the set and the offload that
/// waits for both.
public struct StrapClockExchange: Codable, Equatable, Sendable {
    // MARK: Limits

    /// The wait for a reply to a hello, name or version request. They are read-only, so a missing reply costs nothing.
    static let leadInWait: Double = 0.5
    static let setWait: Double = 1.0
    static let getWait: Double = 1.5
    /// Further from the phone's time than this, the clock is set again.
    static let retryOver = 5
    /// Up to here the clock is good enough to store and date history; beyond, it is wrong.
    static let wrongOver = 120
    /// A time the strap reports by itself can be an older event delivered late, so only a gross error counts.
    static let liveWrongOver = 86_400
    /// How long after the last set a reported time can still be from before it.
    static let liveSettle: Double = 3
    /// The newest stored entry is this recent: the strap is storing, with the right time.
    static let recordFresh = 900
    /// Exchanges per link: the one on connect and three before later offloads, as many as GET_CLOCK was retried before.
    static let maxExchanges = 4
    /// The pause between the end of an exchange and the offload, as the handshake always left.
    public static let offloadDelay: Double = 1.5

    static let setClock: UInt8 = 10
    static let getClock: UInt8 = 11

    // MARK: What the caller gets

    public struct Write: Codable, Equatable, Sendable {
        /// Counts up over the link. The caller maps the sequence number it sent under to this one, so a reply can be
        /// told from a late reply to an earlier write.
        public let number: Int
        public let command: UInt8
        public let payload: [UInt8]
        /// Write with response.
        public let confirmed: Bool
    }

    /// The strap's time and the phone's at one moment.
    public struct Correlation: Codable, Equatable, Sendable {
        public let device: Int
        public let wall: Int
    }

    public struct Output: Codable, Equatable, Sendable {
        public var writes: [Write] = []
        public var log: [String] = []
        /// The exchange ended with this step: held commands may go out and a waiting offload may start.
        public var ended = false
        /// A correlation to decode with from now on; nil when the last one still holds.
        public var correlation: Correlation?

        public init() {}
    }

    public enum OffloadGate: String, Codable, Sendable {
        case go
        /// An exchange is running: start when it has ended.
        case wait
        /// The clock is not known to be right: run another exchange first.
        case checkFirst
    }

    // MARK: State

    enum Form: String, Codable, Sendable { case leadIn, setShort, setLong, getFlagged, getEmpty }
    struct Step: Codable, Equatable, Sendable {
        let command: UInt8
        let form: Form
        var isSet: Bool { command == StrapClockExchange.setClock }
        var isGet: Bool { command == StrapClockExchange.getClock }
    }
    struct Pending: Codable, Equatable, Sendable {
        let step: Step
        let number: Int
        let deadline: Double
    }

    public private(set) var verdict: StrapClockVerdict
    var queue: [Step] = []
    var pending: Pending?
    var exchanges = 0
    var writesSent = 0
    var goodThisLink = false
    /// An exchange has ended and no offload has started since.
    var justChecked = false
    /// A fresh wrong reading in this exchange already led to the round that sets and reads one form at a time.
    var triedSingly = false
    /// A fresh reading arrived in this exchange.
    var wasRead = false
    /// The strap gave a time on this link, right or wrong.
    var learned = false
    /// Which GET_CLOCK form each write number carried, and the form the strap answered.
    var sentGets: [Int: Form] = [:]
    var answeredGet: Form?
    var lastSetNumber = 0
    var lastSetAt: Double?
    var correlation: Correlation?

    /// One value per link. `last` is the verdict kept from an earlier link: it stands until this one learns more.
    public init(last: StrapClockVerdict = .unchecked) { verdict = last }

    public var isBusy: Bool { pending != nil || !queue.isEmpty }
    /// When `tick` is due; nil while nothing is awaited.
    public var wakeAt: Double? { pending?.deadline }

    /// Asked when an offload is due. An exchange that just ended lets one offload through whatever it found, so a
    /// strap that never tells its time waits for one exchange and not for two.
    public mutating func offloadDue() -> OffloadGate {
        if isBusy { return .wait }
        if goodThisLink || exchanges >= Self.maxExchanges { return .go }
        guard justChecked else { return .checkFirst }
        justChecked = false
        return .go
    }

    // MARK: Events

    /// Starts an exchange. `leadIn` are the read-only handshake commands that go first on connect. Does nothing while
    /// one is running or once the link's exchanges are used up.
    public mutating func begin(leadIn: [UInt8] = [], now: Double) -> Output {
        var out = Output()
        guard !isBusy, exchanges < Self.maxExchanges else { return out }
        exchanges += 1
        triedSingly = false
        wasRead = false
        queue = leadIn.map { Step(command: $0, form: .leadIn) }
            + [Self.step(.setShort), Self.step(.setLong), Self.step(.getFlagged), Self.step(.getEmpty)]
        advance(now, &out)
        return out
    }

    /// The awaited reply is overdue. A deadline far ahead means the phone's own time was set back: due as well.
    public mutating func tick(now: Double) -> Output {
        var out = Output()
        guard let waiting = pending, now >= waiting.deadline || waiting.deadline - now > 60 else { return out }
        if waiting.step.form != .leadIn { out.log.append("Clock: no reply to \(Self.name(waiting.step)) in time") }
        pending = nil
        advance(now, &out)
        return out
    }

    /// The strap answered `command`. `number` is the write it belongs to when the reply's sequence number names one
    /// (some 4.0 replies carry none), `clock` the time in a GET_CLOCK reply.
    public mutating func reply(command: UInt8, number: Int? = nil, clock: Int? = nil, now: Double) -> Output {
        var out = Output()
        let answersPending = pending.map { $0.step.command == command && (number == nil || number == $0.number) } ?? false
        let form = pending?.step.form
        if command == Self.getClock, let clock {
            // Sent after the last set, as far as the reply can be told apart.
            let fresh = number.map { $0 > lastSetNumber } ?? (pending?.step.isGet ?? true)
            if let answered = number.flatMap({ sentGets[$0] }) ?? (answersPending ? form : nil) { answeredGet = answered }
            if fresh || Self.offset(clock, now) <= Self.retryOver {
                read(clock, now, answersPending, &out)
                return out
            }
            out.log.append("Clock: a late reply from before the last set reads \(clock); ignored")
            return out
        }
        guard answersPending else { return out }
        if command == Self.getClock { out.log.append("Clock: the reply to \(Self.name(Self.step(form ?? .getEmpty))) carried no time") }
        pending = nil
        advance(now, &out)
        return out
    }

    /// The strap dated an event it sent by itself, outside an offload.
    public mutating func liveTime(_ time: Int, now: Double) -> Output {
        var out = Output()
        let offset = Self.offset(time, now)
        if offset <= Self.wrongOver {
            guard !goodThisLink else {
                // Known already; only the time of the observation moves on, without a line for it.
                if Int(now) - verdict.observedAt >= Self.recordFresh {
                    verdict = StrapClockVerdict(standing: .good, evidence: .liveTime, observedAt: Int(now), strapTime: time)
                }
                return out
            }
            conclude(.good, .liveTime, time, now, &out)
            // Every set of this exchange is out and the clock runs right: nothing is left to ask.
            if isBusy, lastSetNumber > 0, pending?.step.isGet == true { finish(&out) }
        } else if offset > Self.liveWrongOver, !goodThisLink, !isBusy, now - (lastSetAt ?? 0) >= Self.liveSettle {
            conclude(.wrong, .liveTime, time, now, &out)
        }
        return out
    }

    /// The newest entry in the strap's memory. A recent one proves the clock; an old one proves nothing, because a
    /// strap that was in a drawer has one too.
    public mutating func newestRecord(_ time: Int, now: Double) -> Output {
        var out = Output()
        guard !goodThisLink, !isBusy, !(learned && verdict.standing == .wrong),
              Self.offset(time, now) <= Self.recordFresh else { return out }
        goodThisLink = true
        setVerdict(.good, .newestRecord, time, now, &out)
        return out
    }

    // MARK: Steps

    private mutating func read(_ clock: Int, _ now: Double, _ answersPending: Bool, _ out: inout Output) {
        let offset = Self.offset(clock, now)
        wasRead = true
        conclude(offset <= Self.wrongOver ? .good : .wrong, .readBack, clock, now, &out)
        guard isBusy else { return }
        guard ClockPolicy.shouldSetClock(deviceClock: clock, wallNow: Int(now), driftThreshold: Self.retryOver + 1) else {
            finish(&out)
            return
        }
        if !triedSingly {
            // Both sets went out and the time is still off. One form after the other, each read back, so that a form
            // that undoes the other cannot hide.
            triedSingly = true
            let gets = (answeredGet.map { [$0] } ?? [.getFlagged, .getEmpty]).map(Self.step)
            pending = nil
            queue = [Self.step(.setShort)] + gets + [Self.step(.setLong)] + gets
            advance(now, &out)
        } else if answersPending {
            pending = nil
            advance(now, &out)
        }
    }

    private mutating func advance(_ now: Double, _ out: inout Output) {
        guard !queue.isEmpty else {
            if !wasRead, !goodThisLink {
                learned = false
                setVerdict(.unknown, .noAnswer, nil, now, &out)
            } else if verdict.standing == .wrong {
                out.log.append("Clock: still wrong after setting it in both forms")
            }
            finish(&out)
            return
        }
        let step = queue.removeFirst()
        writesSent += 1
        let wait = step.isSet ? Self.setWait : step.isGet ? Self.getWait : Self.leadInWait
        pending = Pending(step: step, number: writesSent, deadline: now + wait)
        if step.isSet { lastSetNumber = writesSent; lastSetAt = now }
        if step.isGet { sentGets[writesSent] = step.form }
        out.writes.append(Write(number: writesSent, command: step.command, payload: Self.payload(step, now),
                                confirmed: step.isSet))
    }

    private mutating func finish(_ out: inout Output) {
        pending = nil
        queue = []
        justChecked = true
        out.ended = true
    }

    private mutating func conclude(_ standing: StrapClockVerdict.Standing, _ evidence: StrapClockVerdict.Evidence,
                                   _ time: Int, _ now: Double, _ out: inout Output) {
        goodThisLink = standing == .good
        learned = true
        setVerdict(standing, evidence, time, now, &out)
        // An event dated far off may only have been delivered late, so it never becomes the time to decode with.
        guard evidence == .readBack || standing == .good else { return }
        let next = Correlation(device: time, wall: Int(now))
        let moved = correlation.map { abs(($0.wall - $0.device) - (next.wall - next.device)) > Self.retryOver } ?? true
        if moved { correlation = next; out.correlation = next }
    }

    private mutating func setVerdict(_ standing: StrapClockVerdict.Standing, _ evidence: StrapClockVerdict.Evidence,
                                     _ time: Int?, _ now: Double, _ out: inout Output) {
        verdict = StrapClockVerdict(standing: standing, evidence: evidence, observedAt: Int(now), strapTime: time)
        switch evidence {
        case .noAnswer: out.log.append("Clock: the strap gave no time in this exchange; its clock is unknown")
        case .newestRecord: out.log.append("Clock: the strap's newest entry is \(Int(now) - (time ?? 0))s old")
        default:
            let source = evidence == .readBack ? "reads" : "dated an event"
            out.log.append("Clock: the strap \(source) \(time ?? 0), \((time ?? 0) - Int(now))s from this phone")
        }
    }

    // MARK: Bytes

    private static func offset(_ time: Int, _ now: Double) -> Int { abs(Int(now) - time) }

    private static func step(_ form: Form) -> Step {
        Step(command: form == .setShort || form == .setLong ? setClock : getClock, form: form)
    }

    /// The bodies the handshake always sent (#120): `[seconds u32 LE]` and four or five zeros to set, `[0]` or nothing
    /// to read.
    private static func payload(_ step: Step, _ now: Double) -> [UInt8] {
        let seconds = UInt32(clamping: Int(now))
        let time = (0..<4).map { UInt8(truncatingIfNeeded: seconds >> (8 * $0)) }
        switch step.form {
        case .setShort: return time + [0, 0, 0, 0]
        case .setLong: return time + [0, 0, 0, 0, 0]
        case .getEmpty: return []
        case .getFlagged, .leadIn: return [0]
        }
    }

    private static func name(_ step: Step) -> String {
        switch step.form {
        case .leadIn: return "command \(step.command)"
        case .setShort: return "SET_CLOCK (8 bytes)"
        case .setLong: return "SET_CLOCK (9 bytes)"
        case .getFlagged: return "GET_CLOCK [00]"
        case .getEmpty: return "GET_CLOCK (empty)"
        }
    }
}
