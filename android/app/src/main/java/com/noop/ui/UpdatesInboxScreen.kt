@file:OptIn(ExperimentalMaterial3Api::class)

package com.noop.ui

import com.noop.notif.AppMessageNotifier
import com.noop.R
import androidx.compose.ui.res.stringResource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.clickable
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.DirectionsWalk
import kotlinx.coroutines.withContext
import kotlinx.coroutines.launch
import kotlinx.coroutines.Dispatchers
import androidx.compose.material.icons.automirrored.outlined.DirectionsRun
import androidx.compose.material.icons.automirrored.outlined.Help
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.Lightbulb
import androidx.compose.material.icons.outlined.ThumbDown
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.Alarm
import androidx.compose.material.icons.outlined.BatteryAlert
import androidx.compose.material.icons.outlined.BatteryFull
import androidx.compose.material.icons.outlined.Bedtime
import androidx.compose.material.icons.outlined.Hotel
import androidx.compose.material.icons.outlined.CalendarMonth
import androidx.compose.material.icons.outlined.EmojiEvents
import androidx.compose.material.icons.outlined.Flag
import androidx.compose.material.icons.outlined.Watch
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Storage
import androidx.compose.material.icons.outlined.Thermostat
import androidx.compose.material.icons.outlined.TrackChanges
import androidx.compose.material.icons.outlined.AutoAwesome
import androidx.compose.material.icons.outlined.Science
import androidx.compose.material.icons.outlined.DeleteSweep
import androidx.compose.material.icons.outlined.Email
import androidx.compose.material.icons.outlined.Done
import androidx.compose.material.icons.outlined.DoneAll
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.Layers
import androidx.compose.material.icons.outlined.MonitorHeart
import androidx.compose.material.icons.outlined.Warning
import androidx.compose.material3.Icon
import androidx.compose.material3.SwipeToDismissBox
import androidx.compose.material3.SwipeToDismissBoxValue
import androidx.compose.material3.Text
import androidx.compose.material3.rememberSwipeToDismissBoxState
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

// MARK: - Updates inbox
//
// The sheet behind the Today header's bell. A calm, newest-first log of what's new — release notes,
// "new data arrived" readings, strap heads-ups, and the Today info-cards the user swiped away (which
// can be restored from here). Tapping an actionable row routes via the app's nav; a dismissed-card
// row offers "Restore to Today". Everything is on-device and non-clinical — informational, never a
// verdict.
//
// Kotlin port of Strand/Screens/UpdatesInboxView.swift, presented as the content of a ModalBottomSheet
// (the app's sheet idiom). Tokens only.

/**
 * The inbox sheet body. Hosted by the Forge Today's bell.
 *
 * @param store the shared [UpdateStore] the bell observes.
 * @param onClose dismiss the sheet (after a tap that routes, or a restore).
 * @param onDeepLink route to a destination by its key (e.g. "trends"); unknown keys are ignored.
 * @param onRestore flip a Today card's dismissed flag back on (by its card id) so it reappears.
 */
