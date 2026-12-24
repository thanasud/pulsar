import Foundation
import WhoopStore

/// Where a food goes that is added from a meal's own plus: the time it is entered at and the meal it is marked with.
/// Adding "to breakfast" in the evening must join the breakfast, and the log groups by time and mark
/// (`FoodLog.meals`), so both are chosen here, once for every platform.
public struct FoodAddSlot: Equatable, Sendable, Identifiable {
    public let kind: FoodLog.MealKind
    /// The mark the entry is saved with; nil when the meal it joins goes by time alone.
    public let mark: FoodLog.MealKind?
    public let at: Date

    public var id: String { "\(kind.rawValue):\(Int(at.timeIntervalSince1970))" }

    /// The meal that is already there: the time and the mark of its last entry, so what is added joins it.
    public static func joining(_ meal: FoodLog.Meal) -> FoodAddSlot {
        let last = meal.entries.last
        return FoodAddSlot(kind: meal.kind, mark: last?.meal.flatMap(FoodLog.MealKind.init(rawValue:)),
                           at: last.map { Date(timeIntervalSince1970: TimeInterval($0.loggedAt)) } ?? meal.start)
    }

    /// A meal with nothing logged: now when that is its time of day, else its usual hour, never ahead of now.
    public static func empty(_ kind: FoodLog.MealKind, day: String, now: Date = Date(),
                             calendar: Calendar = .current) -> FoodAddSlot {
        let isToday = StoreReader.localDayKey(now) == day
        if isToday, FoodLog.MealKind.around(now, calendar: calendar) == kind {
            return FoodAddSlot(kind: kind, mark: kind, at: now)
        }
        let parts = day.split(separator: "-").compactMap { Int($0) }
        let usual: (hour: Int, minute: Int) = switch kind {
        case .breakfast: (8, 0)
        case .lunch: (12, 30)
        case .dinner: (19, 0)
        case .snack: (16, 0)
        }
        guard parts.count == 3,
              let time = calendar.gregorianForDayKeys.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2],
                                                            hour: usual.hour, minute: usual.minute)) else {
            return FoodAddSlot(kind: kind, mark: kind, at: now)
        }
        return FoodAddSlot(kind: kind, mark: kind, at: isToday ? min(time, now) : time)
    }

    /// The meals of the day with nothing logged yet, in the day's order.
    public static func empties(meals: [FoodLog.Meal], day: String, now: Date = Date(),
                               calendar: Calendar = .current) -> [FoodAddSlot] {
        let logged = Set(meals.map(\.kind))
        return FoodLog.MealKind.allCases.filter { !logged.contains($0) }
            .map { empty($0, day: day, now: now, calendar: calendar) }
    }
}
