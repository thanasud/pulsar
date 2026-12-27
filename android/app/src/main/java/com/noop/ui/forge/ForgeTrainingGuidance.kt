package com.noop.ui.forge

import com.noop.ui.WristChannelShortcut
import com.noop.notif.MorningAdviceNotifier
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.clickable
import androidx.compose.ui.semantics.Role
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.background
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.rounded.FitnessCenter
import androidx.compose.material.icons.rounded.DirectionsRun
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.CoreTrainingGuidance
import com.noop.core.TrainingGuidancePrefs
import com.noop.ui.NoopPrefs
import kotlinx.coroutines.launch

// Training Load phase 2 on Android (docs/fork/TRAINING_LOAD_PLAN.md §8): the same advice card, "enough?" card, Lab
// card and settings the iPhone shows, drawn from the core's `training.guidance` snapshot. Nothing is decided here.

/** The training focus choices with their names, for the settings and the Today card's week row. */
internal val TRAINING_FOCUS_OPTIONS = listOf("" to R.string.forge_tg_focus_auto, "loseWeight" to R.string.forge_tg_focus_lose,
                              "fitness" to R.string.forge_tg_focus_fitness, "strength" to R.string.forge_tg_focus_strength,
                              "health" to R.string.forge_tg_focus_health)

@Composable
internal fun stanceTitle(stance: String): String = when (stance) {
    "push" -> stringResource(R.string.forge_tg_push)
    "easy" -> stringResource(R.string.forge_tg_easy)
    "rest" -> stringResource(R.string.forge_tg_rest)
    else -> stringResource(R.string.forge_tg_steady)
}

@Composable
internal fun adviceReason(a: CoreTrainingGuidance.Advice): String {
    if (a.state == "waitingForNight") return stringResource(R.string.forge_tg_reason_waiting)
    return stringResource(when (a.reason) {
        "illness" -> R.string.forge_tg_reason_illness
        "strainedRecovery" -> R.string.forge_tg_reason_strained
        "lowCharge" -> R.string.forge_tg_reason_low_charge
        "strengthWellAbove" -> R.string.forge_tg_reason_strength_high
        "cardioWellAbove" -> R.string.forge_tg_reason_cardio_high
        "bothWellAbove" -> R.string.forge_tg_reason_both_high
        "planned" -> R.string.forge_tg_reason_planned
        "plannedShorter" -> R.string.forge_tg_reason_planned_shorter
        "behindGoal" -> R.string.forge_tg_reason_behind
        "noNight" -> R.string.forge_tg_reason_no_night
        else -> R.string.forge_tg_reason_steady
    })
}

@Composable
private fun offerText(o: CoreTrainingGuidance.Offer): String = when (o.kind) {
    "planned" -> o.title.orEmpty()
    "cardio" -> stringResource(R.string.forge_tg_offer_cardio, o.minutes ?: 0, o.sport.orEmpty())
    "strength" -> stringResource(R.string.forge_tg_offer_strength, o.sets ?: 0, muscleName(o.group.orEmpty()))
    "startWalk" -> stringResource(R.string.forge_tg_offer_walk, o.minutes ?: 30)
    else -> stringResource(R.string.forge_tg_offer_easy)
}