@Composable
fun UpdatesInboxScreen(
    store: UpdateStore,
    onClose: () -> Unit,
    onDeepLink: (String) -> Unit,
    onRestore: (String) -> Unit,
) {
    val sorted = store.sortedItems
    val unread = sorted.filter { !it.read }
    // The letter open as a page over the inbox (`CoachLetterPage`).
    var openLetter by androidx.compose.runtime.saveable.rememberSaveable { androidx.compose.runtime.mutableStateOf<String?>(null) }
    openLetter?.let { id ->
        CoachLetterDialog(store, id, onTalk = { onDeepLink("coach"); onClose() }, onDismiss = { openLetter = null })
    }
    val read = sorted.filter { it.read }
    // A group is named only when the sheet holds more than one (iOS `showsSectionLabels`, unslop 2026-12-18).
    val lettersOn = com.noop.core.CoreMessages.letterMode(androidx.compose.ui.platform.LocalContext.current) != "off"
    val hasLetters = lettersOn && store.messages.any { it.letter }
    val hasOthers = if (lettersOn) store.messages.any { !it.letter } else store.messages.isNotEmpty()
    val showLabels = listOf(hasLetters, hasOthers, unread.isNotEmpty(), read.isNotEmpty()).count { it } > 1

    Column(
        modifier = Modifier
            .fillMaxWidth()
            // #984: the sheet could not scroll. `ModalBottomSheet` hands its content a plain
            // `ColumnScope` and does NOT scroll it, so everything past the bottom of the screen was
            // simply clipped and unreachable — the footer's Clear all / Mark all read included.
            //
            // It is also half of why a tapped row looked deleted: marking it read moves it out of "New"
            // and down into "Earlier", which is rendered below, i.e. into the part that could not be
            // reached. Safe to wrap because nothing in this screen is itself lazily scrolling; a
            // LazyColumn nested in a verticalScroll would crash on an infinite height constraint.
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 20.dp)
            .padding(bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(Metrics.sectionGap),
    ) {
        // Header — the "Inbox" title (one name wherever the page is reached) + a live subtitle.
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(uiString(R.string.l10n_updates_inbox_screen_updates_c76d1807), style = NoopType.title1, color = Palette.textPrimary)
            Text(subtitle(store), style = NoopType.caption, color = Palette.textSecondary)
        }

        // Activity-detection suggestions of the last two weeks lead the inbox (decision 2026-10-31).
        com.noop.ui.forge.ForgeActivityInboxSection()
        com.noop.ui.forge.ForgeYesterdayCheckInboxSection()
        // The strength plan's questions: a lighter week, the first week's weights, a sore spot to look at again.
        com.noop.ui.forge.ForgePlanChecksInboxSection()
        // What the app raised by itself (the core's message list): a strap running low, a goal.
        if (store.messages.isNotEmpty()) {
            MessagesSection(store, onDeepLink, onClose, onOpenLetter = { openLetter = it }, showLabels = showLabels)
        }
        if (store.items.isEmpty() && store.messages.isEmpty()) {
            EmptyInboxState()
        } else {
            if (unread.isNotEmpty()) {
                InboxSection(
                    label = uiString(R.string.l10n_updates_inbox_screen_new_6403f2b7).takeIf { showLabels },
                    items = unread,
                    onTap = { handleTap(it, store, onDeepLink, onClose) },
                    onRestore = { handleRestore(it, store, onRestore, onClose) },
                    // Swipe an unread card to mark it read (same path as a tap, just no routing).
                    onSwipeRead = { store.markRead(it.id) },
                )
            }
            if (read.isNotEmpty()) {
                InboxSection(
                    label = uiString(R.string.l10n_updates_inbox_screen_earlier_13f7aee7).takeIf { showLabels },
                    items = read,
                    onTap = { handleTap(it, store, onDeepLink, onClose) },
                    onRestore = { handleRestore(it, store, onRestore, onClose) },
                    // Read rows are never wrapped for swipe, so this is unused for this section.
                    onSwipeRead = { store.markRead(it.id) },
                )
            }

            // Footer — Clear all (left) + Mark all read (right). Both disabled when they'd no-op.
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                TextButton(
                    onClick = { store.clearAll() },
                    enabled = store.items.isNotEmpty() || store.messages.isNotEmpty(),
                ) {
                    // It removes every message and note at once, so it wears the destructive colour (iOS role .destructive).
                    Icon(
                        Icons.Outlined.DeleteSweep,
                        contentDescription = null,
                        tint = Palette.statusCritical,
                        modifier = Modifier.size(Metrics.iconSmall),
                    )
                    Spacer(Modifier.width(6.dp))
                    Text(uiString(R.string.l10n_updates_inbox_screen_clear_all_c043160a), style = NoopType.subhead, color = Palette.statusCritical)
                }
                Spacer(Modifier.weight(1f))
                Button(
                    onClick = { store.markAllRead() },
                    enabled = store.unreadCount > 0,
                    // Filled accent PILL, matching the iOS "Mark all read" button (blue in light, gold in
                    // dark). Icon + label inherit the button's contentColor.
                    shape = RoundedCornerShape(percent = 50),
                    contentPadding = PaddingValues(horizontal = 18.dp, vertical = 8.dp),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = Palette.accent,
                        contentColor = if (Palette.isLight) Color.White else Palette.goldDeepText,
                        disabledContainerColor = Palette.surfaceInset,
                        disabledContentColor = Palette.textTertiary,
                    ),
                ) {
                    Icon(
                        Icons.Outlined.DoneAll,
                        contentDescription = null,
                        modifier = Modifier.size(Metrics.iconSmall),
                    )
                    Spacer(Modifier.width(6.dp))
                    Text(uiString(R.string.l10n_updates_inbox_screen_mark_all_read_8958e22c), style = NoopType.subhead)
                }
            }
        }
    }
}

@Composable
private fun subtitle(store: UpdateStore): String {
    if (store.items.isEmpty() && store.messages.isEmpty()) return uiString(R.string.inbox_empty_subtitle)
    val n = store.unreadCount
    return if (n == 0) uiString(R.string.inbox_all_caught_up) else uiString(R.string.inbox_unread, n)
}

