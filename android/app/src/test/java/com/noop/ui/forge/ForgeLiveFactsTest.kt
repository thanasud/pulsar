package com.noop.ui.forge

import com.noop.ble.LiveState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test

/** What a page that reads the link without its pulse is composed again for. */
class ForgeLiveFactsTest {
    private val link = LiveState(connected = true, bonded = true, heartRate = 61, rr = listOf(980), rrSeq = 4,
                                 rrRecent = listOf(990, 980), batteryPct = 71.0)

    @Test fun aBeatIsNoChange() {
        val next = link.copy(heartRate = 64, rr = listOf(940), rrSeq = 5, rrRecent = listOf(990, 980, 940))
        assertEquals(link.steady(), next.steady())
    }

    @Test fun everySlowerFactStillCounts() {
        assertNotEquals(link.steady(), link.copy(batteryPct = 70.0).steady())
        assertNotEquals(link.steady(), link.copy(connected = false).steady())
        assertNotEquals(link.steady(), link.copy(backfilling = true).steady())
        assertEquals(71.0, link.steady().batteryPct!!, 0.0)
    }
}