/** Today's advice: the stance, its reason, the offers and the session waiting for a rating. */
@Composable
internal fun ForgeAdviceCard(guidance: CoreTrainingGuidance.Snapshot, showOffers: Boolean = true,
                             showPlanned: Boolean = true, showAdvice: Boolean = true, showYesterday: Boolean = true) {
    val colors = Forge.colors
    val a = guidance.advice
    // As iOS's `TrainingAdviceCard(showAdvice: false)` on the Training tab, where the advice's words are said in
    // Momentum: only what can be acted on here stays, and without it there is no card.
    val hasActions = guidance.movablePlan != null || (showYesterday && guidance.askYesterday && guidance.askRating != null)
    if (!showAdvice && !hasActions) return
    ForgeCard(modifier = Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
          if (showAdvice) {
            Text(stringResource(R.string.forge_tg_overline), style = Forge.type.footnote, color = colors.textSecondary)
            // The core's words when it gave them (the same sentences iOS shows), the old resources otherwise.
            Text(a.headline.ifEmpty { stanceTitle(a.stance) }, style = Forge.type.subhead, color = colors.text)
            Text(a.reasonText.ifEmpty { adviceReason(a) }, style = Forge.type.body, color = colors.text)
            if (a.state == "done") Text(stringResource(R.string.forge_tg_done), style = Forge.type.footnote, color = colors.textSecondary)
            if (a.ateTooLittle) Text(stringResource(R.string.forge_tg_ate_too_little), style = Forge.type.footnote, color = colors.textSecondary)
          }
            if (showAdvice && showOffers) guidance.offers.filter { showPlanned || it.kind != "planned" }.forEach { o ->
                Text("•  " + offerText(o), style = Forge.type.body, color = colors.text)
            }
            // A planned session against the advice, moved to tomorrow only on a tap (Q17, Q27).
            guidance.movablePlan?.let { m ->
                val moveScope = androidx.compose.runtime.rememberCoroutineScope()
                Text(stringResource(R.string.forge_tg_easier_fits, m.title), style = Forge.type.footnote, color = colors.textSecondary)
                TextButton(onClick = {
                    moveScope.launch {
                        kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { CoreTrainingGuidance.moveToTomorrow(m) }
                        com.noop.core.CoreShadow.noteDataChanged()
                    }
                }) { Text(stringResource(R.string.forge_tg_move_tomorrow)) }
            }
            // "How was yesterday?" (Q72), as iOS's `YesterdayCheckCard`: effort and soreness in one card, off in
            // Simple. The effort is the session's own rating; the words and the ratings come from the core.
            val ask = guidance.askRating
            if (showYesterday && ask != null && guidance.askYesterday) ForgeYesterdayCheckContent(ask, guidance.yesterdayEffortText)
        }
    }
}

/** "Enough this week?" against the focus target. */
@Composable
internal fun ForgeEnoughCard(guidance: CoreTrainingGuidance.Snapshot, embedded: Boolean = false, onChanged: () -> Unit = {}) {
    val week = guidance.thisWeek ?: return
    val colors = Forge.colors
    // The counting rule behind the info button, as iOS's `TrainingEnoughCard` (design critique 2026-11-28).
    var showsRule by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(false) }
    // Embedded, a tap opens the weekly goal, as iOS's `TrainingWeeklyGoalSheet`.
    var editing by remember { mutableStateOf(false) }
    if (editing) ForgeWeeklyGoalSheet(week, guidance.cardioFocus, onChanged) { editing = false }
    // Embedded in the Training tab's week card, as iOS's `ForgeEnoughWeekCard(embedded:)`: no surface of its own, and
    // where the target comes from said in a word beside the title.
    val body: @Composable () -> Unit = {
        Column(Modifier.then(if (embedded) Modifier.clickable(role = Role.Button) { editing = true } else Modifier),
               verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.forge_tg_enough_title),
                     style = if (embedded) Forge.type.headline else Forge.type.subhead, color = colors.text,
                     modifier = Modifier.weight(1f))
                if (embedded) Text(stringResource(if (week.fromOwnGoal) R.string.forge_tg_your_goal_short
                                                  else R.string.forge_tg_recommended_short),
                                   style = Forge.type.caption, color = colors.textSecondary)
                if (embedded) Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = colors.textTertiary,
                                   modifier = Modifier.padding(start = 4.dp).size(18.dp))
                if (!embedded) androidx.compose.material3.IconButton(onClick = { showsRule = !showsRule },
                                                      modifier = Modifier.size(44.dp).offset(x = 12.dp)) {
                    Icon(if (showsRule) Icons.Filled.Info else Icons.Outlined.Info,
                         contentDescription = stringResource(R.string.forge_ex_what_this_means), tint = colors.textSecondary)
                }
            }
            val green = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
            // The strength lane's own colour, as iOS's `TrainingLane.strength.color`.
            val strengthTint = TrainingLane.Strength.color
            val minutesSpoken = stringResource(R.string.forge_tg_minutes, week.minutes, week.targetLow)
            val daysSpoken = stringResource(R.string.forge_tg_strength_days, week.strengthDays, week.strengthDaysLow)
            Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                EnoughMeasure(Icons.Rounded.DirectionsRun, green, stringResource(R.string.forge_tg_active_minutes),
                              week.minutes, stringResource(R.string.forge_tg_of_target_min, week.targetLow), minutesSpoken,
                              Modifier.weight(1f)) {
                    val f = (week.minutes.toFloat() / maxOf(1, week.targetLow)).coerceIn(0f, 1f)
                    Box(Modifier.fillMaxWidth().height(6.dp).clip(CircleShape).background(colors.inset)) {
                        if (f > 0f) Box(Modifier.fillMaxWidth(f).height(6.dp).clip(CircleShape).background(green))
                    }
                }
                EnoughMeasure(Icons.Rounded.FitnessCenter, strengthTint, stringResource(R.string.forge_tg_strength_days_label),
                              week.strengthDays, stringResource(R.string.forge_tg_of_target, week.strengthDaysLow), daysSpoken,
                              Modifier.weight(1f)) {
                    Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                        repeat(maxOf(1, week.strengthDaysLow)) { k ->
                            Box(Modifier.weight(1f).height(6.dp).clip(CircleShape)
                                    .background(if (k < week.strengthDays) strengthTint else colors.inset))
                        }
                    }
                }
            }
            if (week.everydayMinutes > 0) Text(stringResource(R.string.forge_tg_everyday, week.everydayMinutes),
                                               style = Forge.type.footnote, color = colors.textSecondary)
            if (week.ratedMinutes > 0) Text(stringResource(R.string.forge_tg_rated, week.ratedMinutes),
                                            style = Forge.type.footnote, color = colors.textSecondary)
            if (guidance.carried) Text(stringResource(R.string.forge_tg_carried), style = Forge.type.footnote, color = colors.textSecondary)
            if (week.balanceHint) Text(stringResource(R.string.forge_tg_balance), style = Forge.type.footnote, color = colors.textSecondary)
            if (showsRule) Text(stringResource(R.string.forge_tg_enough_caption), style = Forge.type.footnote, color = colors.textSecondary)
        }
    }
    if (embedded) body() else ForgeCard(modifier = Modifier.fillMaxWidth()) { body() }
}