@Composable
private fun InboxSection(
    label: String?,
    items: List<UpdateItem>,
    onTap: (UpdateItem) -> Unit,
    onRestore: (UpdateItem) -> Unit,
    onSwipeRead: (UpdateItem) -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        label?.let { InboxSectionLabel(it) }
        items.forEach { item ->
            // key(item.id) so a row that flips read→falls-out-of-this-section recomposes cleanly and
            // its neighbours don't inherit a stale swipe state.
            key(item.id) {
                if (item.read) {
                    UpdateRow(item = item, onTap = { onTap(item) }, onRestore = { onRestore(item) })
                } else {
                    SwipeableUnreadRow(
                        item = item,
                        onTap = { onTap(item) },
                        onRestore = { onRestore(item) },
                        onSwipeRead = { onSwipeRead(item) },
                    )
                }
            }
        }
    }
}

// MARK: - Swipe-to-mark-read
//
// Idea credit: contributor "A" (PR #65) — swipe an inbox card to mark it read. Reimplemented under
// the project: the original PR referenced a non-existent UpdateKind and gated its wash on the fragile
// `state.progress` (anchor-relative in material3 1.2.1, ~1.0 at rest), so this is a from-scratch take.
//
// Wraps an UNREAD card in a material3 SwipeToDismissBox. A swipe in either direction marks the item
// read via the same `UpdateStore.markRead` path a tap uses; we DON'T actually remove the row — the
// store re-emits it as read and it slides into the "Earlier" section on the next recompose, so
// `confirmValueChange` returns false (no real dismissal). The background wash + check glyph are gated
// on `dismissDirection` (a robust, settle-aware signal), never on `progress`.
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SwipeableUnreadRow(
    item: UpdateItem,
    onTap: () -> Unit,
    onRestore: () -> Unit,
    onSwipeRead: () -> Unit,
) {
    val dismissState = rememberSwipeToDismissBoxState(
        confirmValueChange = { value ->
            if (value != SwipeToDismissBoxValue.Settled) {
                // Mark read in place; keep the row (it re-emits as read), so reject the dismissal.
                onSwipeRead()
            }
            false
        },
    )
    SwipeToDismissBox(
        state = dismissState,
        modifier = Modifier.clip(RoundedCornerShape(Metrics.cardRadius)),
        enableDismissFromStartToEnd = true,
        enableDismissFromEndToStart = true,
        backgroundContent = { SwipeBackground(direction = dismissState.dismissDirection) },
    ) {
        UpdateRow(item = item, onTap = onTap, onRestore = onRestore)
    }
}

/** The wash revealed under a swiping unread card: an accent fill with a "mark read" check, aligned to
 *  the trailing edge of the swipe. Gated on [direction] (settle-aware) — not the fragile progress. */
@Composable
private fun SwipeBackground(direction: SwipeToDismissBoxValue) {
    // Settled = nothing revealed; keep it transparent so a resting card shows no wash.
    val alignment = when (direction) {
        SwipeToDismissBoxValue.StartToEnd -> Alignment.CenterStart
        SwipeToDismissBoxValue.EndToStart -> Alignment.CenterEnd
        SwipeToDismissBoxValue.Settled -> Alignment.Center
    }
    val washColor =
        if (direction == SwipeToDismissBoxValue.Settled) Color.Transparent else Palette.accent
    val contentColor = if (Palette.isLight) Color.White else Palette.goldDeepText
    Box(
        modifier = Modifier
            .fillMaxSize()
            .clip(RoundedCornerShape(Metrics.cardRadius))
            .background(washColor)
            .padding(horizontal = 24.dp),
        contentAlignment = alignment,
    ) {
        if (direction != SwipeToDismissBoxValue.Settled) {
            Row(
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(
                    Icons.Outlined.Done,
                    contentDescription = null,
                    tint = contentColor,
                    modifier = Modifier.size(Metrics.iconSmall),
                )
                Text(uiString(R.string.l10n_updates_inbox_screen_mark_read_3bf98fa6), style = NoopType.subhead, color = contentColor)
            }
        }
    }
}

