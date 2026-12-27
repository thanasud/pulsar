package com.noop.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** `today.illnessHint` answers in the shape `IllnessHintText.Hint` encodes; a broken answer shows no hint. */
class CoreIllnessHintTest {
    @Test fun theHintKeepsItsSignalsInOrder() {
        val h = CoreIllness.parseHint("""{"title":"Your night looks different",
            "signals":["Skin temperature above your usual","Resting heart rate 8 beats above your usual"],
            "note":"This often goes together with your body fighting something off.",
            "notDiagnosis":"On-device estimate, not a diagnosis.","doesntFit":"Doesn't fit"}""")!!
        assertEquals("Your night looks different", h.title)
        assertEquals(listOf("Skin temperature above your usual", "Resting heart rate 8 beats above your usual"), h.signals)
        assertEquals("On-device estimate, not a diagnosis.", h.notDiagnosis)
        assertEquals("Doesn't fit", h.doesntFit)
    }

    @Test fun malformedAnswersShowNoHint() {
        listOf("{", "{}", "{\"error\":\"noStore\"}").forEach { assertNull(it, CoreIllness.parseHint(it)) }
    }
}
