package com.noop.ui.forge.studio

import com.noop.ui.forge.ForgeDisplaySize
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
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
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Checklist
import androidx.compose.material.icons.rounded.FitnessCenter
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material.icons.rounded.Park
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.noop.core.CoreDietPlan
import com.noop.core.CoreStudio
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.str
import com.noop.core.StudioText
import com.noop.ui.NoopPrefs
import com.noop.ui.forge.Forge
import com.noop.ui.forge.ForgeSegmented
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import androidx.compose.runtime.snapshots.SnapshotStateList
import androidx.compose.runtime.mutableStateListOf
import com.noop.ui.forge.ForgeExerciseLibrary
import androidx.compose.foundation.layout.widthIn
import org.json.JSONArray
import org.json.JSONObject

/*
 * Fork (DX23876), Training Studio on Android: iOS `StudioBuilderView.swift`, "Build it yourself" (ui-brief.md §2).
 * Five cards, one question each, a progress line on top: goals in order, why, the week, place and body, the three
 * strategies with the forecast of the chosen one, and last the first week as it will stand with what the engine
 * adjusted. The builder's state and every rule live in the core (`CoreStudioBuilder`, one shared `StudioBuilderState`
 * per open builder); this page draws the page the core answers and hands each tap back as an op.
 *
 * Analysis migration required: no.
 */


/** Android's own settings the core's builder reads (iOS reads them from UserDefaults). */
internal fun studioHostArgs(context: android.content.Context, args: JSONObject): JSONObject {
    val prefs = NoopPrefs.of(context)
    prefs.getString("training.weekStartsOn", null)?.let { args.put("weekStartsOn", it) }
    prefs.getString(CoreDietPlan.KEY, null)?.let { args.put("dietPlan", it) }
    prefs.getString("training.equipmentProfiles", null)?.let { args.put("equipmentProfiles", it) }
    prefs.getString("training.jointPainReports", null)?.let { args.put("painReports", it) }
    return args
}

/** The device calendar's busy times as the core's `busy` argument: {day: [[startMin, endMin]]}. */
private fun busyJson(busy: Map<String, List<IntRange>>): JSONObject = JSONObject().apply {
    for ((day, ranges) in busy) put(day, JSONArray(ranges.map { JSONArray().put(it.first).put(it.last) }))
}

/**
 * iOS `StudioBuilderView`. [system] is a proven system's id to start from (its goals, week and model fill the cards
 * and the path opens on the week); [quick] the quick path (goals, time and place on one card, then the plan);
 * [fromAgeLess] opens the goal card with a health goal and the AgeLess reason picked, [fromRace] with a race;
 * [afterFirst] opens the quick path on what the first four weeks were. [onFinished] runs once the plan
 * was started or kept as a draft; the caller closes the builder. [onClose] is Cancel.
 */
