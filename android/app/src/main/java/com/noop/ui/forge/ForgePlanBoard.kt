package com.noop.ui.forge

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.material.icons.rounded.ArrowForward
import androidx.compose.material.icons.rounded.AutoAwesome
import com.noop.R
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Feedback
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.Forum
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.Medication
import androidx.compose.material.icons.rounded.RadioButtonUnchecked
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.unit.Dp
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AccessibilityNew
import androidx.compose.material.icons.rounded.ArrowOutward
import androidx.compose.material.icons.rounded.CalendarMonth
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.LibraryBooks
import androidx.compose.material.icons.rounded.FileDownload
import androidx.compose.material.icons.rounded.Spa
import androidx.compose.material.icons.rounded.Whatshot
import androidx.compose.material.icons.rounded.EmojiEvents
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material.icons.rounded.ChildCare
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.combinedClickable
import androidx.compose.material.icons.rounded.Check
import androidx.compose.ui.unit.sp
import androidx.compose.material.icons.rounded.EventRepeat
import androidx.compose.material.icons.rounded.Scale
import androidx.compose.material.icons.rounded.CenterFocusStrong
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.DirectionsRun
import androidx.compose.material.icons.rounded.DirectionsWalk
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.FitnessCenter
import androidx.compose.material.icons.rounded.Flag
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material.icons.rounded.Layers
import androidx.compose.material.icons.rounded.Healing
import androidx.compose.material.icons.rounded.LocationCity
import androidx.compose.material.icons.rounded.MonitorHeart
import androidx.compose.material.icons.rounded.Park
import androidx.compose.material.icons.rounded.Place
import androidx.compose.material.icons.rounded.PushPin
import androidx.compose.material.icons.rounded.Restaurant
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.material.icons.rounded.Autorenew
import androidx.compose.material.icons.rounded.TrackChanges
import androidx.compose.material.icons.rounded.TrendingDown
import androidx.compose.material.icons.rounded.TrendingFlat
import androidx.compose.material.icons.rounded.TrendingUp
import androidx.compose.material.icons.rounded.SyncAlt
import androidx.compose.material3.Icon
import androidx.compose.material3.Switch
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.core.CorePlans
import com.noop.core.CoreTrainingFlagship
import com.noop.ui.NoopPrefs
import kotlinx.coroutines.launch
import org.json.JSONObject

/**
 * "Build a plan" (strength planner, 2026-12-07): a few cards, then the plan as a board that every answer rebuilds,
 * the iPhone's `TrainingPlanBuilderView`. The path, the plan, the reasons and the words all come from the core
 * (`plans.intake`, `plans.build`, `plans.boardTexts`); this file only draws them. With [adjusting] the board opens on
 * that saved plan with the answers it was made from (`plans.reopen`) and saving changes it in place.
 */
