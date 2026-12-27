package com.noop.ui.forge

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import com.noop.core.SwiftCore
import com.noop.ui.NoopPrefs
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.time.DayOfWeek
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.format.TextStyle
import java.time.temporal.WeekFields
import java.util.Locale

// Analysis migration required: no. Presentation of the core's `sleep.freeDays` (iOS `ForgeFreeDaySleepCard`); nothing
// is computed here.

/** The wearer's free weekdays under the backup's own key (`FreeDaySleep.settingsKey`), "1,7" with 1 for Sunday. */
private const val FREE_DAYS_KEY = "sleep.freeDays"

/** Where the core leaves a bar's two clock times for the reader's own format. */
private const val FROM_SLOT = "\u0001"
private const val TO_SLOT = "\u0002"

internal object CoreFreeDaySleep {
    data class Bar(val label: String, val onsetMin: Int, val wakeMin: Int, val range: String)
    data class Card(
        val shown: Boolean, val title: String, val headline: String?, val basis: String, val measured: String, val waiting: String?,
        val bars: List<Bar>, val axisFromMin: Int, val axisToMin: Int, val ticks: List<Int>,
        val editTitle: String, val editNote: String, val weekdays: List<Int>, val stored: String,
    )

    /** [toggle] is a weekday just tapped; the answer then carries the setting to keep. */
    fun card(stored: String?, toggle: Int? = null): Card? {
        val args = JSONObject()
        stored?.let { args.put("stored", it) }
        toggle?.let { args.put("toggle", it) }
        val o = SwiftCore.call("sleep.freeDays", args.toString())?.let { runCatching { JSONObject(it) }.getOrNull() } ?: return null
        val bars = o.optJSONArray("bars") ?: return null
        val ticks = o.optJSONArray("ticks") ?: return null
        val days = o.optJSONArray("weekdays") ?: return null
        fun text(key: String): String? = if (!o.has(key) || o.isNull(key)) null else o.optString(key)
        return Card(
            o.optBoolean("shown"), o.optString("title"), text("headline"), o.optString("basis"), o.optString("measured"), text("waiting"),
            (0 until bars.length()).map { bars.getJSONObject(it) }
                .map { Bar(it.optString("label"), it.optInt("onsetMin"), it.optInt("wakeMin"), it.optString("range")) },
            o.optInt("axisFromMin"), o.optInt("axisToMin"), (0 until ticks.length()).map { ticks.getInt(it) },
            o.optString("editTitle"), o.optString("editNote"), (0 until days.length()).map { days.getInt(it) }, o.optString("stored"),
        )
    }
}

/**
 * Nights before free days against nights before work days: the difference in words, both usual nights as bars on one
 * clock axis, and the wearer's own free days to choose. Not there until both kinds have a usual time.
 */
@Composable
internal fun ForgeFreeDaySleepCard() {
    val context = LocalContext.current
    val prefs = remember { NoopPrefs.of(context) }
    val revision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    var editing by rememberSaveable { mutableStateOf(false) }
    var stored by remember { mutableStateOf(prefs.getString(FREE_DAYS_KEY, null)) }
    val scope = rememberCoroutineScope()
    val card by produceState(ForgeTabCache.get<CoreFreeDaySleep.Card>("sleep.freeDays"), revision, stored) {
        value = withContext(Dispatchers.IO) { runCatching { CoreFreeDaySleep.card(stored) }.getOrNull() }
            .also { ForgeTabCache.put("sleep.freeDays", it) }
    }
    val c = card ?: return
    if (!c.shown && !editing) return
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(c.title, style = Forge.type.headline, color = Forge.colors.text, modifier = Modifier.semantics { heading() })
            if (c.headline != null) {
                Text(c.headline, style = Forge.type.body, color = Forge.colors.text)
                FreeDayBars(c)
                Text(c.measured + " " + c.basis, style = Forge.type.caption, color = Forge.colors.textSecondary)
            } else {
                Text(c.waiting.orEmpty(), style = Forge.type.body, color = Forge.colors.textSecondary)
                Text(c.basis, style = Forge.type.caption, color = Forge.colors.textSecondary)
            }
            HorizontalDivider(color = Forge.colors.divider)
            FreeDayChoice(c, editing, onOpen = { editing = !editing }) { weekday ->
                scope.launch {
                    // The core says what the choice is after the tap: one day stays free and one stays a work day.
                    val next = withContext(Dispatchers.IO) { runCatching { CoreFreeDaySleep.card(stored, weekday)?.stored }.getOrNull() }
                        ?: return@launch
                    prefs.edit().putString(FREE_DAYS_KEY, next).apply()
                    stored = next
                }
            }
        }
    }
}

