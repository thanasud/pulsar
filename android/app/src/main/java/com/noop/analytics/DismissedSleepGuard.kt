package com.noop.analytics

/**
 * The pure logic behind a DELETED sleep night's durable tombstone (#65/#33), the Kotlin twin of Swift's
 * `DismissedSleepSpans`.
 *
 * Deleting a DETECTED sleep must suppress its re-detection so the night does not silently come back on the
 * next analyze pass, WITH an undo. Android stores the tombstones in the `dismissedSleep` Room table under
 * the deleted row's OWN `deviceId`; this object owns everything about the read/guard that has no DB I/O,
 * so it runs on the JVM with no Room and stays in lockstep with the Swift twin.
 *
 * HAZARD 1 (#65 3A): the tombstone is written under `session.deviceId` ("my-whoop" for an IMPORTED night,
 * "my-whoop-noop" for a computed one), but the engine guard used to read ONLY the computed id, so a deleted
 * IMPORTED night's tombstone was never consulted and a raw re-detection resurrected it as a computed twin.
 * The fix is the UNION read ([WhoopRepository.dismissedSleeps] reads both ids); this object's overlap test
 * then works whatever id the tombstone was written under.
 */
object DismissedSleepGuard {
    /** Whether deleting a night writes a suppression tombstone (#65). A DETECTED night is tombstoned so
     *  the recompute does not regenerate it. A user-created/edited (`userEdited`) night (a hand-corrected
     *  night or a manually-added nap) is deleted WITHOUT a tombstone: it is never re-detected, so
     *  suppressing its window would needlessly block a real future night overlapping it. */
    fun writesTombstoneOnDelete(userEdited: Boolean): Boolean = !userEdited
}
