package com.noop.protocol

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/** DX23876/noop#134. Twin of Swift `Whoop4RRStandInTests`; synthetic frames only. */
class Whoop4RrStandInTest {
    private fun frame(version: Int = 24, rr: List<Int>, flag: Int): ByteArray {
        val hex = "aa5a008e2f18000000000000f153650000000000003f0152030000000000000000dc053075" +
            "000000cdcc4c3dcdcccc3d5a657e3f00000040cdcc4c3dcdcccc3d5a657e3f504668428403" +
            "200364006400b80bb80b000000000000c25c1a88"
        val f = ByteArray(hex.length / 2) { hex.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
        f[5] = version.toByte()
        f[22] = rr.size.toByte()
        for (i in 0 until 4) {
            val v = rr.getOrElse(i) { 0 }
            f[23 + 2 * i] = (v and 0xFF).toByte()
            f[24 + 2 * i] = (v shr 8).toByte()
        }
        f[32] = flag.toByte()
        val length = (f[1].toInt() and 0xFF) or ((f[2].toInt() and 0xFF) shl 8)
        val crc = Crc.crc32(f.copyOfRange(4, length))
        for (k in 0 until 4) f[length + k] = ((crc shr (8 * k)) and 0xFF).toByte()
        return f
    }

    @Test
    fun eachStandInIsLeftOutOfTheBeats() {
        for (value in listOf(333, 500, 2400)) {
            val p = decodeHistorical(frame(rr = listOf(850, value, 900), flag = 1), DeviceFamily.WHOOP4)
            assertNotNull(p)
            assertEquals(listOf(850, 900), p!!["rr_intervals"])
            assertEquals(listOf(850, value, 900), p["rr_as_read"])
        }
    }

    @Test
    fun theSameValuesWithoutTheBitAreBeats() {
        for (flag in listOf(0x00, 0xFE)) {
            val p = decodeHistorical(frame(rr = listOf(333, 500, 2400), flag = flag), DeviceFamily.WHOOP4)!!
            assertEquals(listOf(333, 500, 2400), p["rr_intervals"])
            assertNull(p["rr_as_read"])
        }
    }

    @Test
    fun otherVersionsAndOtherIntervalsStay() {
        for (version in listOf(5, 7, 9, 12, 40)) {
            val p = decodeHistorical(frame(version, listOf(333, 500, 2400), flag = 1), DeviceFamily.WHOOP4)!!
            assertEquals("v$version", listOf(333, 500, 2400), p["rr_intervals"])
        }
        val near = decodeHistorical(frame(rr = listOf(334, 499, 501, 2399), flag = 0xFF), DeviceFamily.WHOOP4)!!
        assertEquals(listOf(334, 499, 501, 2399), near["rr_intervals"])
    }
}