/** The weekly goal, as iOS's `TrainingWeeklyGoalSheet`: the target in force and where it comes from, the focus, and
 * the wearer's own minutes and strength days under one key both platforms read (`OwnWeeklyGoal`). */
@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
private fun ForgeWeeklyGoalSheet(week: CoreTrainingGuidance.Week, focus: String, onChanged: () -> Unit, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val prefs = remember { NoopPrefs.of(context) }
    val colors = Forge.colors
    val stored = remember {
        runCatching { org.json.JSONObject(prefs.getString(TrainingGuidancePrefs.OWN_WEEKLY_GOAL, null) ?: "") }.getOrNull()
    }
    var own by remember { mutableStateOf(stored != null && (stored.has("minutes") || stored.has("strengthDays"))) }
    var minutes by remember { mutableStateOf(stored?.optInt("minutes", week.targetLow)?.takeIf { stored.has("minutes") } ?: week.targetLow) }
    var days by remember { mutableStateOf(stored?.optInt("strengthDays", week.strengthDaysLow)?.takeIf { stored.has("strengthDays") } ?: week.strengthDaysLow) }
    var focusRaw by remember { mutableStateOf(prefs.getString(TrainingGuidancePrefs.FOCUS, "") ?: "") }
    // Where the target comes from, as iOS's `TrainingGuidanceText.targetSource` (the core's resolved focus).
    val sourceRes = when {
        week.fromOwnGoal -> R.string.forge_tg_src_own
        focus == TRAINING_FOCUS_OPTIONS[1].first -> R.string.forge_tg_src_lose
        focus == TRAINING_FOCUS_OPTIONS[3].first -> R.string.forge_tg_src_strength
        else -> R.string.forge_tg_src_who
    }
    fun save() {
        // The same JSON the core's `OwnWeeklyGoal` decodes; no goal removes the key.
        if (own) prefs.edit().putString(TrainingGuidancePrefs.OWN_WEEKLY_GOAL,
                                         org.json.JSONObject().put("minutes", minutes).put("strengthDays", days).toString()).apply()
        else prefs.edit().remove(TrainingGuidancePrefs.OWN_WEEKLY_GOAL).apply()
        onChanged()
    }
    androidx.compose.material3.ModalBottomSheet(onDismissRequest = onDismiss,
        sheetState = androidx.compose.material3.rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.canvas) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding()
                   .padding(horizontal = ForgeMetrics.screenPadding).padding(bottom = ForgeMetrics.space4),
               verticalArrangement = Arrangement.spacedBy(ForgeMetrics.gap)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                TextButton(onClick = onDismiss) { Text(stringResource(R.string.forge_th_cancel)) }
                Text(stringResource(R.string.forge_tg_weekly_goal), style = Forge.type.headline, color = colors.text,
                     textAlign = androidx.compose.ui.text.style.TextAlign.Center, modifier = Modifier.weight(1f))
                TextButton(onClick = { save(); onDismiss() }) { Text(stringResource(R.string.forge_th_done)) }
            }
            ForgeCard(Modifier.fillMaxWidth()) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row { Text(stringResource(R.string.forge_tg_active_minutes), style = Forge.type.body, color = colors.text, modifier = Modifier.weight(1f))
                          Text(stringResource(R.string.forge_tw_min, week.targetLow), style = Forge.type.body, color = colors.textSecondary) }
                    Row { Text(stringResource(R.string.forge_tg_strength_days_label), style = Forge.type.body, color = colors.text, modifier = Modifier.weight(1f))
                          Text(week.strengthDaysLow.toString(), style = Forge.type.body, color = colors.textSecondary) }
                }
            }
            Text(stringResource(sourceRes), style = Forge.type.footnote, color = colors.textSecondary, modifier = Modifier.padding(horizontal = ForgeMetrics.space1))
            ForgeCard(Modifier.fillMaxWidth()) {
                Column {
                    TRAINING_FOCUS_OPTIONS.forEach { (raw, label) ->
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            androidx.compose.material3.RadioButton(selected = focusRaw == raw, onClick = {
                                focusRaw = raw; prefs.edit().putString(TrainingGuidancePrefs.FOCUS, raw).apply(); onChanged()
                            })
                            Text(stringResource(label), style = Forge.type.body, color = colors.text)
                        }
                    }
                }
            }
            Text(stringResource(R.string.forge_tg_focus_caption), style = Forge.type.footnote, color = colors.textSecondary,
                 modifier = Modifier.padding(horizontal = ForgeMetrics.space1))
            ForgeCard(Modifier.fillMaxWidth()) {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(stringResource(R.string.forge_tg_own_toggle), style = Forge.type.body, color = colors.text, modifier = Modifier.weight(1f))
                        Switch(checked = own, onCheckedChange = { own = it })
                    }
                    if (own) {
                        // The core's ranges (`OwnWeeklyGoal.minutesRange`, `minutesStep`, `strengthDaysRange`).
                        StepperRow(stringResource(R.string.forge_tg_own_minutes, minutes), minutes > 30, minutes < 900,
                                   { minutes = (minutes - 15).coerceAtLeast(30) }, { minutes = (minutes + 15).coerceAtMost(900) })
                        StepperRow(stringResource(R.string.forge_tg_own_days, days), days > 0, days < 7,
                                   { days -= 1 }, { days += 1 })
                    }
                }
            }
            Text(stringResource(R.string.forge_tg_own_caption), style = Forge.type.footnote, color = colors.textSecondary,
                 modifier = Modifier.padding(horizontal = ForgeMetrics.space1))
            Text(stringResource(R.string.forge_tg_enough_caption), style = Forge.type.footnote, color = colors.textSecondary,
                 modifier = Modifier.padding(horizontal = ForgeMetrics.space1))
        }
    }
}