@Composable
fun StudioBuilderView(onFinished: () -> Unit, onClose: () -> Unit, system: String? = null, quick: Boolean = false,
                      fromAgeLess: Boolean = false, fromRace: Boolean = false, afterFirst: Boolean = false) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val haptics = LocalHapticFeedback.current
    var page by remember { mutableStateOf<JSONObject?>(null) }
    var working by remember { mutableStateOf<String?>(null) }
    var saving by remember { mutableStateOf(false) }
    var editingGoal by remember { mutableStateOf<String?>(null) }
    var racing by remember { mutableStateOf<String?>(null) }
    var editingFixed by remember { mutableStateOf(false) }
    var auditOpen by remember { mutableStateOf(false) }
    // A session of the review's first week opened for editing, and what its sheet collects for the whole plan.
    var reviewing by remember { mutableStateOf<JSONObject?>(null) }
    val pendingSwaps = remember { mutableStateListOf<JSONObject>() }
    var pickingWanted by remember { mutableStateOf(false) }
    var finished by remember { mutableStateOf(false) }
    val id = page?.optString("id")
    val currentId by rememberUpdatedState(id)
    val done by rememberUpdatedState(finished)

    LaunchedEffect(Unit) {
        page = withContext(Dispatchers.IO) {
            val args = JSONObject().put("quick", quick).put("fromAgeLess", fromAgeLess).put("fromRace", fromRace)
                .put("afterFirst", afterFirst)
            system?.let { args.put("system", it) }
            CoreStudio.call(context, "studio.builder.open", studioHostArgs(context, args))
        }
        // The race's own questions open at once (`StudioBuilderState.raceGoalId`).
        if (fromRace && page != null) editingGoal = "race"
    }
    // The core keeps the builder while it is open; leaving drops it, as the iPhone's sheet drops its state.
    DisposableEffect(Unit) {
        onDispose {
            val open = currentId
            if (open != null && !done) {
                kotlin.concurrent.thread(name = "studio-builder-close", isDaemon = true) {
                    runCatching { CoreStudio.call(context, "studio.builder.close", JSONObject().put("id", open)) }
                }
            }
        }
    }

    fun call(op: String, extra: JSONObject = JSONObject(), then: (JSONObject) -> Unit = {}) {
        val open = id ?: return
        working = op
        scope.launch {
            val answer = withContext(Dispatchers.IO) { CoreStudio.call(context, op, studioHostArgs(context, extra.put("id", open))) }
            working = null
            if (answer != null) {
                if (answer.has("card")) page = answer
                then(answer)
            }
        }
    }
    fun set(field: String, value: Any?) = call("studio.builder.set", JSONObject().put("set", JSONObject().put(field, value ?: JSONObject.NULL))) {
        // A value the wearer enters goes before a learned one they accepted earlier.
        val kind = when (field) { "criticalPower" -> "cyclingPower"; "swim400", "swim200" -> "swimSpeed"; else -> null }
        if (kind != null && value != null) scope.launch(Dispatchers.IO) { com.noop.core.CoreSensors.clear(context, kind) }
    }

    // Next reads the device calendar first while the week uses it, as the iPhone reads it inside its solve (S7).
    var pendingNext by remember { mutableStateOf(false) }
    val askCalendar = rememberStudioCalendarAccess { granted ->
        if (!pendingNext) return@rememberStudioCalendarAccess
        pendingNext = false
        val calendar = page?.optJSONObject("calendar")
        if (!granted || calendar == null) {
            call("studio.builder.next", JSONObject().put("busyRefused", !granted))
        } else {
            working = "studio.builder.next"
            scope.launch {
                val busy = withContext(Dispatchers.IO) {
                    StudioCalendar.busy(context, calendar.optString("from"), calendar.optInt("days", 28))
                }
                call("studio.builder.next", JSONObject().put("busy", busyJson(busy)))
            }
        }
    }
    fun next() {
        haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
        if (page?.optJSONObject("calendar") != null) { pendingNext = true; askCalendar() }
        else call("studio.builder.next")
    }
    fun back() {
        haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
        call("studio.builder.back")
    }
    fun finish(activate: Boolean) {
        if (saving) return
        saving = true
        call("studio.builder.finish", JSONObject().put("activate", activate)) { answer ->
            saving = false
            if (answer.optBoolean("finished")) { finished = true; onFinished() }
        }
    }

    val p = page
    val card = p?.optString("card") ?: "goals"
    // While Next solves, the strategy card (or the quick reveal) shows that the plan is being weighed.
    val solvingNow = working == "studio.builder.next" &&
        (card == "body" || (card == "goals" && p?.optBoolean("isQuick") == true))
    Column(Modifier.fillMaxSize().background(Forge.colors.canvas).statusBarsPadding()) {
        // The bar: Cancel, and Save draft on the review.
        Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            BarButton(StudioText.t("Cancel"), bold = false, onClick = onClose)
            Spacer(Modifier.weight(1f))
            if (card == "review") BarButton(StudioText.t("Save draft"), bold = true, enabled = !saving) { finish(activate = false) }
        }
        val step = p?.optInt("step", 1) ?: 1
        val steps = p?.optInt("steps", 6) ?: 6
        LinearProgressIndicator(progress = { step.toFloat() / steps }, color = builderAccent(), trackColor = studioFill(),
                                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp)
                                    .semantics { contentDescription = StudioText.t("Step %lld of %lld", step, steps) })
        // What the answers so far add up to, in view on every card before the plan itself (G38).
        p?.optJSONObject("preview")?.let { RacePreviewStrip(it) }
        Box(Modifier.weight(1f)) {
            if (p == null) {
                CircularProgressIndicator(Modifier.align(Alignment.Center), color = builderAccent())
            } else {
                // Each card starts at its top: one scroll per card, not one carried across them.
                AnimatedContent(card, transitionSpec = {
                    (slideInHorizontally { it / 3 } + fadeIn()) togetherWith fadeOut()
                }, label = "card") { shown ->
                    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
                           verticalArrangement = Arrangement.spacedBy(20.dp)) {
                        if (shown != p.optString("card")) return@Column
                        if (p.optBoolean("showsTitle")) {
                            Text(p.optString("title"), Modifier.semantics { heading() },
                                 style = Forge.type.title1.copy(fontWeight = FontWeight.Bold), color = Forge.colors.text)
                        }
                        if (solvingNow) { Solving(); return@Column }
                        when (shown) {
                            "goals" -> GoalsCard(p.optJSONObject("goals") ?: JSONObject(),
                                onTap = { tile -> call("studio.goals.tap", JSONObject().put("tile", tile)) { a ->
                                    a.str("openDetails")?.let { editingGoal = it }
                                } },
                                onMove = { from, to -> call("studio.goals.move", JSONObject().put("from", from).put("to", to)) },
                                onRemove = { goal -> call("studio.goals.remove", JSONObject().put("goalId", goal)) },
                                onDetails = { editingGoal = it }, set = ::set)
                            "why" -> StudioMotiveCard(p.optJSONObject("why") ?: JSONObject(),
                                                      onToggle = { set("motive", it) }, onOwnWhy = { set("ownWhy", it) })
                            "week" -> StudioWeekCard(p.optJSONObject("week") ?: JSONObject(),
                                                     onDay = { key, value -> set(key, value) },
                                                     onCalendar = { set("usesCalendar", it) },
                                                     onAddFixed = { editingFixed = true })
                            "body" -> BodyCard(p.optJSONObject("body") ?: JSONObject(), set = ::set,
                                               onAddWanted = { pickingWanted = true })
                            "strategy" -> StrategyCard(p.optJSONObject("strategy") ?: JSONObject(),
                                onCompare = { set("comparing", it) },
                                onPick = { call("studio.builder.pick", JSONObject().put("strategy", it)) })
                            "review" -> ReviewCard(p.optJSONObject("review") ?: JSONObject(), quick = p.optBoolean("isQuick"),
                                                   onAdjust = { call("studio.builder.adjust") }, onAudit = { auditOpen = true },
                                                   onOpen = { reviewing = it }, onBegin = { set("begins", it) })
                        }
                    }
                }
            }
        }
        // Why Next is still grey when the reason is out of sight.
        p?.str("nextHint")?.let {
            Text(it, Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 10.dp), style = Forge.type.caption,
                 color = Forge.colors.textSecondary, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        }
        Footer(card = card, canAdvance = p?.optBoolean("canAdvance") == true && working == null, saving = saving,
               onBack = ::back, onNext = ::next, onStart = { finish(activate = true) })
    }

    val builder = id
    if (builder != null) editingGoal?.let { goal ->
        StudioGoalDetailSheet(builder, goal, onSaved = { answer -> if (answer.has("card")) page = answer },
                              onRaceSetup = { racing = it }, onClose = { editingGoal = null })
    }
    // The race's own questions, once its details are closed.
    if (builder != null && editingGoal == null) racing?.let { goal ->
        RaceSetupPage(JSONObject().put("builder", builder).put("goalId", goal), onClose = { racing = null },
                      onSaved = { answer -> racing = null; if (answer.has("card")) page = answer })
    }
    if (editingFixed) p?.optJSONObject("week")?.let { week ->
        StudioFixedSessionsSheet(week, onAdd = { set("fixedAdd", it) }, onDelete = { set("fixedDelete", JSONArray().put(it)) },
                                 onDone = { editingFixed = false })
    }
    // A session of the first week opened from the review: its exercises can be changed, added or taken out before
    // the plan starts, as on the plan's own page.
    reviewing?.let { entry ->
        val close = { reviewing = null; pendingSwaps.clear() }
        val review = p?.optJSONObject("review")
        StudioSessionSheet(session = entry.optJSONObject("session") ?: JSONObject(),
            detailed = review?.optBoolean("detailed") == true,
            onSave = { edited ->
                call("studio.builder.sessionSave", JSONObject().put("sessionId", entry.optString("id")).put("session", edited)
                    .put("swaps", JSONArray(pendingSwaps.toList())).put("likes", JSONArray()))
            },
            onRemove = { call("studio.builder.sessionRemove", JSONObject().put("sessionId", entry.optString("id"))) },
            setup = review?.optJSONObject("setup"),
            onSwapWholePlan = { exercise, choice ->
                val parsed = runCatching { JSONObject(choice) }.getOrNull()
                pendingSwaps += JSONObject().put("entryId", exercise.optString("id"))
                    .put("exerciseId", parsed?.optString("exerciseId") ?: choice)
                    .put("neverAgain", parsed?.optBoolean("neverAgain") ?: false)
            },
            onDismiss = close)
    }
    // The library, to choose an exercise the plan has to include.
    if (pickingWanted) {
        Dialog(onDismissRequest = { pickingWanted = false }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
            Box(Modifier.fillMaxSize().background(Forge.colors.canvas)) {
                ForgeExerciseLibrary(onClose = { pickingWanted = false }, onPicked = { ids ->
                    pickingWanted = false
                    ids.firstOrNull()?.let { set("want", JSONObject().put("exercise", it).put("on", true)) }
                })
            }
        }
    }
    if (auditOpen) p?.optJSONObject("review")?.let { review ->
        val plan = review.optJSONObject("plan")
        val audit = review.optJSONObject("audit")
        if (plan != null && audit != null) {
            Dialog(onDismissRequest = { auditOpen = false }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
                StudioAuditView(plan, audit, review.str("experience"), onClose = { auditOpen = false })
            }
        }
    }
}

