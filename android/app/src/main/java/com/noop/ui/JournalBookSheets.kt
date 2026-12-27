package com.noop.ui

import androidx.compose.foundation.border
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.rounded.CallMerge
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.FormatQuote
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material.icons.rounded.RadioButtonUnchecked
import androidx.compose.material.icons.rounded.Remove
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.AlertDialog
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AddCircle
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.RemoveCircleOutline
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.CoreJournal
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// The journal's sheets on Android (journal plan 2026-12-07): one entry in detail with its intakes, the catalogue, an
// own entry, the tidy-up of imported wordings and the one-tap sets, as the iPhone's JournalSheets.
// Analysis migration required: no.

/** A sheet's frame: a title, Done, and the content scrolling under it. [onDone] runs before the sheet closes on
 *  Done, so an edit left open is kept rather than lost. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun JournalSheetFrame(title: String, onDismiss: () -> Unit, showsTitle: Boolean = true,
                               onDone: (suspend () -> Unit)? = null, content: @Composable () -> Unit) {
    val scope = rememberCoroutineScope()
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = Palette.surfaceBase) {
        Column(Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 20.dp).padding(bottom = 20.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(if (showsTitle) title else "", style = NoopType.headline, color = Palette.textPrimary, modifier = Modifier.weight(1f))
                TextButton(onClick = {
                    if (onDone != null) scope.launch { onDone(); onDismiss() } else onDismiss()
                }) { Text(stringResource(R.string.jb_done), color = Palette.accent, fontWeight = FontWeight.SemiBold) }
            }
            Column(Modifier.verticalScroll(rememberScrollState()).padding(top = 8.dp),
                verticalArrangement = Arrangement.spacedBy(20.dp)) { content() }
        }
    }
}

@Composable
private fun journalFieldColors() = OutlinedTextFieldDefaults.colors(
    focusedTextColor = Palette.textPrimary, unfocusedTextColor = Palette.textPrimary,
    cursorColor = Palette.accent, focusedBorderColor = Palette.accent, unfocusedBorderColor = Color.Transparent,
    focusedContainerColor = Palette.surfaceInset, unfocusedContainerColor = Palette.surfaceInset,
    focusedLabelColor = Palette.accent, unfocusedLabelColor = Palette.textTertiary,
)

@Composable
private fun JournalField(value: String, onValue: (String) -> Unit, label: String, modifier: Modifier = Modifier,
                         number: Boolean = false, singleLine: Boolean = true) {
    OutlinedTextField(value = value, onValueChange = onValue, label = { Text(label) }, singleLine = singleLine,
        keyboardOptions = if (number) KeyboardOptions(keyboardType = KeyboardType.Decimal) else KeyboardOptions.Default,
        colors = journalFieldColors(), shape = RoundedCornerShape(12.dp), modifier = modifier.fillMaxWidth())
}

@Composable
private fun JournalSwitchRow(title: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().clickable { onChange(!checked) }.padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, style = NoopType.subhead, color = Palette.textPrimary, modifier = Modifier.weight(1f))
        Switch(checked = checked, onCheckedChange = onChange,
            colors = SwitchDefaults.colors(checkedTrackColor = Palette.accent, checkedThumbColor = Palette.surfaceBase))
    }
}

/** The sheet's main action: a full-width accent capsule. */
@Composable
private fun JournalPrimaryButton(label: String, enabled: Boolean = true, onClick: () -> Unit) {
    Box(Modifier.fillMaxWidth().heightIn(min = 48.dp).clip(RoundedCornerShape(50))
            .background(if (enabled) Palette.accent else Palette.accent.copy(alpha = 0.35f))
            .clickable(enabled = enabled, onClick = onClick),
        contentAlignment = Alignment.Center) {
        Text(label, style = NoopType.headline, color = Palette.surfaceBase)
    }
}

/** A quieter full-width capsule on the inset fill. */
@Composable
private fun JournalQuietButton(label: String, icon: ImageVector? = null, color: Color = Palette.textPrimary, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).clip(RoundedCornerShape(50)).background(Palette.surfaceInset)
            .clickable(onClick = onClick),
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
        if (icon != null) { Icon(icon, contentDescription = null, tint = color, modifier = Modifier.size(18.dp)); Spacer(Modifier.width(6.dp)) }
        Text(label, style = NoopType.subhead, fontWeight = FontWeight.Medium, color = color)
    }
}

/** A grouped list on the card fill with hairlines between its rows. */
@Composable
private fun JournalList(padding: androidx.compose.ui.unit.Dp = 12.dp, content: @Composable () -> Unit) {
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(JournalShape.tileRadius)).background(Palette.surfaceRaised)
        .padding(horizontal = padding)) { content() }
}

/** A plain raised panel inside a sheet: no frame of its own, so it never sits as a card inside a card. */
@Composable
private fun JournalPanel(padding: androidx.compose.ui.unit.Dp = 16.dp, content: @Composable () -> Unit) {
    Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(JournalShape.tileRadius)).background(Palette.surfaceRaised)
        .padding(padding)) { content() }
}

@Composable
private fun JournalHairline(start: androidx.compose.ui.unit.Dp = 0.dp) =
    Box(Modifier.fillMaxWidth().padding(start = start).height(0.5.dp).background(Palette.hairline))

private fun amountText(value: Double?): String = value?.let(JournalFormat::number) ?: ""
private fun parseAmount(text: String): Double? = text.replace(',', '.').trim().toDoubleOrNull()

/**
 * The symbol of an entry on its section's menu-hue tile, as on the day page (the menu-colour rule of 2026-12-18,
 * [com.noop.ui.forge.ForgeMenuIcon]).
 */
@Composable
private fun EntryBadge(entry: CoreJournal.Entry?) {
    com.noop.ui.forge.ForgeMenuIcon(journalSymbol(entry?.symbol), JournalTint.menuSymbol(entry?.category))
}

// MARK: - Entry editor

/**
 * One entry for the shown day: yes or no, and each intake with its amount, time and minutes (a magnesium in the
 * morning and another at night are two), and below it the entry's last eight weeks, what it went with, the
 * wordings it was asked as, and merging.
 */
