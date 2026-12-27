package com.noop.protocol

import com.noop.data.PpgWaveformRow
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * #2019 follow-up: the absolute base is an i32, not a u32. Twin of the Swift `Whoop5PpgBaseSignTests`
 * against the same synthetic frames.
 */
class Whoop5PpgBaseSignTest {

    /**
     * Codes on both sides of zero, the signed 20-bit rails, and the limits of the four-byte container. The
     * last pair is outside the ADC domain on purpose: it shows the read is a plain i32, with no mask or clamp.
     */
    private val codes = listOf(
        378_307, 0, 524_287, -1, -24, -21_587, -98_433, -524_288, Int.MAX_VALUE, Int.MIN_VALUE,
    )

    @Test
    fun everyInjectedBaseComesBackSigned() {
        for (code in codes) assertEquals(code.toLong(), row(code).baseCode)
    }

    /**
     * Consecutive windows are one running sum, so a window that starts above zero and ends below it has to
     * land on the next window's base. An unsigned read puts that next base about 4.29 billion away.
     */
    @Test
    fun aWindowCrossingZeroMeetsTheNextBase() {
        val first = row(5_000)
        val absolute = ppgWaveformAbsolute(first.baseCode, first.samples)!!
        assertEquals(5_000L, absolute.first())
        assertEquals(row(-10_775).baseCode, absolute.last())
    }

    /** v26 is only observable on the row [extractHistoricalStreams] builds; see [Whoop5BurstIndexWidthTest]. */
    private fun row(base: Int): PpgWaveformRow =
        extractHistoricalStreams(
            listOf(v26Frame(base)),
            deviceClockRef = 1_780_917_232,
            wallClockRef = 1_780_917_232,
            family = DeviceFamily.WHOOP5,
        ).ppgWaveform.single()

    /** The captured v26 frame with the base bytes planted, sealed exactly as a strap seals one. */
    private fun v26Frame(base: Int): ByteArray {
        val f = bytes(V26_HEX)
        for (b in 0 until 4) f[23 + b] = ((base shr (8 * b)) and 0xFF).toByte()
        val payloadEnd = f.size - 4
        val c = Crc.crc32(f, 8, payloadEnd)
        for (b in 0 until 4) f[payloadEnd + b] = ((c shr (8 * b)) and 0xFF).toByte()
        return f
    }

    private fun bytes(s: String): ByteArray =
        ByteArray(s.length / 2) { ((Character.digit(s[it * 2], 16) shl 4) + Character.digit(s[it * 2 + 1], 16)).toByte() }

    private companion object {
        const val V26_HEX =
            "aa015000010035412f1a80ad418401f0a3266aae470100c3c5050068faccfa8dfb46fc8bfd4c" +
                "febafedafe6dff56ffd5fffbff37ff6afce5f9d7f8dffa5efc98fddbfe5afe84fe15ff5cff40" +
                "5fb33c50080101006cb67c17"
    }
}
