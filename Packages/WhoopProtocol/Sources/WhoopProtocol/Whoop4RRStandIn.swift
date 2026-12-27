import Foundation

/// The placeholder a WHOOP 4.0 writes into a v24 record where it has no beat to report
/// (DX23876/noop#134, reported by @magnetarQ).
///
/// Measured by the reporter on one strap (firmware 41.17.6.0, 170,111 v24 records, 148,424 intervals): every
/// interval lay in [333 or 500, 2400] ms, and the interval sitting exactly on one of those three limits carried
/// bit 0 of the byte at frame offset 32 in 269 of 269 (333 ms), 11,915 of 11,918 (500 ms) and 572 of 572
/// (2400 ms) cases. During the strap's own sleep about one interval in ten was such a value, at a median heart
/// rate of 64 bpm, where 500 ms would be 120 bpm.
///
/// Both halves are required. The bit alone says nothing about the other intervals of the record, and the value
/// alone can be a beat: 500 ms is an ordinary interval at 120 bpm. Version 24 only; no other layout was measured.
public enum Whoop4RRStandIn {
    /// Frame offset of the byte whose bit 0 goes with a stand-in.
    public static let flagOffset = 32
    /// The three limits the strap writes, ascending.
    public static let valuesMs = [333, 500, 2400]

    /// Whether the interval is a stand-in, given the record's byte at `flagOffset` (nil when the record is too
    /// short to carry it: then nothing says the value is not a beat).
    public static func isStandIn(rrMs: Int, flagByte: Int?) -> Bool {
        guard let flagByte, flagByte & 1 == 1 else { return false }
        return valuesMs.contains(rrMs)
    }
}
