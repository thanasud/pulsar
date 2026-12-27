import Foundation

// MARK: - ZWO and ERG/MRC (training overhaul S5.3)
//
// Two text formats without a published standard. ZWO is written the way the files Zwift itself saves look: every power
// is a fraction of the threshold, a warm-up runs from its lower to its upper value, a cool-down from the upper to the
// lower, and two steps in a repeated group become one `IntervalsT`. ERG and MRC are a list of minute marks with a value
// at each, two marks per step. Not checked: opening the files in Zwift or trainer software.
//
// Analysis migration required: no.

extension SessionFile {

    // MARK: ZWO

    static func zwo(_ items: [Item], name: String, about: String, family: PlannedDay.Family,
                    notes: inout Set<Note>) throws -> String {
        var body: [String] = []
        for item in items { try block(item, into: &body, notes: &notes) }
        return """
            <?xml version="1.0" encoding="UTF-8"?>
            <workout_file>
                <author>NOOP Forge</author>
                <name>\(xml(name))</name>
                <description>\(xml(plain(about, limit: 500, fallback: "")))</description>
                <sportType>\(family == .running ? "run" : "bike")</sportType>
                <tags/>
                <workout>
            \(body.map { "        " + $0 }.joined(separator: "\n"))
                </workout>
            </workout_file>

            """
    }

    private static func block(_ item: Item, into out: inout [String], notes: inout Set<Note>) throws {
        switch item {
        case .step(let s):
            out.append(try element(s, notes: &notes))
        case .group(let repeats, let inner):
            if inner.count == 2, case .step(let on) = inner[0], case .step(let off) = inner[1],
               on.role != .warmup, off.role != .cooldown, let a = on.share, let b = off.share {
                noteShare(on, &notes); noteShare(off, &notes)
                let onS = try seconds(on, notes: &notes), offS = try seconds(off, notes: &notes)
                out.append(tag("IntervalsT", [("Repeat", "\(repeats)"), ("OnDuration", "\(onS)"),
                                              ("OffDuration", "\(offS)"), ("OnPower", power(middle(a))),
                                              ("OffPower", power(middle(b)))], text: on.text))
                return
            }
            for _ in 0..<repeats { for step in inner { try block(step, into: &out, notes: &notes) } }
        }
    }

    private static func element(_ s: Step, notes: inout Set<Note>) throws -> String {
        let duration = ("Duration", "\(try seconds(s, notes: &notes))")
        guard let share = s.share else {
            if s.needsThreshold { throw Refusal.thresholdMissing }
            notes.insert(.targetLeftOut)
            return tag("FreeRide", [duration, ("FlatRoad", "1")], text: s.text)
        }
        noteShare(s, &notes)
        switch s.role {
        case .warmup:
            return tag("Warmup", [duration, ("PowerLow", power(share.lowerBound)), ("PowerHigh", power(share.upperBound))],
                       text: s.text)
        case .cooldown:
            return tag("Cooldown", [duration, ("PowerLow", power(share.upperBound)),
                                    ("PowerHigh", power(share.lowerBound))], text: s.text)
        case .work, .recover, .steady, .strides, .drill:
            return tag("SteadyState", [duration, ("Power", power(middle(share)))], text: s.text)
        }
    }

    private static func tag(_ name: String, _ attributes: [(String, String)], text: String?) -> String {
        let head = "<\(name) " + attributes.map { "\($0.0)=\"\($0.1)\"" }.joined(separator: " ")
        guard let text else { return head + "/>" }
        return head + "><textevent timeoffset=\"0\" message=\"\(xml(text))\"/></\(name)>"
    }

    private static func power(_ share: Double) -> String { number(share, digits: 3) }
    static func middle(_ band: ClosedRange<Double>) -> Double { (band.lowerBound + band.upperBound) / 2 }

    static func xml(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: ERG and MRC

    static func course(_ items: [Item], name: String, about: String, percent: Bool, threshold: Double?,
                       notes: inout Set<Note>) throws -> String {
        var rows: [String] = []
        var elapsed = 0
        for s in items.flatMap(\.flattened) {
            // Neither format has a free step, so a step no value can be read for stops the file.
            let band: ClosedRange<Double>
            if percent {
                guard let share = s.share else {
                    throw s.needsThreshold ? Refusal.thresholdMissing : Refusal.targetUnreadable
                }
                band = share.lowerBound * 100...share.upperBound * 100
            } else {
                guard let watts = s.watts else {
                    throw s.share != nil ? Refusal.thresholdMissing : Refusal.targetUnreadable
                }
                band = Double(watts.lowerBound)...Double(watts.upperBound)
            }
            noteShare(s, &notes)
            let ends: (from: Double, to: Double)
            switch s.role {
            case .warmup: ends = (band.lowerBound, band.upperBound)
            case .cooldown: ends = (band.upperBound, band.lowerBound)
            case .work, .recover, .steady, .strides, .drill: ends = (middle(band), middle(band))
            }
            rows.append(row(elapsed, ends.from))
            elapsed += try seconds(s, notes: &notes)
            rows.append(row(elapsed, ends.to))
            guard elapsed <= 86_400 else { throw Refusal.tooLong }
        }
        var lines = ["[COURSE HEADER]", "VERSION = 2", "UNITS = ENGLISH",
                     "DESCRIPTION = \(plain(about, limit: 200, fallback: name))",
                     "FILE NAME = \(filename(name, percent ? .mrc : .erg))"]
        if !percent, let threshold { lines.append("FTP = \(Int(threshold.rounded()))") }
        lines += ["MINUTES \(percent ? "PERCENT" : "WATTS")", "[END COURSE HEADER]", "[COURSE DATA]"]
        return (lines + rows + ["[END COURSE DATA]"]).joined(separator: "\r\n") + "\r\n"
    }

    private static func row(_ seconds: Int, _ value: Double) -> String {
        "\(number(Double(seconds) / 60, digits: 4))\t\(number(value, digits: 1))"
    }
}
