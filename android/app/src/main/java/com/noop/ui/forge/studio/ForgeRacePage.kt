package com.noop.ui.forge.studio

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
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
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.core.CoreRace
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.str
import com.noop.core.StudioText
import com.noop.ui.forge.Forge
import com.noop.ui.forge.ForgeCard
import com.noop.ui.forge.ForgeLinesLoading
import com.noop.ui.forge.ForgeOverlayHost
import com.noop.ui.forge.ForgeOverlayPage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

/*
 * Fork (DX23876), Training Studio on Android: iOS `RacePageView.swift` (`RacePageView`,
 * `RaceLineCard`, `TrainingWeatherLine`). Every word, number and order comes from the core (`studio.race.page`,
 * shared `RacePage`); this file only loads and lays out.
 */

/**
 * The race page (G36): how long, how to pace it, what to eat, the weather and what to do this week. [onChanged] gets
 * the plan as the core stored it after an answer given here.
 */
@Composable
fun RacePageView(plan: JSONObject, goalId: String?, onClose: () -> Unit, onChanged: (JSONObject) -> Unit = {}) {
    // A host of its own, so the page keeps its place while the shoes or the sweat test open over it.
    ForgeOverlayHost { RacePageBody(plan, goalId, onClose, onChanged) }
}

@Composable
private fun RacePageBody(plan: JSONObject, goalId: String?, onClose: () -> Unit, onChanged: (JSONObject) -> Unit) {
    val context = LocalContext.current
    val density = LocalDensity.current
    val scope = rememberCoroutineScope()
    var shown by remember { mutableStateOf(plan) }
    var page by remember { mutableStateOf<JSONObject?>(null) }
    var failed by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var photoGone by remember { mutableStateOf(false) }
    var setupStep by remember { mutableStateOf<Int?>(null) }
    var sub by remember { mutableStateOf<String?>(null) }
    var notice by remember { mutableStateOf<String?>(null) }
    val goal = goalId ?: page?.optString("goalId")
    fun args() = JSONObject().put("plan", shown).apply { goal?.let { put("goalId", it) } }

    suspend fun load() {
        val read = CoreRace.call(context, "page", args().put("busy", busy))?.optJSONObject("page")
        page = read
        failed = read == null
    }
    suspend fun fetch() {
        busy = true
        load()
        CoreRace.refreshWeather(context)
        busy = false
        load()
    }
    fun store(plan: JSONObject?) { if (plan != null) { shown = plan; onChanged(plan) } }
    LaunchedEffect(shown) {
        load()
        if (CoreRace.refreshWeather(context)) load()
    }

    // What is still missing for this race, null without a target time. It reads many workouts, so it comes after the page.
    var radar by remember { mutableStateOf<JSONObject?>(null) }
    LaunchedEffect(shown, goal) {
        if (goal != null) radar = withContext(Dispatchers.IO) { com.noop.core.CoreSensors.radar(context, shown, goal) }
    }

    fun act(action: JSONObject) {
        when (action.optString("kind")) {
            "setup" -> setupStep = action.optInt("step", 0)
            "allowWeather", "denyWeather" -> scope.launch {
                val on = action.optString("kind") == "allowWeather"
                CoreRace.call(context, "weatherConsent", JSONObject().put("on", on))
                if (on) fetch() else load()
            }
            "fetchWeather" -> scope.launch { fetch() }
            "trainingPlace" -> scope.launch {
                val stored = CoreRace.call(context, "place", args())?.optJSONObject("plan")
                notice = if (stored == null) StudioText.t("No recorded route yet. Record one with GPS, or add the race's GPX file.") else null
                store(stored)
            }
            "share" -> page?.optJSONObject("sheet")?.let { sheet -> scope.launch { RaceSheetPdf.share(context, sheet) } }
            "shoes", "sweat" -> sub = action.optString("kind")
        }
    }

    StudioPhotoPage(title = page?.optString("title") ?: "", photoGone = photoGone || page == null, onClose = onClose,
                    action = page?.let { p -> Triple("slider.horizontal.3", p.optString("editTitle"), { setupStep = 0 }) }) {
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
            val p = page
            if (p == null) {
                Box(Modifier.padding(16.dp).padding(top = 72.dp)) {
                    if (failed) Text(StudioText.t("This race could not be read. Go back and open it again."), style = Forge.type.body, color = Forge.colors.textSecondary)
                    else ForgeCard(Modifier.fillMaxWidth(), contentPadding = 16.dp) { ForgeLinesLoading(lines = 6) }
                }
                return@Column
            }
            StudioPhotoHeader(photo = p.optString("photo"), title = p.optString("title"), eyebrow = p.str("subtitle"), height = 340.dp,
                figures = p.optJSONArray("figures").objects().map { it.optString("value") to it.optString("label") },
                modifier = Modifier.onGloballyPositioned { photoGone = it.boundsInWindow().bottom < with(density) { 100.dp.toPx() } })
            Column(Modifier.padding(16.dp).padding(top = 8.dp).navigationBarsPadding(), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                notice?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textSecondary) }
                for (card in p.optJSONArray("cards").objects()) {
                    if (card.optString("kind") == "radar") radar?.let { TrainingRadarCard(it) }
                    else RaceCard(card, onAction = ::act, onChoice = { k ->
                        scope.launch { store(CoreRace.call(context, "strategy", args().put("strategy", k))?.optJSONObject("plan")) }
                    })
                }
            }
        }
    }

    val id = goal
    setupStep?.let { step ->
        if (id != null) RaceSetupPage(JSONObject().put("plan", shown).put("goalId", id).put("step", step), onClose = { setupStep = null },
            onSaved = { out -> setupStep = null; store(out.optJSONObject("plan")) })
    }
    sub?.let { which ->
        val close: () -> Unit = { sub = null; scope.launch { load() } }
        ForgeOverlayPage(onDismiss = close) {
            BackHandler { close() }
            if (which == "shoes") RaceShoesPage(close) else RaceSweatPage(close)
        }
    }
}

