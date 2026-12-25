import Foundation
import WhoopStore
import StrandAnalytics

/// Pure helpers for multi-part workouts (for example, several football matches in one evening with rests
/// between them). Each part is stored as its own `workout` row and linked in `workoutPart(groupId)`.
///
/// Analysis migration required: no.
public enum WorkoutParts {
    public static let minPartSeconds = 60
    public static let minSplitSeconds = 7 * 60
    public static let splitRestSeconds = 5 * 60
    public static let defaultAddedPartSeconds = 10 * 60

    public enum Edge: Sendable, Equatable {
        case start
        case end
    }

    public struct Rest: Equatable, Sendable {
        public let startTs: Int
        public let endTs: Int

        public var durationS: Int { max(0, endTs - startTs) }

        public init(startTs: Int, endTs: Int) {
            self.startTs = startTs
            self.endTs = endTs
        }
    }

    /// Folds the member rows of one multi-part workout into a single display/summary row.
    ///
    /// Rules (E1 + R10):
    /// - `startTs` from the first part, `endTs` from the last (`max`).
    /// - `sport`, `source`, and `notes` from the first part.
    /// - `durationS`, `energyKcal`, `distanceM`, and `steps` are summed (optional sums are nil only when
    ///   NO part has a value).
    /// - `avgHr` is weighted by part duration over parts with `avgHr > 0`.
    /// - `maxHr` is the max over parts with a value.
    /// - `strain` sums `StrainScorer.effortLoad(forEffortValue:)` over parts with a value (nil only when
    ///   NO part has one).
    /// - `zonesJSON` is always nil on a folded row.
    public static func folded(_ parts: [WorkoutRow]) -> WorkoutRow {
        let sorted = parts.sorted {
            if $0.startTs != $1.startTs { return $0.startTs < $1.startTs }
            return $0.endTs < $1.endTs
        }
        guard let first = sorted.first else {
            preconditionFailure("WorkoutParts.folded requires at least one part")
        }
        if sorted.count == 1 { return first }

        let endTs = sorted.map(\.endTs).max() ?? first.endTs
        let totalDuration = sorted.reduce(0.0) { $0 + partDuration($1) }

        let kcals = sorted.compactMap(\.energyKcal)
        let energyKcal: Double? = kcals.isEmpty ? nil : kcals.reduce(0, +)

        var hrWeightSum = 0.0
        var hrWeightedSum = 0.0
        for part in sorted {
            guard let hr = part.avgHr, hr > 0 else { continue }
            let weight = max(1.0, partDuration(part))
            hrWeightedSum += Double(hr) * weight
            hrWeightSum += weight
        }
        let avgHr: Int? = hrWeightSum > 0 ? Int((hrWeightedSum / hrWeightSum).rounded()) : nil

        let maxHr = sorted.compactMap(\.maxHr).max()

        let strains = sorted.compactMap(\.strain)
        let strain: Double? = strains.isEmpty
            ? nil
            : StrainScorer.effortValue(load: strains.reduce(0.0) { $0 + StrainScorer.effortLoad(forEffortValue: $1) })

        let distances = sorted.compactMap(\.distanceM)
        let distanceM: Double? = distances.isEmpty ? nil : distances.reduce(0, +)

        let stepCounts = sorted.compactMap(\.steps)
        let steps: Int? = stepCounts.isEmpty ? nil : stepCounts.reduce(0, +)

        return WorkoutRow(
            startTs: first.startTs,
            endTs: endTs,
            sport: first.sport,
            source: first.source,
            durationS: totalDuration,
            energyKcal: energyKcal,
            avgHr: avgHr,
            maxHr: maxHr,
            strain: strain,
            distanceM: distanceM,
            zonesJSON: nil,
            notes: first.notes,
            steps: steps
        )
    }

    /// Replaces the members of each linked group in `rows` with one `folded` row, leaving unlinked rows
    /// untouched, ordered newest first (`startTs` descending). A group with only one remaining member
    /// folds to that row.
    public static func fold(
        rows: [WorkoutRow],
        links: [WorkoutKey: String]
    ) -> [WorkoutRow] {
        let (others, parts) = separated(rows, links: links)
        return (others + Dictionary(grouping: parts, by: \.groupId).values.map { folded($0.map(\.row)) })
            .sorted { $0.startTs > $1.startTs }
    }

