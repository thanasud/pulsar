import Foundation

/// Four rolling seven-day groups ending today. Each label and its count use the same local midnight.
public struct WorkoutWeeks {
    public let starts: [Date]
    public let counts: [Double]

    public init(timestamps: [Int], now: Date, calendar: Calendar = .current) {
        let boundaries = [-27, -20, -13, -6].map { delta in
            calendar.startOfDay(for: calendar.date(byAdding: .day, value: delta, to: now) ?? now)
        }
        var totals = Array(repeating: 0.0, count: boundaries.count)
        for timestamp in timestamps {
            let date = Date(timeIntervalSince1970: Double(timestamp))
            if date <= now, let index = boundaries.lastIndex(where: { $0 <= date }) {
                totals[index] += 1
            }
        }
        starts = boundaries
        counts = totals
    }

    /// Whether a workout belongs to the rolling 30 days above the bars. A start after `now` (an import with a wrong
    /// date) is in neither the count nor the bars.
    public static func inLastThirtyDays(_ timestamp: Int, now: Date) -> Bool {
        let age = now.timeIntervalSince1970 - Double(timestamp)
        return age >= 0 && age <= 30 * 86_400
    }
}