@Composable
private fun UpdateRow(
    item: UpdateItem,
    onTap: () -> Unit,
    onRestore: () -> Unit,
) {
    val tint = kindTint(item.kind)
    NoopCard(
        // Unread rows carry the kind's colour wash; read rows sit on the plain navy fill.
        tint = if (item.read) null else tint,
        modifier = Modifier
            .clip(RoundedCornerShape(Metrics.cardRadius))
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                onClick = onTap,
            )
            .semantics {
                contentDescription = if (item.read) {
                    "${item.title}. ${item.message}"
                } else {
                    "Unread. ${item.title}. ${item.message}"
                }
            },
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalAlignment = Alignment.Top,
            ) {
                Icon(
                    kindIcon(item.kind),
                    contentDescription = null,
                    tint = tint,
                    modifier = Modifier
                        .size(24.dp)
                        .padding(top = 1.dp),
                )
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    Text(item.title, style = NoopType.headline, color = Palette.textPrimary)
                    Text(
                        item.message,
                        style = NoopType.subhead,
                        color = Palette.textSecondary,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        relativeAgoShown(item.date / 1000L),
                        style = NoopType.footnote,
                        color = Palette.textTertiary,
                        modifier = Modifier.padding(top = 1.dp),
                    )
                }
                if (!item.read) {
                    // Gold unread dot.
                    Box(
                        modifier = Modifier
                            .padding(top = 5.dp)
                            .size(8.dp)
                            .clip(CircleShape)
                            .background(Palette.gold),
                    )
                }
            }
            if (item.kind == UpdateKind.DISMISSED_CARD) {
                Row(modifier = Modifier.fillMaxWidth()) {
                    TextButton(onClick = onRestore) {
                        Icon(
                            Icons.AutoMirrored.Outlined.Undo,
                            contentDescription = null,
                            tint = Palette.accent,
                            modifier = Modifier.size(Metrics.iconSmall),
                        )
                        Spacer(Modifier.width(6.dp))
                        Text(uiString(R.string.l10n_updates_inbox_screen_restore_to_today_77c7c8e5), style = NoopType.subhead, color = Palette.accent)
                    }
                }
            }
        }
    }
}

@Composable
private fun EmptyInboxState() {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 40.dp, horizontal = 12.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        // The empty inbox's own picture in place of a bell. Decorative only.
        com.noop.ui.forge.ForgePagePhoto(R.drawable.empty_inbox)
        Text(uiString(R.string.l10n_updates_inbox_screen_you_re_all_caught_up_3d39c469), style = NoopType.headline, color = Palette.textPrimary)
        Text(
            uiString(R.string.l10n_updates_inbox_screen_new_release_notes_and_fresh_data_1632c576),
            style = NoopType.subhead,
            color = Palette.textSecondary,
        )
    }
}

/**
 * The name of a group in the inbox (iOS `InboxSectionLabel`): sentence case on a small card-coloured capsule, so it reads
 * over the photo behind the sheet instead of sitting on it in tracked capitals (unslop 2026-12-18).
 */
@Composable
private fun InboxSectionLabel(text: String, modifier: Modifier = Modifier) {
    Text(text, style = NoopType.footnote.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold),
         color = Palette.textSecondary,
         modifier = modifier.background(Palette.surfaceRaised, CircleShape)
             .padding(horizontal = Metrics.space8, vertical = Metrics.space4)
             .semantics { heading() })
}

/** The app's own messages, newest first, each with a way to put it away. Twin of the Swift `messagesSection`. */
@Composable
private fun MessagesSection(store: UpdateStore, onDeepLink: (String) -> Unit, onClose: () -> Unit,
                            onOpenLetter: (String) -> Unit, showLabels: Boolean) {
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val context = androidx.compose.ui.platform.LocalContext.current
    // The coach's letters lead as their own section while letters are on; with letters off a weekly review is an
    // ordinary message and sits among the others (iOS `messagesSection`).
    val lettersOn = com.noop.core.CoreMessages.letterMode(context) != "off"
    val all = store.messages.toList()
    val letters = if (lettersOn) all.filter { it.letter } else emptyList()
    val others = if (lettersOn) all.filterNot { it.letter } else all
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        val groups = buildList {
            if (letters.isNotEmpty()) add("letters" to letters)
            listOf("new", "week", "older").map { g -> g to others.filter { it.group == g } }
                .filter { it.second.isNotEmpty() }
                .forEach { add(it) }
        }
        val timeGroups = groups.count { it.first != "letters" }
        groups.forEachIndexed { index, (group, messages) ->
            if (group == "letters") {
                if (showLabels) InboxSectionLabel(stringResource(R.string.letters_section_title))
            } else {
                if (showLabels && (index == 0 || groups[index - 1].first == "letters")) {
                    InboxSectionLabel(stringResource(R.string.messages_section_title),
                        modifier = if (letters.isEmpty()) Modifier else Modifier.padding(top = 4.dp))
                }
                // A heading only where the page holds more than one group.
                if (timeGroups > 1) {
                    Text(stringResource(when (group) {
                        "new" -> R.string.messages_group_new
                        "week" -> R.string.messages_group_week
                        else -> R.string.messages_group_older
                    }), style = NoopType.footnote, color = Palette.textSecondary, modifier = Modifier.padding(top = 4.dp))
                }
            }
            messages.forEach { message ->
                key(message.id) {
                    // A coach message opens a chat that starts with it (`CoachMessagePlan`, plan C); the chat is set up
                    // before the coach opens, so its first line is already there.
                    fun openCoach(accepted: Boolean) {
                        scope.launch {
                            val opened = withContext(Dispatchers.IO) { com.noop.core.CoreCoach.openMessage(message.id, accepted) }
                            if (opened) { if (accepted) store.dismissMessage(message.id); onDeepLink("coach"); onClose() }
                        }
                    }
                    MessageRow(
                        message = message,
                        onTap = {
                            store.markMessageRead(message.id)
                            // With letters off, a weekly review is an ordinary message (iOS `openMessage`).
                            val lettersOff = com.noop.core.CoreMessages.letterMode(context) == "off"
                            if (message.letter && !lettersOff) onOpenLetter(message.id)
                            else if (message.helpTarget != null) {
                                com.noop.ui.forge.ForgeHelpRequest.target = message.helpTarget
                                onClose()
                            }
                            else if (message.coach) openCoach(false)
                            else message.destination?.let { onDeepLink(it); onClose() }
                        },
                        onDismiss = { store.dismissMessage(message.id) },
                        onAccept = { store.markMessageRead(message.id); openCoach(true) },
                        onAnswer = { feedback ->
                            scope.launch(Dispatchers.IO) { com.noop.core.CoreCoach.answerMessage(message.id, feedback) }
                            store.dismissMessage(message.id)
                        },
                    )
                }
            }
        }
        YearLetterRow(onOpenLetter)
        MessageTopicSwitches()
    }
}

