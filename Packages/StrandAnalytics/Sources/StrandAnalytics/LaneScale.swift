import Foundation

/// The four-part scale a training lane is drawn on (less, usual, more, much more), and where its dot stands. One place
/// for both phones: the iPhone and the Mac draw it from here, Android receives it with the lane.
/// Analysis migration required: no.
public enum LaneScale {
    public static let bands: [RelativeLoadBand] = [.below, .usual, .higher, .muchHigher]
    /// Each part's share of the width. Close to equal, so each part has room for its word under it.
    public static let segmentWidths: [Double] = [0.24, 0.28, 0.22, 0.26]

    /// The dot from 0 to 1 along the whole scale, inside the part `band` names. The part spans its own edges on the
    /// ratio axis, the lane's personal ones when it has them; a ratio past the part (a capped lane, whose band stops at
    /// "more") stands at the part's end instead of in the next one.
    public static func position(ratio: Double?, thresholds: LaneThresholds?, band: RelativeLoadBand?) -> Double? {
        guard let ratio, ratio.isFinite, let band, let index = bands.firstIndex(of: band) else { return nil }
        let edges = thresholds ?? LaneEngine.provisionalThresholds
        // "Much more" has no upper edge; a third past its start fills the part.
        let bounds = [0, edges.below, edges.above, edges.wellAbove, edges.wellAbove * 1.3]
        let low = bounds[index], high = bounds[index + 1]
        let share = high > low ? min(max((ratio - low) / (high - low), 0), 1) : 0
        return segmentWidths.prefix(index).reduce(0, +) + segmentWidths[index] * share
    }
}
