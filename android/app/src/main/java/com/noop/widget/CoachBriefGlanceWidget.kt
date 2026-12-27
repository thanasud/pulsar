package com.noop.widget

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.LocalContext
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import com.noop.R
import com.noop.core.CoreWidgetAge
import com.noop.ui.logicalDay
import java.text.DateFormat
import java.time.Instant
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.Date
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * The stored coach brief and when it was written, for the Coach Brief widget and Forge Today (iOS `WidgetCoachBrief`):
 * neither may show an old brief as today's. One names its day, the other leaves it out.
 */
internal data class StoredCoachBrief(val text: String, val writtenMs: Long) {
    private fun day(zone: ZoneId): String? =
        writtenMs.takeIf { it > 0L }?.let { logicalDay(Instant.ofEpochMilli(it).atZone(zone)).toString() }

    /** Written on the app's day of [now], which rolls at 04:00. A brief without its moment cannot claim that. */
    fun isToday(now: ZonedDateTime = ZonedDateTime.now()): Boolean = day(now.zone) == logicalDay(now).toString()

    /** The first sentence without its bold marks. */
    val firstSentence: String get() {
        val line = text.replace("**", "").trim().lineSequence().first()
        val end = line.indexOfFirst { it == '.' || it == '!' || it == '?' }
        return if (end >= 0) line.substring(0, end + 1) else line
    }

    /** Its time while it is today's, its day afterwards, in the score widgets' words ([CoreWidgetAge]). */
    fun stamp(context: Context): String? {
        if (writtenMs <= 0L) return null
        if (isToday()) return DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(writtenMs))
        val age = runCatching {
            CoreWidgetAge.read(scoreDay = day(ZoneId.systemDefault()), chargeDay = null, restDay = null, asOfSec = writtenMs / 1000)
        }.getOrNull()?.charge
        // Without an answer from the core the date itself still says that it is not today's.
        return age?.let { CoreWidgetAge.words(context, it) } ?: DateFormat.getDateInstance(DateFormat.SHORT).format(Date(writtenMs))
    }

    companion object {
        fun load(context: Context): StoredCoachBrief? {
            val prefs = context.getSharedPreferences("noop_widget", Context.MODE_PRIVATE)
            val text = prefs.getString("coachBriefText", null)?.trim()?.takeIf { it.isNotEmpty() } ?: return null
            return StoredCoachBrief(text, prefs.getLong("coachBriefDateMs", 0L))
        }
    }
}

/**
 * K10: Home-screen widget showing the stored Coach morning brief (Android twin of the iOS
 * `CoachBriefWidget`). Renders purely from the `noop_widget` SharedPreferences — no network,
 * no DB. The brief is generated on a schedule by [com.noop.ui.CoachBriefScheduler] (K5) and
 * mirrored into the widget's prefs via `publishToWidget`. Tap → opens the app.
 *
 * Design contract (PRD-K10 + D8): the widget reads STORED brief text, NEVER calls the network.
 * The brief text is generated on-device on a schedule, not live-networked in the widget.
 */
class CoachBriefGlanceWidget : GlanceAppWidget() {

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val brief = StoredCoachBrief.load(context)
        // Glance runs this on the main thread, and the day's words come from the core.
        val stamp = withContext(Dispatchers.IO) { brief?.stamp(context) }
        val dark = WidgetTheme.isDark(context)
        provideContent { CoachBriefWidgetContent(brief?.text, stamp, dark) }
    }
}

@Composable
private fun CoachBriefWidgetContent(briefText: String?, stamp: String?, dark: Boolean) {
    val context = LocalContext.current
    val surface = ColorProvider(if (dark) Color(0xFF0A1322) else Color(0xFFF4F1EA))
    val textPrimary = ColorProvider(if (dark) Color(0xFFF4F6F8) else Color(0xFF1A2230))
    val textSecondary = ColorProvider(if (dark) Color(0xFF8A94A4) else Color(0xFF7C8696))
    val accent = ColorProvider(if (dark) Color(0xFFE8B84B) else Color(0xFFB07D17))

    Column(
        modifier = GlanceModifier
            .fillMaxSize()
            .background(surface)
            .cornerRadius(16.dp)
            .clickable(openPageAction(context, WidgetPage.Coach))
            .padding(horizontal = 14.dp, vertical = 12.dp),
        horizontalAlignment = Alignment.Start,
        verticalAlignment = Alignment.Top,
    ) {
        // Header: "Coach Brief" and its time, or its day once it is not today's
        Row(
            modifier = GlanceModifier.fillMaxWidth(),
            horizontalAlignment = Alignment.Start,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = context.getString(R.string.coach_brief_widget_title),
                style = TextStyle(color = accent, fontSize = 13.sp, fontWeight = FontWeight.Bold),
            )
            Spacer(modifier = GlanceModifier.defaultWeight())
            if (stamp != null) {
                Text(
                    text = stamp,
                    style = TextStyle(color = textSecondary, fontSize = 11.sp),
                )
            }
        }
        Spacer(modifier = GlanceModifier.height(8.dp))
        if (briefText == null) {
            Text(
                text = context.getString(R.string.coach_brief_widget_empty),
                style = TextStyle(color = textSecondary, fontSize = 14.sp, fontWeight = FontWeight.Medium),
            )
            Spacer(modifier = GlanceModifier.height(4.dp))
            Text(
                text = context.getString(R.string.coach_brief_widget_enable),
                style = TextStyle(color = textSecondary, fontSize = 11.sp),
            )
        } else {
            // Show the first few lines of the brief, capped so it fits the widget.
            val displayText = briefText.lines().filter { it.isNotBlank() }.take(4).joinToString("\n")
            Text(
                text = displayText,
                style = TextStyle(color = textPrimary, fontSize = 12.sp),
            )
        }
    }
}
