package com.noop.ui.forge

import android.text.format.DateUtils
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CloudDownload
import androidx.compose.material.icons.rounded.CloudUpload
import androidx.compose.material.icons.rounded.Event
import androidx.compose.material.icons.rounded.Link
import androidx.compose.material.icons.rounded.LinkOff
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.CoreIntervalsICU
import com.noop.data.WorkoutRow
import com.noop.ui.IntervalsICUAutoScheduler
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

/**
 * The intervals.icu page (docs/fork/intervals-icu/PLAN.md), Android's side of the iPhone page: the connection, the
 * four directions with their switch and mode, the wellness preview, the plan of the next two weeks, what was sent and
 * the footer. Everything shown comes from the shared core through [CoreIntervalsICU]; this file only draws it and
 * words the core's keys.
 */
@Composable
internal fun ForgeIntervalsICUPage(onBack: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var snapshot by remember { mutableStateOf<CoreIntervalsICU.Snapshot?>(null) }
    var revision by remember { mutableIntStateOf(0) }
    var previewOpen by rememberSaveable { mutableStateOf(false) }
    var planOutOpen by rememberSaveable { mutableStateOf(false) }
    var confirmDisconnect by remember { mutableStateOf(false) }
    var athleteDraft by rememberSaveable { mutableStateOf("") }
    var keyDraft by remember { mutableStateOf("") }
    // Which action is running (a direction, "connect", "disconnect"), and the last answer per action.
    var busy by remember { mutableStateOf<String?>(null) }
    var connectError by remember { mutableStateOf<String?>(null) }
    var results by remember { mutableStateOf<Map<String, CoreIntervalsICU.RunResult>>(emptyMap()) }

    LaunchedEffect(revision) { snapshot = CoreIntervalsICU.snapshot(context) }

    fun changed(settings: CoreIntervalsICU.Settings?) {
        if (settings != null) snapshot = snapshot?.copy(settings = settings)
        scope.launch(kotlinx.coroutines.Dispatchers.IO) { runCatching { IntervalsICUAutoScheduler.reschedule(context) } }
    }

    if (previewOpen) {
        IntervalsICUPreviewPage(onClose = { previewOpen = false; revision++ })
        return
    }
    if (planOutOpen) {
        IntervalsICUPlanOutPreviewPage(onClose = { planOutOpen = false; revision++ })
        return
    }
    SettingsColumn {
        PageTitle(stringResource(R.string.icu_title), onBack)
        // The page's own picture above the connection. Decorative only.
        ForgePagePhoto(R.drawable.intervals_hero)
        Text(stringResource(R.string.icu_intro), style = Forge.type.subhead, color = Forge.colors.textSecondary,
             modifier = Modifier.padding(horizontal = ForgeMetrics.space1))
        val s = snapshot
        if (s == null) {
            LinearProgressIndicator(Modifier.fillMaxWidth())
            return@SettingsColumn
        }

        // 1. Connection
        SettingsCard(title = stringResource(R.string.icu_connection_section),
                     blurb = if (s.connected) null else stringResource(R.string.icu_key_hint)) {
            if (!s.connected) {
                OutlinedTextField(athleteDraft, onValueChange = { if (it.length <= 64) athleteDraft = it },
                    label = { Text(stringResource(R.string.icu_athlete_id)) }, enabled = busy == null, singleLine = true,
                    modifier = Modifier.fillMaxWidth().padding(vertical = ForgeMetrics.space1), colors = forgeFieldColors())
                OutlinedTextField(keyDraft, onValueChange = { if (it.length <= 4096) keyDraft = it },
                    label = { Text(stringResource(R.string.icu_api_key)) }, enabled = busy == null, singleLine = true,
                    visualTransformation = PasswordVisualTransformation(),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                    modifier = Modifier.fillMaxWidth().padding(vertical = ForgeMetrics.space1), colors = forgeFieldColors())
                BusyActionRow(Icons.Rounded.Link,
                              stringResource(if (busy == "connect") R.string.icu_connecting else R.string.icu_connect),
                              running = busy == "connect") {
                    if (busy != null || athleteDraft.isBlank() || keyDraft.isBlank()) return@BusyActionRow
                    val athlete = athleteDraft
                    val key = keyDraft
                    scope.launch {
                        busy = "connect"; connectError = null
                        val error = CoreIntervalsICU.connect(context, athlete, key)
                        busy = null
                        if (error == null) {
                            keyDraft = ""
                            revision++
                            runCatching { IntervalsICUAutoScheduler.reschedule(context) }
                        } else connectError = error
                    }
                }
            } else {
                Text(s.athleteName?.let { stringResource(R.string.icu_connected_as, it) } ?: stringResource(R.string.icu_connected),
                     style = Forge.type.body, color = Forge.colors.text,
                     modifier = Modifier.padding(vertical = ForgeMetrics.space2))
                RowDivider()
                ActionRow(Icons.Rounded.LinkOff, stringResource(R.string.icu_disconnect), destructive = true) {
                    if (busy == null) confirmDisconnect = true
                }
            }
            connectError?.let { MarkedNote(icuErrorText(it), warning = true) }
        }

        if (s.connected) {
            val settings = s.settings
            // 2. Values up
            SettingsCard(title = stringResource(R.string.icu_wellness_section),
                         blurb = stringResource(R.string.icu_wellness_blurb)) {
                DirectionControls(CoreIntervalsICU.WELLNESS, settings, stringResource(R.string.icu_wellness_switch),
                                  stringResource(R.string.icu_mode_label), stringResource(R.string.icu_mode_morning),
                                  enabled = busy == null,
                                  onEnabled = { on -> scope.launch { changed(CoreIntervalsICU.setEnabled(context, CoreIntervalsICU.WELLNESS, on)) } },
                                  onAutomatic = { auto -> scope.launch { changed(CoreIntervalsICU.setAutomatic(context, CoreIntervalsICU.WELLNESS, auto)) } })
                if (settings.isEnabled(CoreIntervalsICU.WELLNESS)) {
                    RowDivider()
                    CoreIntervalsICU.FIELDS.forEach { field ->
                        ToggleRow(icuFieldLabel(field), null, settings.isOn(field), enabled = busy == null) { on ->
                            scope.launch { changed(CoreIntervalsICU.setField(context, field, on)) }
                        }
                    }
                    RowDivider()
                    ActionRow(Icons.Rounded.Visibility, stringResource(R.string.icu_preview_and_send)) {
                        if (busy == null) previewOpen = true
                    }
                }
                DirectionStatusLines(s.status[CoreIntervalsICU.WELLNESS], CoreIntervalsICU.WELLNESS in s.status.inbox,
                                     R.string.icu_last_sent, sends = true)
            }

            // 3. Workouts up
            SettingsCard(title = stringResource(R.string.icu_upload_section),
                         blurb = stringResource(R.string.icu_upload_note)) {
                DirectionControls(CoreIntervalsICU.UPLOAD, settings, stringResource(R.string.icu_upload_switch),
                                  stringResource(R.string.icu_mode_runs), stringResource(R.string.icu_mode_automatic),
                                  enabled = busy == null,
                                  onEnabled = { on -> scope.launch { changed(CoreIntervalsICU.setEnabled(context, CoreIntervalsICU.UPLOAD, on)) } },
                                  onAutomatic = { auto -> scope.launch { changed(CoreIntervalsICU.setAutomatic(context, CoreIntervalsICU.UPLOAD, auto)) } })
                val upload = s.status[CoreIntervalsICU.UPLOAD]
                if (upload.lastSuccessAt != null && upload.lastCount != null) {
                    Text(stringResource(R.string.icu_upload_result, upload.lastCount, upload.lastSkipped.values.sum()),
                         style = Forge.type.footnote, color = Forge.colors.textSecondary)
                }
                DirectionStatusLines(upload, CoreIntervalsICU.UPLOAD in s.status.inbox, R.string.icu_last_sent,
                                     sends = true)
            }

            // 4. Activities down
            SettingsCard(title = stringResource(R.string.icu_download_section),
                         blurb = stringResource(R.string.icu_strava_note)) {
                DirectionControls(CoreIntervalsICU.DOWNLOAD, settings, stringResource(R.string.icu_download_switch),
                                  stringResource(R.string.icu_mode_runs), stringResource(R.string.icu_mode_automatic),
                                  enabled = busy == null,
                                  onEnabled = { on -> scope.launch { changed(CoreIntervalsICU.setEnabled(context, CoreIntervalsICU.DOWNLOAD, on)) } },
                                  onAutomatic = { auto -> scope.launch { changed(CoreIntervalsICU.setAutomatic(context, CoreIntervalsICU.DOWNLOAD, auto)) } })
                if (settings.isEnabled(CoreIntervalsICU.DOWNLOAD)) {
                    RowDivider()
                    BusyActionRow(Icons.Rounded.CloudDownload, stringResource(R.string.icu_fetch_now),
                                  running = busy == CoreIntervalsICU.DOWNLOAD) {
                        if (busy != null) return@BusyActionRow
                        scope.launch {
                            busy = CoreIntervalsICU.DOWNLOAD
                            val result = CoreIntervalsICU.run(context, CoreIntervalsICU.DOWNLOAD)
                            results = results + (CoreIntervalsICU.DOWNLOAD to result)
                            busy = null
                            revision++
                        }
                    }
                }
                val download = s.status[CoreIntervalsICU.DOWNLOAD]
                val ran = results[CoreIntervalsICU.DOWNLOAD]
                if (ran != null && ran.error == null) {
                    Text(stringResource(R.string.icu_download_result, ran.imported, ran.skipped),
                         style = Forge.type.footnote, color = Forge.colors.textSecondary)
                } else if (download.lastSuccessAt != null && download.lastCount != null) {
                    Text(stringResource(R.string.icu_download_result, download.lastCount, download.lastSkipped.values.sum()),
                         style = Forge.type.footnote, color = Forge.colors.textSecondary)
                }
                ran?.error?.let { MarkedNote(icuErrorText(it), warning = true) }
                DirectionStatusLines(download, CoreIntervalsICU.DOWNLOAD in s.status.inbox, R.string.icu_last_run)
            }

            // 5. Plan down
            SettingsCard(title = stringResource(R.string.icu_plan_section), blurb = null) {
                DirectionControls(CoreIntervalsICU.PLAN, settings, stringResource(R.string.icu_plan_switch),
                                  stringResource(R.string.icu_mode_runs), stringResource(R.string.icu_mode_automatic),
                                  enabled = busy == null,
                                  onEnabled = { on -> scope.launch { changed(CoreIntervalsICU.setEnabled(context, CoreIntervalsICU.PLAN, on)) } },
                                  onAutomatic = { auto -> scope.launch { changed(CoreIntervalsICU.setAutomatic(context, CoreIntervalsICU.PLAN, auto)) } })
                if (settings.isEnabled(CoreIntervalsICU.PLAN)) {
                    RowDivider()
                    BusyActionRow(Icons.Rounded.Event, stringResource(R.string.icu_fetch_plan),
                                  running = busy == CoreIntervalsICU.PLAN) {
                        if (busy != null) return@BusyActionRow
                        scope.launch {
                            busy = CoreIntervalsICU.PLAN
                            val result = CoreIntervalsICU.run(context, CoreIntervalsICU.PLAN)
                            results = results + (CoreIntervalsICU.PLAN to result)
                            busy = null
                            revision++
                        }
                    }
                    results[CoreIntervalsICU.PLAN]?.error?.let { MarkedNote(icuErrorText(it), warning = true) }
                    val items = s.plan?.items.orEmpty()
                    if (s.plan?.fetchedAt != null && items.isEmpty()) {
                        Text(stringResource(R.string.icu_plan_empty), style = Forge.type.footnote,
                             color = Forge.colors.textSecondary, modifier = Modifier.padding(vertical = ForgeMetrics.space1))
                    }
                    items.forEach { item ->
                        RowDivider()
                        PlanRow(item)
                    }
                }
                DirectionStatusLines(s.status[CoreIntervalsICU.PLAN], CoreIntervalsICU.PLAN in s.status.inbox,
                                     R.string.icu_last_run)
            }

            // 6. Planned sessions up
            IntervalsICUPlanOutSection(settings.sendsPlannedSessions, revision, enabled = busy == null,
                                       onPreview = { planOutOpen = true }) { revision++ }

            // 7. What was sent
            SettingsCard(title = stringResource(R.string.icu_ledger_section), blurb = null) {
                if (s.ledger.isEmpty()) {
                    Text(stringResource(R.string.icu_ledger_empty), style = Forge.type.body,
                         color = Forge.colors.textSecondary, modifier = Modifier.padding(vertical = ForgeMetrics.space2))
                }
                s.ledger.forEachIndexed { i, day ->
                    if (i > 0) RowDivider()
                    Column(Modifier.fillMaxWidth().padding(vertical = ForgeMetrics.space2),
                           verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(icuDayLabel(day.day), style = Forge.type.body, color = Forge.colors.text)
                        Text(day.fields.map { icuFieldLabel(it) }.joinToString(", "), style = Forge.type.footnote,
                             color = Forge.colors.textSecondary)
                    }
                }
            }
        }

        Text(stringResource(R.string.icu_footer), style = Forge.type.footnote, color = Forge.colors.textSecondary,
             modifier = Modifier.padding(horizontal = ForgeMetrics.space4, vertical = ForgeMetrics.space2))
    }

    if (confirmDisconnect) AlertDialog(
        onDismissRequest = { confirmDisconnect = false },
        title = { Text(stringResource(R.string.icu_disconnect_title)) },
        text = { Text(stringResource(R.string.icu_disconnect_body)) },
        confirmButton = {
            TextButton(onClick = {
                confirmDisconnect = false
                scope.launch {
                    busy = "disconnect"
                    CoreIntervalsICU.disconnect(context)
                    runCatching { IntervalsICUAutoScheduler.reschedule(context) }
                    busy = null
                    results = emptyMap(); connectError = null; athleteDraft = ""
                    revision++
                }
            }) { Text(stringResource(R.string.icu_disconnect), color = ForgeTokens.Color.systemRed.resolve()) }
        },
        dismissButton = { TextButton(onClick = { confirmDisconnect = false }) { Text(stringResource(R.string.forge_th_cancel)) } },
    )
}

