package com.noop.protocol

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Event 32 on a WHOOP 4.0, the wear detector's report. Twin of Swift WearDetectEventTests (same frames). */
class WearDetectEventTest {
    private val wearOff = "aa3000f93001200080e14e6800002000010311050230000503040a00010228065a00000000002c01201c00000000803ea844aa5f"
    private val wearOn = "aa3000f93001200080e14e6800002000030214280902010503040a00000228065a00000000000500000000000000003f53150feb"   // 3 -> 2, reason 20, touch
    private val periodic = "aa3000f93001200080e14e680000200003030000001000050304000001000000000000000000201c4038000000000000a3c62ec4"
    private val declares16 = "aa3000f93001200080e14e6800001000010311050230000503040a00010228065a00000000002c01201c00000000803e4d6e7031"
    private val event288 = "aa3000f93001200180e14e6800002000010311050230000503040a00010228065a00000000002c01201c00000000803e09d4bdb7"
    private val nanStab = "aa3000f93001200080e14e6800002000010311050230000503040a00010228065a00000000002c01201c00000000c07fab7a08ae"
    private val shortBody = "aa2400fa3001200080e14e68000020000000000000000000000000000000000000000000290d6ae4"
    private val keys = listOf("wear_state_from", "wear_state_to", "wear_off_body", "wear_reason", "wear_ir_near_x16",
        "wear_ir_ratio_x4", "wear_ambient_x16", "wear_cap_touch", "wear_state_count")

    private fun bytes(s: String): ByteArray =
        ByteArray(s.length / 2) { ((s[it * 2].digitToInt(16) shl 4) or s[it * 2 + 1].digitToInt(16)).toByte() }

    @Test
    fun wearOffReportDecodes() {
        val f = Framing.parseFrame(bytes(wearOff), DeviceFamily.WHOOP4)
        assertTrue(f.ok)
        val expected = listOf(1, 3, 1, 17, 5, 2, 48, 0, 300)
        for ((k, v) in keys.zip(expected)) assertEquals(k, v, f.parsed[k])
    }

    @Test
    fun wearOnReportIsNotOffBody() {
        val p = Framing.parseFrame(bytes(wearOn), DeviceFamily.WHOOP4).parsed
        assertEquals(2, p["wear_state_to"]); assertEquals(0, p["wear_off_body"]); assertEquals(1, p["wear_cap_touch"])
    }

    @Test
    fun periodicOffBodyReport() {
        val p = Framing.parseFrame(bytes(periodic), DeviceFamily.WHOOP4).parsed
        assertEquals(3, p["wear_state_from"]); assertEquals(3, p["wear_state_to"])
        assertEquals(1, p["wear_off_body"]); assertEquals(0, p["wear_reason"]); assertEquals(7200, p["wear_state_count"])
    }

    @Test
    fun malformedFramesDecodeNoField() {
        for (hex in listOf(declares16, event288, nanStab, shortBody)) {
            val f = Framing.parseFrame(bytes(hex), DeviceFamily.WHOOP4)
            assertTrue(f.ok)
            for (k in keys) assertNull(k, f.parsed[k])
        }
    }
}
