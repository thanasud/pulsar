package com.noop.ui.forge

import android.text.format.DateUtils
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bluetooth
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.ui.AppViewModel
import com.noop.ui.Metrics
import com.noop.ui.NoopType
import com.noop.ui.Palette
import com.noop.ui.StrandAlpha
import com.noop.ui.frostedCardSurface
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import org.json.JSONObject

/**
 * The strap's one clock on Today (Forge round 2026-12-17, item 4), as iOS's `ForgeStrapClock`: the warning card ticks
 * it every minute and whenever the link changes, and the line under the rings reads the strap again on each tick with
 * the same `nowSec`, so "No data from your strap since" and the card stand on one moment.
 */
internal object StrapClock {
    private val _nowSec = kotlinx.coroutines.flow.MutableStateFlow(0L)
    /** The moment of the last tick, epoch seconds; 0 before the first. */
    val nowSec: kotlinx.coroutines.flow.StateFlow<Long> = _nowSec

    fun tick(): Long = (System.currentTimeMillis() / 1000).also { _nowSec.value = it }
}

/** The core's `StrapSyncWarning` as the `strap.syncHealth` op sends it. */
internal data class StrapSyncWarning(val kind: String, val cause: String, val sinceSec: Long?, val urgent: Boolean,
                                     /** The core's own words, for a cause that has none here. */
                                     val title: String? = null, val detail: String? = null) {
    /** The Bluetooth state the warning stands for, or null when it is about the strap. */
    val radio: com.noop.ble.StrapRadio?
        get() = when (cause) {
            "bluetoothOff" -> com.noop.ble.StrapRadio.OFF
            "bluetoothNotAllowed" -> com.noop.ble.StrapRadio.NOT_ALLOWED
            "bluetoothUnsupported" -> com.noop.ble.StrapRadio.UNSUPPORTED
            else -> null
        }

    companion object {
        fun parse(json: String?): StrapSyncWarning? {
            if (json == null || json == "null") return null
            return runCatching {
                val o = JSONObject(json)
                StrapSyncWarning(o.getString("kind"), o.getString("cause"),
                    if (o.has("sinceSec") && !o.isNull("sinceSec")) o.getLong("sinceSec") else null,
                    o.optBoolean("urgent"),
                    if (o.has("title")) o.getString("title") else null, if (o.has("detail")) o.getString("detail") else null)
            }.getOrNull()
        }
    }
}

/**
 * Today's warning when the strap's data stops arriving, as iOS's `StrapSyncWarningCard`: the rule is the core's
 * (`StrapSyncHealth`), the link facts are this client's, the store says when history last came. Re-read every
 * minute and whenever the link changes.
 */