/** A direction's switch and, while it is on, its mode: on button press or on its own. */
@Composable
private fun DirectionControls(direction: String, settings: CoreIntervalsICU.Settings, switchTitle: String,
                              modeTitle: String, automaticLabel: String, enabled: Boolean,
                              onEnabled: (Boolean) -> Unit, onAutomatic: (Boolean) -> Unit) {
    val on = settings.isEnabled(direction)
    ToggleRow(switchTitle, null, on, enabled = enabled, onChange = onEnabled)
    if (on) {
        Text(modeTitle, style = Forge.type.footnote, color = Forge.colors.textSecondary,
             modifier = Modifier.padding(top = ForgeMetrics.space1))
        ForgeSegmented(listOf(stringResource(R.string.icu_mode_button), automaticLabel),
                       if (settings.isAutomatic(direction)) 1 else 0,
                       Modifier.fillMaxWidth().padding(vertical = ForgeMetrics.space1)) { i ->
            if (enabled) onAutomatic(i == 1)
        }
    }
}

/**
 * When a direction last worked, its last error, and the three-day note once it keeps failing. A direction that
 * [sends] says when something last went ([lastRes] over `lastSentAt`) and, when a later run found nothing new,
 * "Last checked", as the iPhone does.
 */
@Composable
private fun DirectionStatusLines(status: CoreIntervalsICU.DirectionStatus, failingLong: Boolean, lastRes: Int,
                                 sends: Boolean = false) {
    val last = if (sends) status.lastSentAt else status.lastSuccessAt
    val checked = status.lastSuccessAt?.takeIf { sends && (last == null || it > last) }
    last?.let {
        Text(stringResource(lastRes, icuRelative(it)), style = Forge.type.footnote, color = Forge.colors.textSecondary,
             modifier = Modifier.padding(top = ForgeMetrics.space1))
    }
    checked?.let {
        Text(stringResource(R.string.icu_last_checked, icuRelative(it)), style = Forge.type.footnote,
             color = Forge.colors.textSecondary)
    }
    status.lastError?.let { MarkedNote(stringResource(R.string.icu_last_error, icuErrorText(it)), warning = true) }
    if (failingLong) MarkedNote(stringResource(R.string.icu_failing_days), warning = true)
}