@Composable
private fun Solving() {
    Column(Modifier.fillMaxWidth().heightIn(min = 240.dp), horizontalAlignment = Alignment.CenterHorizontally,
           verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically)) {
        CircularProgressIndicator(color = builderAccent())
        BuilderCaption(StudioText.t("Weighing your goals against your week…"))
    }
}

// MARK: Goals

@Composable
private fun GoalsCard(goals: JSONObject, onTap: (Int) -> Unit, onMove: (Int, Int) -> Unit, onRemove: (String) -> Unit,
                      onDetails: (String) -> Unit, set: (String, Any?) -> Unit) {
    // Time and place stand before the picture tiles: below them they were out of sight, with Next in view.
    goals.optJSONObject("quick")?.let {
        QuickTime(it, set)
        BuilderSection(StudioText.t("What do you train for?"))
    }
    Text(StudioText.t("Pick what matters, then drag to put the most important first. The first goal leads; the others are kept going."),
         style = Forge.type.body, color = Forge.colors.textSecondary)
    StudioGoalStackView(goals.optJSONObject("stack") ?: JSONObject(), onTap, onMove, onRemove, onDetails)
    goals.optJSONObject("strengthOffer")?.takeIf { it.optBoolean("shown") }?.let { offer ->
        // The one offer of strength work when no goal asks for it (S23): two answers, no default.
        OfferCard("dumbbell.fill", studioTint(offer.str("tint")), StudioText.t("Add short strength sessions?"),
                  listOf(StudioText.t("Strength work keeps muscles and bones strong and helps your endurance too. Without it, the plan stays endurance only.")),
                  null, offer.answer(), StudioText.t("Yes, add them"), StudioText.t("No, endurance only")) { set("addsStrength", it) }
    }
    goals.optJSONObject("balanceOffer")?.takeIf { it.optBoolean("shown") }?.let { offer ->
        // The one offer of balance work from 65: asked once, two answers, no default.
        OfferCard("figure.stand", studioTint(offer.str("tint")), StudioText.t("Add balance work?"),
                  listOf(StudioText.t("Three short sessions a week, 15 to 20 minutes, at home.")),
                  StudioText.t("Recommended by the WHO for people over 65."), offer.answer(), StudioText.t("Yes, add balance"), StudioText.t("Not now")) {
            set("addsBalance", it)
        }
    }
}

