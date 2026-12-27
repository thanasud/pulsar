import Foundation
import StrandCore
import WhoopStore

/// The app's door into the core's past days of a score page (`ScoreDayRead`), with the nights the wearer deleted.
extension Repository {
    func scoreDay(_ kind: ScoreDay.Kind, day: String) async -> ScoreDay? {
        guard let store = await storeHandle() else { return nil }
        let deleted = Set(UserDefaults.standard.stringArray(forKey: Repository.suppressedSleepWakeDaysDefaultsKey) ?? [])
        return await ScoreDayRead.read(reader: storeReader(store), kind: kind, day: day, suppressedWakeDays: deleted)
    }

    /// Which days the arrows and the calendar reach; `day` nil is today.
    func scoreDayNavigation(_ kind: ScoreDay.Kind, day: String?) async -> ScoreDayNavigation? {
        guard let store = await storeHandle() else { return nil }
        return await ScoreDayRead.navigation(reader: storeReader(store), kind: kind, day: day)
    }

    /// The day's steps, from the one resolver every steps figure reads.
    func steps(on day: String) async -> Double? {
        guard let store = await storeHandle() else { return nil }
        return await storeReader(store).tileHistory(key: "steps", from: day, to: day, dailyRows: [],
                                                    suppressedSleepWakeDays: []).values.last
    }

    /// The workouts that started on `day`, newest first.
    func workouts(on day: String) async -> [WorkoutRow] {
        guard let start = StoreReader.localDay(fromKey: day) else { return [] }
        let back = Int(Date().timeIntervalSince(start) / 86_400) + 2
        return await workoutRows(days: back, reconcileHrCap: 0)
            .filter { Self.localDayKey(Date(timeIntervalSince1970: TimeInterval($0.startTs))) == day }
            .sorted { $0.startTs > $1.startTs }
    }
}
