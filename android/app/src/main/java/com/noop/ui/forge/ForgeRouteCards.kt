package com.noop.ui.forge

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.core.ChartFigure
import com.noop.core.CoreTrainingSession
import com.noop.core.StudioText
import com.noop.ui.UnitPrefs
import com.noop.ui.UnitSystem
import kotlin.math.abs

/*
 * What a recorded route says about a workout: its height profile (iOS `WorkoutElevationCard`) and its distance splits
 * (iOS `WorkoutRecordingSectionsView`). Every figure comes from the core (`workout.splits`).
 *
 * Analysis migration required: no.
 */

/** A small headline inside a card with what belongs to it at the end, as iOS's `forgeTitle`. */
@Composable
internal fun CardTitle(title: String, trailing: String? = null) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, Modifier.weight(1f).semantics { heading() }, style = Forge.type.headline, color = Forge.colors.text)
        trailing?.let { Text(it, style = Forge.type.footnote, color = Forge.colors.textSecondary) }
    }
}

/** Figures in columns of the same width, value over label (iOS's stat grid). */
@Composable
internal fun FigureGrid(figures: List<WorkoutFigure>, columns: Int = 3) {
    val perRow = if (androidx.compose.ui.platform.LocalDensity.current.fontScale >= 1.5f) 2 else columns
    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        figures.chunked(perRow).forEach { row ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                row.forEach { f ->
                    Column(Modifier.weight(1f).semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(f.value, Modifier.alignByBaseline(), style = Forge.type.headline, color = f.tint ?: Forge.colors.text)
                            f.unit?.let { Text(it, Modifier.alignByBaseline(), style = Forge.type.caption, color = Forge.colors.textSecondary) }
                        }
                        Text(f.label, style = Forge.type.footnote, color = Forge.colors.textSecondary)
                    }
                }
                repeat(perRow - row.size) { androidx.compose.foundation.layout.Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

internal data class WorkoutFigure(val label: String, val value: String, val unit: String? = null, val tint: Color? = null)

/** The colour of a climb: level and downhill quiet, from 3 % the Effort colour, from 8 % its bright one (iOS `ElevationGradeStyle`). */
@Composable
private fun gradeColours(): (Double) -> Color {
    val level = strengthAccent()
    val climb = ForgeTokens.StrandPalette.effortColor.resolve()
    val steep = ForgeTokens.StrandPalette.effortBright.resolve()
    return { grade -> if (grade >= 0.08) steep else if (grade >= 0.03) climb else level }
}

@Composable
internal fun RouteElevationCard(e: CoreTrainingSession.Elevation) {
    val colour = gradeColours()
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            CardTitle(StudioText.t("Elevation"), "↑ " + e.climbed)
            ElevationProfile(e, colour)
            FigureGrid(listOfNotNull(
                WorkoutFigure(StudioText.t("Climbed"), e.climbed),
                WorkoutFigure(StudioText.t("Descended"), e.descended),
                e.steepest?.let { WorkoutFigure(StudioText.t("Steepest"), it, tint = if (e.steepestGrade >= 0.03) colour(e.steepestGrade) else null) },
                e.flat?.let { WorkoutFigure(StudioText.t("On the flat"), it) },
            ), columns = 2)
            Text(listOfNotNull(StudioText.t("Counted from your phone's barometer."),
                               e.flat?.let { StudioText.t("On the flat: the pace this effort equals on level ground (Minetti 2002).") })
                     .joinToString(" "),
                 style = Forge.type.footnote, color = Forge.colors.textTertiary)
        }
    }
}

