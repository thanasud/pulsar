package com.noop.ui.forge

import com.noop.ui.NoopPrefs
import com.noop.core.StudioText
import com.noop.core.CoreWorkoutDetail
import com.noop.core.ChartFigure
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.padding
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import com.noop.R
import com.noop.core.CoreRead
import com.noop.core.CoreGoals
import com.noop.core.CoreTrainingSession
import com.noop.ui.ProfileStore
import com.noop.ui.UnitFormatter
import com.noop.ui.UnitPrefs
import com.noop.ui.UnitSystem
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.text.NumberFormat
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

/** One detail page is used by the training hub, personal records, Strength and Cardio. */
@Composable
fun ForgeTrainingSessionDetailPage(id: String, onClose: () -> Unit) {
    val context = LocalContext.current
    val massUnits = strengthUnits()
    val distanceUnits = UnitPrefs.distanceSystem(context)
    var output by remember { mutableStateOf<CoreTrainingSession.Output?>(null) }
    var goalLines by remember { mutableStateOf<List<String>>(emptyList()) }
    var splits by remember { mutableStateOf<CoreTrainingSession.Splits?>(null) }
    var measures by remember { mutableStateOf<org.json.JSONObject?>(null) }
    var loaded by remember { mutableStateOf(false) }
    var revision by remember { mutableIntStateOf(0) }
    var sharing by rememberSaveable { mutableStateOf(false) }
    // The guided level shows a strength session's figures and what was lifted, and the rest on a tap (`WorkoutDetail`).
    var everything by rememberSaveable { mutableStateOf(NoopPrefs.of(context).getString(CoreWorkoutDetail.KEY, null) != CoreWorkoutDetail.GUIDED) }
    LaunchedEffect(id, revision) {
        // A new rating reads the page again under the wearer's finger: what stands there stays until the answer is in.
        loaded = output != null
        output = withContext(Dispatchers.IO) {
            CoreRead.open(context)
            val profile = ProfileStore.from(context)
            val maxHR = profile.hrMax.toDouble()
            val edges = profile.hrZoneLowerBounds?.let { it + maxOf(maxHR, it.last()) }
            CoreTrainingSession.read(id, maxHR, edges, dismissedTrainingWorkouts(context))
        }
        withContext(Dispatchers.IO) { com.noop.notif.SessionRatingReminderWorker.synchronize(context) }
        // The distance splits of a GPS workout this phone recorded, from its stored route (iOS's recorded sections).
        splits = output?.let { o ->
            withContext(Dispatchers.IO) {
                com.noop.location.RoutePointStore.loadAny(context, o.startTs)?.let { pts ->
                    CoreTrainingSession.splits(pts, o.heartRate, o.title, distanceUnits == UnitSystem.IMPERIAL)
                }
            }
        }
        loaded = true
        // What sensors measured, after the page stands: it reads many earlier sessions for the comparison.
        measures = output?.takeIf { it.kind != "strength" }?.let { o ->
            withContext(Dispatchers.IO) { com.noop.core.CoreSensors.workoutCard(context, o.startTs) }
        }
        goalLines = withContext(Dispatchers.IO) {
            CoreGoals.lines(context, dismissedTrainingWorkouts(context), workoutId = id)?.workout.orEmpty()
        }
    }
    BackHandler { onClose() }
    val echo = rememberSessionEcho(output?.startTs, revision)
    SettingsColumn {
        PageTitle(output?.title ?: stringResource(R.string.forge_session_title), onClose)
        if (!loaded) { ForgePageLoading(cards = 3); return@SettingsColumn }
        val s = output ?: run {
            ReportNote(stringResource(R.string.forge_report_session_unavailable))
            TextButton(onClick = { revision++ }) { Text(stringResource(R.string.forge_report_retry)) }
            return@SettingsColumn
        }
        ReportNote(sessionDate(s.startTs) + " – " + sessionTime(s.endTs))
        s.takeaway?.let { Text(it, style = Forge.type.headline, color = Forge.sceneInk.text) }
        ForgeGoalLines(goalLines)
        ForgeCard(Modifier.fillMaxWidth()) {
            s.durationS?.let { ReportFact(stringResource(R.string.forge_report_duration), sessionDuration(it)) }
            s.avgHr?.let { ReportFact(stringResource(R.string.forge_report_average_hr), "$it bpm") }
            s.maxHr?.let { ReportFact(stringResource(R.string.forge_report_max_hr), "$it bpm") }
            s.distanceM?.let { ReportFact(stringResource(R.string.forge_report_distance), UnitFormatter.distanceFromMeters(it, distanceUnits)) }
            s.energyKcal?.let { ReportFact(stringResource(R.string.forge_report_energy), sessionNumber(it, 0) + " kcal") }
            s.summary?.let { summary ->
                ReportFact(stringResource(R.string.forge_report_working_sets), summary.workingSets.toString())
                ReportFact(stringResource(R.string.forge_report_volume), sessionMass(summary.volumeKg, massUnits))
                ReportNote(stringResource(R.string.forge_report_volume_coverage, summary.volumeSets, summary.workingSets))
                if (summary.bodyweightVolumeKg > 0) ReportFact(stringResource(R.string.forge_report_bodyweight_volume), sessionMass(summary.bodyweightVolumeKg, massUnits))
                if (summary.unpricedBodyweightSets > 0) ReportNote(stringResource(R.string.forge_session_bodyweight_unpriced, summary.unpricedBodyweightSets))
                summary.meanRPE?.let {
                    ReportFact(stringResource(R.string.forge_report_average_rpe), sessionNumber(it))
                    ReportNote(stringResource(R.string.forge_report_rated_sets, summary.ratedSets, summary.workingSets))
                }
                summary.densityKgPerMinute?.let {
                    ReportFact(stringResource(R.string.forge_session_density), sessionMass(it, massUnits) + "/min")
                }
            }
            ReportFact(stringResource(R.string.forge_report_source), if (s.kind == "strength" && s.summary != null) strengthSource(s.source) else s.source)
        }
        measures?.let { WorkoutMeasuresCards(it) }
        echo?.let { ForgeCard(Modifier.fillMaxWidth()) { SessionEchoContent(it) } }
        // What only a session logged here has: a tap per muscle, what the routine could keep, and its picture.
        if (s.source == "noop_native") {
            StrengthAfterSessionCards(s.id)
            StrengthButton(com.noop.core.StudioText.t("Share as a picture"), Modifier.fillMaxWidth(), tinted = false) { sharing = true }
            if (sharing) StrengthPictureSheet(s.id, s.startTs, onDismiss = { sharing = false })
        }
        // A session logged in NOOP can become a routine; one from Hevy or an import has no stored
        // sets of ours to turn into a prescription.
        val brief = !everything && s.kind == "strength"
        if (s.source == "noop_native" && !brief) {
            KeepSessionAsRoutineCard(s.id, s.title)
        }
        splits?.let { sp ->
            sp.elevation?.let { RouteElevationCard(it) }
            RouteSplitsCard(sp)
        }
        if (!brief) OverlineHeader(stringResource(R.string.forge_session_heart_rate), stringResource(R.string.forge_session_body_response))
        if (!brief) ForgeCard(Modifier.fillMaxWidth()) {
            if (s.heartRate.isEmpty()) ReportNote(stringResource(R.string.forge_session_no_hr))
            else {
                SessionHeartChart(s)
                ReportNote(stringResource(R.string.forge_session_hr_note))
            }
        }
        s.zoneMinutes?.takeIf { !brief && it.size == 5 && it.sum() > 0 }?.let { zones ->
            OverlineHeader(stringResource(R.string.forge_report_time_in_zone), stringResource(R.string.forge_session_recorded_hr))
            ForgeCard(Modifier.fillMaxWidth()) {
                val colors = listOf(ForgeTokens.StrandPalette.cZone1, ForgeTokens.StrandPalette.cZone2,
                    ForgeTokens.StrandPalette.cZone3, ForgeTokens.StrandPalette.cZone4, ForgeTokens.StrandPalette.cZone5)
                val total = zones.sum()
                zones.forEachIndexed { index, value ->
                    ReportFact("Z${index + 1}", sessionDuration(value * 60))
                    LinearProgressIndicator(progress = { (value / total).toFloat() }, color = colors[index].resolve(), modifier = Modifier.fillMaxWidth())
                }
                ReportNote(stringResource(R.string.forge_session_zone_note))
            }
        }
        SessionRatingCard(id, s.rating) { revision++ }
        if (s.groups.isNotEmpty()) OverlineHeader(stringResource(R.string.forge_session_what), stringResource(R.string.forge_session_exercises))
        s.groups.forEach { group -> ForgeCard(Modifier.fillMaxWidth()) {
            if (group.size > 1) ReportHeading(stringResource(R.string.forge_session_superset))
            group.forEach { exercise ->
                ReportHeading(exercise.title)
                ReportNote(exercise.primary?.let { hevyMuscleName(it) } ?: stringResource(R.string.forge_session_unmapped))
                if (exercise.secondary.isNotEmpty()) ReportNote(stringResource(R.string.forge_library_also_involved) + ": " + exercise.secondary.map { hevyMuscleName(it) }.joinToString(", "))
                exercise.sets.forEach { set -> SessionSetLine(set, exercise.kind, massUnits, distanceUnits) }
                exercise.notes?.takeIf { it.isNotBlank() }?.let { ReportNote(it) }
            }
        } }
        s.notes?.takeIf { it.isNotBlank() }?.let { note ->
            OverlineHeader(stringResource(R.string.forge_session_notes), stringResource(R.string.forge_session_log))
            ForgeCard(Modifier.fillMaxWidth()) { ReportNote(note) }
        }
        if (brief) StrengthButton(StudioText.t("Show everything"), Modifier.fillMaxWidth(), tinted = false) { everything = true }
        else if (s.groups.isNotEmpty()) ReportNote(stringResource(R.string.forge_session_estimate_note))
    }
}

