import Foundation

/// Finds exercises the way people type them (plan S2.5, K15): "db bench", "rdl", "benhc press", "schrägbank kh".
///
/// Every word of the query has to be met by a word of the exercise, in any order. A word meets another when it is the
/// same, starts it, is an abbreviation for it, or is one or two letters off. `ranked` sorts by how well it met; the
/// plain filter (`ExerciseTitles.matches`) stays exact and only learns the abbreviations and the free word order, so
/// a screen that filters a long list as someone types does not suddenly show near misses.
///
/// Analysis migration required: no.
public enum ExerciseSearch {
    /// What lifters write, in English and German, and the catalogue words it stands for. Each alternative is a set of
    /// words that all have to be there.
    static let abbreviations: [String: [[String]]] = [
        "db": [["dumbbell"]], "dbs": [["dumbbell"]], "bb": [["barbell"]], "kb": [["kettlebell"]], "bw": [["bodyweight"]],
        "kh": [["dumbbell"]], "lh": [["barbell"]], "kurzhantel": [["dumbbell"]], "langhantel": [["barbell"]],
        "sz": [["ez"]], "ezbar": [["ez"]], "sm": [["smith"]], "mts": [["machine"], ["lever"]],
        "rdl": [["romanian", "deadlift"]], "sldl": [["straight", "leg", "deadlift"], ["stiff", "leg", "deadlift"]],
        "dl": [["deadlift"]], "sdl": [["sumo", "deadlift"]], "ohp": [["overhead", "press"], ["military", "press"], ["shoulder", "press"]],
        "bp": [["bench", "press"]], "cgbp": [["close", "grip", "bench", "press"]], "ibp": [["incline", "bench", "press"]],
        "bss": [["split", "squat"]], "sq": [["squat"]], "fsq": [["front", "squat"]], "ghr": [["glute", "ham"]],
        "pullup": [["pull", "up"]], "pullups": [["pull", "up"]], "pushup": [["push", "up"]], "pushups": [["push", "up"]],
        "chinup": [["chin", "up"]], "situp": [["sit", "up"]], "stepup": [["step", "up"]],
        "pulldown": [["pulldown"], ["pull", "down"]], "lat": [["lat"], ["lats"]],
        "ext": [["extension"]], "tri": [["triceps"]], "bi": [["biceps"]], "abs": [["abdominals"], ["crunch"]],
        "delt": [["delts"], ["shoulder"]], "ham": [["hamstrings"], ["hamstring"]], "hams": [["hamstrings"], ["hamstring"]],
        "quad": [["quadriceps"], ["quads"]], "quads": [["quadriceps"]],
    ]

    /// Lowercase words without accents or punctuation, in any script.
    static func words(_ text: String) -> [String] {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// The names an exercise is found by: its English one, the shown one and what else it is called.
    private static func names(_ exercise: TrainingExercise) -> [String] {
        [exercise.title, ExerciseTitles.title(exercise)] + exercise.aliases
    }

    /// Whether every word of the query starts a word of the names, directly or by an abbreviation. No typos.
    static func meetsEveryWord(_ query: String, names: [String], extra: [String] = []) -> Bool {
        let wanted = words(query)
        guard !wanted.isEmpty else { return false }
        return names.contains { name in
            let have = words(name) + extra
            return wanted.allSatisfy { word in
                starts(word, have) || (abbreviations[word]?.contains { $0.allSatisfy { starts($0, have) } } ?? false)
            }
        }
    }

    private static func starts(_ word: String, _ have: [String]) -> Bool { have.contains { $0.hasPrefix(word) } }

    /// The best exercises for a query, best first. `recent` are the ids the wearer trains, which win between equals.
    public static func ranked(_ query: String, in exercises: [TrainingExercise], recent: Set<String> = [],
                              limit: Int = 60) -> [TrainingExercise] {
        let wanted = words(query)
        guard !wanted.isEmpty else { return Array(exercises.prefix(limit)) }
        let scored = exercises.compactMap { exercise -> (TrainingExercise, Double)? in
            let extra = exercise.equipmentIds.flatMap(words)
                + ([exercise.primaryMuscleId].compactMap { $0 } + exercise.secondaryMuscleIds).flatMap(words)
            let best = names(exercise).compactMap { score(wanted, name: words($0), extra: extra) }.max()
            guard var value = best else { return nil }
            if recent.contains(exercise.id) { value += 0.15 }
            return (exercise, value)
        }
        // Near misses are for a query that has no hit: with real hits they are noise below them.
        let exact = scored.filter { $0.1 >= exactFloor }
        return (exact.isEmpty ? scored : exact).sorted {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            if $0.0.title.count != $1.0.title.count { return $0.0.title.count < $1.0.title.count }
            return ($0.0.title, $0.0.id) < ($1.0.title, $1.0.id)
        }.prefix(limit).map(\.0)
    }

    /// A query met without a typo scores at least this.
    private static let exactFloor = 0.6

    /// How well a name meets the query, nil when a word is met by nothing. The mean over the words, a little less for
    /// every word of the name nobody asked for, so "squat" finds the plain squat before its variations. With one word
    /// met only by a near miss the whole falls below `exactFloor`.
    private static func score(_ wanted: [String], name: [String], extra: [String]) -> Double? {
        guard !name.isEmpty else { return nil }
        var total = 0.0, typo = false, used = Set<String>()
        for word in wanted {
            var best = 0.0
            for have in name {
                let value = have == word ? 1 : have.hasPrefix(word) ? 0.9 : 0
                if value > 0 { used.insert(have) }
                best = max(best, value)
            }
            if best < 0.9, let ways = abbreviations[word],
               let way = ways.first(where: { $0.allSatisfy { starts($0, name + extra) } }) {
                best = 0.88
                used.formUnion(name.filter { have in way.contains { have.hasPrefix($0) } })
            }
            if best == 0, starts(word, extra) { best = 0.8 }
            if best == 0, let near = name.map({ nearness(word, $0) }).max(), near > 0 { best = near; typo = true }
            guard best > 0 else { return nil }
            total += best
        }
        let unasked = Double(Set(name).subtracting(used).count)
        let value = max(exactFloor, total / Double(wanted.count) - min(0.25, unasked * 0.04))
        return typo ? min(exactFloor - 0.01, value - 0.4) : value
    }

    /// 0 to 1 for a word that was meant to be another: one letter off from four letters on, two from eight on. The
    /// beginning of a longer word counts too, since a query is often still being typed.
    static func nearness(_ typed: String, _ word: String) -> Double {
        guard typed.count >= 4 else { return 0 }
        let allowed = typed.count >= 8 ? 2 : 1
        let start = String(word.prefix(typed.count))
        let distance = min(editDistance(typed, word, limit: allowed), editDistance(typed, start, limit: allowed))
        return distance <= allowed ? 1 - Double(distance) / Double(typed.count) : 0
    }

    /// Letters changed, added, left out or swapped with their neighbour; `limit + 1` once it is more than `limit`.
    static func editDistance(_ a: String, _ b: String, limit: Int) -> Int {
        let a = Array(a), b = Array(b)
        guard abs(a.count - b.count) <= limit else { return limit + 1 }
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        var before = [Int](), last = Array(0...b.count)
        for i in 1...a.count {
            var row = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                row[j] = min(last[j] + 1, row[j - 1] + 1, last[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { row[j] = min(row[j], before[j - 2] + 1) }
            }
            if row.min()! > limit { return limit + 1 }
            before = last; last = row
        }
        return last[b.count]
    }
}
