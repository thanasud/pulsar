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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.R
import com.noop.analytics.VitalBands
import com.noop.core.CoreForgeDisplay
import com.noop.ui.TemperatureUnit
import com.noop.ui.Vital
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.roundToLong

/** The vitals the heart page bands, in the order the Health tab shows them (iOS `Snapshot.bandedKeys`). */
private val BANDED_KEYS = listOf("hrv", "rhr", "spo2", "resp", "skin")

/** The Health tab and the heart page use the same headline and exclude population comparisons from the count. */
@Composable
internal fun vitalRangeHeadline(vitals: List<Vital>): String {
    val scored = vitals.filter { it.key in BANDED_KEYS && it.value != null && it.banding.band != VitalBands.Band.NO_DATA }
    val personal = scored.filter { it.banding.basis == VitalBands.Basis.PERSONAL }
    return when {
        scored.isEmpty() -> stringResource(R.string.forge_health_no_readings)
        personal.isEmpty() -> stringResource(R.string.forge_vb_no_usual)
        else -> stringResource(R.string.forge_vb_counted, personal.count { it.banding.band == VitalBands.Band.IN_RANGE }, personal.size)
    }
}

@Composable
internal fun vitalRecencyText(v: Vital, includeLastNight: Boolean = false): String? {
    if (v.value == null) return null
    val day = v.readingDay?.let { runCatching { LocalDate.parse(it) }.getOrNull() } ?: return null
    val today = com.noop.ui.logicalDayNow()
    return when {
        day.isBefore(today) -> {
            val locale = Locale.getDefault()
            val skeleton = if (day.year == today.year) "dMMM" else "ydMMM"
            val date = day.format(DateTimeFormatter.ofPattern(android.text.format.DateFormat.getBestDateTimePattern(locale, skeleton), locale))
            stringResource(R.string.forge_vb_from, date)
        }
        includeLastNight && day == today -> stringResource(R.string.forge_last_night)
        else -> null
    }
}

/**
 * The heart page's vitals against the wearer's usual, as iOS's `ForgeVitalBandsSection`: the sentence over them, then
 * one band per vital with the night's value large, its distance from the usual and the dot on the band. The vitals are
 * the Health tab's own ([com.noop.ui.latestVitals]), and each band comes from the core (`VitalReadout.usualBand`), so
 * a dot inside the band here is a tile that says "In your range" there.
 */
@Composable
internal fun ForgeVitalBandsSection(vitals: List<Vital>) {
    val colors = Forge.colors
    val banded = BANDED_KEYS.mapNotNull { k -> vitals.firstOrNull { it.key == k } }
    val shown = banded.filter { it.value != null }
    val missing = banded.filter { it.value == null }
    val bands by produceState(emptyMap<String, CoreForgeDisplay.UsualBand>(), shown) {
        value = withContext(Dispatchers.IO) {
            shown.mapNotNull { v -> resolveVitalBand(v)?.let { v.key to it } }.toMap()
        }
    }
    val title = vitalRangeHeadline(shown)
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Column(Modifier.padding(horizontal = ForgeMetrics.space1), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(stringResource(R.string.forge_vb_title), style = Forge.type.subhead.copy(fontWeight = FontWeight.Medium),
                 color = Forge.sceneInk.secondary)
            Text(title, style = Forge.type.title2.copy(fontWeight = FontWeight.Bold), color = Forge.sceneInk.text,
                 modifier = Modifier.semantics { heading() })
        }
        if (shown.isNotEmpty()) {
            ForgeCard(Modifier.fillMaxWidth(), contentPadding = 16.dp) {
                Column {
                    shown.forEachIndexed { i, v ->
                        if (i > 0) Box(Modifier.fillMaxWidth().height(ForgeMetrics.hairline).background(colors.divider))
                        VitalBandRow(v, bands[v.key])
                    }
                    if (missing.isNotEmpty()) {
                        Box(Modifier.fillMaxWidth().height(ForgeMetrics.hairline).background(colors.divider))
                        Text(stringResource(R.string.forge_vb_missing, missing.joinToString(", ") { it.label }),
                             style = Forge.type.caption, color = colors.textTertiary, modifier = Modifier.padding(vertical = 14.dp))
                    }
                }
            }
            // How to read the bands, once, under them. Where any band is still the typical adult range, it says so.
            val typical = shown.any { bands[it.key]?.personal == false }
            Text(stringResource(if (typical) R.string.forge_vb_foot_typical else R.string.forge_vb_foot_personal),
                 style = Forge.type.caption, color = Forge.sceneInk.secondary,
                 modifier = Modifier.padding(horizontal = ForgeMetrics.space1))
        }
    }
}