@Composable
internal fun ForgePlanBuilder(onBack: () -> Unit, onSaved: (String) -> Unit, adjusting: String? = null) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val prefs = remember(context) { NoopPrefs.of(context) }
    // Read first in the page's one opening read; nothing below asks for it before the path ([intake]) is there.
    var usualEquipment by remember { mutableStateOf<List<String>>(emptyList()) }
    val profiles = remember { prefs.getString("training.equipmentProfiles", null) }
    val detailed = remember { (prefs.getString("training.detailMode", null) ?: "detailed") == "detailed" }
    val firstWeekday = remember { if (prefs.getString("training.weekStartsOn", null) == "sunday") 1 else 2 }
    val weekOrder = remember(firstWeekday) { if (firstWeekday == 1) listOf(7, 1, 2, 3, 4, 5, 6) else (1..7).toList() }
    val age = remember { com.noop.ui.ProfileStore.from(context).age.takeIf { it > 0 } }
    val accent = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()

    var t by remember { mutableStateOf<Map<String, String>>(emptyMap()) }
    var intake by remember { mutableStateOf<CorePlans.Intake?>(null) }
    var step by remember { mutableIntStateOf(0) }
    var answers by remember { mutableStateOf(BoardAnswers()) }
    var reopened by remember { mutableStateOf<CorePlans.Reopened?>(null) }
    var resting by remember { mutableStateOf<String?>(null) }
    var adjustingActive by remember { mutableStateOf(false) }
    var preview by remember { mutableStateOf<CorePlans.Preview?>(null) }
    var lastTimes by remember { mutableStateOf<Map<String, CorePlans.LastTime>>(emptyMap()) }
    var revision by remember { mutableIntStateOf(0) }
    var busy by remember { mutableStateOf(false) }
    var lever by remember { mutableStateOf<String?>(null) }
    var confirming by remember { mutableStateOf<String?>(null) }
    var swapping by remember { mutableStateOf<CorePlans.PreviewEntry?>(null) }
    var moving by remember { mutableStateOf<Int?>(null) }
    // The coach's brief (K1 to K7) and its door: "Tell the coach about you" only while the coach is on and its
    // provider takes tools, since only a tool call fills the cards.
    var brief by remember { mutableStateOf<CorePlans.CoachBrief?>(null) }
    var coachDoor by remember { mutableStateOf(false) }
    var talking by remember { mutableStateOf(false) }
    val coachOn = remember { NoopPrefs.coachEnabled(context) }

    // A ready-made programme, or a saved plan the board cannot build again, keeps its shape and only swaps.
    val keepsShape = answers.template != null || (reopened?.let { !it.rebuilds && !answers.makeOwn } ?: false)
    val movesDays = !keepsShape

    suspend fun loadIntake(template: String?, place: String?) = core(context) {
        val safety = CoreTrainingFlagship.safetyAnswers(context)
        // A brief that suggests health answers opens the health card again for the wearer to confirm.
        val healthOpen = brief?.let { it.hasSuggestion || it.heardSigns.isNotEmpty() } == true
        CorePlans.intake(equipmentKnown = usualEquipment.isNotEmpty(), healthAnswered = safety.knownCondition != null && !healthOpen,
                         hasEatingPlan = prefs.getString("food.plan", null) != null, detailed = detailed,
                         muscleIds = BOARD_MUSCLE_IDS, bodyCare = CoreTrainingFlagship.bodyCare(context),
                         safety = CoreTrainingFlagship.safetyJSON(context), age = age, equipment = usualEquipment,
                         firstWeekday = firstWeekday, template = template, place = place, profiles = profiles ?: "{}")
    }

    LaunchedEffect(Unit) {
        t = core(context) { CorePlans.boardTexts() }
        usualEquipment = core(context) { com.noop.core.CoreTraining.effectiveEquipment(context).toList() }
        val safety = CoreTrainingFlagship.safetyAnswers(context)
        if (coachOn && adjusting == null) {
            brief = core(context) { CorePlans.coachBrief(CoreTrainingFlagship.safetyJSON(context)) }
            coachDoor = core(context) { com.noop.core.CoreCoach.toolsActive() }
        }
        val path = loadIntake(null, null)
        intake = path
        var next = answers
        path?.let {
            next = next.copy(days = it.daysPerWeek, minutes = it.minutes, experience = it.experience,
                             knownCondition = safety.knownCondition, pulseMedication = safety.pulseMedication,
                             spare = it.spared.toSet())
        }
        if (adjusting != null) {
            val r = core(context) { CorePlans.reopen(adjusting, TrainingStepPrefs.weightIncrementKg(context)) }
            if (r != null) {
                reopened = r
                next = next.copy(days = r.daysPerWeek, minutes = r.minutes, experience = r.experience, emphasis = r.emphasis,
                                 weightStepKg = r.weightStepKg, focus = r.focus, pins = r.pins, template = r.templateId,
                                 goal = r.goal ?: next.goal, place = r.place, cue = r.cue,
                                 dueDay = r.dueDay?.let { runCatching { java.time.LocalDate.parse(it) }.getOrNull() },
                                 important = r.important, blockWeeks = r.blockWeeks, weekdays = r.weekdays)
                step = Int.MAX_VALUE / 2
            }
        } else {
            brief?.let { next = next.applying(it, safety.lifeState) }
        }
        val plans = core(context) { CorePlans.snapshot() }?.plans.orEmpty()
        resting = plans.firstOrNull { it.isActive && it.kind == "strength" && it.id != adjusting }?.let { p ->
            p.title.ifBlank { t["strength_plan"] ?: "" } }
        adjustingActive = plans.any { it.id == adjusting && it.isActive }
        answers = next
        revision++
    }
    // A programme skips the week card, and a place says which programmes it lacks equipment for: the path follows.
    LaunchedEffect(answers.template, answers.place, keepsShape) {
        if (intake == null) return@LaunchedEffect
        loadIntake(answers.template ?: if (keepsShape) "kept" else null, answers.place)?.let { intake = it }
    }
    // Every answer rebuilds the plan through the core.
    LaunchedEffect(revision, answers) {
        val path = intake ?: return@LaunchedEffect
        val x = answers
        preview = core(context) {
            CorePlans.build(x.days, equipment = usualEquipment, experience = x.experience, emphasis = x.emphasis,
                            minutes = x.minutes, weightStepKg = x.weightStepKg ?: TrainingStepPrefs.weightIncrementKg(context),
                            blockWeeks = x.blockWeeks, goal = x.goal, dueDay = x.dueDay?.toString(),
                            important = x.important, cue = x.cue, place = x.place, focus = x.focus,
                            spare = x.spare.toList(), pins = x.pins, equipmentProfiles = profiles ?: "{}",
                            safety = CoreTrainingFlagship.safetyWith(context, x.knownCondition, x.pulseMedication, x.lifeState,
                                                                     x.confirmedSigns),
                            age = age, endurance = path.endurance, weekdays = if (movesDays) x.weekdays else null,
                            template = x.template, planId = adjusting, makeOwn = x.makeOwn,
                            coachBrief = x.coachBrief, recommended = x.recommended.toList())
        }
    }
    // The board's "last time", read once per set of exercises rather than on every lever.
    val shownIds = preview?.routines?.flatMap { r -> r.entries.map { it.exerciseId } }?.toSet().orEmpty()
    LaunchedEffect(shownIds) {
        val missing = shownIds - lastTimes.keys
        if (missing.isNotEmpty()) lastTimes = lastTimes + core(context) { CorePlans.lastTimes(missing.toList()) }
    }

    val path = intake
    val cards = path?.cards.orEmpty()
    val onBoard = path != null && step >= cards.size
    fun tx(key: String) = t[key] ?: ""
    fun fmt(key: String, n: Int, m: Int = 0) = tx(key).replace("9001", "$n").replace("9002", "$m")

    BackHandler {
        when {
            lever != null -> lever = null
            swapping != null -> swapping = null
            moving != null -> moving = null
            reopened != null && onBoard -> onBack()
            step > 0 -> step = minOf(step, cards.size) - 1
            else -> onBack()
        }
    }

    /** The programme or the saved plan becomes the wearer's own: built from the answers from now on. */
    fun makeItOwn() {
        val r = reopened
        answers = if (r != null) answers.copy(makeOwn = true, weekdays = null, template = null)
        else answers.copy(days = (path?.templates?.firstOrNull { it.id == answers.template }?.daysPerWeek ?: answers.days)
                              .coerceIn(2, 6), template = null)
    }

    /** A session moved to [day]: a session already there takes the moved one's old day (`PlanBuilderState.move`). */
    fun move(index: Int, day: Int) {
        val from = preview?.routines?.getOrNull(index)?.weekdays?.firstOrNull() ?: return
        // Every session of the split, empty ones included (`PlanBuilder.moving`): a session left off the board must
        // not make the list the core takes shorter than the split, or the move is dropped.
        val days = preview?.sessionWeekdays?.toMutableList() ?: return
        val at = days.indexOf(from)
        if (at < 0 || from == day) return
        val other = days.indexOf(day)
        if (other >= 0) days[other] = from
        days[at] = day
        answers = answers.copy(weekdays = days)
    }

    fun save(follow: Boolean) {
        val x = answers
        val endurance = path?.endurance.orEmpty()
        scope.launch {
            busy = true
            val result = core(context) {
                CorePlans.build(x.days, equipment = usualEquipment, experience = x.experience, emphasis = x.emphasis,
                                minutes = x.minutes, weightStepKg = x.weightStepKg ?: TrainingStepPrefs.weightIncrementKg(context),
                                blockWeeks = x.blockWeeks, goal = x.goal, dueDay = x.dueDay?.toString(),
                                important = x.important, cue = x.cue, place = x.place, focus = x.focus,
                                spare = x.spare.toList(), pins = x.pins, equipmentProfiles = profiles ?: "{}",
                                safety = CoreTrainingFlagship.safetyWith(context, x.knownCondition, x.pulseMedication, x.lifeState,
                                                                         x.confirmedSigns),
                                age = age, endurance = endurance, weekdays = if (movesDays) x.weekdays else null,
                                template = x.template, planId = adjusting, makeOwn = x.makeOwn,
                                coachBrief = x.coachBrief, recommended = x.recommended.toList(),
                                save = true, activate = follow)
            }
            val id = result?.savedId
            if (id != null) {
                // The health answers go to the safety record, the sore spots to the body marks, the eating goal to the
                // eating plan: all only now, so leaving the builder without saving changes nothing (as on the iPhone).
                core(context) {
                    CoreTrainingFlagship.storeSafety(context, CoreTrainingFlagship.safetyWith(context, x.knownCondition,
                                                                                              x.pulseMedication, x.lifeState,
                                                                                              x.confirmedSigns))
                    // The brief has been used; the next plan starts from a new talk.
                    if (x.coachBrief) CorePlans.clearCoachBrief()
                    CoreTrainingFlagship.markBodyCare(context, x.spare)
                }
                val eat = x.eating
                if (eat != null && cards.contains("nutrition")) {
                    val weight = dietPerson(context).weightKg.takeIf { it > 0 }
                    core(context) { CorePlans.eatingGoal(eat, prefs.getString("food.plan", null), weight) }
                        ?.let { prefs.edit().putString("food.plan", it).apply() }
                }
                busy = false
                onSaved(id)
            } else busy = false
        }
    }

    Column(Modifier.fillMaxSize()) {
        Column(Modifier.weight(1f).fillMaxWidth().statusBarsPadding().verticalScroll(rememberScrollState())
                   .padding(horizontal = ForgeMetrics.screenPadding).padding(bottom = ForgeMetrics.space4),
               verticalArrangement = Arrangement.spacedBy(ForgeMetrics.gap)) {
            PageTitle(when { reopened != null -> tx("adjust_title"); onBoard -> tx("board_title"); else -> tx("build_title") }, onBack)
            if (path == null) return@Column
            if (!onBoard) {
                // One segment per card in that card's own colour; the current one a little taller.
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space1),
                    verticalAlignment = Alignment.CenterVertically) {
                    cards.forEachIndexed { i, c ->
                        val tint = planCardTint(c)
                        Box(Modifier.weight(1f).height(if (i == step) 6.dp else 4.dp).clip(CircleShape)
                                .background(if (i <= step) Brush.horizontalGradient(listOf(tint, lerp(tint, Forge.colors.onDark, 0.2f)))
                                            else SolidColor(Forge.colors.surface)))
                    }
                }
                if (step == 0 && coachOn && coachDoor && adjusting == null) {
                    CoachEntry(t, filled = brief != null) {
                        scope.launch {
                            // A chat of its own, so the planner talk is not read as part of an old one.
                            core(context) { com.noop.core.CoreCoach.newConversation() }
                            com.noop.ui.CoachHandoff.pendingComposer = tx("tell_coach_prompt") + " "
                            talking = true
                        }
                    }
                }
                AnimatedContent(targetState = step, label = "card",
                                transitionSpec = {
                                    (slideInHorizontally { it / 3 } + fadeIn()) togetherWith
                                        (slideOutHorizontally { -it / 3 } + fadeOut())
                                }) { s ->
                    val card = cards.getOrNull(s) ?: return@AnimatedContent
                    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space6)) {
                        CardHead(card, fmt("step_of", s + 1, cards.size), tx("card.$card.title"), tx("card.$card.line"))
                        CardContent(card, answers, t, path, planCardTint(card)) { answers = it }
                    }
                }
            } else {
                val shown = preview
                shown?.notes?.takeIf { it.isNotEmpty() }?.let { BoardNotes(it, t) }
                if (shown != null && shown.routines.isNotEmpty()) {
                    val title = path.templates.firstOrNull { it.id == answers.template }?.title ?: reopened?.title?.takeIf { it.isNotBlank() }
                    BoardHero(answers, t, shown, title)
                }
                brief?.takeIf { it.critiques.isNotEmpty() }?.let { b ->
                    Critiques(b, answers, t) { c, rec -> answers = answers.choosing(c, rec) }
                }
                val levers = path.levers
                Levers(levers, answers, t, accent) { l ->
                    // Changing a programme's days (or any lever but the body) makes it the wearer's own: say so first.
                    if (keepsShape && l != "body") confirming = l else lever = l
                }
                if (shown == null || shown.routines.isEmpty()) {
                    if (shown == null && revision > 0) Text(tx("no_plan"), style = Forge.type.subhead,
                                                            color = ForgeTokens.Color.systemRed.resolve())
                } else {
                    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                        var index = 0
                        weekOrder.forEach { day ->
                            val sessions = shown.routines.withIndex().filter { day in it.value.weekdays }
                            sessions.forEach { (i, routine) ->
                                DayColumn(routine, day, path.endurance[day], fmt("minutes", routine.minutes), t,
                                          dayTint(index), lastTimes, movable = movesDays,
                                          onMove = { moving = i }) { swapping = it }
                                index++
                            }
                            if (sessions.isEmpty()) {
                                val run = path.endurance[day]
                                if (run != null) RestColumn(day, run = true, key = run, t)
                                else if (movesDays) RestColumn(day, run = false, key = false, t)
                            }
                        }
                        // A saved plan whose sessions have no day yet still shows them, after the week.
                        shown.routines.withIndex().filter { it.value.weekdays.isEmpty() }.forEach { (i, routine) ->
                            DayColumn(routine, 0, null, fmt("minutes", routine.minutes), t, dayTint(index), lastTimes,
                                      movable = movesDays, onMove = { moving = i }) { swapping = it }
                            index++
                        }
                    }
                    if (movesDays) Text(tx("move_hint"), style = Forge.type.caption, color = Forge.colors.textTertiary)
                    PlanReviewCard(shown.review, emptyMap(), shown.volumeRange, shown.volumeNote, shown.regionRanges)
                    IfThenCard(answers, t, accent) { answers = it }
                    if (reopened != null) {
                        SaveCapsule(tx("save_changes"), accent, primary = true) { if (!busy) save(adjustingActive) }
                        Text(tx("adjust_note"), style = Forge.type.caption, color = Forge.colors.textSecondary)
                    } else {
                        SaveCapsule(tx("save_and_start"), accent, primary = true) { if (!busy) save(true) }
                        resting?.let {
                            Text(tx("rests_notice").replace("{0}", it), style = Forge.type.caption,
                                 color = Forge.colors.textSecondary)
                        }
                        SaveCapsule(tx("save_only"), accent, primary = false) { if (!busy) save(false) }
                        Text(tx("save_note"), style = Forge.type.caption, color = Forge.colors.textSecondary)
                    }
                }
            }
        }
        if (path != null && !onBoard) {
            val shown = preview
            val canvas = Forge.colors.canvas
            Column(Modifier.fillMaxWidth()
                       .background(Brush.verticalGradient(listOf(canvas.copy(alpha = 0.6f), canvas)))
                       .navigationBarsPadding()
                       .padding(horizontal = ForgeMetrics.space5).padding(top = ForgeMetrics.space3, bottom = ForgeMetrics.space3),
                   verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                AnimatedVisibility(step >= path.planVisibleAfter && shown != null && shown.routines.isNotEmpty()) {
                    val count = shown?.routines?.sumOf { it.entries.size } ?: 0
                    Row(Modifier.background(Forge.colors.surface, CircleShape).padding(start = 6.dp, end = 16.dp, top = 6.dp, bottom = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                        Box(Modifier.size(30.dp).background(Brush.verticalGradient(listOf(lerp(accent, Forge.colors.onDark, 0.18f), accent)), CircleShape),
                            contentAlignment = Alignment.Center) {
                            Icon(Icons.Rounded.Layers, contentDescription = null, tint = Forge.colors.onAccent, modifier = Modifier.size(17.dp))
                        }
                        Text(fmt("plan_so_far", shown?.routines?.size ?: 0, count), style = Forge.type.subhead.copy(fontFamily = roundedFamily),
                             fontWeight = FontWeight.SemiBold, color = Forge.colors.text)
                    }
                }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                    if (step > 0) {
                        val back = tx("back_button")
                        Box(Modifier.size(56.dp).clip(CircleShape).background(Forge.colors.surface).clickable { step-- }
                                .semantics { contentDescription = back; role = Role.Button },
                            contentAlignment = Alignment.Center) {
                            Icon(Icons.Rounded.ChevronLeft, contentDescription = null, tint = Forge.colors.text, modifier = Modifier.size(28.dp))
                        }
                    }
                    val last = step == cards.size - 1
                    NextButton(if (last) tx("show_plan") else tx("next"),
                               if (last) Icons.Rounded.AutoAwesome else Icons.Rounded.ArrowForward, accent, Modifier.weight(1f)) { step++ }
                }
            }
        }
    }

    lever?.let { l ->
        val leverTitle = tx("lever.$l.title")
        ForgeSheet(onDismiss = { lever = null }, title = leverTitle) {
            LeverEditor(l, answers, t, path, accent) { answers = it }
        }
    }
    confirming?.let { l ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { confirming = null },
            title = { Text(tx("own_plan_title")) },
            text = { Text(tx("own_plan_message")) },
            confirmButton = { TextButton(onClick = { confirming = null; makeItOwn(); lever = l }) { Text(tx("own_plan_confirm")) } },
            dismissButton = { TextButton(onClick = { confirming = null }) { Text(androidx.compose.ui.res.stringResource(android.R.string.cancel)) } },
            containerColor = Forge.colors.canvas)
    }
    swapping?.let { entry ->
        ForgeSheet(onDismiss = { swapping = null }, title = tx("swap_title")) {
            SwapList(entry, usualEquipment, t, accent) { chosen ->
                val pattern = entry.pattern
                val occurrence = entry.occurrence
                if (pattern != null && occurrence != null) {
                    answers = answers.copy(pins = answers.pins.filterNot { it.pattern == pattern && it.occurrence == occurrence } +
                        CorePlans.Pin(pattern, occurrence, chosen))
                }
                swapping = null
            }
        }
    }
    moving?.let { i ->
        val routine = preview?.routines?.getOrNull(i)
        ForgeSheet(onDismiss = { moving = null }, title = routine?.shownTitle ?: "") {
            Text(tx("move_hint"), style = Forge.type.caption, color = Forge.colors.textSecondary)
            weekOrder.forEach { day ->
                val taken = preview?.routines?.withIndex()?.firstOrNull { it.index != i && day in it.value.weekdays }?.value
                val run = path?.endurance?.get(day)
                ChoiceTile(if (run != null) Icons.Rounded.DirectionsRun else Icons.Rounded.CalendarMonth,
                           boardDayName(day, java.time.format.TextStyle.FULL),
                           taken?.shownTitle ?: run?.let { if (it) tx("key_run") else tx("run") } ?: tx("rest_day"),
                           routine?.weekdays?.contains(day) == true, accent, Modifier.fillMaxWidth(), compact = true) {
                    move(i, day)
                    moving = null
                }
            }
        }
    }
    if (talking) {
        ForgeOverlayPage(onDismiss = { talking = false }) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) {
                ForgeCoachDestination(androidx.compose.ui.res.stringResource(R.string.nav_coach), onBack = { talking = false }, onOpen = {})
            }
        }
    }
    // Back from the coach: a new brief prefills the cards.
    LaunchedEffect(talking) {
        if (talking || !coachOn || adjusting != null) return@LaunchedEffect
        val fresh = core(context) { CorePlans.coachBrief(CoreTrainingFlagship.safetyJSON(context)) } ?: return@LaunchedEffect
        if (fresh != brief) {
            brief = fresh
            answers = answers.applying(fresh, CoreTrainingFlagship.safetyAnswers(context).lifeState)
            intake?.let { loadIntake(answers.template, answers.place)?.let { p -> intake = p } }
        }
    }
}