/** A lane's goal note, as the iPhone's `TrainingGuidanceText.note`. */
@Composable
internal fun goalNoteText(note: String): String = stringResource(when (note) {
    "carriesWeightLoss" -> R.string.forge_tg_note_weight_loss
    "strengthHeld" -> R.string.forge_tg_note_strength_held
    "meetsGuideline" -> R.string.forge_tg_note_guideline
    "goalTooNew" -> R.string.forge_tg_note_new
    "paused" -> R.string.forge_tg_note_paused
    else -> R.string.forge_tg_note_check
})

/** Each lane's verdict after the goal has spoken, with the food log's explanation (Q37, Q40). */
@Composable
internal fun ForgeGoalNotesCard(goals: CoreTrainingGuidance.GoalReadings) {
    val colors = Forge.colors
    val lines = buildList {
        goals.strength.note?.let { add(stringResource(R.string.forge_tg_lane_strength) + ": " + goalNoteText(it)) }
        goals.cardio.note?.let { add(stringResource(R.string.forge_tg_lane_cardio) + ": " + goalNoteText(it)) }
        if (goals.food.ateOverPlan) add(stringResource(R.string.forge_tg_ate_over_plan))
        if (goals.proteinHint) add(stringResource(R.string.forge_tg_protein_low))
    }
    if (lines.isEmpty()) return
    ForgeCard(modifier = Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            lines.forEach { Text(it, style = Forge.type.body, color = colors.text) }
        }
    }
}

