package com.noop.ui.forge

import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material.icons.rounded.DragHandle

import androidx.compose.material.icons.rounded.TrendingDown

import androidx.compose.material.icons.rounded.TrendingUp

import androidx.compose.foundation.shape.RoundedCornerShape

import androidx.compose.ui.draw.clip

import androidx.compose.foundation.clickable
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.RemoveCircleOutline
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Restaurant
import com.noop.R
import androidx.compose.ui.res.stringResource
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.rounded.Verified
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material.icons.rounded.SubdirectoryArrowRight
import androidx.compose.material.icons.rounded.NightsStay
import androidx.compose.material.icons.rounded.Coffee
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.Bed
import androidx.compose.material.icons.rounded.WineBar
import androidx.compose.material.icons.rounded.HourglassEmpty
import androidx.compose.material.icons.rounded.SouthEast
import androidx.compose.material.icons.rounded.NorthEast
import androidx.compose.material.icons.rounded.Straighten
import androidx.compose.material.icons.rounded.FitnessCenter
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Remove
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.DirectionsRun
import androidx.compose.material.icons.rounded.DirectionsWalk
import androidx.compose.material.icons.rounded.Healing
import androidx.compose.material.icons.rounded.LocalHospital
import androidx.compose.material.icons.rounded.MonitorHeart
import androidx.compose.material.icons.rounded.PauseCircle
import androidx.compose.material.icons.rounded.WavingHand
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.core.CoreTrainingFlagship
import com.noop.core.CoreTrainingGuidance
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import com.noop.ui.forge.studio.StudioActiveCard
import com.noop.ui.forge.studio.StudioBuilderView
import com.noop.ui.forge.studio.StudioCoachTexts
import com.noop.ui.forge.studio.StudioDraftRows
import com.noop.ui.forge.studio.StudioStartSheet
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.format.TextStyle

/**
 * Fork (DX23876), Training Load plan §9.7: the flagship training parts on the Training tab, as iOS's
 * `ForgeTrainingFlagship` after the design critique of 2026-11-30: the safety notes, then "Your plan" (the moments,
 * the way back after a break and the pain check as lines of one card, today's session of each plan as a card with its
 * picture and Done, a plan not started as a quiet row) and "Your body" (spared parts, "Go easy on a body part" and
 * "Not feeling well?" as rows of one group), the one offer of Detailed as a quiet line at the end. Every rule and
 * every word comes from the core (`CoreTrainingFlagship`, the guidance snapshot); this only lays it out.
 */
