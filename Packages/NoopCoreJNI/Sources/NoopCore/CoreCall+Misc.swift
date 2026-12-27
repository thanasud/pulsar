import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopProtocol
import WhoopStore

extension CoreCall {
    /// The remaining operations that need the open store, split out of `CoreCall.perform` (code-health 2026-12-14,
    /// item 1). Nil when `op` is not one of them, so `perform` asks the next group.
    static func performMisc(_ op: String, _ args: [String: Any], store: WhoopStore,
                            reader: StoreReader) async -> String? {
        func string(_ k: String) -> String { args[k] as? String ?? "" }
        func int(_ k: String, _ fallback: Int) -> Int { (args[k] as? NSNumber)?.intValue ?? fallback }
        func double(_ k: String, _ fallback: Double) -> Double { (args[k] as? NSNumber)?.doubleValue ?? fallback }
        func ok(_ done: Bool) -> String { done ? #"{"ok":true}"# : #"{"ok":false}"# }
        switch op {
        case "provider.preview":
            do { return CoreRead.json(try await CoreExerciseProvider.shared.preview(store: store,
                endpoint: string("endpoint"), key: args["key"] as? String, header: args["header"] as? String)) }
            catch is CancellationError { return #"{"error":"cancelled"}"# }
            catch let error as ExerciseDBProviderError { return CoreRead.json(["error": error.rawValue]) }
            catch { return #"{"error":"invalidResponse"}"# }
        case "provider.accept":
            return ok((try? await CoreExerciseProvider.shared.accept(store: store, requested: string("token"),
                ids: args["ids"] as? [String] ?? [])) ?? false)
        case "diagnostics.skinTempBackfill":
            // #1853: the Test Centre's on-demand fill of NULL skin-temperature absolutes, as Apple runs it.
            let result = await SkinTempBackfillWalker(store: store).runBackfill()
            return CoreRead.json(["line": result.summary, "filled": "\(result.filledCount)"])
        case "messages.goalMarks":
            // Long-term waypoints for the messages page (plan B4), with the page's own ledger to keep.
            do {
                return CoreRead.json(try await CoreGoalNotices.pageMarks(reader: reader, settings: CoreGoalEnergy.settings(args),
                                                                         ledger: args["ledger"] as? String,
                                                                         posted: args["posted"] as? [String] ?? []))
            } catch {
                return #"{"error":"goalState"}"#
            }
        case "charge.usualRange":
            // A Charge driver's usual range (`DriverUsualRange`): the middle half of the nights before, the night placed
            // on a 0 to 100 track. `null` under seven nights, where the row keeps its single usual value.
            let before = ((args["before"] as? [Any]) ?? []).compactMap { ($0 as? NSNumber)?.doubleValue }
            guard let value = (args["value"] as? NSNumber)?.doubleValue,
                  let q = DriverUsualRange.middleHalf(before) else { return "null" }
            let placed = DriverUsualRange.place(value, low: q.low, high: q.high)
            return CoreRead.json(["low": q.low, "high": q.high, "position": placed.position,
                                  "bandLow": placed.band.lowerBound, "bandHigh": placed.band.upperBound])
        case "compare.read":
            // The Compare screen's breaks, shared days, shifted pairs and their words (`CompareReading`).
            return CoreRead.json(CoreCompare.run(args))
        case "basis.lines":
            // How much stored data stands behind each measure the host names (`DataBasis`, `DataBasisWording`).
            return CoreRead.json(CoreDataBasis.run(args))
        case "battery.status":
            // The one strap battery status (`StrapBatteryStatus`) the battery page, the strap pill and the hub row show.
            return CoreRead.json(CoreStrapBattery.run(args))
        case "export.route":
            return await CoreRouteExport.run(args, reader: reader)
        case "help.topics":
            // The How it works page: the shared help source, filtered by the search field (`HelpCatalog`).
            return CoreRead.json(CoreHelp.topics(query: string("query")))
        case "looks.list":
            return CoreRead.json(CoreOnboarding.looks())
        case "help.split":
            // A coach reply without its "Show me" marker, and the topic that marker names.
            return CoreRead.json(CoreHelp.split(string("text")))
        case "safety.update":
            return CoreTrainingSafety.update(args, today: StoreReader.localDayKey(Date()))
        case "phone.use":
            // An unlock (`unlocked` true) or screen-off the Android connection service saw.
            try? await store.recordPhoneUse(ts: int("ts", 0), unlocked: (args["unlocked"] as? NSNumber)?.boolValue ?? false)
            return "{}"
        default:
            return nil
        }
    }
}
