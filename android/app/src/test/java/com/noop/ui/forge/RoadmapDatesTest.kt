package com.noop.ui.forge

import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.TimeZone

/** A roadmap day names a calendar day, so it must read the same in every time zone. Twin of
 *  `DayLabelTimeZoneTests.testRoadmapDate` (Swift). */
class RoadmapDatesTest {

    @Test fun aDayReadsTheSameInEveryTimeZone() {
        val saved = TimeZone.getDefault()
        try {
            for (zone in listOf("Pacific/Pago_Pago", "America/Los_Angeles", "UTC", "Pacific/Kiritimati")) {
                TimeZone.setDefault(TimeZone.getTimeZone(zone))
                val label = RoadmapDates.dayText("2026-08-25").orEmpty()
                assertTrue("$zone: got $label", label.contains("25") && !label.contains("24"))
            }
        } finally {
            TimeZone.setDefault(saved)
        }
    }

    @Test fun anUnreadableDayHasNoLabel() {
        assertNull(RoadmapDates.dayText(null))
        assertNull(RoadmapDates.dayText("soon"))
    }
}
