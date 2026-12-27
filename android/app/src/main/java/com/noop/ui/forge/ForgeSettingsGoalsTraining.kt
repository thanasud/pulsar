package com.noop.ui.forge

import com.noop.ui.WristChannelShortcut
import com.noop.notif.ActivitySuggestionNotifier
import android.content.Context
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.foundation.layout.padding
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.CorePrefs
import com.noop.ui.NoopPrefs
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import java.time.DayOfWeek
import java.time.format.TextStyle
import java.util.Locale

/**
 * Fork (DX23876), Android parity plan 2.3: Settings › Goals as iOS has it (`GoalsSettingsView`): how many goals,
 * the rest days, the daily step goal, the goal notifications and the motivation switch. The values live in the
 * shared core's settings ([CorePrefs]), where goals and Momentum read them, as Apple's UserDefaults do.
 */
@Composable
internal fun GoalsSettingsSection(viewModel: com.noop.ui.AppViewModel, scroll: ScrollState, target: NotificationTarget?) {
    val context = LocalContext.current
    val stored = rememberCorePrefs()
    val streaks by viewModel.streaks.collectAsState()
    if (!stored.loaded) { ForgePageLoading(4); return }
    val longTerm = stored.int(CorePrefs.LONG_TERM_LIMIT, 5)
    val period = stored.int(CorePrefs.PERIOD_LIMIT, 6)
    val stepGoal = stored.int(CorePrefs.STEP_GOAL, 0)
    val motivation = stored.bool(CorePrefs.MOTIVATION, true)
    val invite = !stored.bool(CorePrefs.INVITE_DISMISSED, false)
    val restDays = stored.ints(CorePrefs.REST_WEEKDAYS)
    fun save(key: String, value: Any) = stored.write(context, key, value)

    SettingsCard(stringResource(R.string.forge_sg_how_many), stringResource(R.string.forge_sg_limit_note)) {
        SettingRow(stringResource(R.string.forge_sg_long_term_limit, longTerm)) {
            Stepper("", onMinus = { if (longTerm > 1) save(CorePrefs.LONG_TERM_LIMIT, longTerm - 1) },
                    onPlus = { if (longTerm < 10) save(CorePrefs.LONG_TERM_LIMIT, longTerm + 1) })
        }
        RowDivider()
        SettingRow(stringResource(R.string.forge_sg_period_limit, period)) {
            Stepper("", onMinus = { if (period > 1) save(CorePrefs.PERIOD_LIMIT, period - 1) },
                    onPlus = { if (period < 12) save(CorePrefs.PERIOD_LIMIT, period + 1) })
        }
    }
    SettingsCard(stringResource(R.string.forge_sg_rest_days), stringResource(R.string.forge_sg_rest_days_note)) {
        RestDaysPicker(context, restDays) { days -> save(CorePrefs.REST_WEEKDAYS, days.sorted()) }
    }
    SettingsCard(stringResource(R.string.forge_sg_step_goal), stringResource(R.string.forge_sg_step_goal_note)) {
        SettingRow(if (stepGoal > 0) stringResource(R.string.forge_sg_steps, stepGoal) else stringResource(R.string.forge_sg_not_set)) {
            Stepper("", onMinus = { save(CorePrefs.STEP_GOAL, (stepGoal - 500).coerceAtLeast(0)) },
                    onPlus = { save(CorePrefs.STEP_GOAL, (stepGoal + 500).coerceAtMost(30_000)) })
        }
    }
    SettingsShortcutTarget(scroll, target == NotificationTarget.Goals) { GoalNotificationsCard() }
    val longestText = if (streaks.longest == 1) stringResource(R.string.forge_sg_longest_one)
                      else stringResource(R.string.forge_sg_longest_n, streaks.longest)
    SettingsCard(stringResource(R.string.forge_sg_motivation), longestText) {
        ToggleRow(stringResource(R.string.forge_sg_motivation_switch), stringResource(R.string.forge_sg_motivation_note),
                  motivation) { on -> save(CorePrefs.MOTIVATION, on) }
        RowDivider()
        // Day streak (#569): consecutive days with a Charge score, beside the switch as on iOS.
        SettingRow(stringResource(R.string.forge_sg_streak)) {
            Text(if (streaks.current == 1) stringResource(R.string.forge_sg_streak_one)
                 else stringResource(R.string.forge_sg_streak_n, streaks.current),
                 style = Forge.type.footnote, color = Forge.colors.accent)
        }
    }
    SettingsCard(null, null) {
        ToggleRow(stringResource(R.string.forge_sg_invite), null, invite) { on ->
            save(CorePrefs.INVITE_DISMISSED, !on)
        }
        RowDivider()
        LinkRow(stringResource(R.string.forge_sg_explainer), null) {
            // The goals page shows the explainer again the next time it opens.
            save(CorePrefs.INTRO_SEEN, false)
        }
    }
}

