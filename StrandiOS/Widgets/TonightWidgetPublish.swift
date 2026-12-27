#if os(iOS)
import Foundation
import StrandDesign
import WidgetKit

/// Writes the Tonight widget's snapshot. Every fact comes from the resolver the app's own screens read: the bedtime from
/// `ForgeToday.plannedBedtime` (the Sleep page), the alarm from `NextStrapAlarm` (the Alarms screen) and the battery note
/// from the night guard behind the bedtime battery alert. It runs with work the app already does: a battery reading, a
/// widget publish, leaving the app.
@MainActor
enum TonightWidgetPublisher {
    private static let nightsAhead = 7

    static func publish(from model: AppModel, now: Date = Date()) {
        let calendar = Calendar.current
        let today = WidgetDay.date(now, calendar: calendar)
        let nights = (0..<nightsAhead).compactMap { offset -> WidgetTonightSnapshot.Night? in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let bedtime = ForgeToday.plannedBedtime(now: day) else { return nil }
            return .init(day: WidgetDay.key(day, calendar: calendar), bedtime: bedtime)
        }
        let snapshot = WidgetTonightSnapshot(
            nights: nights,
            alarm: NextStrapAlarm.next(model.behavior, whoop5Detected: model.whoop5Detected, from: now),
            chargeUntil: chargeUntil(model, now: now),
            uses24Hour: AppClock.uses24Hour)
        if snapshot.save() { WidgetCenter.shared.reloadTimelines(ofKind: WidgetTonightSnapshot.widgetKind) }
    }

    /// Asked while the strap is connected. Out of reach its charge is unknown, so the last answer stands until bedtime.
    private static func chargeUntil(_ model: AppModel, now: Date) -> Date? {
        guard model.behavior.batteryAlerts, model.behavior.batteryPredictiveAlerts else { return nil }
        guard model.live.connected else {
            return WidgetTonightSnapshot.load()?.chargeUntil.flatMap { $0 > now ? $0 : nil }
        }
        return model.strapFallsShortUntil(now: now)
    }
}
#endif
