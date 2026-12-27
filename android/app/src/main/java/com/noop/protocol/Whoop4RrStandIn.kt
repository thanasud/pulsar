package com.noop.protocol

/**
 * The placeholder a WHOOP 4.0 writes into a v24 record where it has no beat to report (DX23876/noop#134):
 * exactly 333, 500 or 2400 ms while bit 0 of the byte at frame offset 32 is set. Both halves are required, and
 * version 24 only. Twin of Swift `Whoop4RRStandIn`, which carries the evidence.
 */
internal object Whoop4RrStandIn {
    const val FLAG_OFFSET = 32
    val VALUES_MS = setOf(333, 500, 2400)

    /** [flagByte] is null when the record is too short to carry it: then nothing says the value is not a beat. */
    fun isStandIn(rrMs: Int, flagByte: Int?): Boolean =
        flagByte != null && (flagByte and 1) == 1 && rrMs in VALUES_MS
}
