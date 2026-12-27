import Foundation
import StrandAnalytics
import WhoopStore

/// What `SessionEcho` is asked, from the stored days and workouts: the one place both phones read it through.
public enum SessionEchoRead {
    /// Shortest workout the Training tab speaks of the morning after.
    static let morningMinutes = 20

    public static func echo(startTs: Int, days: [DailyMetric], now: Date = Date(), timeZone: TimeZone = .current) -> SessionEcho.Echo? {
        SessionEcho.read(day: dayKey(startTs, timeZone), days: days.map {
            .init(day: $0.day, restingHr: $0.restingHr.map(Double.init), hrv: $0.avgHrv, load: $0.strain)
        }, today: dayKey(Int(now.timeIntervalSince1970), timeZone))
    }

    /// Yesterday's workout whose night the Training tab may show this morning: the longest one that was not a walk.
    /// Nil until the night has been read.
    public static func morning(workouts: [WorkoutRow], days: [DailyMetric], now: Date = Date(),
                               timeZone: TimeZone = .current) -> (row: WorkoutRow, echo: SessionEcho.Echo)? {
        let today = dayKey(Int(now.timeIntervalSince1970), timeZone)
        guard let yesterday = TrendLongView.epochDay(today).map({ TrendLongView.dayKey(epoch: $0 - 1) }) else { return nil }
        let walk = WorkoutSource.sportKey("Walking"), unnamed = WorkoutSource.sportKey("detected")
        let row = workouts.filter {
            let key = WorkoutSource.sportKey(WorkoutSource.editableSport($0.sport))
            return key != walk && key != unnamed && $0.endTs - $0.startTs >= morningMinutes * 60
                && dayKey($0.startTs, timeZone) == yesterday
        }.max { $0.endTs - $0.startTs < $1.endTs - $1.startTs }
        guard let row, let echo = echo(startTs: row.startTs, days: days, now: now, timeZone: timeZone),
              !echo.waiting else { return nil }
        return (row, echo)
    }

    /// The day a workout belongs to, which decides its night: until 04:00 the evening before (`LogicalDay`), so a late
    /// workout is answered by the night right after it.
    public static func dayKey(_ ts: Int, _ timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let ts = Int(LogicalDay.date(Date(timeIntervalSince1970: TimeInterval(ts)), calendar: calendar).timeIntervalSince1970)
        return AnalyticsEngine.dayString(ts, offsetSec: timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(ts))))
    }
}