@Composable
internal fun JournalEntryEditor(state: JournalBookState, row: CoreJournal.Row, focus: JournalFocus = JournalFocus.Entry,
                                onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val entry = state.entries[row.id]
    val captures = entry?.captures ?: emptyList()
    val intakes = state.intakes[row.id] ?: emptyList()
    val capturesDetails = "amount" in captures || "time" in captures || "duration" in captures
    // A yes that is already there: the sheet lists its intakes instead of asking yes or no again.
    val hasIntakes = row.state == "answered" && row.answer == true && intakes.isNotEmpty() && capturesDetails
    val isToday = state.day == journalToday()
    val tint = JournalTint.category(entry?.category ?: "")

    var yes by remember { mutableStateOf(row.answer ?: true) }
    var amount by remember { mutableStateOf("") }
    var hasTime by remember { mutableStateOf(false) }
    var minute by remember { mutableStateOf(JournalBookState.minuteNow()) }
    var minutes by remember { mutableStateOf(0.0) }
    var selected by remember { mutableStateOf<JournalFocus?>(null) }
    var history by remember { mutableStateOf<List<CoreJournal.Day>>(emptyList()) }
    /** Something in the form changed since it was filled; Done then saves it like Save. */
    var dirty by remember { mutableStateOf(false) }
    var mergePicking by remember { mutableStateOf(false) }
    var mergeWith by remember { mutableStateOf<CoreJournal.Entry?>(null) }
    var releasing by remember { mutableStateOf<CoreJournal.AskedAs?>(null) }

    fun fill(a: Double?, m: Int?, d: Double?) {
        amount = amountText(a)
        if (m != null) { hasTime = true; minute = ((m % 1440) + 1440) % 1440 }
        else { hasTime = isToday; minute = JournalBookState.minuteNow() }
        minutes = d ?: 0.0
    }
    fun pick(target: JournalFocus) {
        selected = target
        when (target) {
            is JournalFocus.Intake -> intakes.firstOrNull { it.id == target.id }.let { fill(it?.amount, it?.minuteOfDay, it?.durationMinutes) }
            JournalFocus.New -> fill(intakes.lastOrNull { it.amount != null }?.amount, null, intakes.lastOrNull()?.durationMinutes)
            JournalFocus.Entry -> Unit
        }
        dirty = false
    }
    LaunchedEffect(row.id) {
        yes = row.answer ?: true
        when {
            focus != JournalFocus.Entry -> pick(focus)
            hasIntakes && intakes.size == 1 -> pick(JournalFocus.Intake(intakes[0].id))
            else -> fill(row.amount, row.minuteOfDay, row.durationMinutes)
        }
        dirty = false
        history = state.history(row.id)
    }
    val parsed = parseAmount(amount)
    val minuteOfDay = if (hasTime) minute else null
    val duration = minutes.takeIf { it > 0 }

    suspend fun saveIntake(target: JournalFocus) {
        when (target) {
            is JournalFocus.Intake -> state.updateIntakeNow(target.id, parsed, entry?.unit, minuteOfDay, duration)
            else -> state.addIntakeNow(row.id, parsed, entry?.unit, minuteOfDay, duration)
        }
    }
    suspend fun saveAnswer() {
        state.answerNow(row.id, yes, if (yes) parsed else null, entry?.unit, if (yes) minuteOfDay else null,
            if (yes) duration else null, if (row.state == "suggested") "edited" else "new")
    }
    /** Done keeps what the form holds when it was changed and not saved: the same write as Save. */
    suspend fun saveOpenEdit() {
        if (!dirty || state.page?.canEdit != true || entry?.isFeeling == true) return
        if (hasIntakes) selected?.takeIf { it != JournalFocus.Entry }?.let { saveIntake(it) } else saveAnswer()
    }
    val edited: () -> Unit = { dirty = true }

    JournalSheetFrame(entry?.name ?: row.id, onDismiss, showsTitle = false, onDone = { saveOpenEdit() }) {
        // The entry's symbol and name large, so the sheet says what it is about before anything else.
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(44.dp).clip(RoundedCornerShape(12.dp)).background(tint.copy(alpha = 0.18f)), contentAlignment = Alignment.Center) {
                Icon(journalSymbol(entry?.symbol), contentDescription = null, tint = tint, modifier = Modifier.size(22.dp))
            }
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(entry?.name ?: row.id, style = NoopType.title2, color = Palette.textPrimary)
                entry?.categoryName?.let { Text(it, style = NoopType.subhead, color = Palette.textSecondary) }
            }
        }
        if (state.page?.canEdit == true && entry?.isFeeling != true) {
            val details: @Composable () -> Unit = {
                if ("amount" in captures) {
                    AmountBlock(entry, tint, amount) { amount = it; edited() }
                }
                if (capturesDetails) {
                    TimeBlock(tint, hasTime, minute, onHasTime = { hasTime = it; edited() }, onMinute = { minute = it; edited() })
                }
                if ("duration" in captures) {
                    DurationBlock(tint, minutes) { minutes = it; edited() }
                }
            }
            if (hasIntakes) {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    JournalOverline(stringResource(R.string.jb_this_day))
                    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Palette.surfaceInset)) {
                        intakes.forEachIndexed { index, intake ->
                            if (index > 0) JournalHairline(16.dp)
                            val on = selected == JournalFocus.Intake(intake.id)
                            Row(Modifier.fillMaxWidth().background(if (on) tint.copy(alpha = 0.14f) else Color.Transparent)
                                    .clickable(enabled = intake.editable) { pick(JournalFocus.Intake(intake.id)) }
                                    .heightIn(min = 48.dp).padding(horizontal = 16.dp),
                                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                Text(intake.minuteOfDay?.let { JournalFormat.time(context, it) } ?: stringResource(R.string.jb_no_time),
                                    style = NoopType.body, fontWeight = FontWeight.SemiBold, modifier = Modifier.widthIn(min = 64.dp),
                                    color = if (intake.minuteOfDay == null) Palette.textTertiary else Palette.textPrimary)
                                val figures = journalIntakeFigures(context, intake, entry)
                                Text(figures ?: if ("amount" in captures) stringResource(R.string.jb_no_amount) else "",
                                    style = NoopType.body, color = if (figures == null) Palette.textTertiary else Palette.textSecondary,
                                    modifier = Modifier.weight(1f))
                                if (intake.editable) {
                                    Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = Palette.textTertiary, modifier = Modifier.size(16.dp))
                                } else {
                                    Text(stringResource(R.string.jb_from_your_data), style = NoopType.footnote, color = Palette.textTertiary)
                                }
                            }
                        }
                        JournalHairline(16.dp)
                        Row(Modifier.fillMaxWidth().background(if (selected == JournalFocus.New) tint.copy(alpha = 0.14f) else Color.Transparent)
                                .clickable { pick(JournalFocus.New) }.heightIn(min = 48.dp).padding(horizontal = 16.dp),
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            Icon(Icons.Rounded.AddCircle, contentDescription = null, tint = tint, modifier = Modifier.size(22.dp))
                            Text(stringResource(if ("duration" in captures) R.string.jb_another_time else R.string.jb_add_another),
                                style = NoopType.body, fontWeight = FontWeight.Medium, color = Palette.textPrimary)
                        }
                    }
                }
                val target = selected
                if (target != null && target != JournalFocus.Entry) {
                    details()
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        JournalPrimaryButton(stringResource(R.string.jb_save)) { scope.launch { saveIntake(target); onDismiss() } }
                        if (target is JournalFocus.Intake) {
                            Box(Modifier.fillMaxWidth().heightIn(min = 44.dp).clickable {
                                    // Through the shared undo bar (decision 7, 2026-12-17): the intake leaves at once.
                                    val label = listOfNotNull(entry?.name ?: row.id,
                                        intakes.firstOrNull { it.id == target.id }?.let { i ->
                                            i.amount?.let { JournalFormat.amount(it, entry?.unitName(it) ?: i.unit) } })
                                        .joinToString(", ")
                                    state.removeIntakeWithUndo(target.id, label)
                                    if ((state.intakes[row.id] ?: emptyList()).isEmpty()) onDismiss() else selected = null
                                }, contentAlignment = Alignment.Center) {
                                Text(stringResource(if (intakes.size > 1) R.string.jb_remove_this_one else R.string.jb_remove),
                                    style = NoopType.subhead, fontWeight = FontWeight.Medium, color = Palette.metricRose)
                            }
                        }
                    }
                }
                // The bar shows in the sheet while it stays open; closing it leaves the bar to the journal page below.
                com.noop.ui.forge.ForgeUndoBarHost(state.undo, commitsOnLeave = false)
            } else {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf(true, false).forEach { value ->
                        val on = yes == value
                        Row(Modifier.weight(1f).heightIn(min = 48.dp).clip(RoundedCornerShape(14.dp))
                                .background(when {
                                    !on -> Palette.surfaceInset
                                    value -> tint.copy(alpha = 0.24f)
                                    else -> Palette.textTertiary.copy(alpha = 0.22f)
                                })
                                .clickable { yes = value; edited() }.semantics { this.selected = on },
                            horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                            Icon(if (value) Icons.Rounded.Check else Icons.Rounded.Close, contentDescription = null,
                                tint = if (on) Palette.textPrimary else Palette.textSecondary, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(6.dp))
                            Text(stringResource(if (value) R.string.jb_yes else R.string.jb_no), style = NoopType.headline,
                                color = if (on) Palette.textPrimary else Palette.textSecondary)
                        }
                    }
                }
                if (yes) details()
                JournalPrimaryButton(stringResource(R.string.jb_save)) { scope.launch { saveAnswer(); onDismiss() } }
            }
        }

        // The last eight weeks as a calendar of dots.
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            JournalOverline(stringResource(R.string.jb_last_eight_weeks))
            JournalPanel(padding = 16.dp) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    val byDay = history.associateBy { it.day }
                    val days = (55 downTo 0).map { JournalBookState.day(it) }
                    days.chunked(7).forEach { week ->
                        Row {
                            week.forEach { day ->
                                val o = byDay[day]
                                val known = o?.answer != null || o?.scale != null
                                val label = listOf(day, when (o?.answer) {
                                    true -> context.getString(R.string.jb_yes); false -> context.getString(R.string.jb_no); null -> "-"
                                }).joinToString(": ")
                                Box(Modifier.weight(1f).height(20.dp).semantics { contentDescription = label }, contentAlignment = Alignment.Center) {
                                    Box(Modifier.size(if (known) 14.dp else 5.dp).clip(CircleShape).background(historyColor(o, tint)))
                                    if (day == days.last()) Box(Modifier.size(20.dp).border(1.5.dp, Palette.textSecondary, CircleShape))
                                }
                            }
                        }
                    }
                    val amounts = history.mapNotNull { it.amount }
                    if (amounts.isNotEmpty()) {
                        Text(stringResource(R.string.jb_average_with, JournalFormat.amount(amounts.average(), entry?.unitName)),
                            style = NoopType.footnote, color = Palette.textSecondary, modifier = Modifier.padding(top = 8.dp))
                    }
                }
            }
        }

        // What it went with.
        val rows = state.effects.filter { (it.behaviourId == row.id || it.behaviourId.startsWith(row.id + ".")) && it.shown }
        val progress = state.progress.firstOrNull { it.behaviourId == row.id }
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            JournalOverline(stringResource(R.string.jb_what_it_went_with))
            JournalPanel(padding = 16.dp) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    if (rows.isEmpty()) {
                        Text(progress?.let { JournalEffectText.progress(context, it, entry?.name ?: row.id) }
                            ?: stringResource(R.string.jb_nothing_yet), style = NoopType.subhead, color = Palette.textSecondary)
                    }
                    rows.forEach { r ->
                        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(JournalEffectText.line(context, r) { journalName(state, it) }, style = NoopType.subhead,
                                color = Palette.textPrimary)
                            Text(listOf(JournalEffectText.stage(context, r), context.resources.getQuantityString(R.plurals.jb_days_count, r.nWith + r.nWithout, r.nWith + r.nWithout))
                                    .joinToString(" · "),
                                style = NoopType.footnote, color = Palette.textTertiary)
                        }
                    }
                    Text(stringResource(R.string.jb_together_not_caused), style = NoopType.footnote, color = Palette.textTertiary)
                }
            }
        }

        // Asked as: every wording that counts here, each with Release.
        val asked = state.askedAs[row.id] ?: emptyList()
        if (asked.isNotEmpty()) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                JournalOverline(stringResource(R.string.jb_asked_as))
                JournalList {
                    asked.forEachIndexed { index, item ->
                        if (index > 0) JournalHairline()
                        JournalAskedAsLine(item, item.mergedFrom?.let { journalName(state, it) }) { releasing = item }
                    }
                }
            }
        }

        // Merging: what counts here already, and merging with another entry.
        if (entry != null && !entry.isFeeling && !entry.derived) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                (state.page?.entries ?: emptyList()).filter { it.mergedInto == entry.id }.forEach { other ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(stringResource(R.string.jb_counts_here, other.name), style = NoopType.footnote,
                            color = Palette.textSecondary, modifier = Modifier.weight(1f))
                        TextButton(onClick = { state.split(other.id) }) {
                            Text(stringResource(R.string.jb_separate), color = Palette.accent, fontWeight = FontWeight.Medium)
                        }
                    }
                }
                JournalQuietButton(stringResource(R.string.jb_merge_with), Icons.Rounded.CallMerge) { mergePicking = true }
            }
        }
    }

    if (mergePicking) {
        JournalEntryPicker((state.page?.entries ?: emptyList()).filter {
            it.id != row.id && !it.isFeeling && !it.derived && it.mergedInto == null
        }, onPick = { id, _ -> mergeWith = state.entries[id] }, onDismiss = { mergePicking = false })
    }
    mergeWith?.let { other ->
        AlertDialog(onDismissRequest = { mergeWith = null },
            title = { Text(stringResource(R.string.jb_which_stays)) },
            text = { Text(stringResource(R.string.jb_merge_message)) },
            confirmButton = {
                Column(horizontalAlignment = Alignment.End) {
                    TextButton(onClick = { mergeWith = null; state.merge(other.id, row.id) }) {
                        Text(stringResource(R.string.jb_keep_named, entry?.name ?: row.id), color = Palette.accent)
                    }
                    TextButton(onClick = { mergeWith = null; state.merge(row.id, other.id); onDismiss() }) {
                        Text(stringResource(R.string.jb_keep_named, other.name), color = Palette.accent)
                    }
                    TextButton(onClick = { mergeWith = null }) { Text(stringResource(R.string.jb_cancel), color = Palette.textSecondary) }
                }
            },
            containerColor = Palette.surfaceRaised)
    }
    releasing?.let { item -> ReleaseDialog(item, here = true, onRelease = { state.release(item.wording) }) { releasing = null } }
}

