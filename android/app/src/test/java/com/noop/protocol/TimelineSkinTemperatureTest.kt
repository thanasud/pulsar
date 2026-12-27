package com.noop.protocol

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class TimelineSkinTemperatureTest {
    @Test fun excludesLegacyCountsBeforeAveraging() {
        val degrees = listOf(826, 330, 1290, 340).mapNotNull { timelineSkinTemperature(it, DeviceFamily.WHOOP4) }
        assertEquals(listOf(33.0, 34.0), degrees)
        assertEquals(33.5, degrees.average(), 0.0)
        assertNull(timelineSkinTemperature(509, DeviceFamily.WHOOP4))
    }

    @Test fun includesBothEndpointsOnlyOnTheDecidegreePath() {
        val family = DeviceFamily.WHOOP4
        assertNull(timelineSkinTemperature(199, family))
        assertEquals(20.0, timelineSkinTemperature(200, family)!!, 0.0)
        assertEquals(45.0, timelineSkinTemperature(450, family)!!, 0.0)
        assertNull(timelineSkinTemperature(451, family))
        assertEquals(33.5, timelineSkinTemperature(3350, DeviceFamily.WHOOP5)!!, 0.0)
    }

    /** A bucket of nothing but legacy counts draws nothing, rather than a point at 50–200 °C. */
    @Test fun aBucketOfOnlyLegacyCountsIsEmpty() {
        val legacy = listOf(509, 760, 1290, 1600, 2047)
        assertEquals(emptyList<Double>(), legacy.mapNotNull { timelineSkinTemperature(it, DeviceFamily.WHOOP4) })
    }

    /** The band is a WHOOP 4.0 rule only: a 5/MG centidegree value, which is always far above 450, keeps its scale. */
    @Test fun aWhoop5ValueIsNeverFilteredByTheWhoop4Band() {
        for (raw in listOf(150, 2000, 3350, 4100)) {
            assertEquals(raw / 100.0, timelineSkinTemperature(raw, DeviceFamily.WHOOP5)!!, 0.0)
        }
    }
}
