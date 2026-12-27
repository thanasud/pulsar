import Foundation
import StrandAnalytics
import StrandCore

/// The Trends page for Android (`trends.page`): the model the iPhone and the Mac draw (`TrendsPageModel`), read in one
/// pass and worded here. Kotlin sends the range and the wearer's units and draws what comes back.
/// Analysis migration required: no.
enum CoreTrendsPage {
    static func page(reader: StoreReader, args: [String: Any]) async -> TrendsPageModel {
        let today = args["today"] as? String ?? StoreReader.localDayKey(Date())
        let input = await TrendsPageRead.input(reader: reader, today: today,
                                               suppressedSleepWakeDays: Set(args["suppressedWakeDays"] as? [String] ?? []))
        func flag(_ key: String) -> Bool { (args[key] as? NSNumber)?.boolValue ?? false }
        return TrendsPageModel.make(
            input, spanDays: (args["span"] as? NSNumber)?.intValue, today: today,
            firstWeekday: (args["firstWeekday"] as? NSNumber)?.intValue ?? 2, effortFromDayBefore: flag("dayBefore"),
            units: .init(system: flag("imperial") ? .imperial : .metric, temperature: flag("fahrenheit") ? .fahrenheit : .celsius,
                         effortScale: EffortScale(rawValue: args["effortScale"] as? String ?? "") ?? .hundred))
    }
}