/** An action row that shows a spinner while its action runs. */
@Composable
internal fun BusyActionRow(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, running: Boolean,
                          onClick: () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) { ActionRow(icon, title, onClick = onClick) }
        if (running) {
            Spacer(Modifier.width(ForgeMetrics.space2))
            CircularProgressIndicator(Modifier.size(18.dp), color = Forge.colors.textTertiary, strokeWidth = 2.dp)
        }
    }
}

/** One planned workout: day and name, the duration, and whether Forge can guide it (or why not). */
@Composable
private fun PlanRow(item: CoreIntervalsICU.PlanItem) {
    Column(Modifier.fillMaxWidth().padding(vertical = ForgeMetrics.space2), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(icuDayLabel(item.day), style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold),
                 color = Forge.colors.textSecondary, modifier = Modifier.weight(1f))
            item.plannedSeconds?.takeIf { it > 0 }?.let {
                Text(stringResource(R.string.icu_minutes, (it + 30) / 60), style = Forge.type.footnote,
                     color = Forge.colors.textSecondary)
            }
        }
        Text(item.name ?: item.sport ?: "", style = Forge.type.body, color = Forge.colors.text)
        Text(if (item.guided) stringResource(R.string.icu_plan_guided) else icuReasonText(item.reason),
             style = Forge.type.footnote, color = if (item.guided) Forge.colors.accent else Forge.colors.textSecondary)
    }
}

