package com.noop.protocol

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * WHOOP 4.0 **v25** (issue #30, DX23876/noop_forge#87): one of a burst of 40 optical windows the strap writes beside
 * its per-second v24 records. Three REAL records (faklei, App 1.92, 2026-06-11), 84 bytes each. NOOP read
 * @73/75/77 as a gravity vector until 2026-12-24. Mirrors the Swift Whoop4HistoricalV25Tests.
 */
class Whoop4HistoricalV25Test {
    private fun bytes(s: String): ByteArray =
        ByteArray(s.length / 2) { ((s[it * 2].digitToInt(16) shl 4) or s[it * 2 + 1].digitToInt(16)).toByte() }

    private val records = listOf(
        "aa50000c2f1900006800007dff2a6a20430900433103007e026502ba026c022eff70f996f879fad6fd8300d6017e0267027201be00290258030e05c507f00c030ead11cb15791500d2553c9003000000d6393716",
        "aa50000c2f1900016800007eff2a6a283e0900a0ad03007a0e880698018bfff5fb61eee9f2a7fa2bfe1af5fdf618fdf0f9c2fb0804510a14046a004dffd0ff6dfdddfd670183014e071a3f9003000000587bbabf",
        "aa50000c2f1900026800007fff2a6a38390900729103003608a2fd0104850d4f1bd21aa60f080d850edb116b0f160b7d063f06ab04d5041704a4045f04f003f5ffd7ff7efe73ffa8b2333e9003010000fa54e5e9",
    ).map { bytes(it) }

    @Test fun v25DecodesAnOpticalWindow() {
        val p = decodeHistorical(records[0], DeviceFamily.WHOOP4)!!
        assertEquals(25, p["hist_version"])
        // Long, not Int: `unix` is an unsigned u32 carried in the unsigned domain so a post-2038
        // value cannot go negative on Kotlin's 32-bit Int (see `histU32`).
        assertEquals(1_781_202_813L, p["unix"])
        assertEquals(17_184, p["subseconds"])
        assertEquals(9, p["burst_index"])
        assertEquals(0.0130506, p["motion_intensity"] as Double, 1e-6)
        @Suppress("UNCHECKED_CAST")
        val samples = ppgWaveformAbsolute(p["ppg_base_code"] as Long, p["ppg_waveform"] as List<Int>)!!
        assertEquals(25, samples.size)
        assertEquals(209_219L, samples.first())
        assertEquals(235_637L, samples.last())
    }

    /** `gravity_x` was the exponent half of `motion_intensity`, so it read 0.94-0.99 whatever the wrist did. */
    @Test fun theOldGravityWasAFloatAndAControlWord() {
        for (rec in records) {
            val p = decodeHistorical(rec, DeviceFamily.WHOOP4)!!
            for (axis in listOf("gravity_x", "gravity_y", "gravity_z")) assertFalse(p.containsKey(axis))
            val half = (rec[73].toInt() and 0xFF) or ((rec[74].toInt() and 0xFF) shl 8)
            assertEquals((p["motion_intensity"] as Double).toFloat().toRawBits() ushr 16, half)
        }
    }

    /** A real record with bytes changed and its CRC32 made right again. */
    private fun edited(rec: ByteArray, changes: Map<Int, Int>): ByteArray {
        val out = rec.copyOf()
        for ((offset, value) in changes) out[offset] = value.toByte()
        val c = Crc.crc32(out, 4, out.size - 4)
        for (i in 0 until 4) out[out.size - 4 + i] = ((c shr (8 * i)) and 0xFF).toByte()
        return out
    }

    /** The control word can change inside a burst and either flag byte can be set (the old z of 0, 1 and 256). */
    @Test fun theControlWordAndFlagsNeverTouchTheWindow() {
        val plain = decodeHistorical(records[0], DeviceFamily.WHOOP4)
        for (b in listOf(listOf(0xB0, 0x0B, 0, 0), listOf(0xB0, 0x2B, 1, 0), listOf(0xF0, 0xAB, 0, 1))) {
            val rec = edited(records[0], mapOf(75 to b[0], 76 to b[1], 77 to b[2], 78 to b[3]))
            assertEquals(plain, decodeHistorical(rec, DeviceFamily.WHOOP4))
            assertTrue(rejectedHistoricalRecords(listOf(rec), DeviceFamily.WHOOP4).isEmpty())
        }
    }

    /** Both records of one second, v25 first: the only gravity is the v24 record's own. */
    @Test fun aV25RecordAheadOfItsV24AddsNoGravity() {
        val v24 = bytes("aa6400a12f18054c1c0a023ed0266a5037805418016d022b0234020000000000006b07ff0085593c1f65cebed7b3e63eb85a5f3f000080401f65cebed7b3e63eb85a5f3f500264025d03640229014009010c020c00000000000f0001c4020000000000008fdeb278")
        val v25 = edited(records[0], (11 until 17).associateWith { v24[it].toInt() })
        val streams = extractHistoricalStreams(listOf(v25, v24), deviceClockRef = 0, wallClockRef = 0)
        val own = extractHistoricalStreams(listOf(v24), deviceClockRef = 0, wallClockRef = 0)
        assertEquals(1, own.gravity.size)
        assertEquals(own.gravity, streams.gravity)
        assertEquals(own.hr, streams.hr)
        assertEquals(own.gravity.map { it.ts }, streams.ppgWaveform.map { it.ts })
    }

    /** Records are 0.96 s apart, so two can start in one second. Both are decoded; the table's key keeps one. */
    @Test fun twoWindowsOfOneSecondAreBothDecoded() {
        val first = edited(records[0], mapOf(15 to 0x10, 16 to 0x00))
        val second = edited(records[1], mapOf(11 to first[11].toInt(), 15 to 0x20, 16 to 0x7B))
        val windows = extractHistoricalStreams(listOf(first, second), deviceClockRef = 0, wallClockRef = 0).ppgWaveform
        assertEquals(listOf(1_781_202_813L, 1_781_202_813L), windows.map { it.ts })
        assertEquals(listOf(209_219L, 241_056L), windows.map { it.baseCode })
    }

    /** An intact window is banked, so the archive keeps no second copy; a broken record is still archived. */
    @Test fun anIntactRecordIsNotArchivedAndABrokenOneIs() {
        assertTrue(rejectedHistoricalRecords(records, DeviceFamily.WHOOP4).isEmpty())
        val broken = records[0].copyOf().also { it[30] = (it[30].toInt() xor 0xFF).toByte() }
        assertEquals(1, rejectedHistoricalRecords(listOf(broken), DeviceFamily.WHOOP4).size)
    }

    /** Banked with its base, and nothing else: no motion for the sleep stager, no heart rate (#194). */
    @Test fun v25BanksItsWindowAndNoMotionOrHeartRate() {
        val ref = decodeHistorical(records[0], DeviceFamily.WHOOP4)!!["unix"] as Long
        val streams = extractHistoricalStreams(records, deviceClockRef = ref.toInt(), wallClockRef = ref.toInt())
        assertEquals(listOf(ref, ref + 1, ref + 2), streams.ppgWaveform.map { it.ts })
        assertEquals(listOf(209_219L, 241_056L, 233_842L), streams.ppgWaveform.map { it.baseCode })
        assertEquals(listOf(9, 9, 9), streams.ppgWaveform.map { it.burstIndex })
        assertTrue(streams.gravity.isEmpty())
        assertTrue(streams.hr.isEmpty())
        assertTrue(streams.ppgHr.isEmpty())
    }
}