@Composable
internal fun ForgeTrainingFlagship(guidance: CoreTrainingGuidance.Snapshot?, onChanged: () -> Unit,
                                  strengthToday: (@Composable (com.noop.core.CorePlans.Plan?) -> Unit)? = null, hasStrengthToday: Boolean = false,
                                  onNewStrength: (() -> Unit)? = null, onOpenStrength: ((String) -> Unit)? = null,
                                  onWeek: (() -> Unit)? = null, onAsk: ((String) -> Unit)? = null,
                                  onStartRoutine: ((String) -> Unit)? = null, heartRate: () -> Int? = { null },
                                  showPlans: Boolean = true, showBody: Boolean = true, showSafety: Boolean = showPlans) {
    // The Training tab places "Your plans" and "Your body" as sections of their own (#96, `page.layout.*`), so it
    // draws this twice, each with one part; the safety notes ride with the plans, or with the body while those are hidden.
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var reload by remember { mutableIntStateOf(0) }
    // Each read below opens on what it held when the tab was last shown (`produceCachedState`) and reads again behind
    // it, so a return to Training draws the plans, the Studio and the cards at once.
    val texts by produceCachedState<CoreTrainingFlagship.Texts?>("training.flagship.texts", null) {
        withContext(Dispatchers.IO) { CoreTrainingFlagship.texts() }
    }
    val hold = guidance?.safety?.noProgression ?: false
    // The guidance read writes the plan days, so a new or changed plan shows them once that read is through.
    val synced by com.noop.core.TrainingGuidanceHolder.loads.collectAsState()
    val plansRead by produceCachedState<List<CoreTrainingFlagship.Plan>?>("training.flagship.plans.$hold", null,
                                    reload, guidance?.today, synced) {
        withContext(Dispatchers.IO) {
            listOfNotNull(CoreTrainingFlagship.plan(context, "walk", hold), CoreTrainingFlagship.plan(context, "run", hold))
        }
    }
    val plans = plansRead.orEmpty()
    // The followed strength plan, the strength side of iOS's "Your plans" (design round 2026-12-02).
    var strengthRead by remember { mutableStateOf(false) }
    val strength by produceCachedState<com.noop.core.CorePlans.Plan?>("training.flagship.strength.${onNewStrength != null}", null,
                                                                      reload, guidance?.today) {
        // Unless it holds a Studio plan's routines, which the Studio card shows, or nothing yet (iOS `strengthProgram`).
        if (onNewStrength == null) null
                else withContext(Dispatchers.IO) {
                    com.noop.core.CorePlans.snapshot()?.activeStrength?.takeUnless { it.isStudioCarrier || it.isUntouchedHolder }
                }.also { strengthRead = true }
    }
    // The Training Studio: the followed plan first, then its drafts (iOS `studio.load` and `studio.loadAgeLess`).
    val studio by produceCachedState<JSONObject?>("training.flagship.studio", null, reload, guidance?.today, hold) {
        withContext(Dispatchers.IO) { com.noop.core.CoreStudio.load(context) }
    }
    val studioActive = studio?.has("active") == true
    val studioDrafts = studio?.optJSONArray("drafts")?.length() ?: 0
    var building by remember { mutableStateOf<JSONObject?>(null) }
    // DEBUG: a Studio page a photo round asked for (iOS `StudioDemoPage.requested`), once the followed plan has loaded.
    var demoPage by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(studio) {
        if (studio != null) com.noop.ui.forge.studio.StudioDemoPage.requested(context)?.let { page ->
            if (page == "builder") building = JSONObject() else demoPage = page
        }
    }
    var choosingPlan by remember { mutableStateOf(false) }
    // The way in: three questions and one workout, and the plan it was accepted as until it is taken up.
    var findingFirst by remember { mutableStateOf(false) }
    var firstPicked by remember { mutableStateOf<JSONObject?>(null) }
    var unwell by remember { mutableStateOf(false) }
    var caring by remember { mutableStateOf(false) }
    var setup by remember { mutableStateOf<String?>(null) }
    var openPlan by remember { mutableStateOf<String?>(null) }
    val t = texts ?: return
    val m = t.more
    val colors = Forge.colors
    val green = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
    val stopped = guidance?.safety?.stop ?: false
    fun changed() {
        reload++
        onChanged()
        // A Studio change may move the plan's rows: its session notes follow (iOS `studioRemindersChanged`).
        scope.launch { runCatching { com.noop.ui.forge.studio.StudioReminderScheduler.replanIfChanged(context) } }
    }
    fun answer(id: String, value: String) {
        scope.launch {
            withContext(Dispatchers.IO) { CoreTrainingFlagship.answer(id, value) }
            changed()
        }
    }

    val lines = buildList {
        guidance?.momentTexts?.forEach { add(Triple(Icons.Rounded.AutoAwesome, colors.charge, it)) }
        guidance?.comebackText?.let { add(Triple(if (guidance.away) Icons.Rounded.PauseCircle else Icons.Rounded.WavingHand, green, it)) }
        guidance?.painCheckText?.let { add(Triple(Icons.Rounded.LocalHospital, colors.effort, it)) }
    }
    val kinds = plans.map { it.kind }.toSet()

    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
        if (showSafety) guidance?.let { g ->
            SafetyNotes(g.safety, t) { args ->
                scope.launch {
                    withContext(Dispatchers.IO) { CoreTrainingFlagship.updateSafety(context, args) }
                    changed()
                }
            }
        }
        val todayKey = LocalDate.now().toString()
        val anythingToday = hasStrengthToday || plans.any { p ->
            p.days.any { it.day == todayKey && (it.status == "planned" || it.status == "moved") }
        }
        // "Your plans", as iOS: every plan in one place, strength beside walking and running, one way to a new plan, the
        // week's plan from the heading, and the coach for today under them while nothing is left today.
        val hub = onNewStrength != null
        if (showPlans && (plans.isNotEmpty() || !stopped || lines.isNotEmpty() || studioActive || studioDrafts > 0 ||
                          (hub && (strength != null || strengthToday != null)))) {
            Row(verticalAlignment = Alignment.Bottom) {
                Box(Modifier.weight(1f)) { SectionTitle(if (hub) stringResource(R.string.forge_tr_your_plans) else m.yourPlan) }
                if (onWeek != null) TextButton(onClick = onWeek) {
                    Text(stringResource(R.string.forge_tr_week_link), color = green, style = Forge.type.subhead)
                }
            }
            if (lines.isNotEmpty()) ForgeCard(modifier = Modifier.fillMaxWidth()) {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    lines.forEach { (icon, tint, text) ->
                        Row(verticalAlignment = Alignment.Top) {
                            Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(20.dp))
                            Spacer(Modifier.width(10.dp))
                            Text(text, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.text)
                        }
                    }
                }
            }
            // The followed Studio plan on top, then its drafts (iOS `StudioActiveCard`, the draft rows).
            val studioCard: @Composable () -> Unit = {
                StudioActiveCard(revision = reload, onStartRoutine = { onStartRoutine?.invoke(it) },
                                 onStartRoutineFromSheet = onStartRoutine, heartRate = heartRate, onChanged = ::changed)
            }
            // A first workout and the four weeks after it have cards of their own (iOS `StudioFirstCard`).
            val firstFollowed = studio?.optJSONObject("active")?.has("firstSteps") == true
            if (studioActive && !firstFollowed) studioCard()
            if (hub) com.noop.ui.forge.studio.StudioFirstCard(revision = reload, starting = firstPicked, onStarted = { firstPicked = null },
                followed = firstFollowed, onStartRoutine = { onStartRoutine?.invoke(it) }, heartRate = heartRate,
                onGoOn = { building = JSONObject().put("quick", true).put("afterFirst", true) }, onChanged = ::changed, week = studioCard)
            else if (firstFollowed) studioCard()
            if (studioDrafts > 0) StudioDraftRows(revision = reload, onAsk = onAsk, onChanged = ::changed)
            // One strength card, as iOS's `ForgeStrengthPlanCard`: today's routine inside the followed plan, or the plan
            // alone when nothing is due today. Today's routines of a followed Studio plan start from its card instead.
            if (hub && strengthToday != null && !studioActive) strengthToday(strength)
            else strength?.let { plan ->
                TrainingPlannedToday(null, plan, onOpenPlan = { onOpenStrength?.invoke(plan.id) })
            }
            plans.forEach { p -> PlanTodayCard(p, t, onOpen = { openPlan = p.kind }, onAnswer = ::answer,
                                                onSettings = { setup = p.kind }) }
            // The day's strength offers under the plans, as iOS: an easier session, a lift that stands still, a set more or less.
            if (hub) StrengthOffersCard(rememberStrengthRound())
            // Everything has been read, no plan is followed or drafted and hardly any training lately: the first-run moment (iOS `firstPlanCard`).
            val noPlanYet = hub && plansRead != null && studio?.optBoolean("newcomer") == true && strengthRead && !studioActive && studioDrafts == 0 &&
                plans.isEmpty() && strength == null && strengthToday == null && !stopped
            if (noPlanYet) com.noop.ui.forge.studio.StudioFirstWayIn(onFind = { findingFirst = true },
                onWeek = { building = JSONObject().put("quick", true) }, onOther = { choosingPlan = true })
            if (hub) {
                if (!noPlanYet) ForgeCard(Modifier.fillMaxWidth(), contentPadding = 0.dp) {
                    Row(Modifier.fillMaxWidth().clickable(role = Role.Button) { choosingPlan = true }
                            .padding(horizontal = ForgeMetrics.space4).heightIn(min = 56.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(32.dp).clip(CircleShape).background(green.copy(alpha = 0.16f)), contentAlignment = Alignment.Center) {
                            Icon(Icons.Rounded.Add, contentDescription = null, tint = green, modifier = Modifier.size(18.dp))
                        }
                        Spacer(Modifier.width(12.dp))
                        Text(stringResource(R.string.forge_tr_new_plan), style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold),
                             color = colors.text, modifier = Modifier.weight(1f))
                        Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = colors.textTertiary, modifier = Modifier.size(18.dp))
                    }
                }
                if (onAsk != null && !anythingToday) {
                    val prompt = stringResource(R.string.forge_tr_coach_plan_prompt)
                    ForgeCapsuleChip(stringResource(R.string.forge_tr_coach_plan_today), Icons.Rounded.AutoAwesome) { onAsk(prompt) }
                }
            } else if (("walk" !in kinds || "run" !in kinds) && !stopped) ForgeCard(Modifier.fillMaxWidth(), contentPadding = 0.dp) {
                if ("walk" !in kinds) PlanStartRow("walk", t.startWalkPlan, m.walkPlanPitch, false) { setup = "walk" }
                if ("run" !in kinds) PlanStartRow("run", t.startRunPlan, m.runPlanPitch, "walk" !in kinds) { setup = "run" }
            }
        }
        if (showBody) SectionTitle(m.yourBody)
        if (showBody) ForgeCard(Modifier.fillMaxWidth(), contentPadding = 0.dp) {
            guidance?.bodyCare?.forEach { (part, text) ->
                Row(Modifier.fillMaxWidth().padding(horizontal = ForgeMetrics.space4, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    // On the same tile as the rows under it, so the names line up (ForgeMenuIcon).
                    ForgeMenuIcon(Icons.Rounded.Healing, colors.effort, MenuTileSize)
                    Spacer(Modifier.width(ForgeMetrics.space3))
                    Text(text, style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = colors.text,
                         modifier = Modifier.weight(1f))
                    TextButton(onClick = {
                        scope.launch {
                            withContext(Dispatchers.IO) { CoreTrainingFlagship.setBodyCare(context, part, null, remove = true) }
                            changed()
                        }
                    }) { Text(t.remove, color = green, fontWeight = FontWeight.SemiBold) }
                }
                Box(Modifier.padding(start = MenuRowLabelInset).fillMaxWidth().height(ForgeMetrics.hairline).background(colors.divider))
            }
            TrainingGroupRow(Icons.Rounded.Healing, colors.effort, t.goEasyOn, m.goEasyRowCaption, false) { caring = true }
            TrainingGroupRow(Icons.Rounded.LocalHospital, colors.cyclePeriod, t.unwellTitle, m.unwellRowCaption, true) {
                unwell = true
            }
        }
        // The one offer of Detailed after about four weeks (§9.3), a quiet line, never a switch the wearer did not make.
        if (showPlans && guidance?.offerDetailedMode == true) Column(Modifier.padding(horizontal = ForgeMetrics.space1, vertical = ForgeMetrics.space2)) {
            Text(t.offerDetailed, style = Forge.type.footnote, color = colors.textSecondary)
            Row {
                TextButton(onClick = { CoreTrainingFlagship.setMode(context, "detailed", true); changed() }) {
                    Text(t.showDetailed, color = green, fontWeight = FontWeight.SemiBold)
                }
                TextButton(onClick = { CoreTrainingFlagship.setMode(context, "simple", true); changed() }) {
                    Text(t.keepSimple, color = colors.textSecondary, fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }

    // The Studio's start (four ways in, then single-kind plans) unless the safety layer has stopped training, where only
    // the strength plan stays on offer (iOS `ForgeNewPlanSheet(offerStudio: false, ...)`).
    if (choosingPlan && stopped) NewPlanSheet(offerWalk = false, offerRun = false,
                                              t = t, onDismiss = { choosingPlan = false }) { choice ->
        choosingPlan = false
        if (choice == "strength") onNewStrength?.invoke()
    }
    if (choosingPlan && !stopped) StudioStartSheet(hasCoach = onAsk != null, offerWalk = "walk" !in kinds,
                                                   offerRun = "run" !in kinds, onDismiss = { choosingPlan = false }) { choice ->
        // The chooser closes first, then the chosen plan's own page opens: two sheets never stack (iOS `openPicked`).
        choosingPlan = false
        when (choice.optString("kind")) {
            "compose" -> building = JSONObject()
            "quick" -> building = JSONObject().put("quick", true)
            "system" -> building = JSONObject().put("system", choice.optString("system"))
            "coach" -> onAsk?.invoke(StudioCoachTexts.build())
            "importText" -> onAsk?.invoke(StudioCoachTexts.import(choice.optString("text")))
            "strength" -> onNewStrength?.invoke()
            "walk", "run" -> setup = choice.optString("kind")
        }
    }
    demoPage?.let { page ->
        val close = { demoPage = null; changed() }
        ForgeOverlayPage(onDismiss = close) {
            androidx.activity.compose.BackHandler { close() }
            com.noop.ui.forge.studio.StudioDemoPageView(page, onClose = close, heartRate = heartRate)
        }
    }
    if (findingFirst) ForgeOverlayPage(onDismiss = { findingFirst = false }) {
        androidx.activity.compose.BackHandler { findingFirst = false }
        com.noop.ui.forge.studio.StudioFirstWorkoutSheet(onStart = { findingFirst = false; firstPicked = it },
                                                        onClose = { findingFirst = false })
    }
    building?.let { request ->
        val close = { building = null }
        ForgeOverlayPage(onDismiss = close) {
            androidx.activity.compose.BackHandler { close() }
            StudioBuilderView(onFinished = { building = null; changed() }, onClose = close,
                              system = request.optString("system").takeIf { it.isNotEmpty() },
                              quick = request.optBoolean("quick"), afterFirst = request.optBoolean("afterFirst"))
        }
    }
    if (caring) BodyCareDialog(t, onDismiss = { caring = false }) { part, days ->
        caring = false
        scope.launch {
            withContext(Dispatchers.IO) { CoreTrainingFlagship.setBodyCare(context, part, days, remove = false) }
            changed()
        }
    }
    if (unwell) UnwellDialog(t, onDismiss = { unwell = false }) { signs ->
        unwell = false
        scope.launch {
            withContext(Dispatchers.IO) {
                CoreTrainingFlagship.updateSafety(context, JSONObject().put("action", "report").put("signs", JSONArray(signs)))
            }
            changed()
        }
    }
    setup?.let { kind ->
        val existing = plans.firstOrNull { it.kind == kind }
        PlanSetupDialog(kind, t, allowRace = guidance?.safety?.noAmbitiousTier != true, existing = existing,
                        onEnd = {
                            setup = null
                            scope.launch {
                                withContext(Dispatchers.IO) { CoreTrainingFlagship.end(context, kind) }
                                changed()
                            }
                        },
                        onDismiss = { setup = null }) { tier, days, start, race ->
            setup = null
            scope.launch {
                withContext(Dispatchers.IO) {
                    CoreTrainingFlagship.start(context, kind, tier, days, start, race?.day, race?.distance, race?.minutes,
                                               existing = existing?.raw)
                }
                changed()
            }
        }
    }
    openPlan?.let { kind ->
        val close = { openPlan = null; changed() }
        ForgeOverlayPage(onDismiss = close) {
            ForgeSceneBackdrop(ForgeBackdrop.Canvas) {
                androidx.activity.compose.BackHandler { close() }
                PlanPage(plans.firstOrNull { it.kind == kind }, t, onBack = close, onEnd = {
                    scope.launch {
                        withContext(Dispatchers.IO) { CoreTrainingFlagship.end(context, kind) }
                        close()
                    }
                })
            }
        }
    }
}

/** A section title, as iOS's Training tab heads its sections (`ForgeFont.section`). */
@Composable
private fun SectionTitle(text: String) {
    Text(text, style = Forge.type.title2, color = Forge.sceneInk.text,
         modifier = Modifier.fillMaxWidth().padding(horizontal = ForgeMetrics.space1).padding(top = ForgeMetrics.space3)
             .semantics { heading() })
}

@Composable
internal fun SafetyNotes(s: CoreTrainingGuidance.Safety, t: CoreTrainingFlagship.Texts, onUpdate: (JSONObject) -> Unit) {
    val critical = ForgeTokens.StrandPalette.statusCritical.resolve()
    val warning = ForgeTokens.StrandPalette.statusWarningForeground.resolve()
    if (s.doctorNote) Note(Icons.Rounded.LocalHospital, critical, t.doctorNoteTitle, t.doctorNoteBody) {
        TextButton(onClick = { onUpdate(JSONObject().put("action", "clear")) }) { Text(t.clearWarnings) }
    }
    if (s.showWarningSigns) {
        val body = listOfNotNull(t.pregnancyWarningSigns, t.pregnancyHolds, t.postpartumClearance.takeIf { s.postpartum })
            .joinToString(" ")
        Note(Icons.Rounded.MonitorHeart, warning, if (s.postpartum) t.postpartumTitle else t.pregnancyTitle, body) {}
    } else if (s.clearanceNote) {
        Note(Icons.Rounded.LocalHospital, Forge.colors.textSecondary, t.clearanceNote, null) {}
    }
    if (s.professionalNote) Note(Icons.Rounded.Healing, warning, t.professionalNoteTitle, t.professionalNoteBody) {}
    if (s.askPulseMedication) Note(Icons.Rounded.MonitorHeart, Forge.colors.textSecondary, t.pulseQuestionTitle,
                                   t.pulseQuestionBody) {
        Row {
            TextButton(onClick = { onUpdate(JSONObject().put("action", "pulseMedication").put("value", true)) }) { Text(t.yes) }
            TextButton(onClick = { onUpdate(JSONObject().put("action", "pulseMedication").put("value", false)) }) { Text(t.no) }
        }
    }
}

@Composable
private fun Note(icon: ImageVector, tint: Color, title: String, body: String?, actions: @Composable () -> Unit) {
    ForgeCard(modifier = Modifier.fillMaxWidth(), wash = tint) {
        Row(verticalAlignment = Alignment.Top) {
            Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(22.dp))
            Spacer(Modifier.width(ForgeMetrics.space3))
            Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
                Text(title, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
                body?.let { Text(it, style = Forge.type.body, color = Forge.colors.textSecondary) }
                actions()
            }
        }
    }
}

/**
 * Today's session of one plan, as iOS's `ForgePlanTodayCard`: its picture, the session in words, the plan and stage,
 * and Done as the one strong button; "it hurt" and "skipped" wait in a quieter menu. The card opens the plan's page.
 */
@Composable
private fun PlanTodayCard(p: CoreTrainingFlagship.Plan, t: CoreTrainingFlagship.Texts, onOpen: () -> Unit,
                          onAnswer: (String, String) -> Unit, onSettings: () -> Unit) {
    val colors = Forge.colors
    val m = t.more
    val green = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
    val onGreen = ForgeTokens.StrandPalette.forgeOnTrainingAccent.resolve()
    val today = LocalDate.now().toString()
    val entry = p.days.firstOrNull { it.day == today }
    val next = p.days.firstOrNull { it.day > today && (it.status == "planned" || it.status == "moved") }
    val overline = when {
        entry != null -> t.today
        next != null -> dayName(next.day)
        else -> p.name
    }
    val headline = entry?.text ?: next?.text ?: m.noSessionThisWeek
    var menu by remember { mutableStateOf(false) }
    ForgeCard(modifier = Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            PlanPhoto(p.kind, 168.dp, Modifier.clickable(role = Role.Button, onClick = onOpen))
            Row(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onOpen),
                verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(overline, style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold), color = green)
                    Text(headline, style = Forge.type.headline, color = colors.text)
                    Text(p.stageLine, style = Forge.type.footnote, color = colors.textSecondary)
                }
                // The plan's settings beside its title, as iOS's `ForgePlanSettingsButton`.
                Box(Modifier.size(ForgeMetrics.minHitTarget).clickable(role = Role.Button, onClick = onSettings),
                    contentAlignment = Alignment.Center) {
                    Box(Modifier.size(36.dp).background(colors.inset, CircleShape), contentAlignment = Alignment.Center) {
                        Icon(Icons.Rounded.Tune, contentDescription = t.more.planSettings, tint = colors.textSecondary,
                             modifier = Modifier.size(18.dp))
                    }
                }
            }
            if (entry != null && (entry.status == "planned" || entry.status == "moved")) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    Row(Modifier.heightIn(min = ForgeMetrics.minHitTarget).background(green, CircleShape)
                            .clickable(role = Role.Button) { onAnswer(entry.id, "done") }.padding(horizontal = 20.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Rounded.Check, contentDescription = null, tint = onGreen, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text(t.markDone, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = onGreen)
                    }
                    Box {
                        TextButton(onClick = { menu = true }) {
                            Text(m.otherAnswer, color = green, fontWeight = FontWeight.SemiBold)
                        }
                        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                            DropdownMenuItem(text = { Text(t.markPainful) }, onClick = { menu = false; onAnswer(entry.id, "painful") })
                            DropdownMenuItem(text = { Text(t.markSkipped) }, onClick = { menu = false; onAnswer(entry.id, "skipped") })
                        }
                    }
                }
            } else if (entry != null && (entry.status == "done" || entry.status == "skipped")) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(if (entry.status == "done") Icons.Rounded.CheckCircle else Icons.Rounded.RemoveCircleOutline,
                         contentDescription = null, tint = if (entry.status == "done") green else colors.textSecondary,
                         modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(8.dp))
                    Text(if (entry.status == "done") m.doneToday else m.skippedToday,
                         style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
                         color = if (entry.status == "done") green else colors.textSecondary, modifier = Modifier.weight(1f))
                    TextButton(onClick = { onAnswer(entry.id, "undo") }) {
                        Text(t.undo, color = green, fontWeight = FontWeight.SemiBold)
                    }
                }
            }
        }
    }
}