/** "Tell the coach about you" (K1): the chat opens with a sentence to finish; what the coach hears fills the cards. */
@Composable
private fun CoachEntry(t: Map<String, String>, filled: Boolean, onClick: () -> Unit) {
    val purple = ForgeTokens.StrandPalette.metricPurple.resolve()
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(purple.copy(alpha = 0.12f))
                .clickable(role = Role.Button, onClick = onClick).padding(ForgeMetrics.space4),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
            PlanOrb(Icons.Rounded.Forum, purple, 40.dp)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
                Text(t["tell_coach"] ?: "", style = Forge.type.headline.copy(fontFamily = roundedFamily), color = Forge.colors.text)
                Text((if (filled) t["coach_filled"] else t["tell_coach_caption"]) ?: "", style = Forge.type.caption,
                     color = Forge.colors.textSecondary)
            }
            Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = Forge.colors.textTertiary, modifier = Modifier.size(18.dp))
        }
        Text(t["coach_data_line"] ?: "", style = Forge.type.footnote, color = Forge.colors.textTertiary)
    }
}

/** One card per point the coach disagreed with (K5): the wish, the recommendation and why, and the wearer picks. */
@Composable
private fun Critiques(brief: CorePlans.CoachBrief, a: BoardAnswers, t: Map<String, String>,
                      choose: (CorePlans.Critique, Boolean) -> Unit) {
    val purple = ForgeTokens.StrandPalette.metricPurple.resolve()
    val accent = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
            Icon(Icons.Rounded.Forum, contentDescription = null, tint = purple, modifier = Modifier.size(14.dp))
            Text(t["coach_title"] ?: "", style = Forge.type.caption.copy(fontWeight = FontWeight.Bold), color = purple)
        }
        brief.critiques.forEach { c ->
            val taken = c.id in a.recommended
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(Forge.colors.surface.copy(alpha = 0.6f))
                       .padding(ForgeMetrics.space4),
                   verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                Text(c.why, style = Forge.type.subhead, color = Forge.colors.text)
                Row(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                    ChoiceTile(Icons.Rounded.Person, t["my_wish"] ?: "", c.wish, !taken, accent, Modifier.weight(1f), compact = true) {
                        choose(c, false)
                    }
                    ChoiceTile(Icons.Rounded.AutoAwesome, t["coach_recommendation"] ?: "", c.recommendation, taken, purple,
                               Modifier.weight(1f), compact = true) { choose(c, true) }
                }
            }
        }
    }
}

/** The board's save actions as the iPhone draws them: a filled capsule for the main one, a tinted one beside it. */
@Composable
private fun SaveCapsule(label: String, accent: Color, primary: Boolean, onClick: () -> Unit) {
    Box(Modifier.fillMaxWidth().heightIn(min = 52.dp)
            .background(if (primary) accent else accent.copy(alpha = 0.2f), CircleShape)
            .clickable(onClick = onClick)
            .semantics { role = Role.Button }
            .padding(horizontal = ForgeMetrics.space4),
        contentAlignment = Alignment.Center) {
        Text(label, style = Forge.type.headline, fontWeight = FontWeight.SemiBold,
             color = if (primary) Forge.colors.onAccent else accent, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
    }
}

private fun boardDayName(day: Int, style: java.time.format.TextStyle): String =
    java.time.DayOfWeek.of(day).getDisplayName(style, java.util.Locale.getDefault())

/** What the plan was built under (`PlanNote`): the safety layer's holds and a leg day before a key run. */
@Composable
private fun BoardNotes(notes: List<String>, t: Map<String, String>) {
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        notes.forEach { note ->
            val tint = if (note == "stopped") ForgeTokens.StrandPalette.statusCritical.resolve()
                       else ForgeTokens.StrandPalette.metricAmber.resolve()
            Row(Modifier.fillMaxWidth().background(tint.copy(alpha = 0.12f), RoundedCornerShape(18.dp)).padding(ForgeMetrics.space4),
                horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                Icon(if (note == "stopped") Icons.Rounded.MonitorHeart else Icons.Rounded.Flag, contentDescription = null,
                     tint = tint, modifier = Modifier.size(20.dp))
                Text(t["note.$note"] ?: "", style = Forge.type.subhead, color = Forge.colors.text)
            }
        }
    }
}

/** The if-then plan (Q61) on the save screen, where the plan is about to become a week. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun IfThenCard(a: BoardAnswers, t: Map<String, String>, accent: Color, change: (BoardAnswers) -> Unit) {
    Column(Modifier.fillMaxWidth().background(Forge.colors.surface.copy(alpha = 0.5f), RoundedCornerShape(22.dp))
               .padding(ForgeMetrics.space4),
           verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
        SectionTitle(t["if_then_title"] ?: "", Icons.Rounded.EventRepeat, accent)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2),
                verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
            CUES.forEach { c -> Chip(t["cue.$c"] ?: "", a.cue == c, accent) { change(a.copy(cue = if (a.cue == c) null else c)) } }
        }
        Text(t["if_then_note"] ?: "", style = Forge.type.caption, color = Forge.colors.textSecondary)
    }
}

/** A day without strength: a run or walk day in grey, else a rest day a session can be moved to. */
@Composable
private fun RestColumn(day: Int, run: Boolean, key: Boolean, t: Map<String, String>) {
    Column(Modifier.width(112.dp).heightIn(min = 160.dp).clip(RoundedCornerShape(24.dp))
               .background(Forge.colors.surface.copy(alpha = 0.35f)).padding(ForgeMetrics.space4),
           verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        Text(boardDayName(day, java.time.format.TextStyle.SHORT).uppercase(java.util.Locale.getDefault()),
             style = Forge.type.caption.merge(rounded), fontWeight = FontWeight.Bold, color = Forge.colors.textSecondary,
             letterSpacing = 1.2.sp)
        Icon(if (run) Icons.Rounded.DirectionsRun else Icons.Rounded.Bedtime, contentDescription = null,
             tint = Forge.colors.textTertiary, modifier = Modifier.padding(vertical = ForgeMetrics.space2).size(24.dp))
        Text(if (run) (if (key) t["key_run"] else t["run"]) ?: "" else t["rest_day"] ?: "",
             style = Forge.type.caption, fontWeight = FontWeight.SemiBold, color = Forge.colors.textSecondary)
    }
}

