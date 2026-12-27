package com.noop.widget

import android.appwidget.AppWidgetManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.longPreferencesKey
import androidx.glance.ColorFilter
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.LocalContext
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetManager
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.action.actionSendBroadcast
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.appwidget.state.updateAppWidgetState
import androidx.glance.background
import androidx.glance.currentState
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxHeight
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.size
import androidx.glance.layout.width
import androidx.glance.semantics.contentDescription
import androidx.glance.semantics.semantics
import androidx.glance.state.GlanceStateDefinition
import androidx.glance.state.PreferencesGlanceStateDefinition
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import com.noop.R
import com.noop.analytics.ClockFormat
import com.noop.core.CoreQuickLog
import com.noop.ui.AppLanguagePrefs
import com.noop.ui.ClockPrefs
import com.noop.ui.MainActivity
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * The Log widget, as iOS's `NOOPLogWidget`: up to four entries the wearer chooses, each logged with one tap without
 * opening NOOP. It draws the tiles the core worded (`QuickLog.board`), kept in the widgets' preferences, so it stands
 * after a restart before the app ran. A tile's token names what was on screen: the tap is stored under it and the tile
 * gets a new one, so one tile tapped twice logs once (`QuickLogTapReceiver`).
 */
object QuickLogWidgets {
    private const val PREFS = "noop_widget"
    private const val KEY = "quickLogWidget"
    private fun idsKey(id: Int) = "quickLogWidgetIds.$id"
    const val MAX = 4
    /** Nothing chosen starts with these; a medication shows on the home screen only when the wearer picks it. */
    private val START = listOf(CoreQuickLog.COFFEE, CoreQuickLog.WATER, CoreQuickLog.MOOD)

    data class Face(val value: Int, val emoji: String, val word: String)
    data class Tile(val id: String, val name: String, val detail: String?, val amount: Double?, val unit: String?,
                    val medication: Boolean, val faces: List<Face>, val loggedAt: Long?, val logged: Boolean,
                    val tally: String?, val scale: Int?, val token: String)
    data class Payload(val validUntil: Long, val tiles: List<Tile>) {
        /** A tile as it reads now: after the day turned, nothing is logged yet. */
        fun tile(id: String, nowSec: Long): Tile? = tiles.firstOrNull { it.id == id }?.let {
            if (nowSec < validUntil) it else it.copy(loggedAt = null, logged = false, tally = null, scale = null)
        }
    }

    private fun prefs(context: Context) = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun chosen(context: Context, widgetId: Int): List<String> =
        prefs(context).getString(idsKey(widgetId), null)?.split('\n')?.filter { it.isNotEmpty() }?.takeIf { it.isNotEmpty() } ?: START

    fun choose(context: Context, widgetId: Int, ids: List<String>) {
        prefs(context).edit().putString(idsKey(widgetId), ids.take(MAX).joinToString("\n")).commit()
    }

    fun forget(context: Context, widgetIds: IntArray) {
        prefs(context).edit().apply { widgetIds.forEach { remove(idsKey(it)) } }.apply()
    }

    private fun placed(context: Context): Boolean = AppWidgetManager.getInstance(context)
        .getAppWidgetIds(ComponentName(context, QuickLogWidgetReceiver::class.java)).isNotEmpty()

    fun stored(context: Context): Payload? = runCatching {
        val o = JSONObject(prefs(context).getString(KEY, null) ?: return null)
        fun str(j: JSONObject, k: String) = if (j.isNull(k)) null else j.optString(k)
        val tiles = o.getJSONArray("tiles")
        Payload(o.getLong("validUntil"), (0 until tiles.length()).map { tiles.getJSONObject(it) }.map { t ->
            val faces = t.getJSONArray("faces")
            Tile(t.getString("id"), t.getString("name"), str(t, "detail"), if (t.isNull("amount")) null else t.getDouble("amount"),
                 str(t, "unit"), t.optBoolean("medication"),
                 (0 until faces.length()).map { faces.getJSONObject(it) }.map { Face(it.getInt("value"), it.getString("emoji"), it.getString("word")) },
                 if (t.isNull("loggedAt")) null else t.getLong("loggedAt"), t.optBoolean("logged"), str(t, "tally"),
                 if (t.isNull("scale")) null else t.getInt("scale"), t.getString("token"))
        })
    }.getOrNull()