/**
 * A walking or running plan on its own page, as iOS's `ForgeLadderPlanPage`: the stage as a ring, the coming days,
 * how the plan grows, and ending it behind a confirmation.
 */
@Composable
private fun PlanPage(p: CoreTrainingFlagship.Plan?, t: CoreTrainingFlagship.Texts, onBack: () -> Unit, onEnd: () -> Unit) {
    val colors = Forge.colors
    val m = t.more
    val green = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
    var confirm by remember { mutableStateOf(false) }
    val today = LocalDate.now().toString()
    SettingsColumn {
        PageTitle(p?.name, onBack)
        if (p == null) return@SettingsColumn
        PlanPhoto(p.kind, 200.dp)
        ForgeCard(Modifier.fillMaxWidth()) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                val track = colors.inset
                Box(Modifier.size(84.dp), contentAlignment = Alignment.Center) {
                    androidx.compose.foundation.Canvas(Modifier.size(84.dp)) {
                        val stroke = androidx.compose.ui.graphics.drawscope.Stroke(width = 8.dp.toPx(),
                            cap = androidx.compose.ui.graphics.StrokeCap.Round)
                        val inset = 4.dp.toPx()
                        val arc = androidx.compose.ui.geometry.Size(size.width - 2 * inset, size.height - 2 * inset)
                        val at = androidx.compose.ui.geometry.Offset(inset, inset)
                        drawArc(track, 0f, 360f, false, topLeft = at, size = arc, style = stroke)
                        drawArc(green, -90f, 360f * (if (p.race) 0.5f else (p.step + 1f) / p.stepCount.coerceAtLeast(1)),
                                false, topLeft = at, size = arc, style = stroke)
                    }
                    Icon(if (p.kind == "walk") Icons.Rounded.DirectionsWalk else Icons.Rounded.DirectionsRun,
                         contentDescription = null, tint = green, modifier = Modifier.size(28.dp))
                }
                Spacer(Modifier.width(ForgeMetrics.space4))
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(p.stepText, style = Forge.type.title2, color = colors.text)
                    p.raceLine?.let { Text(it, style = Forge.type.body, color = colors.textSecondary) }
                    p.texts.getOrNull(p.step)?.let { Text(it, style = Forge.type.body, color = colors.textSecondary) }
                }
            }
        }
        Text(m.comingDays, style = Forge.type.headline, color = colors.text,
             modifier = Modifier.padding(horizontal = ForgeMetrics.space1, vertical = ForgeMetrics.space1))
        val shown = p.days.filter { it.day >= today }
        ForgeCard(Modifier.fillMaxWidth(), contentPadding = 0.dp) {
            if (shown.isEmpty()) Text(m.noSessionThisWeek, style = Forge.type.body, color = colors.textSecondary,
                                      modifier = Modifier.padding(ForgeMetrics.space4))
            shown.forEachIndexed { i, d ->
                if (i > 0) Box(Modifier.padding(start = 16.dp).fillMaxWidth().height(ForgeMetrics.hairline).background(colors.divider))
                Row(Modifier.fillMaxWidth().padding(horizontal = ForgeMetrics.space4, vertical = 12.dp),
                    verticalAlignment = Alignment.Top) {
                    Text(if (d.day == today) t.today else dayName(d.day),
                         style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.text,
                         modifier = Modifier.width(92.dp))
                    Text(d.text, style = Forge.type.body, color = colors.textSecondary, modifier = Modifier.weight(1f))
                    if (d.status == "done") Icon(Icons.Rounded.CheckCircle, contentDescription = t.markDone, tint = green,
                                                 modifier = Modifier.size(20.dp))
                }
            }
        }
        ForgeCard(Modifier.fillMaxWidth()) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(m.howItGrowsTitle, style = Forge.type.headline, color = colors.text)
                Text(p.growsText.ifEmpty { m.howItGrows }, style = Forge.type.body, color = colors.textSecondary)
            }
        }
        TextButton(onClick = { confirm = true }, modifier = Modifier.fillMaxWidth().padding(top = ForgeMetrics.space2)) {
            Text(t.endPlan, color = ForgeTokens.StrandPalette.statusCritical.resolve(), fontWeight = FontWeight.SemiBold)
        }
    }
    if (confirm) AlertDialog(
        onDismissRequest = { confirm = false },
        title = { Text(m.endPlanQuestion) },
        text = { Text(m.endPlanDetail) },
        confirmButton = {
            TextButton(onClick = { confirm = false; onEnd() }) {
                Text(t.endPlan, color = ForgeTokens.StrandPalette.statusCritical.resolve())
            }
        },
        dismissButton = { TextButton(onClick = { confirm = false }) { Text(t.cancel) } },
    )
}