/** The answers the board is built from, the iPhone's `PlanBuilderState`. */
internal data class BoardAnswers(
    val days: Int = 3, val minutes: Int = 60, val experience: String = "beginner", val emphasis: String = "balanced",
    val blockWeeks: Int? = null, val weightStepKg: Double? = null, val goal: String = "stronger",
    val dueDay: java.time.LocalDate? = null, val important: Boolean = false, val cue: String? = null,
    val place: String? = null, val focus: List<String> = emptyList(), val spare: Set<String> = emptySet(),
    val pins: List<CorePlans.Pin> = emptyList(), val knownCondition: Boolean? = null,
    val pulseMedication: Boolean? = null,
    /** "Not now" until the wearer picks one: the eating plan is a second decision, never a side effect. */
    val eating: String? = null,
    /** Pregnancy or the months after a birth, as the health card sets it; null keeps the stored answer. */
    val lifeState: String? = null,
    /** A ready-made programme (`TrainingProgramCatalog`), which keeps its shape and only swaps. */
    val template: String? = null,
    /** The weekday each session was moved to (Monday 1), in session order; null keeps the builder's shape. */
    val weekdays: List<Int>? = null,
    /** The saved plan being adjusted becomes the wearer's own and is built from the answers. */
    val makeOwn: Boolean = false,
    /** A coach's brief shapes the build (its wished and avoided exercises); the critiques set to its recommendation. */
    val coachBrief: Boolean = false, val recommended: Set<String> = emptySet(),
    /** Warning signs the coach heard, in words for the health card, and whether the wearer confirmed them. */
    val heardSigns: List<String> = emptyList(), val heardWords: String = "", val signsConfirmed: Boolean? = null,
)

/** The signs the safety record takes with the plan: only the ones the wearer confirmed. */
private val BoardAnswers.confirmedSigns: List<String> get() = if (signsConfirmed == true) heardSigns else emptyList()

/** The coach's brief over the cards (`PlanBuilderState.apply`): its answers as the prefill, its health answers as
 *  suggestions the health card shows for the wearer to confirm. */
private fun BoardAnswers.applying(brief: CorePlans.CoachBrief, storedLifeState: String?): BoardAnswers {
    var a = copy(coachBrief = true, heardSigns = brief.heardSigns, heardWords = brief.heardWords)
    brief.goal?.let { a = a.copy(goal = it) }
    brief.daysPerWeek?.let { a = a.copy(days = it.coerceIn(2, 6)) }
    brief.minutes?.let { a = a.copy(minutes = it.coerceIn(20, 120)) }
    brief.place?.let { a = a.copy(place = it) }
    brief.experience?.let { a = a.copy(experience = it) }
    brief.emphasis?.let { a = a.copy(emphasis = it) }
    if (brief.focus.isNotEmpty()) a = a.copy(focus = brief.focus)
    a = a.copy(spare = a.spare + brief.spare)
    if (brief.hasSuggestion) {
        if (a.knownCondition == null) a = a.copy(knownCondition = brief.suggestedKnownCondition)
        if (a.pulseMedication == null) a = a.copy(pulseMedication = brief.suggestedPulseMedication)
        brief.suggestedLifeState?.takeIf { it != storedLifeState }?.let { a = a.copy(lifeState = it) }
    }
    return a
}

/** The wearer's answer to one critique: their own wish or the coach's recommendation, written to the lever it is about. */
private fun BoardAnswers.choosing(c: CorePlans.Critique, recommendation: Boolean): BoardAnswers {
    val value = if (recommendation) c.recommendedValue else c.wishValue
    var a = copy(recommended = if (recommendation) recommended + c.id else recommended - c.id)
    when (c.lever) {
        "goal" -> value?.let { a = a.copy(goal = it) }
        "days" -> value?.toIntOrNull()?.let { a = a.copy(days = it.coerceIn(2, 6)) }
        "minutes" -> value?.toIntOrNull()?.let { a = a.copy(minutes = it.coerceIn(20, 120)) }
        "place" -> value?.let { a = a.copy(place = it) }
        "experience" -> value?.let { a = a.copy(experience = it) }
        "emphasis" -> value?.let { a = a.copy(emphasis = it) }
        "focus" -> a = a.copy(focus = (value ?: "").split(",").map { it.trim() }.filter { it in REGIONS })
        else -> Unit // an exercise: the core reads the chosen critiques when it builds
    }
    return a
}

/** The muscle ids the figure draws; the core says which region each belongs to (`plans.intake`). */
private val BOARD_MUSCLE_IDS = listOf(
    "chest", "upper_chest", "lower_chest", "serratus", "front_delts", "side_delts", "rear_delts", "rotator_cuff",
    "triceps", "biceps", "forearms", "lats", "upper_back", "rhomboids", "traps", "upper_traps", "lower_traps",
    "lower_back", "abdominals", "upper_abs", "lower_abs", "obliques", "quadriceps", "inner_quadriceps",
    "outer_quadriceps", "hamstrings", "glutes", "abductors", "hip_flexors", "adductors", "calves", "tibialis",
)

private val GOALS = listOf("stronger", "muscle", "healthy", "sport", "everyday")
private val PLACES = listOf("gym", "home", "outside")
private val REGIONS = listOf("chest", "back", "shoulders", "arms", "core", "legs")
/** The parts the body card can spare, the core's `BodyCare.Part`. */
private val SPOTS = listOf("shoulder", "elbow", "wrist", "neck", "back", "hip", "knee", "ankle")
private val CUES = listOf("beforeWork", "lunchBreak", "afterWork", "evening", "weekendMorning")
private val EATING = listOf("lose", "maintain", "gain", "recomp")
private val MINUTE_STEPS = listOf(20, 30, 45, 60, 75, 90, 120)

// MARK: Colours, the iPhone's `PlanTint`: each card, goal, place and eating goal has its own colour.

@Composable
private fun planCardTint(card: String): Color = when (card) {
    "goal" -> ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
    "week" -> ForgeTokens.StrandPalette.metricCyan.resolve()
    "place" -> ForgeTokens.StrandPalette.chargeColor.resolve()
    "body" -> ForgeTokens.StrandPalette.metricPurple.resolve()
    "health" -> ForgeTokens.StrandPalette.metricRose.resolve()
    else -> ForgeTokens.StrandPalette.metricAmber.resolve()
}

@Composable
private fun goalTint(goal: String): Color = when (goal) {
    "stronger" -> ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
    "muscle" -> ForgeTokens.StrandPalette.metricRose.resolve()
    "healthy" -> ForgeTokens.StrandPalette.chargeColor.resolve()
    "sport" -> ForgeTokens.StrandPalette.metricCyan.resolve()
    else -> ForgeTokens.StrandPalette.metricAmber.resolve()
}

@Composable
private fun placeTint(place: String): Color = when (place) {
    "gym" -> ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
    "home" -> ForgeTokens.StrandPalette.metricAmber.resolve()
    else -> ForgeTokens.StrandPalette.chargeColor.resolve()
}

@Composable
private fun eatingTint(goal: String): Color = when (goal) {
    "lose" -> ForgeTokens.StrandPalette.metricCyan.resolve()
    "maintain" -> ForgeTokens.StrandPalette.chargeColor.resolve()
    "gain" -> ForgeTokens.StrandPalette.metricAmber.resolve()
    else -> ForgeTokens.StrandPalette.metricPurple.resolve()
}

@Composable
private fun hurtTint(): Color = ForgeTokens.StrandPalette.statusCritical.resolve()

/** The board's day columns cycle through the palette, as iOS `dayTint`. */
@Composable
private fun dayTint(index: Int): Color = when (index % 6) {
    0 -> ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
    1 -> ForgeTokens.StrandPalette.metricCyan.resolve()
    2 -> ForgeTokens.StrandPalette.metricRose.resolve()
    3 -> ForgeTokens.StrandPalette.chargeColor.resolve()
    4 -> ForgeTokens.StrandPalette.metricAmber.resolve()
    else -> ForgeTokens.StrandPalette.metricPurple.resolve()
}

@Composable
private fun Color.gradient(): Brush = Brush.verticalGradient(listOf(lerp(this, Forge.colors.onDark, 0.18f), this))

private val rounded = androidx.compose.ui.text.TextStyle(fontFamily = roundedFamily)

private fun cardIcon(card: String): ImageVector = when (card) {
    "goal" -> Icons.Rounded.TrackChanges
    "week" -> Icons.Rounded.CalendarMonth
    "place" -> Icons.Rounded.Place
    "body" -> Icons.Rounded.AccessibilityNew
    "health" -> Icons.Rounded.MonitorHeart
    else -> Icons.Rounded.Restaurant
}

/** The lever chips' icons, as iOS `PlanBoardText.symbol(_ lever:)`. */
private fun leverIcon(lever: String): ImageVector = when (lever) {
    "days" -> Icons.Rounded.CalendarMonth
    "minutes" -> Icons.Rounded.Schedule
    "goal" -> Icons.Rounded.TrackChanges
    "place" -> Icons.Rounded.Place
    "body" -> Icons.Rounded.AccessibilityNew
    "experience" -> Icons.Rounded.TrendingUp
    "emphasis" -> Icons.Rounded.CenterFocusStrong
    "block" -> Icons.Rounded.Layers
    "weightStep" -> Icons.Rounded.Scale
    "ifThen" -> Icons.Rounded.EventRepeat
    else -> Icons.Rounded.Flag
}

