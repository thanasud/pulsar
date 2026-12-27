package com.noop.ui

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import android.view.WindowManager
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Sync
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.ble.LiveState
import com.noop.core.StudioText
import com.noop.ui.forge.rememberLive
import com.noop.ui.forge.steady

// The strap's history on the pages about the strap: "Sync now" with its state (iOS `SyncStatusSection`), the one-line
// card on Devices (iOS `DeviceSyncStatusCard`) and the screen kept on during a sync (iOS `SyncKeepAwake`).

@Composable
internal fun SyncStatusSection(vm: AppViewModel) {
    // The slow facts only, so a heartbeat does not draw the card again.
    val live = rememberLive(vm) { it.steady() }
    // The strap link is usable for a manual offload kick (matches WhoopBleClient.syncNow's own gate).
    // historyReady, not `bonded`: on a 5/MG the live-HR path sets `bonded` for a strap that has never
    // completed a handshake, so this button enabled itself and beginBackfill then declined it silently.
    val canSync = live.connected && live.bonded && live.historyReady && !live.backfilling
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        DevicesHead(
            stringResource(R.string.forge_hl_sync),
            trailing = stringResource(
                if (live.connected) {
                    if (live.bonded) R.string.forge_strap_connected else R.string.cx_pairing
                } else {
                    R.string.forge_first_offline
                },
            ),
        )

        NoopCard(tint = Palette.chargeColor) {
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                // Status line: an in-progress note while syncing (with the live chunk count), an honest
                // "not connected" pill, a last-synced read-out, else a "ready to sync"/"pairing" pill.
                when {
                    live.backfilling -> SyncingHistoryNote(chunks = live.syncChunksThisSession)
                    !live.connected -> StatePill(
                        title = uiString(R.string.l10n_health_screen_no_strap_connected_fb37b99e),
                        tone = StrandTone.Neutral,
                        showsDot = false,
                    )
                    live.lastSyncAt != null -> Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(Metrics.space8),
                    ) {
                        StatePill(title = uiString(R.string.l10n_health_screen_history_synced_8339779d), tone = StrandTone.Positive)
                        Text(
                            relativeAgoShown(live.lastSyncAt!!),
                            style = NoopType.footnote,
                            color = Palette.textSecondary,
                        )
                    }
                    else -> StatePill(
                        // Same condition as the button below it. Keyed on `bonded` this said "Ready to
                        // sync", not pulsing, directly above a DISABLED Sync now — on exactly the strap
                        // that cannot sync. Before the button was gated the two agreed (both wrong);
                        // gating one without the other is what made them contradict.
                        title = if (live.historyReady) uiString(R.string.cx_ready_to_sync) else uiString(R.string.cx_pairing),
                        tone = StrandTone.Accent,
                        showsDot = true,
                        pulsing = !live.historyReady,
                    )
                }

                // "Sync now" — routed through the unified NoopButton (Secondary, full-width) so the label
                // sits centred at the standard control height like every other primary control, matching
                // HealthView.swift's `NoopButton(..., kind: .secondary, fullWidth: true)`. Disabled unless
                // connected+bonded and not already syncing; the gated BLE entry point is a safe no-op
                // otherwise. (Total pending records are unknowable from the protocol, so no progress %.)
                // Read out here, not inside the semantics lambda: that lambda is not a composable and
                // cannot reach the resources.
                val syncDescription = stringResource(when {
                    canSync -> R.string.health_sync_now_a11y
                    live.backfilling -> R.string.health_sync_now_busy_a11y
                    else -> R.string.health_sync_now_nostrap_a11y
                })
                NoopButton(
                    text = if (live.backfilling) uiString(R.string.cx_syncing) else uiString(R.string.cx_sync_now),
                    leadingIcon = Icons.Filled.Sync,
                    kind = NoopButtonKind.Secondary,
                    fullWidth = true,
                    enabled = canSync,
                    modifier = Modifier.semantics { contentDescription = syncDescription },
                    onClick = { vm.syncNow() },
                )

                Text(
                    syncHelperText(live),
                    style = NoopType.footnote,
                    color = Palette.textTertiary,
                )
            }
        }
    }
}