/** A band can be shown only when its verdict and reference agree with the reading. */
internal fun resolveVitalBand(v: Vital): CoreForgeDisplay.UsualBand? {
    val value = v.value ?: return null
    val band = CoreForgeDisplay.usualBand(v.key, value, v.bandHistory) ?: return null
    return band.takeIf {
        it.inside == (v.banding.band == VitalBands.Band.IN_RANGE) &&
            it.personal == (v.banding.basis == VitalBands.Basis.PERSONAL)
    }
}

/** One vital on its band: the name quiet, the value large, how far it sits from the usual, and the dot on the band. */
@Composable
internal fun VitalBandRow(v: Vital, band: CoreForgeDisplay.UsualBand?, isAlert: Boolean = false) {
    val colors = Forge.colors
    val context = LocalContext.current
    val value = v.value ?: return
    val fahrenheit = v.key == "skin" && com.noop.ui.UnitPrefs.temperature(context) == TemperatureUnit.FAHRENHEIT
    val recency = vitalRecencyText(v, includeLastNight = isAlert)
    // One word, read before the number. The same inside the dot's colour reads, so the word and the dot cannot disagree.
    val verdict = band?.let { b ->
        when {
            b.inside -> stringResource(R.string.forge_vb_normal) to true
            value > (b.usual ?: ((b.low + b.high) / 2)) -> stringResource(R.string.forge_vb_higher) to false
            else -> stringResource(R.string.forge_vb_lower) to false
        }
    } ?: if (isAlert) stringResource(R.string.forge_h_off_typical) to false else null
    val deviation = if (isAlert && band == null) "" else deviationText(v, band, value, fahrenheit)
    val label = v.label
    Column(Modifier.padding(vertical = if (isAlert) 0.dp else 14.dp).clearAndSetSemantics {
        contentDescription = listOfNotNull(label, listOf(v.format(value), v.unit).joinToString(" "), deviation, verdict?.first, recency)
            .filter { it.isNotBlank() }.joinToString(", ")
    }, verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(label, style = if (isAlert) Forge.type.headline else Forge.type.subhead.copy(fontWeight = FontWeight.Medium),
                 color = if (isAlert) colors.text else colors.textSecondary,
                 modifier = Modifier.weight(1f))
            recency?.takeUnless { isAlert }?.let {
                Text(it, style = Forge.type.caption, color = colors.textTertiary, maxLines = 1)
                Spacer(Modifier.width(8.dp))
            }
            verdict?.let { (word, inside) ->
                val ink = if (isAlert) colors.text else if (inside) colors.charge else colors.effort
                Text(word, style = Forge.type.caption.copy(fontWeight = FontWeight.SemiBold), color = ink, maxLines = 1,
                     modifier = Modifier.background(ink.copy(alpha = 0.14f), CircleShape).padding(horizontal = 8.dp, vertical = 3.dp))
            }
        }
        Row(verticalAlignment = Alignment.Bottom) {
            Text(v.format(value), style = Forge.type.heroNumber.copy(fontSize = 30.sp, lineHeight = 34.sp), color = colors.text, maxLines = 1)
            Spacer(Modifier.width(4.dp))
            Text(v.unit, style = Forge.type.footnote.copy(fontWeight = FontWeight.Medium), color = colors.textSecondary,
                 modifier = Modifier.padding(bottom = 4.dp))
            Spacer(Modifier.weight(1f))
            Text(deviation, style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold), maxLines = 1,
                 color = if (isAlert) colors.text else if (band != null && !band.inside) colors.effort else colors.textSecondary,
                 modifier = Modifier.padding(bottom = 4.dp))
        }
        band?.let { UsualBandTrack(it, usesAccent = isAlert) }
        if (isAlert && recency != null) {
            Text(recency, style = Forge.type.caption, color = colors.textSecondary)
        }
    }
}