/**
 * "Your year in a letter" (wave 2, the long view; iOS `yearLetterRow`): the year letter on demand, built by the core,
 * kept as read and opened as a letter. A note when the year holds too few days.
 */
@Composable
private fun YearLetterRow(onOpenLetter: (String) -> Unit) {
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val context = androidx.compose.ui.platform.LocalContext.current
    var missing by remember { androidx.compose.runtime.mutableStateOf(false) }
    // An envelope before it, as iOS labels it: the row opens a letter.
    Row(modifier = Modifier.padding(top = 4.dp).clickable {
             scope.launch {
                 val id = withContext(Dispatchers.IO) { com.noop.ui.forge.openYearLetter(context) }
                 if (id != null) onOpenLetter(id) else missing = true
             }
         }.padding(vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Outlined.Email, contentDescription = null, tint = Palette.accent, modifier = Modifier.size(Metrics.iconSmall))
        Spacer(Modifier.width(6.dp))
        Text(stringResource(R.string.forge_lv_your_year_inbox), style = NoopType.subhead, color = Palette.accent)
    }
    if (missing) {
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { missing = false },
            confirmButton = {
                androidx.compose.material3.TextButton(onClick = { missing = false }) { Text(stringResource(R.string.forge_library_ok)) }
            },
            title = { Text(stringResource(R.string.forge_lv_not_enough_title)) },
            text = { Text(androidx.compose.ui.res.pluralStringResource(R.plurals.forge_lv_not_enough_body, com.noop.ui.forge.YEAR_SO_FAR_MINIMUM_DAYS, com.noop.ui.forge.YEAR_SO_FAR_MINIMUM_DAYS)) },
        )
    }
}

/**
 * One switch per topic for its notifications (`AppMessageTopics`): a topic switched off keeps its messages on the page
 * and never notifies. Folded away until opened. Twin of the Swift `MessageTopicSwitches`.
 */
