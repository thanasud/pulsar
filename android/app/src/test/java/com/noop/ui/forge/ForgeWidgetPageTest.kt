package com.noop.ui.forge

import com.noop.widget.WidgetPage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/** Every widget page has a place in both designs, and only the pages Today opens itself have none here. */
class ForgeWidgetPageTest {
    @Test fun everyPageHasAPlace() {
        listOf(true, false).forEach { newDesign ->
            val tabs = ForgeDesign.tabs(newDesign, coachEnabled = true)
            WidgetPage.entries.forEach { page ->
                val place = widgetPlace(page, tabs)
                if (page == WidgetPage.Weight || page == WidgetPage.Charge) assertNull(place) else assertNotNull(page.name, place)
                // A tab the bar does not show would leave the tap without an effect.
                if (place is WidgetPlace.Tab) assertEquals(page.name, true, place.tab in tabs)
            }
        }
    }

    @Test fun foodAndHealthOpenAsPagesWithoutTheirTab() {
        assertEquals(WidgetPlace.Tab(ForgeTab.Nutrition), widgetPlace(WidgetPage.Food, listOf(ForgeTab.Nutrition)))
        assertEquals(WidgetPlace.Dest(MoreDest.Food), widgetPlace(WidgetPage.Food, emptyList()))
        assertEquals(WidgetPlace.Dest(MoreDest.Vitals), widgetPlace(WidgetPage.Health, emptyList()))
    }
}
