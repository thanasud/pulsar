package com.noop.ui.forge

import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.FormatListBulleted
import androidx.compose.material.icons.rounded.AddCircle
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.CalendarMonth
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.DragHandle
import androidx.compose.material.icons.rounded.FitnessCenter
import androidx.compose.material.icons.rounded.GridView
import androidx.compose.material.icons.rounded.Insights
import androidx.compose.material.icons.rounded.Lightbulb
import androidx.compose.material.icons.rounded.LocalHospital
import androidx.compose.material.icons.rounded.MonitorHeart
import androidx.compose.material.icons.rounded.Nightlight
import androidx.compose.material.icons.rounded.RemoveCircle
import androidx.compose.material.icons.rounded.ShowChart
import androidx.compose.material.icons.rounded.TouchApp
import androidx.compose.material.icons.rounded.ViewWeek
import androidx.compose.material.icons.rounded.WaterDrop
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.CorePageLayout
import com.noop.ui.NoopPrefs
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

// Arranging Sleep, Training and Health by holding a card (memory coach plan 2026-12-12, package 9; Training since #96),
// as iOS's `ForgePageArrange.swift`: hold a section and the page turns into its sections as cards; drag one past
// another to move it, the minus hides it, hidden ones wait at the bottom with a plus, Done ends. The rule is the
// core's `PageSectionLayout` (`CorePageLayout`).

/** The pages' layouts as last read, for the process: a page drawn again starts in the wearer's order at once, as the
 *  iPhone's stores do, instead of drawing the default order and then jumping. */
private object PageArrangeCache {
    val layouts = java.util.concurrent.ConcurrentHashMap<String, CorePageLayout.Layout>()
    /** One layout call at a time: two parallel read-modify-writes of the stored lists overwrote each other. */
    val calls = kotlinx.coroutines.sync.Mutex()
}

/** One page's arrangement while it is on screen: the layout and whether it is being arranged. */
@Stable
internal class PageArrangeState(val page: String) {
    var layout by mutableStateOf(PageArrangeCache.layouts[page] ?: CorePageLayout.standard(page))
    /** Whether [layout] is the stored one; until then the page draws no sections and cannot be arranged. */
    var loaded by mutableStateOf(PageArrangeCache.layouts.containsKey(page))
    var arranging by mutableStateOf(false)
    /** A layout call is under way; a drag waits for it before it moves the card again. */
    var pending = false

    /** The sections to draw: none until the stored layout is read. */
    val shown: List<String> get() = if (loaded) layout.visible else emptyList()

    fun settle(next: CorePageLayout.Layout) {
        layout = next
        loaded = true
        PageArrangeCache.layouts[page] = next
    }
}

/** The page's arrangement, read off the main thread: a core call there can wait on work that needs that same thread. */
@Composable
internal fun rememberPageArrange(page: String): PageArrangeState {
    val context = LocalContext.current
    val state = remember(page) { PageArrangeState(page) }
    LaunchedEffect(page) {
        state.settle(withContext(Dispatchers.IO) { PageArrangeCache.calls.withLock { CorePageLayout.load(context, page) } })
    }
    return state
}

/** Starts arranging [state]'s page once its stored layout is read, and marks the hint as seen. */
private fun startArranging(context: android.content.Context, state: PageArrangeState): Boolean {
    if (!state.loaded) return false
    NoopPrefs.of(context).edit().putBoolean(CorePageLayout.HINT_SEEN_KEY, true).apply()
    state.arranging = true
    return true
}

/**
 * Holding this section for half a second starts arranging its page, as iOS's `forgeArrangeHold`. The hold is watched
 * without taking the touch, so taps, scrolling and the section's own buttons go on working; TalkBack gets the same as
 * an action.
 */
