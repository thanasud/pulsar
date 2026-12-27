package com.noop.core

import org.junit.Assert.assertEquals
import org.junit.Test

/** What [StudioText] shows when the core cannot answer: the English text with its values, never a raw place. */
class StudioTextFallbackTest {
    @Test fun placesAreFilledInOrder() {
        assertEquals("1 min ago", StudioText.filled("%lld min ago", arrayOf(1L)))
        assertEquals("HRV is 4 ms better", StudioText.filled("%@ is %@ better", arrayOf("HRV", "4 ms")))
    }

    @Test fun numberedPlacesTakeTheirOwnValue() =
        assertEquals("b then a", StudioText.filled("%2\$@ then %1\$@", arrayOf("a", "b")))

    @Test fun decimalsAndPercentSigns() =
        assertEquals("RPE 7.5, 80%", StudioText.filled("RPE %.1f, %lld%%", arrayOf(7.5, 80)))

    @Test fun aMissingValueKeepsItsPlace() = assertEquals("%@ days", StudioText.filled("%@ days", emptyArray()))
}
