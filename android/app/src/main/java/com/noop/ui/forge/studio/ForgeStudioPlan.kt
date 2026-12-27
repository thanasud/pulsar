package com.noop.ui.forge.studio

import com.noop.ui.forge.ForgeDisplaySize
import com.noop.ui.forge.ForgePhoto
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.core.CoreDietPlan
import com.noop.core.CoreRace
import com.noop.core.CoreStudio
import com.noop.core.CoreStudio.int
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.str
import com.noop.core.StudioText
import com.noop.ui.NoopPrefs
import com.noop.ui.forge.Forge
import com.noop.ui.forge.ForgeCard
import com.noop.ui.forge.ForgeOverlayPage
import com.noop.ui.forge.ForgeTokens
import com.noop.ui.forge.resolve
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/*
 * Fork (DX23876), Training Studio on Android: iOS `StudioPlanView.swift` (`StudioPlanView`, `StudioForecastPage`,
 * `StudioOutlookRow`). Every word, number and rule comes from the core (`studio.plan.*` in `CoreStudioPlan`, rules in
 * the shared `StudioPlanLogic.swift`); see docs/fork/android/studio-parity/plan.md.
 */

/** An op of the plan group, off the main thread. */
private suspend fun planCall(context: android.content.Context, op: String, args: JSONObject): JSONObject? =
    withContext(Dispatchers.IO) { CoreStudio.call(context, op, args) }

/** The pages the plan's menu opens. */
private enum class PlanPage { Race, Audit, Forecast, Profile }

/** A session opened from the board, with what its sheet needs from the plan. */
private class Opened(val entry: JSONObject, val week: Int, val nutrition: String?, val routineId: String?)

/**
 * The plan being followed (ui-brief.md §3): its photo with name and figures on top, the season band under it, the
 * selected week as a board of days below. Tap a session to open it; hold and drag it to another day. Every change is
 * written as that week's override and passes the validator before it is stored, so a move the rules cannot hold comes
 * back with its reason. The menu leads to the plan check, the forecast and what the training shows about the wearer.
 * [onStartRoutine] gets `{"id": <routine UUID>}` for a strength session of today; [heartRate] is the live strap pulse
 * for a guided session (iOS `appModel.bpm`).
 */