/** "Release this question?": its answers go back to Tidy up; nothing is deleted. */
@Composable
private fun ReleaseDialog(item: CoreJournal.AskedAs, here: Boolean, onRelease: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.jb_release_title)) },
        text = {
            Text(androidx.compose.ui.res.pluralStringResource(
                if (here) R.plurals.jb_release_message_here else R.plurals.jb_release_message_there, item.answers, item.answers))
        },
        confirmButton = { TextButton(onClick = { onDismiss(); onRelease() }) { Text(stringResource(R.string.jb_release), color = Palette.accent) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.jb_cancel), color = Palette.textSecondary) } },
        containerColor = Palette.surfaceRaised)
}

/** The step the plus and minus buttons take, in the entry's own unit. */
private fun amountStep(unit: String?): Double = when (unit) {
    "mg" -> 10.0
    "ug" -> 25.0
    "iu" -> 500.0
    "ml" -> 50.0
    else -> 1.0
}

@Composable
private fun RoundButton(icon: ImageVector, label: String, tint: Color, onClick: () -> Unit) {
    Box(Modifier.size(48.dp).clip(CircleShape).background(tint.copy(alpha = 0.18f)).clickable(onClick = onClick)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(22.dp))
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun AmountBlock(entry: CoreJournal.Entry?, tint: Color, amount: String, onAmount: (String) -> Unit) {
    val step = amountStep(entry?.unit)
    val value = parseAmount(amount)
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        JournalOverline(stringResource(R.string.jb_amount))
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            RoundButton(Icons.Rounded.Remove, stringResource(R.string.jb_less), tint) {
                onAmount(amountText((( value ?: 0.0) - step).coerceAtLeast(0.0)))
            }
            Row(Modifier.weight(1f).heightIn(min = 56.dp).clip(RoundedCornerShape(14.dp)).background(Palette.surfaceInset),
                horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                BasicTextField(amount, onAmount, singleLine = true,
                    textStyle = NoopType.title1.copy(fontWeight = FontWeight.Light, color = Palette.textPrimary,
                        textAlign = androidx.compose.ui.text.style.TextAlign.Center),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
                    cursorBrush = androidx.compose.ui.graphics.SolidColor(Palette.accent),
                    modifier = Modifier.widthIn(min = 40.dp, max = 140.dp),
                    decorationBox = { inner ->
                        Box(contentAlignment = Alignment.Center) {
                            if (amount.isEmpty()) Text("0", style = NoopType.title1.copy(fontWeight = FontWeight.Light), color = Palette.textTertiary)
                            inner()
                        }
                    })
                entry?.unitName(value ?: 0.0)?.let {
                    Spacer(Modifier.width(6.dp))
                    Text(it, style = NoopType.headline, color = Palette.textSecondary)
                }
            }
            RoundButton(Icons.Rounded.Add, stringResource(R.string.jb_more), tint) { onAmount(amountText((value ?: 0.0) + step)) }
        }
        val presets = entry?.presets ?: emptyList()
        if (presets.isNotEmpty()) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                presets.forEach { preset ->
                    val on = value == preset.amount
                    Column(Modifier.clip(RoundedCornerShape(16.dp)).background(if (on) tint.copy(alpha = 0.24f) else Palette.surfaceInset)
                            .clickable { onAmount(amountText(preset.amount)) }.heightIn(min = 48.dp)
                            .padding(horizontal = 14.dp, vertical = 10.dp).semantics { this.selected = on },
                        verticalArrangement = Arrangement.spacedBy(1.dp)) {
                        // A plain dose (200 mg) has no name of its own: the amount is the whole label.
                        if (preset.name.isNotEmpty()) {
                            Text(preset.name, style = NoopType.subhead, fontWeight = FontWeight.SemiBold, color = Palette.textPrimary)
                        }
                        Text(JournalFormat.amount(preset.amount, entry?.unitName(preset.amount)),
                            style = if (preset.name.isEmpty()) NoopType.subhead else NoopType.footnote,
                            fontWeight = if (preset.name.isEmpty()) FontWeight.SemiBold else FontWeight.Normal,
                            color = if (preset.name.isEmpty()) Palette.textPrimary else Palette.textSecondary)
                    }
                }
            }
        }
    }
}