    /**
     * Rebuilds the tiles from the core. [spent] is the token just stored: its tile gets a new one and, for water, which
     * keeps no time per drink on Android, the time of the tap. Blocking reads; call off the main thread.
     */
    @Synchronized
    private fun rebuild(context: Context, spent: String?, at: Long?): Boolean {
        val board = CoreQuickLog.board(context) ?: return false
        val before = stored(context)
        val now = System.currentTimeMillis() / 1000L
        val tiles = board.items.map { i ->
            val old = before?.tiles?.firstOrNull { it.id == i.id }
            val mine = old != null && old.token == spent
            val water = i.id == CoreQuickLog.WATER
            val time = if (!water) i.loggedAt else if (mine) at else old?.loggedAt?.takeIf { i.logged && now < (before?.validUntil ?: 0) }
            JSONObject().put("id", i.id).put("name", i.name).put("detail", i.detail ?: JSONObject.NULL)
                .put("amount", i.amount ?: JSONObject.NULL).put("unit", i.unit ?: JSONObject.NULL).put("medication", i.medication)
                .put("faces", JSONArray(i.steps.map { JSONObject().put("value", it.value).put("emoji", it.emoji).put("word", it.word) }))
                .put("loggedAt", time ?: JSONObject.NULL).put("logged", i.logged).put("tally", i.tally ?: JSONObject.NULL)
                .put("scale", i.scale ?: JSONObject.NULL)
                .put("token", if (old == null || mine) UUID.randomUUID().toString() else old.token)
        }
        val text = JSONObject().put("validUntil", board.validUntil).put("tiles", JSONArray(tiles)).toString()
        if (prefs(context).getString(KEY, null) == text) return false
        prefs(context).edit().putString(KEY, text).commit()
        return true
    }

    /** Brings the tiles up to date when the app comes to the front or leaves it. */
    suspend fun refresh(context: Context, redrawAfter: Boolean = true) {
        val app = context.applicationContext
        if (!placed(app)) return
        runCatching { com.noop.core.CoreRead.open(app) }
        if (rebuild(app, null, null) && redrawAfter) redraw(app)
    }

    /** [refresh] from a place that cannot wait for it. */
    fun refreshSoon(context: Context) {
        CoroutineScope(SupervisorJob() + Dispatchers.IO).launch { runCatching { refresh(context) } }
    }

    /** What the configuration page lists, read now; the stored tiles when the core does not answer. */
    fun choices(context: Context): List<Tile> {
        val app = context.applicationContext
        runCatching { com.noop.core.CoreRead.open(app) }
        runCatching { rebuild(app, null, null) }
        return stored(app)?.tiles.orEmpty()
    }

    /** One tap: stored in the store that owns the entry, then the tile is drawn with its tick and time. */
    suspend fun tap(context: Context, id: String, token: String, scale: Int?) {
        val app = context.applicationContext
        val tile = stored(app)?.tiles?.firstOrNull { it.id == id } ?: return
        com.noop.core.CoreRead.open(app)
        // Another face right after the first corrects the mood; it replaces, so it needs no pause.
        val receipt = CoreQuickLog.log(app, id, token, tile.amount, tile.unit, scale, current = tile.token,
                                       loggedAt = if (scale == null) tile.loggedAt else null)
        // Not stored: the tile keeps its token and shows no tick, so the same tap can be made again. A tap on an
        // older drawing stored nothing either; it only draws what is logged already.
        if (receipt != null) rebuild(app, token, receipt.at.takeIf { receipt.logged })
        redraw(app)
    }