@Composable
fun StudioPlanView(plan: JSONObject, onClose: () -> Unit, onStartRoutine: ((JSONObject) -> Unit)? = null,
                   heartRate: () -> Int? = { null }) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val density = LocalDensity.current
    var shown by remember { mutableStateOf(plan) }
    var selected by remember { mutableStateOf<Int?>(null) }
    var page by remember { mutableStateOf<JSONObject?>(null) }
    var extras by remember { mutableStateOf<JSONObject?>(null) }
    var notice by remember { mutableStateOf<String?>(null) }
    var opened by remember { mutableStateOf<Opened?>(null) }
    // Swaps for every week chosen in the open session and exercises liked in it, applied when it is saved.
    val pendingSwaps = remember { mutableStateListOf<JSONObject>() }
    val pendingLikes = remember { mutableStateListOf<String>() }
    var guided by remember { mutableStateOf<JSONObject?>(null) }
    var confirmRest by remember { mutableStateOf(false) }
    var showsAgeLessMinutes by remember { mutableStateOf(false) }
    var answeringAgeLess by remember { mutableStateOf(false) }
    var remindersOpen by remember { mutableStateOf(false) }
    var menuOpen by remember { mutableStateOf(false) }
    var sub by remember { mutableStateOf<PlanPage?>(null) }
    var audit by remember { mutableStateOf<JSONObject?>(null) }
    // The photo has scrolled under the bar: the bar takes its surface and the plan's name.
    var heroGone by remember { mutableStateOf(false) }
    var revision by remember { mutableStateOf(0) }
    // What is still missing for the plan's race, null without a race with a target time.
    var radar by remember { mutableStateOf<JSONObject?>(null) }
    LaunchedEffect(shown.optString("id"), revision) {
        radar = withContext(Dispatchers.IO) { com.noop.core.CoreSensors.radar(context, shown) }
    }

    LaunchedEffect(shown, selected, revision) {
        val args = JSONObject().put("plan", shown)
        selected?.let { args.put("week", it) }
        planCall(context, "studio.plan.page", args)?.let { out ->
            page = out
            if (selected == null) selected = out.optInt("selected")
        }
    }
    // Whether the plan has a race, for the menu's way to its page.
    var hasRace by remember { mutableStateOf(false) }
    LaunchedEffect(shown) {
        hasRace = CoreRace.call(context, "line", JSONObject().put("plan", shown))?.optJSONObject("line") != null
    }
    LaunchedEffect(shown.optString("id")) {
        val diet = NoopPrefs.of(context).getString(CoreDietPlan.KEY, null)
        extras = planCall(context, "studio.plan.extras", JSONObject().put("plan", shown).apply { diet?.let { put("dietPlan", it) } })
    }

    /** An edit op: validated and stored by the core; the stored plan comes back with the validator's one line. */
    fun save(op: String, args: JSONObject) {
        scope.launch {
            val out = planCall(context, op, args.put("plan", shown)) ?: return@launch
            notice = out.str("notice")
            out.optJSONObject("plan")?.let { shown = it }
        }
    }

    val p = page
    val accent = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
    Box(Modifier.fillMaxSize().background(Forge.colors.canvas)) {
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
            if (p != null) {
                // The photo runs under the status bar and the bar's buttons; the plan's name stands on it.
                StudioPlanHero(p.optJSONObject("hero") ?: JSONObject(), Modifier.onGloballyPositioned {
                    heroGone = it.boundsInWindow().bottom < with(density) { 110.dp.toPx() }
                })
                Column(Modifier.padding(16.dp).padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(24.dp)) {
                    RaceLineCard(shown) { shown = it }
                    val sel = selected ?: p.optInt("selected")
                    ForgeCard(Modifier.fillMaxWidth(), contentPadding = 16.dp) {
                        StudioSeasonBand(weeks = p.optJSONArray("season").objects(), currentWeek = p.int("current"),
                            eventWeek = p.int("eventWeek"), selected = sel, onSelectedChange = { selected = it })
                    }
                    val week = p.optJSONObject("week") ?: JSONObject()
                    WeekHeader(week, sel, p.optInt("totalWeeks"))
                    AnimatedVisibility(visible = notice != null, enter = fadeIn(tween(200)), exit = fadeOut(tween(200))) {
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Icon(studioSymbol("info.circle"), null, tint = Forge.colors.textSecondary, modifier = Modifier.size(14.dp))
                            Text(notice ?: "", style = Forge.type.caption, color = Forge.colors.textSecondary)
                        }
                    }
                    val days = week.optJSONArray("days").objects()
                    AnimatedContent(targetState = days, contentKey = { week.optInt("index") }, label = "week",
                        transitionSpec = { (fadeIn() + slideInVertically { it / 20 }) togetherWith fadeOut() }) { board ->
                        StudioWeekBoard(days = board,
                            canMove = { _, day -> board.firstOrNull { it.optString("day") == day }?.optBoolean("movable") == true },
                            onOpen = { entry ->
                                val w = week.optInt("index")
                                scope.launch {
                                    val session = entry.optJSONObject("session") ?: return@launch
                                    val sheet = planCall(context, "studio.plan.sheet", JSONObject().put("session", session)
                                        .put("original", session).put("plan", shown).put("week", w)
                                        .put("wantsRoutine", onStartRoutine != null))
                                    opened = Opened(entry, w, sheet?.str("nutrition"),
                                        sheet?.optJSONObject("routine")?.str("id"))
                                }
                            },
                            onMove = { entry, day ->
                                save("studio.plan.move", JSONObject().put("week", week.optInt("index"))
                                    .put("sessionId", entry.optString("id")).put("day", day))
                            },
                            today = p.optString("today"))
                    }
                    LearnedThresholdsView(shown.optJSONObject("setup"), offersOnly = true) { revision++ }
                    radar?.let { TrainingRadarCard(it) }
                    p.optJSONObject("stepUp")?.let { step ->
                        BalanceStepUp(step.optString("level"),
                            onStepUp = { save("studio.plan.stepUp", JSONObject()) },
                            onNotYet = { save("studio.plan.notYet", JSONObject()) })
                    }
                    p.optJSONObject("ageLess")?.let { gain ->
                        AgeLessLine(gain, detailed = p.optBoolean("detailed"), showsMinutes = showsAgeLessMinutes,
                            onToggle = { showsAgeLessMinutes = !showsAgeLessMinutes },
                            onAnswer = { answeringAgeLess = true })
                    }
                    extras?.optJSONObject("foodWeek")?.let { FoodWeekLine(it) }
                    extras?.optJSONObject("weight")?.let { snapshot ->
                        StudioWeightCard(snapshot = snapshot, motives = extras?.optJSONArray("motives") ?: JSONArray(),
                            picture = extras?.optJSONObject("picture"))
                    }
                }
            } else {
                Box(Modifier.fillMaxWidth().heightIn(min = 400.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = accent)
                }
            }
        }
        // The bar: back, the plan's name once the photo is gone, and the menu.
        Row(Modifier.fillMaxWidth().background(if (heroGone) Forge.colors.surface else Color.Transparent)
            .statusBarsPadding().padding(horizontal = 8.dp, vertical = 4.dp).heightIn(min = 44.dp),
            verticalAlignment = Alignment.CenterVertically) {
            val back = StudioText.t("Close")
            Box(Modifier.size(44.dp).clip(CircleShape)
                .background(if (heroGone) Color.Transparent else ForgePhoto.shade.copy(alpha = 0.3f))
                .semantics { contentDescription = back; role = Role.Button }
                .clickable(onClick = onClose), contentAlignment = Alignment.Center) {
                Icon(studioSymbol("chevron.left"), null, tint = if (heroGone) Forge.colors.text else studioOnPhoto)
            }
            Text(if (heroGone) p?.optString("title") ?: "" else "", maxLines = 1,
                modifier = Modifier.weight(1f).padding(horizontal = 8.dp)
                    .semantics { if (heroGone) heading() },
                color = Forge.colors.text, style = Forge.type.headline.copy(fontWeight = FontWeight.Bold),
                textAlign = androidx.compose.ui.text.style.TextAlign.Center)
            Box {
                val options = StudioText.t("Plan options")
                Box(Modifier.size(44.dp).clip(CircleShape)
                    .background(if (heroGone) Color.Transparent else ForgePhoto.shade.copy(alpha = 0.3f))
                    .semantics { contentDescription = options; role = Role.Button }
                    .clickable { menuOpen = true }, contentAlignment = Alignment.Center) {
                    // White on the photo, the bar's own colour once the photo has gone: never the tab's green.
                    Icon(studioSymbol("ellipsis"), null, tint = if (heroGone) accent else studioOnPhoto)
                }
                DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                    if (hasRace) MenuRow(StudioText.t("Your race"), "flag.checkered") { menuOpen = false; sub = PlanPage.Race }
                    MenuRow(p?.optString("auditTitle") ?: "", "checklist") {
                        menuOpen = false
                        scope.launch {
                            audit = planCall(context, "studio.plan.makeAudit", JSONObject().put("plan", shown))
                            if (audit != null) sub = PlanPage.Audit
                        }
                    }
                    MenuRow(p?.optString("forecastTitle") ?: "", "chart.line.uptrend.xyaxis") {
                        menuOpen = false; sub = PlanPage.Forecast
                    }
                    MenuRow(StudioText.t("What your training shows"), "person.text.rectangle") {
                        menuOpen = false; sub = PlanPage.Profile
                    }
                    MenuRow(StudioText.t("Reminders"), "bell") { menuOpen = false; remindersOpen = true }
                    HorizontalDivider()
                    MenuRow(StudioText.t("Put plan aside"), "pause.circle", destructive = true) {
                        menuOpen = false; confirmRest = true
                    }
                }
            }
        }
    }

    if (confirmRest) {
        val red = ForgeTokens.Color.systemRed.resolve()
        AlertDialog(onDismissRequest = { confirmRest = false },
            title = { Text(StudioText.t("Put this plan aside?")) },
            text = { Text(StudioText.t("Its coming days leave your week. Sessions you already did stay in your history.")) },
            confirmButton = {
                // The page closes once the plan is aside: it would otherwise keep showing a plan the week no longer
                // has, with nothing saying it was put aside.
                TextButton(onClick = {
                    confirmRest = false
                    scope.launch {
                        withContext(Dispatchers.IO) { CoreStudio.rest(context, shown) }
                        onClose()
                    }
                }) { Text(StudioText.t("Put aside"), color = red) }
            },
            dismissButton = { TextButton(onClick = { confirmRest = false }) { Text(StudioText.t("Cancel")) } })
    }

    opened?.let { item ->
        val close = { opened = null; pendingSwaps.clear(); pendingLikes.clear() }
        val session = item.entry.optJSONObject("session") ?: JSONObject()
        StudioSessionSheet(session = session, detailed = page?.optBoolean("detailed") == true,
            onSave = { edited ->
                // Whole-plan swaps first, against the weeks as they were, then this week's edits.
                save("studio.plan.sessionSave", JSONObject().put("week", item.week).put("sessionId", item.entry.optString("id"))
                    .put("session", edited).put("swaps", JSONArray(pendingSwaps.toList()))
                    .put("likes", JSONArray(pendingLikes.toList())))
            },
            onRemove = {
                save("studio.plan.sessionRemove", JSONObject().put("week", item.week).put("sessionId", item.entry.optString("id")))
            },
            onStart = { s ->
                guided = JSONObject().put("session", s).put("planId", page?.optString("planId") ?: shown.optString("id"))
                    .put("week", item.week).put("profile", page?.optJSONObject("profile") ?: JSONObject())
            },
            onStartStrength = item.routineId?.let { id -> onStartRoutine?.let { start -> { start(JSONObject().put("id", id)) } } },
            setup = page?.optJSONObject("setup"), profile = page?.optJSONObject("profile"),
            onSwapWholePlan = { entry, choice ->
                val parsed = runCatching { JSONObject(choice) }.getOrNull()
                pendingSwaps += JSONObject().put("entryId", entry.optString("id"))
                    .put("exerciseId", parsed?.optString("exerciseId") ?: choice)
                    .put("neverAgain", parsed?.optBoolean("neverAgain") ?: false)
            },
            onRate = { id, likes ->
                if (likes) pendingLikes += id
                scope.launch { planCall(context, "studio.plan.rate", JSONObject().put("plan", shown).put("exerciseId", id).put("likes", likes)) }
            },
            nutrition = item.nutrition,
            onDismiss = close)
    }

    guided?.let { script ->
        val close: () -> Unit = { guided = null; revision++ }
        ForgeOverlayPage(onDismiss = close) {
            androidx.activity.compose.BackHandler { close() }
            StudioGuidedSessionView(script = script, heartRate = heartRate, onFinish = { close() })
        }
    }

    if (remindersOpen) StudioRemindersSheet(plan = shown, onClose = { remindersOpen = false })
    if (answeringAgeLess) StudioAgeLessAnswersSheet(onClose = { answeringAgeLess = false; revision++ })

    sub?.let { which ->
        val close = { sub = null }
        ForgeOverlayPage(onDismiss = close) {
            androidx.activity.compose.BackHandler { close() }
            when (which) {
                PlanPage.Race -> RacePageView(shown, null, onClose = close) { shown = it }
                PlanPage.Audit -> audit?.let { a ->
                    StudioAuditView(plan = shown, audit = a.optJSONObject("audit") ?: JSONObject(),
                        experience = a.str("experience"), onClose = close)
                }
                PlanPage.Forecast -> StudioForecastPage(plan = shown, onClose = close)
                PlanPage.Profile -> StudioAthleteProfileView(profile = page?.optJSONObject("profile") ?: JSONObject(),
                    detailed = page?.optBoolean("detailed") == true, setup = shown.optJSONObject("setup"),
                    onThreshold = { revision++ }, onClose = close)
            }
        }
    }
}

