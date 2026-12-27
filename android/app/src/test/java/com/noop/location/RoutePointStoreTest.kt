package com.noop.location

import org.junit.Assert.assertEquals
import org.junit.Test

class RoutePointStoreTest {

    @Test
    fun pointsSurviveTheFileFormat() {
        val points = listOf(
            RoutePoint(50.123456789, 8.5, 1_723_000_000_123, 401.25),
            RoutePoint(-33.9, 151.2, 1_723_000_002_000, null),
        )
        assertEquals(points, RoutePointStore.decode(RoutePointStore.encode(points)))
    }

    @Test
    fun aBrokenLineIsSkipped() {
        assertEquals(1, RoutePointStore.decode("1,2,3,4\nnonsense\n5,6\n").size)
    }

    @Test
    fun anySportNameMakesASafeFileName() {
        assertEquals("1723000000-treadmillrun.csv", RoutePointStore.fileName(1_723_000_000, "Treadmill/Run"))
    }

    @Test
    fun aCorrectedSportTakesTheRouteAlong() {
        val dir = java.nio.file.Files.createTempDirectory("routes").toFile()
        val old = java.io.File(dir, RoutePointStore.fileName(1_723_000_000, "Running")).apply { writeText("1,2,3,4\n") }
        RoutePointStore.move(dir, 1_723_000_000, "Running", 1_723_000_060, "Trail running")
        assertEquals("1,2,3,4\n", java.io.File(dir, "1723000060-trailrunning.csv").readText())
        assertEquals(false, old.exists())
        // An edit that keeps both leaves the file alone.
        RoutePointStore.move(dir, 1_723_000_060, "Trail running", 1_723_000_060, "Trail Running")
        assertEquals(1, dir.listFiles()!!.size)
        dir.deleteRecursively()
    }

    @Test
    fun aLateSeaLevelMovesTheWholeRoute() {
        GpsSession.start(0, "Running")
        GpsSession.append(RoutePoint(50.0, 8.0, 0, 100.0))
        GpsSession.noteSeaLevel(35.0)
        GpsSession.append(RoutePoint(50.001, 8.0, 2_000, 101.0))
        GpsSession.noteSeaLevel(60.0)
        GpsSession.append(RoutePoint(50.002, 8.0, 4_000, null))
        assertEquals(listOf(135.0, 136.0, null), GpsSession.stopWithPoints().second.map { it.altitudeM })
    }
}
