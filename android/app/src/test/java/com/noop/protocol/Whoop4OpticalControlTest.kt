package com.noop.protocol

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * WHOOP 4.0 v24 @79 (#87): bits 0-3 the optical preset of the next R11 frame, bit 4 / bit 6 slot-1 lane A / B
 * clipped high, the whole byte raw. Version 24 only. Twin of Swift Whoop4HistoricalV24HardwareTests (optical
 * control byte section).
 */
class Whoop4OpticalControlTest {

    // Real on-wrist WHOOP 4.0 v24 record (HR 109): the frame the other WHOOP 4.0 tests use. @79 = 0x09.
    private val realV24Hex =
        "aa6400a12f18054c1c0a023ed0266a5037805418016d022b0234020000000000006b07ff00" +
        "85593c1f65cebed7b3e63eb85a5f3f000080401f65cebed7b3e63eb85a5f3f500264025d03" +
        "640229014009010c020c00000000000f0001c4020000000000008fdeb278"

    private fun bytes(s: String): ByteArray =
        ByteArray(s.length / 2) { ((s[it * 2].digitToInt(16) shl 4) or s[it * 2 + 1].digitToInt(16)).toByte() }

    private fun repairCrc32(frame: ByteArray) {
        val length = (frame[1].toInt() and 0xFF) or ((frame[2].toInt() and 0xFF) shl 8)
        val crc = Crc.crc32(frame.copyOfRange(4, length))
        for (i in 0 until 4) frame[length + i] = ((crc shr (8 * i)) and 0xFF).toByte()
    }

    @Test
    fun realRecordIsPreset9Unclipped() {
        val p = decodeHistorical(bytes(realV24Hex), DeviceFamily.WHOOP4)
        assertNotNull(p)
        assertEquals(9, p!!["optical_preset_next"])
        assertEquals(0, p["optical_clip_a"])
        assertEquals(0, p["optical_clip_b"])
        assertEquals(0x09, p["optical_ctl_79"])
    }

    @Test
    fun bitsSplit() {
        // Bits 5/7 are not interpreted: 0xA6 clears both clip flags and leaves preset 6.
        for ((byte, expected) in listOf(
            0x5B to Triple(11, 1, 1), 0x13 to Triple(3, 1, 0), 0x48 to Triple(8, 0, 1), 0xA6 to Triple(6, 0, 0),
        )) {
            val frame = bytes(realV24Hex)
            frame[79] = byte.toByte()
            repairCrc32(frame)
            val p = decodeHistorical(frame, DeviceFamily.WHOOP4)
            assertNotNull(p)
            val tag = "byte 0x${byte.toString(16)}"
            assertEquals(tag, expected.first, p!!["optical_preset_next"])
            assertEquals(tag, expected.second, p["optical_clip_a"])
            assertEquals(tag, expected.third, p["optical_clip_b"])
            assertEquals(tag, byte, p["optical_ctl_79"])
        }
    }

    @Test
    fun onlyVersion24EmitsIt() {
        for (version in listOf(12, 99)) {
            val frame = bytes(realV24Hex)
            frame[5] = version.toByte()
            frame[79] = 0x5B
            repairCrc32(frame)
            val p = decodeHistorical(frame, DeviceFamily.WHOOP4)
            assertNotNull("v$version still decodes", p)
            assertEquals(109, p!!["heart_rate"])
            for (key in listOf("optical_preset_next", "optical_clip_a", "optical_clip_b", "optical_ctl_79")) {
                assertNull("v$version $key", p[key])
            }
        }
    }
}