@Composable
private fun MenuRow(title: String, symbol: String, destructive: Boolean = false, onClick: () -> Unit) {
    val tint = if (destructive) ForgeTokens.Color.systemRed.resolve() else Forge.colors.text
    DropdownMenuItem(text = { Text(title, color = tint) }, onClick = onClick,
        leadingIcon = { Icon(studioSymbol(symbol), null, tint = tint) })
}

/** "Week 3 of 12", its dates, the phase as a capsule, then the week's mix. */
@Composable
private fun WeekHeader(week: JSONObject, selected: Int, total: Int) {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(Modifier.semantics(mergeDescendants = true) { heading() }, verticalAlignment = Alignment.Bottom) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(StudioText.t("Week %lld of %lld", selected + 1, total), color = Forge.colors.text,
                    style = Forge.type.title1.copy(fontWeight = FontWeight.Bold, fontSize = ForgeDisplaySize.title))
                Text(week.optString("range"), style = Forge.type.caption, color = Forge.colors.textSecondary)
            }
            week.str("phase")?.let { phase ->
                Text(phase, color = Forge.colors.text, style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold),
                    modifier = Modifier.background(studioFill(), CircleShape).padding(horizontal = 12.dp, vertical = 4.dp))
            }
        }
        StudioWeekMix(week.optJSONObject("mix") ?: JSONObject())
    }
}

