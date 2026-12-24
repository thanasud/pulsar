import Foundation
import WhoopProtocol
import WhoopStore
import StrandAnalytics

/// What a phone's health store is given of the strap's steps: the counted steps of a 5/MG, cut into five-minute
/// slots. The WHOOP 4.0 motion estimate is never exported, because it is a day figure with no times in it. A
/// WHOOP 4.0 has no step stream, so it plans nothing.
public enum StrapStepExport {
    /// Short enough that a health store overlaying phone and strap compares like with like, long enough that a
    /// day stays below 288 records.
    public static let slotSeconds = 300

    /// One local day that has to be written again.
    public struct Day: Equatable, Sendable {
        public let day: String
        public let startTs: Int
        public let endTs: Int
        /// Changes whenever the day's slots may have changed. Store it once the day is written.
        public let witness: String
        public let slots: [StepsCounter.Slot]
    }

    /// The days in `[fromTs, nowTs]` whose strap input changed since their stored witness, oldest first. Each
    /// day reads the one strap that owns it, as the daily score does, since two straps' running counters must
    /// never be merged. The slot still being walked is left for a later pass. A failed read throws, so a day
    /// is never mistaken for one without steps.
    public static func changedDays(store: WhoopStore, activeDeviceId: String, ticksPerStep: Double,
                                   fromTs: Int, nowTs: Int, written: [String: String],
                                   calendar: Calendar = .current) async throws -> [Day] {
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        let devices = try registry.all()
        let activeId = (try? registry.activeDeviceId()) ?? activeDeviceId
        // The day's own figure leaves out swims, rides and rows (`DailyAnalysis.stepExclusionSpans`); what is
        // written leaves out the same time, or the health store would show more steps than NOOP.
        let reader = StoreReader(store: store, activeDeviceId: activeDeviceId, registeredWhoopIds: devices.map(\.id))
        let noFootfall = DailyAnalysis.stepExclusionSpans(
            await reader.rawWorkoutRows(from: fromTs - 2 * 86_400, to: nowTs, dismissedDetectedSpans: []))
            .sorted { $0.lowerBound < $1.lowerBound }
        var changed: [Day] = []
        var start = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(fromTs)))
        while Int(start.timeIntervalSince1970) <= nowTs {
            try Task.checkCancellation()
            guard let next = calendar.date(byAdding: .day, value: 1, to: start) else { break }
            let lo = Int(start.timeIntervalSince1970), hi = Int(next.timeIntervalSince1970)
            let parts = calendar.gregorianForDayKeys.dateComponents([.year, .month, .day], from: start)
            let day = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
            start = next
            let owner = await DailyAnalysis.resolveDayOwner(
                day: day, from: lo, to: hi - 1, store: store, devices: devices, activeId: activeId,
                registry: registry, fallbackDeviceId: activeDeviceId)
            let revision = try await store.analysisInputRevision(deviceId: owner, from: lo, to: hi - 1)
            let excluded = noFootfall.filter { $0.lowerBound < hi && lo < $0.upperBound }
            // Days without such a session keep the witness they were written under.
            let witness = "\(lo)|\(owner)|\(revision.inputRevision)|\(revision.deviceRevision)|\(ticksPerStep)"
                + excluded.map { "|n\($0.lowerBound)-\($0.upperBound)" }.joined()
            if written[day] == witness { continue }
            let samples = try await store.stepSamples(deviceId: owner, from: lo, to: hi - 1, limit: Int.max)
            let counted = StepsCounter.slots(samples, ticksPerStep: ticksPerStep, slotSeconds: slotSeconds,
                                             excluding: excluded)
            let slots = counted.filter { $0.startTs + slotSeconds <= nowTs }
            // A held-back slot is still owed even if the strap sends nothing more, so the day is read again.
            changed.append(Day(day: day, startTs: lo, endTs: hi,
                               witness: slots.count == counted.count ? witness : witness + "|open", slots: slots))
        }
        return changed
    }
}