/** One line: the label, the time when there is one, and the switch that says whether there is. */
@Composable
private fun TimeBlock(tint: Color, hasTime: Boolean, minute: Int, onHasTime: (Boolean) -> Unit, onMinute: (Int) -> Unit) {
    val label = stringResource(R.string.jb_time)
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        JournalOverline(label, modifier = Modifier.weight(1f))
        if (hasTime) TimeChip(minute, label, onPicked = onMinute)
        Switch(checked = hasTime, onCheckedChange = onHasTime,
            colors = SwitchDefaults.colors(checkedTrackColor = tint, checkedThumbColor = Palette.surfaceBase))
    }
}

@Composable
private fun DurationBlock(tint: Color, minutes: Double, onMinutes: (Double) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        JournalOverline(stringResource(R.string.jb_duration))
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            RoundButton(Icons.Rounded.Remove, stringResource(R.string.jb_less), tint) { onMinutes((minutes - 5).coerceAtLeast(0.0)) }
            Box(Modifier.weight(1f).heightIn(min = 56.dp).clip(RoundedCornerShape(14.dp)).background(Palette.surfaceInset),
                contentAlignment = Alignment.Center) {
                Text(androidx.compose.ui.res.pluralStringResource(R.plurals.jb_minutes_long, minutes.toInt(), minutes.toInt()),
                    style = NoopType.title2.copy(fontWeight = FontWeight.Light), color = Palette.textPrimary)
            }
            RoundButton(Icons.Rounded.Add, stringResource(R.string.jb_more), tint) { onMinutes((minutes + 5).coerceAtMost(600.0)) }
        }
    }
}

/** Days with it in the entry's own colour, days without it faint, unknown days as a small dot. */
private fun historyColor(o: CoreJournal.Day?, tint: Color): Color {
    o?.scale?.let { return tint.copy(alpha = (0.2f + it * 0.15f).coerceAtMost(1f)) }
    return when (o?.answer) {
        true -> tint
        false -> tint.copy(alpha = 0.22f)
        null -> Palette.textTertiary.copy(alpha = 0.35f)
    }
}

// MARK: - Asked as

