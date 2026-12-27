package com.noop.location

import android.content.Context
import java.io.File

/**
 * One accepted GPS fix of a recorded workout: position, the fix's own time and, when the phone has a
 * barometer, its height. The twin of iOS `WorkoutRoutePoint`. The stored polyline on the workout row keeps
 * only latitude and longitude; these points are what lets an export or Health Connect carry real pace and
 * height instead of times spread evenly across the session.
 */
data class RoutePoint(val lat: Double, val lon: Double, val tMs: Long, val altitudeM: Double? = null)

/**
 * The measured points of each recorded route, one small file per workout under `filesDir/route-points`,
 * keyed like iOS `RouteStore` by the row's natural key (start second and sport). A side store rather than a
 * column: the points are written once when a workout ends and only read by an export or a Health Connect
 * write, never by a list or a chart. A missing file is an older workout or one without GPS, and readers fall
 * back to the polyline.
 */
object RoutePointStore {

    private const val DIR = "route-points"

    fun save(context: Context, startTs: Long, sport: String, points: List<RoutePoint>) {
        if (points.size < 2) return
        runCatching {
            val dir = File(context.filesDir, DIR).apply { mkdirs() }
            File(dir, fileName(startTs, sport)).writeText(encode(points))
        }
    }

    fun load(context: Context, startTs: Long, sport: String): List<RoutePoint>? = runCatching {
        val file = File(File(context.filesDir, DIR), fileName(startTs, sport))
        if (file.exists()) decode(file.readText()).takeIf { it.size >= 2 } else null
    }.getOrNull()

    /** Hands the points of one workout to another start or sport, after an edit or a merge. Without a file nothing happens. */
    fun move(context: Context, fromTs: Long, fromSport: String, toTs: Long, toSport: String) =
        move(File(context.filesDir, DIR), fromTs, fromSport, toTs, toSport)

    internal fun move(dir: File, fromTs: Long, fromSport: String, toTs: Long, toSport: String) {
        val from = File(dir, fileName(fromTs, fromSport))
        val to = File(dir, fileName(toTs, toSport))
        if (from != to && from.exists()) runCatching { from.renameTo(to) }
    }

    /** The points of the workout that started at [startTs], whatever its sport was named; null without a file. */
    fun loadAny(context: Context, startTs: Long): List<RoutePoint>? = runCatching {
        File(context.filesDir, DIR).listFiles()?.firstOrNull { it.name.startsWith("$startTs-") }
            ?.let { decode(it.readText()).takeIf { p -> p.size >= 2 } }
    }.getOrNull()

    /** The points of every earlier recording of [sport] (started before [beforeTs]), for the best split comparison. */
    fun loadSportBefore(context: Context, sport: String, beforeTs: Long): List<List<RoutePoint>> = runCatching {
        val suffix = "-" + sport.filter { it.isLetterOrDigit() }.lowercase() + ".csv"
        File(context.filesDir, DIR).listFiles().orEmpty().filter { f ->
            f.name.endsWith(suffix) && (f.name.substringBefore('-').toLongOrNull() ?: Long.MAX_VALUE) < beforeTs
        }.mapNotNull { f -> runCatching { decode(f.readText()) }.getOrNull()?.takeIf { it.size >= 2 } }
    }.getOrDefault(emptyList())

    /** The file for one workout. The sport is reduced to letters and digits so any name is a safe path. */
    fun fileName(startTs: Long, sport: String): String =
        "$startTs-${sport.filter { it.isLetterOrDigit() }.lowercase()}.csv"

    /** One line per point: `tMs,lat,lon,altitude` with an empty altitude when none was measured. */
    fun encode(points: List<RoutePoint>): String = buildString {
        for (p in points) {
            append(p.tMs).append(',').append(p.lat).append(',').append(p.lon).append(',')
            p.altitudeM?.let { append(it) }
            append('\n')
        }
    }

    /** The inverse of [encode]. A malformed line is skipped rather than failing the whole route. */
    fun decode(text: String): List<RoutePoint> = text.lineSequence().mapNotNull { line ->
        val parts = line.split(',')
        if (parts.size != 4) return@mapNotNull null
        val tMs = parts[0].toLongOrNull() ?: return@mapNotNull null
        val lat = parts[1].toDoubleOrNull() ?: return@mapNotNull null
        val lon = parts[2].toDoubleOrNull() ?: return@mapNotNull null
        RoutePoint(lat, lon, tMs, parts[3].toDoubleOrNull())
    }.toList()
}