/**
 * The offer to move the balance work up a level, every four weeks (round-2 plan E slice 6). An offer only: "Not yet"
 * asks again in four weeks.
 */
@Composable
private fun BalanceStepUp(level: String, onStepUp: () -> Unit, onNotYet: () -> Unit) {
    val accent = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
    ForgeCard(Modifier.fillMaxWidth(), contentPadding = 16.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(studioSymbol("figure.stand"), null, tint = Forge.colors.text, modifier = Modifier.size(20.dp))
                Text(StudioText.t("Ready for the next level?"), style = Forge.type.headline, color = Forge.colors.text)
            }
            Text(level, style = Forge.type.subhead, color = Forge.colors.textSecondary)
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Button(onClick = onStepUp, colors = ButtonDefaults.buttonColors(containerColor = accent,
                    contentColor = studioOnAccent())) {
                    Text(StudioText.t("Step up"), style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold))
                }
                OutlinedButton(onClick = onNotYet) {
                    Text(StudioText.t("Not yet"), color = accent, style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold))
                }
            }
        }
    }
}

/**
 * What the plan's usual week would do to AgeLess (round-2 plan C.P2.2); in detailed mode a tap shows the minutes. A
 * wearer without an AgeLess of their own may start from their own week (round-2 plan C.P2.4).
 */