/** One wording an entry was asked as: who put it there, how often it was answered, and Release. */
@Composable
private fun JournalAskedAsLine(item: CoreJournal.AskedAs, mergedName: String?, release: () -> Unit) {
    val context = LocalContext.current
    val origin = context.getString(when (item.origin) {
        "table" -> R.string.jb_origin_table
        "name" -> R.string.jb_origin_name
        "user" -> R.string.jb_origin_user
        "coach" -> R.string.jb_origin_coach
        else -> R.string.jb_origin_adopted
    })
    Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(item.wording, style = NoopType.subhead, color = Palette.textPrimary)
            Text(listOfNotNull(origin, context.resources.getQuantityString(R.plurals.jb_answers_count, item.answers, item.answers),
                    mergedName?.let { context.getString(R.string.jb_via, it) }).joinToString(" · "),
                style = NoopType.footnote, color = Palette.textTertiary)
        }
        TextButton(onClick = release) { Text(stringResource(R.string.jb_release), color = Palette.accent, fontWeight = FontWeight.Medium) }
    }
}

/** Every question wording and the entry it counts for, for "What to ask". */
@Composable
internal fun JournalWordingsSheet(state: JournalBookState, onDismiss: () -> Unit) {
    var releasing by remember { mutableStateOf<CoreJournal.AskedAs?>(null) }
    JournalSheetFrame(stringResource(R.string.jb_question_wordings), onDismiss) {
        Text(stringResource(R.string.jb_wordings_lead), style = NoopType.footnote, color = Palette.textSecondary)
        state.askedAs.keys.sortedBy { journalName(state, it).lowercase() }.forEach { id ->
            val entry = state.entries[id]
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                JournalOverline(entry?.name ?: id, entry?.symbol?.let(::journalSymbol))
                JournalList {
                    (state.askedAs[id] ?: emptyList()).forEachIndexed { index, item ->
                        if (index > 0) JournalHairline()
                        JournalAskedAsLine(item, item.mergedFrom?.let { journalName(state, it) }) { releasing = item }
                    }
                }
            }
        }
    }
    releasing?.let { item -> ReleaseDialog(item, here = false, onRelease = { state.release(item.wording) }) { releasing = null } }
}

// MARK: - Catalogue

/** "What should I ask?": every entry by category, searchable, each with its switch and its options. Opened from a
 *  hint it can show only the entries new in the catalogue, or the asked ones that tell least, first. */
@Composable
internal fun JournalCatalogSheet(state: JournalBookState, mode: JournalCatalogMode = JournalCatalogMode.All, onDismiss: () -> Unit) {
    var search by remember { mutableStateOf("") }
    var showOwn by remember { mutableStateOf(false) }
    var showWordings by remember { mutableStateOf(false) }
    var current by remember { mutableStateOf(mode) }
    val context = LocalContext.current
    var categories by remember { mutableStateOf<List<Pair<String, String>>>(emptyList()) }
    LaunchedEffect(Unit) { categories = withContext(Dispatchers.IO) { CoreJournal.categories(context) } }

    JournalSheetFrame(stringResource(R.string.jb_what_to_ask), onDismiss) {
        if (state.suggestions.isNotEmpty() && current == JournalCatalogMode.All) SuggestionCard(state)
        if (current != JournalCatalogMode.All) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(stringResource(if (current == JournalCatalogMode.NewInCatalogue) R.string.jb_mode_new else R.string.jb_mode_least),
                    style = NoopType.footnote, color = Palette.textSecondary)
                Text(stringResource(R.string.jb_show_everything), style = NoopType.subhead, fontWeight = FontWeight.Medium,
                    color = Palette.accent, modifier = Modifier.clickable { current = JournalCatalogMode.All }.padding(vertical = 4.dp))
            }
        }
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clip(RoundedCornerShape(50)).background(Palette.surfaceInset)
                .padding(horizontal = 16.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Icon(Icons.Rounded.Search, contentDescription = null, tint = Palette.textTertiary, modifier = Modifier.size(18.dp))
            BasicTextField(search, { search = it }, singleLine = true, textStyle = NoopType.body.copy(color = Palette.textPrimary),
                cursorBrush = androidx.compose.ui.graphics.SolidColor(Palette.accent), modifier = Modifier.weight(1f),
                decorationBox = { inner ->
                    if (search.isEmpty()) Text(stringResource(R.string.jb_search), style = NoopType.body, color = Palette.textTertiary)
                    inner()
                })
        }
        Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).clip(RoundedCornerShape(50)).background(Palette.accent.copy(alpha = 0.22f))
                .clickable { showOwn = true },
            horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.AddCircle, contentDescription = null, tint = Palette.textPrimary, modifier = Modifier.size(20.dp))
            Spacer(Modifier.width(8.dp))
            Text(stringResource(R.string.jb_own_entry), style = NoopType.headline, color = Palette.textPrimary)
        }
        val entries = (state.page?.entries ?: emptyList()).filter { !it.archived && !it.derived }
            .filter { search.isBlank() || it.name.contains(search.trim(), ignoreCase = true) }
        if (current == JournalCatalogMode.All) {
            val order = categories.map { it.first }.ifEmpty { entries.map { it.category }.distinct() }
            order.forEach { category ->
                val rows = entries.filter { it.category == category }.sortedBy { it.sortIndex }
                if (rows.isNotEmpty()) {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        JournalOverline(rows[0].categoryName, JournalTint.symbol(category),
                                        symbolTint = JournalTint.menuSymbol(category))
                        JournalList {
                            rows.forEachIndexed { index, entry ->
                                if (index > 0) JournalHairline()
                                CatalogRow(state, entry)
                            }
                        }
                    }
                }
            }
            val merged = (state.page?.entries ?: emptyList()).filter { it.mergedInto != null }
            if (merged.isNotEmpty()) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    JournalOverline(stringResource(R.string.jb_merged), Icons.Rounded.CallMerge)
                    JournalList {
                        merged.forEachIndexed { index, entry ->
                            if (index > 0) JournalHairline()
                            Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text(entry.name, style = NoopType.subhead, color = Palette.textPrimary)
                                    Text(stringResource(R.string.jb_counts_as, journalName(state, entry.mergedInto ?: "")),
                                        style = NoopType.footnote, color = Palette.textTertiary)
                                }
                                TextButton(onClick = { state.split(entry.id) }) {
                                    Text(stringResource(R.string.jb_separate), color = Palette.accent, fontWeight = FontWeight.Medium)
                                }
                            }
                        }
                    }
                }
            }
            if (state.askedAs.isNotEmpty()) {
                JournalQuietButton(stringResource(R.string.jb_question_wordings), Icons.Rounded.FormatQuote) { showWordings = true }
            }
        } else {
            val byId = entries.associateBy { it.id }
            val ids = if (current == JournalCatalogMode.NewInCatalogue) state.newInCatalogue else state.leastDifference
            val rows = ids.mapNotNull { byId[it] }
            JournalList {
                rows.forEachIndexed { index, entry ->
                    if (index > 0) JournalHairline()
                    CatalogRow(state, entry)
                }
            }
        }
    }
    if (showOwn) JournalOwnEntrySheet(state, onDismiss = { showOwn = false })
    if (showWordings) JournalWordingsSheet(state) { showWordings = false }
}

