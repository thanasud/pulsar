package com.noop.widget

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** A tapped widget opens the page the iPhone's link of the same widget opens. */
class WidgetPageTest {
    @Test fun aPathLeadsBackToItsPage() {
        WidgetPage.entries.forEach { assertEquals(it, WidgetPage.of(it.path)) }
        assertEquals(WidgetPage.entries.size, WidgetPage.entries.map { it.path }.toSet().size)
        assertNull(WidgetPage.of("somewhere"))
        assertNull(WidgetPage.of(null))
    }

    @Test fun theFitnessWidgetsOpenThePagesOfTheIPhone() {
        val paths = FitnessWidgets.Kind.entries.associate { it.name to it.page.path }
        assertEquals("sleep", paths["Sleep"])
        assertEquals("metric/hrv", paths["Hrv"])
        assertEquals("metric/rhr", paths["RestingHr"])
        assertEquals("metric/recovery", paths["ChargeWeek"])
        assertEquals("trainingLoad", paths["EffortWeek"])
        assertEquals("metric/steps", paths["Steps"])
        assertEquals("weight", paths["Weight"])
        assertEquals("workouts", paths["Workouts"])
        assertEquals("workouts", paths["Consistency"])
        assertEquals("health", paths["Vitals"])
    }
}