    internal val STAMP = longPreferencesKey("quickLogRedraw")

    /** A new stamp in each widget's Glance state makes a running session recompose (see `WeightWidgets.redraw`). */
    suspend fun redraw(context: Context) {
        val manager = GlanceAppWidgetManager(context)
        val stamp = System.nanoTime()
        runCatching {
            manager.getGlanceIds(QuickLogWidget::class.java).forEach { id ->
                updateAppWidgetState(context, id) { it[STAMP] = stamp }
                QuickLogWidget().update(context, id)
            }
        }
    }
}

class QuickLogWidget : GlanceAppWidget() {
    override val stateDefinition: GlanceStateDefinition<*> = PreferencesGlanceStateDefinition

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val dark = WidgetTheme.isDark(context)
        val widgetId = runCatching { GlanceAppWidgetManager(context).getAppWidgetId(id) }.getOrDefault(-1)
        // The first widget placed finds no tiles yet: word them once here, off the main thread.
        if (QuickLogWidgets.stored(context) == null) withContext(Dispatchers.IO) {
            runCatching { QuickLogWidgets.refresh(context, redrawAfter = false) }
        }
        provideContent {
            currentState<Preferences>()[QuickLogWidgets.STAMP]  // read so a redraw's new stamp recomposes this
            val payload = QuickLogWidgets.stored(context)
            val now = System.currentTimeMillis() / 1000L
            Content(QuickLogWidgets.chosen(context, widgetId).mapNotNull { payload?.tile(it, now) }, dark)
        }
    }

    @Composable
    private fun Content(tiles: List<QuickLogWidgets.Tile>, dark: Boolean) {
        val context = LocalContext.current
        val open = Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
        Column(GlanceModifier.fillMaxSize().background(if (dark) Color(0xFF0A1322) else Color(0xFFF7F5F0)).cornerRadius(18.dp)
                   .clickable(actionStartActivity(open)).padding(10.dp)) {
            if (tiles.isEmpty()) {
                Text(AppLanguagePrefs.wrap(context).getString(R.string.ql_widget_empty),
                     style = TextStyle(color = secondary(dark), fontSize = 12.sp))
                return@Column
            }
            val plain = tiles.filter { it.faces.isEmpty() }
            val mood = tiles.firstOrNull { it.faces.isNotEmpty() }
            // Four without a mood stand two by two; beside the faces there is one row of up to three, as on iOS.
            val rows = if (mood == null && plain.size == QuickLogWidgets.MAX) plain.chunked(2) else listOf(plain).filter { it.isNotEmpty() }
            rows.forEachIndexed { index, row ->
                if (index > 0) Spacer(GlanceModifier.height(8.dp))
                Row(GlanceModifier.fillMaxWidth().defaultWeight()) {
                    row.forEachIndexed { i, tile ->
                        if (i > 0) Spacer(GlanceModifier.width(8.dp))
                        TileButton(tile, dark, GlanceModifier.defaultWeight().fillMaxHeight())
                    }
                }
            }
            if (mood != null) {
                if (rows.isNotEmpty()) Spacer(GlanceModifier.height(8.dp))
                Row(GlanceModifier.fillMaxWidth().height(48.dp).background(tileColour(dark)).cornerRadius(14.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    mood.faces.forEach { face ->
                        val on = mood.scale == face.value
                        Box(GlanceModifier.defaultWeight().fillMaxHeight().cornerRadius(14.dp)
                                .background(if (on) accent(dark).copy(alpha = 0.28f) else Color.Transparent)
                                .semantics { contentDescription = listOf(mood.name, face.word).joinToString(": ") }
                                .clickable(actionSendBroadcast(QuickLogTapReceiver.intent(context, mood, face.value))),
                            contentAlignment = Alignment.Center) {
                            Text(face.emoji, style = TextStyle(fontSize = 22.sp))
                        }
                    }
                }
            }
        }
    }

    /** One entry. Its second line is what a tap enters, then the tick and the time it was logged. */
    @Composable
    private fun TileButton(tile: QuickLogWidgets.Tile, dark: Boolean, modifier: GlanceModifier) {
        val context = LocalContext.current
        val words = AppLanguagePrefs.wrap(context)
        val time = tile.loggedAt?.let {
            SimpleDateFormat(ClockFormat.hourMinutePattern(ClockPrefs.uses24Hour(context)), Locale.getDefault()).format(Date(it * 1000L))
        }
        val line = if (tile.logged) "✓ " + (listOfNotNull(time, tile.tally).joinToString(" ").ifEmpty { words.getString(R.string.ql_logged) })
                   else tile.detail ?: words.getString(R.string.ql_tap_to_log)
        val icon = when {
            tile.id == CoreQuickLog.COFFEE -> R.drawable.ic_log_coffee
            tile.id == CoreQuickLog.WATER -> R.drawable.ic_shortcut_water
            tile.medication -> R.drawable.ic_log_medication
            else -> R.drawable.ic_log_entry
        }
        Column(modifier.background(tileColour(dark)).cornerRadius(14.dp).padding(10.dp)
                   .clickable(actionSendBroadcast(QuickLogTapReceiver.intent(context, tile, null)))) {
            Image(ImageProvider(icon), contentDescription = null, modifier = GlanceModifier.size(20.dp),
                  colorFilter = ColorFilter.tint(ColorProvider(accent(dark))))
            Spacer(GlanceModifier.defaultWeight())
            Text(tile.name, maxLines = 1, style = TextStyle(color = ColorProvider(if (dark) Color(0xFFF4F6F8) else Color(0xFF1A2230)),
                                                            fontSize = 13.sp, fontWeight = FontWeight.Bold))
            Text(line, maxLines = 1, style = TextStyle(color = secondary(dark), fontSize = 11.sp))
        }
    }

    // The widgets' own colours, as in `WeightWidgets`: Glance reads no Compose theme.
    private fun tileColour(dark: Boolean) = if (dark) Color(0xFF16233A) else Color(0xFFFFFFFF)
    private fun accent(dark: Boolean) = if (dark) Color(0xFF60A0E0) else Color(0xFF2F6FB3)
    private fun secondary(dark: Boolean) = ColorProvider(if (dark) Color(0xFFA3ACBA) else Color(0xFF5E6878))
}

class QuickLogWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = QuickLogWidget()

    override fun onDeleted(context: Context, appWidgetIds: IntArray) {
        super.onDeleted(context, appWidgetIds)
        QuickLogWidgets.forget(context, appWidgetIds)
    }
}

/**
 * A tap on the Log widget. A manifest receiver, so Android starts NOOP for it when it is not running, also after a
 * restart. What was tapped stands in the intent's address, which keeps every tile's and every token's intent apart.
 */
class QuickLogTapReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val path = intent.data?.takeIf { it.scheme == SCHEME }?.pathSegments ?: return
        val id = path.getOrNull(0) ?: return
        val token = path.getOrNull(1) ?: return
        val scale = path.getOrNull(2)?.toIntOrNull()?.takeIf { it in 1..5 }
        val pending = goAsync()
        CoroutineScope(SupervisorJob() + Dispatchers.IO).launch {
            try { QuickLogWidgets.tap(context, id, token, scale) }
            catch (e: Exception) { android.util.Log.w("QuickLogWidget", "tap failed: ${e.javaClass.simpleName}") }
            finally { pending.finish() }
        }
    }

    companion object {
        private const val SCHEME = "noop-log"
        internal fun intent(context: Context, tile: QuickLogWidgets.Tile, scale: Int?): Intent =
            Intent(context, QuickLogTapReceiver::class.java).setData(
                Uri.Builder().scheme(SCHEME).authority("tile").appendPath(tile.id).appendPath(tile.token)
                    .appendPath((scale ?: 0).toString()).build())
    }
}