private fun dayName(day: String): String = runCatching {
    LocalDate.parse(day).dayOfWeek.getDisplayName(TextStyle.FULL, java.util.Locale.getDefault())
}.getOrDefault(day)

@Composable
private fun UnwellDialog(t: CoreTrainingFlagship.Texts, onDismiss: () -> Unit, onSave: (List<String>) -> Unit) {
    var picked by remember { mutableStateOf(setOf<String>()) }
    com.noop.ui.NoopPageDialog(
        onDismissRequest = onDismiss,
        title = { Text(t.unwellTitle) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
                Text(t.unwellPrompt, style = Forge.type.body, color = Forge.colors.text)
                t.signs.forEach { (key, label) ->
                    ToggleRow(label, null, key in picked) { on -> picked = if (on) picked + key else picked - key }
                }
                Text(t.unwellFooter, style = Forge.type.footnote, color = Forge.colors.textSecondary)
            }
        },
        confirmButton = { TextButton(enabled = picked.isNotEmpty(), onClick = { onSave(picked.toList()) }) { Text(t.save) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(t.cancel) } },
    )
}

@Composable
private fun PlanSetupDialog(kind: String, t: CoreTrainingFlagship.Texts, allowRace: Boolean = true,
                            existing: CoreTrainingFlagship.Plan? = null, onEnd: () -> Unit = {}, onDismiss: () -> Unit,
                            onStart: (tier: String, days: List<Int>, start: Int, race: RaceChoice?) -> Unit) {
    // A running plan that is changed opens with its own answers, as iOS's `TrainingLadderSetupSheet(existing:)`.
    val stored = remember(existing?.raw) { existing?.raw?.let { runCatching { JSONObject(it) }.getOrNull() } }
    var tier by remember { mutableStateOf(existing?.tier ?: "beginner") }
    var raceDay by remember {
        mutableStateOf(stored?.optString("raceDay")?.let { runCatching { LocalDate.parse(it) }.getOrNull() }
                           ?: LocalDate.now().plusWeeks(12))
    }
    var raceDistance by remember { mutableStateOf(stored?.optString("raceDistance")?.ifEmpty { null } ?: "tenK") }
    var weekMinutes by remember { mutableIntStateOf(stored?.optInt("startMinutes", 120) ?: 120) }
    var pickingDate by remember { mutableStateOf(false) }
    var confirmEnd by remember { mutableStateOf(false) }
    var days by remember { mutableStateOf(existing?.weekdays?.toSet() ?: setOf(1, 3, 6)) }
    var start by remember(kind, tier) { mutableIntStateOf(0) }
    var steps by remember(kind, tier) { mutableStateOf(emptyList<String>()) }
    LaunchedEffect(kind, tier) {
        steps = withContext(Dispatchers.IO) { CoreTrainingFlagship.preview(kind, tier) }
    }
    com.noop.ui.NoopPageDialog(
        onDismissRequest = onDismiss,
        title = { Text(if (existing != null) t.more.planSettings else if (kind == "walk") t.walkPlanName else t.runPlanName) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()).padding(vertical = ForgeMetrics.space1), verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
                if (existing == null) Text(if (kind == "walk") t.more.walkPlanIntro else t.more.runPlanIntro,
                                           style = Forge.type.body, color = Forge.colors.text)
                if (kind == "run") {
                    Text(t.more.planKind, style = Forge.type.footnote, color = Forge.colors.textSecondary,
                         modifier = Modifier.padding(top = ForgeMetrics.space2))
                    ChoiceCheckRow(t.tierBeginner, tier == "beginner") { tier = "beginner" }
                    ChoiceCheckRow(t.tierLeisure, tier == "leisure") { tier = "leisure" }
                    if (allowRace) ChoiceCheckRow(t.more.tierAmbitious, tier == "ambitious") { tier = "ambitious" }
                }
                if (kind == "run" && tier == "ambitious") {
                    Text(t.more.raceIntro, style = Forge.type.footnote, color = Forge.colors.textSecondary)
                    Row(Modifier.fillMaxWidth().heightIn(min = ForgeMetrics.minHitTarget)
                            .clickable(role = Role.Button) { pickingDate = true }, verticalAlignment = Alignment.CenterVertically) {
                        Text(t.more.raceDay, style = Forge.type.body, color = Forge.colors.text, modifier = Modifier.weight(1f))
                        Text(raceDay.format(java.time.format.DateTimeFormatter.ofLocalizedDate(java.time.format.FormatStyle.MEDIUM)),
                             style = Forge.type.body, color = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve())
                    }
                    Text(t.more.raceDistanceTitle, style = Forge.type.footnote, color = Forge.colors.textSecondary)
                    t.more.distances.forEach { (k, label) -> ChoiceCheckRow(label, raceDistance == k) { raceDistance = k } }
                    Text(t.more.weeklyMinutesNow, style = Forge.type.footnote, color = Forge.colors.textSecondary)
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        androidx.compose.material3.IconButton(enabled = weekMinutes > 60, onClick = { weekMinutes -= 15 }) {
                            Icon(Icons.Rounded.Remove, contentDescription = t.more.weeklyMinutesNow)
                        }
                        Text(androidx.compose.ui.res.stringResource(com.noop.R.string.forge_race_minutes_a_week, weekMinutes), style = Forge.type.body, color = Forge.colors.text)
                        androidx.compose.material3.IconButton(enabled = weekMinutes < 600, onClick = { weekMinutes += 15 }) {
                            Icon(Icons.Rounded.Add, contentDescription = t.more.weeklyMinutesNow)
                        }
                    }
                }
                Text(t.days, style = Forge.type.footnote, color = Forge.colors.textSecondary,
                     modifier = Modifier.padding(top = ForgeMetrics.space2))
                val green = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
                val onGreen = ForgeTokens.StrandPalette.forgeOnTrainingAccent.resolve()
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    DayOfWeek.entries.forEach { d ->
                        val n = d.value   // 1 Monday … 7 Sunday, the core's `TrainingWeekday`
                        val on = n in days
                        val name = d.getDisplayName(TextStyle.FULL, java.util.Locale.getDefault())
                        Box(Modifier.weight(1f).heightIn(min = ForgeMetrics.minHitTarget)
                                .background(if (on) green else Forge.colors.inset, CircleShape)
                                .clickable(role = Role.Checkbox) { days = if (on) days - n else days + n }
                                .semantics { contentDescription = name; selected = on },
                            contentAlignment = Alignment.Center) {
                            Text(d.getDisplayName(TextStyle.SHORT, java.util.Locale.getDefault()).take(2),
                                 style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
                                 color = if (on) onGreen else Forge.colors.text)
                        }
                    }
                }
                Text(t.more.daysCaption, style = Forge.type.footnote, color = Forge.colors.textSecondary)
                if (existing == null) steps.getOrNull(start)?.let { stage ->
                    Text(t.startAt, style = Forge.type.footnote, color = Forge.colors.textSecondary)
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(com.noop.core.StudioText.t("Stage %lld of %lld", start + 1, steps.size),
                             style = Forge.type.body, color = Forge.colors.text, modifier = Modifier.weight(1f))
                        androidx.compose.material3.IconButton(enabled = start > 0, onClick = { start-- }) {
                            Icon(Icons.Rounded.Remove, contentDescription = t.startAt)
                        }
                        androidx.compose.material3.IconButton(enabled = start < steps.lastIndex, onClick = { start++ }) {
                            Icon(Icons.Rounded.Add, contentDescription = t.startAt)
                        }
                    }
                    Text(stage, style = Forge.type.footnote, color = Forge.colors.textSecondary)
                }
                Text(t.painNote, style = Forge.type.footnote, color = Forge.colors.textTertiary)
                if (existing != null) TextButton(onClick = { confirmEnd = true }, modifier = Modifier.fillMaxWidth()) {
                    Text(t.endPlan, color = ForgeTokens.StrandPalette.statusCritical.resolve(), fontWeight = FontWeight.SemiBold)
                }
            }
        },
        confirmButton = {
            TextButton(enabled = days.isNotEmpty(), onClick = {
                onStart(tier, days.sorted(), start,
                        if (kind == "run" && tier == "ambitious") RaceChoice(raceDay.toString(), raceDistance, weekMinutes) else null)
            }) { Text(if (existing == null) t.startPlan else t.more.done) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(t.cancel) } },
    )
    if (pickingDate) RaceDatePicker(raceDay, t.save, onDismiss = { pickingDate = false }) { raceDay = it; pickingDate = false }
    if (confirmEnd) androidx.compose.material3.AlertDialog(
        onDismissRequest = { confirmEnd = false },
        title = { Text(t.more.endPlanQuestion) },
        text = { Text(t.more.endPlanDetail) },
        confirmButton = {
            TextButton(onClick = { confirmEnd = false; onEnd() }) {
                Text(t.endPlan, color = ForgeTokens.StrandPalette.statusCritical.resolve())
            }
        },
        dismissButton = { TextButton(onClick = { confirmEnd = false }) { Text(t.cancel) } },
    )
}