/** This week's entries worth adding, each with Ask about it and No, thanks. */
@Composable
private fun SuggestionCard(state: JournalBookState) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        JournalOverline(stringResource(R.string.jb_worth_adding), Icons.Rounded.AutoAwesome)
        JournalPanel(padding = 16.dp) {
            Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                state.suggestions.forEach { s ->
                    val entry = state.entries[s.behaviourId]
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                            EntryBadge(entry)
                            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(entry?.name ?: journalName(state, s.behaviourId), style = NoopType.body, fontWeight = FontWeight.SemiBold,
                                    color = Palette.textPrimary)
                                s.reason?.let { Text(it, style = NoopType.footnote, color = Palette.textSecondary) }
                                s.swapFor?.let { old ->
                                    Text(stringResource(R.string.jb_in_place_of, journalName(state, old)), style = NoopType.footnote,
                                        color = Palette.textTertiary)
                                }
                            }
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            JournalCapsule(stringResource(if (s.swapFor == null) R.string.jb_ask_about_it else R.string.jb_swap),
                                Palette.accent.copy(alpha = 0.24f), Modifier.weight(1f), minHeight = 40.dp) { state.accept(s) }
                            JournalCapsule(stringResource(R.string.jb_no_thanks), Palette.surfaceInset, Modifier.weight(1f),
                                textColor = Palette.textSecondary, minHeight = 40.dp) { state.decline(s) }
                        }
                    }
                }
                Text(stringResource(if (state.suggestions.any { it.byCoach }) R.string.jb_suggest_by_coach else R.string.jb_suggest_computed),
                    style = NoopType.footnote, color = Palette.textTertiary)
            }
        }
    }
}

@Composable
private fun CatalogRow(state: JournalBookState, entry: CoreJournal.Entry) {
    var menu by remember { mutableStateOf(false) }
    val tint = JournalTint.category(entry.category)
    Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        EntryBadge(entry)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(entry.name, style = NoopType.subhead, color = Palette.textPrimary)
            if (entry.mostlySame) Text(stringResource(R.string.jb_mostly_same), style = NoopType.footnote, color = Palette.textTertiary)
        }
        if (!entry.isFeeling) {
            Box {
                Icon(Icons.Rounded.MoreHoriz, contentDescription = stringResource(R.string.jb_options), tint = Palette.textSecondary,
                    modifier = Modifier.size(28.dp).clip(CircleShape).clickable { menu = true }.padding(2.dp))
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    DropdownMenuItem(text = { Text(stringResource(if (entry.mostlySame) R.string.jb_ask_daily else R.string.jb_move_mostly_same)) },
                        onClick = { menu = false; state.setSection(entry.id, !entry.mostlySame) })
                    DropdownMenuItem(text = { Text(stringResource(if (entry.coachPrivate) R.string.jb_share_with_coach else R.string.jb_keep_from_coach)) },
                        onClick = { menu = false; state.setCoachPrivate(entry.id, !entry.coachPrivate) })
                    if (entry.autoSources.isNotEmpty()) {
                        DropdownMenuItem(text = { Text(stringResource(if (entry.autoMissingIsNo) R.string.jb_ask_when_no_data else R.string.jb_always_recorded)) },
                            onClick = { menu = false; state.setAutoMissingIsNo(entry.id, !entry.autoMissingIsNo) })
                    } else if (!entry.derived) {
                        // No source fills it, so the same setting reads as the wearer's own default: an unanswered day
                        // is no, shown as a suggested no on the day page.
                        DropdownMenuItem(text = {
                            Column {
                                Text(stringResource(if (entry.autoMissingIsNo) R.string.jb_stop_default_no else R.string.jb_default_no))
                                Text(stringResource(R.string.jb_default_no_note), style = NoopType.caption, color = Palette.textSecondary)
                            }
                        },
                            onClick = { menu = false; state.setAutoMissingIsNo(entry.id, !entry.autoMissingIsNo) })
                    }
                }
            }
            Switch(checked = entry.active, onCheckedChange = { state.setActive(entry.id, it) },
                colors = SwitchDefaults.colors(checkedTrackColor = tint, checkedThumbColor = Palette.surfaceBase))
        }
    }
}

// MARK: - Own entry

private val JOURNAL_UNITS = listOf("mg", "g", "ug", "iu", "ml", "drinks", "minutes")

/** The assistant for an own entry: name, category, what to record, when to ask. With the coach on, one sentence fills
 *  the fields. */
@Composable
internal fun JournalOwnEntrySheet(state: JournalBookState, startName: String = "", onCreated: (String) -> Unit = {},
                                  onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var coachReady by remember { mutableStateOf(false) }
    var categories by remember { mutableStateOf<List<Pair<String, String>>>(emptyList()) }
    LaunchedEffect(Unit) {
        coachReady = withContext(Dispatchers.IO) { CoreJournal.coachReady(context) }
        categories = withContext(Dispatchers.IO) { CoreJournal.categories(context) }
    }
    var sentence by remember { mutableStateOf("") }
    var asking by remember { mutableStateOf(false) }
    var note by remember { mutableStateOf<String?>(null) }
    var name by remember { mutableStateOf(startName) }
    var category by remember { mutableStateOf("other") }
    var amount by remember { mutableStateOf(false) }
    var time by remember { mutableStateOf(false) }
    var duration by remember { mutableStateOf(false) }
    var unit by remember { mutableStateOf("mg") }
    var evening by remember { mutableStateOf(false) }
    var mostlySame by remember { mutableStateOf(false) }

    fun suggest() {
        asking = true
        scope.launch {
            val result = withContext(Dispatchers.IO) { CoreJournal.coachAssistant(context, sentence.trim()) }
            val own = result?.first
            val catalogue = result?.second
            when {
                own != null -> {
                    name = own.name; category = own.category
                    amount = "amount" in own.captures; time = "time" in own.captures; duration = "duration" in own.captures
                    unit = own.unit ?: unit; evening = own.askWhen == "evening"; mostlySame = own.section == "mostlySame"
                    note = context.getString(R.string.jb_check_then_add)
                }
                catalogue != null -> {
                    state.setActive(catalogue, true)
                    note = context.getString(R.string.jb_already_has, journalName(state, catalogue))
                }
                else -> note = context.getString(R.string.jb_coach_could_not_fill)
            }
            asking = false
        }
    }

    JournalSheetFrame(stringResource(R.string.jb_own_entry), onDismiss) {
        if (coachReady) {
            JournalPanel(padding = 16.dp) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(stringResource(R.string.jb_describe_one_sentence), style = NoopType.subhead, fontWeight = FontWeight.SemiBold,
                        color = Palette.textPrimary)
                    JournalField(sentence, { sentence = it }, stringResource(R.string.jb_sentence_example), singleLine = false)
                    if (asking) {
                        CircularProgressIndicator(color = Palette.accent, modifier = Modifier.size(22.dp))
                    } else if (sentence.isNotBlank()) {
                        JournalOutlinedButton(stringResource(R.string.jb_fill_in), Icons.Rounded.AutoAwesome) { suggest() }
                    }
                    note?.let { Text(it, style = NoopType.footnote, color = Palette.textSecondary) }
                }
            }
        }
        JournalPanel(padding = 16.dp) {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                JournalField(name, { name = it }, stringResource(R.string.jb_name))
                Text(stringResource(R.string.jb_category), style = NoopType.footnote, color = Palette.textTertiary)
                ChoiceRow(categories, category) { category = it }
                Overline(stringResource(R.string.jb_what_to_record))
                JournalSwitchRow(stringResource(R.string.jb_how_much), amount) { amount = it }
                if (amount) ChoiceRow(JOURNAL_UNITS.map { it to it }, unit) { unit = it }
                JournalSwitchRow(stringResource(R.string.jb_when), time) { time = it }
                JournalSwitchRow(stringResource(R.string.jb_how_long), duration) { duration = it }
                JournalSwitchRow(stringResource(R.string.jb_ask_evening), evening) { evening = it }
                JournalSwitchRow(stringResource(R.string.jb_rarely_changes), mostlySame) { mostlySame = it }
            }
        }
        JournalPrimaryButton(stringResource(R.string.jb_add), enabled = name.isNotBlank()) {
            val own = CoreJournal.OwnEntry(name.trim(), category,
                listOfNotNull("amount".takeIf { amount }, "time".takeIf { time }, "duration".takeIf { duration }),
                if (amount) unit else null, if (mostlySame) "mostlySame" else "daily", if (evening) "evening" else "morning")
            state.create(own, onCreated)
            onDismiss()
        }
    }
}