    /// The linked parts of `rows` with their group, apart from every other row (input order kept).
    public static func separated(_ rows: [WorkoutRow], links: [WorkoutKey: String])
        -> (others: [WorkoutRow], parts: [(row: WorkoutRow, groupId: String)]) {
        guard !links.isEmpty else { return (rows, []) }
        var others: [WorkoutRow] = []
        var parts: [(row: WorkoutRow, groupId: String)] = []
        for row in rows {
            if let groupId = groupId(for: row, in: links) { parts.append((row, groupId)) } else { others.append(row) }
        }
        return (others, parts)
    }

    /// Whether `row` records the same activity as one part (its Apple Health copy, or the detected bout behind it),
    /// so the part stays and the copy goes. Judged against single parts: a workout logged inside a rest is its own.
    public static func isTwin(_ row: WorkoutRow, of part: WorkoutRow) -> Bool {
        WorkoutSource.sameActivity(row, part) || WorkoutSource.crossSportSameSession(row, part)
            || (WorkoutSource.classify(row.source) == .detected && WorkoutSource.detectedShadowsReal(row, part))
    }

    /// Which old part each new part continues: the same key first, then the largest overlap among the parts left,
    /// then the position when the count is unchanged (every part moved to another day). An old part is used once.
    public static func continued(_ new: [WorkoutRow], from old: [WorkoutRow]) -> [Int?] {
        var result = [Int?](repeating: nil, count: new.count)
        var free = Set(old.indices)
        for (i, part) in new.enumerated() {
            guard let hit = free.first(where: { old[$0].startTs == part.startTs && old[$0].sport == part.sport }) else { continue }
            result[i] = hit
            free.remove(hit)
        }
        func overlap(_ a: WorkoutRow, _ b: WorkoutRow) -> Int { min(a.endTs, b.endTs) - max(a.startTs, b.startTs) }
        for (i, part) in new.enumerated() where result[i] == nil {
            guard let hit = free.sorted().max(by: { overlap(old[$0], part) < overlap(old[$1], part) }),
                  overlap(old[hit], part) > 0 else { continue }
            result[i] = hit
            free.remove(hit)
        }
        if new.count == old.count {
            for i in new.indices where result[i] == nil && free.contains(i) {
                result[i] = i
                free.remove(i)
            }
        }
        return result
    }

    /// Rest gaps between consecutive parts (ordered by start time).
    public static func rests(_ parts: [WorkoutRow]) -> [Rest] {
        let sorted = parts.sorted { $0.startTs < $1.startTs }
        guard sorted.count > 1 else { return [] }
        var out: [Rest] = []
        for i in 0..<(sorted.count - 1) {
            let a = sorted[i], b = sorted[i + 1]
            if b.startTs > a.endTs {
                out.append(Rest(startTs: a.endTs, endTs: b.startTs))
            }
        }
        return out
    }

    /// Appends a new part after the last part (default 10 min, clamped to `nowTs`).
    public static func adding(
        to parts: [WorkoutRow],
        durationS: Int = defaultAddedPartSeconds,
        nowTs: Int
    ) -> [WorkoutRow] {
        let sorted = parts.sorted { $0.startTs < $1.startTs }
        guard let last = sorted.last else { return [] }
        let targetDuration = max(minPartSeconds, durationS)
        let candidateStart = last.endTs + 60
        let startTs: Int
        if candidateStart + minPartSeconds <= nowTs {
            startTs = candidateStart
        } else if last.endTs + minPartSeconds <= nowTs {
            startTs = last.endTs
        } else {
            return sorted
        }
        let endTs = min(nowTs, startTs + targetDuration)
        guard endTs - startTs >= minPartSeconds else { return sorted }
        let added = WorkoutRow(
            startTs: startTs,
            endTs: endTs,
            sport: last.sport,
            source: "manual",
            durationS: Double(endTs - startTs),
            energyKcal: nil,
            avgHr: nil,
            maxHr: nil,
            strain: nil,
            distanceM: nil,
            zonesJSON: nil,
            notes: nil,
            steps: nil
        )
        return sorted + [added]
    }