/**
 * "Health and safety" (Q67, Q68), as iOS's `TrainingSafetySettings`: pregnancy or the time after a birth, the health
 * check and the pulse question. Each answer goes through the core (`safety.update`).
 */
@Composable
internal fun ForgeSafetySettings(onChanged: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var revision by remember { mutableIntStateOf(0) }
    val t by produceCachedState<CoreTrainingFlagship.Texts?>("training.flagship.texts", null) {
        withContext(Dispatchers.IO) { CoreTrainingFlagship.texts() }
    }
    val answers = remember(revision) { CoreTrainingFlagship.safetyAnswers(context) }
    val texts = t ?: return
    fun update(args: JSONObject) {
        scope.launch {
            withContext(Dispatchers.IO) { CoreTrainingFlagship.updateSafety(context, args) }
            revision++; onChanged()
        }
    }
    ForgeCard(modifier = Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
            Text(texts.healthAndSafety, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
            Text(texts.pregnancy, style = Forge.type.footnote, color = Forge.colors.textSecondary)
            listOf("none" to texts.notPregnant, "pregnant" to texts.pregnant, "postpartum" to texts.afterBirth).forEach { (raw, label) ->
                ChoiceCheckRow(label, answers.lifeState == raw) {
                    update(JSONObject().put("action", "lifeState").put("state", raw))
                }
            }
            Answer(texts.knownCondition, texts.knownConditionCaption, answers.knownCondition, texts) { v ->
                update(JSONObject().put("action", "knownCondition").apply { if (v != null) put("value", v) })
            }
            Answer(texts.pulseQuestionTitle, texts.pulseCaption, answers.pulseMedication, texts) { v ->
                update(JSONObject().put("action", "pulseMedication").apply { if (v != null) put("value", v) })
            }
        }
    }
}