/** The line below the button: what the state means (syncing, offline, pairing, ready), as iOS's `helperText`. */
private fun syncHelperText(live: LiveState): String = when {
    live.backfilling -> StudioText.t("Pulling your strap's stored history. This drains oldest-first; a deep backlog now continues automatically across passes instead of waiting between syncs.")
    !live.connected -> StudioText.t("Connect your strap to sync its stored history. Until then, only imported data shows here.")
    // historyReady, not `bonded`: the live-HR path sets `bonded` for a 5/MG that never completed a handshake. Same
    // condition as the button and the pill, so all three agree.
    !live.historyReady -> StudioText.t("Finishing the pairing handshake. Sync now becomes available once the strap is paired.")
    else -> StudioText.t("Syncs your strap's stored history right away, instead of waiting for the next automatic sync.")
}

/** How the strap's history stands, in one line above the devices (iOS `DeviceSyncStatusCard`). Nothing when unknown. */
@Composable
internal fun DeviceSyncStatusCard(state: SyncChipState) {
    when (state) {
        is SyncChipState.Syncing -> StatusCard(
            Icons.Filled.Sync, Palette.accent,
            if (state.chunks > 0) StudioText.t("Syncing… %lld chunks", state.chunks) else StudioText.t("Syncing…"),
            StudioText.t("Syncing strap history, %lld chunks", state.chunks))
        is SyncChipState.Synced -> StatusCard(
            Icons.Filled.CheckCircle, Palette.statusPositive, StudioText.t("Synced %@ ago", state.agoText),
            StudioText.t("Strap history synced %@ ago", state.agoText))
        SyncChipState.ExperimentalLive -> {
            val text = StudioText.t("Connected; strap history sync is experimental on this strap")
            StatusCard(Icons.Filled.CheckCircle, Palette.textSecondary, text, text)
        }
        SyncChipState.Hidden -> Unit
    }
}

@Composable
private fun StatusCard(icon: ImageVector, tint: Color, detail: String, spoken: String) {
    NoopCard {
        Row(Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = spoken },
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(24.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(stringResource(R.string.forge_hl_strap_history), style = NoopType.headline, color = Palette.textPrimary)
                Text(detail, style = NoopType.subhead, color = Palette.textSecondary)
            }
        }
    }
}

/** "Keep screen on while syncing": off until switched on, under the iPhone's key. */
internal object SyncKeepScreenOn {
    const val KEY = "syncKeepScreenOn"
    fun isOn(context: Context): Boolean = NoopPrefs.of(context).getBoolean(KEY, false)
    fun set(context: Context, on: Boolean) = NoopPrefs.of(context).edit().putBoolean(KEY, on).apply()
}

/**
 * Holds the screen awake for as long as a history sync runs, whatever started it. On the window's own flag, not the
 * view's `keepScreenOn`: that one belongs to the workout and capture pages, and a sync ending must not release theirs.
 */
@Composable
internal fun KeepScreenOnWhileSyncing(viewModel: AppViewModel) {
    val context = LocalContext.current
    val syncing = rememberLive(viewModel) { it.backfilling }
    var on by remember { mutableStateOf(SyncKeepScreenOn.isOn(context)) }
    DisposableEffect(context) {
        val prefs = NoopPrefs.of(context)
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
            if (key == SyncKeepScreenOn.KEY) on = SyncKeepScreenOn.isOn(context)
        }
        prefs.registerOnSharedPreferenceChangeListener(listener)
        onDispose { prefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }
    DisposableEffect(syncing && on) {
        val window = if (syncing && on) context.activity()?.window else null
        window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        onDispose { window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) }
    }
}

private tailrec fun Context.activity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.activity()
    else -> null
}