private fun goalIcon(goal: String): ImageVector = when (goal) {
    "stronger" -> Icons.Rounded.FitnessCenter
    "muscle" -> Icons.Rounded.AccessibilityNew
    "healthy" -> Icons.Rounded.Favorite
    "sport" -> Icons.Rounded.DirectionsRun
    else -> Icons.Rounded.DirectionsWalk
}

private fun placeIcon(place: String): ImageVector = when (place) {
    "gym" -> Icons.Rounded.LocationCity
    "home" -> Icons.Rounded.Home
    else -> Icons.Rounded.Park
}

private fun eatingIcon(goal: String): ImageVector = when (goal) {
    "lose" -> Icons.Rounded.TrendingDown
    "gain" -> Icons.Rounded.TrendingUp
    "recomp" -> Icons.Rounded.SyncAlt
    else -> Icons.Rounded.TrendingFlat
}

/** A glowing coloured circle with a white symbol, the iPhone's `PlanOrb`. */
@Composable
private fun PlanOrb(icon: ImageVector, tint: Color, size: Dp = 64.dp) {
    Box(Modifier.size(size), contentAlignment = Alignment.Center) {
        Box(Modifier.requiredSize(size * 1.8f)
                .background(Brush.radialGradient(listOf(tint.copy(alpha = 0.4f), tint.copy(alpha = 0f))), CircleShape))
        Box(Modifier.size(size).background(tint.gradient(), CircleShape), contentAlignment = Alignment.Center) {
            Icon(icon, contentDescription = null, tint = Forge.colors.onAccent, modifier = Modifier.size(size * 0.46f))
        }
    }
}

@Composable
private fun CardHead(card: String, step: String, title: String, line: String) {
    val tint = planCardTint(card)
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space4)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space4)) {
            PlanOrb(cardIcon(card), tint, 44.dp)
            Text(step.uppercase(java.util.Locale.getDefault()), style = Forge.type.caption.merge(rounded),
                 fontWeight = FontWeight.Bold, color = tint, letterSpacing = 1.2.sp)
        }
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
            Text(title, style = Forge.type.title1.merge(rounded).copy(fontSize = 34.sp, lineHeight = 39.sp),
                 fontWeight = FontWeight.Bold, color = Forge.colors.text)
            Text(line, style = Forge.type.body, color = Forge.colors.textSecondary)
        }
    }
}

/** A heading inside a card: a coloured symbol and the words. */
@Composable
private fun SectionTitle(text: String, icon: ImageVector, tint: Color) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(20.dp))
        Text(text, style = Forge.type.title2.merge(rounded), fontWeight = FontWeight.SemiBold, color = Forge.colors.text)
    }
}

/** A capsule track whose coloured pill slides to the chosen value, the iPhone's `PlanTrack`. */
@Composable
private fun <T> PlanTrack(values: List<T>, current: T, tint: Color, modifier: Modifier = Modifier.fillMaxWidth(),
                          large: Boolean = false, label: (T) -> String, choose: (T) -> Unit) {
    val index = values.indexOf(current).coerceAtLeast(0)
    BoxWithConstraints(modifier.height(if (large) 56.dp else 44.dp).background(Forge.colors.surface, CircleShape).padding(4.dp)) {
        val width = maxWidth / values.size
        val x by animateDpAsState(width * index, spring(dampingRatio = 0.8f, stiffness = 500f), label = "track")
        Box(Modifier.offset(x = x).width(width).fillMaxHeight().background(tint.gradient(), CircleShape))
        Row(Modifier.fillMaxSize()) {
            values.forEachIndexed { i, v ->
                Box(Modifier.weight(1f).fillMaxHeight().clip(CircleShape).clickable { choose(v) }
                        .semantics { selected = i == index; role = Role.Tab },
                    contentAlignment = Alignment.Center) {
                    Text(label(v), style = (if (large) Forge.type.title2 else Forge.type.subhead).merge(rounded),
                         fontWeight = if (large) FontWeight.Bold else FontWeight.SemiBold, maxLines = 1,
                         color = if (i == index) Forge.colors.onAccent else Forge.colors.text)
                }
            }
        }
    }
}

@Composable
private fun CardContent(card: String, a: BoardAnswers, t: Map<String, String>, path: CorePlans.Intake, tint: Color,
                        change: (BoardAnswers) -> Unit) {
    fun tx(key: String) = t[key] ?: ""
    fun fmt(key: String, n: Int) = tx(key).replace("9001", "$n")
    when (card) {
        "goal" -> GoalCard(a, t, path, tint, change)
        "week" -> Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space5)) {
            SectionTitle(tx("days_a_week." + a.days), Icons.Rounded.CalendarMonth, tint)
            PlanTrack((2..6).toList(), a.days, tint, large = true, label = { "$it" }) { change(a.copy(days = it)) }
            WeekDaysStrip(a.days, a.emphasis, tint, filled = true)
            Spacer(Modifier.height(ForgeMetrics.space2))
            SectionTitle(fmt("minutes_each", a.minutes), Icons.Rounded.Schedule, tint)
            PlanTrack(MINUTE_STEPS, a.minutes, tint, label = { "$it" }) { change(a.copy(minutes = it)) }
        }
        "place" -> Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
            PLACES.forEach { p ->
                ChoiceTile(placeIcon(p), tx("place.$p"), tx("place.$p.caption"), a.place == p, placeTint(p), Modifier.fillMaxWidth()) {
                    change(a.copy(place = p))
                }
            }
            // A programme that needs what this place lacks says so here, before the plan is built without it.
            path.templates.firstOrNull { it.id == a.template }?.missing?.takeIf { it.isNotEmpty() }?.let { missing ->
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                    Icon(Icons.Rounded.Warning, contentDescription = null, tint = ForgeTokens.StrandPalette.metricAmber.resolve(),
                         modifier = Modifier.size(18.dp))
                    Text(tx("missing_at_place").replace("{0}", missing.joinToString(", ")), style = Forge.type.caption,
                         color = ForgeTokens.StrandPalette.metricAmber.resolve())
                }
            }
        }
        "body" -> BodyCard(a, t, path, tint, change)
        "health" -> Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space4)) {
            // What the coach heard, shown to confirm before the safety record takes it.
            if (a.heardSigns.isNotEmpty()) {
                YesNo(tx("coach_heard").replace("{0}", a.heardWords), tx("coach_heard_caption"), Icons.Rounded.Feedback,
                      a.signsConfirmed, t, tint) { change(a.copy(signsConfirmed = it)) }
            }
            YesNo(tx("known_condition"), tx("known_condition_caption"), Icons.Rounded.MonitorHeart, a.knownCondition, t, tint) {
                change(a.copy(knownCondition = it))
            }
            YesNo(tx("pulse_question"), tx("pulse_caption"), Icons.Rounded.Medication, a.pulseMedication, t, tint) {
                change(a.copy(pulseMedication = it))
            }
            // Pregnancy and the months after a birth shape the plan at once (the safety layer); asked of whoever the
            // cycle is for, by the one shared rule (`plan.asksPregnancy`), as on the iPhone. A store-free core call.
            val context = LocalContext.current
            // Null while it is read: the question then joins the card, and is never shown to someone it is not for.
            val lifeStage by produceCachedState<Pair<Boolean, String?>?>("plan.lifeStage", null) {
                core(context) {
                    val profile = com.noop.ui.ProfileStore.from(context)
                    val args = org.json.JSONObject().put("sex", profile.sex).put("bodyFormulaSex", profile.bodyFormulaSex)
                    (com.noop.core.SwiftCore.call("plan.asksPregnancy", args.toString()) == "true") to
                        CoreTrainingFlagship.safetyAnswers(context).lifeState
                }
            }
            if (lifeStage?.first == true) {
                val stored = lifeStage?.second
                Column(Modifier.fillMaxWidth().background(Forge.colors.surface.copy(alpha = 0.5f), RoundedCornerShape(22.dp))
                           .padding(ForgeMetrics.space4),
                       verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                    SectionTitle(tx("life_state_title"), Icons.Rounded.ChildCare, tint)
                    listOf("none" to tx("no"), "pregnant" to tx("pregnant"), "postpartum" to tx("after_birth")).forEach { (v, label) ->
                        ChoiceTile(if (v == "none") Icons.Rounded.Close else if (v == "pregnant") Icons.Rounded.Favorite else Icons.Rounded.ChildCare,
                                   label, null, (a.lifeState ?: stored) == v, tint, Modifier.fillMaxWidth(), compact = true) {
                            change(a.copy(lifeState = v))
                        }
                    }
                    Text(tx("life_state_caption"), style = Forge.type.caption, color = Forge.colors.textSecondary)
                }
            }
        }
        else -> Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
            TileGrid(EATING) { g ->
                // One line each, so the card's suggestion and note stand above the buttons (as on the iPhone).
                ChoiceTile(eatingIcon(g), tx("eating.$g"), null, a.eating == g, eatingTint(g), Modifier.weight(1f),
                           compact = true, fillsRow = true) { change(a.copy(eating = g)) }
            }
            ChoiceTile(Icons.Rounded.Restaurant, tx("not_now"), null, a.eating == null, Forge.colors.textSecondary,
                       Modifier.fillMaxWidth(), compact = true) {
                change(a.copy(eating = null))
            }
            // The goal's usual eating plan, one tap away but never picked for the wearer.
            val suggested = if (a.goal == "muscle") "gain" else "maintain"
            if (a.eating == null) {
                Chip(tx("eating_suggestion").replace("{0}", tx("eating.$suggested")), false, eatingTint(suggested),
                     icon = Icons.Rounded.AutoAwesome) { change(a.copy(eating = suggested)) }
            }
            Text(tx("eating_note"), style = Forge.type.caption, color = Forge.colors.textSecondary)
        }
    }
}