@Composable
private fun Answer(title: String, caption: String, value: Boolean?, t: CoreTrainingFlagship.Texts, onSet: (Boolean?) -> Unit) {
    Column(Modifier.padding(top = ForgeMetrics.space2)) {
        Text(title, style = Forge.type.body, color = Forge.colors.text)
        Text(caption, style = Forge.type.footnote, color = Forge.colors.textSecondary)
        ChoiceCheckRow(t.notAnswered, value == null) { onSet(null) }
        ChoiceCheckRow(t.yes, value == true) { onSet(true) }
        ChoiceCheckRow(t.no, value == false) { onSet(false) }
    }
}

/** Simple or Detailed (§9.3), as iOS's `TrainingModeSettings`: the wearer's choice, never switched for them. */
@Composable
internal fun ForgeModeSettings(current: String, onChanged: () -> Unit) {
    val context = LocalContext.current
    val t by produceCachedState<CoreTrainingFlagship.Texts?>("training.flagship.texts", null) {
        withContext(Dispatchers.IO) { CoreTrainingFlagship.texts() }
    }
    val texts = t ?: return
    ForgeCard(modifier = Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
            Text(texts.modeTitle, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
            ForgeSegmented(texts.modes.map { it.second }, texts.modes.indexOfFirst { it.first == current }.coerceAtLeast(0),
                           Modifier.fillMaxWidth()) { i ->
                CoreTrainingFlagship.setMode(context, texts.modes[i].first, false); onChanged()
            }
            Text(texts.modeCaption, style = Forge.type.footnote, color = Forge.colors.textSecondary)
        }
    }
}

@Composable
private fun BodyCareDialog(t: CoreTrainingFlagship.Texts, onDismiss: () -> Unit, onSave: (String, Int?) -> Unit) {
    var part by remember { mutableStateOf("knee") }
    var days by remember { mutableStateOf<Int?>(7) }
    com.noop.ui.NoopPageDialog(
        onDismissRequest = onDismiss,
        title = { Text(t.goEasyOn) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
                Text(t.more.bodyPart, style = Forge.type.footnote, color = Forge.colors.textSecondary)
                t.parts.forEach { (key, label) -> ChoiceCheckRow(label, part == key) { part = key } }
                Text(t.more.howLong, style = Forge.type.footnote, color = Forge.colors.textSecondary,
                     modifier = Modifier.padding(top = ForgeMetrics.space2))
                listOf<Pair<Int?, String>>(7 to t.oneWeek, 14 to t.twoWeeks, null to t.untilRemoved).forEach { (d, label) ->
                    ChoiceCheckRow(label, days == d) { days = d }
                }
                Text(t.goEasyCaption, style = Forge.type.footnote, color = Forge.colors.textSecondary)
            }
        },
        confirmButton = { TextButton(onClick = { onSave(part, days) }) { Text(t.save) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(t.cancel) } },
    )
}

/** The race the setup chose: its day, distance and the running minutes a week now. */
private data class RaceChoice(val day: String, val distance: String, val minutes: Int)

/** The plan's photo, as iOS's `ForgePlanPhoto`: a woman for a profile set to female, cropped from the top. */
@Composable
private fun PlanPhoto(kind: String, height: androidx.compose.ui.unit.Dp, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val female = remember { com.noop.ui.ProfileStore.from(context).sex.lowercase() == "female" }
    val res = when {
        kind == "walk" && female -> com.noop.R.drawable.training_plan_walk_female
        kind == "walk" -> com.noop.R.drawable.training_plan_walk
        female -> com.noop.R.drawable.training_plan_run_female
        else -> com.noop.R.drawable.training_plan_run
    }
    androidx.compose.foundation.Image(androidx.compose.ui.res.painterResource(res), contentDescription = null,
        contentScale = androidx.compose.ui.layout.ContentScale.Crop, alignment = Alignment.TopCenter,
        modifier = modifier.fillMaxWidth().height(height).clip(RoundedCornerShape(10.dp)))
}

@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
private fun NewPlanSheet(offerWalk: Boolean, offerRun: Boolean, t: CoreTrainingFlagship.Texts, onDismiss: () -> Unit,
                         onPick: (String) -> Unit) {
    val colors = Forge.colors
    androidx.compose.material3.ModalBottomSheet(onDismissRequest = onDismiss, containerColor = colors.canvas) {
        Column(Modifier.padding(horizontal = ForgeMetrics.space4).padding(bottom = ForgeMetrics.space6),
               verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space4)) {
            Text(stringResource(R.string.forge_tr_which_plan), style = Forge.type.title2.copy(fontWeight = FontWeight.Bold),
                 color = colors.text, modifier = Modifier.padding(horizontal = ForgeMetrics.space1))
            ForgeCard(Modifier.fillMaxWidth(), contentPadding = 0.dp) {
                NewPlanRow(Icons.Rounded.FitnessCenter, colors.effort, stringResource(R.string.forge_tr_strength_plan),
                           stringResource(R.string.forge_tr_strength_plan_pitch), divider = false) { onPick("strength") }
                if (offerWalk) PlanStartRow("walk", t.startWalkPlan, t.more.walkPlanPitch, true) { onPick("walk") }
                if (offerRun) PlanStartRow("run", t.startRunPlan, t.more.runPlanPitch, true) { onPick("run") }
            }
        }
    }
}

@Composable
private fun NewPlanRow(icon: ImageVector, tint: Color, title: String, subtitle: String, divider: Boolean, onClick: () -> Unit) {
    val colors = Forge.colors
    if (divider) Box(Modifier.padding(start = 88.dp).fillMaxWidth().height(ForgeMetrics.hairline).background(colors.divider))
    Row(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = ForgeMetrics.space4, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(60.dp), contentAlignment = Alignment.Center) { PlanSymbolTile(icon, tint, 44.dp) }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(title, style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = colors.text)
            Text(subtitle, style = Forge.type.footnote, color = colors.textSecondary)
        }
        Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = colors.textTertiary, modifier = Modifier.size(18.dp))
    }
}