/** The Lab markers: what each reads and how far its check has come. Never a verdict. */
@Composable
internal fun ForgeInstrumentsCard(instruments: CoreTrainingGuidance.Instruments?) {
    val colors = Forge.colors
    ForgeCard(modifier = Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(stringResource(R.string.forge_tg_lab_title), style = Forge.type.subhead, color = colors.text)
            if (instruments == null) return@Column
            listOf(R.string.forge_tg_i_cadence to instruments.cadence, R.string.forge_tg_i_recovery to instruments.recovery,
                   R.string.forge_tg_i_pace to instruments.pace).forEach { (title, i) ->
                Text(stringResource(title), style = Forge.type.body, color = colors.text)
                Text(stringResource(when (i.direction) {
                    "improving" -> R.string.forge_tg_d_better
                    "worsening" -> R.string.forge_tg_d_worse
                    "unclear" -> R.string.forge_tg_d_unclear
                    else -> R.string.forge_tg_d_unknown
                }), style = Forge.type.footnote, color = colors.textSecondary)
                Text(if (i.passes) stringResource(R.string.forge_tg_check_passed)
                     else stringResource(R.string.forge_tg_check_progress, i.pairs ?: 0),
                     style = Forge.type.footnote, color = colors.textSecondary)
            }
            Text(stringResource(R.string.forge_tg_everyday_fitness), style = Forge.type.footnote, color = colors.textSecondary)
        }
    }
}

/** Focus, the pulse that does not show effort, the morning advice and the Lab markers (Q3, Q7, Q16, Q19). */
@Composable
internal fun ForgeGuidanceSettings(onChanged: () -> Unit, afterFocus: @Composable () -> Unit = {}) {
    val context = LocalContext.current
    val prefs = remember { NoopPrefs.of(context) }
    val colors = Forge.colors
    var focus by remember { mutableStateOf(prefs.getString(TrainingGuidancePrefs.FOCUS, "") ?: "") }
    var pulse by remember { mutableStateOf(prefs.getBoolean(TrainingGuidancePrefs.PULSE_UNRELIABLE, false)) }
    var morning by remember { mutableStateOf(prefs.getBoolean(TrainingGuidancePrefs.MORNING_ADVICE, false)) }
    var lab by remember { mutableStateOf(prefs.getBoolean(TrainingGuidancePrefs.LAB_INSTRUMENTS, false)) }
    val focusOptions = TRAINING_FOCUS_OPTIONS
    ForgeCard(modifier = Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(stringResource(R.string.forge_tg_focus_title), style = Forge.type.subhead, color = colors.text)
            focusOptions.forEach { (raw, label) ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    androidx.compose.material3.RadioButton(selected = focus == raw, onClick = {
                        focus = raw; prefs.edit().putString(TrainingGuidancePrefs.FOCUS, raw).apply(); onChanged()
                    })
                    Text(stringResource(label), style = Forge.type.body, color = colors.text)
                }
            }
            Text(stringResource(R.string.forge_tg_focus_caption), style = Forge.type.footnote, color = colors.textSecondary)
        }
    }
    // iOS's order: the focus, then how much detail and the templates, then the switches.
    afterFocus()
    ForgeCard(modifier = Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            SettingSwitch(stringResource(R.string.forge_tg_pulse_title), stringResource(R.string.forge_tg_pulse_caption), pulse) {
                pulse = it; prefs.edit().putBoolean(TrainingGuidancePrefs.PULSE_UNRELIABLE, it).apply(); onChanged()
            }
            SettingSwitch(stringResource(R.string.forge_tg_morning_title), stringResource(R.string.forge_tg_morning_caption), morning) {
                morning = it; prefs.edit().putBoolean(TrainingGuidancePrefs.MORNING_ADVICE, it).apply()
            }
            if (morning && !com.noop.ui.CoachBriefSettings.from(LocalContext.current).enabled) WristChannelShortcut(MorningAdviceNotifier.CHANNEL)
            SettingSwitch(stringResource(R.string.forge_tg_lab_title), stringResource(R.string.forge_tg_lab_caption), lab) {
                lab = it; prefs.edit().putBoolean(TrainingGuidancePrefs.LAB_INSTRUMENTS, it).apply(); onChanged()
            }
        }
    }
}