@Composable
private fun AgeLessLine(gain: JSONObject, detailed: Boolean, showsMinutes: Boolean, onToggle: () -> Unit,
                        onAnswer: () -> Unit) {
    ForgeCard(Modifier.fillMaxWidth(), contentPadding = 16.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(Modifier.fillMaxWidth()
                .then(if (detailed) Modifier.clickable(onClick = onToggle) else Modifier.semantics(mergeDescendants = true) {}),
                horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
                Icon(studioSymbol("hourglass"), null, tint = Forge.colors.charge, modifier = Modifier.size(20.dp))
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(gain.optString("headline"), style = Forge.type.body, color = Forge.colors.text)
                    Text(gain.optString("basis"), style = Forge.type.caption, color = Forge.colors.textSecondary)
                    gain.str("countdown")?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textSecondary) }
                    AnimatedVisibility(visible = showsMinutes, enter = fadeIn(), exit = fadeOut()) {
                        Text(gain.optString("minutes"), style = Forge.type.caption, color = Forge.colors.textSecondary)
                    }
                }
            }
            val level = gain.optString("level")
            if (level != "measured") {
                Text(if (level == "yours") StudioText.t("Change your answers") else StudioText.t("Start from your own week"),
                    color = Forge.colors.chargeInk, style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold),
                    modifier = Modifier.padding(start = 32.dp).heightIn(min = 32.dp).clickable(onClick = onAnswer)
                        .semantics { role = Role.Button }.padding(vertical = 6.dp))
            }
        }
    }
}

