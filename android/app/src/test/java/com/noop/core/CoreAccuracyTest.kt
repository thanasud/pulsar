package com.noop.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The wire shape of `accuracy.page` (the Swift side is pinned in `CoreAccuracyTests`). */
class CoreAccuracyTest {
    @Test fun parsesSectionsRowsAndTheirLabSets() {
        val page = CoreAccuracy.parse("""{
            "title":"How accurate is Forge?","intro":"What was checked.","footer":"Not a medical device.",
            "sections":[
              {"id":"sleep","title":"Sleep","note":"Scored from brain waves.","rows":[
                {"id":"sleepStart","title":"Falling asleep","text":"About 9 minutes earlier.",
                 "basis":["Lab set: sleep-accel (PhysioNet), 31 people, one night each","Lab set: Wearanize+ (Radboud University), 88 nights"],
                 "limit":"Lying still looks like sleep."}],
               "sources":["Lab set: Wearanize+ (Radboud University), 88 nights. Used for: Falling asleep"]},
              {"id":"yourData","title":"Your data","rows":[
                {"id":"openSource","title":"Open source code","text":"Read it on GitHub.","basis":[],
                 "link":"https://example.org/code"}]}]}""")!!
        assertEquals("How accurate is Forge?", page.title)
        assertEquals(listOf("sleep", "yourData"), page.sections.map { it.id })
        val start = page.sections[0].rows.single()
        assertEquals(2, start.basis.size)
        assertEquals("Lying still looks like sleep.", start.limit)
        assertNull(start.link)
        assertEquals(listOf("Lab set: Wearanize+ (Radboud University), 88 nights. Used for: Falling asleep"),
                     page.sections[0].sources)
        assertEquals(emptyList<String>(), page.sections[1].sources)
        assertNull(page.sections[1].note)
        assertEquals("https://example.org/code", page.sections[1].rows.single().link)
        assertNull(page.sections[1].rows.single().limit)
    }

    @Test fun aBrokenAnswerIsNoPage() {
        assertNull(CoreAccuracy.parse(null))
        assertNull(CoreAccuracy.parse("{}"))
        assertNull(CoreAccuracy.parse("not json"))
    }
}