/** The goals as tiles, a ready-made programme as the sixth, and how long the wearer has trained when no log says. */
@Composable
private fun GoalCard(a: BoardAnswers, t: Map<String, String>, path: CorePlans.Intake, tint: Color, change: (BoardAnswers) -> Unit) {
    fun tx(key: String) = t[key] ?: ""
    var picking by remember { mutableStateOf(false) }
    val template = path.templates.firstOrNull { it.id == a.template }
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space6)) {
        TileGrid(GOALS + "template") { g ->
            if (g == "template") {
                ChoiceTile(Icons.Rounded.LibraryBooks, template?.title ?: tx("proven_system"),
                           if (template == null) tx("proven_system_caption") else null, a.template != null,
                           ForgeTokens.StrandPalette.metricPurple.resolve(), Modifier.weight(1f)) { picking = true }
            } else {
                ChoiceTile(goalIcon(g), tx("goal.$g"), null, a.goal == g && a.template == null, goalTint(g), Modifier.weight(1f)) {
                    change(a.copy(goal = g, template = null,
                                  emphasis = when (g) { "stronger" -> "strength"; "muscle" -> "hypertrophy"; else -> "balanced" }))
                }
            }
        }
        if (path.asksExperience) {
            Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                SectionTitle(tx("experience_title"), Icons.Rounded.Schedule, tint)
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                    listOf("beginner" to Icons.Rounded.Spa, "intermediate" to Icons.Rounded.Whatshot,
                           "advanced" to Icons.Rounded.EmojiEvents).forEach { (e, icon) ->
                        ChoiceTile(icon, tx("experience.$e"), null, a.experience == e, tint, Modifier.weight(1f), compact = true) {
                            change(a.copy(experience = e))
                        }
                    }
                }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                    Icon(Icons.Rounded.FileDownload, contentDescription = null, tint = Forge.colors.textSecondary, modifier = Modifier.size(16.dp))
                    Text(tx("import_hint"), style = Forge.type.caption, color = Forge.colors.textSecondary)
                }
            }
        }
    }
    if (picking) {
        ForgeSheet(onDismiss = { picking = false }, title = tx("templates_title")) {
            path.templates.forEach { p ->
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(Forge.colors.surface)
                        .clickable { picking = false; change(a.copy(template = p.id)) }
                        .padding(ForgeMetrics.space4),
                    verticalAlignment = Alignment.Top) {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
                        Text(p.title, style = Forge.type.headline, color = Forge.colors.text)
                        Text(p.summary, style = Forge.type.subhead, color = Forge.colors.textSecondary)
                        Text(listOfNotNull(tx("days_a_week." + p.daysPerWeek), p.sourceName).joinToString(" · "),
                             style = Forge.type.caption, color = Forge.colors.textTertiary)
                        if (p.missing.isNotEmpty()) Text(tx("needs").replace("{0}", p.missing.joinToString(", ")),
                                                         style = Forge.type.caption, color = ForgeTokens.StrandPalette.metricAmber.resolve())
                    }
                    if (a.template == p.id) Icon(Icons.Rounded.CheckCircle, contentDescription = null, tint = tint)
                }
            }
            Text(tx("templates_note"), style = Forge.type.caption, color = Forge.colors.textSecondary)
            if (a.template != null) {
                SwapRow(tx("drop_template"), chosen = false, tint) { picking = false; change(a.copy(template = null)) }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun BodyCard(a: BoardAnswers, t: Map<String, String>, path: CorePlans.Intake, tint: Color,
                     change: (BoardAnswers) -> Unit) {
    fun tx(key: String) = t[key] ?: ""
    var side by remember { mutableStateOf("front") }
    val context = LocalContext.current
    val sex = remember { com.noop.ui.ProfileStore.from(context).sex }
    val fills = remember(a.focus, tint) {
        BOARD_MUSCLE_IDS.filter { path.regions[it] in a.focus }.mapNotNull { MuscleMapArt.muscle(it) }.associateWith { tint }
    }
    val hurt = hurtTint()
    fun toggleRegion(region: String) =
        change(a.copy(focus = if (region in a.focus) a.focus - region else a.focus + region))
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space6)) {
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space4)) {
            SectionTitle(tx("grow_prompt"), Icons.Rounded.ArrowOutward, tint)
            Box(Modifier.fillMaxWidth().height(300.dp), contentAlignment = Alignment.Center) {
                Box(Modifier.fillMaxSize()
                        .background(Brush.radialGradient(listOf(tint.copy(alpha = 0.22f), tint.copy(alpha = 0f)))))
                ForgeBodyMap(if (sex == "female") "female" else "male", side, fills, Modifier.fillMaxSize()) { slug ->
                    val id = BOARD_MUSCLE_IDS.firstOrNull { MuscleMapArt.muscle(it) == slug } ?: return@ForgeBodyMap
                    path.regions[id]?.takeIf { it in REGIONS }?.let(::toggleRegion)
                }
                PlanTrack(listOf("front", "back"), side, tint, Modifier.align(Alignment.BottomEnd).width(148.dp),
                          label = { tx(it) }) { side = it }
            }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2),
                    verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                REGIONS.forEach { r ->
                    Chip(tx("region.$r"), r in a.focus, tint) {
                        // Turn the figure to where the chosen region shows: the back from behind.
                        if (r !in a.focus) when (r) { "back" -> side = "back"; "chest", "core" -> side = "front" }
                        toggleRegion(r)
                    }
                }
            }
        }
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
            SectionTitle(tx("hurt_prompt"), Icons.Rounded.Healing, hurt)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2),
                    verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                SPOTS.forEach { s ->
                    Chip(tx("part.$s"), s in a.spare, hurt) {
                        change(a.copy(spare = if (s in a.spare) a.spare - s else a.spare + s))
                    }
                }
            }
            Text(tx("hurt_note"), style = Forge.type.caption, color = Forge.colors.textSecondary)
        }
    }
}

/** One health question in its own box, the yes and no as two short tiles. */
@Composable
private fun YesNo(title: String, caption: String, icon: ImageVector, value: Boolean?, t: Map<String, String>, tint: Color,
                  change: (Boolean) -> Unit) {
    Column(Modifier.fillMaxWidth().background(Forge.colors.surface.copy(alpha = 0.5f), RoundedCornerShape(22.dp))
               .padding(ForgeMetrics.space4),
           verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
            Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(22.dp))
            Text(title, style = Forge.type.headline.merge(rounded), color = Forge.colors.text)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
            ChoiceTile(Icons.Rounded.Check, t["yes"] ?: "", null, value == true, tint, Modifier.weight(1f), compact = true) { change(true) }
            ChoiceTile(Icons.Rounded.Close, t["no"] ?: "", null, value == false, tint, Modifier.weight(1f), compact = true) { change(false) }
        }
        Text(caption, style = Forge.type.caption, color = Forge.colors.textSecondary)
    }
}

/** The training days of the chosen week and what each session is called, as iOS's `TrainingWeekStrip`. */
@Composable
private fun WeekDaysStrip(days: Int, emphasis: String, tint: Color, filled: Boolean = false, compact: Boolean = false,
                          placed: Set<Int>? = null) {
    val context = LocalContext.current
    var shape by remember { mutableStateOf<List<Pair<Int, String>>>(emptyList()) }
    LaunchedEffect(days, emphasis) { shape = core(context) { CorePlans.weekShape(days, emphasis) } }
    // The days the plan really falls on when it is built (moved sessions, a programme's own week), else its shape.
    val chosen = placed ?: shape.map { it.first }.toSet()
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
            java.time.DayOfWeek.entries.forEach { d ->
                val on = d.value in chosen
                Box(Modifier.weight(1f).height(if (compact) 36.dp else 42.dp).clip(RoundedCornerShape(12.dp))
                        .background(when {
                            on && filled -> tint.gradient()
                            on -> SolidColor(tint.copy(alpha = 0.18f))
                            else -> SolidColor(Forge.colors.surface.copy(alpha = if (compact) 0.6f else 1f))
                        }),
                    contentAlignment = Alignment.Center) {
                    Text(d.getDisplayName(java.time.format.TextStyle.NARROW, java.util.Locale.getDefault()),
                         style = Forge.type.subhead.merge(rounded), fontWeight = FontWeight.Bold,
                         color = when { on && filled -> Forge.colors.onAccent; on -> tint; else -> Forge.colors.textTertiary })
                }
            }
        }
        if (!compact && shape.isNotEmpty()) Text(shape.joinToString(" · ") { it.second }, style = Forge.type.caption,
                                                 color = Forge.colors.textSecondary)
    }
}

/** Two tiles a row, the iPhone's two-column grid. */
@Composable
private fun TileGrid(items: List<String>, tile: @Composable androidx.compose.foundation.layout.RowScope.(String) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
        items.chunked(2).forEach { row ->
            // Both tiles of a row as tall as the taller one, as on the iPhone.
            Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                row.forEach { tile(it) }
                if (row.size == 1) Spacer(Modifier.weight(1f))
            }
        }
    }
}

