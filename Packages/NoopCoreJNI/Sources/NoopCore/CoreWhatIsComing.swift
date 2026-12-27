import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

/// The list behind the first-week line on Android (`WhatIsComing`, `today.whatIsComing`), over the core's store.
/// Analysis migration required: no.
enum CoreWhatIsComing {
    struct Line: Encodable { let name: String; let detail: String; let status: String; let ready: Bool }
    struct Output: Encodable { let title: String; let footer: String; let rows: [Line] }

    /// No rows once everything is ready, so the line above has nothing to open.
    static func read(reader: StoreReader, sex: String, now: Date = Date()) async -> Output {
        let from = StoreReader.localDayKey(now.addingTimeInterval(-Double(HealthspanWindow.ageWindowDays) * 86_400))
        let to = StoreReader.localDayKey(now.addingTimeInterval(86_400))
        let days = StoreReader.mergeDaily(imported: await reader.unionDailyMetrics(from: from, to: to),
                                          computed: await reader.unionComputedDailyMetrics(from: from, to: to))
        let nowTs = Int(now.timeIntervalSince1970)
        // As far back as the bedtime card reads (`CoreSleepReadouts.bedtime`).
        let sleeps = await reader.allSleepSessions(from: nowTs - 120 * 86_400, to: nowTs + 86_400)
        let ageLess = CoreAgeLess.Reader(reader: reader, now: now)
        let rows = WhatIsComing.rows(
            days: days, sleeps: sleeps, ageLessGap: await HealthspanSnapshot.gap(repo: ageLess),
            hasAgeLess: !(await ageLess.healthspanSeries(key: DailyAnalysis.healthspanAgeKey, days: nil)).isEmpty,
            hasSex: HealthspanEngine.Sex(profileValue: sex) != nil, now: now)
        return output(rows)
    }

    static func output(_ rows: [WhatIsComing.Row]) -> Output {
        Output(title: WhatIsComing.title, footer: WhatIsComing.footer, rows: WhatIsComing.isComplete(rows) ? [] : rows.map {
            Line(name: WhatIsComing.name($0.item), detail: WhatIsComing.detail($0.item),
                 status: WhatIsComing.status($0.progress), ready: $0.progress == .ready)
        })
    }
}