private fun JSONObject.answer(): Boolean? = if (has("answer") && !isNull("answer")) optBoolean("answer") else null

@Composable
private fun OfferCard(symbol: String, tint: Color, title: String, lines: List<String>, small: String?, answer: Boolean?,
                      yes: String, no: String, onAnswer: (Boolean) -> Unit) {
    BuilderCard {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                BuilderSymbolTile(symbol, tint)
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(title, style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
                    for (line in lines) BuilderCaption(line)
                    if (small != null) BuilderCaption(small, color = Forge.colors.textTertiary)
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                BuilderAnswer(yes, answer == true, Modifier.weight(1f)) { onAnswer(true) }
                BuilderAnswer(no, answer == false, Modifier.weight(1f)) { onAnswer(false) }
            }
        }
    }
}

private fun ints(array: JSONArray?): List<Int> = (0 until (array?.length() ?: 0)).map { array!!.optInt(it) }

/** The quick path's time and place (B.4.3). */
@Composable
private fun QuickTime(quick: JSONObject, set: (String, Any?) -> Unit) {
    BuilderCard {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            BuilderSection(StudioText.t("How much time do you have?"))
            val days = ints(quick.optJSONArray("dayOptions"))
            ForgeSegmented(days.map { StudioText.t("%lld days", it) }, days.indexOf(quick.optInt("days")).coerceAtLeast(0),
                           Modifier.fillMaxWidth().semantics { contentDescription = StudioText.t("days a week") }) { set("quickDays", days[it]) }
            val minutes = ints(quick.optJSONArray("minuteOptions"))
            ForgeSegmented(minutes.map { StudioText.t("%lld min", it) }, minutes.indexOf(quick.optInt("minutes")).coerceAtLeast(0),
                           Modifier.fillMaxWidth().semantics { contentDescription = StudioText.t("minutes") }) { set("quickMinutes", minutes[it]) }
            BuilderSection(StudioText.t("Where do you train?"), Modifier.padding(top = 8.dp))
            val places = listOf("gym" to StudioText.t("Gym"), "home" to StudioText.t("Home"), "outside" to StudioText.t("Outside"))
            ForgeSegmented(places.map { it.second }, places.indexOfFirst { it.first == quick.optString("place") }.coerceAtLeast(0),
                           Modifier.fillMaxWidth()) { set("quickPlace", places[it].first) }
        }
    }
}

