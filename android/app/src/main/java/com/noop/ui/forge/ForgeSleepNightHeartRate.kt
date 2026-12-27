package com.noop.ui.forge

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.FavoriteBorder
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.R
import com.noop.core.SwiftCore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * The heart rate around one night as the core reads it (`NightHeartRate`, through `sleep.nightHeartRate`): the half
 * hour before sleep against the usual, and asleep against the waking hours before. Each side is null when its data
 * fall short; nothing is decided on this side.
 */
internal data class NightHeartRateReading(val preSleep: PreSleep?, val dip: Dip?) {
    data class PreSleep(val meanBpm: Int, val usualBpm: Int, val deltaBpm: Int, val nights: Int, val provisional: Boolean)
    data class Dip(val asleepBpm: Int, val awakeBpm: Int, val percentLower: Int, val awakeHours: Double)

    companion object {
        /** Blocking; call off the main thread. */
        fun read(onset: Long, wake: Long): NightHeartRateReading? {
            if (!SwiftCore.available) return null
            val args = JSONObject().put("onset", onset).put("wake", wake)
            val answer = SwiftCore.call("sleep.nightHeartRate", args.toString()) ?: return null
            if (answer.trim() == "null") return null
            return runCatching {
                val o = JSONObject(answer)
                if (o.has("error")) return null
                val pre = o.optJSONObject("preSleep")?.let {
                    PreSleep(it.getInt("meanBpm"), it.getInt("usualBpm"), it.getInt("deltaBpm"), it.getInt("nights"),
                             it.optBoolean("provisional"))
                }
                val dip = o.optJSONObject("dip")?.let {
                    Dip(it.getInt("asleepBpm"), it.getInt("awakeBpm"), it.getInt("percentLower"), it.getDouble("awakeHours"))
                }
                if (pre == null && dip == null) null else NightHeartRateReading(pre, dip)
            }.getOrNull()
        }
    }
}

/** iOS's `ForgeNightHeartRateCard`: absent until the core has read the night, and absent when neither side has data. */
@Composable
internal fun SleepNightHeartRateCard(onset: Long, wake: Long) {
    // The previous night's card stays until this night's reading lands, so stepping through nights does not drop the
    // card and pop it back in; a return to the tab opens on the night's last reading (`ForgeTabCache`).
    val cacheKey = "sleep.nightHr.$onset.$wake"
    val reading by produceState(ForgeTabCache.get<NightHeartRateReading>(cacheKey), onset, wake) {
        value = withContext(Dispatchers.IO) { NightHeartRateReading.read(onset, wake) }
            .also { ForgeTabCache.put(cacheKey, it) }
    }
    val r = reading ?: return
    val colors = Forge.colors
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        SleepSectionTitle(stringResource(R.string.forge_h_hr_title))
        ForgeCard(Modifier.fillMaxWidth()) {
            Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                r.preSleep?.let { p ->
                    val base = when {
                        abs(p.deltaBpm) <= 1 -> pluralStringResource(R.plurals.forge_h_hr_pre_about, p.nights, p.usualBpm, p.nights)
                        p.deltaBpm > 0 -> pluralStringResource(R.plurals.forge_h_hr_pre_above, p.nights, p.deltaBpm, p.usualBpm, p.nights)
                        else -> pluralStringResource(R.plurals.forge_h_hr_pre_below, p.nights, -p.deltaBpm, p.usualBpm, p.nights)
                    }
                    val line = if (p.provisional) base + " " + stringResource(R.string.forge_h_hr_settling) else base
                    HeartRateRow(Icons.Rounded.Bedtime, stringResource(R.string.forge_h_hr_before_sleep), p.meanBpm, line)
                }
                r.dip?.let { d ->
                    val hours = d.awakeHours.roundToInt().coerceAtLeast(1)
                    val line = if (d.percentLower >= 0)
                        pluralStringResource(R.plurals.forge_h_hr_dip_lower, hours, d.percentLower, hours, d.awakeBpm)
                    else pluralStringResource(R.plurals.forge_h_hr_dip_higher, hours, -d.percentLower, hours, d.awakeBpm)
                    HeartRateRow(Icons.Rounded.FavoriteBorder, stringResource(R.string.forge_h_hr_asleep), d.asleepBpm, line)
                }
                Text(stringResource(R.string.forge_h_hr_footnote), style = Forge.type.caption, color = colors.textSecondary)
            }
        }
    }
}

@Composable
private fun HeartRateRow(icon: ImageVector, label: String, bpm: Int, line: String) {
    val colors = Forge.colors
    val spoken = listOf(label, stringResource(R.string.today_driver_value_bpm, bpm), line).joinToString(". ")
    Column(Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = spoken },
           verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, contentDescription = null, tint = colors.textSecondary, modifier = Modifier.size(14.dp))
            Spacer(Modifier.width(4.dp))
            Text(label, style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold), color = colors.textSecondary)
        }
        Row(verticalAlignment = Alignment.Bottom) {
            Text(bpm.toString(), style = Forge.type.title1.copy(fontSize = 24.sp, fontWeight = FontWeight.SemiBold),
                 color = colors.text, maxLines = 1)
            Text("bpm", style = Forge.type.footnote.copy(fontWeight = FontWeight.Medium), color = colors.textSecondary,
                 modifier = Modifier.padding(start = 3.dp, bottom = 4.dp))
        }
        Text(line, style = Forge.type.caption, color = colors.textSecondary)
    }
}