    /// Moves one edge of `parts[index]` to `ts`, clamped so the part stays at least 60 s long, never
    /// crosses a neighbour, and never passes `nowTs`.
    public static func moving(
        edge: Edge,
        of index: Int,
        in parts: [WorkoutRow],
        to ts: Int,
        nowTs: Int
    ) -> [WorkoutRow] {
        var result = parts.sorted { $0.startTs < $1.startTs }
        guard result.indices.contains(index) else { return result }
        let current = result[index]
        let lowerBound = index > 0 ? result[index - 1].endTs : Int.min
        let upperBound = index + 1 < result.count ? min(result[index + 1].startTs, nowTs) : nowTs

        let newStart: Int
        let newEnd: Int
        switch edge {
        case .start:
            let maxStart = current.endTs - minPartSeconds
            newStart = min(max(ts, lowerBound), maxStart)
            newEnd = current.endTs
        case .end:
            let minEnd = current.startTs + minPartSeconds
            newStart = current.startTs
            newEnd = max(min(ts, upperBound), minEnd)
        }
        if newStart == current.startTs && newEnd == current.endTs { return result }
        let oldSpan = current.endTs - current.startTs
        let newSpan = newEnd - newStart
        let nextDuration: Double
        if let oldDuration = current.durationS, abs(oldDuration - Double(oldSpan)) >= 1 {
            nextDuration = min(Double(newSpan), max(Double(minPartSeconds), oldDuration + Double(newSpan - oldSpan)))
        } else {
            nextDuration = Double(newSpan)
        }
        result[index] = WorkoutRow(
            startTs: newStart,
            endTs: newEnd,
            sport: current.sport,
            source: current.source,
            durationS: nextDuration,
            energyKcal: current.energyKcal,
            avgHr: current.avgHr,
            maxHr: current.maxHr,
            strain: current.strain,
            distanceM: current.distanceM,
            zonesJSON: current.zonesJSON,
            notes: current.notes,
            steps: current.steps
        )
        return result
    }

    /// Splits `parts[index]` into two parts separated by a 5-minute rest. Needs at least 7 minutes.
    public static func splitting(_ parts: [WorkoutRow], at index: Int) -> [WorkoutRow] {
        var result = parts.sorted { $0.startTs < $1.startTs }
        guard result.indices.contains(index) else { return result }
        let target = result[index]
        let span = target.endTs - target.startTs
        guard span >= minSplitSeconds else { return result }

        let active = span - splitRestSeconds
        let firstLen = active / 2
        let secondStart = target.startTs + firstLen + splitRestSeconds

        let first = WorkoutRow(
            startTs: target.startTs,
            endTs: target.startTs + firstLen,
            sport: target.sport,
            source: target.source,
            durationS: Double(firstLen),
            energyKcal: nil,
            avgHr: nil,
            maxHr: nil,
            strain: nil,
            distanceM: nil,
            zonesJSON: nil,
            notes: target.notes,
            steps: nil
        )
        let second = WorkoutRow(
            startTs: secondStart,
            endTs: target.endTs,
            sport: target.sport,
            source: target.source,
            durationS: Double(target.endTs - secondStart),
            energyKcal: nil,
            avgHr: nil,
            maxHr: nil,
            strain: nil,
            distanceM: nil,
            zonesJSON: nil,
            notes: nil,
            steps: nil
        )
        result.replaceSubrange(index...index, with: [first, second])
        return result
    }

    /// Removes `parts[index]`, never removing the last remaining part.
    public static func removing(at index: Int, from parts: [WorkoutRow]) -> [WorkoutRow] {
        let sorted = parts.sorted { $0.startTs < $1.startTs }
        guard sorted.count > 1, sorted.indices.contains(index) else { return sorted }
        var result = sorted
        result.remove(at: index)
        return result
    }

    /// Matches a `WorkoutRow` to a `workoutPart` group without letting a cross-source twin (for example an
    /// Apple Health workout on the same second and sport) claim a strap or manual part link.
    public static func groupId(for row: WorkoutRow, in links: [WorkoutKey: String]) -> String? {
        // A strength session logged in the app is no row of the workout table, so no link is ever its own.
        guard !links.isEmpty, !row.source.hasPrefix("native-training") else { return nil }
        let isApple = WorkoutSource.isAppleHealth(row.source)
        let isHevy = row.source == "hevy"
        let isLifting = row.source == "lifting"
        let isActivityFile = row.source == "activity-file"
        for (key, groupId) in links where key.startTs == row.startTs && key.sport == row.sport {
            if isApple {
                if key.deviceId == "apple-health" || key.deviceId == "apple_health" { return groupId }
            } else if isHevy {
                if key.deviceId == "hevy" { return groupId }
            } else if isLifting {
                if key.deviceId == "lifting" { return groupId }
            } else if isActivityFile {
                if key.deviceId == "activity-file" { return groupId }
            } else if key.deviceId != "apple-health" && key.deviceId != "apple_health"
                        && key.deviceId != "hevy" && key.deviceId != "lifting"
                        && key.deviceId != "activity-file" {
                return groupId
            }
        }
        return nil
    }