/** The seven weekdays as round toggles (iOS `RestDaysPicker`), in the week order set under Language & Units. */
@Composable
private fun RestDaysPicker(context: Context, selected: Set<Int>, onChange: (Set<Int>) -> Unit) {
    val sundayFirst = NoopPrefs.of(context).getString("training.weekStartsOn", null) == "sunday"
    // Calendar weekday numbers as Apple stores them: 1 = Sunday … 7 = Saturday.
    val order = if (sundayFirst) listOf(1, 2, 3, 4, 5, 6, 7) else listOf(2, 3, 4, 5, 6, 7, 1)
    val colors = Forge.colors
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        order.forEach { weekday ->
            val day = DayOfWeek.of(if (weekday == 1) 7 else weekday - 1)
            val on = weekday in selected
            Box(Modifier.size(40.dp).background(if (on) colors.accent else colors.inset, CircleShape)
                    .clickable(role = Role.Checkbox) { onChange(if (on) selected - weekday else selected + weekday) },
                contentAlignment = Alignment.Center) {
                // Two letters as iOS draws them ("Mo Di Mi ..."), not the one-letter narrow names that repeat (M D M D F S S).
                Text(day.getDisplayName(TextStyle.SHORT_STANDALONE, Locale.getDefault()).take(2), style = Forge.type.footnote,
                     color = if (on) androidx.compose.ui.graphics.Color.White else colors.text)
            }
        }
    }
}

/**
 * Fork (DX23876), Android parity plan 2.3: Settings › Training as iOS has it (`trainingCard`, `guidedTrainingCard`),
 * limited to what Android's training uses: the weight unit, a new exercise's sets and
 * rest, per-set effort, the rest timer, the exercise media and workout suggestions.
 */