/** Height over distance; a finger on it reads out the distance, the height and the grade there. */
@Composable
private fun ElevationProfile(e: CoreTrainingSession.Elevation, colour: (Double) -> Color) {
    val points = e.points
    if (points.size < 2) return
    val imperial = UnitPrefs.distanceSystem(LocalContext.current) == UnitSystem.IMPERIAL
    var touched by remember(e) { mutableStateOf<Int?>(null) }
    val low = points.minOf { it.heightM }
    // A flat route stays flat instead of filling the card with its last few decimetres.
    val span = maxOf(points.maxOf { it.heightM } - low, 10.0)
    val level = colour(0.0)
    val marker = Forge.colors.textTertiary
    fun nearest(x: Float, width: Int) = points.indices.minByOrNull { abs(points[it].share - x / width.coerceAtLeast(1)) }
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        val at = touched?.let { points[it] }
        Text(at?.said ?: e.high, style = Forge.type.caption, color = if (at == null) Forge.colors.textTertiary else Forge.colors.text)
        Canvas(Modifier.fillMaxWidth().height(130.dp)
            .spokenChart(StudioText.t("Elevation"), points.map { if (imperial) it.heightM * 3.28084 else it.heightM },
                         ChartFigure.Number(unit = if (imperial) "ft" else "m"))
            .pointerInput(e) { detectTapGestures(onPress = { touched = nearest(it.x, size.width); tryAwaitRelease(); touched = null }) }
            .pointerInput(e) {
                detectHorizontalDragGestures(onDragEnd = { touched = null }, onDragCancel = { touched = null }) { change, _ ->
                    touched = nearest(change.position.x, size.width)
                }
            }) {
            fun at(p: CoreTrainingSession.ProfilePoint) =
                Offset(size.width * p.share, size.height * (1 - ((p.heightM - low) / span).toFloat()))
            val area = Path().apply {
                moveTo(at(points.first()).x, size.height)
                points.forEach { p -> at(p).let { lineTo(it.x, it.y) } }
                lineTo(at(points.last()).x, size.height)
                close()
            }
            drawPath(area, Brush.verticalGradient(listOf(level.copy(alpha = 0.28f), level.copy(alpha = 0f))))
            for (i in 1 until points.size) {
                drawLine(colour(points[i].grade), at(points[i - 1]), at(points[i]), 2.5.dp.toPx(), StrokeCap.Round)
            }
            touched?.let { i ->
                val p = at(points[i])
                drawLine(marker, Offset(p.x, 0f), Offset(p.x, size.height), 1.dp.toPx())
                drawCircle(colour(points[i].grade), 5.dp.toPx(), p)
            }
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text(e.low, style = Forge.type.caption, color = Forge.colors.textTertiary)
            Text(e.distance, style = Forge.type.caption, color = Forge.colors.textTertiary)
        }
    }
}

/** Every kilometre (or mile) of the route: its time, its pace, its climb and its pulse. */
@Composable
internal fun RouteSplitsCard(splits: CoreTrainingSession.Splits) {
    if (splits.rows.isEmpty()) return
    ForgeCard(Modifier.fillMaxWidth()) {
        CardTitle(splits.title)
        splits.rows.forEachIndexed { i, r ->
            if (i > 0) HorizontalDivider(color = Forge.colors.divider)
            Row(Modifier.fillMaxWidth().padding(vertical = 8.dp).semantics(mergeDescendants = true) {},
                verticalAlignment = Alignment.CenterVertically) {
                Text(r.index.toString(), Modifier.width(28.dp), style = Forge.type.subhead, color = Forge.colors.textSecondary)
                Column(Modifier.weight(1f)) {
                    Text(r.distance, style = Forge.type.body, color = Forge.colors.text)
                    listOfNotNull(r.note, r.climb).joinToString(" · ").takeIf { it.isNotEmpty() }?.let {
                        Text(it, style = Forge.type.caption, color = Forge.colors.textSecondary)
                    }
                }
                Column(horizontalAlignment = Alignment.End) {
                    Text(r.pace ?: r.time, style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
                    Text(listOfNotNull(r.time.takeIf { r.pace != null }, r.bpm).joinToString(" · "),
                         style = Forge.type.caption, color = Forge.colors.textSecondary)
                    r.flat?.let {
                        Text(StudioText.t("%@ on the flat", it), style = Forge.type.caption, color = Forge.colors.textSecondary)
                    }
                }
            }
        }
    }
}
