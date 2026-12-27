import Foundation
import StrandAnalytics
import StrandCore
import WhoopProtocol

// What a training sensor is called, how it is tested and what a smart trainer is doing, in words. Shared with Android
// through the core, so both phones say the same (`sensors.*`, `trainer.*`).
//
// Analysis migration required: no.

/// One sensor as a page shows it: what it is, what it says now and whether that is all it should say.
struct SensorCheck: Codable, Equatable {
    var device: SensorDiagnosis.Device
    var name: String
    var symbol: String
    /// What the last packets said, "214 W · 88 a minute"; nil before the first one that could be read.
    var now: String?
    var verdict: SensorDiagnosis.Verdict
    var result: String
    var detail: String?
    var facts: [SensorFact]
    var problems: [String]
    var guide: [String]
    /// For the shared log: facts and codes in English.
    var report: String

    static func make(_ d: SensorDiagnosis, units: UnitSystem) -> SensorCheck {
        let last = SensorWords.last(d, units: units)
        return SensorCheck(device: d.device, name: SensorWords.name(d.device), symbol: SensorWords.symbol(d.device),
                           now: last.isEmpty ? nil : last.prefix(2).map(\.value).joined(separator: " · "),
                           verdict: d.verdict, result: SensorWords.result(d.verdict), detail: SensorWords.detail(d),
                           facts: last, problems: SensorWords.problems(d), guide: SensorWords.guide(d.device), report: d.report)
    }
}

enum SensorWords {

    static func name(_ d: SensorDiagnosis.Device) -> String {
        switch d {
        case .heartRate: return String(localized: "Heart rate sensor")
        case .powerMeter: return String(localized: "Power meter")
        case .cyclingSensor: return String(localized: "Speed or cadence sensor")
        case .footpod: return String(localized: "Foot pod")
        case .runningPower: return String(localized: "Running power sensor")
        case .trainer: return String(localized: "Smart trainer")
        case .treadmill: return String(localized: "Treadmill")
        case .rower: return String(localized: "Rowing machine")
        }
    }

    static func symbol(_ d: SensorDiagnosis.Device) -> String {
        switch d {
        case .heartRate: return "heart.fill"
        case .powerMeter: return "bolt.fill"
        case .cyclingSensor, .trainer: return "figure.outdoor.cycle"
        case .footpod, .runningPower: return "figure.run"
        case .treadmill: return "figure.walk"
        case .rower: return "figure.rower"
        }
    }

    /// The last value of every field a person can check against the sensor, the important one first.
    static func last(_ d: SensorDiagnosis, units: UnitSystem) -> [SensorFact] {
        var values: [SensorDiagnosis.Field: (value: Double, at: Double)] = [:]
        for c in d.channels.values {
            for (field, r) in c.fields where values[field].map({ $0.at < c.lastAt }) ?? true { values[field] = (r.last, c.lastAt) }
        }
        let order: [SensorDiagnosis.Field] = [.heartRate, .power, .speed, .cadence, .crankRevolutions, .wheelRevolutions, .distance]
        return order.compactMap { field in
            guard let v = values[field]?.value else { return nil }
            switch field {
            case .heartRate: return SensorFact(label: String(localized: "Heart rate"), value: "\(Int(v.rounded())) bpm")
            case .power: return SensorFact(label: String(localized: "Power"), value: "\(Int(v.rounded())) W")
            case .speed:
                return SensorFact(label: String(localized: "Speed"),
                                  value: UnitFormatter.speedFromKilometersPerHour(v * 3.6, system: units) ?? "–")
            case .cadence: return SensorFact(label: String(localized: "Cadence"), value: String(localized: "\(Int(v.rounded())) a minute"))
            case .crankRevolutions: return SensorFact(label: String(localized: "Pedal turns"), value: "\(Int(v))")
            case .wheelRevolutions: return SensorFact(label: String(localized: "Wheel turns"), value: "\(Int(v))")
            case .distance: return SensorFact(label: String(localized: "Distance"), value: UnitFormatter.distanceFromMeters(v, system: units))
            case .strideLength, .energy, .elapsedTime: return nil
            }
        }
    }

    static func result(_ v: SensorDiagnosis.Verdict) -> String {
        switch v {
        case .works: return String(localized: "NOOP reads this sensor")
        case .partly: return String(localized: "NOOP reads only part of it")
        case .notUnderstood: return String(localized: "It sends, but NOOP cannot read it yet")
        case .silent: return String(localized: "Connected, but nothing was sent")
        case .neverConnected: return String(localized: "No connection yet")
        }
    }

    static func detail(_ d: SensorDiagnosis) -> String? {
        switch d.verdict {
        case .works: return String(localized: "Compare the numbers with the display of the sensor or its own app.")
        case .partly:
            let names = d.missing.map(field).joined(separator: ", ")
            return String(localized: "Missing: \(names). Please share the log, so this can be added.")
        case .notUnderstood: return String(localized: "Please share the log, so this can be added.")
        case .silent: return String(localized: "Move the sensor so that it wakes up. Many send only while something turns.")
        case .neverConnected: return String(localized: "Some sensors talk to one app or device at a time. Close other apps that use it.")
        }
    }