/**
 * How demanding the whole session felt, with its load (iOS `SessionRPECard`), for the session [id] names. [onChanged]
 * runs after a rating was stored or removed.
 */
@Composable
internal fun SessionRatingCard(id: String, rating: CoreTrainingSession.Rating?, onChanged: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var editing by rememberSaveable(id) { mutableStateOf(false) }
    var draft by rememberSaveable(id) { mutableFloatStateOf(7f) }
    var saving by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf(false) }
    fun save(remove: Boolean) = scope.launch {
        saving = true; error = false
        val ok = withContext(Dispatchers.IO) { CoreTrainingSession.rate(id, draft.toDouble(), remove, dismissedTrainingWorkouts(context)) }
        saving = false
        if (ok) { editing = false; onChanged() } else error = true
    }
    BackHandler(enabled = editing) { editing = false }
    OverlineHeader(stringResource(R.string.forge_tl_session_load), stringResource(R.string.forge_session_perception))
    ForgeCard(Modifier.fillMaxWidth()) {
        if (editing) {
            ReportHeading(stringResource(R.string.forge_session_whole_rpe))
            ReportFact(stringResource(R.string.forge_session_rating), sessionNumber(draft.toDouble()) + " / 10")
            Slider(value = draft, onValueChange = { draft = it }, valueRange = 1f..10f, steps = 17, enabled = !saving,
                modifier = Modifier.semantics { contentDescription = context.getString(R.string.forge_session_whole_rpe) })
            TextButton(onClick = { save(false) }, enabled = !saving) { Text(stringResource(R.string.forge_session_save_rating)) }
            if (rating != null) TextButton(onClick = { save(true) }, enabled = !saving) { Text(stringResource(R.string.forge_session_remove_rating)) }
            TextButton(onClick = { editing = false }, enabled = !saving) { Text(stringResource(R.string.forge_th_cancel)) }
        } else if (rating == null) {
            ReportHeading(stringResource(R.string.forge_session_question))
            ReportNote(stringResource(R.string.forge_session_rating_note))
            TextButton(onClick = { draft = 7f; editing = true }) { Text(stringResource(R.string.forge_session_rate)) }
        } else {
            ReportFact(stringResource(R.string.forge_session_whole_rpe), sessionNumber(rating.rpe))
            rating.loadAU?.let { ReportFact(stringResource(R.string.forge_tl_session_load), sessionNumber(it, 0) + " AU") }
            // Whole minutes, as on iOS: "0,33 Min." was the arithmetic, not a duration anyone reads.
            rating.durationMinutes?.let { ReportNote(stringResource(R.string.forge_session_rating_formula, sessionNumber(rating.rpe),
                sessionMinutes(kotlin.math.max(1.0, Math.rint(it))))) }
                ?: ReportNote(stringResource(R.string.forge_session_duration_missing))
            ReportNote(stringResource(when (rating.timing) {
                "about30Minutes" -> R.string.forge_session_rated_delayed
                "immediately" -> R.string.forge_session_rated_immediate
                "later" -> R.string.forge_session_rated_later
                else -> R.string.forge_session_rated_unknown
            }))
            TextButton(onClick = { draft = rating.rpe.toFloat(); editing = true }) { Text(stringResource(R.string.forge_th_edit)) }
        }
        if (saving) LinearProgressIndicator(Modifier.fillMaxWidth())
        if (error) ReportNote(stringResource(R.string.forge_session_save_failed))
    }
}

