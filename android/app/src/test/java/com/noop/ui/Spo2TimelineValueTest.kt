package com.noop.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Twin of the SpO2 cases in Swift `DeepTimelineFacadeTests`. */
class Spo2TimelineValueTest {

    /** The two v24 words are the averages of the strap's capacitive wear sensor, not red and infrared light. */
    @Test
    fun whoop4WearSensorWordsAreLeftOut() {
        assertNull(spo2TimelineValue(red = 536, ir = 598))
        assertNull(spo2TimelineValue(red = 1000, ir = 500))
        assertNull(spo2TimelineValue(red = 97, ir = 1))
    }

    @Test
    fun aRingReadingIsDrawnAsItIs() {
        assertEquals(96.0, spo2TimelineValue(red = 96, ir = 0)!!, 0.0)
        assertEquals(81.0, spo2TimelineValue(red = 81, ir = 0)!!, 0.0)
    }

    @Test
    fun implausibleRingRowsAreLeftOut() {
        assertNull(spo2TimelineValue(red = 11_709_098, ir = 0))
        assertNull(spo2TimelineValue(red = -1016, ir = 0))
        assertNull(spo2TimelineValue(red = 0, ir = 0))
    }
}
