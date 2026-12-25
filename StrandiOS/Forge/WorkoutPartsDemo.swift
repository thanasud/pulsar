#if DEBUG
import SwiftUI
import StrandAnalytics
import StrandCore
import StrandDesign
import WhoopProtocol
import WhoopStore

/// DEBUG-only host for `--demo-screen workout-parts-editor`, `workout-parts-editor-open`, `workout-parts-suggestion`
/// and `workout-parts-detail`: yesterday evening with three football matches, in a store of its own in memory, so
/// no other demo page changes. The editor's second route opens match 2.
struct WorkoutPartsDemoHost: View {
    let screen: String
    @StateObject private var repo = Repository(deviceId: "my-whoop")
    @State private var evening: WorkoutRow?
    @State private var isReady = false

    var body: some View {
        Group {
            switch screen {
            case _ where !isReady:
                ProgressView()
            case "workout-parts-suggestion":
                ScrollView { ActivitySuggestionPrompt(compact: true).padding(16) }
                    .activitySuggestionSheetHost(repo)
            case "workout-parts-detail":
                if let evening { ForgeWorkoutDetailHost(startTs: evening.startTs, sport: evening.sport) }
            default:
                editor
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environmentObject(repo)
        .task { await seed() }
    }

    private var editor: some View {
        var sheet = ManualWorkoutSheet(editing: evening, hrSource: repo) { parts, replacing, typedKcal in
            await repo.saveWorkoutParts(parts, replacing: replacing, typedKcal: typedKcal)
        }
        sheet.demoOpenPart = screen.hasSuffix("open") ? 1 : nil
        return sheet
    }

    private struct Stretch {
        let from: Int, to: Int, average: Int, kcal: Double
    }
    private static let matches = [Stretch(from: 1142, to: 1161, average: 158, kcal: 231),
                                  Stretch(from: 1178, to: 1200, average: 163, kcal: 274),
                                  Stretch(from: 1221, to: 1241, average: 154, kcal: 236)]
    /// A stretch after the matches that is not part of the workout.
    private static let later = Stretch(from: 1258, to: 1273, average: 131, kcal: 0)

    private func seed() async {
        guard !isReady, let store = try? await WhoopStore.inMemory() else { return }
        repo.setStoreForTesting(store)
        let calendar = Calendar.current
        let midnight = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -1, to: Date()) ?? Date())
        let day = Int(midnight.timeIntervalSince1970)
        let asks = screen == "workout-parts-suggestion"
        let found = asks ? Self.matches : Self.matches + [Self.later]
        _ = try? await store.insert(Streams(hr: Self.heartRate(found, day: day)), deviceId: repo.deviceId)
        try? await store.replaceActivityCandidates(
            deviceId: repo.deviceId, from: day, to: day + 86_400,
            rows: found.map {
                ActivityCandidateRow(deviceId: repo.deviceId, track: "heartRate", startTs: day + $0.from * 60,
                                     endTs: day + $0.to * 60, ruleVersion: ActivityCandidates.ruleVersion,
                                     avgBpm: $0.average, peakBpm: $0.average + 14, load: 110, cadence: nil,
                                     locomotionShare: 0.2, kinds: ["run", "strength", "other"])
            })
        if asks {
            // Last week's match teaches what the wearer usually does at this time.
            await repo.saveWorkoutParts([Self.row(Self.matches[0], day: day - 7 * 86_400, source: "manual")],
                                        replacing: [], answersSuggestions: false)
            UserDefaults.standard.set(true, forKey: ActivitySuggestions.enabledKey)
            UserDefaults.standard.set(false, forKey: ActivitySuggestions.notificationsKey)
        } else {
            let parts = Self.matches.map { Self.row($0, day: day, source: WorkoutSource.confirmedSuggestionSource) }
            await repo.saveWorkoutParts(parts, replacing: [], answersSuggestions: false)
            evening = await repo.workoutRows(days: 3).first { $0.startTs == parts[0].startTs }
        }
        isReady = true
    }

    private static func row(_ s: Stretch, day: Int, source: String) -> WorkoutRow {
        WorkoutRow(startTs: day + s.from * 60, endTs: day + s.to * 60, sport: "Soccer", source: source,
                   durationS: Double((s.to - s.from) * 60), energyKcal: s.kcal, avgHr: s.average, maxHr: s.average + 14,
                   strain: 38, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
    }

    /// One reading a second from 18:45 to 21:25: up within a minute, falling slowly in the rests, each stretch at its average.
    private static func heartRate(_ stretches: [Stretch], day: Int) -> [HRSample] {
        var bpm = [Int: Double]()
        var last = 98.0, lastEnd = 1125 * 60
        for t in 1125 * 60..<1285 * 60 {
            let calm = 97 + 5 * sin(Double(t) / 95)
            if stretches.contains(where: { t >= $0.from * 60 && t < $0.to * 60 }) { continue }
            if let ended = stretches.last(where: { $0.to * 60 <= t }), ended.to * 60 != lastEnd {
                lastEnd = ended.to * 60
                last = Double(ended.average)
            }
            bpm[t] = calm + (last - 98) * exp(-Double(t - lastEnd) / 110)
        }
        for s in stretches {
            let seconds = Array(s.from * 60..<s.to * 60)
            let shape = seconds.map { t -> Double in
                let run = Double(t - s.from * 60)
                return -50 * exp(-run / 45) + 7 * sin(run / 60) + 4 * sin(run / 21)
            }
            let shift = Double(s.average) - shape.reduce(0, +) / Double(shape.count)
            for (t, value) in zip(seconds, shape) { bpm[t] = value + shift }
        }
        return bpm.map { HRSample(ts: day + $0.key, bpm: Int($0.value.rounded())) }.sorted { $0.ts < $1.ts }
    }
}
#endif