/** A plan not started, as iOS's `startRow`: its photo small beside what it is for. */
@Composable
private fun PlanStartRow(kind: String, title: String, subtitle: String, divider: Boolean, onClick: () -> Unit) {
    val colors = Forge.colors
    if (divider) Box(Modifier.padding(start = 88.dp).fillMaxWidth().height(ForgeMetrics.hairline).background(colors.divider))
    Row(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = ForgeMetrics.space4, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(60.dp)) { PlanPhoto(kind, 60.dp) }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(title, style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = colors.text)
            Text(subtitle, style = Forge.type.footnote, color = colors.textSecondary)
        }
        Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = colors.textTertiary, modifier = Modifier.size(18.dp))
    }
}

/** The race day, at least four weeks ahead, as iOS's `DatePicker(in: earliestRace...)`. */
@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
internal fun RaceDatePicker(initial: LocalDate, confirm: String, onDismiss: () -> Unit,
                            earliest: LocalDate = LocalDate.now().plusWeeks(4), onPick: (LocalDate) -> Unit) {
    val zone = java.time.ZoneOffset.UTC
    val state = androidx.compose.material3.rememberDatePickerState(
        initialSelectedDateMillis = initial.atStartOfDay(zone).toInstant().toEpochMilli())
    androidx.compose.material3.DatePickerDialog(
        onDismissRequest = onDismiss,
        confirmButton = {
            TextButton(onClick = {
                val picked = state.selectedDateMillis?.let { java.time.Instant.ofEpochMilli(it).atZone(zone).toLocalDate() }
                onPick(maxOf(picked ?: initial, earliest))
            }) { Text(confirm) }
        },
    ) { androidx.compose.material3.DatePicker(state) }
}

/** A rounded tile carrying a symbol on its measure's colour, as iOS's `ForgeSymbolTile`. */
@Composable
internal fun PlanSymbolTile(icon: androidx.compose.ui.graphics.vector.ImageVector, tint: androidx.compose.ui.graphics.Color,
                            size: androidx.compose.ui.unit.Dp = 34.dp) {
    Box(Modifier.size(size).clip(RoundedCornerShape(size * 0.24f))
            .background(androidx.compose.ui.graphics.Brush.verticalGradient(listOf(tint.copy(alpha = 0.85f), tint))),
        contentAlignment = Alignment.Center) {
        Icon(icon, contentDescription = null, tint = androidx.compose.ui.graphics.Color.White, modifier = Modifier.size(size * 0.5f))
    }
}

/** A capsule with a small symbol and a short word, as iOS's chips on the training cards. */
@Composable
private fun PlanChip(icon: androidx.compose.ui.graphics.vector.ImageVector, text: String,
                     color: androidx.compose.ui.graphics.Color, fill: androidx.compose.ui.graphics.Color) {
    Row(Modifier.clip(CircleShape).background(fill).padding(horizontal = 8.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, contentDescription = null, tint = color, modifier = Modifier.size(12.dp))
        Spacer(Modifier.width(4.dp))
        Text(text, style = Forge.type.footnote.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold),
             color = color, maxLines = 2)
    }
}

/** "Your fitness" (Q74), as iOS's `ForgeFitnessProfileCard`: the headline with its direction and what it is compared
 *  with, then one row per dimension with its symbol tile and a short direction chip. */
@Composable
internal fun ForgeFitnessProfileCard(revision: Int, workoutRunning: Boolean, onStartWalk: () -> Unit) {
    val context = LocalContext.current
    // Opens on the profile it held when the tab was last shown, and reads again behind it.
    val profile by produceCachedState<com.noop.core.CoreFitness.Profile?>("training.fitnessProfile", null, revision) {
        withContext(Dispatchers.IO) { com.noop.core.CoreFitness.profile(context) }
    }
    val p = profile ?: return
    val colors = Forge.colors
    val green = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
    SectionTitle(p.title)
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(when (p.headlineDirection) {
                        "better" -> Icons.Rounded.TrendingUp
                        "worse" -> Icons.Rounded.TrendingDown
                        "unknown" -> Icons.Rounded.HourglassEmpty
                        else -> Icons.Rounded.DragHandle
                     }, contentDescription = null,
                     tint = when (p.headlineDirection) { "better" -> green; "worse" -> colors.effort; else -> colors.textSecondary },
                     modifier = Modifier.size(24.dp))
                Spacer(Modifier.width(12.dp))
                Column {
                    Text(p.headline, style = Forge.type.headline, color = colors.text)
                    Text(p.comparedWith, style = Forge.type.footnote, color = colors.textSecondary)
                }
            }
            Column {
                p.rows.forEachIndexed { i, r ->
                    if (i > 0) Box(Modifier.padding(start = 44.dp).fillMaxWidth().height(ForgeMetrics.hairline).background(colors.divider))
                    val (icon, tint) = when (r.dimension) {
                        "endurance" -> Icons.Rounded.Favorite to TrainingLane.Cardio.color
                        "strength" -> Icons.Rounded.FitnessCenter to TrainingLane.Strength.color
                        "movement" -> Icons.Rounded.DirectionsWalk to green
                        else -> Icons.Rounded.Straighten to colors.textSecondary
                    }
                    Row(Modifier.fillMaxWidth().padding(vertical = 8.dp).semantics(mergeDescendants = true) {},
                        verticalAlignment = Alignment.CenterVertically) {
                        PlanSymbolTile(icon, tint, 32.dp)
                        Spacer(Modifier.width(12.dp))
                        Text(r.name, style = Forge.type.body.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold),
                             color = colors.text, maxLines = 2, modifier = Modifier.weight(1f))
                        Spacer(Modifier.width(8.dp))
                        PlanChip(when (r.direction) {
                                     "better" -> Icons.Rounded.NorthEast
                                     "worse" -> Icons.Rounded.SouthEast
                                     "same" -> Icons.Rounded.DragHandle
                                     else -> Icons.Rounded.HourglassEmpty
                                 }, r.shortText,
                                 when (r.direction) { "better" -> green; "worse" -> colors.effort; else -> colors.textSecondary },
                                 colors.inset)
                    }
                }
            }
            // The self tests belong to the profile they feed (critique 2026-12-01), as iOS's `ForgeSelfTestsSection`.
            Box(Modifier.fillMaxWidth().height(ForgeMetrics.hairline).background(colors.divider))
            ForgeSelfTestsSection(revision, workoutRunning, onStartWalk)
        }
    }
}

/** "What works for you" (Q50 to Q52), as iOS's `ForgeWhatWorksCard`: one row per pair with its symbol tile, a stage
 *  capsule and either a scale from worse to better or a count towards the first impression. */