    private static func field(_ f: SensorDiagnosis.Field) -> String {
        switch f {
        case .heartRate: return String(localized: "Heart rate")
        case .power: return String(localized: "Power")
        case .cadence: return String(localized: "Cadence")
        case .speed: return String(localized: "Speed")
        case .wheelRevolutions: return String(localized: "Wheel turns")
        case .crankRevolutions: return String(localized: "Pedal turns")
        case .distance, .strideLength: return String(localized: "Distance")
        case .energy, .elapsedTime: return f.rawValue
        }
    }

    /// Only what was observed: at which step, and the number the system gave. The number is not explained, because the
    /// same number means different things on different systems.
    static func problems(_ d: SensorDiagnosis) -> [String] {
        d.problems.suffix(3).map { p in
            let code = "\(p.code)"
            switch p.stage {
            case .scan: return String(localized: "The search did not start (code \(code)).")
            case .connect: return String(localized: "The connection failed (code \(code)).")
            case .discover: return String(localized: "The sensor did not say what it offers (code \(code)).")
            case .subscribe: return String(localized: "The sensor refused to send its values (code \(code)).")
            case .read: return String(localized: "A value could not be read (code \(code)).")
            case .write: return String(localized: "A command was not accepted (code \(code)).")
            case .disconnect: return String(localized: "The connection ended (code \(code)).")
            }
        }
    }

    /// The short test, one step a line.
    static func guide(_ d: SensorDiagnosis.Device) -> [String] {
        let compare = String(localized: "Compare the numbers below with the sensor's own app or display.")
        switch d {
        case .heartRate:
            return [String(localized: "Put the sensor on and wait until it is warm."), compare]
        case .powerMeter:
            return [String(localized: "Turn the pedals a few times so that the power meter wakes up."),
                    String(localized: "Pedal easily for one minute, then harder for half a minute."),
                    String(localized: "Stop pedalling. The power should go to zero."), compare]
        case .cyclingSensor:
            return [String(localized: "Turn the wheel or the pedal by hand so that the sensor wakes up."),
                    String(localized: "Turn evenly for one minute. The count should rise with every turn.")]
        case .footpod, .runningPower:
            return [String(localized: "Fix the sensor to the shoe and walk a few steps so that it wakes up."),
                    String(localized: "Walk for one minute, then run for one minute."), compare]
        case .trainer:
            return [String(localized: "Plug the trainer in and pedal a few turns."),
                    String(localized: "Pedal easily for one minute. Power and speed should follow you."),
                    String(localized: "This test only listens. It never changes the resistance."), compare]
        case .treadmill:
            return [String(localized: "Start the belt at a walking speed."),
                    String(localized: "Change the speed once. The number should follow within a few seconds."), compare]
        case .rower:
            return [String(localized: "Row for one minute at an even pace."), compare]
        }
    }

    // MARK: - The trainer

    static func phase(_ c: FTMSTrainerControl) -> String {
        switch c.phase {
        case .disconnected: return String(localized: "Not connected")
        case .ready: return String(localized: "Ready")
        case .requestingControl, .starting: return String(localized: "Starting…")
        case .holding:
            return c.acceptedWatts.map { String(localized: "Holding \($0) W") } ?? String(localized: "Starting…")
        case .paused: return String(localized: "Paused")
        case .releasing: return String(localized: "Handing the trainer back…")
        }
    }

    static func blocker(_ r: FTMSTrainerControl.StartRefusal) -> String? {
        switch r {
        case .notConnected: return nil
        case .alreadyControlling: return nil
        case .pressNotFresh: return String(localized: "Please press Start again.")
        case .powerNotSupported: return String(localized: "This trainer does not say that it can hold a power. NOOP only reads it.")
        case .powerRangeUnknown: return String(localized: "This trainer does not say which power it can hold, so NOOP does not control it.")
        }
    }

    /// Why the control ended, and whether the trainer confirmed that it is free.
    static func ended(_ c: FTMSTrainerControl) -> String? {
        guard let reason = c.ended, !c.isActive else { return nil }
        let why: String
        switch reason {
        case .stoppedByWearer: why = String(localized: "Stopped.")
        case .connectionLost: why = String(localized: "The connection was lost.")
        case .controlLost: why = String(localized: "The trainer took the control back.")
        case .stoppedAtTrainer: why = String(localized: "Stopped at the trainer.")
        case .safetyKey: why = String(localized: "The safety key stopped the trainer.")
        case .trainerReset: why = String(localized: "The trainer started over.")
        case .controlRefused: why = String(localized: "The trainer did not accept the control. Another app may be using it.")
        case .powerRefused: why = String(localized: "The trainer did not accept the power.")
        case .noAnswer: why = String(localized: "The trainer did not answer.")
        }
        return c.handedBack ? why
            : why + " " + String(localized: "It did not confirm that it is free. If the resistance stays, unplug the trainer for a moment.")
    }

    /// The last answer that was a no, while the control goes on.
    static func refusal(_ c: FTMSTrainerControl) -> String? {
        guard c.isActive, let r = c.lastRefusal, r.result != .success else { return nil }
        switch r.result {
        case .notSupported: return String(localized: "The trainer does not know this command.")
        case .invalidParameter: return String(localized: "The trainer cannot hold this power.")
        case .controlNotPermitted: return String(localized: "The trainer does not let NOOP control it right now.")
        case .failed, .unknown: return String(localized: "The trainer did not carry out the last command.")
        case .success: return nil
        }
    }
}