/** "Your race in 45 days" on the plan's page and the Training tab: the way to the race page. */
@Composable
fun RaceLineCard(plan: JSONObject, bare: Boolean = false, onChanged: (JSONObject) -> Unit = {}) {
    val context = LocalContext.current
    var line by remember { mutableStateOf<JSONObject?>(null) }
    var open by remember { mutableStateOf(false) }
    var revision by remember { mutableIntStateOf(0) }
    LaunchedEffect(plan, revision) { line = CoreRace.call(context, "line", JSONObject().put("plan", plan))?.optJSONObject("line") }
    line?.let { l ->
        val row: @Composable () -> Unit = {
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button) { open = true }.semantics(mergeDescendants = true) {},
                horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(studioSymbol(l.str("symbol")), null, tint = builderAccent(), modifier = Modifier.size(22.dp))
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(l.optString("title"), style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
                    l.str("detail")?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textSecondary) }
                }
                Icon(studioSymbol("chevron.right"), null, tint = Forge.colors.textTertiary, modifier = Modifier.size(16.dp))
            }
        }
        if (bare) row() else ForgeCard(Modifier.fillMaxWidth(), contentPadding = 16.dp) { row() }
    }
    if (open) {
        val close: () -> Unit = { open = false; revision++ }
        ForgeOverlayPage(onDismiss = close) {
            BackHandler { close() }
            RacePageView(plan, line?.str("id"), onClose = close, onChanged = onChanged)
        }
    }
}

/** Today's weather for an outdoor session of the followed plan (G27). Nothing without the wearer's yes. */
@Composable
fun TrainingWeatherLine(revision: Int) {
    val context = LocalContext.current
    var line by remember { mutableStateOf<JSONObject?>(null) }
    LaunchedEffect(revision) {
        line = CoreRace.call(context, "training")?.optJSONObject("line")
        if (CoreRace.refreshWeather(context)) line = CoreRace.call(context, "training")?.optJSONObject("line")
    }
    val l = line ?: return
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(studioSymbol(l.str("symbol")), null, tint = Forge.colors.textSecondary, modifier = Modifier.size(20.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(l.optString("title"), style = Forge.type.body, color = Forge.colors.text)
            l.str("detail")?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textSecondary) }
        }
    }
}