/**
 * The wellness preview: per day exactly the fields and values that will go, then "Send". The two most recent days by
 * default, the last seven on request.
 */
@Composable
private fun IntervalsICUPreviewPage(onClose: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var count by rememberSaveable { mutableIntStateOf(2) }
    var days by remember { mutableStateOf<List<CoreIntervalsICU.PreviewDay>?>(null) }
    var sending by remember { mutableStateOf(false) }
    var sent by remember { mutableStateOf<CoreIntervalsICU.WellnessResult?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(count) {
        days = null; sent = null; error = null
        days = CoreIntervalsICU.preview(context, count)
    }
    BackHandler { if (!sending) onClose() }
    SettingsColumn {
        PageTitle(stringResource(R.string.icu_preview_title), onBack = { if (!sending) onClose() })
        ForgeSegmented(listOf(stringResource(R.string.icu_preview_two_days), stringResource(R.string.icu_preview_last7)),
                       if (count == 7) 1 else 0, Modifier.fillMaxWidth()) { i ->
            if (!sending) count = if (i == 1) 7 else 2
        }
        val shown = days
        if (shown == null) {
            LinearProgressIndicator(Modifier.fillMaxWidth())
            return@SettingsColumn
        }
        val anything = shown.any { it.items.isNotEmpty() }
        if (!anything) {
            Text(stringResource(R.string.icu_preview_empty), style = Forge.type.body, color = Forge.colors.textSecondary,
                 modifier = Modifier.padding(horizontal = ForgeMetrics.space1))
        } else {
            shown.forEach { day ->
                SettingsCard(title = icuDayLabel(day.day), blurb = null) {
                    if (day.items.isEmpty()) {
                        Text(stringResource(R.string.icu_preview_nothing_day), style = Forge.type.body,
                             color = Forge.colors.textSecondary, modifier = Modifier.padding(vertical = ForgeMetrics.space2))
                    }
                    day.items.forEach { item ->
                        SettingRow(icuFieldLabel(item.key)) {
                            Text(item.value, style = Forge.type.body, color = Forge.colors.textSecondary)
                        }
                    }
                }
            }
            SettingsCard(title = null, blurb = null) {
                BusyActionRow(Icons.Rounded.CloudUpload,
                              stringResource(if (sending) R.string.icu_sending else R.string.icu_send), running = sending) {
                    if (sending) return@BusyActionRow
                    val list = shown.filter { it.items.isNotEmpty() }.map { it.day }
                    scope.launch {
                        sending = true; error = null; sent = null
                        val (result, failure) = CoreIntervalsICU.sendWellness(context, list)
                        sending = false
                        sent = result; error = failure
                    }
                }
                sent?.let { r ->
                    Text(if (r.sentDays > 0) pluralStringResource(R.plurals.icu_sent_days, r.sentDays, r.sentDays)
                         else stringResource(R.string.icu_already_sent),
                         style = Forge.type.footnote, color = Forge.colors.textSecondary,
                         modifier = Modifier.padding(vertical = ForgeMetrics.space1))
                }
                error?.let { MarkedNote(icuErrorText(it), warning = true) }
            }
        }
    }
}

/**
 * The workout page's "Send to intervals.icu" (shown while connected with uploads on): the button, "Sent on <date>"
 * once it went, or why it cannot go. Hidden for a workout the core does not offer at all.
 */
@Composable
fun IntervalsICUWorkoutAction(row: WorkoutRow) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var state by remember(row.startTs, row.sport, row.source) { mutableStateOf<CoreIntervalsICU.WorkoutState?>(null) }
    var sending by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(row.startTs, row.sport, row.source) {
        state = CoreIntervalsICU.workoutState(context, row)
    }
    val s = state ?: return
    val note: String? = when (s.state) {
        "sent" -> s.sentAt?.let { stringResource(R.string.icu_workout_sent_on, icuDate(it)) }
            ?: stringResource(R.string.icu_already_sent)
        "unavailable" -> icuRefusalText(s.reason)
        else -> null
    }
    if (s.state == "unavailable" && note == null) return
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
        if (s.state == "notSent") {
            Row(verticalAlignment = Alignment.CenterVertically) {
                TextButton(enabled = !sending, onClick = {
                    scope.launch {
                        sending = true; error = null
                        val outcome = CoreIntervalsICU.uploadWorkout(context, row)
                        sending = false
                        when {
                            outcome.error != null -> error = icuErrorKeyText(context, outcome.error)
                            outcome.outcome == "refused" -> state = CoreIntervalsICU.WorkoutState("unavailable", null, outcome.reason)
                            else -> state = CoreIntervalsICU.WorkoutState("sent", System.currentTimeMillis() / 1000, null)
                        }
                    }
                }) { Text(stringResource(R.string.icu_workout_send), color = com.noop.ui.Palette.accent) }
                if (sending) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
            }
        }
        note?.let { Text(it, style = com.noop.ui.NoopType.footnote, color = com.noop.ui.Palette.textSecondary) }
        error?.let { Text(it, style = com.noop.ui.NoopType.footnote, color = com.noop.ui.Palette.statusWarningForeground) }
    }
}