@Composable
private fun FreeDayChoice(c: CoreFreeDaySleep.Card, editing: Boolean, onOpen: () -> Unit, onTap: (Int) -> Unit) {
    val locale = Locale.getDefault()
    // The core counts weekdays 1 Sunday to 7 Saturday; java.time counts Monday as 1.
    fun dayOf(w: Int) = DayOfWeek.of((w + 5) % 7 + 1)
    val first = WeekFields.of(locale).firstDayOfWeek.value % 7 + 1
    val order = (0 until 7).map { (first - 1 + it) % 7 + 1 }
    Row(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onOpen).heightIn(min = 48.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Text(c.editTitle, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
        Spacer(Modifier.width(8.dp))
        Text(order.filter { it in c.weekdays }.joinToString(", ") { dayOf(it).getDisplayName(TextStyle.SHORT, locale) },
             style = Forge.type.subhead, color = Forge.colors.textSecondary, modifier = Modifier.weight(1f),
             textAlign = androidx.compose.ui.text.style.TextAlign.End)
        Icon(if (editing) Icons.Rounded.KeyboardArrowUp else Icons.Rounded.KeyboardArrowDown, null,
             tint = Forge.colors.textTertiary, modifier = Modifier.size(20.dp))
    }
    if (!editing) return
    Row(Modifier.fillMaxWidth()) {
        order.forEach { w ->
            val on = w in c.weekdays
            val name = dayOf(w).getDisplayName(TextStyle.FULL, locale)
            Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                Box(Modifier.size(44.dp).clip(CircleShape).background(if (on) Forge.colors.accent else Forge.colors.inset)
                        .clickable(role = Role.Button) { onTap(w) }
                        .semantics { contentDescription = name; selected = on },
                    contentAlignment = Alignment.Center) {
                    Text(dayOf(w).getDisplayName(TextStyle.NARROW_STANDALONE, locale),
                         style = Forge.type.caption.copy(fontWeight = FontWeight.SemiBold),
                         color = if (on) Forge.colors.onAccent else Forge.colors.textSecondary,
                         modifier = Modifier.clearAndSetSemantics {})
                }
            }
        }
    }
    Text(c.editNote, style = Forge.type.caption, color = Forge.colors.textSecondary)
}

/** The two usual nights on one clock axis with its hours under it. */
@Composable
private fun FreeDayBars(c: CoreFreeDaySleep.Card) {
    val locale = Locale.getDefault()
    val clock = DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(locale)
    // The hour alone in the reader's own way ("22 Uhr", "10 PM").
    val hour = remember(locale) { DateTimeFormatter.ofPattern(android.text.format.DateFormat.getBestDateTimePattern(locale, "j"), locale) }
    fun at(minute: Int): LocalTime = Math.floorMod(minute, 1_440).let { LocalTime.of(it / 60, it % 60) }
    val span = (c.axisToMin - c.axisFromMin).coerceAtLeast(1).toFloat()
    fun fraction(minute: Int) = (minute - c.axisFromMin) / span
    val rest = Forge.colors.rest
    val line = Forge.colors.divider
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        c.bars.forEachIndexed { i, bar ->
            val colour: Color = if (i == 0) rest else rest.copy(alpha = 0.5f)
            Column(Modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(bar.label, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text,
                         modifier = Modifier.weight(1f))
                    Text(bar.range.replace(FROM_SLOT, at(bar.onsetMin).format(clock)).replace(TO_SLOT, at(bar.wakeMin).format(clock)),
                         style = Forge.type.caption, color = Forge.colors.textSecondary)
                }
                Canvas(Modifier.fillMaxWidth().height(20.dp)) {
                    c.ticks.forEach { t ->
                        val x = size.width * fraction(t)
                        drawLine(line, Offset(x, 0f), Offset(x, size.height), 1.dp.toPx())
                    }
                    val h = 12.dp.toPx()
                    val x = size.width * fraction(bar.onsetMin)
                    val w = (size.width * (fraction(bar.wakeMin) - fraction(bar.onsetMin))).coerceAtLeast(8.dp.toPx())
                    drawRoundRect(colour, Offset(x, (size.height - h) / 2), Size(w, h), CornerRadius(h / 2, h / 2))
                }
            }
        }
        Layout(content = {
            c.ticks.forEach { Text(at(it).format(hour), style = Forge.type.caption, color = Forge.colors.textSecondary, maxLines = 1) }
        }, modifier = Modifier.fillMaxWidth().clearAndSetSemantics {}) { items, constraints ->
            val labels = items.map { it.measure(Constraints()) }
            layout(constraints.maxWidth, labels.maxOfOrNull { it.height } ?: 0) {
                // The outer two labels stay inside the card, the rest sit centred under their line.
                labels.forEachIndexed { i, p ->
                    val x = (constraints.maxWidth * fraction(c.ticks[i])).toInt() - p.width / 2
                    p.place(x.coerceIn(0, (constraints.maxWidth - p.width).coerceAtLeast(0)), 0)
                }
            }
        }
    }
}
