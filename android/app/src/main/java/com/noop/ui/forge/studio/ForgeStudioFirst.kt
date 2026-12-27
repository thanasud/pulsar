package com.noop.ui.forge.studio

import android.content.Context
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.core.CoreStudio
import com.noop.core.CoreStudio.int
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.str
import com.noop.core.CoreStudio.strings
import com.noop.core.StudioText
import com.noop.ui.forge.Forge
import com.noop.ui.forge.ForgeCard
import com.noop.ui.forge.ForgeOverlayPage
import com.noop.ui.forge.rememberDataKey
import com.noop.ui.forge.ForgeSegmented
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/*
 * Fork (DX23876), Training Studio on Android: iOS `StudioFirstViews.swift`, train first and plan afterwards. The page
 * with three questions and the one workout they give, and the cards that stand on the Training tab until there is a
 * plan: the workout waiting, the question for the days once it is done, and what the wearer can do after four weeks.
 * Words and rules come from the core (`studio.first.*`, `CoreStudioFirst`).
 *
 * Analysis migration required: no.
 */

private suspend fun first(context: Context, op: String, args: JSONObject = JSONObject()): JSONObject? =
    withContext(Dispatchers.IO) { CoreStudio.call(context, "studio.first.$op", studioHostArgs(context, args)) }

/** Training's one strong button (iOS `StudioFirstButton`). */
@Composable
private fun StudioFirstButton(title: String, enabled: Boolean = true, busy: Boolean = false, symbol: String? = null, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 50.dp).alpha(if (enabled) 1f else 0.5f).clip(CircleShape).background(builderAccent())
            .clickable(enabled = enabled && !busy, role = Role.Button, onClick = onClick),
        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), verticalAlignment = Alignment.CenterVertically) {
        if (busy) CircularProgressIndicator(Modifier.size(20.dp), color = studioOnAccent(), strokeWidth = 2.dp)
        else symbol?.let { Icon(studioSymbol(it), null, tint = studioOnAccent(), modifier = Modifier.size(20.dp)) }
        Text(title, style = Forge.type.headline, color = studioOnAccent())
    }
}

@Composable
private fun QuietButton(title: String, onClick: () -> Unit) {
    TextButton(onClick = onClick, modifier = Modifier.fillMaxWidth().heightIn(min = 44.dp)) {
        Text(title, color = builderAccent(), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold))
    }
}

@Composable
private fun Heading(text: String) {
    Text(text, Modifier.semantics { heading() }, style = Forge.type.title2.copy(fontWeight = FontWeight.Bold), color = Forge.colors.text)
}

// MARK: the way in

/** The first-run moment of the tab: one workout now, a planned week and every other way behind it (iOS `firstPlanCard`). */
@Composable
fun StudioFirstWayIn(onFind: () -> Unit, onWeek: () -> Unit, onOther: () -> Unit) {
    val context = LocalContext.current
    var words by remember { mutableStateOf<JSONObject?>(null) }
    LaunchedEffect(Unit) { words = first(context, "card") }
    val w = words ?: return
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Words(w.optString("title"), w.optString("body"))
            StudioFirstButton(w.optString("start"), onClick = onFind)
            Column {
                QuietButton(StudioText.t("Build my first week"), onWeek)
                QuietButton(StudioText.t("Other ways to start"), onOther)
            }
        }
    }
}

@Composable
private fun Words(title: String, body: String) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Heading(title)
        Text(body, style = Forge.type.subhead, color = Forge.colors.textSecondary)
    }
}

// MARK: the page with the questions

