package com.noop.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** `training.coach.afterSet` answers in the shape `CoreGymCoach.Hint` (NoopCore) encodes; one card for both rules. */
class CoreGymCoachHintTest {
    @Test fun theReserveOfferHasNoBasisLine() {
        val h = CoreGymCoach.parseHint("""{"exercise":"e","set":"s","weightKg":55,"move":"down","source":"reserve",
            "title":"Next set: 55 kg?","reason":"The last set was harder than planned."}""")!!
        assertEquals("reserve", h.source)
        assertEquals("down", h.move)
        assertEquals(55.0, h.weightKg, 1e-9)
        assertNull(h.basis)
    }

    @Test fun theHistoryOfferSaysWhatItRestsOn() {
        val h = CoreGymCoach.parseHint("""{"exercise":"e","set":"s","weightKg":62.5,"move":"up","source":"history",
            "title":"Next set: 62.5 kg?","reason":"Last time every set at 60 kg reached its reps, and this one did too.",
            "basis":"Rule of thumb from your last session"}""")!!
        assertEquals("history", h.source)
        assertEquals("Rule of thumb from your last session", h.basis)
    }

    @Test fun malformedAnswersShowNoOffer() {
        listOf("null", "{", "{}").forEach { assertNull(it, CoreGymCoach.parseHint(it)) }
    }
}