internal fun Modifier.arrangeHold(state: PageArrangeState): Modifier = composed {
    val context = LocalContext.current
    val haptics = LocalHapticFeedback.current
    val label = stringResource(R.string.forge_tr_arrange_page)
    fun start() {
        if (startArranging(context, state)) haptics.performHapticFeedback(HapticFeedbackType.LongPress)
    }
    semantics { customActions = listOf(CustomAccessibilityAction(label) { start(); true }) }
        .pointerInput(state) {
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                val held = withTimeoutOrNull(viewConfiguration.longPressTimeoutMillis) {
                    while (true) {
                        val e = awaitPointerEvent(PointerEventPass.Initial)
                        val c = e.changes.firstOrNull { it.id == down.id } ?: break
                        if (!c.pressed || (c.position - down.position).getDistance() > viewConfiguration.touchSlop) break
                    }
                } == null
                if (!held) return@awaitEachGesture
                start()
                // The finger's lift belongs to the hold, not to a tap on what lies under it.
                while (true) {
                    val e = awaitPointerEvent(PointerEventPass.Initial)
                    val c = e.changes.firstOrNull { it.id == down.id } ?: break
                    c.consume()
                    if (!c.pressed) break
                }
            }
        }
}

/** The page while it is being arranged: its sections as cards in their order, the hidden ones under them. */
@Composable
internal fun ForgeArrangeBoard(state: PageArrangeState, tint: Color = Forge.colors.accent) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val haptics = LocalHapticFeedback.current
    val colors = Forge.colors
    val page = state.page
    // Serialised, and the board takes each answer before the next drag step reads its neighbours.
    fun apply(change: () -> CorePageLayout.Layout) {
        state.pending = true
        scope.launch {
            try {
                state.settle(withContext(Dispatchers.IO) { PageArrangeCache.calls.withLock { change() } })
            } finally {
                state.pending = false
            }
        }
    }
    val layout = state.layout
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.rowSpacing)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.forge_tr_arrange_page), style = Forge.type.headline, color = colors.text,
                 modifier = Modifier.weight(1f))
            if (!layout.isDefault) {
                Text(stringResource(R.string.forge_tr_arrange_reset), style = Forge.type.body, color = colors.textSecondary,
                     modifier = Modifier.clickable(role = Role.Button) { apply { CorePageLayout.reset(context, page) } }
                         .padding(horizontal = ForgeMetrics.space2, vertical = ForgeMetrics.rowSpacing))
            }
            Text(stringResource(R.string.l10n_today_screen_done_e9b450d1),
                 style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = tint,
                 modifier = Modifier.clickable(role = Role.Button) { state.arranging = false }
                     .padding(start = ForgeMetrics.space2, top = ForgeMetrics.rowSpacing, bottom = ForgeMetrics.rowSpacing))
        }
        Text(stringResource(R.string.forge_arrange_drag), style = Forge.type.caption, color = colors.textSecondary)
        val visible = layout.visible
        visible.forEachIndexed { index, id ->
            androidx.compose.runtime.key(id) {
                var rowHeight by remember { mutableFloatStateOf(1f) }
                var carried by remember { mutableFloatStateOf(0f) }
                var lifted by remember { mutableStateOf(false) }
                val earlier = stringResource(R.string.forge_vt_earlier)
                val later = stringResource(R.string.forge_vt_later)
                ArrangeRow(page, id, hidden = false, tint = tint,
                           modifier = Modifier
                               .onSizeChanged { rowHeight = it.height.toFloat().coerceAtLeast(1f) }
                               .graphicsLayer {
                                   translationY = carried
                                   if (lifted) { scaleX = 1.03f; scaleY = 1.03f }
                               }
                               .rotate(if (lifted) 0f else if (index % 2 == 0) 0.6f else -0.6f)
                               .semantics {
                                   customActions = listOf(
                                       CustomAccessibilityAction(earlier) { apply { CorePageLayout.step(context, page, id, true) }; true },
                                       CustomAccessibilityAction(later) { apply { CorePageLayout.step(context, page, id, false) }; true })
                               },
                           handle = Modifier.pointerInput(id) {
                               detectDragGestures(
                                   onDragStart = { lifted = true; carried = 0f },
                                   onDragEnd = { lifted = false; carried = 0f },
                                   onDragCancel = { lifted = false; carried = 0f },
                                   onDrag = { change, amount ->
                                       change.consume()
                                       carried += amount.y
                                       // Past half a card, the carried one trades places with its neighbour, once
                                       // the last trade has landed: its neighbours are read from the stored order.
                                       if (state.pending) return@detectDragGestures
                                       val now = state.layout.visible
                                       val at = now.indexOf(id)
                                       if (carried > rowHeight / 2 && at < now.lastIndex) {
                                           carried -= rowHeight
                                           haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                           apply { CorePageLayout.move(context, page, id, now[at + 1]) }
                                       } else if (carried < -rowHeight / 2 && at > 0) {
                                           carried += rowHeight
                                           haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                           apply { CorePageLayout.move(context, page, id, now[at - 1]) }
                                       }
                                   })
                           },
                           onToggle = { apply { CorePageLayout.setHidden(context, page, id, true) } })
            }
        }
        if (layout.hiddenInOrder.isNotEmpty()) {
            Text(stringResource(R.string.forge_arrange_hidden), style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold),
                 color = colors.textSecondary, modifier = Modifier.padding(top = ForgeMetrics.space2))
            layout.hiddenInOrder.forEach { id ->
                ArrangeRow(page, id, hidden = true, tint = tint, modifier = Modifier, handle = Modifier,
                           onToggle = { apply { CorePageLayout.setHidden(context, page, id, false) } })
            }
        }
    }
}