/** iOS `StudioFirstWorkoutSheet`; [onStart] gets the accepted one-workout plan, the caller takes it up and starts it. */
@Composable
fun StudioFirstWorkoutSheet(onStart: (JSONObject) -> Unit, onClose: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var q by remember { mutableStateOf<JSONObject?>(null) }
    var wish by remember { mutableStateOf<String?>(null) }
    var minutes by remember { mutableIntStateOf(30) }
    var place by remember { mutableStateOf("gym") }
    var found by remember { mutableStateOf<JSONObject?>(null) }
    var nothing by remember { mutableStateOf<String?>(null) }
    var searching by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { q = first(context, "questions") }
    Column(Modifier.fillMaxSize().background(Forge.colors.canvas).statusBarsPadding().navigationBarsPadding()) {
        Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            BarButton(StudioText.t("Cancel"), bold = false, onClick = onClose)
        }
        val page = q ?: return@Column
        val wishes = page.optJSONArray("wishes").objects()
        val shown = found
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(24.dp)) {
            if (shown != null) {
                Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    Heading(shown.optString("title"))
                    StudioSessionCard(shown.optJSONObject("card") ?: JSONObject())
                    Text(shown.optString("hint"), style = Forge.type.body, color = Forge.colors.textSecondary)
                }
            } else {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Heading(page.optString("what"))
                    for (pair in wishes.chunked(2)) {
                        Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            for (w in pair) WishTile(w, chosen = wish == w.optString("key"), Modifier.weight(1f).fillMaxHeight()) {
                                wish = w.optString("key"); nothing = null
                            }
                        }
                    }
                }
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Heading(page.optString("time"))
                    val options = page.optJSONArray("minutes")?.let { a -> (0 until a.length()).map { a.optInt(it) } }.orEmpty()
                    ForgeSegmented(page.optJSONArray("minuteLabels").strings(), options.indexOf(minutes).coerceAtLeast(0),
                                   Modifier.fillMaxWidth()) { minutes = options[it] }
                }
                AnimatedVisibility(wishes.firstOrNull { it.optString("key") == wish }?.optBoolean("asksPlace") == true) {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Heading(page.optString("where"))
                        val places = page.optJSONArray("places").objects()
                        ForgeSegmented(places.map { it.optString("title") },
                                       places.indexOfFirst { it.optString("key") == place }.coerceAtLeast(0),
                                       Modifier.fillMaxWidth()) { place = places[it].optString("key") }
                    }
                }
                nothing?.let { Text(it, style = Forge.type.body, color = Forge.colors.textSecondary) }
            }
        }
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            if (shown != null) {
                StudioFirstButton(page.optString("start"), symbol = "play.fill") { shown.optJSONObject("plan")?.let(onStart) }
                QuietButton(page.optString("change")) { found = null }
            } else StudioFirstButton(page.optString("show"), enabled = wish != null, busy = searching) {
                val chosen = wish ?: return@StudioFirstButton
                searching = true
                scope.launch {
                    val answer = first(context, "workout", JSONObject().put("wish", chosen).put("minutes", minutes).put("place", place))
                    searching = false
                    nothing = answer?.str("nothing")
                    found = answer?.takeIf { it.has("plan") }
                }
            }
        }
    }
}

@Composable
private fun WishTile(w: JSONObject, chosen: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val shape = RoundedCornerShape(studioCardRadius)
    Column(modifier.clip(shape).background(Forge.colors.surface)
               .then(if (chosen) Modifier.border(2.dp, builderAccent(), shape) else Modifier)
               .clickable(role = Role.RadioButton, onClick = onClick)
               .semantics(mergeDescendants = true) { selected = chosen }.padding(16.dp),
           verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(studioSymbol(w.str("symbol")), null, tint = studioTint(w.str("tint")), modifier = Modifier.size(28.dp))
        Text(w.optString("title"), style = Forge.type.headline, color = Forge.colors.text)
        Text(w.optString("line"), style = Forge.type.caption, color = Forge.colors.textSecondary)
    }
}

// MARK: the cards of a followed first plan

/**
 * The followed first plan on the Training tab: the workout waiting, the question for the days, or the look back; in the
 * four weeks themselves [week] draws the plan's own card. [starting] is a plan just accepted on the page, taken up and
 * started at once. [onGoOn] opens the quick builder on what the four weeks were.
 */