@Composable
internal fun TrainingSettingsSection(
    viewModel: com.noop.ui.AppViewModel,
    scroll: ScrollState,
    target: NotificationTarget?,
    fromStrapActions: Boolean,
    onOpenMedia: () -> Unit,
    onOpenEquipment: () -> Unit,
    onOpenStrength: (ForgeSettingsSub) -> Unit,
    onOpenDonation: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val prefs = remember { NoopPrefs.of(context) }
    val stored = rememberCorePrefs()
    if (!stored.loaded) { ForgePageLoading(4); return }
    val effort = stored.string(CorePrefs.EFFORT_SCALE) ?: "rpe"
    // Unset, the unit follows the app's unit system (iOS `resolveWeightUnit`), as the logger and the step do.
    val unit = stored.string(CorePrefs.WEIGHT_UNIT) ?: if (TrainingStepPrefs.pounds(context)) "pounds" else "kilograms"
    val sets = stored.int(CorePrefs.NEW_EXERCISE_SETS, 3)
    val rest = stored.int(CorePrefs.DEFAULT_REST, prefs.getInt(CorePrefs.DEFAULT_REST, 120))
    val warmupRest = stored.int(CorePrefs.WARMUP_REST, 60)
    var restPause by remember { mutableStateOf(TrainingStepPrefs.restPauseSeconds(context)) }
    var weightStepKg by remember(unit) { mutableStateOf(TrainingStepPrefs.weightIncrementKg(context, unit == "pounds")) }
    var guidedTraining by remember { mutableStateOf(com.noop.ui.LiveSessionPrefs.enabled(context)) }
    var feedback by remember { mutableStateOf(RestTimerPrefs.feedback(context)) }
    var sound by remember { mutableStateOf(RestTimerPrefs.sound(context)) }
    var vibration by remember { mutableStateOf(RestTimerPrefs.haptics(context)) }
    var early by remember { mutableStateOf(RestTimerPrefs.early(context)) }
    var keepOn by remember { mutableStateOf(RestTimerPrefs.keepScreenOn(context)) }
    var workoutView by remember { mutableStateOf(prefs.getString(WORKOUT_LAYOUT, "list") ?: "list") }
    var media by remember { mutableStateOf(prefs.getString("training.mediaPresentation", "large") ?: "large") }
    var suggestions by remember { mutableStateOf(NoopPrefs.autoDetectWorkouts(context)) }
    val activityPrefs = remember { NoopPrefs.of(context) }
    var walks by remember { mutableStateOf(activityPrefs.getBoolean(com.noop.core.CoreActivity.KEY_WALKS, true)) }
    var level by remember { mutableStateOf(activityPrefs.getString(com.noop.core.CoreActivity.KEY_LEVEL, "balanced") ?: "balanced") }
    var notify by remember { mutableStateOf(activityPrefs.getBoolean(com.noop.core.CoreActivity.KEY_NOTIFY, true)) }

    // iOS `trainingGroups`: the page's note first, then each sub-group under its header, every explained setting on its
    // own card with the explanation as the footer under it; settings without one share a card.
    Text(stringResource(R.string.forge_st_blurb), style = Forge.type.footnote, color = Forge.colors.textSecondary,
         modifier = Modifier.padding(horizontal = ForgeMetrics.space4))
    val effortIds = listOf("off", "rir", "rpe")
    val effortLabels = listOf(stringResource(R.string.forge_st_off), "RIR", stringResource(R.string.forge_ef_rpe))
    SettingsCard(stringResource(R.string.forge_st_logging), stringResource(R.string.forge_st_set_effort_note)) {
        SettingRow(stringResource(R.string.forge_st_set_effort)) {
            MenuPicker(effortLabels[effortIds.indexOf(effort).coerceAtLeast(0)], effortLabels.indices.toList(), label = { effortLabels[it] }) { i ->
                stored.write(context, CorePrefs.EFFORT_SCALE, effortIds[i])
            }
        }
    }
    val unitIds = listOf("kilograms", "pounds")
    val unitLabels = listOf(stringResource(R.string.forge_st_kg), stringResource(R.string.forge_st_lb))
    SettingsCard(null, stringResource(R.string.forge_st_weight_unit_note)) {
        SettingRow(stringResource(R.string.forge_st_weight_unit)) {
            MenuPicker(unitLabels[unitIds.indexOf(unit).coerceAtLeast(0)], unitLabels.indices.toList(), label = { unitLabels[it] }) { i ->
                stored.write(context, CorePrefs.WEIGHT_UNIT, unitIds[i])
            }
        }
    }
    // The step of the minus and plus buttons for dumbbells, machines and cables (iOS "Weight step"); a pound
    // wearer picks from pounds, and the choice is stored in kilograms under the key for that unit.
    val pounds = unit == "pounds"
    val system = if (pounds) com.noop.ui.UnitSystem.IMPERIAL else com.noop.ui.UnitSystem.METRIC
    val stepChoices = if (pounds) TrainingStepPrefs.poundChoicesKg else TrainingStepPrefs.kilogramChoices
    val stepLabels = stepChoices.map { TrainingStepPrefs.label(it, system) }
    SettingsCard(null, stringResource(R.string.fsp1_weight_step_note)) {
        SettingRow(stringResource(R.string.fsp1_weight_step)) {
            val current = stepChoices.indexOfFirst { kotlin.math.abs(it - weightStepKg) < 1e-6 }.coerceAtLeast(0)
            MenuPicker(stepLabels[current], stepLabels.indices.toList(), label = { stepLabels[it] }) { i ->
                weightStepKg = stepChoices[i]
                TrainingStepPrefs.setWeightIncrementKg(context, stepChoices[i], pounds)
            }
        }
    }
    SettingsCard(null, null) {
        SettingRow(stringResource(R.string.forge_st_new_sets, sets)) {
            Stepper("", onMinus = { if (sets > 1) stored.write(context, CorePrefs.NEW_EXERCISE_SETS, sets - 1) },
                    onPlus = { if (sets < 6) stored.write(context, CorePrefs.NEW_EXERCISE_SETS, sets + 1) })
        }
    }
    SettingsCard(stringResource(R.string.forge_st_rest_times), null) {
        SettingRow(stringResource(R.string.forge_st_default_rest, rest)) {
            Stepper("", onMinus = { stored.write(context, CorePrefs.DEFAULT_REST, (rest - 15).coerceAtLeast(0)) },
                    onPlus = { stored.write(context, CorePrefs.DEFAULT_REST, (rest + 15).coerceAtMost(600)) })
        }
        RowDivider()
        SettingRow(stringResource(R.string.forge_st_warmup_rest, warmupRest)) {
            Stepper("", onMinus = { stored.write(context, CorePrefs.WARMUP_REST, (warmupRest - 15).coerceAtLeast(0)) },
                    onPlus = { stored.write(context, CorePrefs.WARMUP_REST, (warmupRest + 15).coerceAtMost(300)) })
        }
        RowDivider()
        SettingRow(stringResource(R.string.fsp1_rest_pause, restPause)) {
            Stepper("", onMinus = { val v = (restPause - 5).coerceAtLeast(5); restPause = v; TrainingStepPrefs.setRestPauseSeconds(context, v) },
                    onPlus = { val v = (restPause + 5).coerceAtMost(60); restPause = v; TrainingStepPrefs.setRestPauseSeconds(context, v) })
        }
        RowDivider()
        LinkRow(stringResource(R.string.strength_rest_timer), null) { onOpenStrength(ForgeSettingsSub.RestTimer) }
        RowDivider()
        LinkRow(stringResource(R.string.strength_warmup_steps), null) { onOpenStrength(ForgeSettingsSub.WarmupSteps) }
    }
    SettingsCard(stringResource(R.string.forge_st_timer_ends), stringResource(R.string.forge_st_timer_note)) {
        ToggleRow(stringResource(R.string.forge_st_show_notification), null, feedback) {
            feedback = it; prefs.edit().putBoolean(RestTimerPrefs.FEEDBACK, it).apply()
        }
        ToggleRow(stringResource(R.string.forge_st_sound), null, sound, enabled = feedback) {
            sound = it; prefs.edit().putBoolean(RestTimerPrefs.SOUND, it).apply()
        }
        ToggleRow(stringResource(R.string.forge_st_vibration), null, vibration) { vibration = it; prefs.edit().putBoolean(RestTimerPrefs.HAPTICS, it).apply() }
        ToggleRow(stringResource(R.string.forge_st_notify_early), null, early) {
            early = it
            prefs.edit().putBoolean(RestTimerPrefs.EARLY, it).apply()
        }
        if (feedback) WristChannelShortcut(RestNotification.channelId(sound, vibration, RestRules.sound))
    }
    SettingsShortcutTarget(scroll, target == NotificationTarget.Training) { TrainingAlertsCard(viewModel) }
    SettingsShortcutTarget(scroll, target == NotificationTarget.TargetZone) { TrainingWristCard() }
    SettingsShortcutTarget(scroll, fromStrapActions) {
        var doubleTap by remember { mutableStateOf(RestTimerPrefs.strapDoubleTap(context)) }
        SettingsCard(null, stringResource(R.string.forge_tap_setting_note)) {
            ToggleRow(stringResource(R.string.forge_tap_setting), null, doubleTap) {
                doubleTap = it
                prefs.edit().putBoolean(RestTimerPrefs.STRAP_DOUBLE_TAP, it).apply()
            }
        }
    }
    val viewIds = listOf("focus", "list", "compact")
    val viewLabels = listOf(stringResource(R.string.forge_wl_focus_short), stringResource(R.string.forge_wl_list_short),
                            stringResource(R.string.forge_wl_compact))
    val mediaIds = listOf("large", "small", "hidden")
    val mediaLabels = listOf(stringResource(R.string.forge_st_media_large), stringResource(R.string.forge_st_media_small),
                             stringResource(R.string.forge_st_media_hidden))
    var detail by remember { mutableStateOf<com.noop.core.CoreWorkoutDetail.Page?>(null) }
    LaunchedEffect(Unit) {
        detail = core(context) { com.noop.core.CoreWorkoutDetail.page(prefs.getString(com.noop.core.CoreWorkoutDetail.KEY, null), null) }
    }
    detail?.let { d ->
        val current = d.levels.firstOrNull { it.key == d.level } ?: d.levels.last()
        SettingsCard(null, d.levels.joinToString("\n") { it.title + ": " + it.line }) {
            SettingRow(d.menu) {
                MenuPicker(current.title, d.levels.indices.toList(), label = { d.levels[it].title }) { i ->
                    prefs.edit().putString(com.noop.core.CoreWorkoutDetail.KEY, d.levels[i].key).apply()
                    detail = d.copy(level = d.levels[i].key)
                }
            }
        }
    }
    SettingsCard(stringResource(R.string.forge_st_during), null) {
        SettingRow(stringResource(R.string.forge_wl_view)) {
            MenuPicker(viewLabels[viewIds.indexOf(workoutView).coerceAtLeast(0)], viewLabels.indices.toList(), label = { viewLabels[it] }) { i ->
                workoutView = viewIds[i]
                prefs.edit().putString(WORKOUT_LAYOUT, workoutView).apply()
            }
        }
        RowDivider()
        SettingRow(stringResource(R.string.forge_st_media)) {
            MenuPicker(mediaLabels[mediaIds.indexOf(media).coerceAtLeast(0)], mediaLabels.indices.toList(), label = { mediaLabels[it] }) { i ->
                media = mediaIds[i]
                prefs.edit().putString("training.mediaPresentation", media).apply()
            }
        }
        RowDivider()
        LinkRow(stringResource(R.string.forge_st_manage_media), null, onClick = onOpenMedia)
        RowDivider()
        LinkRow(stringResource(R.string.fsp1_equipment_title), null, onClick = onOpenEquipment)
        RowDivider()
        LinkRow(stringResource(R.string.strength_owned_weights), null) { onOpenStrength(ForgeSettingsSub.OwnedWeights) }
    }
    SettingsCard(null, stringResource(R.string.forge_st_keep_screen_note)) {
        ToggleRow(stringResource(R.string.forge_st_keep_screen), null, keepOn) {
            keepOn = it; prefs.edit().putBoolean(RestTimerPrefs.KEEP_SCREEN_ON, it).apply()
        }
    }
    Text(stringResource(R.string.forge_st_units_note), style = Forge.type.footnote, color = Forge.colors.textSecondary,
         modifier = Modifier.padding(horizontal = ForgeMetrics.space4))
    SettingsCard(stringResource(R.string.forge_st_guided), stringResource(R.string.forge_st_guided_blurb)) {
        // Live Sessions (beta): the start button on Today, in the coach and in More (iOS "Guided training").
        ToggleRow(stringResource(R.string.fsp1_guided_switch), stringResource(R.string.fsp1_guided_note), guidedTraining) { on ->
            guidedTraining = on
            com.noop.ui.LiveSessionPrefs.setEnabled(context, on)
        }
        RowDivider()
        ToggleRow(stringResource(R.string.forge_st_suggestions), stringResource(R.string.forge_st_suggestions_note),
                  suggestions) { on ->
            suggestions = on
            NoopPrefs.setAutoDetectWorkouts(context, on)
            scope.launch(Dispatchers.IO) { ActivitySuggestionState.reload(context) }
        }
        RowDivider()
        // The donation page, reached from the sport settings because that is where the ticks apply. Named for what
        // it does for the wearer, not for the data it moves.
        LinkRow(stringResource(R.string.fsp1_help_teach), stringResource(R.string.fsp1_help_teach_note), onClick = onOpenDonation)
        if (suggestions) {
            // Activity detection's own choices (decision 2026-10-31); a WHOOP 4.0 counts no steps.
            // Off the main thread: it asks the core's registry (`runBlocking`), which waits behind the core's work.
            val noSteps by androidx.compose.runtime.produceState(false) {
                value = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { activeStrapCountsNoSteps(context) }
            }
            RowDivider()
            ToggleRow(stringResource(R.string.forge_st_detect_walks),
                      if (noSteps) stringResource(R.string.forge_st_no_steps) else null,
                      walks && !noSteps) { on ->
                if (!noSteps) {
                    walks = on
                    activityPrefs.edit().putBoolean(com.noop.core.CoreActivity.KEY_WALKS, on).apply()
                }
            }
            RowDivider()
            val levelIds = listOf("more", "balanced", "onlyClear")
            val levelLabels = listOf(stringResource(R.string.forge_st_level_more),
                stringResource(R.string.forge_st_level_balanced), stringResource(R.string.forge_st_level_clear))
            SettingRow(stringResource(R.string.forge_st_ask_level)) {
                MenuPicker(levelLabels[levelIds.indexOf(level).coerceAtLeast(0)], levelLabels.indices.toList(), label = { levelLabels[it] }) { i ->
                    level = levelIds[i]
                    activityPrefs.edit().putString(com.noop.core.CoreActivity.KEY_LEVEL, level).apply()
                }
            }
            RowDivider()
            ToggleRow(stringResource(R.string.forge_st_notify), stringResource(R.string.forge_st_notify_note), notify) { on ->
                notify = on
                activityPrefs.edit().putBoolean(com.noop.core.CoreActivity.KEY_NOTIFY, on).apply()
            }
            if (notify) WristChannelShortcut(ActivitySuggestionNotifier.CHANNEL_ID)
        }
    }
}

