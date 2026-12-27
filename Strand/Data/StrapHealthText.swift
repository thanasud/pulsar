import Foundation
import StrandAnalytics
import StrandCore

/// The Strap Health page as every device shows it: a verdict, one next step, last night as a strip and a line for each
/// thing the strap itself reports. iPhone and Mac read it here, Android through the core op `strap.health`. The
/// judgement is `StrapHealth`'s; this only words it, and it words nothing the strap or the store did not say.
///
/// Analysis migration required: no. Presentation only.
struct StrapHealthPage: Codable, Equatable {
    enum Tone: String, Codable { case good, attention, problem, neutral }

    /// What the page's button does. The words of a Bluetooth step are the button's own (`StrapRadioText`).
    enum Action: String, Codable { case connect, devices, bluetooth, firmwareHelp }

    struct Step: Codable, Equatable {
        let label: String
        let action: Action
    }

    struct Row: Codable, Equatable, Identifiable {
        /// "contact", "clock", "battery" or "connection": also the key of the row's symbol.
        let id: String
        let title: String
        let value: String
        let detail: String?
        let tone: Tone
    }

    struct Night: Codable, Equatable {
        struct Part: Codable, Equatable {
            let state: StrapNight.State
            /// Its share of the night, 0 to 1.
            let share: Double
        }
        struct Key: Codable, Equatable, Identifiable {
            let state: StrapNight.State
            let label: String
            var id: String { state.rawValue }
        }
        let title: String
        let from: String
        let to: String
        let parts: [Part]
        /// Only the states that occur, in a fixed order, each with how long it lasted.
        let keys: [Key]
        /// The strip in words for a screen reader.
        let spoken: String
    }

    let tone: Tone
    let headline: String
    let detail: String
    let step: Step?
    /// The Bluetooth state the step fixes, for `Action.bluetooth`.
    let radio: String?
    let night: Night?
    let rows: [Row]
}

enum StrapHealthText {
    static func page(_ reading: StrapHealth.Reading, now: Date, host: StrapRadioText.Host = .current,
                     calendar: Calendar = .current) -> StrapHealthPage {
        func when(_ ts: Int) -> String { moment(ts, now: now, calendar: calendar) }
        let lead = lead(reading, host: host, when: when)
        let rows = reading.finding == .noStrap ? [] : [contact(reading), clock(reading, when), battery(reading, when),
                                                       connection(reading, lead.tone, when)].compactMap { $0 }
        var radio: String?
        if case .sync(let warning) = reading.finding { radio = warning.radio?.rawValue }
        if reading.finding == .apart, reading.facts.radio == .off { radio = StrapRadioState.off.rawValue }
        return StrapHealthPage(tone: lead.tone, headline: lead.headline, detail: lead.detail, step: lead.step, radio: radio,
                               night: reading.night.map(night), rows: rows)
    }

    // MARK: - The verdict

