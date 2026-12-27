package com.noop.protocol

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * WHOOP 4.0 v24 @86 byte class: percent_like (77-100) / status (one of 23 seen status bytes) / unknown, under
 * drive pairs 11/6-11/11 (@81/@83 low nibbles). Version 24 only. Twin of Swift
 * Whoop4HistoricalV24HardwareTests (@86 byte class section).
 */
class Whoop4SpO2ByteClassTest {

    // Real on-wrist WHOOP 4.0 v24 record (HR 109): the frame the other WHOOP 4.0 tests use. @86 = 0.
    private val realV24Hex =
        "aa6400a12f18054c1c0a023ed0266a5037805418016d022b0234020000000000006b07ff00" +
        "85593c1f65cebed7b3e63eb85a5f3f000080401f65cebed7b3e63eb85a5f3f500264025d03" +
        "640229014009010c020c00000000000f0001c4020000000000008fdeb278"

    private fun bytes(s: String): ByteArray =
        ByteArray(s.length / 2) { ((s[it * 2].digitToInt(16) shl 4) or s[it * 2 + 1].digitToInt(16)).toByte() }

    private fun v24With(edits: Map<Int, Int>, version: Int = 24): ByteArray {
        val f = bytes(realV24Hex)
        f[5] = version.toByte()
        for ((k, v) in edits) f[k] = v.toByte()
        val length = (f[1].toInt() and 0xFF) or ((f[2].toInt() and 0xFF) shl 8)
        val crc = Crc.crc32(f.copyOfRange(4, length))
        for (i in 0 until 4) f[length + i] = ((crc shr (8 * i)) and 0xFF).toByte()
        return f
    }

    @Test
    fun realRecordZeroEmitsNoClass() {
        val p = decodeHistorical(bytes(realV24Hex), DeviceFamily.WHOOP4)
        assertNotNull(p)
        assertEquals(0, p!!["spo2_candidate_86"])
        assertNull(p["spo2_byte_class"])
        assertNull(p["spo2_status_bits"])
    }

    @Test
    fun classes() {
        data class Case(val d81: Int, val d83: Int, val v: Int, val cls: String, val bits: Int?)
        for (c in listOf(
            Case(0x0B, 0x06, 97, "percent_like", null),
            Case(0x0B, 0x0B, 77, "percent_like", null),
            Case(0x0B, 0x09, 100, "percent_like", null),
            Case(0x0B, 0x08, 0x20, "status", 0x20),
            Case(0x0B, 0x0A, 0xA8, "status", 0xA8),
            Case(0x0B, 0x07, 0x14, "status", 0x14),
            Case(0x0B, 0x08, 0x48, "unknown", null),
            Case(0x0B, 0x06, 0x05, "unknown", null),
            Case(0x0B, 0x06, 101, "unknown", null),
            Case(0x0B, 0x05, 97, "unknown", null),
            Case(0x0B, 0x0C, 0x20, "unknown", null),
            Case(0x0A, 0x06, 97, "unknown", null),
            Case(0x9B, 0x86, 97, "percent_like", null),
        )) {
            val p = decodeHistorical(v24With(mapOf(81 to c.d81, 83 to c.d83, 86 to c.v)), DeviceFamily.WHOOP4)
            assertNotNull(p)
            val tag = "${c.d81}/${c.d83} @86=${c.v}"
            assertEquals(tag, c.cls, p!!["spo2_byte_class"])
            assertEquals(tag, c.bits, p["spo2_status_bits"])
            assertEquals(tag, c.v, p["spo2_candidate_86"])
        }
    }

    @Test
    fun onlyOnV24() {
        for (version in listOf(12, 99)) {
            val p = decodeHistorical(v24With(mapOf(81 to 0x0B, 83 to 0x06, 86 to 97), version), DeviceFamily.WHOOP4)
            if (p != null) {
                assertNull("v$version", p["spo2_byte_class"])
                assertNull("v$version", p["spo2_status_bits"])
            }
        }
    }
}
