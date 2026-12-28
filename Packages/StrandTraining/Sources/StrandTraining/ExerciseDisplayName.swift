import Foundation

/// Readable English display names for shipped catalogue exercises.
///
/// **Display only.** The stored `TrainingExercise.title` is never changed, so `ExerciseIdentity.key`,
/// anatomy lookups, history joining, imports, backups, and `BundledExerciseCatalog.contentVersion`
/// stay exactly as they are.
///
/// Rules:
/// - Leading `"Lever "` becomes `"Machine "` (`"Front Lever"`, `"Back Lever"`, and `"Front Lever Reps"` keep their names).
/// - Trailing/inline `" V. <n>"` version suffixes are stripped.
/// - `"(Male)"` and `"(Female)"` suffixes are stripped.
/// - `"Ez Barbell"` becomes `"EZ Barbell"`.
/// - When two or more shipped exercises share the same cleaned name and equipment, the plain entry
///   (no `V. <n>` or sex tag, then lowest id) keeps the bare name and the others get `" (2)"`, `" (3)"`, etc.
public enum ExerciseDisplayName {
    private static let versionRegex = try! NSRegularExpression(pattern: #"\s+V\.\s*\d+\b"#, options: [.caseInsensitive])
    private static let sexTagRegex = try! NSRegularExpression(pattern: #"\s*\((?:male|female)\)"#, options: [.caseInsensitive])
    private static let spacesRegex = try! NSRegularExpression(pattern: #"\s{2,}"#)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cachedDisambiguated: [String: (raw: String, display: String)]?

    /// Cleans a single raw English title without collision checking.
    public static func clean(_ raw: String) -> String {
        var result = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.hasPrefix("Lever ") {
            result = "Machine " + result.dropFirst("Lever ".count)
        }
        result = result.replacingOccurrences(of: "Ez Barbell", with: "EZ Barbell")
        let fullRange1 = NSRange(result.startIndex..., in: result)
        result = sexTagRegex.stringByReplacingMatches(in: result, range: fullRange1, withTemplate: "")
        let fullRange2 = NSRange(result.startIndex..., in: result)
        result = versionRegex.stringByReplacingMatches(in: result, range: fullRange2, withTemplate: "")
        let fullRange3 = NSRange(result.startIndex..., in: result)
        result = spacesRegex.stringByReplacingMatches(in: result, range: fullRange3, withTemplate: " ")
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Computes unique display names per `(cleanedName, equipmentIds)` for any list of exercises.
    public static func map(for exercises: [TrainingExercise]) -> [String: String] {
        struct GroupKey: Hashable {
            let cleaned: String
            let equipment: [String]
        }

        let groups = Dictionary(grouping: exercises) { exercise in
            GroupKey(cleaned: clean(exercise.title).lowercased(), equipment: exercise.equipmentIds.sorted())
        }

        var result: [String: String] = [:]
        result.reserveCapacity(exercises.count)
        for (key, members) in groups {
            if members.count == 1, let only = members.first {
                result[only.id] = clean(only.title)
                continue
            }
            let ordered = members.sorted { lhs, rhs in
                // The app's own starter entry keeps the bare name over the imported catalogue's.
                if (lhs.source == .noop) != (rhs.source == .noop) { return lhs.source == .noop }
                let lhsRank = disambiguationRank(lhs.title)
                let rhsRank = disambiguationRank(rhs.title)
                if lhsRank != rhsRank { return lhsRank < rhsRank }
                return lhs.id < rhs.id
            }
            for (index, member) in ordered.enumerated() {
                let name = clean(member.title)
                result[member.id] = index == 0 ? name : "\(name) (\(index + 1))"
            }
        }
        return result
    }

    /// The readable English display name for a catalogue exercise id, using the shipped catalogue's
    /// disambiguation table when the passed raw title matches the shipped entry.
    public static func title(id: String, english: String) -> String {
        if !id.isEmpty, let mapped = catalogMap()[id], mapped.raw == english {
            return mapped.display
        }
        return clean(english)
    }

    /// Clears the cached catalogue map (for tests).
    static func resetCache() {
        lock.lock()
        cachedDisambiguated = nil
        lock.unlock()
    }

    private static func catalogMap() -> [String: (raw: String, display: String)] {
        lock.lock()
        if let cached = cachedDisambiguated {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let catalog = TrainingStarterCatalog.exercises + BundledExerciseCatalog.exercises
        let displays = map(for: catalog)
        var built: [String: (raw: String, display: String)] = [:]
        built.reserveCapacity(catalog.count)
        for exercise in catalog {
            if let display = displays[exercise.id] {
                built[exercise.id] = (raw: exercise.title, display: display)
            }
        }
        lock.lock()
        defer { lock.unlock() }
        if let raced = cachedDisambiguated {
            return raced
        }
        cachedDisambiguated = built
        return built
    }

    /// Plain titles win the bare name over `V. N` or `(Male)/(Female)` variants.
    private static func disambiguationRank(_ title: String) -> Int {
        let range = NSRange(title.startIndex..., in: title)
        let hasVersion = versionRegex.firstMatch(in: title, range: range) != nil
        let hasSex = sexTagRegex.firstMatch(in: title, range: range) != nil
        if !hasVersion && !hasSex { return 0 }
        if hasSex && !hasVersion { return 1 }
        return 2
    }
}