    private static func lead(_ reading: StrapHealth.Reading, host: StrapRadioText.Host, when: (Int) -> String)
        -> (tone: StrapHealthPage.Tone, headline: String, detail: String, step: StrapHealthPage.Step?) {
        let devices = StrapHealthPage.Step(label: String(localized: "Open Devices"), action: .devices)
        let connect = StrapHealthPage.Step(label: String(localized: "Reconnect strap"), action: .connect)
        // The same advice as the message about the missing night, whose title says what happened.
        func missing(_ reason: MissingNightRule.Reason) -> String { AppMessageText.nightMissing(reason: reason).body }
        switch reading.finding {
        case .noStrap:
            return (.neutral, String(localized: "No strap in use"),
                    String(localized: "Connect a strap, or make it the active device again. Then this page shows how it is doing."), devices)
        case .sync(let warning):
            let step: StrapHealthPage.Step?
            if let radio = warning.radio {
                step = StrapRadioText.words(radio, host: host)?.button.map { StrapHealthPage.Step(label: $0, action: .bluetooth) }
            } else if warning.cause == .locked {
                step = StrapHealthPage.Step(label: String(localized: "What you can do"), action: .firmwareHelp)
            } else if warning.cause == .pairingRefused {
                step = devices
            } else {
                step = connect
            }
            return ((warning.kind == .outOfRange || warning.cause == .bluetoothOff) && !warning.urgent ? .attention : .problem,
                    StrapSyncWarningText.title(warning, host: host), StrapSyncWarningText.detail(warning, host: host), step)
        case .flat(let percent):
            return (.problem, String(localized: "Your strap may be empty"),
                    String(localized: "It had \(percent)% left when it was last connected and has been out of reach since. Charge it, then bring your phone close."),
                    connect)
        case .batteryLow(let percent):
            return (.attention, String(localized: "Charge your strap before tonight"),
                    String(localized: "\(percent)% may not last through the night. An empty strap records nothing."), nil)
        case .offWrist:
            // Taken off on purpose or not, the strap itself is fine.
            return (.neutral, String(localized: "Your strap was off your wrist last night"), missing(.offWrist), nil)
        case .noPulse:
            return (.attention, String(localized: "Your strap hardly found your pulse last night"),
                    String(localized: "It was recording, but the sensor saw almost no pulse. Clean the sensor and your skin, then wear it a little tighter above the wrist bone."), nil)
        case .hardlyRecorded:
            return (.attention, String(localized: "Your strap hardly records"), missing(.hardlyRecorded), nil)
        case .nightPending:
            return (.neutral, String(localized: "Last night has not arrived yet"),
                    String(localized: "Keep the strap near your phone and open NOOP for a few minutes. The strap hands over its oldest data first."),
                    reading.facts.connected ? nil : connect)
        case .waiting:
            return (.neutral, String(localized: "Waiting for the first data"),
                    String(localized: "Your strap has not handed over any stored data yet. The first time can take a while, so keep it near your phone."),
                    reading.facts.connected ? nil : connect)
        case .catchingUp:
            let detail = reading.strap.lastHistoryTs.map(when).map {
                String(localized: "It is handing over what it stored while it was not connected, oldest data first. The newest data here: \($0). Keep it near your phone.")
            } ?? String(localized: "Keep the strap near your phone and open NOOP for a few minutes. The strap hands over its oldest data first.")
            return (.neutral, String(localized: "Your strap is catching up"), detail, nil)
        case .justBack:
            let detail = reading.strap.lastHistoryTs.map(when).map {
                String(localized: "What it stored in the meantime comes over in the next minutes. The newest data here: \($0). Keep it near your phone.")
            } ?? String(localized: "Keep the strap near your phone and open NOOP for a few minutes. The strap hands over its oldest data first.")
            return (.neutral, String(localized: "Your strap is connected"), detail, nil)
        case .apart:
            let title = String(localized: "Your strap is not connected right now")
            guard reading.facts.radio == .off else {
                return (.neutral, title, String(localized: "That is no problem. It stores its data and hands it over once it is near your phone again."), nil)
            }
            return (.neutral, title, String(localized: "Bluetooth is off. Your strap stores its data and hands it over once Bluetooth is on again."),
                    StrapRadioText.words(.off, host: host)?.button.map { StrapHealthPage.Step(label: $0, action: .bluetooth) })
        case .good:
            return (.good, String(localized: "Your strap is doing well"),
                    String(localized: "Its data arrives and there is nothing for you to do."), nil)
        }
    }

    // MARK: - Last night

    private static func night(_ night: StrapNight) -> StrapHealthPage.Night {
        let total = Double(night.end - night.start)
        let keys = StrapNight.State.allCases.compactMap { state -> StrapHealthPage.Night.Key? in
            let seconds = night.seconds(state)
            guard seconds > 0 else { return nil }
            return StrapHealthPage.Night.Key(state: state, label: "\(name(state)) · \(ReportSummaryText.duration(minutes: seconds / 60))")
        }
        let from = AppClock.hourMinute(unix: night.start), to = AppClock.hourMinute(unix: night.end)
        let title = String(localized: "Last night")
        return StrapHealthPage.Night(title: title, from: from, to: to,
                                     parts: night.segments.map { .init(state: $0.state, share: Double($0.end - $0.start) / total) },
                                     keys: keys, spoken: ([title, String(localized: "\(from) to \(to)")] + keys.map(\.label)).joined(separator: ", "))
    }