@Composable
private fun ChoiceTile(icon: ImageVector, title: String, caption: String?, chosen: Boolean, tint: Color,
                       modifier: Modifier, compact: Boolean = false, fillsRow: Boolean = false, onClick: () -> Unit) {
    val wash = Brush.linearGradient(listOf(tint.copy(alpha = 0.42f), tint.copy(alpha = 0.16f)))
    val scale by animateFloatAsState(if (chosen || compact) 1f else 0.985f, label = "tile")
    // One line, icon beside the words: for yes and no and other short answers that need no big tile (as on iOS).
    if (compact) {
        Row(modifier.heightIn(min = 60.dp).then(if (fillsRow) Modifier.fillMaxHeight() else Modifier).clip(RoundedCornerShape(18.dp))
                .background(if (chosen) wash else SolidColor(Forge.colors.surface))
                .clickable(onClick = onClick)
                .semantics { selected = chosen; role = Role.Button }
                .padding(horizontal = ForgeMetrics.space4),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
            Box(Modifier.size(32.dp).background(if (chosen) tint else tint.copy(alpha = 0.18f), CircleShape),
                contentAlignment = Alignment.Center) {
                Icon(icon, contentDescription = null, tint = if (chosen) Forge.colors.onAccent else tint, modifier = Modifier.size(18.dp))
            }
            Text(title, style = Forge.type.headline.merge(rounded), color = Forge.colors.text,
                 maxLines = if (fillsRow) 2 else 1)
        }
        return
    }
    Column(modifier.heightIn(min = 112.dp).fillMaxHeight().scale(scale).clip(RoundedCornerShape(20.dp))
               .background(if (chosen) wash else SolidColor(Forge.colors.surface))
               .clickable(onClick = onClick)
               .semantics { selected = chosen; role = Role.Button }
               .padding(ForgeMetrics.space4),
           verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Top) {
            PlanOrb(icon, tint, 44.dp)
            Spacer(Modifier.weight(1f))
            Icon(if (chosen) Icons.Rounded.CheckCircle else Icons.Rounded.RadioButtonUnchecked, contentDescription = null,
                 tint = if (chosen) tint else Forge.colors.textTertiary, modifier = Modifier.size(24.dp))
        }
        Spacer(Modifier.weight(1f, fill = false))
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
            Text(title, style = Forge.type.headline.merge(rounded), color = Forge.colors.text)
            if (!caption.isNullOrEmpty()) Text(caption, style = Forge.type.caption, color = Forge.colors.textSecondary)
        }
    }
}

@Composable
private fun Chip(label: String, chosen: Boolean, tint: Color, icon: ImageVector? = null, onClick: () -> Unit) {
    Row(Modifier.heightIn(min = 40.dp).clip(CircleShape)
            .background(if (chosen) tint.gradient() else SolidColor(Forge.colors.surface))
            .clickable(onClick = onClick)
            .semantics { selected = chosen; role = Role.Button }
            .padding(horizontal = ForgeMetrics.space4)
            .animateContentSize(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
        if (chosen && icon == null) Icon(Icons.Rounded.Check, contentDescription = null, tint = Forge.colors.onAccent, modifier = Modifier.size(16.dp))
        icon?.let { Icon(it, contentDescription = null, tint = if (chosen) Forge.colors.onAccent else tint, modifier = Modifier.size(16.dp)) }
        Text(label, style = Forge.type.subhead.merge(rounded), fontWeight = FontWeight.SemiBold,
             color = if (chosen) Forge.colors.onAccent else Forge.colors.text)
    }
}

/** The wide coloured Next capsule at the foot of the cards. */
@Composable
private fun NextButton(label: String, icon: ImageVector, tint: Color, modifier: Modifier, onClick: () -> Unit) {
    Row(modifier.height(56.dp)
            .shadow(14.dp, CircleShape, ambientColor = tint, spotColor = tint)
            .clip(CircleShape).background(tint.gradient())
            .clickable(onClick = onClick)
            .semantics { role = Role.Button }
            .padding(horizontal = ForgeMetrics.space5),
        horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically) {
        Text(label, style = Forge.type.headline.merge(rounded), fontWeight = FontWeight.Bold, color = Forge.colors.onAccent)
        Icon(icon, contentDescription = null, tint = Forge.colors.onAccent, modifier = Modifier.size(22.dp))
    }
}

/** The muscles a list of exercises works, summed and folded onto what the figure draws. */
private fun workedMuscles(context: android.content.Context, entries: List<CorePlans.PreviewEntry>, tint: Color): Map<String, Color> {
    val values = HashMap<String, Double>()
    for (e in entries) {
        for (id in e.primary) values[id] = (values[id] ?: 0.0) + 1.0
        for (id in e.secondary) values[id] = (values[id] ?: 0.0) + 0.5
    }
    if (values.isEmpty()) return emptyMap()
    return MuscleMapArt.intensities(MuscleMapArt.foldToDrawn(context, values))
        .filterValues { it > 0.05 }.mapValues { tint.copy(alpha = (0.35 + 0.65 * it.value).toFloat()) }
}

/** Front and back of the figure side by side. */
@Composable
private fun BodyPair(fills: Map<String, Color>, height: Dp) {
    val context = LocalContext.current
    val aspect = remember { MuscleMapArt.aspect(context) }
    Row(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        ForgeBodyMap("male", "front", fills, Modifier.size(height * aspect, height))
        ForgeBodyMap("male", "back", fills, Modifier.size(height * aspect, height))
    }
}

/** The plan at a glance on top of the board: the goal, what it leans towards or spares, the week's muscles and days. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun BoardHero(a: BoardAnswers, t: Map<String, String>, shown: CorePlans.Preview, title: String? = null) {
    fun tx(key: String) = t[key] ?: ""
    val context = LocalContext.current
    val tint = goalTint(a.goal)
    val hurt = hurtTint()
    val fills = remember(shown, tint) { workedMuscles(context, shown.routines.flatMap { it.entries }, tint) }
    val goalTitle = title ?: tx("goal.${a.goal}")
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp))
               .background(Brush.verticalGradient(listOf(tint.copy(alpha = 0.22f), Forge.colors.surface.copy(alpha = 0.7f))))
               .padding(ForgeMetrics.space5),
           verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space5)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                Text(tx("board_title").uppercase(java.util.Locale.getDefault()), style = Forge.type.caption.merge(rounded),
                     fontWeight = FontWeight.Bold, color = tint, letterSpacing = 1.2.sp)
                Text(goalTitle, style = Forge.type.title2.merge(rounded).copy(fontSize = 22.sp), fontWeight = FontWeight.Bold,
                     color = Forge.colors.text)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2),
                        verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                    a.focus.forEach { ReasonPill(tx("reason.focus.$it"), Icons.Rounded.ArrowOutward, tint) }
                    a.spare.forEach { ReasonPill(tx("reason.spares.$it"), Icons.Rounded.Healing, hurt) }
                }
            }
            Box(contentAlignment = Alignment.Center) {
                Box(Modifier.size(150.dp).background(Brush.radialGradient(listOf(tint.copy(alpha = 0.3f), tint.copy(alpha = 0f))), CircleShape))
                BodyPair(fills, 132.dp)
            }
        }
        WeekDaysStrip(shown.routines.size, a.emphasis, tint, filled = true, compact = true,
                      placed = shown.routines.flatMap { it.weekdays }.toSet().takeIf { it.isNotEmpty() })
    }
}

@Composable
private fun ReasonPill(label: String, icon: ImageVector, tint: Color) {
    Row(Modifier.background(tint.copy(alpha = 0.18f), CircleShape).padding(horizontal = ForgeMetrics.space3, vertical = 5.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(14.dp))
        Text(label, style = Forge.type.caption.merge(rounded), fontWeight = FontWeight.Bold, color = tint)
    }
}

/** The levers as chips with their current answer; Detailed shows every question the old form asked. */
@Composable
private fun Levers(levers: List<String>, a: BoardAnswers, t: Map<String, String>, accent: Color, open: (String) -> Unit) {
    fun tx(key: String) = t[key] ?: ""
    fun fmt(key: String, n: Int) = tx(key).replace("9001", "$n")
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        levers.forEach { l ->
            val value = when (l) {
                "days" -> tx("days_a_week.${a.days}")
                "minutes" -> fmt("minutes", a.minutes)
                "goal" -> tx("goal.${a.goal}")
                "place" -> a.place?.let { tx("place.$it") } ?: tx("my_equipment")
                "body" -> (a.focus.size + a.spare.size).let { n -> if (n == 0) tx("body_lever") else fmt("body_marked", n) }
                "experience" -> tx("experience.${a.experience}")
                "emphasis" -> tx("emphasis.${a.emphasis}")
                "block" -> a.blockWeeks?.let { fmt("weeks", it) } ?: tx("no_end")
                "weightStep" -> tx("lever.weightStep.title")
                "ifThen" -> a.cue?.let { tx("cue.$it") } ?: tx("when_lever")
                else -> a.dueDay?.format(java.time.format.DateTimeFormatter.ofLocalizedDate(java.time.format.FormatStyle.MEDIUM))
                    ?: tx("no_date")
            }
            Row(Modifier.heightIn(min = 44.dp).clip(CircleShape).background(Forge.colors.surface).clickable { open(l) }
                    .semantics { role = Role.Button }
                    .padding(start = 6.dp, end = ForgeMetrics.space3),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                Box(Modifier.size(32.dp).background(accent.copy(alpha = 0.18f), CircleShape), contentAlignment = Alignment.Center) {
                    Icon(leverIcon(l), contentDescription = null, tint = accent, modifier = Modifier.size(17.dp))
                }
                Text(value, style = Forge.type.subhead.merge(rounded), fontWeight = FontWeight.SemiBold, color = Forge.colors.text)
                Icon(Icons.Rounded.KeyboardArrowDown, contentDescription = null, tint = Forge.colors.textSecondary,
                     modifier = Modifier.size(18.dp))
            }
        }
    }
}