/** A wrapping row of choices, one selected. */
@Composable
private fun ChoiceRow(choices: List<Pair<String, String>>, selected: String, onSelect: (String) -> Unit) {
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        choices.forEach { (id, label) -> JournalChip(label, id == selected) { onSelect(id) } }
    }
}

// MARK: - Tidy-up

/** Imported wordings the journal does not know yet: sort each once, to an entry, as a new one, or leave it out, alone
 *  or several at once. With the coach on it proposes all of them at once; nothing changes before the wearer confirms. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun JournalTidyUpSheet(state: JournalBookState, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var coachReady by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { coachReady = withContext(Dispatchers.IO) { CoreJournal.coachReady(context) } }
    var suggestions by remember { mutableStateOf<List<CoreJournal.Suggestion>>(emptyList()) }
    val accepted = remember { mutableStateListOf<String>() }
    var asking by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    var picking by remember { mutableStateOf<CoreJournal.Unsorted?>(null) }
    var creating by remember { mutableStateOf<CoreJournal.Unsorted?>(null) }
    /** Wordings ticked for one action on all of them. */
    val selected = remember { mutableStateListOf<String>() }
    var pickingMany by remember { mutableStateOf(false) }
    var creatingMany by remember { mutableStateOf(false) }

    fun ask() {
        asking = true; failed = false
        scope.launch {
            val result = withContext(Dispatchers.IO) { CoreJournal.coachCleanup(context, state.unsorted.map { it.wording }) }
            if (result == null) failed = true else {
                suggestions = result
                accepted.clear(); accepted.addAll(result.map { it.wording })
            }
            asking = false
        }
    }

    JournalSheetFrame(stringResource(R.string.jb_tidy_up), onDismiss) {
        Text(stringResource(R.string.jb_tidy_up_lead), style = NoopType.footnote, color = Palette.textSecondary)
        if (coachReady && suggestions.isEmpty() && state.unsorted.isNotEmpty()) {
            if (asking) CircularProgressIndicator(color = Palette.accent, modifier = Modifier.size(22.dp))
            else JournalOutlinedButton(stringResource(R.string.jb_let_coach_propose), Icons.Rounded.AutoAwesome) { ask() }
            Text(stringResource(R.string.jb_only_texts_sent), style = NoopType.footnote, color = Palette.textTertiary)
            if (failed) Text(stringResource(R.string.jb_coach_failed), style = NoopType.footnote, color = Palette.textSecondary)
        }
        if (suggestions.isNotEmpty()) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Overline(stringResource(R.string.jb_coach_proposes))
                JournalPanel(padding = 12.dp) {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        suggestions.forEach { s ->
                            val on = s.wording in accepted
                            Row(Modifier.fillMaxWidth().clickable { if (on) accepted.remove(s.wording) else accepted.add(s.wording) },
                                verticalAlignment = Alignment.CenterVertically) {
                                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text(s.wording, style = NoopType.subhead, color = Palette.textPrimary)
                                    Text(proposalText(state, s), style = NoopType.footnote, color = Palette.textSecondary)
                                }
                                Checkbox(checked = on, onCheckedChange = { if (it) accepted.add(s.wording) else accepted.remove(s.wording) },
                                    colors = CheckboxDefaults.colors(checkedColor = Palette.accent))
                            }
                        }
                        JournalPrimaryButton(stringResource(R.string.jb_apply_count, accepted.size), enabled = accepted.isNotEmpty()) {
                            state.apply(suggestions.filter { it.wording in accepted })
                            suggestions = emptyList()
                        }
                    }
                }
            }
        }
        if (selected.isNotEmpty()) {
            JournalPanel(padding = 12.dp) {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(androidx.compose.ui.res.pluralStringResource(R.plurals.jb_selected_count, selected.size, selected.size),
                            style = NoopType.subhead, fontWeight = FontWeight.SemiBold, color = Palette.textPrimary, modifier = Modifier.weight(1f))
                        TextButton(onClick = { selected.clear() }) { Text(stringResource(R.string.jb_deselect), color = Palette.accent) }
                    }
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        JournalCapsule(stringResource(R.string.jb_assign_to_one), Palette.accent.copy(alpha = 0.24f), minHeight = 40.dp) {
                            pickingMany = true
                        }
                        JournalCapsule(stringResource(R.string.jb_make_one_new), Palette.surfaceInset, minHeight = 40.dp) { creatingMany = true }
                        JournalCapsule(stringResource(R.string.jb_leave_out), Palette.surfaceInset, minHeight = 40.dp) {
                            val wordings = selected.toList()
                            selected.clear()
                            state.decide(wordings, null)
                        }
                    }
                }
            }
        }
        state.unsorted.forEach { item ->
            var menu by remember(item.wording) { mutableStateOf(false) }
            val on = item.wording in selected
            JournalPanel(padding = 12.dp) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Box(Modifier.size(44.dp).clip(CircleShape)
                            .clickable { if (on) selected.remove(item.wording) else selected.add(item.wording) }
                            .semantics { contentDescription = item.wording; this.selected = on },
                        contentAlignment = Alignment.Center) {
                        Icon(if (on) Icons.Rounded.CheckCircle else Icons.Rounded.RadioButtonUnchecked, contentDescription = null,
                            tint = if (on) Palette.accent else Palette.textTertiary, modifier = Modifier.size(24.dp))
                    }
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(item.wording, style = NoopType.subhead, color = Palette.textPrimary)
                        Text(context.resources.getQuantityString(R.plurals.jb_answers_count, item.answers, item.answers), style = NoopType.footnote, color = Palette.textTertiary)
                    }
                    Box {
                        Icon(Icons.Rounded.MoreHoriz, contentDescription = stringResource(R.string.jb_options), tint = Palette.accent,
                            modifier = Modifier.size(28.dp).clip(CircleShape).clickable { menu = true }.padding(2.dp))
                        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                            DropdownMenuItem(text = { Text(stringResource(R.string.jb_assign_to_entry)) }, onClick = { menu = false; picking = item })
                            DropdownMenuItem(text = { Text(stringResource(R.string.jb_new_entry)) }, onClick = { menu = false; creating = item })
                            DropdownMenuItem(text = { Text(stringResource(R.string.jb_leave_out), color = Palette.statusCritical) },
                                onClick = { menu = false; state.decide(item.wording, null) })
                        }
                    }
                }
            }
        }
        if (state.unsorted.isEmpty()) {
            Text(stringResource(R.string.jb_nothing_left), style = NoopType.subhead, color = Palette.textSecondary)
        }
    }
    picking?.let { item ->
        JournalEntryPicker(state.page?.entries ?: emptyList(), onPick = { id, qualifier -> state.decide(item.wording, id, qualifier) },
            onDismiss = { picking = null })
    }
    creating?.let { item ->
        JournalOwnEntrySheet(state, startName = item.wording.trim('?', ' '), onCreated = { id -> state.decide(item.wording, id) },
            onDismiss = { creating = null })
    }
    if (pickingMany) {
        JournalEntryPicker(state.page?.entries ?: emptyList(), onPick = { id, qualifier ->
            val wordings = selected.toList()
            selected.clear()
            state.decide(wordings, id, qualifier)
        }, onDismiss = { pickingMany = false })
    }
    if (creatingMany) {
        val first = state.unsorted.firstOrNull { it.wording in selected }?.wording ?: ""
        JournalOwnEntrySheet(state, startName = first.trim('?', ' '), onCreated = { id ->
            val wordings = selected.toList()
            selected.clear()
            state.decide(wordings, id)
        }, onDismiss = { creatingMany = false })
    }
}