/**
 * The training steps Settings sets and the plan builder and the timers read: the step of a weight button (kilograms and
 * pounds each keep their own, as on Apple, both stored in kilograms) and the rest after a rest-pause set. Plain
 * preferences, since no core call reads them.
 */
internal object TrainingStepPrefs {
    const val WEIGHT_STEP_KG = "training.weightIncrementKg"
    const val WEIGHT_STEP_LB = "training.weightIncrementLbKg"
    const val REST_PAUSE = "training.restPauseSeconds"
    private const val DEFAULT_REST_PAUSE = 20

    /** The steps offered for kilograms, and for pounds (1, 2.5, 5 and 10 lb) in kilograms. */
    val kilogramChoices = listOf(0.5, 1.0, 1.25, 2.0, 2.5, 5.0)
    val poundChoicesKg = listOf(1.0, 2.5, 5.0, 10.0).map { it / com.noop.ui.UnitFormatter.POUNDS_PER_KILOGRAM }

    /**
     * Whether lifts are in pounds: Training's own choice, else the app's unit system (iOS `resolveWeightUnit`, the
     * rule `strengthUnits()` follows). An imperial phone with no Training choice is a pound gym.
     */
    fun pounds(context: Context): Boolean = when (NoopPrefs.of(context).getString(CorePrefs.WEIGHT_UNIT, null)) {
        "pounds" -> true
        "kilograms" -> false
        else -> com.noop.ui.UnitPrefs.system(context) == com.noop.ui.UnitSystem.IMPERIAL
    }

