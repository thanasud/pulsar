package com.noop.ui.forge

import android.content.Context
import android.view.accessibility.AccessibilityManager
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.CoreThreads
import com.noop.core.CoreUndoDelete
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Writes a waiting delete even after its screen is gone: a screen's own scope ends with it, and a delete that the
 * wearer left the screen on must still happen.
 */
private val undoScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

/**
 * The one undo bar every delete shows (decision 7, 2026-12-17; iOS `ForgeUndoQueue`): "Deleted: Oats, 80 g · Undo"
 * at the bottom of the screen for as long as the core says (`undo.policy`, about five seconds). Nothing is deleted
 * while the bar stands. The screen hides the item at once, and the delete is written when the bar goes: after its
 * time, when another delete takes its place, when the screen goes away or the app stops. Undo shows the item again
 * exactly as it was, since nothing was removed (its Health Connect record included). A failed delete shows the item
 * again and says so.
 *
 * Adopting it on a screen:
 * ```
 * val undo = rememberForgeUndoState()
 * var hidden by remember { mutableStateOf(emptySet<String>()) }
 * ...
 * hidden = hidden + row.id                                    // the screen hides the row itself
 * undo.offer(context.getString(R.string.forge_b_deleted, row.name),
 *            failure = context.getString(R.string.forge_b_not_deleted_entry),
 *            undo = { hidden = hidden - row.id },
 *            commit = { withContext(Dispatchers.IO) { store.delete(row.id) } })  // true when written
 * ...
 * Box { page(); ForgeUndoBarHost(undo, Modifier.align(Alignment.BottomCenter)) }
 * ```
 * A confirmation comes first only where [CoreUndoDelete.needsConfirmation] says so (a whole meal of several dishes,
 * several workouts).
 */
@Stable
class ForgeUndoState internal constructor(private val context: Context) {
    data class Notice(val id: Long, val message: String, val canUndo: Boolean)

    var notice by mutableStateOf<Notice?>(null)
        private set

    private class Pending(val notice: Notice, val screenReader: Boolean, val undo: () -> Unit,
                          val commit: suspend () -> Boolean, val failure: String) {
        val id: Long get() = notice.id
    }

    private var pending: Pending? = null
    private var timer: Job? = null
    private var counter = 0L

    /**
     * Shows the bar for a delete the screen has already hidden. [commit] writes it and answers whether it was
     * written; [undo] shows the item again, on Undo and after a failed write. A delete still waiting is written first.
     */
    fun offer(message: String, failure: String, undo: () -> Unit, commit: suspend () -> Boolean) {
        commitNow()
        val screenReader = (context.getSystemService(Context.ACCESSIBILITY_SERVICE) as? AccessibilityManager)
            ?.isTouchExplorationEnabled == true
        val next = Pending(Notice(++counter, message, canUndo = true), screenReader, undo, commit, failure)
        pending = next
        show(next)
    }

    /** Takes the waiting delete back. */
    fun undo() {
        val waiting = pending ?: return
        timer?.cancel()
        pending = null
        notice = null
        waiting.undo()
    }

    /** Writes the waiting delete now. */
    fun commitNow() {
        val waiting = pending ?: return
        timer?.cancel()
        pending = null
        if (notice?.id == waiting.id) notice = null
        undoScope.launch {
            val written = runCatching { waiting.commit() }.getOrDefault(false)
            if (!written) {
                waiting.undo()
                // A later delete may be waiting on the bar by now: the failure takes the bar for its time, and that
                // delete's bar and timer come back afterwards (`show`), so it still can be undone and still is written.
                show(Notice(++counter, waiting.failure, canUndo = false), commitsOnExpiry = false) {
                    CoreUndoDelete.policy(CoreUndoDelete.FOOD_ENTRY).failureSeconds
                }
            }
        }
    }

    private fun show(waiting: Pending) {
        show(waiting.notice, commitsOnExpiry = true) {
            CoreUndoDelete.policy(CoreUndoDelete.FOOD_ENTRY, 1, waiting.screenReader).seconds
        }
    }

    /** The bar is there at once; how long it stands is asked behind it ([seconds] asks the core and blocks). */
    private fun show(next: Notice, commitsOnExpiry: Boolean, seconds: () -> Double) {
        timer?.cancel()
        notice = next
        timer = undoScope.launch {
            delay((withContext(CoreThreads.store) { seconds() } * 1000).toLong())
            if (notice?.id != next.id) return@launch
            if (commitsOnExpiry) commitNow()
            else pending?.let { show(it) } ?: run { notice = null }
        }
    }
}

/** A bar state for this screen; it survives recomposition, not the screen. */
@Composable
fun rememberForgeUndoState(): ForgeUndoState {
    val context = LocalContext.current.applicationContext
    return remember { ForgeUndoState(context) }
}

/**
 * The bar at the bottom of a screen: what was deleted and Undo, or a failed delete's notice. Writes a waiting delete
 * when the screen goes away or the app stops. Calm chrome: a raised surface, no glow. A sheet over a screen that hosts
 * the same state passes `commitsOnLeave = false`: closing the sheet leaves the bar to the screen below (iOS likewise).
 */
@Composable
fun ForgeUndoBarHost(state: ForgeUndoState, modifier: Modifier = Modifier, commitsOnLeave: Boolean = true) {
    val lifecycleOwner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    DisposableEffect(state, lifecycleOwner) {
        val observer = androidx.lifecycle.LifecycleEventObserver { _, event ->
            if (event == androidx.lifecycle.Lifecycle.Event.ON_STOP) state.commitNow()
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
            if (commitsOnLeave) state.commitNow()
        }
    }
    // The last notice stays drawn while the bar slides away.
    var shown by remember { mutableStateOf<ForgeUndoState.Notice?>(null) }
    state.notice?.let { shown = it }
    val colors = Forge.colors
    val shape = RoundedCornerShape(ForgeMetrics.groupedRadius)
    AnimatedVisibility(visible = state.notice != null, modifier = modifier,
                       enter = slideInVertically { it } + fadeIn(), exit = slideOutVertically { it } + fadeOut()) {
        val notice = shown ?: return@AnimatedVisibility
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)
                .shadow(8.dp, shape, clip = false)
                .background(colors.surfaceTop, shape)
                .border(1.dp, colors.border, shape)
                .heightIn(min = 52.dp)
                .padding(start = 16.dp, end = 4.dp)
                .semantics { liveRegion = LiveRegionMode.Polite },
            verticalAlignment = Alignment.CenterVertically) {
            Text(notice.message, style = Forge.type.subhead, color = colors.text, maxLines = 2,
                 modifier = Modifier.weight(1f))
            if (notice.canUndo) {
                TextButton(onClick = state::undo, modifier = Modifier.heightIn(min = 48.dp)) {
                    Text(stringResource(R.string.forge_b_undo), style = Forge.type.subhead, color = colors.accent,
                         fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
}