    private static func name(_ state: StrapNight.State) -> String {
        switch state {
        case .pulse: return String(localized: "Pulse found")
        case .noPulse: return String(localized: "Recorded without a pulse")
        case .offWrist: return String(localized: "Off wrist")
        case .empty: return String(localized: "Nothing recorded")
        case .pending: return String(localized: "Not arrived yet")
        }
    }

    // MARK: - The lines

    private static func contact(_ reading: StrapHealth.Reading) -> StrapHealthPage.Row? {
        let title = String(localized: "Skin contact")
        let share = reading.night?.pulseShare
        let detail = share.map { String(localized: "It found your pulse in \(Int(($0 * 100).rounded()))% of the time it recorded last night.") }
        let tone = share.map { $0 >= 0.8 ? StrapHealthPage.Tone.good : $0 >= MissingNightRule.recordedShare ? .attention : .problem } ?? .neutral
        if let worn = reading.battery.onWrist {
            // Taking it off is no fault, so the colour stays with the night.
            return .init(id: "contact", title: title, value: worn ? String(localized: "On wrist") : String(localized: "Off wrist"),
                         detail: detail, tone: tone)
        }
        guard share != nil else { return nil }
        let value: String
        switch tone {
        case .good: value = String(localized: "Good")
        case .attention: value = String(localized: "Patchy")
        case .problem, .neutral: value = String(localized: "Poor")
        }
        return .init(id: "contact", title: title, value: value, detail: detail, tone: tone)
    }

    private static func clock(_ reading: StrapHealth.Reading, _ when: (Int) -> String) -> StrapHealthPage.Row? {
        let title = String(localized: "Strap clock")
        switch reading.clock {
        case .notChecked: return nil
        case .right(let at):
            return .init(id: "clock", title: title, value: String(localized: "On time"),
                         detail: String(localized: "Checked: \(when(at)). It needs the right time to store your data."), tone: .good)
        case .wrong(let at):
            return .init(id: "clock", title: title, value: String(localized: "Wrong time"),
                         detail: String(localized: "Checked: \(when(at)). With the wrong time the strap stores nothing."), tone: .problem)
        case .wrongBefore(let at):
            return .init(id: "clock", title: title, value: String(localized: "Working again"),
                         detail: String(localized: "It was wrong when checked (\(when(at))). New data has arrived since."), tone: .good)
        case .silent(let at):
            return .init(id: "clock", title: title, value: String(localized: "No answer"),
                         detail: String(localized: "The strap did not say its time when asked (\(when(at))). That alone is no fault."), tone: .neutral)
        }
    }

    private static func battery(_ reading: StrapHealth.Reading, _ when: (Int) -> String) -> StrapHealthPage.Row {
        let title = String(localized: "Battery")
        let status = reading.battery
        guard let percent = status.percent else {
            return .init(id: "battery", title: title, value: "—", detail: String(localized: "No battery reading yet"), tone: .neutral)
        }
        let detail: String?
        switch status.age {
        case _ where status.charging: detail = String(localized: "Charging")
        case .justNow: detail = String(localized: "Read just now")
        case nil: detail = nil
        default: detail = status.readAt.map { String(localized: "Last read: \(when($0))") }
        }
        return .init(id: "battery", title: title, value: "\(Int(percent.rounded()))%", detail: detail,
                     tone: status.charging ? .good : percent < StrapHealth.lowPercent ? .problem : percent < 35 ? .attention : .good)
    }

    private static func connection(_ reading: StrapHealth.Reading, _ lead: StrapHealthPage.Tone, _ when: (Int) -> String) -> StrapHealthPage.Row {
        let detail = reading.strap.lastHistoryTs.map { String(localized: "Newest stored data: \(when($0))") }
            ?? reading.strap.lastContactTs.map { String(localized: "Last contact: \(when($0))") }
        let tone: StrapHealthPage.Tone
        if case .sync = reading.finding { tone = lead } else { tone = reading.facts.connected ? .good : .neutral }
        return .init(id: "connection", title: String(localized: "Connection"),
                     value: reading.facts.connected ? String(localized: "Connected") : String(localized: "Not connected"),
                     detail: detail, tone: tone)
    }

