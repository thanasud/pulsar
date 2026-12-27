import Foundation

// MARK: - Training Studio: quick start (round-2 plan B.4.3)
//
// Days a week and minutes a day give a whole week: the wearer's own best weekdays (`adherenceByWeekday`, personal
// estimates only), spaced a day apart where the count allows, or fixed defaults; start times from the wearer's usual
// start per weekday. Every card of the full path stays: "Adjust" opens it with this week filled in.
//
// Analysis migration required: no.

extension StudioAvailability {
    /// The fixed weekdays for a count without the wearer's own pattern.
    static func quickDefaults(_ days: Int) -> [TrainingWeekday] {
        switch days {
        case ...2: return [.tuesday, .saturday]
        case 3: return [.monday, .wednesday, .saturday]
        case 4: return [.monday, .tuesday, .thursday, .saturday]
        case 5: return [.monday, .tuesday, .thursday, .friday, .sunday]
        default: return Array(TrainingWeekday.allCases.prefix(min(days, 7)))
        }
    }

    /// `count` weekdays built around `kept`, the ones the wearer already trains on: all of them where the count allows
    /// it, else the ones furthest apart; a day more goes where the widest gap is.
    static func around(_ kept: [TrainingWeekday], count: Int) -> [TrainingWeekday] {
        let own = Set(kept).sorted { $0.rawValue < $1.rawValue }
        guard let first = own.first else { return quickDefaults(count) }
        func gap(_ d: TrainingWeekday, _ picked: [TrainingWeekday]) -> Int {
            picked.map { let g = abs($0.rawValue - d.rawValue); return min(g, 7 - g) }.min() ?? 7
        }
        var picked = own.count <= count ? own : [first]
        while picked.count < count {
            let open = (own.count > count ? own : TrainingWeekday.allCases).filter { !picked.contains($0) }
            guard let widest = open.map({ gap($0, picked) }).max(),
                  let next = open.first(where: { gap($0, picked) == widest }) else { break }
            picked.append(next)
        }
        return picked.sorted { $0.rawValue < $1.rawValue }
    }

    /// A week of `days` days at `minutes` each. `keeping` names the weekdays a plan before this one stood on: they win
    /// over the days read from the history, because the wearer chose them.
    public static func quick(days: Int, minutes: Int, profile: AthleteProfile,
                             keeping kept: [TrainingWeekday] = []) -> StudioAvailability {
        let count = min(max(days, 1), 7)
        let own = profile.adherenceByWeekday.filter { $0.value.basis != .population }
        var picked: [TrainingWeekday] = []
        if !kept.isEmpty {
            picked = around(kept, count: count)
        } else if own.count >= count {
            let ranked = own.sorted { a, b in
                a.value.value != b.value.value ? a.value.value > b.value.value : a.key.rawValue < b.key.rawValue
            }.map(\.key)
            // Best first, a day apart where possible; the rest fill in by rank.
            func apart(_ d: TrainingWeekday) -> Bool {
                picked.allSatisfy { let gap = abs($0.rawValue - d.rawValue); return gap > 1 && gap < 6 }
            }
            for d in ranked where picked.count < count && apart(d) { picked.append(d) }
            for d in ranked where picked.count < count && !picked.contains(d) { picked.append(d) }
        } else {
            picked = quickDefaults(count)
        }
        return StudioAvailability(days: picked.map {
            Day(weekday: $0, minutes: max(10, minutes), preferredStart: profile.usualStartByWeekday[$0])
        })
    }
}
