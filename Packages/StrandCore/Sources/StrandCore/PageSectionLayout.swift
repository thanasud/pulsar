import Foundation

/// A page the wearer arranges by holding a card (memory coach plan 2026-12-12, package 9; Training since #96): which
/// sections show and in what order. The page's head is not a section and stays on top: the night and its score on
/// Sleep, the start button and page switch on Training, nothing on Health, whose vitals are a section of their own.
public enum ArrangeablePage: String, CaseIterable, Sendable {
    case sleep, training, health

    /// The sections in their default order, by the names both phones store.
    public var sections: [String] {
        switch self {
        // The week strip and the stages chart under the head (arrangeable since 2026-12-18), the night card with
        // naps, the night in detail with its figures, tonight, the weeks.
        case .sleep: return ["stages", "week", "night", "details", "tonight", "history"]
        // Today's advice, the plans, routines and exercises, the muscle map, the body, the week.
        case .training: return ["advice", "plans", "library", "muscles", "body", "week"]
        // The vitals with their tiles, the cycle, the long term, the areas.
        case .health: return ["vitals", "cycle", "longTerm", "areas"]
        }
    }

    /// Where both phones keep the two lists; Training keeps the keys it had since #96, so an arrangement survives.
    public var orderKey: String {
        self == .training ? "forge.training.sectionOrder" : "forge.\(rawValue).sectionOrder"
    }
    public var hiddenKey: String {
        self == .training ? "forge.training.hiddenSections" : "forge.\(rawValue).hiddenSections"
    }

    /// Set once the wearer has seen (or used) the one hint that cards can be held on every page.
    public static let hintSeenKey = "pages.arrange.hintSeen"
}

/// The wearer's arrangement of one page, kept per install as two string lists (never in the backup, like every
/// layout preference). Both phones read them back through `resolve`, so a layout reads the same on iOS and Android.
public struct PageSectionLayout: Equatable, Sendable {
    public let page: ArrangeablePage
    public private(set) var order: [String]
    public private(set) var hidden: Set<String>

    public static func standard(_ page: ArrangeablePage) -> PageSectionLayout {
        PageSectionLayout(page: page, order: page.sections, hidden: [])
    }

    /// The sections to draw, in order.
    public var visible: [String] { order.filter { !hidden.contains($0) } }
    /// The hidden sections, in their place in the order, to be brought back.
    public var hiddenInOrder: [String] { order.filter { hidden.contains($0) } }
    public var isDefault: Bool { self == .standard(page) }

    public func isVisible(_ section: String) -> Bool { !hidden.contains(section) }

    /// What to store: the order as names, and the hidden names in that order.
    public var storedOrder: [String] { order }
    public var storedHidden: [String] { hiddenInOrder }

    /// Reads a stored layout back. Unknown or doubled names are dropped. A section the stored order lacks (one added
    /// after the wearer arranged) goes right after the section that precedes it in the default order, or first when
    /// none does; it shows, since the wearer never chose to hide it.
    public static func resolve(_ page: ArrangeablePage, order: [String]?, hidden: [String]?) -> PageSectionLayout {
        let known = Set(page.sections)
        var seen = Set<String>()
        var result = (order ?? []).filter { known.contains($0) && seen.insert($0).inserted }
        for (index, section) in page.sections.enumerated() where !seen.contains(section) {
            let before = page.sections[..<index].reversed().first { seen.contains($0) }
            let at = before.flatMap { result.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
            result.insert(section, at: at)
            seen.insert(section)
        }
        let hiding = Set((hidden ?? []).filter(known.contains))
        // A page with nothing shown has nothing to hold; such a stored layout (from before the rule) shows everything.
        return PageSectionLayout(page: page, order: result, hidden: hiding.count == known.count ? [] : hiding)
    }

    /// Moves sections as a list's drag does: `offsets` are the rows taken, `destination` the row they land before.
    public mutating func move(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        let moving = offsets.sorted().filter { order.indices.contains($0) }.map { order[$0] }
        let landing = destination - offsets.filter { $0 < destination }.count
        var rest = order.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
        rest.insert(contentsOf: moving, at: min(max(landing, 0), rest.count))
        order = rest
    }

    /// Moves `section` so it stands where `target` stood among the visible sections (a card dropped on another).
    public mutating func move(_ section: String, onto target: String) {
        guard section != target, let from = order.firstIndex(of: section), let to = order.firstIndex(of: target) else {
            return
        }
        order.remove(at: from)
        order.insert(section, at: to)
    }

    /// One place earlier or later among the visible sections (the accessibility actions and the arrows).
    public mutating func moveEarlier(_ section: String) { step(section, by: -1) }
    public mutating func moveLater(_ section: String) { step(section, by: 1) }

    private mutating func step(_ section: String, by delta: Int) {
        let shown = visible
        guard let i = shown.firstIndex(of: section), shown.indices.contains(i + delta) else { return }
        move(section, onto: shown[i + delta])
    }

    /// Hides or shows `section`. The last shown section stays: a page needs one to hold.
    public mutating func setHidden(_ section: String, _ isHidden: Bool) {
        guard page.sections.contains(section) else { return }
        if isHidden {
            guard visible != [section] else { return }
            hidden.insert(section)
        } else {
            hidden.remove(section)
        }
    }
}