    /// An edit of the one row a workout of several parts is shown as, put onto its parts: the sport and what changed
    /// in the note and the distance, the start on the first part and the end on the last. Moved as a whole, every
    /// part moves. Nil when an edge does not fit its part. An average cannot be shared, so it stays measured.
    public static func applying(_ edited: WorkoutRow, over old: WorkoutRow, to parts: [WorkoutRow]) -> [WorkoutRow]? {
        var sorted = parts.sorted { $0.startTs < $1.startTs }
        guard let last = sorted.indices.last else { return nil }
        let startShift = edited.startTs - old.startTs, endShift = edited.endTs - old.endTs
        for i in sorted.indices {
            let part = sorted[i]
            let start = part.startTs + (startShift == endShift || i == 0 ? startShift : 0)
            let end = part.endTs + (startShift == endShift || i == last ? endShift : 0)
            guard end - start >= minPartSeconds else { return nil }
            let isMoved = start != part.startTs || end != part.endTs
            let oldSpan = part.endTs - part.startTs
            let newSpan = end - start
            let nextDuration: Double?
            if isMoved {
                if let oldDuration = part.durationS, abs(oldDuration - Double(oldSpan)) >= 1 {
                    nextDuration = min(Double(newSpan), max(Double(minPartSeconds), oldDuration + Double(newSpan - oldSpan)))
                } else {
                    nextDuration = Double(newSpan)
                }
            } else {
                nextDuration = part.durationS
            }
            sorted[i] = WorkoutRow(
                startTs: start, endTs: end, sport: edited.sport, source: part.source,
                durationS: nextDuration,
                energyKcal: edited.energyKcal == nil && old.energyKcal != nil ? nil : part.energyKcal,
                avgHr: part.avgHr, maxHr: part.maxHr, strain: part.strain, distanceM: part.distanceM,
                zonesJSON: part.zonesJSON, notes: i == 0 && edited.notes != old.notes ? edited.notes : part.notes,
                steps: part.steps)
        }
        guard edited.distanceM != old.distanceM else { return sorted }
        let shares = edited.distanceM.map { self.shares(of: $0, over: sorted) }
        return sorted.enumerated().map { i, row in
            WorkoutRow(startTs: row.startTs, endTs: row.endTs, sport: row.sport, source: row.source, durationS: row.durationS,
                       energyKcal: row.energyKcal, avgHr: row.avgHr, maxHr: row.maxHr, strain: row.strain,
                       distanceM: shares?[i], zonesJSON: row.zonesJSON, notes: row.notes, steps: row.steps)
        }
    }