@Composable
private fun SessionSetLine(s: CoreTrainingSession.Set, kind: String, mass: UnitSystem, distance: UnitSystem) {
    val parts = mutableListOf<String>()
    s.weightKg?.takeIf { it > 0 }?.let { value ->
        val sign = if (kind == "assistedBodyweight") "−" else if (kind in listOf("weightedBodyweight", "bodyweightReps") && value > 0) "+" else ""
        parts += sign + sessionMass(if (kind == "assistedBodyweight") kotlin.math.abs(value) else value, mass)
    } ?: s.bodyweightLoadKg?.let { parts += sessionMass(it, mass) + " " + stringResource(R.string.forge_session_bodyweight) }
    if (s.leftReps != null || s.rightReps != null) {
        s.leftReps?.let { parts += stringResource(R.string.forge_library_left) + " " + it }
        s.rightReps?.let { parts += stringResource(R.string.forge_library_right) + " " + it }
    } else s.reps?.let { parts += stringResource(R.string.forge_report_reps, it) }
    s.durationS?.let { parts += sessionDuration(it) }
    s.distanceM?.let { parts += UnitFormatter.distanceFromMeters(it, distance) }
    val label = "${s.index + 1} · ${setTypeName(s.type)}"
    Column(Modifier.fillMaxWidth().padding(vertical = ForgeMetrics.space2)) {
        Text(label, style = Forge.type.caption, color = if (s.isWorking) Forge.colors.textSecondary else Forge.colors.textTertiary)
        Text(parts.joinToString(" · ").ifEmpty { "—" }, style = Forge.type.bodyNumber,
            color = if (s.isWorking) Forge.colors.text else Forge.colors.textTertiary)
        s.rpe?.let { ReportNote(stringResource(R.string.forge_session_set_rpe, sessionNumber(it))) }
        if (s.isWorking) s.e1rmKg?.let { ReportNote(stringResource(R.string.forge_session_e1rm, sessionMass(it, mass))) }
    }
}