// MARK: Place and body

@Composable
private fun BodyCard(body: JSONObject, set: (String, Any?) -> Unit, onAddWanted: () -> Unit = {}) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        BuilderSection(StudioText.t("Where you train"))
        PlaceTiles(body.optString("place")) { set("place", it) }
    }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        BuilderSection(StudioText.t("Experience"))
        val levels = listOf("beginner" to StudioText.t("New"), "intermediate" to StudioText.t("Some years"), "advanced" to StudioText.t("Many years"))
        ForgeSegmented(levels.map { it.second }, levels.indexOfFirst { it.first == body.optString("experience") }.coerceAtLeast(0),
                       Modifier.fillMaxWidth()) { set("experience", levels[it].first) }
        if (body.optBoolean("belowSystem")) {
            BuilderCaption(StudioText.t("This system is made for more experience. The plan starts where you are and grows from there."))
        }
    }
    body.optJSONObject("usualWeek")?.let { w ->
        // A usual week of each endurance sport in the goals, filled in from the recorded weeks; a running goal without
        // recorded runs asks for the longest run too, so the plan does not start at the floor.
        BuilderCard {
            BuilderSection(StudioText.t("Your training in a usual week"))
            BuilderCaption(w.optString("caption"), Modifier.padding(top = 4.dp, bottom = 8.dp))
            w.optJSONArray("sports").objects().forEachIndexed { i, sport ->
                if (i > 0) BuilderDivider()
                val none = if (sport.optBoolean("recorded")) emptyList() else listOf<Pair<Int?, String>>(null to StudioText.t("None yet"))
                BuilderMenuRow(sport.optString("name"),
                               none + sport.optJSONArray("options").objects().map { it.optInt("minutes") to it.optString("label") },
                               sport.optionalInt("minutes"),
                               { set("weeklyMinutes", JSONObject().put("family", sport.optString("family")).put("minutes", it ?: JSONObject.NULL)) })
            }
            body.optJSONObject("running")?.let { r ->
                BuilderDivider()
                BuilderMenuRow(StudioText.t("Longest recent run"),
                               listOf<Pair<Int?, String>>(null to StudioText.t("Not sure")) + ints(r.optJSONArray("longestOptions")).map { it to StudioText.t("%lld min", it) },
                               r.optionalInt("longest"), { set("longestRun", it) })
            }
        }
    }
    body.optJSONObject("cycling")?.let { c ->
        BuilderCard {
            BuilderSection(StudioText.t("Cycling power"))
            BuilderCaption(StudioText.t("The power you can hold for a long time, about an hour. With it, rides show watts; without it, they show effort."),
                           Modifier.padding(top = 4.dp, bottom = 8.dp))
            BuilderMenuRow(StudioText.t("Your power (CP or FTP)"),
                           listOf<Pair<Int?, String>>(null to StudioText.t("Not sure")) + ints(c.optJSONArray("options")).map { it to StudioText.t("%lld W", it) },
                           c.optionalInt("power"), { set("criticalPower", it) })
        }
    }
    body.optJSONObject("swimming")?.let { s ->
        BuilderCard {
            BuilderSection(StudioText.t("Your swimming"))
            BuilderCaption(StudioText.t("Swim 400 m, rest, then 200 m, each as fast as you can hold evenly. With both times, swims show a pace per 100 m; without them, they show effort."),
                           Modifier.padding(top = 4.dp, bottom = 8.dp))
            s.str("learned")?.let {
                Row(Modifier.padding(bottom = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Icon(studioSymbol("checkmark.circle.fill"), null, tint = Forge.colors.text, modifier = Modifier.size(18.dp))
                    Text(it, style = Forge.type.caption, color = Forge.colors.text)
                }
            }
            Row(Modifier.fillMaxWidth().heightIn(min = 44.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(StudioText.t("Pool length"), Modifier.weight(1f), style = Forge.type.body, color = Forge.colors.text)
                ForgeSegmented(listOf(StudioText.t("25 m"), StudioText.t("50 m")), if (s.optionalInt("pool") == 50) 1 else 0, Modifier.width(160.dp)) {
                    set("poolLength", if (it == 1) 50 else null)
                }
            }
            BuilderDivider()
            SwimTime(StudioText.t("400 m time"), s.optJSONArray("options400").objects(), s.optionalInt("t400")) { set("swim400", it) }
            BuilderDivider()
            SwimTime(StudioText.t("200 m time"), s.optJSONArray("options200").objects(), s.optionalInt("t200")) { set("swim200", it) }
        }
    }
    BuilderCard {
        BuilderSection(StudioText.t("Spare these"), Modifier.padding(bottom = 8.dp))
        for (part in body.optJSONArray("spare").objects()) {
            BuilderToggle(part.optString("name"), part.optBoolean("on"),
                          { set("spare", JSONObject().put("part", part.optString("part")).put("on", it)) },
                          Modifier.padding(vertical = 2.dp))
        }
    }
    body.optJSONObject("strength")?.let { s ->
        StudioStrengthPrefsCard(prefs = s.optJSONObject("prefs") ?: JSONObject(), onChange = { set("strength", it) },
                                recommended = s.optJSONObject("recommended") ?: JSONObject(), detailed = s.optBoolean("detailed"))
        // The exercises the wearer asks for by hand; the plan is built around each one where it fits the week.
        StudioWantedExercisesCard(wanted = s.optJSONArray("wanted").objects(),
                                  onRemove = { set("want", JSONObject().put("exercise", it).put("on", false)) },
                                  onAdd = onAddWanted)
    }
    // What the plan already respects from the rest of the app; read only, changed where it is set.
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        BuilderSection(StudioText.t("Health and food"))
        BuilderGroup {
            HealthLine("heart.text.square.fill", Forge.colors.charge, body.optString("health"))
            body.str("food")?.let { food ->
                BuilderDivider(inset = 56.dp)
                HealthLine("fork.knife", Forge.colors.food, food)
            }
        }
    }
    body.optJSONObject("eating")?.let { eating -> StudioEatingCard(eating) { set("eating", it) } }
    BuilderCard {
        BuilderToggle(StudioText.t("Detailed sessions"), body.optBoolean("detailed"), { set("detailed", it) },
                      subtitle = StudioText.t("Paces, zones and reps in reserve instead of plain words."))
    }
}

