package com.noop.ingest

import android.content.Context
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.permission.HealthPermission
import androidx.health.connect.client.records.CyclingPedalingCadenceRecord
import androidx.health.connect.client.records.ExerciseSegment
import androidx.health.connect.client.records.ExerciseSessionRecord
import androidx.health.connect.client.records.PowerRecord
import androidx.health.connect.client.records.Record
import androidx.health.connect.client.records.SpeedRecord
import androidx.health.connect.client.records.StepsCadenceRecord
import androidx.health.connect.client.request.ReadRecordsRequest
import androidx.health.connect.client.time.TimeRangeFilter
import com.noop.core.CoreRead
import com.noop.core.CoreSensors
import com.noop.core.CoreStudio.objects
import com.noop.ui.NoopPrefs
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.sync.Mutex
import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import kotlin.reflect.KClass

/**
 * What a watch or a sensor app left in Health Connect about a workout: power, cadence, speed and the lengths of a pool
 * swim (iOS `TrainingHealthReader`). Read only, with a switch and a permission request of its own under Training
 * sensors, so the general import asks for nothing new. Every workout is read once. What NOOP wrote itself is skipped,
 * so nothing counts twice. Health Connect knows no running form and no swim strokes.
 */
object TrainingHealthConnect {
    private const val PREF_ON = "health.training.enabled"
    /** Workouts that were read, or had nothing long enough, "start|sport", newest last. */
    private const val PREF_ASKED = "health.training.asked"
    /** As far as the learned thresholds and the radar look, twelve weeks and a bit. */
    private const val REACH_DAYS = 120
    private const val PER_PASS = 40
    /** Watches hand their last samples over late, so a workout with nothing is asked again for this long. */
    private const val SETTLE_SECONDS = 2 * 86_400
    private val TYPES: List<KClass<out Record>> = listOf(PowerRecord::class, SpeedRecord::class, StepsCadenceRecord::class,
        CyclingPedalingCadenceRecord::class, ExerciseSessionRecord::class)
    /** With the history permission: without it Health Connect hands out only the last 30 days. */
    val REQUEST: Set<String> = TYPES.map { HealthPermission.getReadPermission(it) }.toSet() + HealthConnectImporter.HISTORY_PERMISSION
    private val running = Mutex()
    /** Counts how often it was switched on: a pass from before does not write its old list back. */
    private val switchedOn = java.util.concurrent.atomic.AtomicInteger()

    enum class Outcome { READ, NO_ACCESS, FAILED }

    fun isAvailable(context: Context): Boolean = BloodPressureHealthConnect.isAvailable(context)
    fun isOn(context: Context): Boolean = NoopPrefs.of(context).getBoolean(PREF_ON, false)

    fun setOn(context: Context, on: Boolean) {
        // Switched on again, every workout is asked anew: the wearer may have allowed more this time.
        if (on) switchedOn.incrementAndGet()
        NoopPrefs.of(context).edit().putBoolean(PREF_ON, on).apply { if (on) remove(PREF_ASKED) }.apply()
    }

    /** The workouts nobody asked about yet, newest first; the rest follows with the next import. Off the main thread. */
    suspend fun run(context: Context): Outcome {
        if (!isOn(context) || !isAvailable(context) || !running.tryLock()) return Outcome.READ
        val outcome: Outcome
        val turn = switchedOn.get()
        try {
            outcome = pass(context, turn)
        } finally {
            running.unlock()
        }
        return if (switchedOn.get() != turn) run(context) else outcome
    }

    private suspend fun pass(context: Context, turn: Int): Outcome {
        try {
            val client = HealthConnectImporter.client(context)
            val granted = client.permissionController.getGrantedPermissions()
            val types = TYPES.filter { HealthPermission.getReadPermission(it) in granted }
            if (types.isEmpty()) return Outcome.NO_ACCESS
            CoreRead.open(context)
            val now = System.currentTimeMillis() / 1000
            val prefs = NoopPrefs.of(context)
            val asked = LinkedHashSet(prefs.getString(PREF_ASKED, "").orEmpty().split('\n').filter { it.isNotEmpty() })
            val waiting = CoreSensors.call("measures.waitingForHealth",
                JSONObject().put("from", now - REACH_DAYS * 86_400L).put("to", now))?.optJSONArray("sessions").objects()
                .filter { name(it) !in asked }
            var outcome = Outcome.READ
            for (session in waiting.take(PER_PASS)) {
                if (switchedOn.get() != turn) return outcome
                val stored = try {
                    read(context, client, types, session)
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    // Asked again next time, not remembered as empty.
                    android.util.Log.w("TrainingHealth", "Health Connect read failed: ${e.javaClass.simpleName}")
                    outcome = Outcome.FAILED
                    break
                }
                if (stored || now - session.optLong("endTs") > SETTLE_SECONDS) asked += name(session)
            }
            if (switchedOn.get() == turn) prefs.edit().putString(PREF_ASKED, asked.toList().takeLast(1_000).joinToString("\n")).apply()
            return outcome
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            android.util.Log.w("TrainingHealth", "Health Connect did not answer: ${e.javaClass.simpleName}")
            return Outcome.FAILED
        }
    }

    private fun name(s: JSONObject) = "${s.optLong("startTs")}|${s.optString("sport")}"

