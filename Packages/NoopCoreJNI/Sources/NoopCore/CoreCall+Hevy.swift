import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopProtocol
import WhoopStore

extension CoreCall {
    /// The Hevy operations that need the open store, split out of `CoreCall.perform` (code-health 2026-12-14,
    /// item 1). Nil when `op` is not one of them, so `perform` asks the next group.
    static func performHevy(_ op: String, _ args: [String: Any], store: WhoopStore,
                            reader: StoreReader) async -> String? {
        func string(_ k: String) -> String { args[k] as? String ?? "" }
        func int(_ k: String, _ fallback: Int) -> Int { (args[k] as? NSNumber)?.intValue ?? fallback }
        func double(_ k: String, _ fallback: Double) -> Double { (args[k] as? NSNumber)?.doubleValue ?? fallback }
        func ok(_ done: Bool) -> String { done ? #"{"ok":true}"# : #"{"ok":false}"# }
        switch op {
        case "hevy.startSync": return CoreRead.json(await CoreHevy.shared.start(store: store, key: string("key"), routinesOnly: args["routinesOnly"] as? Bool ?? false))
        case "hevy.info":
            do { return CoreRead.json(["storedWorkouts": try await store.hevyWorkoutCount()]) }
            catch { return #"{"error":"storeUnavailable"}"# }
        case "hevy.resetSync":
            await CoreHevy.shared.cancelAndWait()
            await CoreHevyRoutines.shared.invalidate()
            do { try await store.resetHevySyncState(); return ok(true) }
            catch { return #"{"error":"storeUnavailable"}"# }
        case "hevy.routines":
            do { return CoreRead.json(try await CoreHevyRoutines.shared.preview(store: store, restSeconds: int("restSeconds", 120))) }
            catch { return #"{"error":"routinesUnavailable"}"# }
        case "hevy.importRoutines":
            return ok((try? await CoreHevyRoutines.shared.accept(store: store, token: string("token"), ids: args["ids"] as? [String] ?? [])) ?? false)
        case "hevy.forget":
            await CoreHevy.shared.cancelAndWait()
            await CoreHevyRoutines.shared.invalidate()
            do { try await store.deleteAllHevyData(); return ok(true) }
            catch { return #"{"error":"storeUnavailable"}"# }
        default:
            return nil
        }
    }
}
