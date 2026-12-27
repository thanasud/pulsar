package com.noop.core

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Reading the page table both phones share (`pages.all`). */
class CorePagesTest {
    @Test fun namesWordsAndListsAreRead() {
        val table = CorePages.parse(JSONObject("""{"search":[{"id":"weeklyReport","title":"Weekly report","place":"Health",
            "keywords":["recap","summary"]}],"lists":{"today":[{"rows":[{"id":"charge","title":"Recovery","subtitle":"Why",
            "topic":"heart"}]}],"health":[{"title":"Mind","rows":[{"id":"mood","title":"Mood","subtitle":"How","topic":"mind",
            "hue":"green"}]}]}}"""))
        assertEquals("Weekly report", table.search["weeklyReport"]?.title)
        assertEquals(listOf("recap", "summary"), table.search["weeklyReport"]?.keywords)
        val today = table.lists.getValue("today").single()
        assertNull(today.title)
        assertNull(today.rows.single().hue)
        val mind = table.lists.getValue("health").single()
        assertEquals("Mind", mind.title)
        assertEquals("green", mind.rows.single().hue)
    }

    @Test fun everyColourNameOfTheTableExistsHere() {
        val hues = com.noop.ui.forge.MenuHue.entries.map { it.name }.toSet()
        val swift = java.io.File("../../Strand/Data/AppPages.swift").readText()
        fun names(type: String) = Regex("enum $type: String \\{ case ([^}]+)\\}").find(swift)!!.groupValues[1].split(",").map(String::trim)
        assertEquals(emptyList<String>(), names("Hue") - hues)
        assertEquals(emptyList<String>(), names("Topic") - com.noop.ui.forge.MenuTopic.entries.map { it.name }.toSet())
    }
}