@Composable
private fun LeverEditor(lever: String, a: BoardAnswers, t: Map<String, String>, path: CorePlans.Intake?, accent: Color,
                        change: (BoardAnswers) -> Unit) {
    fun tx(key: String) = t[key] ?: ""
    fun fmt(key: String, n: Int) = tx(key).replace("9001", "$n")
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
        when (lever) {
            "days", "minutes" -> CardContent("week", a, t, path ?: return@Column, accent, change)
            "goal" -> CardContent("goal", a, t, path ?: return@Column, accent, change)
            "place" -> CardContent("place", a, t, path ?: return@Column, accent, change)
            "body" -> BodyCard(a, t, path ?: return@Column, accent, change)
            "experience" -> listOf("beginner", "intermediate", "advanced").forEach { e ->
                ChoiceTile(Icons.Rounded.FitnessCenter, tx("experience.$e"), null, a.experience == e, accent, Modifier.fillMaxWidth()) {
                    change(a.copy(experience = e))
                }
            }
            "emphasis" -> {
                listOf("balanced", "strength", "hypertrophy", "upperBody", "lowerBody").forEach { e ->
                    ChoiceTile(Icons.Rounded.TrackChanges, tx("emphasis.$e"), null, a.emphasis == e, accent, Modifier.fillMaxWidth()) {
                        change(a.copy(emphasis = e))
                    }
                }
                Text(tx("lean_note"), style = Forge.type.caption, color = Forge.colors.textSecondary)
            }
            "block" -> {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(tx("run_for_weeks"), style = Forge.type.subhead, color = Forge.colors.text, modifier = Modifier.weight(1f))
                    Switch(checked = a.blockWeeks != null, onCheckedChange = { change(a.copy(blockWeeks = if (it) 8 else null)) })
                }
                a.blockWeeks?.let { w ->
                    Row(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2), verticalAlignment = Alignment.CenterVertically) {
                        Text(fmt("weeks_last_lighter", w), style = Forge.type.subhead, color = Forge.colors.text, modifier = Modifier.weight(1f))
                        Chip("−", false, accent) { if (w > 4) change(a.copy(blockWeeks = w - 1)) }
                        Chip("+", false, accent) { if (w < 16) change(a.copy(blockWeeks = w + 1)) }
                    }
                }
            }
            "weightStep" -> Row(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                listOf(0.5, 1.0, 1.25, 2.5, 5.0).forEach { kg ->
                    Chip("$kg kg", a.weightStepKg == kg, accent) { change(a.copy(weightStepKg = kg)) }
                }
            }
            "ifThen" -> {
                val cues = CUES
                ChoiceTile(Icons.Rounded.Schedule, tx("not_yet"), null, a.cue == null, accent, Modifier.fillMaxWidth()) { change(a.copy(cue = null)) }
                cues.forEach { c ->
                    ChoiceTile(Icons.Rounded.Schedule, tx("cue.$c"), null, a.cue == c, accent, Modifier.fillMaxWidth()) { change(a.copy(cue = c)) }
                }
                Text(tx("if_then_note"), style = Forge.type.caption, color = Forge.colors.textSecondary)
            }
            else -> {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(tx("by_date"), style = Forge.type.subhead, color = Forge.colors.text, modifier = Modifier.weight(1f))
                    Switch(checked = a.dueDay != null, onCheckedChange = {
                        change(a.copy(dueDay = if (it) java.time.LocalDate.now().plusMonths(3) else null, important = false))
                    })
                }
                a.dueDay?.let { d ->
                    Row(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                        listOf(1L, 3L, 6L, 12L).forEach { m ->
                            val day = java.time.LocalDate.now().plusMonths(m)
                            Chip(day.format(java.time.format.DateTimeFormatter.ofLocalizedDate(java.time.format.FormatStyle.SHORT)),
                                 d == day, accent) { change(a.copy(dueDay = day)) }
                        }
                    }
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text(tx("date_matters"), style = Forge.type.subhead, color = Forge.colors.text, modifier = Modifier.weight(1f))
                        Switch(checked = a.important, onCheckedChange = { change(a.copy(important = it)) })
                    }
                }
                Text(tx("urgency_note"), style = Forge.type.caption, color = Forge.colors.textSecondary)
            }
        }
    }
}

/**
 * One training day: a coloured head with its day, title and minutes, then a card per exercise with why it is there,
 * what the plan asks for and what the wearer did last time. Holding the head moves the session to another day.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun DayColumn(routine: CorePlans.PreviewRoutine, weekday: Int, endurance: Boolean?, minutes: String,
                      t: Map<String, String>, tint: Color, lastTimes: Map<String, CorePlans.LastTime>,
                      movable: Boolean, onMove: () -> Unit, swap: (CorePlans.PreviewEntry) -> Unit) {
    val context = LocalContext.current
    val units = strengthUnits()
    val fills = remember(routine, tint) { workedMuscles(context, routine.entries, tint) }
    Column(Modifier.width(316.dp).clip(RoundedCornerShape(24.dp))
               .background(Brush.verticalGradient(0f to tint.copy(alpha = 0.18f), 0.35f to Forge.colors.surface.copy(alpha = 0.6f),
                                                  1f to Forge.colors.surface.copy(alpha = 0.6f)))
               .padding(ForgeMetrics.space4)
               .animateContentSize(),
           verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
        Row(Modifier.then(if (movable) Modifier.combinedClickable(onClickLabel = t["move_hint"], onLongClick = onMove, onClick = onMove)
                          else Modifier),
            verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                    Text((if (weekday == 0) t["no_day"] ?: "" else boardDayName(weekday, java.time.format.TextStyle.FULL))
                             .uppercase(java.util.Locale.getDefault()),
                         style = Forge.type.caption.merge(rounded), fontWeight = FontWeight.Bold, color = Forge.colors.onAccent,
                         letterSpacing = 1.5.sp,
                         modifier = Modifier.background(tint.gradient(), CircleShape).padding(horizontal = 10.dp, vertical = 4.dp))
                    endurance?.let { key ->
                        Icon(Icons.Rounded.DirectionsRun, contentDescription = if (key) t["key_run"] else t["run"],
                             tint = if (key) ForgeTokens.StrandPalette.metricAmber.resolve() else Forge.colors.textTertiary,
                             modifier = Modifier.size(16.dp))
                    }
                }
                Text(routine.shownTitle, style = Forge.type.title2.merge(rounded), fontWeight = FontWeight.Bold, color = Forge.colors.text)
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
                    Icon(Icons.Rounded.Schedule, contentDescription = null, tint = Forge.colors.textSecondary, modifier = Modifier.size(15.dp))
                    Text(minutes, style = Forge.type.subhead, color = Forge.colors.textSecondary)
                }
            }
            BodyPair(fills, 56.dp)
        }
        routine.entries.forEach { e ->
            Row(Modifier.fillMaxWidth()
                    .clip(RoundedCornerShape(18.dp))
                    .background(Forge.colors.canvas.copy(alpha = 0.55f))
                    .clickable { swap(e) }
                    .padding(ForgeMetrics.space3),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                ExerciseMusclePicture(e.exerciseId, e.primary, e.secondary, 56.dp, outlined = false)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
                    Text(e.name, style = Forge.type.subhead.merge(rounded), fontWeight = FontWeight.Bold, color = Forge.colors.text,
                         maxLines = 2)
                    Text(e.sets, style = Forge.type.subhead.merge(rounded), fontWeight = FontWeight.SemiBold, color = tint)
                    // What the plan asks for and what the wearer did last time, in the wearer's unit.
                    e.targetKg?.takeIf { it > 0 }?.let { kg ->
                        Text((t["target"] ?: "").replace("{0}", com.noop.ui.UnitFormatter.massFromKilograms(kg, units)),
                             style = Forge.type.caption, color = Forge.colors.textSecondary)
                    }
                    lastTimes[e.exerciseId]?.let { last ->
                        val summary = listOfNotNull(
                            last.weightKg?.takeIf { it > 0 }?.let { com.noop.ui.UnitFormatter.massFromKilograms(it, units) },
                            last.reps?.let { "× $it" },
                            last.durationS?.let { "$it s" }).joinToString(" ")
                        if (summary.isNotEmpty()) Text((t["last_time"] ?: "").replace("{0}", summary), style = Forge.type.caption,
                                                       color = Forge.colors.textTertiary, maxLines = 1)
                    }
                    e.reason?.let { r ->
                        val key = "reason." + r.replace(':', '.')
                        val reasonTint = when {
                            r.startsWith("focus") -> ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
                            r.startsWith("spares") -> hurtTint()
                            else -> ForgeTokens.StrandPalette.metricCyan.resolve()
                        }
                        ReasonPill(t[key] ?: "", when {
                            r.startsWith("focus") -> Icons.Rounded.ArrowOutward
                            r.startsWith("spares") -> Icons.Rounded.Healing
                            else -> Icons.Rounded.PushPin
                        }, reasonTint)
                    }
                }
                Box(Modifier.size(36.dp).background(Forge.colors.surface, CircleShape), contentAlignment = Alignment.Center) {
                    Icon(Icons.Rounded.Autorenew, contentDescription = t["swap_title"], tint = Forge.colors.textSecondary,
                         modifier = Modifier.size(18.dp))
                }
            }
        }
    }
}


@Composable
private fun SwapList(entry: CorePlans.PreviewEntry, equipment: List<String>, t: Map<String, String>, accent: Color,
                     choose: (String) -> Unit) {
    val context = LocalContext.current
    var options by remember { mutableStateOf<List<Pair<String, String>>>(emptyList()) }
    LaunchedEffect(entry.exerciseId) { options = core(context) { CorePlans.swapOptions(entry.exerciseId, equipment) } }
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        SwapRow(entry.name, chosen = true, accent) { choose(entry.exerciseId) }
        Text(t["keep_note"] ?: "", style = Forge.type.caption, color = Forge.colors.textSecondary)
        Spacer(Modifier.height(ForgeMetrics.space2))
        Text(t["other_exercises"] ?: "", style = Forge.type.headline, color = Forge.colors.text)
        options.forEach { (id, name) -> SwapRow(name, chosen = false, accent) { choose(id) } }
    }
}

@Composable
private fun SwapRow(name: String, chosen: Boolean, accent: Color, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
            .background(Forge.colors.surface, RoundedCornerShape(12.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = ForgeMetrics.space4),
        verticalAlignment = Alignment.CenterVertically) {
        Text(name, style = Forge.type.subhead, color = Forge.colors.text, modifier = Modifier.weight(1f))
        if (chosen) Icon(Icons.Rounded.PushPin, contentDescription = null, tint = accent, modifier = Modifier.size(18.dp))
    }
}

/** A sheet for one lever or one swap, the iPhone's medium sheet. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ForgeSheet(onDismiss: () -> Unit, title: String, content: @Composable () -> Unit) {
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
                     containerColor = Forge.colors.canvas) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())
                   .padding(horizontal = ForgeMetrics.space5).padding(bottom = ForgeMetrics.space8),
               verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space4)) {
            Text(title, style = Forge.type.title2, color = Forge.colors.text)
            content()
        }
    }
}
