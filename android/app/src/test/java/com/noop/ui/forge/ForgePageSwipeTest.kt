package com.noop.ui.forge

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The same cases as the Swift `PageSwipeTests`. */
class ForgePageSwipeTest {
    @Test fun leftGoesOnAndRightGoesBackByOnePage() {
        assertEquals(1, pageAfterSwipe(0, 3, -80f, 5f))
        assertEquals(1, pageAfterSwipe(2, 3, 80f, 5f))
        assertEquals(1, pageAfterSwipe(0, 3, -2000f, 0f))
    }

    @Test fun noWrapAtTheEnds() {
        assertNull(pageAfterSwipe(0, 3, 80f, 0f))
        assertNull(pageAfterSwipe(2, 3, -80f, 0f))
    }

    @Test fun aShortOrSlantedDragIsNoPageTurn() {
        assertNull(pageAfterSwipe(1, 3, 49f, 0f))
        assertNull(pageAfterSwipe(1, 3, -80f, 60f))
        assertNull(pageAfterSwipe(1, 3, 10f, 300f))
    }
}
