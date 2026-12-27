import Foundation
import XCTest
import WhoopProtocol
@testable import StrandCore

/// A WHOOP 4.0 without Bluetooth: it takes the app's command frames and answers, delays, drops or ignores them on a
/// virtual clock, so a strap fault can be written down as a script and replayed by `swift test`.
///
/// Both directions are real frames: what the app writes is checked by `verifyFrame`, what the strap sends is built
/// with `frameFromPayload` and read back by the app's own `parseFrame`. Everything in it is synthetic. To replay a new
/// fault, add the property that describes it here and a script in the tests.
class ScriptedStrap {
    // MARK: The script

    /// A command that arrives while the reply to the one before is still outstanding is lost without a word.
    var losesCommandsWhileBusy = false
    /// Body lengths of SET_CLOCK that move the clock, and those that are only acknowledged.
    var latches: Set<Int> = [8]
    var acknowledgesOnly: Set<Int> = [9]
    /// Body lengths of GET_CLOCK that are answered.
    var answersGet: Set<Int> = [0]
    /// Infinite for a strap that takes commands and answers none.
    var replyDelay = 0.05
    var getDelay: Double?
    /// Whether replies repeat the sequence number of the command; some 4.0 replies carry zeros instead.
    var echoesSequence = true
    /// The link goes down when this command arrives.
    var disconnectsOn: UInt8?
    /// The strap's time minus the real time.
    var clockError: Double

    // MARK: What happened

    private(set) var received: [(command: UInt8, body: [UInt8], at: Double)] = []
    private(set) var lost = 0
    private(set) var connected = true
    private var outbox: [(at: Double, frame: [UInt8])] = []
    private var busyUntil = -Double.infinity

    /// `strapTime` is what the strap's clock shows at `now`; nil for a clock that runs right.
    init(strapTime: Double? = nil, now: Double) { clockError = strapTime.map { $0 - now } ?? 0 }

    func time(_ now: Double) -> Int { Int(now + clockError) }
    /// A strap without a valid time does not write to its memory.
    func storesHistory(at now: Double) -> Bool { time(now) > 1_600_000_000 }
    func count(_ command: UInt8) -> Int { received.filter { $0.command == command }.count }

    var nextFrameAt: Double? { connected ? outbox.map(\.at).min() : nil }

    func takeFrame() -> [UInt8] {
        let next = outbox.indices.min { outbox[$0].at < outbox[$1].at }!
        return outbox.remove(at: next).frame
    }

    /// A command frame from the app.
    func write(_ frame: [UInt8], at now: Double) {
        XCTAssertTrue(verifyFrame(frame, family: .whoop4).ok)
        let sequence = frame[5], command = frame[6], body = Array(frame[7..<(frame.count - 4)])
        guard connected else { return }
        if command == disconnectsOn { connected = false; return }
        if losesCommandsWhileBusy, now < busyUntil { lost += 1; return }
        received.append((command, body, now))
        var answer: [UInt8] = []
        var delay = replyDelay
        switch command {
        case StrapClockExchange.setClock:
            if latches.contains(body.count) {
                let seconds = body[0..<4].enumerated().reduce(0) { $0 + Int($1.element) << (8 * $1.offset) }
                clockError = Double(seconds) - now
            } else if !acknowledgesOnly.contains(body.count) { return }
        case StrapClockExchange.getClock:
            guard answersGet.contains(body.count) else { return }
            delay = getDelay ?? replyDelay
            answer = le32(time(now)) + [0, 0, 0, 0]
        default: break
        }
        busyUntil = now + delay
        guard delay.isFinite else { return }
        let echo: [UInt8] = echoesSequence ? [sequence, 1] : [0, 1]
        outbox.append((now + delay, frameFromPayload(echo + answer, type: 36, seq: 0, cmd: command)))
    }

    /// The strap reports something by itself, dated with its own clock or with `dated`.
    func reportEvent(at now: Double, dated: Int? = nil) {
        outbox.append((now, frameFromPayload([0] + le32(dated ?? time(now)) + [0, 0, 0, 0], type: 48, seq: 0, cmd: 33)))
    }

    private func le32(_ value: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }
}

/// The app's half of the replay: what `BLEManager` and `WhoopBleClient` do around the exchange, on virtual time.
final class ScriptedLink {
    let strap: ScriptedStrap
    private(set) var exchange: StrapClockExchange
    private(set) var now: Double
    private(set) var log: [String] = []
    private(set) var endings = 0
    private(set) var correlations: [StrapClockExchange.Correlation] = []
    private var sequence: UInt8 = 0
    private var numbers: [UInt8: Int] = [:]

    init(_ strap: ScriptedStrap, now: Double, last: StrapClockVerdict = .unchecked) {
        self.strap = strap
        self.now = now
        exchange = StrapClockExchange(last: last)
    }

    /// Hello, name and version, as the handshake sends them first.
    static let leadIn: [UInt8] = [35, 76, 7]

    func begin(leadIn: [UInt8] = ScriptedLink.leadIn) { apply(exchange.begin(leadIn: leadIn, now: now)) }

    /// Runs until nothing is awaited any more or the link is down. Fails the test instead of looping for ever.
    func run() {
        for _ in 0..<200 {
            let due = [strap.nextFrameAt, strap.connected ? exchange.wakeAt : nil].compactMap { $0 }.min()
            guard let due else { return }
            now = max(now, due)
            if let frameAt = strap.nextFrameAt, frameAt <= now { receive(strap.takeFrame()) } else { apply(exchange.tick(now: now)) }
        }
        XCTFail("the exchange does not end")
    }

    func offloadDue() -> StrapClockExchange.OffloadGate { exchange.offloadDue() }
    func wait(_ seconds: Double) { now += seconds }
    func newestRecord(_ time: Int) { apply(exchange.newestRecord(time, now: now)) }

    /// A free command, as the burst of the old handshake or the offload sends it.
    func send(_ command: UInt8, _ body: [UInt8] = [0], number: Int? = nil) {
        sequence &+= 1
        if let number { numbers[sequence] = number }
        strap.write(frameFromPayload(body, type: 35, seq: sequence, cmd: command), at: now)
    }

    private func receive(_ frame: [UInt8]) {
        let parsed = parseFrame(frame, family: .whoop4)
        XCTAssertTrue(parsed.ok)
        if parsed.typeName == "EVENT", let time = parsed.parsed["event_timestamp"]?.intValue {
            apply(exchange.liveTime(time, now: now))
        } else if parsed.typeName == "COMMAND_RESPONSE" {
            let echoed = parsed.parsed["resp_seq"]?.intValue.flatMap { numbers[UInt8($0)] }
            apply(exchange.reply(command: frame[6], number: echoed, clock: parsed.parsed["clock"]?.intValue, now: now))
        }
    }

    private func apply(_ output: StrapClockExchange.Output) {
        log += output.log
        if output.ended { endings += 1 }
        if let correlation = output.correlation { correlations.append(correlation) }
        // The state crosses the bridge as JSON on Android after every step.
        let data = try! JSONEncoder().encode(exchange)
        exchange = try! JSONDecoder().decode(StrapClockExchange.self, from: data)
        for write in output.writes { send(write.command, write.payload, number: write.number) }
    }
}