    /// How one part of a saved workout is written; nil when it is stored exactly like this already.
    ///
    /// - A part that came from a suggestion keeps `detected-confirmed`, new or edited; every other one is `manual`.
    /// - Only `typedKcal` (this part's share of what the wearer just typed) counts as typed. Calories typed earlier
    ///   stay typed (`energySource`, or `keepsKcal` for a new part of such a workout); an estimate never becomes one.
    /// - Other times drop what was measured over the old ones, so it is measured again, but only when the strap has
    ///   heart rate there (`canMeasure`): what cannot be measured again is kept.
    public static func write(_ part: WorkoutRow, continuing old: WorkoutRow?, typedKcal: Double?, keepsKcal: Bool = false,
                             energySource: WorkoutEnergySource? = nil, canMeasure: Bool = true,
                             deviceId: String, nowTs: Int) -> WorkoutPartWrite? {
        let isConfirmed = (old ?? part).source == WorkoutSource.confirmedSuggestionSource
        let source = isConfirmed ? WorkoutSource.confirmedSuggestionSource : "manual"
        let timesChanged = old.map { $0.startTs != part.startTs || $0.endTs != part.endTs } ?? true
        let entered = WorkoutPartWrite.EnergyAction.set(kind: WorkoutEnergySource.entered.rawValue, updatedAtTs: nowTs)

        guard let old else {
            let kcal = typedKcal ?? (keepsKcal || isConfirmed ? part.energyKcal : nil)
            let energy: WorkoutPartWrite.EnergyAction = kcal == nil ? .clear
                : typedKcal != nil || !isConfirmed ? entered
                : .set(kind: WorkoutEnergySource.computed.rawValue, updatedAtTs: nowTs)
            return WorkoutPartWrite(
                deviceId: deviceId,
                row: rebuilt(part, source: source, energyKcal: kcal, avgHr: part.avgHr, keepsMeasured: true),
                clearHeartRateFill: true, energyAction: energy)
        }

        let kcalStands = old.energyKcal == (typedKcal ?? part.energyKcal) && (typedKcal == nil || energySource == .entered)
        if WorkoutSource.classify(old.source) != .detected, !timesChanged, kcalStands, old.sport == part.sport,
           old.distanceM == part.distanceM, old.notes == part.notes, old.avgHr == part.avgHr {
            return nil
        }
        let measuresAgain = timesChanged && canMeasure
        // An average with neither peak nor Effort beside it was typed (the same reading `rescoreManualWorkouts` has).
        let avgWasTyped = !isConfirmed && old.maxHr == nil && old.strain == nil
        let kcal = typedKcal ?? (measuresAgain && energySource != .entered ? nil : part.energyKcal)
        let energy: WorkoutPartWrite.EnergyAction
        if typedKcal != nil {
            energy = entered
        } else if kcal == nil {
            energy = .clear
        } else if let energySource {
            // Where the calories came from follows onto a new key.
            energy = .set(kind: energySource.rawValue, updatedAtTs: nowTs)
        } else {
            energy = .keep
        }
        return WorkoutPartWrite(
            deviceId: deviceId,
            row: rebuilt(part, source: source, energyKcal: kcal,
                         avgHr: measuresAgain && part.avgHr == old.avgHr && !avgWasTyped ? nil : part.avgHr,
                         keepsMeasured: !measuresAgain),
            clearHeartRateFill: timesChanged, energyAction: energy)
    }

    private static func rebuilt(_ row: WorkoutRow, source: String, energyKcal: Double?, avgHr: Int?,
                                keepsMeasured: Bool) -> WorkoutRow {
        WorkoutRow(startTs: row.startTs, endTs: row.endTs, sport: row.sport, source: source,
                   durationS: row.durationS ?? Double(max(0, row.endTs - row.startTs)), energyKcal: energyKcal,
                   avgHr: avgHr, maxHr: keepsMeasured ? row.maxHr : nil, strain: keepsMeasured ? row.strain : nil,
                   distanceM: row.distanceM, zonesJSON: keepsMeasured ? row.zonesJSON : nil, notes: row.notes,
                   steps: keepsMeasured ? row.steps : nil)
    }

    /// `total` (a distance, typed calories) shared over `parts` by their minutes, to two decimals.
    public static func shares(of total: Double, over parts: [WorkoutRow]) -> [Double] {
        let seconds = max(1.0, parts.reduce(0.0) { $0 + partDuration($1) })
        return parts.map { (total * (partDuration($0) / seconds) * 100).rounded() / 100 }
    }

    /// The minutes a part is shown with: the difference of the two clock times beside it, so parts and rests add up to
    /// the whole. A recording with pauses shows the time it really ran.
    public static func shownMinutes(_ row: WorkoutRow) -> Int {
        if let duration = row.durationS, abs(duration - Double(row.endTs - row.startTs)) >= 60 {
            return Int((duration / 60).rounded())
        }
        return shownMinutes(from: row.startTs, to: row.endTs)
    }

    public static func shownMinutes(from start: Int, to end: Int) -> Int { max(0, end / 60 - start / 60) }

    /// Sports played in matches, whose parts are called that instead of "part".
    public static func playsMatches(_ sport: String) -> Bool { matchSports.contains(sport.lowercased()) }

    private static let matchSports: Set<String> = [
        "soccer", "football", "futsal", "american football", "australian football", "gaelic football", "rugby",
        "basketball", "netball", "handball", "volleyball", "sand volleyball", "spikeball", "badminton", "tennis",
        "table tennis", "padel", "pickleball", "squash", "racquetball", "baseball", "softball", "cricket",
        "ice hockey", "field hockey", "lacrosse", "hurling/camogie", "polo", "water polo",
    ]

    /// Stable duration of one part in seconds.
    public static func partDuration(_ row: WorkoutRow) -> Double {
        row.durationS ?? Double(max(0, row.endTs - row.startTs))
    }
}
