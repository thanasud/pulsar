import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

/// The words and figures of the card that shows how the body answered a workout (`SessionEcho`), for both phones:
/// compiled into the shared core too. Analysis migration required: no.
struct SessionEchoCard: Codable, Equatable {
    struct Figure: Codable, Equatable {
        let name: String
        let value: String
        /// Where the night lies: "As usual", "Higher than usual".
        let place: String
        /// "Usual: 55 bpm".
        let usual: String
    }
    /// One row of dots: each night as beats above or below its usual.
    struct Row: Codable, Equatable {
        let name: String
        let offsets: [Double]
        /// This workout's own night, in the row its day belongs to; a day in between belongs to neither.
        let own: Double?
    }
    let title: String
    /// What to expect, while the night is still to come.
    let waiting: String?
    let figures: [Figure]
    /// Why one night is no verdict; only beside figures.
    let caution: String?
    /// What the wearer's nights do in general, or how far that still is.
    let pattern: String?
    /// The rows behind the pattern, empty until it stands.
    let rows: [Row]
    /// What the dots measure and where the usual lies.
    let axis: String
    let thisNight: String

    init?(startTs: Int, days: [DailyMetric], now: Date = Date()) {
        guard let echo = SessionEchoRead.echo(startTs: startTs, days: days, now: now) else { return nil }
        title = String(localized: "The night after")
        thisNight = String(localized: "This night")
        axis = String(localized: "Resting heart rate at night. 0 is your usual.")
        let tonight = SessionEchoRead.dayKey(startTs) == SessionEchoRead.dayKey(Int(now.timeIntervalSince1970))
        waiting = !echo.waiting ? nil : tonight
            ? String(localized: "Your body answers this workout tonight. Look back here tomorrow.")
            : String(localized: "Last night shows up here as soon as your strap has been read.")
        figures = [
            echo.restingHr.map { Self.figure(String(localized: "Resting heart rate"), $0) { String(localized: "\($0) bpm") } },
            echo.hrv.map { Self.figure(String(localized: "HRV"), $0) { String(localized: "\($0) ms") } },
        ].compactMap { $0 }
        caution = figures.isEmpty ? nil : String(localized: "One night can have many reasons, such as stress, a late meal or little sleep.")
        if let found = echo.pattern {
            let beats = Int(abs(found.difference).rounded())
            pattern = !found.clear
                ? String(localized: "Your nights after demanding days look much like those after easy days.")
                : found.difference > 0
                    ? String(localized: "After demanding days your resting heart rate at night is usually \(beats) bpm higher than after easy days.")
                    : String(localized: "After demanding days your resting heart rate at night is usually \(beats) bpm lower than after easy days.")
            rows = [Row(name: String(localized: "After demanding days"), offsets: found.demanding, own: echo.demanding == true ? echo.offset : nil),
                    Row(name: String(localized: "After easy days"), offsets: found.easy, own: echo.demanding == false ? echo.offset : nil)]
        } else {
            pattern = String(localized: "NOOP shows your own pattern once it knows enough nights after demanding and after easy days.")
            rows = []
        }
    }

    private static func figure(_ name: String, _ reading: SessionEcho.Reading, unit: (Int) -> String) -> Figure {
        let place: String
        switch reading.place {
        case .usual: place = String(localized: "As usual")
        case .higher: place = String(localized: "Higher than usual")
        case .lower: place = String(localized: "Lower than usual")
        }
        return Figure(name: name, value: unit(Int(reading.value.rounded())), place: place,
                      usual: String(localized: "Usual: \(unit(Int(reading.usual.rounded())))"))
    }
}

/// The morning after, as one row on the Training tab that opens the workout.
struct SessionEchoMorning: Codable, Equatable {
    let startTs: Int
    let sport: String
    let title: String
    let line: String

    init?(workouts: [WorkoutRow], days: [DailyMetric], now: Date = Date()) {
        guard let found = SessionEchoRead.morning(workouts: workouts, days: days, now: now),
              let card = SessionEchoCard(startTs: found.row.startTs, days: days, now: now),
              let figure = card.figures.first else { return nil }
        startTs = found.row.startTs
        sport = found.row.sport
        title = String(localized: "The night after \(ActivityCostText.sportInSentence(found.row.sport))")
        line = "\(figure.name) \(figure.value) · \(figure.place)"
    }
}
