import Foundation

/// The lock state a WHOOP 5.0/MG strap reports in its GET_HELLO (145) reply when asked for revision 3.
///
/// Firmware 50.43 and later can hold back the stored history (and on some straps live data) from
/// independent apps. The version alone does not say whether a strap is held back: a strap flashed with a
/// lock bypass reports a stock-looking version, and a locked strap can be unlocked again. The strap itself
/// says it: the revision-3 hello carries an error byte whose bits mark the state, and a counter of the
/// seconds its current entitlement has left.
///
/// Facts re-derived from the public Strap Lab flasher (codeberg.org/straplab/straplab, `strap_protocol.py`,
/// read 2026-12-19), not from any vendor code. In its body numbering the revision is at 0, the error byte at
/// 103 and the counter (u32, little endian) at 107; NOOP's `pay` starts two bytes earlier (`resp_seq` and
/// `result`), which the serial at `pay[16]` (body 14) and the version at `pay[93]` (body 91) confirm.
/// Unvalidated on a NOOP capture until a strap log shows it: until then the state is logged and shown, and
/// nothing gates on it.
public struct HelloLockState: Equatable, Sendable {
    public enum State: String, Sendable {
        case locked, unlocked
        /// The strap could not read its own lock state in time (bit 0x80).
        case notInitialised = "not_initialised"
    }

    public let state: State
    /// Seconds of entitlement left; nil when the reply is too short to carry it.
    public let counterSeconds: UInt32?

    /// The hello revision that carries the lock fields.
    public static let revision: UInt8 = 3
    /// `pay` offsets (body offset + 2).
    static let revisionIndex = 2
    static let errorIndex = 105
    static let counterIndex = 109

    /// Decodes the lock state from a GET_HELLO reply payload (`pay[0]` = `resp_seq`), or nil when the reply
    /// is not a revision-3 hello. A revision-1 reply carries the same error byte but its bits are not known
    /// to mean the lock, so it is read as nothing.
    public static func decode(payload pay: [UInt8]) -> HelloLockState? {
        guard pay.count > errorIndex, pay[revisionIndex] == revision else { return nil }
        let error = pay[errorIndex]
        let state: State = (error & 0x80) != 0 ? .notInitialised : (error & 0x40) != 0 ? .locked : .unlocked
        var counter: UInt32?
        if pay.count >= counterIndex + 4 {
            counter = UInt32(pay[counterIndex]) | (UInt32(pay[counterIndex + 1]) << 8)
                | (UInt32(pay[counterIndex + 2]) << 16) | (UInt32(pay[counterIndex + 3]) << 24)
        }
        return HelloLockState(state: state, counterSeconds: counter)
    }
}
