import StrandAnalytics
import StrandCore
import WhoopStore
import XCTest
@testable import NoopCore

/// "What is still coming" behind the first-week line: every count comes from the engine that owns the reading.
final class WhatIsComingTests: XCTestCase {
    /// Noon, so the logical and the calendar day are the same one.
    private let now: Date = {
        var c = DateComponents(); c.year = 2026; c.month = 12; c.day = 20; c.hour = 12
        return Calendar.current.date(from: c)!
    }()

    private func dayStart(_ ago: Int) -> Date { Calendar.current.date(byAdding: .day, value: -ago, to: now)! }

    private func day(_ ago: Int, recovery: Double? = nil) -> DailyMetric {
        DailyMetric(day: LogicalDay.key(dayStart(ago)), totalSleepMin: 440, efficiency: nil, deepMin: nil, remMin: nil,
                    lightMin: nil, disturbances: nil, restingHr: nil, avgHrv: ago % 2 == 0 ? 55 : 45, recovery: recovery,
                    strain: nil, exerciseCount: 0, steps: nil)
    }

    /// Asleep from 23:00 the evening before to 07:00.
    private func night(_ ago: Int) -> CachedSleepSession {
        let end = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: dayStart(ago))!
        let ts = Int(end.timeIntervalSince1970)
        return CachedSleepSession(startTs: ts - 8 * 3_600, endTs: ts, efficiency: nil, restingHr: nil, avgHrv: nil, stagesJSON: nil)
    }

    private func rows(nights: Int, gap: HealthspanWindow.Gap? = nil, hasAgeLess: Bool = false, hasSex: Bool = true,
                      recovery: Double? = nil) -> [WhatIsComing.Item: WhatIsComing.Progress] {
        let days = (0..<nights).reversed().map { day($0, recovery: $0 == 0 ? recovery : nil) }
        let list = WhatIsComing.rows(days: days, sleeps: (0..<nights).map(night), ageLessGap: gap, hasAgeLess: hasAgeLess,
                                     hasSex: hasSex, now: now)
        return Dictionary(uniqueKeysWithValues: list.map { ($0.item, $0.progress) })
    }

    func testTheFirstDayWaitsForEverything() {
        XCTAssertEqual(rows(nights: 0), [.charge: .nights(Baselines.minNightsSeed),
                                         .bedtime: .nights(BedtimeRegularity.minimumNights),
                                         .weeklyHRV: .nights(HRVReadiness.minNights),
                                         .ageLess: .nights(HealthspanWindow.minimumNights)])
    }

    func testTheReadingsArriveOneAfterTheOther() {
        let two = rows(nights: 2)
        XCTAssertEqual(two[.charge], .nights(Baselines.minNightsSeed - 2))
        XCTAssertEqual(two[.bedtime], .nights(BedtimeRegularity.minimumNights - 2))
        let week = rows(nights: 7, recovery: 60)
        XCTAssertEqual(week[.charge], .ready)
        XCTAssertEqual(week[.bedtime], .ready)
        XCTAssertEqual(week[.weeklyHRV], .nights(HRVReadiness.minNights - 7))
        XCTAssertEqual(week[.ageLess], .nights(HealthspanWindow.minimumNights - 7))
        XCTAssertEqual(rows(nights: HRVReadiness.minNights)[.weeklyHRV], .ready)
    }

    func testAgeLessCountsAsItsOwnPageDoesAndSaysWhenNightsAreNotTheReason() {
        XCTAssertEqual(rows(nights: 7, gap: .init(nights: 5, missing: [.dailySteps]))[.ageLess], .nights(HealthspanWindow.minimumNights - 5))
        XCTAssertEqual(rows(nights: 40, gap: .init(nights: 40, missing: [.dailySteps]))[.ageLess], .onItsPage)
        XCTAssertEqual(rows(nights: 40, hasSex: false)[.ageLess], .profile)
        XCTAssertEqual(rows(nights: 1, hasAgeLess: true)[.ageLess], .ready)
    }

    func testTheListIsEmptyWhenEverythingIsThere() {
        let all = WhatIsComing.Item.allCases.map { WhatIsComing.Row(item: $0, progress: .ready) }
        XCTAssertTrue(WhatIsComing.isComplete(all))
        XCTAssertTrue(CoreWhatIsComing.output(all).rows.isEmpty)
        let open = CoreWhatIsComing.output([.init(item: .charge, progress: .ready), .init(item: .ageLess, progress: .nights(2))])
        XCTAssertEqual(open.rows.map(\.status), ["Ready", "2 more nights"])
        XCTAssertEqual(open.rows.map(\.ready), [true, false])
    }
}
