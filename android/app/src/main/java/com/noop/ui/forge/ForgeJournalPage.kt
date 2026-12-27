package com.noop.ui.forge

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.material.icons.rounded.Science
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import com.noop.R
import com.noop.core.CoreLearned
import com.noop.ui.AppViewModel
import com.noop.ui.JournalBookState
import com.noop.ui.JournalCard
import com.noop.ui.JournalDayCard
import com.noop.ui.NoopType
import com.noop.ui.Palette
import com.noop.ui.journalName
import com.noop.ui.journalToday
import com.noop.ui.rememberJournalBookState

// The journal as its own page on Android (journal plan 2026-12-07, section G), as iOS's ForgeJournalView: the day in
// the journal's cards over a backdrop of its own, then the way to what went together and the reminder.
// Analysis migration required: no.

@Composable
internal fun ForgeJournalPage(
    viewModel: AppViewModel,
    title: String,
    onBack: () -> Unit,
    onWhatWorks: () -> Unit,
    onExperiments: (() -> Unit)? = null,
    showNotifications: Boolean = false,
) {
    val journal = rememberJournalBookState()
    var offset by remember { mutableIntStateOf(0) }
    // #656: honour a day the Today journal widget deep-linked to, within the days the page can still edit.
    val pendingDay by viewModel.pendingJournalDayOffset.collectAsStateWithLifecycle()
    LaunchedEffect(pendingDay) {
        pendingDay?.let { offset = it.toInt().coerceIn(0, JournalBookState.DAYS_BACK); viewModel.requestJournalDay(null) }
    }
    // #860 item 4: re-stamp today's journal day on every resume, so a page left open overnight moves to the new day.
    var dayKey by remember { mutableStateOf(journalToday()) }
    val lifecycleOwner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        val observer = androidx.lifecycle.LifecycleEventObserver { _, event ->
            if (event == androidx.lifecycle.Lifecycle.Event.ON_RESUME) {
                val key = journalToday()
                if (key != dayKey) dayKey = key
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    // What works per behaviour (Forge rounds wave 2), worded by the core as on the iPhone; read again when the
    // journal's comparisons or its page change.
    val context = LocalContext.current
    // Opens on the lines it last read in this process (`ForgeTabCache`) and reads again behind them.
    var whatWorks by remember { mutableStateOf(ForgeTabCache.get<List<CoreLearned.WhatWorksLine>>("journal.whatWorks") ?: emptyList()) }
    var whatWorksRead by remember { mutableStateOf(whatWorks.isNotEmpty()) }
    LaunchedEffect(journal.effects, journal.progress, journal.page) {
        whatWorks = ForgeTabCache.put("journal.whatWorks", withContext(Dispatchers.IO) { CoreLearned.whatWorks(context) }) ?: emptyList()
        whatWorksRead = true
    }

    Box(Modifier.fillMaxSize()) {
        // A deep tint behind the page, cool at the top and fading into the canvas, so the cards rest on a colour of
        // the journal's own.
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(
            0f to Palette.metricCyan.copy(alpha = 0.16f), 0.45f to Palette.restColor.copy(alpha = 0.10f),
            0.85f to Color.Transparent)))
        val scroll = rememberScrollState()
        Column(Modifier.fillMaxSize().verticalScroll(scroll).padding(horizontal = 16.dp)
                .padding(bottom = 48.dp).widthIn(max = ForgeMetrics.maxContentWidth),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            PageTitle(title, onBack)
            // A journal nobody has written in yet (nothing answered this week, today or ever compared) opens on its
            // picture above the day to answer. Decorative only. The same rule as iOS's `ForgeJournalView.unwritten`.
            val unwritten = journal.week?.daysAnswered == 0 && journal.page?.answered == 0 && journal.effects.isEmpty()
            if (unwritten) ForgePagePhoto(R.drawable.empty_journal)
            JournalDayCard(journal, offset, onDayOffset = { offset = it }, dayAnchor = dayKey)
            JournalCard(Modifier.clip(RoundedCornerShape(22.dp)).clickable(onClick = onWhatWorks)) {
                WhatWentTogether(journal, whatWorks, whatWorksRead)
                WhatWorksLines(whatWorks)
            }
            SettingsShortcutTarget(scroll, showNotifications) { JournalNotificationsCard() }
            // The old journal page's experiments, effects and activity costs, now part of this one.
            onExperiments?.let { open ->
                JournalCard(Modifier.clip(RoundedCornerShape(22.dp)).clickable(onClick = open)) {
                    HealthLinkRow(Icons.Rounded.Science, MenuTopic.coach.symbol(),
                                  stringResource(R.string.f_journal_experiments), stringResource(R.string.f_journal_experiments_sub),
                                  open)
                }
            }
        }
        ForgeUndoBarHost(journal.undo, Modifier.align(Alignment.BottomCenter))
    }
}

