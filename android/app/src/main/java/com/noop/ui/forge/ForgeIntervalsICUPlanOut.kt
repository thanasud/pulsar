package com.noop.ui.forge

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CloudUpload
import androidx.compose.material.icons.rounded.EventBusy
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.LinearProgressIndicator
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.CoreIntervalsICU
import com.noop.core.StudioText
import com.noop.ui.IntervalsICUAutoScheduler
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/*
 * "Send planned sessions" on the intervals.icu page, iOS `IntervalsICUPlanOutViews.swift`. Off by default; switching it
 * on opens the preview, and only the Send button there sends and leaves the switch on. The core decides what goes.
 *
 * Analysis migration required: no.
 */

/** [on] is the stored switch, [revision] rises when the page read its state again, [onChanged] asks it to. */
@Composable
internal fun IntervalsICUPlanOutSection(on: Boolean, revision: Int, enabled: Boolean, onPreview: () -> Unit,
                                        onChanged: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var status by remember { mutableStateOf(CoreIntervalsICU.DirectionStatus.EMPTY) }
    var left by remember { mutableIntStateOf(0) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var askToStop by remember { mutableStateOf(false) }
    LaunchedEffect(revision, on) {
        status = CoreIntervalsICU.planOutStatus(context)
        left = CoreIntervalsICU.calendarPreview(context).left
    }
    fun stop(takeOff: Boolean) {
        if (busy) return
        scope.launch {
            busy = true
            error = CoreIntervalsICU.stopSendingPlan(context, takeOff).error
            withContext(Dispatchers.IO) { runCatching { IntervalsICUAutoScheduler.reschedule(context) } }
            busy = false
            onChanged()
        }
    }
    val free = enabled && !busy
    SettingsCard(title = StudioText.t("Send planned sessions"),
                 blurb = StudioText.t("Your plan's next 14 days on your intervals.icu calendar.")) {
        ToggleRow(StudioText.t("Send planned sessions"), StudioText.t("New, please test"), on, enabled = free) { wanted ->
            when {
                wanted -> onPreview()
                left > 0 -> askToStop = true
                else -> stop(takeOff = false)
            }
        }
        if (on) {
            RowDivider()
            ActionRow(Icons.Rounded.Visibility, stringResource(R.string.icu_preview_and_send)) { if (free) onPreview() }
        } else if (left > 0) {
            RowDivider()
            BusyActionRow(Icons.Rounded.EventBusy,
                          StudioText.t(if (busy) "Taking them off…" else "Take sent sessions off the calendar"),
                          running = busy) { if (free) stop(takeOff = true) }
        }
        val sentAt = status.lastSentAt
        sentAt?.let { StatusLine(stringResource(R.string.icu_last_sent, icuRelative(it))) }
        status.lastSuccessAt?.takeIf { sentAt == null || it > sentAt }?.let {
            StatusLine(stringResource(R.string.icu_last_checked, icuRelative(it)))
        }
        (error ?: status.lastError)?.let { MarkedNote(icuErrorText(it), warning = true) }
    }
    if (askToStop) {
        AlertDialog(onDismissRequest = { askToStop = false },
            title = { Text(StudioText.t("Stop sending planned sessions?")) },
            text = { Text(StudioText.t("Only sessions Forge sent are taken off, from today on.")) },
            confirmButton = {
                Column(horizontalAlignment = Alignment.End) {
                    TextButton(onClick = { askToStop = false; stop(takeOff = true) }) {
                        Text(StudioText.t("Stop and take them off"), color = ForgeTokens.Color.systemRed.resolve())
                    }
                    TextButton(onClick = { askToStop = false; stop(takeOff = false) }) {
                        Text(StudioText.t("Stop and leave them there"))
                    }
                }
            },
            dismissButton = { TextButton(onClick = { askToStop = false }) { Text(StudioText.t("Cancel")) } })
    }
}

@Composable
private fun StatusLine(text: String) {
    Text(text, style = Forge.type.footnote, color = Forge.colors.textSecondary,
         modifier = Modifier.padding(top = ForgeMetrics.space1))
}

/** Exactly what a send changes on the calendar, then "Send". */
@Composable
internal fun IntervalsICUPlanOutPreviewPage(onClose: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var preview by remember { mutableStateOf<CoreIntervalsICU.CalendarPreview?>(null) }
    var on by remember { mutableStateOf(false) }
    var sending by remember { mutableStateOf(false) }
    var sent by remember { mutableStateOf<Int?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(Unit) {
        on = CoreIntervalsICU.settings(context).sendsPlannedSessions
        val read = CoreIntervalsICU.calendarPreview(context)
        error = read.error
        preview = read
    }
    val close = { if (!sending) onClose() }
    BackHandler(onBack = close)
    SettingsColumn {
        PageTitle(stringResource(R.string.icu_preview_title), onBack = close)
        val shown = preview
        if (shown == null) {
            LinearProgressIndicator(Modifier.fillMaxWidth())
            return@SettingsColumn
        }
        val changes = shown.rows.isNotEmpty() || shown.removing > 0
        val note = when {
            shown.error != null -> null
            shown.empty -> "There is no planned session in the next 14 days. Follow a plan in Training first."
            !changes -> "Your calendar already shows your plan."
            else -> null
        }
        note?.let { Text(StudioText.t(it), style = Forge.type.body, color = Forge.colors.textSecondary) }
        if (shown.rows.isNotEmpty()) SettingsCard(title = null, blurb = null) {
            shown.rows.forEachIndexed { i, row ->
                if (i > 0) RowDivider()
                PlannedRow(row)
            }
        }
        if (shown.removing > 0) {
            Text(StudioText.t("No longer in your plan and taken off: %lld", shown.removing), style = Forge.type.footnote,
                 color = Forge.colors.textSecondary)
        }
        val done = sent
        if (done != null) {
            Text(StudioText.t("Sessions sent: %lld", done), style = Forge.type.headline, color = Forge.colors.text)
        } else if (shown.error == null && !shown.empty && (changes || !on)) {
            SettingsCard(title = null, blurb = null) {
                BusyActionRow(Icons.Rounded.CloudUpload,
                              stringResource(if (sending) R.string.icu_sending else R.string.icu_send), running = sending) {
                    if (sending) return@BusyActionRow
                    scope.launch {
                        sending = true; error = null
                        val result = CoreIntervalsICU.sendPlan(context)
                        withContext(Dispatchers.IO) { runCatching { IntervalsICUAutoScheduler.reschedule(context) } }
                        sending = false
                        if (result.error == null) sent = result.sent else error = result.error
                    }
                }
            }
            Text(StudioText.t("After that Forge keeps the calendar up to date. It changes only the sessions it sent itself."),
                 style = Forge.type.footnote, color = Forge.colors.textSecondary)
        }
        error?.let { MarkedNote(icuErrorText(it), warning = true) }
    }
}

@Composable
private fun PlannedRow(row: CoreIntervalsICU.PlannedRow) {
    Column(Modifier.fillMaxWidth().padding(vertical = ForgeMetrics.space2), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(icuDayLabel(row.day), style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold),
                 color = Forge.colors.textSecondary, modifier = Modifier.weight(1f))
            Text(stringResource(R.string.icu_minutes, row.minutes), style = Forge.type.footnote,
                 color = Forge.colors.textSecondary)
        }
        Text(row.name, style = Forge.type.body, color = Forge.colors.text)
        if (row.stepsMissing) {
            Text(StudioText.t("Goes without its steps, so a device cannot guide it."), style = Forge.type.footnote,
                 color = Forge.colors.textSecondary)
        }
    }
}