// MARK: wording of the core's keys

/** A wellness field by its wire name, in the app's own words; Recovery and Sleep use the Today rings' names. */
@Composable
internal fun icuFieldLabel(key: String): String = when (key) {
    "hrv" -> stringResource(R.string.icu_field_hrv)
    "restingHR" -> stringResource(R.string.icu_field_resting_hr)
    "sleepSecs" -> stringResource(R.string.icu_field_sleep_duration)
    "sleepScore" -> stringResource(R.string.forge_rest)
    "avgSleepingHR" -> stringResource(R.string.icu_field_sleeping_hr)
    "spO2" -> stringResource(R.string.icu_field_spo2)
    "respiration" -> stringResource(R.string.icu_field_respiration)
    "weight" -> stringResource(R.string.icu_field_weight)
    "steps" -> stringResource(R.string.icu_field_steps)
    "readiness" -> stringResource(R.string.icu_field_readiness, stringResource(R.string.forge_charge))
    "kcalConsumed" -> stringResource(R.string.icu_field_kcal_consumed)
    else -> key
}

private fun icuErrorRes(code: String): Int = when (code) {
    "unauthorized" -> R.string.icu_error_unauthorized
    "network", "cancelled" -> R.string.icu_error_network
    "rateLimited" -> R.string.icu_error_rate_limited
    "server" -> R.string.icu_error_server
    "notConnected" -> R.string.icu_error_not_connected
    "busy" -> R.string.icu_error_busy
    else -> R.string.icu_error_other
}