private fun JSONObject.optionalInt(key: String): Int? = if (has(key) && !isNull(key)) optInt(key) else null

@Composable
private fun SwimTime(label: String, options: List<JSONObject>, selected: Int?, onSelect: (Int?) -> Unit) {
    BuilderMenuRow(label, listOf<Pair<Int?, String>>(null to StudioText.t("Not sure")) +
                       options.map { it.optInt("seconds") to it.optString("label") }, selected, onSelect)
}

@Composable
private fun HealthLine(symbol: String, tint: Color, text: String) {
    Row(Modifier.fillMaxWidth().padding(16.dp).semantics(mergeDescendants = true) {},
        verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        BuilderSymbolTile(symbol, tint)
        Text(text, Modifier.weight(1f), style = Forge.type.body, color = Forge.colors.text)
    }
}

/** Where the wearer trains as three large tiles, a picture and a word each; the chosen one is filled orange. */
@Composable
private fun PlaceTiles(place: String, onPick: (String) -> Unit) {
    val haptics = LocalHapticFeedback.current
    val places: List<Triple<String, ImageVector, String>> = listOf(
        Triple("gym", Icons.Rounded.FitnessCenter, StudioText.t("Gym")),
        Triple("home", Icons.Rounded.Home, StudioText.t("Home")),
        Triple("outside", Icons.Rounded.Park, StudioText.t("Outside")))
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for ((key, icon, name) in places) {
            val chosen = place == key
            Column(Modifier.weight(1f).heightIn(min = 88.dp).clip(RoundedCornerShape(studioCardRadius))
                    .background(if (chosen) builderAccent() else Forge.colors.surface)
                    .clickable(role = Role.RadioButton) {
                        haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        onPick(key)
                    }
                    .semantics(mergeDescendants = true) { selected = chosen }
                    .padding(vertical = 12.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically)) {
                Icon(icon, null, tint = if (chosen) studioOnAccent() else builderAccent(), modifier = Modifier.size(32.dp))
                Text(name, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), maxLines = 1,
                     overflow = TextOverflow.Ellipsis, color = if (chosen) studioOnAccent() else Forge.colors.text)
            }
        }
    }
}