/** "+4 bpm vs usual", "Right at your usual", or the typical range while there is no usual yet (iOS `deviationText`). */
@Composable
private fun deviationText(v: Vital, band: CoreForgeDisplay.UsualBand?, value: Double, fahrenheit: Boolean): String {
    band ?: return v.rangeCaption ?: ""
    val decimals = if (v.key == "resp" || v.key == "skin") 1 else 0
    val unit = if (v.key == "skin") (if (fahrenheit) "°F" else "°C") else v.unit
    fun figure(x: Double) = String.format(Locale.getDefault(), "%.${decimals}f", x)
    band.usual?.let { usual ->
        val offset = value - usual
        val shown = if (fahrenheit) offset * 9 / 5 else offset
        // Judged on the figure as printed: a change that rounds to nothing reads as none, not as "+0".
        if ((abs(shown) * 10.0.pow(decimals)).roundToLong() == 0L) return stringResource(R.string.forge_vb_right_at)
        return stringResource(R.string.forge_vb_vs_usual, (if (shown > 0) "+" else "−") + figure(abs(shown)) + " " + unit)
    }
    fun edge(c: Double) = figure(if (!fahrenheit) c else if (VitalBands.isAbsoluteSkinTemp(band.low)) c * 9 / 5 + 32 else c * 9 / 5)
    val span = stringResource(R.string.forge_vb_span, edge(band.low), edge(band.high))
    return stringResource(R.string.forge_vb_typical, "$span $unit")
}

/** A value on a shaded band, as iOS's `ForgeUsualBandTrack`: the track, the band, the usual as a short upright mark and
 *  the value as a dot, green inside the band and orange outside it. */
@Composable
internal fun UsualBandTrack(band: CoreForgeDisplay.UsualBand, usesAccent: Boolean) {
    val colors = Forge.colors
    val fill = colors.inset
    val ink = if (usesAccent) colors.textSecondary else colors.charge
    val dot = if (usesAccent) colors.accent else if (band.inside) colors.charge else colors.effort
    val ring = colors.surface
    Canvas(Modifier.fillMaxWidth().height(18.dp)) {
        val w = size.width
        val mid = size.height / 2
        fun x(p: Double) = (w * p / 100).toFloat()
        drawRoundRect(fill, Offset(0f, mid - 3.dp.toPx()), Size(w, 6.dp.toPx()), CornerRadius(3.dp.toPx()))
        val bandW = maxOf(8.dp.toPx(), x(band.bandHigh - band.bandLow))
        val bandX = x(band.bandLow).coerceIn(0f, maxOf(0f, w - 8.dp.toPx()))
        drawRoundRect(ink.copy(alpha = 0.24f), Offset(bandX, mid - 6.dp.toPx()), Size(bandW, 12.dp.toPx()), CornerRadius(6.dp.toPx()))
        band.usualPosition?.let { u ->
            val ux = (x(u) - 1.5.dp.toPx()).coerceIn(0f, w - 3.dp.toPx())
            drawRoundRect(ink.copy(alpha = 0.55f), Offset(ux, 0f), Size(3.dp.toPx(), size.height), CornerRadius(1.5.dp.toPx()))
        }
        val r = 8.dp.toPx()
        val cx = x(band.position).coerceIn(r, w - r)
        drawCircle(ring, r, Offset(cx, mid))
        drawCircle(dot, r - 2.dp.toPx(), Offset(cx, mid))
    }
}