@Composable
private fun ArrangeRow(page: String, id: String, hidden: Boolean, tint: Color, modifier: Modifier, handle: Modifier,
                       onToggle: () -> Unit) {
    val colors = Forge.colors
    val (title, icon) = sectionLabel(page, id)
    val hiddenWord = stringResource(R.string.forge_arrange_hidden)
    val toggleWord = stringResource(if (hidden) R.string.forge_tr_arrange_show else R.string.forge_tr_arrange_hide)
    // One TalkBack stop per card, carrying its name, state and moves; the minus or plus stays its own button.
    ForgeCard(modifier.fillMaxWidth().semantics(mergeDescendants = true) { if (hidden) stateDescription = hiddenWord },
              contentPadding = ForgeMetrics.space1) {
        Row(Modifier.fillMaxWidth().padding(horizontal = ForgeMetrics.space2), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(44.dp).clickable(role = Role.Button, onClickLabel = toggleWord, onClick = onToggle),
                contentAlignment = Alignment.Center) {
                Icon(if (hidden) Icons.Rounded.AddCircle else Icons.Rounded.RemoveCircle, contentDescription = toggleWord,
                     tint = if (hidden) tint else ForgeTokens.Color.systemRed.resolve(), modifier = Modifier.size(24.dp))
            }
            Icon(icon, contentDescription = null, tint = if (hidden) colors.textTertiary else tint,
                 modifier = Modifier.size(22.dp))
            Spacer(Modifier.width(ForgeMetrics.space3))
            Text(title, style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold),
                 color = if (hidden) colors.textSecondary else colors.text, modifier = Modifier.weight(1f))
            if (!hidden) {
                Box(handle.size(44.dp), contentAlignment = Alignment.Center) {
                    Icon(Icons.Rounded.DragHandle, contentDescription = null, tint = colors.textTertiary)
                }
            }
        }
    }
}

