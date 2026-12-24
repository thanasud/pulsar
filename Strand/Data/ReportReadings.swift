import Foundation
import StrandCore
import StrandImport
import WhoopStore

enum ReportSaveResult: Equatable {
    case saved(count: Int)
    case savedWithoutWeight
    case failed
}

extension Repository {
    /// Save reviewed report candidates. Weight in kg goes to the weigh-in table at local noon so
    /// the weight page and energy model see it; everything else goes to the Lab Book marker table
    /// at UTC noon. Both tables upsert by natural key including `takenAt`.
    func saveReportReadings(_ candidates: [LabReportTextCandidate], day: String) async -> ReportSaveResult {
        guard !candidates.isEmpty, let store = await storeHandle() else { return .failed }

        let weightCandidates = candidates.filter {
            $0.markerKey == WhoopStore.bodyWeightMetricKey
                && $0.unit.trimmingCharacters(in: .whitespaces).lowercased() == "kg"
                && $0.value.isFinite
                && $0.value > 0
        }
        let markerCandidates = candidates.filter { candidate in
            !(candidate.markerKey == WhoopStore.bodyWeightMetricKey
                && candidate.unit.trimmingCharacters(in: .whitespaces).lowercased() == "kg"
                && candidate.value.isFinite
                && candidate.value > 0)
        }

        let epoch = LabBookFormat.noonEpoch(day)
        let rows = markerCandidates.map { candidate in
            LabMarkerRow(
                id: "\(candidate.markerKey)-\(epoch)-\(UUID().uuidString.prefix(8))",
                deviceId: deviceId,
                markerKey: candidate.markerKey,
                category: candidate.category.rawValue,
                day: day,
                takenAt: epoch,
                value: candidate.value,
                valueText: nil,
                unit: candidate.unit,
                source: LabReportTextImport.sourceId,
                note: nil,
                referenceText: nil
            )
        }

        if !rows.isEmpty {
            do {
                try await store.upsertLabMarkers(rows)
            } catch {
                return .failed
            }
        }

        if let weightCandidate = weightCandidates.last {
            guard let localNoon = WeightSeries.date(forDay: day),
                  await logWeight(kg: weightCandidate.value, at: localNoon) != nil
            else {
                if rows.contains(where: { Self.energyInputKeys.contains($0.markerKey) }) {
                    scheduleEnergyRefresh(coveringStart: epoch)
                }
                if !rows.isEmpty { await refresh() }
                return rows.isEmpty ? .failed : .savedWithoutWeight
            }
            return .saved(count: rows.count + 1)
        }

        if rows.contains(where: { Self.energyInputKeys.contains($0.markerKey) }) {
            scheduleEnergyRefresh(coveringStart: epoch)
        }
        await refresh()
        return .saved(count: rows.count)
    }
}