/** The way to What works: a small drawn picture and one line on what the stored effects already say. */
@Composable
private fun WhatWentTogether(journal: JournalBookState, whatWorks: List<CoreLearned.WhatWorksLine>, read: Boolean) {
    val context = LocalContext.current
    val shown = journal.effects.filter { it.shown }.map { it.behaviourId }.toSet().size
    val next = journal.progress.firstOrNull()
    val line = when {
        // The lines below say each entry's state and count; the header then only says where the tap leads.
        whatWorks.isNotEmpty() -> context.getString(R.string.w2_what_works_header_sub)
        shown > 0 -> context.resources.getQuantityString(R.plurals.jb_entries_went_together, shown, shown)
        next != null -> listOf(journalName(journal, next.behaviourId),
            context.resources.getQuantityString(R.plurals.jb_more_days_first_look, next.daysNeeded, next.daysNeeded)).joinToString(": ")
        // "Fills in after a few days" is for a journal that was read and holds too little.
        !read -> null
        else -> context.getString(R.string.jb_fills_in)
    }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.size(44.dp).clip(RoundedCornerShape(12.dp)).background(Palette.surfaceInset), contentAlignment = Alignment.Center) {
            Box(Modifier.size(26.dp).offset(x = (-6).dp).clip(CircleShape).background(Palette.metricPurple.copy(alpha = 0.22f)))
            Box(Modifier.size(26.dp).offset(x = 6.dp).clip(CircleShape).background(Palette.chargeColor.copy(alpha = 0.28f)))
            Icon(Icons.Rounded.AutoAwesome, contentDescription = null, tint = Palette.textPrimary, modifier = Modifier.size(14.dp))
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(stringResource(if (whatWorks.isEmpty()) R.string.jb_what_went_together else R.string.forge_health_what_works),
                style = NoopType.body, fontWeight = FontWeight.SemiBold, color = Palette.textPrimary)
            if (line == null) ForgeLinesLoading(lines = 1, modifier = Modifier.padding(vertical = 4.dp))
            else Text(line, style = NoopType.footnote, color = Palette.textSecondary)
        }
        Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = Palette.textTertiary, modifier = Modifier.size(18.dp))
    }
}

/**
 * Per behaviour the wearer logs, as iOS `ForgeJournalView.whatWorksLines`: what went together, on how many days and
 * whether it holds up, or what is still missing for a statement. The same lines as the learned page's "What works".
 */
@Composable
private fun WhatWorksLines(lines: List<CoreLearned.WhatWorksLine>) {
    if (lines.isEmpty()) return
    Column(Modifier.padding(top = 4.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        lines.forEach { line ->
            Column(Modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(line.name, style = NoopType.subhead, fontWeight = FontWeight.SemiBold, color = Palette.textPrimary)
                Text(line.text, style = NoopType.subhead,
                     color = if (line.verdict == "tooFew") Palette.textTertiary else Palette.textSecondary)
                line.note?.let { Text(it, style = NoopType.footnote, color = Palette.textTertiary) }
            }
        }
        Text(stringResource(R.string.w2_what_works_footnote), style = NoopType.footnote, color = Palette.textTertiary)
    }
}
