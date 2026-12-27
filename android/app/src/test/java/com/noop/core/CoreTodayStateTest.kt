package com.noop.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * `today.stateLine` answers in the shape `CoreTodayState.Out` encodes (NoopCoreJNI `LifeEventsCoreTests` pins the words
 * and the resolver). An ordinary day is an empty object, a broken answer no line.
 */
class CoreTodayStateTest {
    @Test fun aLineIsReadAsIs() {
        assertEquals("Welcome back.", CoreTodayState.parse("""{"line":"Welcome back."}"""))
        assertEquals("Resting while you're ill. Forge keeps today light.\nRecovery · Last night · 16 Dec",
                     CoreTodayState.parse("""{"line":"Resting while you're ill. Forge keeps today light.\nRecovery · Last night · 16 Dec"}"""))
    }

    @Test fun anOrdinaryDayOrABrokenAnswerHasNoLine() {
        assertNull(CoreTodayState.parse("{}"))
        assertNull(CoreTodayState.parse("""{"line":null}"""))
        assertNull(CoreTodayState.parse("""{"error":"noStore"}"""))
        assertNull(CoreTodayState.parse("not json"))
    }
}
