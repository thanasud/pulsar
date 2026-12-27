import Foundation

/// A coach model's family and version, read from its id, so "use the newest model" can move up within one family
/// and never across (owner decision 2026-12-21).
///
/// A family is what a wearer chose for its price and quality: a newer GPT Terra replaces Terra, a newer Sol replaces
/// Sol, but Terra never turns into Astra, and Sonnet never turns into Opus. Ids this cannot read (dated snapshots,
/// rolling aliases such as `gemini-pro-latest`, older Claude spellings, anything from a custom server) have no
/// family and are never moved.
public enum CoachModelFamily {
    struct Parsed: Equatable {
        let family: String
        let version: [Int]
    }

    /// The family of `id`, nil when it has none.
    public static func family(of id: String) -> String? { parse(id)?.family }

    /// The newest model in `ids` from the same family as `current`, when it is newer than `current`. Nil when
    /// `current` has no family or nothing newer is listed, so the caller keeps what it has.
    public static func newer(than current: String, in ids: [String]) -> String? {
        guard let mine = parse(current) else { return nil }
        let candidates = ids.compactMap { id in parse(id).map { (id, $0) } }
            .filter { $0.1.family == mine.family && mine.version.lexicographicallyPrecedes($0.1.version) }
        return candidates.max { $0.1.version.lexicographicallyPrecedes($1.1.version) }?.0
    }

    static func parse(_ raw: String) -> Parsed? {
        let id = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if id.hasPrefix("gpt-") {
            // `gpt-<major>[.<minor>][-<tier>]`: the tier is the family. A dated snapshot keeps its date in the tier
            // and so is a family of its own that nothing moves into or out of.
            guard let slug = ChatGPTSignIn.GPTSlug(id) else { return nil }
            return Parsed(family: "gpt-" + slug.tier, version: [slug.major, slug.minor])
        }
        if id.hasPrefix("claude-") {
            // `claude-<line>-<major>[-<minor>][-<yyyymmdd>]`. The older `claude-3-5-sonnet-latest` spelling has no
            // family here: it is a rolling alias already.
            let parts = id.dropFirst("claude-".count).split(separator: "-").map(String.init)
            guard let line = parts.first, ["opus", "sonnet", "haiku"].contains(line) else { return nil }
            let numbers = parts.dropFirst().map { Int($0) }
            guard !numbers.isEmpty, numbers.count <= 3, !numbers.contains(nil) else { return nil }
            var version = numbers.compactMap { $0 }
            // A trailing eight-digit date is a release of the same version, ordered after the undated name.
            let dated = (parts.last?.count ?? 0) == 8 && version.count >= 2
            let date = dated ? version.removeLast() : 0
            guard (1...2).contains(version.count) else { return nil }
            return Parsed(family: "claude-" + line, version: version + Array(repeating: 0, count: 2 - version.count) + [date])
        }
        if id.hasPrefix("gemini-") {
            // `gemini-<major>.<minor>-<line>`, e.g. `gemini-2.5-flash-lite`. The `-latest` aliases carry no version.
            let parts = id.dropFirst("gemini-".count).split(separator: "-", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            let numbers = parts[0].split(separator: ".").map { Int($0) }
            guard !numbers.isEmpty, numbers.count <= 2, !numbers.contains(nil) else { return nil }
            let version = numbers.compactMap { $0 }
            return Parsed(family: "gemini-" + parts[1], version: version + Array(repeating: 0, count: 2 - version.count))
        }
        return nil
    }
}
