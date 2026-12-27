import XCTest
@testable import StrandAnalytics

/// `TrainingLoad.relativeLoad` no longer builds a set of the whole history to find its first day, and `LaneEngine`
/// finds that day once per series. The former way is kept here and held against both over varied histories.
final class RelativeLoadFirstDayTests: XCTestCase {
    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    private func former(_ dailyByDay: [String: Double], through day: String, unknownDays: Set<String>,
                        coverage: ComparisonCoverage) -> RelativeLoadReading {
        guard let firstDay = (Set(dailyByDay.keys).union(unknownDays)).min() else {
            return TrainingLoad.relativeLoad(daily: [], coverage: coverage)
        }
        let available = max(0, StrengthSession.daysBetween(firstDay, and: day)) + 1
        let count = min(TrainingLoad.personalBaselineWeeks * TrainingLoad.recentWindow, available)
        var cursor = WeeklyDigestEngine.addDays(day, -(count - 1))
        var daily: [Double?] = []
        for _ in 0..<count {
            daily.append(unknownDays.contains(cursor) ? nil : (dailyByDay[cursor] ?? 0))
            cursor = WeeklyDigestEngine.addDays(cursor, 1)
        }
        return TrainingLoad.relativeLoad(daily: daily, coverage: coverage)
    }

    func testEveryReadingEqualsTheFormerOne() {
        for seed in 1...40 as ClosedRange<UInt64> {
            var g = Generator(state: seed)
            let start = "2026-01-01", length = Int.random(in: 0..<200, using: &g)
            var loads: [String: Double] = [:], unknown = Set<String>()
            for n in 0..<length {
                let day = WeeklyDigestEngine.addDays(start, n + 20)
                switch Int.random(in: 0..<6, using: &g) {
                case 0...2: loads[day] = Double.random(in: 0..<140, using: &g)
                case 3 where seed % 3 != 0: unknown.insert(day)
                default: break
                }
            }
            let days = stride(from: 0, to: 240, by: 7).map { WeeklyDigestEngine.addDays(start, $0) }
            for day in days {
                for coverage in [ComparisonCoverage.complete, .lane] {
                    XCTAssertEqual(TrainingLoad.relativeLoad(dailyByDay: loads, through: day, unknownDays: unknown, coverage: coverage),
                                   former(loads, through: day, unknownDays: unknown, coverage: coverage), "seed \(seed) \(day)")
                }
            }
            // The lane's own readings carry the same comparison, with a break's days counted as unknown.
            let pause: Set<String> = seed % 2 == 0 ? [WeeklyDigestEngine.addDays(start, 5)] : []
            let readings = LaneEngine.readings(dailyByDay: loads, unknownDays: unknown,
                                               activity: LaneActivity(sessionsByDay: [:], minutesByDay: [:], pauseDays: pause),
                                               lane: .cardio, days: days)
            XCTAssertEqual(readings.map(\.relative), days.map {
                former(loads, through: $0, unknownDays: unknown.union(pause), coverage: .lane) })
        }
    }
}