@Composable
fun StudioFirstCard(revision: Int, starting: JSONObject?, onStarted: () -> Unit, followed: Boolean,
                       onStartRoutine: (String) -> Unit, heartRate: () -> Int?, onGoOn: () -> Unit, onChanged: () -> Unit,
                       week: @Composable () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var state by remember { mutableStateOf<JSONObject?>(null) }
    var guided by remember { mutableStateOf<JSONObject?>(null) }
    var refresh by remember { mutableIntStateOf(0) }
    var working by remember { mutableStateOf(false) }
    // A strength session closes on its own page and cardio elsewhere, so the saved workout itself brings the next card.
    val data = rememberDataKey("strength", "workouts")
    LaunchedEffect(revision, refresh, followed, data) { state = if (followed) first(context, "state") else null }

    suspend fun start(plan: JSONObject?) {
        val answer = first(context, "start", JSONObject().apply { plan?.let { put("plan", it) } }) ?: return
        onChanged()
        when (answer.str("start")) {
            "guided" -> guided = JSONObject().put("session", answer.optJSONObject("session"))
                .put("planId", answer.optString("planId")).put("profile", answer.optJSONObject("profile"))
            "routine" -> answer.str("routineId")?.let(onStartRoutine)
        }
    }
    LaunchedEffect(starting) {
        if (starting != null) { start(starting); onStarted() }
    }
    fun rest() { scope.launch { first(context, "rest"); refresh++; onChanged() } }

    val s = state
    when (s?.str("standing")) {
        "week" -> week()
        "workout" -> ForgeCard(Modifier.fillMaxWidth()) {
            Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Words(s.optString("title"), s.optString("line"))
                s.optJSONObject("card")?.let { StudioSessionCard(it) }
                Column {
                    StudioFirstButton(s.optString("start"), symbol = "play.fill") { scope.launch { start(null) } }
                    QuietButton(s.optString("notNow"), ::rest)
                }
            }
        }
        "askDays" -> AskDays(s, working, onNotNow = ::rest) { days, failed ->
            working = true
            scope.launch {
                val answer = first(context, "weeks", JSONObject().put("days", JSONArray(days.sorted())))
                working = false
                if (answer?.optBoolean("made") == true) { refresh++; onChanged() } else failed(answer?.str("nothing"))
            }
        }
        "through" -> ForgeCard(Modifier.fillMaxWidth()) {
            Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Words(s.optString("title"), s.optString("body"))
                for (gain in s.optJSONArray("gains").objects()) {
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(studioSymbol(gain.str("symbol")), null, tint = builderAccent(), modifier = Modifier.size(22.dp))
                        Text(gain.optString("text"), style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
                    }
                }
                Column {
                    StudioFirstButton(s.optString("goOn"), onClick = onGoOn)
                    QuietButton(s.optString("enough"), ::rest)
                }
            }
        }
    }
    guided?.let { script ->
        ForgeOverlayPage(onDismiss = { guided = null; refresh++; onChanged() }) {
            StudioGuidedSessionView(script = script, heartRate = heartRate, onFinish = { guided = null; refresh++; onChanged() })
        }
    }
}

@Composable
private fun AskDays(s: JSONObject, working: Boolean, onNotNow: () -> Unit, onMake: (Set<Int>, (String?) -> Unit) -> Unit) {
    val suggested = s.optJSONArray("suggested")?.let { a -> (0 until a.length()).map { a.optInt(it) } }.orEmpty()
    var days by remember { mutableStateOf(suggested.toSet()) }
    var nothing by remember { mutableStateOf<String?>(null) }
    val most = s.int("max") ?: 4
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Words(s.optString("title"), s.optString("body"))
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                for (day in s.optJSONArray("weekdays").objects()) {
                    val value = day.optInt("value")
                    val on = value in days
                    Box(Modifier.weight(1f).heightIn(min = 44.dp).clip(CircleShape)
                            .background(if (on) builderAccent() else studioFill())
                            .clickable(role = Role.Checkbox) { days = if (on) days - value else if (days.size < most) days + value else days }
                            .semantics { selected = on; contentDescription = day.optString("name") },
                        contentAlignment = Alignment.Center) {
                        Text(day.optString("short"), maxLines = 1, style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold),
                             color = if (on) studioOnAccent() else Forge.colors.text)
                    }
                }
            }
            nothing?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textSecondary) }
            Column {
                StudioFirstButton(s.optString("start"), enabled = days.isNotEmpty(), busy = working) { onMake(days) { nothing = it } }
                QuietButton(s.optString("notNow"), onNotNow)
            }
        }
    }
}