@Composable
private fun proposalText(state: JournalBookState, s: CoreJournal.Suggestion): String {
    val context = LocalContext.current
    return when (s.action) {
        "map" -> {
            val key = s.qualifier?.let { "${s.behaviourId ?: ""}.$it" } ?: (s.behaviourId ?: "")
            "→ " + journalName(state, key)
        }
        "new" -> context.getString(R.string.jb_new_entry_named, s.own?.name ?: s.wording)
        else -> context.getString(R.string.jb_leave_out)
    }
}

/** Picks the entry a wording means; a feeling asks for its end. */
@Composable
internal fun JournalEntryPicker(entries: List<CoreJournal.Entry>, onPick: (String, String?) -> Unit, onDismiss: () -> Unit) {
    var search by remember { mutableStateOf("") }
    JournalSheetFrame(stringResource(R.string.jb_assign_to_entry), onDismiss) {
        JournalField(search, { search = it }, stringResource(R.string.jb_search))
        entries.filter { !it.archived && (search.isBlank() || it.name.contains(search.trim(), ignoreCase = true)) }.forEach { entry ->
            if (entry.isFeeling) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(entry.name, style = NoopType.subhead, color = Palette.textPrimary, modifier = Modifier.weight(1f))
                    JournalChip(entry.steps.firstOrNull()?.word ?: "low", false) { onPick(entry.id, "low"); onDismiss() }
                    JournalChip(entry.steps.lastOrNull()?.word ?: "high", false) { onPick(entry.id, "high"); onDismiss() }
                }
            } else {
                Row(Modifier.fillMaxWidth().clickable { onPick(entry.id, null); onDismiss() }.padding(vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    EntryBadge(entry)
                    Text(entry.name, style = NoopType.subhead, color = Palette.textPrimary, modifier = Modifier.weight(1f))
                    Text(entry.categoryName, style = NoopType.footnote, color = Palette.textTertiary)
                }
            }
        }
    }
}

// MARK: - Sets

/** A one-tap set ("Morning": creatine 5 g, magnesium 300 mg): its name and its entries with amounts. */
@Composable
internal fun JournalStackEditor(state: JournalBookState, start: CoreJournal.Stack, onDismiss: () -> Unit) {
    var name by remember { mutableStateOf(start.name) }
    val items = remember { mutableStateListOf<CoreJournal.StackItem>().apply { addAll(start.items) } }
    val amounts = remember { mutableStateListOf<String>().apply { addAll(start.items.map { amountText(it.amount) }) } }
    var picking by remember { mutableStateOf(false) }

    JournalSheetFrame(stringResource(R.string.jb_set), onDismiss) {
        JournalField(name, { name = it }, stringResource(R.string.jb_set_name_hint))
        items.forEachIndexed { i, item ->
            val entry = state.entries[item.behaviourId]
            JournalPanel(padding = 12.dp) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(entry?.name ?: item.behaviourId, style = NoopType.subhead, color = Palette.textPrimary, modifier = Modifier.weight(1f))
                    if (entry?.captures?.contains("amount") == true) {
                        JournalField(amounts[i], { amounts[i] = it }, stringResource(R.string.jb_amount), Modifier.width(110.dp), number = true)
                        Text(entry.unitName ?: "", style = NoopType.subhead, color = Palette.textSecondary)
                    }
                    Icon(Icons.Rounded.RemoveCircleOutline, contentDescription = stringResource(R.string.jb_delete), tint = Palette.statusCritical,
                        modifier = Modifier.size(24.dp).clip(RoundedCornerShape(50)).clickable { items.removeAt(i); amounts.removeAt(i) })
                }
            }
        }
        JournalOutlinedButton(stringResource(R.string.jb_add_entry), Icons.Rounded.Add) { picking = true }
        JournalPrimaryButton(stringResource(R.string.jb_save), enabled = name.isNotBlank() && items.isNotEmpty()) {
            val saved = items.mapIndexed { i, item -> item.copy(amount = parseAmount(amounts[i])) }
            state.save(start.copy(name = name.trim(), items = saved, updatedTs = System.currentTimeMillis() / 1000))
            onDismiss()
        }
    }
    if (picking) {
        JournalEntryPicker((state.page?.entries ?: emptyList()).filter { !it.isFeeling && !it.derived },
            onPick = { id, _ ->
                val entry = state.entries[id]
                val amount = entry?.presets?.firstOrNull()?.amount
                items.add(CoreJournal.StackItem(id, amount, entry?.unit))
                amounts.add(amountText(amount))
            },
            onDismiss = { picking = false })
    }
}