@Composable
internal fun ForgeWhatWorksCard(revision: Int) {
    // Opens on what it held when the tab was last shown, and reads again behind it.
    val data by produceCachedState<com.noop.core.CoreFitness.WhatWorks?>("training.whatWorks", null, revision) {
        withContext(Dispatchers.IO) { com.noop.core.CoreFitness.whatWorks() }
    }
    val w = data ?: return
    if (w.rows.isEmpty()) return
    val colors = Forge.colors
    val green = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
    var explaining by remember { mutableStateOf(false) }
    var expanded by remember { mutableStateOf(false) }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.weight(1f)) { SectionTitle(w.title) }
        androidx.compose.material3.IconButton(onClick = { explaining = !explaining }, modifier = Modifier.size(44.dp)) {
            Icon(Icons.Outlined.Info, contentDescription = stringResource(R.string.forge_ex_what_this_means), tint = colors.textSecondary)
        }
    }
    ForgeCard(Modifier.fillMaxWidth()) {
        Column {
            if (explaining) Text(w.intro, style = Forge.type.footnote, color = colors.textSecondary,
                                 modifier = Modifier.padding(bottom = 12.dp))
            // Compact until opened (critique 2026-12-01): the first ones, which the core orders answers first.
            val shown = if (expanded) w.rows else w.rows.take(w.compactCount)
            shown.forEachIndexed { i, r ->
                if (i > 0) Box(Modifier.padding(start = 48.dp).fillMaxWidth().height(ForgeMetrics.hairline).background(colors.divider))
                val (icon, tint) = when (r.id) {
                    "alcohol.recovery" -> Icons.Rounded.WineBar to colors.charge
                    "sleepDebt.strength" -> Icons.Rounded.Bed to green
                    "sleep.effort" -> Icons.Rounded.Bedtime to green
                    "caffeine.strength" -> Icons.Rounded.Coffee to green
                    "sleep.heartCost" -> Icons.Rounded.Favorite to colors.effort
                    "carbs.longSession" -> Icons.Rounded.Restaurant to colors.carbs
                    else -> Icons.Rounded.NightsStay to colors.rest
                }
                Row(Modifier.fillMaxWidth().padding(vertical = 12.dp).semantics(mergeDescendants = true) {}) {
                    PlanSymbolTile(icon, tint, 36.dp)
                    Spacer(Modifier.width(12.dp))
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(r.factor, style = Forge.type.body.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold),
                                 color = colors.text)
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Rounded.SubdirectoryArrowRight, null, tint = colors.textSecondary, modifier = Modifier.size(12.dp))
                                Spacer(Modifier.width(4.dp))
                                Text(r.outcome, style = Forge.type.footnote, color = colors.textSecondary)
                            }
                        }
                        val clear = r.stage == "clear"
                        PlanChip(when (r.stage) {
                                     "notEnough" -> Icons.Rounded.HourglassEmpty
                                     "firstImpression" -> Icons.Rounded.Visibility
                                     "clear" -> Icons.Rounded.Verified
                                     else -> Icons.Rounded.DragHandle
                                 }, r.stageText, if (clear) androidx.compose.ui.graphics.Color.White else colors.text.copy(alpha = 0.75f),
                                 if (clear) tint else colors.inset)
                        val d = r.difference; val lo = r.low; val hi = r.high
                        if (r.stage == "notEnough" || d == null || lo == null || hi == null) {
                            Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                                repeat(r.needed) { k ->
                                    Box(Modifier.weight(1f).height(6.dp).clip(CircleShape)
                                            .background(if (k < r.counted) tint else colors.inset))
                                }
                            }
                        } else {
                            EffectScale(d, lo, hi, if (clear) tint else colors.textSecondary, w.worseEnd, w.betterEnd)
                        }
                        Text(r.detail, style = Forge.type.footnote, color = colors.textSecondary)
                    }
                }
            }
            if (w.rows.size > w.compactCount) {
                Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).clickable { expanded = !expanded },
                    horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                    Text(if (expanded) w.showFewer else w.showAll,
                         style = Forge.type.subhead.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold), color = green)
                    Spacer(Modifier.width(4.dp))
                    Icon(if (expanded) Icons.Rounded.KeyboardArrowUp else Icons.Rounded.KeyboardArrowDown, null, tint = green,
                         modifier = Modifier.size(18.dp))
                }
            }
        }
    }
}

/** The scale from worse to better: the zero line in the middle, the range as a band, the difference as a dot. */
@Composable
private fun EffectScale(difference: Double, low: Double, high: Double, tint: androidx.compose.ui.graphics.Color,
                        worse: String, better: String) {
    val colors = Forge.colors
    val card = colors.surface
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        androidx.compose.foundation.Canvas(Modifier.fillMaxWidth().height(14.dp)) {
            val span = maxOf(kotlin.math.abs(low), kotlin.math.abs(high), kotlin.math.abs(difference), 0.5) * 1.15
            fun x(v: Double) = ((v / span + 1) / 2 * size.width).toFloat()
            val mid = size.height / 2
            val r = 3.dp.toPx()
            drawRoundRect(colors.inset, topLeft = androidx.compose.ui.geometry.Offset(0f, mid - r),
                          size = androidx.compose.ui.geometry.Size(size.width, 2 * r),
                          cornerRadius = androidx.compose.ui.geometry.CornerRadius(r))
            drawRoundRect(tint.copy(alpha = 0.35f), topLeft = androidx.compose.ui.geometry.Offset(x(low), mid - r),
                          size = androidx.compose.ui.geometry.Size(maxOf(x(high) - x(low), 2 * r), 2 * r),
                          cornerRadius = androidx.compose.ui.geometry.CornerRadius(r))
            drawRect(colors.textSecondary, topLeft = androidx.compose.ui.geometry.Offset(size.width / 2 - 1.dp.toPx(), 0f),
                     size = androidx.compose.ui.geometry.Size(2.dp.toPx(), size.height))
            drawCircle(card, radius = 7.dp.toPx(), center = androidx.compose.ui.geometry.Offset(x(difference), mid))
            drawCircle(tint, radius = 5.dp.toPx(), center = androidx.compose.ui.geometry.Offset(x(difference), mid))
        }
        Row(Modifier.fillMaxWidth()) {
            Text(worse, style = Forge.type.caption, color = colors.textTertiary, modifier = Modifier.weight(1f))
            Text(better, style = Forge.type.caption, color = colors.textTertiary)
        }
    }
}

/** The self tests (Q30, Q74) inside "Your fitness", as iOS's `ForgeSelfTestsSection`: the walk starts in the logger,
 *  the counted tests take a stepper; every row and word from the core (`fitness.selfTests`). */
@Composable
private fun ForgeSelfTestsSection(revision: Int, workoutRunning: Boolean, onStartWalk: () -> Unit) {
    val context = LocalContext.current
    var bump by remember { mutableStateOf(0) }
    val data by produceCachedState<com.noop.core.CoreFitness.SelfTestsView?>("training.selfTests", null, revision, bump) {
        withContext(Dispatchers.IO) { com.noop.core.CoreFitness.selfTests(context) }
    }
    val v = data ?: return
    val colors = Forge.colors
    val green = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
    var counting by remember { mutableStateOf<com.noop.core.CoreFitness.SelfRow?>(null) }
    var count by remember { mutableStateOf(10) }
    Column {
        Text(v.title, style = Forge.type.subhead.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold),
             color = colors.textSecondary, modifier = Modifier.padding(bottom = 4.dp).semantics { heading() })
        v.rows.forEachIndexed { i, r ->
            if (i > 0) Box(Modifier.padding(start = 44.dp).fillMaxWidth().height(ForgeMetrics.hairline).background(colors.divider))
            Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                PlanSymbolTile(if (r.logger) Icons.Rounded.DirectionsWalk else Icons.Rounded.FitnessCenter, green, 32.dp)
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text(r.name, style = Forge.type.body.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold), color = colors.text)
                    Text(listOfNotNull(r.value, r.line).joinToString(" · "), style = Forge.type.footnote, color = colors.textSecondary)
                }
                TextButton(enabled = !(r.logger && workoutRunning),
                           onClick = { if (r.logger) onStartWalk() else { count = 10; counting = r } }) {
                    Text(if (r.logger) v.start else v.enter, maxLines = 1)
                }
            }
        }
        if (workoutRunning) Text(v.finishWorkoutFirst, style = Forge.type.footnote, color = colors.textSecondary)
        Text(v.note, style = Forge.type.footnote, color = colors.textSecondary, modifier = Modifier.padding(top = 8.dp))
    }
    counting?.let { r ->
        com.noop.ui.NoopPageDialog(
            onDismissRequest = { counting = null },
            title = { Text(r.name) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(r.how, style = Forge.type.body, color = colors.text)
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        TextButton(onClick = { count = (count - 1).coerceAtLeast(0) }) { Text(stringResource(R.string.gp_minus)) }
                        Text(count.toString(), style = Forge.type.title2, color = colors.text)
                        TextButton(onClick = { count = (count + 1).coerceAtMost(200) }) { Text(stringResource(R.string.gp_plus)) }
                    }
                    Text(v.warning, style = Forge.type.footnote, color = colors.textSecondary)
                }
            },
            confirmButton = {
                TextButton(enabled = count > 0, onClick = {
                    val counted = count
                    counting = null
                    ForgeWrites.run(after = { bump++ }) { com.noop.core.CoreFitness.selfRecord(context, r.kind, counted) }
                }) { Text(v.save) }
            },
            dismissButton = { TextButton(onClick = { counting = null }) { Text(com.noop.core.StudioText.t("Cancel")) } })
    }
}