    /** The step in force for the weight unit in force, in kilograms: 2.5 kg, or 5 lb, until one is picked. */
    fun weightIncrementKg(context: Context, pounds: Boolean = TrainingStepPrefs.pounds(context)): Double =
        storedStepKg(context, pounds) ?: if (pounds) 5.0 / com.noop.ui.UnitFormatter.POUNDS_PER_KILOGRAM else 2.5

    /** The step stored for one unit, in kilograms, or null while none was picked. */
    fun storedStepKg(context: Context, pounds: Boolean): Double? =
        NoopPrefs.of(context).getString(if (pounds) WEIGHT_STEP_LB else WEIGHT_STEP_KG, null)?.toDoubleOrNull()?.takeIf { it > 0 }

    /**
     * What the core needs to resolve a set's weight step by the iPhone's rule (`training.coach.afterSet`), as stored:
     * Training's unit choice and the app's unit system, the step and the plate calculator's plates kept per unit. The
     * core picks the unit and the defaults; Kotlin only reads.
     */
    fun coreArgs(context: Context): org.json.JSONObject {
        val prefs = NoopPrefs.of(context)
        val system = if (com.noop.ui.UnitPrefs.system(context) == com.noop.ui.UnitSystem.IMPERIAL) "imperial" else "metric"
        return org.json.JSONObject().apply {
            prefs.getString(CorePrefs.WEIGHT_UNIT, null)?.let { put("unit", it) }
            put("system", system)
            storedStepKg(context, pounds = false)?.let { put("stepKg", it) }
            storedStepKg(context, pounds = true)?.let { put("stepLbKg", it) }
            prefs.getString(PLATES_KG, null)?.let { put("platesKg", it) }
            prefs.getString(PLATES_LB, null)?.let { put("platesLbKg", it) }
        }
    }

