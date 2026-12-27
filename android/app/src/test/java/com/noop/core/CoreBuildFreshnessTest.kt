package com.noop.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The `build.freshness` answer as the core writes it (nil fields left out). */
class CoreBuildFreshnessTest {
    @Test
    fun `reads a testing build two weeks old`() {
        val r = CoreBuildFreshness.parse(
            """{"channel":"testing","day":"2026-12-01","ageDays":14,"stale":true,"releaseNewer":true}""")!!
        assertTrue(r.isTesting)
        assertEquals("2026-12-01", r.day)
        assertEquals(14, r.ageDays)
        assertTrue(r.stale)
        assertEquals(true, r.releaseNewer)
    }

    @Test
    fun `a stamp without a date leaves the fields out`() {
        val r = CoreBuildFreshness.parse("""{"stale":false}""")!!
        assertNull(r.channel)
        assertNull(r.ageDays)
        assertFalse(r.isTesting)
        assertNull(r.releaseNewer)
    }

    @Test
    fun `an error is no reading`() {
        assertNull(CoreBuildFreshness.parse("""{"error":"x"}"""))
        assertNull(CoreBuildFreshness.parse("not json"))
    }
}