@Composable
private fun MessageTopicSwitches() {
    val context = androidx.compose.ui.platform.LocalContext.current
    val prefs = remember { NoopPrefs.of(context) }
    var open by androidx.compose.runtime.saveable.rememberSaveable { androidx.compose.runtime.mutableStateOf(false) }
    val off = remember {
        androidx.compose.runtime.mutableStateMapOf<String, Boolean>().apply {
            com.noop.core.CoreMessages.topics.forEach { put(it, prefs.getBoolean(com.noop.core.CoreMessages.topicOffKey(it), false)) }
        }
    }
    Column(modifier = Modifier.padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(Metrics.cardRadius)).clickable { open = !open },
            verticalAlignment = Alignment.CenterVertically,
        ) {
            // What the fold holds, named in full (iOS "Notifications"): one switch per topic for its notifications.
            Text(stringResource(R.string.forge_settings_notifications), style = NoopType.subhead, color = Palette.textSecondary,
                 modifier = Modifier.weight(1f))
            Text(if (open) "−" else "+", style = NoopType.subhead, color = Palette.textSecondary)
        }
        if (open) {
            com.noop.core.CoreMessages.topics.forEach { topic ->
                val label = stringResource(when (topic) {
                    "strap" -> R.string.messages_topic_strap
                    "sleep" -> R.string.messages_topic_sleep
                    "body" -> R.string.messages_topic_body
                    "activity" -> R.string.messages_topic_activity
                    "goals" -> R.string.messages_topic_goals
                    "coach" -> R.string.messages_topic_coach
                    else -> R.string.messages_topic_data
                })
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(label, style = NoopType.subhead, color = Palette.textPrimary, modifier = Modifier.weight(1f))
                    androidx.compose.material3.Switch(
                        checked = off[topic] != true,
                        onCheckedChange = { on ->
                            off[topic] = !on
                            prefs.edit().putBoolean(com.noop.core.CoreMessages.topicOffKey(topic), !on).apply()
                        },
                        colors = androidx.compose.material3.SwitchDefaults.colors(
                            checkedThumbColor = Palette.surfaceBase,
                            checkedTrackColor = Palette.accent,
                            uncheckedThumbColor = Palette.textSecondary,
                            uncheckedTrackColor = Palette.surfaceInset,
                            uncheckedBorderColor = Palette.hairline,
                        ),
                        modifier = Modifier.semantics { contentDescription = label },
                    )
                }
            }
            var weekRecap by remember { androidx.compose.runtime.mutableStateOf(prefs.getBoolean(com.noop.notif.WeekRecapNotifier.KEY_NOTIFY, false)) }
            val weekLabel = stringResource(R.string.messages_week_recap_notify)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(weekLabel, style = NoopType.subhead, color = Palette.textPrimary, modifier = Modifier.weight(1f))
                androidx.compose.material3.Switch(
                    checked = weekRecap,
                    onCheckedChange = { on ->
                        weekRecap = on
                        prefs.edit().putBoolean(com.noop.notif.WeekRecapNotifier.KEY_NOTIFY, on).apply()
                    },
                    colors = androidx.compose.material3.SwitchDefaults.colors(
                        checkedThumbColor = Palette.surfaceBase,
                        checkedTrackColor = Palette.accent,
                        uncheckedThumbColor = Palette.textSecondary,
                        uncheckedTrackColor = Palette.surfaceInset,
                        uncheckedBorderColor = Palette.hairline,
                    ),
                    modifier = Modifier.semantics { contentDescription = weekLabel },
                )
            }
            if (weekRecap || off.values.any { !it }) WristChannelShortcut(AppMessageNotifier.MESSAGES_CHANNEL)
            // How the coach's letters arrive (2026-12-12), as the iPhone's picker: by themselves, inbox only, off.
            var letterMode by remember {
                androidx.compose.runtime.mutableStateOf(prefs.getString(com.noop.core.CoreMessages.LETTER_MODE_KEY, "popup") ?: "popup")
            }
            var modeMenu by remember { androidx.compose.runtime.mutableStateOf(false) }
            val modes = listOf("popup" to R.string.letter_mode_popup, "inbox" to R.string.letter_mode_inbox,
                               "off" to R.string.letter_mode_off)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.letter_mode_title), style = NoopType.subhead, color = Palette.textPrimary,
                     modifier = Modifier.weight(1f))
                Box {
                    Text(stringResource(modes.first { it.first == letterMode }.second), style = NoopType.subhead,
                         color = Palette.accent, modifier = Modifier.clickable { modeMenu = true }.padding(4.dp))
                    androidx.compose.material3.DropdownMenu(expanded = modeMenu, onDismissRequest = { modeMenu = false }) {
                        modes.forEach { (mode, label) ->
                            androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(label)) }, onClick = {
                                letterMode = mode
                                modeMenu = false
                                prefs.edit().putString(com.noop.core.CoreMessages.LETTER_MODE_KEY, mode).apply()
                            })
                        }
                    }
                }
            }
            Text(stringResource(R.string.letter_mode_note), style = NoopType.footnote, color = Palette.textTertiary)
            Text(stringResource(R.string.messages_topics_note), style = NoopType.footnote, color = Palette.textTertiary)
        }
    }
}