    /**
     * The same for the core to keep (`training.round.settings`), with the training places. Every key is named, so one the
     * wearer cleared here is cleared there; an older copy in the core cannot outlive it.
     */
    fun roundArgs(context: Context): org.json.JSONObject = coreArgs(context).apply {
        listOf("unit", "stepKg", "stepLbKg", "platesKg", "platesLbKg").forEach { if (!has(it)) put(it, org.json.JSONObject.NULL) }
        put("profiles", NoopPrefs.of(context).getString(EQUIPMENT_PROFILES, null) ?: org.json.JSONObject.NULL)
    }

    /** Where "Available equipment" keeps the places and today's one. */
    const val EQUIPMENT_PROFILES = "training.equipmentProfiles"

    /** The plate calculator's plates per unit (`ForgePlateCalculator`, iOS `platePairsKey`), in kilograms. */
    private const val PLATES_KG = "training.plateCalculator.available"
    private const val PLATES_LB = "training.plateCalculator.availableLbKg"

    fun setWeightIncrementKg(context: Context, kilograms: Double, pounds: Boolean) {
        NoopPrefs.of(context).edit().putString(if (pounds) WEIGHT_STEP_LB else WEIGHT_STEP_KG, kilograms.toString()).apply()
    }

    fun restPauseSeconds(context: Context): Int =
        NoopPrefs.of(context).getInt(REST_PAUSE, DEFAULT_REST_PAUSE).takeIf { it > 0 } ?: DEFAULT_REST_PAUSE

    fun setRestPauseSeconds(context: Context, seconds: Int) {
        NoopPrefs.of(context).edit().putInt(REST_PAUSE, seconds.coerceIn(5, 60)).apply()
    }

    /** A step as the picker shows it: the figure in the unit's own numbers, half a pound at the finest ("2.5 kg", "5 lb"). */
    fun label(kilograms: Double, system: com.noop.ui.UnitSystem): String {
        val shown = if (system == com.noop.ui.UnitSystem.IMPERIAL) com.noop.ui.UnitFormatter.kgToPounds(kilograms) else kilograms
        val format = java.text.NumberFormat.getNumberInstance(Locale.getDefault()).apply {
            maximumFractionDigits = if (system == com.noop.ui.UnitSystem.IMPERIAL) 1 else 2
        }
        return "${format.format(shown)} ${com.noop.ui.UnitFormatter.massUnit(system)}"
    }
}
