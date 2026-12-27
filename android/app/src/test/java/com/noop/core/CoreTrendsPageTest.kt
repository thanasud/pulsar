package com.noop.core

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

/** The Trends page as Swift answers it (`TrendsPageModel`): a day without a score stays empty, and an absent text is none. */
class CoreTrendsPageTest {
    private val words = CoreTrendsPage.Words("", "", "", "", "", "", "", "", "", "", "", "", emptyList())

    private fun page(points: String = "[]", extra: String = "") = CoreTrendsPage.parse(JSONObject("""
        {"headline":"More Strain than before.","headlineNote":"","range":"1 Dec to 23 Dec","points":$points,
         "ticks":[{"index":0,"label":"1 Dec"}],"markers":[{"kind":"gap","index":1,"endIndex":2,"label":"No data","named":true}],
         "averages":[{"link":{"key":"recovery","source":"my-whoop"},"name":"Recovery","value":"61","change":"+3","basis":"20 days"},
                     {"link":{"key":"strain","source":"my-whoop"},"name":"Strain","value":"–","basis":"No days"}],
         "chartTitle":"Your scores","chartSpoken":"Recovery between 40 and 80","nextMorning":"After ten hard days",
         "offersDayBefore":true,"balance":[{"day":"2026-12-01","gap":-21.5,"zone":"easier","read":"1 to 7 Dec"}],
         "zones":[{"zone":"easier","label":"Recovery higher","count":1}],"balanceNote":"One bar per week","balanceBand":15,
         "balanceSpoken":"Recovery higher: 1","changes":[],"noChange":"Everything stayed as usual.","measures":[
           {"link":{"key":"hrv","source":"my-whoop"},"title":"HRV","now":"52 ms","basis":"20 nights"}],
         "slow":[{"link":{"key":"rhr","source":"my-whoop"},"title":"Resting heart rate","value":"52 bpm","when":"Average in December",
                  "sentence":"Falling","months":[55,null,52],"spoken":"Resting heart rate: 52 bpm"}],
         "hrvNights":[{"day":"2026-12-22","value":52.4}],
         "weekdays":[{"link":{"key":"recovery","source":"my-whoop"},"name":"Recovery","sentence":"Highest: Sun.",
                      "days":[{"label":"Mon","text":"–","marked":false}],"spoken":"Mon no data"}]$extra}
    """)) { _, _ -> words }!!

    @Test fun aDayWithoutAScoreStaysAGap() {
        val page = page("""[{"day":"2026-12-01","charge":61,"effort":40.5,"rest":80,"when":"Tue 1 Dec","read":"Recovery 61"},
                            {"day":"2026-12-02","when":"Wed 2 Dec","read":"No data"},
                            {"day":"2026-12-03","charge":null,"rest":77,"when":"Thu 3 Dec","read":"Sleep 77"}]""")
        assertEquals(listOf(61.0, null, null), page.points.map { it.charge })
        assertEquals(listOf(80.0, null, 77.0), page.points.map { it.rest })
        assertEquals(listOf(55.0, null, 52.0), page.slow.single().months)
        assertNull(page.weekdays.single().days.single().value)
    }

    @Test fun whatSwiftLeavesOutIsNone() {
        val page = page()
        assertNull(page.importIndex)
        assertNull(page.averaging)
        assertNull(page.scaleNote)
        assertEquals(listOf("+3", null), page.averages.map { it.change })
        assertNull(page.measures.single().before)
        assertEquals("easier", page.balance.single().zone)
        assertEquals(listOf("2026-12-22" to 52.4), page.hrvNights)
    }

    @Test fun theImportLineComesWithItsDay() {
        val page = page(extra = ""","importIndex":1,"importDay":"2026-12-02","scaleNote":"From 0 to 100"""")
        assertEquals(1, page.importIndex)
        assertEquals("2026-12-02", page.importDay)
        assertEquals("From 0 to 100", page.scaleNote)
    }
}