@Composable
internal fun icuErrorText(code: String): String = stringResource(icuErrorRes(code))

private fun icuErrorKeyText(context: android.content.Context, code: String): String = context.getString(icuErrorRes(code))

@Composable
private fun icuReasonText(reason: String?): String = stringResource(when (reason) {
    "powerTargets" -> R.string.icu_reason_power
    "paceTargets" -> R.string.icu_reason_pace
    "heartRateUnresolved" -> R.string.icu_reason_hr_unresolved
    "noHeartRateZones" -> R.string.icu_reason_no_zones
    "nestedRepeats", "repeatShape" -> R.string.icu_reason_shape
    "openEnded" -> R.string.icu_reason_open_ended
    "tooLong" -> R.string.icu_reason_too_long
    "sport" -> R.string.icu_reason_sport
    else -> R.string.icu_reason_unreadable
})

/** Why a workout cannot go, or null for a reason the page does not show (not found, uploads off). */
@Composable
private fun icuRefusalText(reason: String?): String? = when (reason) {
    "fromIntervals" -> stringResource(R.string.icu_refused_from_intervals)
    "noTimeWindow" -> stringResource(R.string.icu_refused_window)
    "noData" -> stringResource(R.string.icu_refused_no_data)
    else -> null
}

/** "Today", "Yesterday", or the date with its weekday, for a `yyyy-MM-dd` day key. */
@Composable
internal fun icuDayLabel(day: String): String {
    val date = runCatching { LocalDate.parse(day) }.getOrNull() ?: return day
    val today = LocalDate.now()
    return when (date) {
        today -> stringResource(R.string.icu_today)
        today.minusDays(1) -> stringResource(R.string.icu_yesterday)
        else -> date.format(DateTimeFormatter.ofPattern(
            android.text.format.DateFormat.getBestDateTimePattern(Locale.getDefault(), "EEEMMMd"), Locale.getDefault()))
    }
}

private fun icuDate(unixSeconds: Long): String =
    DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withZone(ZoneId.systemDefault())
        .format(Instant.ofEpochSecond(unixSeconds))

internal fun icuRelative(unixSeconds: Long): String =
    DateUtils.getRelativeTimeSpanString(unixSeconds * 1000, System.currentTimeMillis(), DateUtils.MINUTE_IN_MILLIS).toString()