/** "This week: vegetables 3 of 5 portions a day. Whole grains on 4 days." Whole portions, read from the food log. */
@Composable
private fun FoodWeekLine(week: JSONObject) {
    val vegetables = StudioText.t("This week: vegetables %lld of %lld portions a day.", week.optInt("vegetables"), week.optInt("goal"))
    // Its own sentence, so the count of days takes its plural form in every language.
    val text = week.int("wholeGrainDays")?.let { vegetables + " " + StudioText.t("Whole grains on %lld days.", it) } ?: vegetables
    ForgeCard(Modifier.fillMaxWidth(), contentPadding = 16.dp) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(studioSymbol("leaf"), null, tint = Forge.colors.chargeInk, modifier = Modifier.size(16.dp))
            Text(text, style = Forge.type.caption, color = Forge.colors.textSecondary)
        }
    }
}

/** The forecast as its own page: the form curve to the event and the goal bands under it. */
@Composable
fun StudioForecastPage(plan: JSONObject, onClose: () -> Unit = {}) {
    val context = LocalContext.current
    val density = LocalDensity.current
    var model by remember { mutableStateOf<JSONObject?>(null) }
    var photoGone by remember { mutableStateOf(false) }
    LaunchedEffect(plan) { model = planCall(context, "studio.plan.forecast", JSONObject().put("plan", plan)) }
    val m = model
    StudioPhotoPage(title = m?.optString("title") ?: "", photoGone = photoGone, onClose = onClose) {
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
            StudioPhotoHeader(photo = m?.optString("photo") ?: "goalPhoto_fitness", title = m?.optString("title") ?: "",
                eyebrow = m?.str("eyebrow"), height = 300.dp,
                modifier = Modifier.onGloballyPositioned { photoGone = it.boundsInWindow().bottom < with(density) { 100.dp.toPx() } })
            Column(Modifier.padding(16.dp).padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
                val chart = m?.optJSONObject("chart")
                if (chart != null) {
                    ForgeCard(Modifier.fillMaxWidth(), contentPadding = 16.dp) {
                        StudioForecastChart(chart = chart, height = 240.dp)
                    }
                    for (outlook in m.optJSONArray("outlooks").objects()) StudioOutlookRow(outlook)
                    Text(StudioText.t("The curve shows how fresh you are likely to be if you train as planned. It is a model of your load, not a promise; it moves as your real days come in."),
                        style = Forge.type.caption, color = Forge.colors.textSecondary)
                } else {
                    Box(Modifier.fillMaxWidth().heightIn(min = 240.dp), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator(color = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve())
                    }
                }
            }
        }
    }
}

/**
 * One goal's outlook: what it is now, the band the plan points to, and how much of the goal's need the plan covers
 * (`CoreStudioPlan.outlook`: `symbol`, `tint`, `title`, `line`, `coverage`).
 */
@Composable
fun StudioOutlookRow(outlook: JSONObject) {
    ForgeCard(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, contentPadding = 16.dp) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
            outlook.str("symbol")?.let { StudioDeepSymbol(it, studioTint(outlook.str("tint")), size = 40.dp) }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(outlook.optString("title"), color = Forge.colors.text,
                    style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold))
                Text(outlook.optString("line"), style = Forge.type.body, color = Forge.colors.textSecondary)
            }
            Text(outlook.optString("coverage"), color = Forge.colors.textSecondary,
                style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold))
        }
    }
}
