package com.noop.ui.forge

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.R
import com.noop.core.SwiftCore
import com.noop.data.DailyMetric
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.roundToInt

/**
 * Tomorrow morning's Charge as the core estimates it for the evening (`TomorrowChargeEstimate`, through
 * `sleep.tomorrowCharge`): an estimate with its range, only from 18:00 until the day rolls at 04:00 and only on recent
 * scored nights. Nothing is decided on this side; null hides the card.
 */
internal data class TomorrowCharge(
    val charge: Int, val low: Int, val high: Int, val assumedSleepHours: Double, val sleepNights: Int,
    val nights: Int, val building: Boolean,
) {
    companion object {
        /** Blocking; call off the main thread. */
        fun read(days: List<DailyMetric>, needMin: Double?): TomorrowCharge? {
            if (!SwiftCore.available) return null
            val rows = JSONArray()
            for (d in days) {
                val row = JSONObject().put("day", d.day)
                d.recovery?.let { row.put("charge", it) }
                d.strain?.let { row.put("effort", it) }
                d.totalSleepMin?.let { row.put("asleepMin", it) }
                rows.put(row)
            }
            val args = JSONObject().put("days", rows)
            needMin?.takeIf { it > 0 }?.let { args.put("needMin", it) }
            val answer = SwiftCore.call("sleep.tomorrowCharge", args.toString()) ?: return null
            if (answer.trim() == "null") return null
            return runCatching {
                val o = JSONObject(answer)
                if (o.has("error")) return null
                TomorrowCharge(o.getInt("charge"), o.getInt("low"), o.getInt("high"), o.getDouble("assumedSleepHours"),
                               o.getInt("sleepNights"), o.getInt("nights"), o.optBoolean("building"))
            }.getOrNull()
        }
    }
}

/** The evening card under Tonight, as iOS's `ForgeTomorrowChargeCard`; read again each minute so it comes and goes on time. */
@Composable
internal fun SleepTomorrowChargeCard(days: List<DailyMetric>, needMin: Double) {
    val estimate by produceState<TomorrowCharge?>(null, days, needMin) {
        while (true) {
            value = withContext(Dispatchers.IO) { TomorrowCharge.read(days, needMin) }
            delay(60_000)
        }
    }
    val e = estimate ?: return
    val colors = Forge.colors
    val name = stringResource(R.string.forge_charge)
    val sleep = durationWords((e.assumedSleepHours * 60).roundToInt())
    val assumes = if (e.sleepNights == 1) stringResource(R.string.forge_h_tomorrow_assumes_last_night, sleep)
        else if (e.sleepNights > 0) pluralStringResource(R.plurals.forge_h_tomorrow_assumes_nights, e.sleepNights, sleep, e.sleepNights)
                  else stringResource(R.string.forge_h_tomorrow_assumes_need, sleep)
    val basis = listOfNotNull(
        assumes,
        if (e.nights == 1) stringResource(R.string.forge_h_tomorrow_estimate_from_last_night)
        else pluralStringResource(R.plurals.forge_h_tomorrow_estimate_from, e.nights, e.nights),
        if (e.building) stringResource(R.string.forge_h_tomorrow_building) else null,
    ).joinToString(" ")
    val range = stringResource(R.string.forge_h_tomorrow_range, name, e.low, e.high)
    val title = stringResource(R.string.forge_h_tomorrow_title)
    val spoken = stringResource(R.string.forge_h_tomorrow_spoken, title, range, basis)
    ForgeCard(Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = spoken }) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            // The range as an arc from its low to its high end, the middle figure inside marked "about": a ring filled
            // to one point would look like a measured score.
            Box(Modifier.size(64.dp), contentAlignment = Alignment.Center) {
                Canvas(Modifier.size(64.dp)) {
                    val stroke = 8.dp.toPx()
                    val inset = stroke / 2
                    val arc = androidx.compose.ui.geometry.Size(size.width - stroke, size.height - stroke)
                    val topLeft = androidx.compose.ui.geometry.Offset(inset, inset)
                    drawArc(colors.charge.copy(alpha = 0.16f), 0f, 360f, false, topLeft, arc, style = Stroke(stroke))
                    drawArc(colors.charge.copy(alpha = 0.55f), -90f + 3.6f * e.low, 3.6f * (e.high - e.low).coerceAtLeast(1),
                            false, topLeft, arc, style = Stroke(stroke, cap = StrokeCap.Round))
                }
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(stringResource(R.string.forge_h_tomorrow_about), style = Forge.type.caption.copy(fontSize = 11.sp),
                         color = colors.textSecondary)
                    Text(e.charge.toString(), style = Forge.type.heroNumber.copy(fontSize = 20.sp, lineHeight = 22.sp),
                         color = colors.charge, maxLines = 1)
                }
            }
            Spacer(Modifier.width(ForgeMetrics.space4))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(title, style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = colors.text)
                Text(range, style = Forge.type.subhead, color = colors.textSecondary)
            }
        }
        Spacer(Modifier.height(ForgeMetrics.space3))
        Box(Modifier.fillMaxWidth().height(ForgeMetrics.hairline).background(colors.divider))
        Spacer(Modifier.height(ForgeMetrics.space3))
        Text(basis, style = Forge.type.caption, color = colors.textSecondary)
    }
}
