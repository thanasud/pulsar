package com.noop.widget

import com.noop.widget.WidgetRefresh.Part
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The widgets are read again after new data, only those whose data moved, and a burst of writes costs one read. */
class WidgetRefreshTest {
    private val none = mapOf("daily" to 0, "sleep" to 0, "workouts" to 0, "body" to 0, "food" to 0, "energy" to 0)

    @Test fun onlyThePartsWhoseDataMovedAreDue() {
        assertTrue(WidgetRefresh.due(none, none).isEmpty())
        assertEquals(setOf(Part.Fitness, Part.Weight, Part.Energy, Part.Goals), WidgetRefresh.due(none, none + ("body" to 1)))
        assertEquals(setOf(Part.Rings, Part.Fitness, Part.Goals), WidgetRefresh.due(none, none + ("sleep" to 1)))
        assertEquals(setOf(Part.Goals), WidgetRefresh.due(none, none + ("food" to 1)))
    }

    /** Nothing is read before the core answered, a burst is read once and what arrives meanwhile is not lost. */
    @Test fun aBurstIsReadOnceAndTheLastChangeIsKept() = runBlocking {
        val kinds = MutableStateFlow<Map<String, Int>>(emptyMap())
        val read = mutableListOf<Part>()
        val job = launch { WidgetRefresh.follow(kinds, settleMs = 100, spacingMs = 300) { read += it } }
        delay(150)
        assertTrue(read.isEmpty())
        kinds.value = none
        delay(20)
        kinds.value = none + ("daily" to 1)
        delay(20)
        kinds.value = none + mapOf("daily" to 1, "sleep" to 1)
        delay(200)
        assertEquals(Part.entries.toList(), read)
        read.clear()
        // While it waits between two reads.
        kinds.value = none + mapOf("daily" to 1, "sleep" to 2)
        delay(600)
        assertEquals(listOf(Part.Rings, Part.Fitness, Part.Goals), read)
        job.cancel()
    }
}