@Composable
private fun MessageRow(message: com.noop.core.CoreMessages.Row, onTap: () -> Unit, onDismiss: () -> Unit,
                       onAccept: () -> Unit = {}, onAnswer: (String) -> Unit = {}) {
    val tint = when (message.priority) {
        "urgent" -> Palette.statusCritical
        "important" -> Palette.statusWarning
        "progress" -> Palette.accent
        else -> Palette.textSecondary
    }
    NoopCard(
        tint = if (message.read) null else tint,
        modifier = Modifier
            .clip(RoundedCornerShape(Metrics.cardRadius))
            // No own description: a reader speaks the title and the words as they stand.
            .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null, onClick = onTap),
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
            Icon(messageIcon(message), contentDescription = null, tint = tint,
                 modifier = Modifier.size(24.dp).padding(top = 1.dp))
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(message.title, style = NoopType.headline, color = Palette.textPrimary)
                // A letter is read on its page, so its row only starts it; with letters off it is read here in full.
                val opensAsLetter = message.letter && com.noop.core.CoreMessages.letterMode(
                    androidx.compose.ui.platform.LocalContext.current) != "off"
                Text(message.body, style = NoopType.subhead, color = Palette.textSecondary,
                     maxLines = if (opensAsLetter) 3 else Int.MAX_VALUE,
                     overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier.fillMaxWidth().padding(top = 1.dp)) {
                    // Where it came from: the app's own reckoning, or the coach's words.
                    Text(stringResource(if (message.coach) R.string.messages_origin_coach else R.string.messages_origin_app),
                         style = NoopType.footnote, color = if (message.coach) Palette.accent else Palette.textTertiary)
                    Text(relativeAgoShown(message.updatedAt), style = NoopType.footnote, color = Palette.textTertiary)
                    if (message.coach) {
                        Spacer(Modifier.weight(1f))
                        CoachNotHelpfulMenu(onAnswer)
                    }
                }
                if (message.kind == "coach-plan") CoachPlanActions(onAccept, onDismiss)
            }
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp),
                   modifier = Modifier.padding(top = 2.dp)) {
                if (!message.read) {
                    Box(Modifier.size(8.dp).clip(CircleShape).background(Palette.statusCritical))
                }
                val putAway = stringResource(R.string.messages_put_away)
                Box(
                    modifier = Modifier.size(28.dp).clip(CircleShape)
                        .clickable(onClick = onDismiss)
                        .semantics { contentDescription = putAway },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Outlined.Close, contentDescription = null, tint = Palette.textTertiary,
                         modifier = Modifier.size(Metrics.iconSmall))
                }
            }
        }
    }
}

/** A plan offer to take or leave. Twin of the Swift `AppMessageRow.planActions`. */
@Composable
private fun CoachPlanActions(onAccept: () -> Unit, onDismiss: () -> Unit) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.padding(top = 6.dp)) {
        androidx.compose.material3.Button(onClick = onAccept) {
            Text(stringResource(R.string.messages_coach_adjust), style = NoopType.footnote, maxLines = 1)
        }
        androidx.compose.material3.TextButton(onClick = onDismiss) {
            Text(stringResource(R.string.messages_coach_not_now), style = NoopType.footnote, color = Palette.textSecondary,
                 maxLines = 1)
        }
    }
}

/** The thumbs down with its reason on every coach message. Twin of the Swift `AppMessageRow.notHelpfulMenu`. */
@Composable
private fun CoachNotHelpfulMenu(onAnswer: (String) -> Unit) {
    var menu by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    val notHelpful = stringResource(R.string.messages_coach_not_helpful)
    Box {
        Box(
            modifier = Modifier.size(28.dp).clip(CircleShape).clickable { menu = true }
                .semantics { contentDescription = notHelpful },
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Outlined.ThumbDown, contentDescription = null, tint = Palette.textTertiary,
                 modifier = Modifier.size(Metrics.iconSmall))
        }
        androidx.compose.material3.DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            androidx.compose.material3.DropdownMenuItem(
                text = { Text(stringResource(R.string.messages_coach_too_often)) },
                onClick = { menu = false; onAnswer("annoying") })
            androidx.compose.material3.DropdownMenuItem(
                text = { Text(stringResource(R.string.messages_coach_not_right)) },
                onClick = { menu = false; onAnswer("notTrue") })
        }
    }
}

/** The topic's icon, as the Swift `AppMessageKind.symbol`. */
private fun messageIcon(message: com.noop.core.CoreMessages.Row): ImageVector = when {
    message.kind == "night-missing" -> Icons.Outlined.Bedtime
    message.kind == "not-worn" -> Icons.Outlined.Watch
    message.kind == "resting-hr-up" -> Icons.Outlined.MonitorHeart
    message.kind == "sleep-debt" -> Icons.Outlined.Hotel
    message.kind == "goal-milestone" -> Icons.Outlined.Flag
    message.kind == "day-streak" -> Icons.Outlined.CalendarMonth
    message.kind == "personal-best" -> Icons.Outlined.EmojiEvents
    message.kind == "week-recap" -> Icons.Outlined.CalendarMonth
    message.kind == "year-letter" -> Icons.Outlined.CalendarMonth
    message.kind == "coach-question" -> Icons.AutoMirrored.Outlined.Help
    message.kind == "coach-pattern" -> Icons.Outlined.Link
    message.kind == "coach-plan" -> Icons.AutoMirrored.Outlined.DirectionsRun
    message.kind == "coach-suggestion" -> Icons.Outlined.AutoAwesome
    message.kind == "experiment-result" -> Icons.Outlined.Science
    // The tips (iOS lightbulb and sparkles), not the storage symbol their topic would give them.
    message.kind == "help-tip" -> Icons.Outlined.Lightbulb
    message.kind == "did-you-know" -> Icons.Outlined.AutoAwesome
    else -> topicIcon(message)
}