// MARK: Strategies

@Composable
private fun StrategyCard(s: JSONObject, onCompare: (Boolean) -> Unit, onPick: (String) -> Unit) {
    when {
        s.optBoolean("solving") -> Solving()
        s.optBoolean("empty") -> Text(
            if (s.optBoolean("stop")) StudioText.t("Your health settings ask to hold off training for now, so no plan is built.")
            else StudioText.t("No plan fits yet. Add a goal or a day."), style = Forge.type.body, color = Forge.colors.textSecondary)
        else -> {
            s.optJSONObject("hero")?.let { StudioStrategyHero(it) }
            if (s.optBoolean("compareShown")) {
                val comparing = s.optBoolean("comparing")
                val turn by androidx.compose.animation.core.animateFloatAsState(if (comparing) 180f else 0f, label = "chevron")
                Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).clickable(role = Role.Button) { onCompare(!comparing) }
                        .semantics { selected = comparing },
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(StudioText.t("Compare three ways"), Modifier.weight(1f), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
                         color = Forge.colors.text)
                    Icon(studioSymbol("chevron.down"), null, tint = Forge.colors.text, modifier = Modifier.rotate(turn))
                }
            }
            s.optJSONObject("grid")?.let { grid ->
                StudioStrategyGrid(grid, onPick)
                s.str("footnote")?.let { BuilderCaption(it) }
            }
            for (sentence in s.optJSONArray("conflicts").let { a -> (0 until (a?.length() ?: 0)).map { a!!.optString(it) } }) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Top) {
                    Icon(studioSymbol("arrow.left.arrow.right"), null, tint = Forge.colors.textSecondary, modifier = Modifier.size(16.dp))
                    BuilderCaption(sentence)
                }
            }
            s.optJSONObject("forecast")?.let { chart ->
                BuilderCard {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        BuilderSection(StudioText.t("How fresh you are likely to be"))
                        StudioForecastChart(chart, height = 200.dp)
                    }
                }
            }
        }
    }
}

// MARK: Review

@Composable
private fun ReviewCard(r: JSONObject, quick: Boolean, onAdjust: () -> Unit, onAudit: () -> Unit,
                       onOpen: (JSONObject) -> Unit, onBegin: (String) -> Unit) {
    val hero = r.optJSONObject("hero") ?: return
    // The reveal: the plan as it will stand on its own page, its photo, name and figures first.
    StudioPlanHero(hero, Modifier.clip(RoundedCornerShape(studioCardRadius)).semantics { heading() },
                   height = 300.dp, topInset = 72.dp)
    if (quick) {
        r.str("reveal")?.let {
            Text(it, style = Forge.type.title2.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
        }
        BuilderCard {
            StudioSeasonBand(r.optJSONArray("season").objects(), currentWeek = null, eventWeek = null, selected = 0,
                             onSelectedChange = {})
        }
        Row(Modifier.heightIn(min = 44.dp).clickable(role = Role.Button, onClick = onAdjust),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Icon(studioSymbol("slider.horizontal.3"), null, tint = builderAccent(), modifier = Modifier.size(18.dp))
            Text(StudioText.t("Adjust"), style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = builderAccent())
        }
    }
    r.optJSONObject("begin")?.let { StudioBeginPicker(it, onBegin) }
    BuilderSection(StudioText.t("Your first week"))
    StudioWeekBoard(r.optJSONArray("days").objects(), canMove = { _, _ -> false }, onOpen = onOpen, today = r.str("today"))
    if (r.optBoolean("hasStrength")) {
        Text(StudioText.t("Tap a session to change its exercises before you start."),
             style = Forge.type.caption, color = Forge.colors.textSecondary)
    }
    val adjusted = r.optJSONArray("adjusted").let { a -> (0 until (a?.length() ?: 0)).map { a!!.optString(it) } }
    if (adjusted.isNotEmpty()) {
        BuilderCard {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                BuilderSection(StudioText.t("Adjusted for you"))
                for (line in adjusted) Text(line, style = Forge.type.body, color = Forge.colors.textSecondary)
            }
        }
    }
    Row(Modifier.heightIn(min = 44.dp).clickable(role = Role.Button, onClick = onAudit),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Icon(Icons.Rounded.Checklist, null, tint = builderAccent(), modifier = Modifier.size(18.dp))
        Text(StudioText.t("Check the whole plan"), style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = builderAccent())
    }
}

