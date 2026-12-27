import Foundation

/// The rule by which a sideways swipe turns a page beside a page picker (the Training tab's Workouts, Analysis and
/// History). Pure, so it is tested without a screen; Android's twin is `pageAfterSwipe` in `ForgePageSwipe.kt`.
public enum PageSwipe {
    /// How far a finger has to travel sideways, in points, before it means another page.
    public static let distance: Double = 50
    /// How much more sideways than up or down it has to go, so a slanted scroll stays a scroll.
    public static let sideways: Double = 1.5

    /// The page a finished drag of `dx`, `dy` points asks for: one page on or back, never two and never around the
    /// end. Nil when the drag was no page turn or there is no page that way.
    public static func target(page: Int, count: Int, dx: Double, dy: Double) -> Int? {
        guard abs(dx) >= distance, abs(dx) >= abs(dy) * sideways else { return nil }
        // Dragging to the left brings the page on the right.
        let next = dx < 0 ? page + 1 : page - 1
        return (0..<count).contains(next) ? next : nil
    }
}