    private suspend fun read(context: Context, client: HealthConnectClient, types: List<KClass<out Record>>, session: JSONObject): Boolean {
        val from = Instant.ofEpochSecond(session.optLong("startTs"))
        val to = Instant.ofEpochSecond(session.optLong("endTs"))
        if (!to.isAfter(from)) return false
        val series = JSONObject()
        val self = context.packageName
        suspend fun <T : Record> take(kind: String, type: KClass<T>, samples: (T) -> List<Pair<Instant, Double>>) {
            if (type !in types) return
            // Of the app that measured most: a watch and a foot pod may both have written the same run.
            val best = records(client, type, from, to, self).groupBy { it.metadata.dataOrigin.packageName }.toSortedMap()
                .values.map { app -> app.flatMap(samples).filter { it.first >= from && it.first <= to }.sortedBy { it.first } }
                .maxByOrNull { it.size } ?: return
            if (best.isNotEmpty()) {
                series.put(kind, JSONArray(best.map { (at, v) -> JSONArray().put(at.toEpochMilli() / 1000.0).put(v) }))
            }
        }
        var lengths = JSONArray()
        when (session.optString("family")) {
            "cycling" -> {
                take("power", PowerRecord::class) { r -> r.samples.map { it.time to it.power.inWatts } }
                take("cadence", CyclingPedalingCadenceRecord::class) { r -> r.samples.map { it.time to it.revolutionsPerMinute } }
                take("speed", SpeedRecord::class) { r -> r.samples.map { it.time to it.speed.inMetersPerSecond } }
            }
            "running", "walking", "hiking" -> {
                take("runningPower", PowerRecord::class) { r -> r.samples.map { it.time to it.power.inWatts } }
                take("cadence", StepsCadenceRecord::class) { r -> r.samples.map { it.time to it.rate } }
                take("speed", SpeedRecord::class) { r -> r.samples.map { it.time to it.speed.inMetersPerSecond } }
            }
            "swimming" -> if (ExerciseSessionRecord::class in types) lengths = poolLengths(records(client, ExerciseSessionRecord::class, from, to, self), from, to)
        }
        if (series.length() == 0 && lengths.length() == 0) return false
        val args = JSONObject().put("deviceId", session.optString("deviceId")).put("startTs", session.optLong("startTs"))
            .put("sport", session.optString("sport")).put("endTs", session.optLong("endTs"))
            .put("source", "health-connect").put("series", series)
        if (lengths.length() > 0) args.put("lengths", lengths)
        val out = CoreSensors.call("measures.save", args) ?: return false
        return out.optBoolean("ok") && (lengths.length() > 0 || (out.optJSONArray("kinds")?.length() ?: 0) > 0)
    }

    /** The laps of the pool swim that covers this session. Open water has no lap with a length. */
    private fun poolLengths(swims: List<ExerciseSessionRecord>, from: Instant, to: Instant): JSONArray {
        fun shared(r: ExerciseSessionRecord) = minOf(r.endTime, to).epochSecond - maxOf(r.startTime, from).epochSecond
        val swim = swims.filter { it.exerciseType == ExerciseSessionRecord.EXERCISE_TYPE_SWIMMING_POOL }.maxByOrNull(::shared)
        val out = JSONArray()
        if (swim == null || shared(swim) * 2 < to.epochSecond - from.epochSecond) return out
        for (lap in swim.laps) {
            val seconds = (lap.endTime.toEpochMilli() - lap.startTime.toEpochMilli()) / 1000.0
            val meters = lap.length?.inMeters ?: continue
            if (seconds <= 0 || meters <= 0) continue
            val middle = lap.startTime.plusMillis((seconds * 500).toLong())
            val style = swim.segments.firstOrNull { it.startTime <= middle && it.endTime > middle }?.let { style(it.segmentType) }
            out.put(JSONObject().put("startTs", lap.startTime.toEpochMilli() / 1000.0).put("seconds", seconds).put("meters", meters)
                .apply { style?.let { put("style", it) } })
        }
        return out
    }

    private fun style(segment: Int): String? = when (segment) {
        ExerciseSegment.EXERCISE_SEGMENT_TYPE_SWIMMING_FREESTYLE -> "freestyle"
        ExerciseSegment.EXERCISE_SEGMENT_TYPE_SWIMMING_BACKSTROKE -> "backstroke"
        ExerciseSegment.EXERCISE_SEGMENT_TYPE_SWIMMING_BREASTSTROKE -> "breaststroke"
        ExerciseSegment.EXERCISE_SEGMENT_TYPE_SWIMMING_BUTTERFLY -> "butterfly"
        ExerciseSegment.EXERCISE_SEGMENT_TYPE_SWIMMING_MIXED -> "mixed"
        else -> null
    }

    private suspend fun <T : Record> records(client: HealthConnectClient, type: KClass<T>, from: Instant, to: Instant, self: String): List<T> {
        val out = ArrayList<T>()
        var page: String? = null
        do {
            val answer = client.readRecords(ReadRecordsRequest(type, TimeRangeFilter.between(from, to), pageToken = page))
            answer.records.filterTo(out) { !HealthConnectImporter.isSelfWritten(it.metadata.dataOrigin.packageName, self) }
            page = answer.pageToken
        } while (page != null)
        return out
    }
}
