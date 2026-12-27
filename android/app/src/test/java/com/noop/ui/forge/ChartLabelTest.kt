package com.noop.ui.forge

import org.junit.Assert.assertEquals
import org.junit.Test

/** A label at a chart's right edge moves left instead of asking for negative room (the forecast page closed on it). */
class ChartLabelTest {
    @Test fun aLabelInsideStaysWhereItIs() = assertEquals(40f, chartLabelStart(40f, 60f, 400f))

    @Test fun aLabelAtOrPastTheEdgeMovesInside() {
        assertEquals(340f, chartLabelStart(390f, 60f, 400f))
        assertEquals(340f, chartLabelStart(405f, 60f, 400f))
    }

    @Test fun aLabelWiderThanTheChartStartsAtItsLeft() = assertEquals(0f, chartLabelStart(10f, 500f, 400f))
}