private fun topicIcon(message: com.noop.core.CoreMessages.Row): ImageVector = when (message.topic) {
    "strap" -> if (message.kind == "battery-full") Icons.Outlined.BatteryFull else Icons.Outlined.BatteryAlert
    "body" -> Icons.Outlined.Thermostat
    "activity" -> Icons.AutoMirrored.Outlined.DirectionsWalk
    "sleep" -> Icons.Outlined.Alarm
    "goals" -> Icons.Outlined.TrackChanges
    else -> Icons.Outlined.Storage
}

/** The per-kind icon — mirrors the Swift SF Symbol → Material mapping in the spec. */
private fun kindIcon(kind: UpdateKind): ImageVector = when (kind) {
    UpdateKind.DISMISSED_CARD -> Icons.Outlined.Layers
    UpdateKind.WHATS_NEW -> Icons.Outlined.AutoAwesome
    UpdateKind.READING -> Icons.Outlined.MonitorHeart
    UpdateKind.STRAP_ALERT -> Icons.Outlined.Warning
    // Distinct from WHATS_NEW's sparkle on purpose: this is something you have NOT got yet.
    UpdateKind.NEW_VERSION -> Icons.Outlined.Download
}

/** A per-kind tint drawn from the domain palette so each row reads in its own colour world.
 *  Mirrors the Swift `UpdateRow.tint`. */
private fun kindTint(kind: UpdateKind): Color = when (kind) {
    UpdateKind.DISMISSED_CARD -> Palette.textSecondary
    UpdateKind.WHATS_NEW -> Palette.accent
    UpdateKind.READING -> Palette.restColor
    UpdateKind.STRAP_ALERT -> Palette.statusWarning
    UpdateKind.NEW_VERSION -> Palette.accent
}

/** Tapping a row marks it read, then routes if it carries a deep link (else just stays open). */
private fun handleTap(
    item: UpdateItem,
    store: UpdateStore,
    onDeepLink: (String) -> Unit,
    onClose: () -> Unit,
) {
    store.markRead(item.id)
    // #984: resolved by UpdateStore.deepLinkTarget so the rule is testable (it also covers What's New
    // rows posted before this fix, which carry no deepLink of their own).
    val key = UpdateStore.deepLinkTarget(item) ?: return
    onDeepLink(key)
    onClose()
}

/** Restore a dismissed Today card: flip its flag back (so it reappears), drop the inbox item, and
 *  close so the card is on screen. */
private fun handleRestore(
    item: UpdateItem,
    store: UpdateStore,
    onRestore: (String) -> Unit,
    onClose: () -> Unit,
) {
    item.restorePayload?.let { onRestore(it) }
    store.remove(item.id)
    onClose()
}

/**
 * A letter as a full-screen page over whatever opened it: the inbox, or the app on opening (`popup` mode). "Talk about
 * it" opens a chat that starts with the letter, then [onTalk] leads to the coach.
 */
@Composable
fun CoachLetterDialog(store: UpdateStore, id: String, onTalk: (() -> Unit)?, onDismiss: () -> Unit) {
    // Read again whenever the inbox changes, so the coach's words written after the letter opened replace the app's.
    val revision = store.messagesRevision
    val loaded by androidx.compose.runtime.produceState<Pair<com.noop.core.CoreMessages.Letter, com.noop.core.CoreCoach.Identity?>?>(null, id, revision) {
        value = withContext(Dispatchers.IO) {
            val identity = com.noop.core.CoreCoach.identity()
            store.letter(id, identity?.name ?: "")?.let { it to identity }
        }
    }
    // "Talk about it" only while the coach is on and connected; without it nobody would answer.
    val canChat by androidx.compose.runtime.produceState(false) {
        value = withContext(Dispatchers.IO) { com.noop.core.CoreCoach.canChat() }
    }
    val (shown, identity) = loaded ?: return
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val appContext = androidx.compose.ui.platform.LocalContext.current.applicationContext
    NoopPageSurface(onDismissRequest = onDismiss) {
        // No "Talk about it" where the page that opened the letter cannot lead to the coach (null [onTalk]).
        CoachLetterPage(shown, identity, onTalk = if (!canChat || onTalk == null) null else ({
            scope.launch {
                withContext(Dispatchers.IO) { com.noop.core.CoreCoach.openLetter(shown.title, shown.paragraphs.joinToString("\n\n")) }
                onDismiss()
                onTalk?.invoke()
            }
        }), onClose = onDismiss, onAnswer = { yes ->
            // Kept on the letter and written to the journal for the day the letter asked about.
            scope.launch(Dispatchers.IO) {
                val a = store.answerLetterQuestion(id, yes) ?: return@launch
                com.noop.core.CoreJournal.answer(appContext, a.day, a.journalId, yes)
            }
        })
    }
}