@Composable
private fun SettingSwitch(title: String, caption: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    val colors = Forge.colors
    Column {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(title, style = Forge.type.body, color = colors.text, modifier = Modifier.weight(1f))
            Spacer(Modifier.width(8.dp))
            Switch(checked = checked, onCheckedChange = onChange)
        }
        Text(caption, style = Forge.type.footnote, color = colors.textSecondary)
    }
}

/** The guidance snapshot, read once per change of the core's data for the whole app (`TrainingGuidanceHolder`). */
@Composable
internal fun rememberTrainingGuidance(extraKey: Int = 0): CoreTrainingGuidance.Snapshot? {
    val context = LocalContext.current
    val revision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    LaunchedEffect(revision, extraKey) {
        kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            com.noop.core.CoreRead.open(context)
            val profile = com.noop.ui.ProfileStore.from(context)
            com.noop.core.TrainingGuidanceHolder.ensure(context, revision, extraKey, profile.hrMax.toDouble(), profile.sex,
                                                        dismissedTrainingWorkouts(context))
        }
    }
    val snapshot by com.noop.core.TrainingGuidanceHolder.snapshot.collectAsState()
    return snapshot
}

/**
 * Today's Effort target, the one Today, the Effort page and the Charge page show (Forge round 2026-12-17, item 3): the
 * morning advice's capped target first (Q14), else Charge's band, and none from a carried Charge. The rule is the
 * core's (`today.effortTarget`, `TodaySnapshot.effortTarget`), the one the iPhone's three read. [ownCharge] is today's
 * own Charge: null when the ring carries an earlier night's, which sets no target.
 */
@Composable
internal fun todayEffortTarget(ownCharge: Double?): ClosedFloatingPointRange<Double>? {
    val advice = rememberTrainingGuidance()?.advice
    val low = advice?.effortLow
    val high = advice?.effortHigh
    val target by androidx.compose.runtime.produceState<ClosedFloatingPointRange<Double>?>(null, low, high, ownCharge) {
        value = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            com.noop.core.CoreTodaySnapshot.effortTarget(low, high, ownCharge, carried = false)
        }
    }
    return target
}

/** One measure of "Enough this week": its symbol tile and label, the number against its target, then its meter. */
@Composable
private fun EnoughMeasure(icon: androidx.compose.ui.graphics.vector.ImageVector, tint: androidx.compose.ui.graphics.Color,
                          label: String, value: Int, target: String, spoken: String, modifier: Modifier,
                          meter: @Composable () -> Unit) {
    val colors = Forge.colors
    Column(modifier.semantics(mergeDescendants = true) { contentDescription = spoken },
           verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            PlanSymbolTile(icon, tint, 28.dp)
            Spacer(Modifier.width(8.dp))
            Text(label, style = Forge.type.footnote, color = colors.textSecondary, maxLines = 2)
        }
        Row(verticalAlignment = Alignment.Bottom) {
            Text(value.toString(), style = Forge.type.title2, color = colors.text)
            Spacer(Modifier.width(4.dp))
            Text(target, style = Forge.type.body, color = colors.textSecondary, modifier = Modifier.padding(bottom = 2.dp))
        }
        meter()
    }
}