@Composable
internal fun StrapSyncWarningCard(viewModel: AppViewModel, onOpenDevices: () -> Unit) {
    val connected = rememberLive(viewModel) { it.connected }
    // Bluetooth switched on or off, or allowed: read again at once, so the card goes with its cause.
    val radio = com.noop.ui.rememberStrapRadio()
    var warning by remember { mutableStateOf<StrapSyncWarning?>(null) }
    LaunchedEffect(connected, radio) {
        while (true) {
            // One tick of the strap clock: the card and the line under the rings read the strap at this moment.
            val nowSec = StrapClock.tick()
            warning = withContext(Dispatchers.IO) {
                StrapSyncWarning.parse(runCatching {
                    val args = runCatching { JSONObject(viewModel.ble.strapLinkFactsJson()) }.getOrDefault(JSONObject())
                        .put("nowSec", nowSec)
                    com.noop.core.SwiftCore.call("strap.syncHealth", args.toString())
                }.getOrNull())
            }
            delay(60_000)
        }
    }
    AnimatedVisibility(visible = warning != null) {
        val w = warning ?: return@AnimatedVisibility
        val context = LocalContext.current
        val since = w.sinceSec?.let {
            DateUtils.formatDateTime(context, it * 1000,
                DateUtils.FORMAT_SHOW_WEEKDAY or DateUtils.FORMAT_ABBREV_WEEKDAY or DateUtils.FORMAT_SHOW_DATE or
                    DateUtils.FORMAT_ABBREV_MONTH or DateUtils.FORMAT_NO_YEAR or DateUtils.FORMAT_SHOW_TIME)
        }
        val outOfRange = w.kind == "outOfRange"
        // The card names the cause the core judged, not the state of this moment: one reading behind title and button.
        val noBluetooth = w.radio
        val bluetoothWords = noBluetooth?.let { remember(it) { com.noop.ui.StrapRadioWords.of(it) } }
        val fixBluetooth = com.noop.ui.rememberStrapRadioFix(noBluetooth ?: com.noop.ble.StrapRadio.UNKNOWN)
        val lines = buildList {
            when {
                noBluetooth != null -> bluetoothWords?.let { add(it.detail) }
                w.detail != null -> add(w.detail)
                outOfRange -> add(since?.let { stringResource(R.string.strap_sync_last_contact, it) }
                    ?: stringResource(R.string.strap_sync_bring_close))
                w.cause == "pairingRefused" -> add(stringResource(R.string.strap_sync_pairing_refused))
                w.cause == "locked" -> {
                    add(stringResource(R.string.strap_access_locked_detail))
                    add(stringResource(R.string.strap_access_strap_lab))
                }
                else -> {
                    add(since?.let { stringResource(R.string.strap_sync_none_since, it) }
                        ?: stringResource(R.string.strap_sync_none_yet))
                    add(stringResource(R.string.strap_sync_retry_hint))
                }
            }
            if (w.urgent && !outOfRange && noBluetooth != com.noop.ble.StrapRadio.UNSUPPORTED) add(stringResource(R.string.strap_sync_urgent))
        }
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(Metrics.cardRadius))
                .frostedCardSurface(tint = Palette.statusWarning, cornerRadius = Metrics.cardRadius)
                .padding(Metrics.space14),
            verticalArrangement = Arrangement.spacedBy(Metrics.space12),
        ) {
            Row(horizontalArrangement = Arrangement.spacedBy(Metrics.space12), verticalAlignment = Alignment.Top) {
                Box(
                    modifier = Modifier.size(30.dp).clip(CircleShape)
                        .background(Palette.statusWarning.copy(alpha = StrandAlpha.warningFill)),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(if (outOfRange || noBluetooth != null) Icons.Filled.Bluetooth else Icons.Filled.Warning, contentDescription = null,
                        tint = Palette.statusWarning)
                }
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(bluetoothWords?.title ?: w.title ?: stringResource(when {
                        outOfRange -> R.string.strap_sync_title_out_of_range
                        w.cause == "locked" -> R.string.strap_access_locked_title
                        else -> R.string.strap_sync_title_no_history
                    }),
                        style = NoopType.headline, color = Palette.textPrimary)
                    Text(lines.joinToString(" "), style = NoopType.subhead, color = Palette.textSecondary)
                }
            }
            if (noBluetooth != null) {
                bluetoothWords?.button?.let { label ->
                    OutlinedButton(onClick = fixBluetooth) { Text(label, color = Palette.statusWarningForeground) }
                }
            } else if (w.cause == "locked") {
                // Reconnecting does not help a locked strap; the firmware page says what does.
                val uriHandler = androidx.compose.ui.platform.LocalUriHandler.current
                OutlinedButton(onClick = { uriHandler.openUri(STRAP_ACCESS_HELP_URL) }) {
                    Text(stringResource(R.string.strap_access_what_to_do), color = Palette.statusWarningForeground)
                }
            } else if (!outOfRange && w.cause != "pairingRefused") {
                // An explicit Connect: one fresh handshake even while it is switched off (`WhoopBleClient.connect`).
                Button(onClick = { viewModel.connect() },
                    colors = ButtonDefaults.buttonColors(containerColor = Palette.statusWarning)) {
                    Icon(Icons.Filled.Refresh, contentDescription = null)
                    Text(stringResource(R.string.strap_sync_reconnect), modifier = Modifier.padding(start = 8.dp))
                }
            } else {
                OutlinedButton(onClick = onOpenDevices) {
                    Text(stringResource(R.string.strap_sync_open_devices), color = Palette.statusWarningForeground)
                }
            }
        }
    }
}

/** The public page about the firmware, the Swift `StrapHistoryAccess.helpURL`. */
internal const val STRAP_ACCESS_HELP_URL = "https://dx23876.github.io/forge/firmware/"

/**
 * A calm note naming whether the strap gives its stored history (`strap.historyAccess`), as iOS's
 * `StrapHistoryAccessNote`. Draws nothing for "open".
 */
@Composable
internal fun StrapHistoryAccessNote(access: String, modifier: Modifier = Modifier) {
    val (title, detail) = when (access) {
        "locked" -> R.string.strap_access_locked_title to R.string.strap_access_locked_detail
        "held_back" -> R.string.strap_access_held_back_title to R.string.strap_access_held_back_detail
        "may_lock" -> R.string.strap_access_may_lock_title to R.string.strap_access_may_lock_detail
        else -> return
    }
    val uriHandler = androidx.compose.ui.platform.LocalUriHandler.current
    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        Text(stringResource(title), style = NoopType.subhead,
            color = if (access == "may_lock") Palette.textPrimary else ForgeTokens.StrandPalette.statusWarningForeground.resolve())
        Text(stringResource(detail) + if (access == "locked") " " + stringResource(R.string.strap_access_strap_lab) else "",
            style = NoopType.footnote, color = Palette.textSecondary)
        androidx.compose.material3.TextButton(onClick = { uriHandler.openUri(STRAP_ACCESS_HELP_URL) },
            contentPadding = androidx.compose.foundation.layout.PaddingValues(0.dp)) {
            Text(stringResource(R.string.strap_access_what_to_do), style = NoopType.footnote)
        }
    }
}