/** Gaps wider than the source bucket spacing break the line; a sparse trace stays sparse. */
@Composable
private fun SessionHeartChart(s: CoreTrainingSession.Output) {
    val points = s.heartRate
    val low = points.minOf { it.bpm }; val high = points.maxOf { it.bpm }
    val padding = maxOf(5.0, (high - low) * 0.15)
    val lower = low - padding; val upper = high + padding
    val tint = ForgeTokens.StrandPalette.metricRose.resolve()
    Canvas(Modifier.fillMaxWidth().height(ForgeMetrics.chartHeight * 0.65f)
               .spokenChart(stringResource(R.string.forge_session_heart_rate), points.map { it.bpm }, ChartFigure.Number(unit = "bpm"))) {
        var previous: Offset? = null
        var previousTs: Long? = null
        points.forEach { point ->
            val current = Offset((size.width * (point.ts - s.startTs).toDouble() / (s.endTs - s.startTs).coerceAtLeast(1)).toFloat(),
                (size.height * (1 - (point.bpm - lower) / (upper - lower))).toFloat())
            if (previousTs?.let { point.ts - it <= s.bucketSeconds * 2 } == true) previous?.let {
                drawLine(tint, it, current, ForgeMetrics.hairline.toPx() * 2)
            }
            drawCircle(tint, ForgeMetrics.hairline.toPx() * 2, current)
            previous = current; previousTs = point.ts
        }
    }
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        ReportNote(sessionTime(s.startTs)); ReportNote("${sessionNumber(low, 0)}–${sessionNumber(high, 0)} bpm"); ReportNote(sessionTime(s.endTs))
    }
}

private fun sessionMinutes(value: Double): String = NumberFormat.getNumberInstance(Locale.getDefault()).apply {
    minimumFractionDigits = 0; maximumFractionDigits = 2
}.format(value)

private fun sessionTime(ts: Long): String = Instant.ofEpochSecond(ts).atZone(ZoneId.systemDefault()).format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(Locale.getDefault()))
/** A mass in the reader's own number format ("362,5 kg" in German): the shared formatter writes a point everywhere. */
private fun sessionMass(kg: Double, system: UnitSystem): String =
    if (system == UnitSystem.IMPERIAL) sessionNumber(UnitFormatter.kgToPounds(kg)) + " lb" else sessionNumber(kg) + " kg"

private fun sessionNumber(value: Double, digits: Int = 1): String = NumberFormat.getNumberInstance(Locale.getDefault()).apply {
    minimumFractionDigits = digits; maximumFractionDigits = digits
}.format(value)

@Composable
private fun sessionDuration(seconds: Double): String = if (seconds < 60)
    stringResource(R.string.forge_session_seconds, sessionNumber(seconds, 0))
else stringResource(R.string.forge_session_minutes_seconds, (seconds / 60).toInt(), (seconds % 60).toInt())