    /// "14:02" today, "Yesterday, 22:10" or "3 Dec, 22:10" before.
    private static func moment(_ ts: Int, now: Date, calendar: Calendar) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(ts))
        if calendar.isDate(date, inSameDayAs: now) { return AppClock.hourMinute(date) }
        let day = DateFormatter()
        day.locale = AppClock.formattingLocale
        day.calendar = calendar
        day.timeZone = calendar.timeZone
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return String(localized: "Yesterday, \(AppClock.hourMinute(date))")
        }
        day.setLocalizedDateFormatFromTemplate("dMMM")
        return "\(day.string(from: date)), \(AppClock.hourMinute(date))"
    }
}

/// A strap for the demo data, which has a history but no strap: only then does the page have something to show. `kind`
/// picks the state a screenshot needs (`--demo-strap noPulse`, `outOfRange`, `apart`, `bluetoothOff`, `catchingUp`, `justBack`); the demo itself shows a strap that is fine.
enum StrapHealthDemo {
    static func facts(_ now: Date, away: Bool = false, radio: StrapRadioState = .ready) -> StrapLinkFacts {
        StrapLinkFacts(hasStrap: true, connected: !away, connectedSince: away ? nil : now, handshakeOff: false, pairingRefused: false,
                       radio: radio, clock: StrapClockVerdict(standing: .good, evidence: .readBack, observedAt: Int(now.timeIntervalSince1970) - 1_260))
    }

    static func battery(_ now: Date, away: Bool = false) -> StrapBatteryStatus {
        let nowTs = Int(now.timeIntervalSince1970)
        return .resolve(strapIsActive: true, link: away ? .notConnected : .connected, livePercent: nil, liveReadAt: nil, liveCharging: false,
                        stored: .init(percent: 64, readAt: nowTs - (away ? 30_000 : 240)), wristThisLink: away ? nil : true,
                        now: nowTs, calendar: .current)
    }

    static func reading(kind: String?, now: Date) -> StrapHealth.Reading {
        let nowTs = Int(now.timeIntervalSince1970), far = kind == "outOfRange"
        let away = far || kind == "apart" || kind == "bluetoothOff", catching = kind == "catchingUp"
        let contact = nowTs - (far ? 30_000 : away ? 5_400 : catching ? 40_000 : kind == "justBack" ? 18_000 : 420)
        let warning = far ? StrapSyncWarning(kind: .outOfRange, cause: .unknown, since: Date(timeIntervalSince1970: TimeInterval(contact)),
                                              urgent: false) : nil
        return StrapHealth.Reading(facts: facts(now, away: away, radio: kind == "bluetoothOff" ? .off : .ready),
                                   strap: .init(warning: warning, lastContactTs: contact, lastHistoryTs: contact,
                                                lastArrivalTs: catching ? nowTs - 60 : contact, nowTs: nowTs),
                                   battery: battery(now, away: away), night: demoNight(kind, nowTs))
    }

    /// Recorded from end to end: `noPulse` with a pulse in two short stretches only, else in all of it. Out of reach or
    /// catching up, the last stretch is still on the strap.
    private static func demoNight(_ kind: String?, _ now: Int) -> StrapNight? {
        let start = Int(Calendar.current.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(now))).timeIntervalSince1970) - 3_600
        let all = (0..<96).map { start + $0 * 300 }, slots = kind == "outOfRange" ? 84 : kind == "catchingUp" ? 54 : 96
        let arrived = Array(all.prefix(slots))
        return StrapNight.resolve(start: start, end: start + 8 * 3_600, isSleep: false, arrivedUntil: slots < 96 ? start + slots * 300 : start + 9 * 3_600,
                                  pulse: kind == "noPulse" ? Set(all[12..<19] + all[60..<70]) : Set(arrived),
                                  motion: Set(arrived), offWrist: [])
    }
}