/** A section's name and icon on the board, the same words as its heading on the page and as iOS's board. */
@Composable
private fun sectionLabel(page: String, id: String): Pair<String, ImageVector> = when (page to id) {
    CorePageLayout.SLEEP to "week" -> stringResource(R.string.forge_tr_your_week) to Icons.Rounded.CalendarMonth
    CorePageLayout.SLEEP to "stages" -> stringResource(R.string.forge_sl_stages) to Icons.Rounded.Insights
    CorePageLayout.SLEEP to "night" -> stringResource(R.string.forge_last_night) to Icons.Rounded.Nightlight
    CorePageLayout.SLEEP to "details" -> stringResource(R.string.forge_sl_shaped) to Icons.Rounded.Insights
    CorePageLayout.SLEEP to "tonight" -> stringResource(R.string.forge_sl_tonight) to Icons.Rounded.Bedtime
    CorePageLayout.SLEEP to "history" -> stringResource(R.string.forge_sl_history) to Icons.Rounded.CalendarMonth
    CorePageLayout.TRAINING to CorePageLayout.ADVICE -> stringResource(R.string.forge_tg_overline) to Icons.Rounded.Lightbulb
    CorePageLayout.TRAINING to CorePageLayout.PLANS -> stringResource(R.string.forge_tr_your_plans) to Icons.Rounded.CalendarMonth
    CorePageLayout.TRAINING to CorePageLayout.LIBRARY ->
        stringResource(R.string.forge_tr_plan_library) to Icons.AutoMirrored.Rounded.FormatListBulleted
    CorePageLayout.TRAINING to CorePageLayout.MUSCLES -> stringResource(R.string.forge_report_muscles) to Icons.Rounded.FitnessCenter
    CorePageLayout.TRAINING to CorePageLayout.BODY -> stringResource(R.string.forge_tr_section_body) to Icons.Rounded.LocalHospital
    CorePageLayout.TRAINING to CorePageLayout.WEEK -> stringResource(R.string.forge_tr_your_week) to Icons.Rounded.ViewWeek
    CorePageLayout.HEALTH to "vitals" -> stringResource(R.string.forge_health_vitals) to Icons.Rounded.MonitorHeart
    CorePageLayout.HEALTH to "cycle" -> stringResource(R.string.forge_w_cycle) to Icons.Rounded.WaterDrop
    CorePageLayout.HEALTH to "longTerm" -> stringResource(R.string.forge_health_long_term) to Icons.Rounded.ShowChart
    CorePageLayout.HEALTH to "areas" -> stringResource(R.string.forge_hh_areas) to Icons.Rounded.GridView
    else -> id to Icons.Rounded.GridView
}

/**
 * The quiet way in at the page's foot, as iOS's `ForgeArrangeFoot`: works when nothing can be held (a hidden section, a
 * night not recorded yet) and is a plain button for TalkBack, which cannot reach the hold's action on a section.
 */
@Composable
internal fun ForgeArrangeFoot(state: PageArrangeState) {
    val context = LocalContext.current
    val colors = Forge.colors
    Row(Modifier.fillMaxWidth().heightIn(min = 44.dp)
            .clickable(role = Role.Button) { startArranging(context, state) },
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.DragHandle, contentDescription = null, tint = colors.textSecondary, modifier = Modifier.size(16.dp))
        Spacer(Modifier.width(ForgeMetrics.space2))
        Text(stringResource(R.string.forge_tr_arrange_page), style = Forge.type.caption, color = colors.textSecondary)
    }
}

/** The one hint that cards can be held, on every page that can be arranged, until closed or a page was arranged. */
@Composable
internal fun ForgeArrangeHint() {
    val context = LocalContext.current
    val prefs = remember(context) { NoopPrefs.of(context) }
    var seen by remember { mutableStateOf(prefs.getBoolean(CorePageLayout.HINT_SEEN_KEY, false)) }
    if (seen) return
    val colors = Forge.colors
    ForgeCard(Modifier.fillMaxWidth(), contentPadding = ForgeMetrics.space3) {
        Row(verticalAlignment = Alignment.Top) {
            Icon(Icons.Rounded.TouchApp, contentDescription = null, tint = colors.accent, modifier = Modifier.size(20.dp))
            Spacer(Modifier.width(ForgeMetrics.space3))
            Text(stringResource(R.string.forge_arrange_hint), style = Forge.type.caption, color = colors.textSecondary,
                 modifier = Modifier.weight(1f))
            Box(Modifier.size(32.dp).clickable(role = Role.Button) {
                prefs.edit().putBoolean(CorePageLayout.HINT_SEEN_KEY, true).apply()
                seen = true
            }, contentAlignment = Alignment.Center) {
                Icon(Icons.Rounded.Close, contentDescription = stringResource(R.string.l10n_devices_screen_close_bbfa773e), tint = colors.textTertiary,
                     modifier = Modifier.size(16.dp))
            }
        }
    }
}