/** "When do you start?" (iOS `StudioBeginPicker`): today with the rest of this week, or the plan's own first day. */
@Composable
internal fun StudioBeginPicker(begin: JSONObject, onBegin: (String) -> Unit) {
    BuilderCard {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            BuilderSection(begin.optString("title"))
            val options = begin.optJSONArray("options").objects()
            ForgeSegmented(options.map { it.optString("label") },
                           options.indexOfFirst { it.optString("key") == begin.optString("chosen") }.coerceAtLeast(0),
                           Modifier.fillMaxWidth().semantics { contentDescription = begin.optString("title") }) {
                onBegin(options[it].optString("key"))
            }
            begin.str("line")?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textSecondary) }
        }
    }
}

// MARK: Footer

@Composable
private fun Footer(card: String, canAdvance: Boolean, saving: Boolean, onBack: () -> Unit, onNext: () -> Unit,
                   onStart: () -> Unit) {
    Row(Modifier.fillMaxWidth().background(Forge.colors.surface).navigationBarsPadding()
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        if (card != "goals") {
            // Back is a quiet neutral circle: one coloured button per step, the way forward.
            val back = StudioText.t("Back")
            Box(Modifier.size(50.dp).clip(CircleShape).background(studioFill()).clickable(role = Role.Button, onClick = onBack)
                    .semantics { contentDescription = back },
                contentAlignment = Alignment.Center) {
                Icon(studioSymbol("chevron.left"), null, tint = Forge.colors.text)
            }
        }
        val headline = Forge.type.headline.copy(fontWeight = FontWeight.Bold, fontSize = ForgeDisplaySize.headline)
        if (card == "review") {
            // While saving the button keeps its colour and only stops taking taps, with a spinner on it.
            Box(Modifier.weight(1f).height(50.dp).clip(CircleShape).background(builderAccent())
                    .clickable(enabled = !saving, role = Role.Button, onClick = onStart),
                contentAlignment = Alignment.Center) {
                Text(StudioText.t("Start plan"), Modifier.alpha(if (saving) 0f else 1f), style = headline, color = studioOnAccent())
                if (saving) CircularProgressIndicator(Modifier.size(22.dp), color = studioOnAccent(), strokeWidth = 2.dp)
            }
        } else {
            Box(Modifier.weight(1f).height(50.dp).clip(CircleShape)
                    .background(if (canAdvance) builderAccent() else studioFill())
                    .clickable(enabled = canAdvance, role = Role.Button, onClick = onNext),
                contentAlignment = Alignment.Center) {
                Text(StudioText.t("Next"), style = headline, color = if (canAdvance) studioOnAccent() else Forge.colors.textSecondary)
            }
        }
    }
}

/** The exercises the wearer asks for by hand (iOS `StudioWantedExercisesCard`). The plan is built around each one where
 *  it fits the week; the coach picks the rest. */
@Composable
internal fun StudioWantedExercisesCard(wanted: List<JSONObject>, onRemove: (String) -> Unit, onAdd: () -> Unit) {
    BuilderCard {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            BuilderSection(StudioText.t("Your exercises"), Modifier.semantics { heading() })
            Text(StudioText.t("The plan keeps these in your sessions where they fit your week. The coach picks the rest."),
                 style = Forge.type.caption, color = Forge.colors.textSecondary)
            for (exercise in wanted) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(exercise.optString("name"), style = Forge.type.body, color = Forge.colors.text,
                         modifier = Modifier.weight(1f))
                    Box(Modifier.heightIn(min = 44.dp).widthIn(min = 44.dp)
                            .clickable(role = Role.Button) { onRemove(exercise.optString("id")) }
                            .semantics { contentDescription = StudioText.t("Remove %@", exercise.optString("name")) },
                        contentAlignment = Alignment.Center) {
                        Text("✕", style = Forge.type.headline, color = Forge.colors.textSecondary)
                    }
                }
            }
            Row(Modifier.heightIn(min = 44.dp).clickable(role = Role.Button, onClick = onAdd),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(studioSymbol("plus.circle.fill"), null, tint = builderAccent(), modifier = Modifier.size(18.dp))
                Text(StudioText.t("Add exercise"), style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold),
                     color = builderAccent())
            }
        }
    }
}
