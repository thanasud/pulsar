package com.noop.ui.forge

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.CoreEcg
import com.noop.ui.AppViewModel
import com.noop.ui.NoopPrefs

/**
 * Fork (DX23876): recording an ECG, after iOS `EcgReadingSheet`: the notice once, the setup, the running reading, the
 * result. The way out of a running reading is Stop; leaving would let the strap record out of sight.
 */
@Composable
internal fun ForgeEcgCapturePage(viewModel: AppViewModel, onSaved: () -> Unit, onClose: () -> Unit, infoButton: @Composable () -> Unit) {
    val context = LocalContext.current
    val session = viewModel.ble.ecgReading
    val state by session.state.collectAsState()
    // Read so the Start button follows the link.
    val live by viewModel.ble.state.collectAsState()
    val ready = live.connected && session.isReady
    val prefs = remember { NoopPrefs.of(context) }
    var consent by remember { mutableStateOf(prefs.getString(ECG_CONSENT_KEY, "") == ECG_CONSENT_VERSION) }
    var wrist by remember { mutableStateOf(if (prefs.getInt(ECG_WRIST_KEY, WRIST_LEFT) == WRIST_RIGHT) "right" else "left") }
    fun close() { session.reset(); onSaved(); onClose() }
    BackHandler { if (!state.running) close() }
    if (state.running) {
        val view = LocalView.current
        DisposableEffect(Unit) {
            view.keepScreenOn = true
            onDispose { view.keepScreenOn = false }
        }
    }
    SettingsColumn {
        PageTitle(stringResource(R.string.forge_ecg_reading), onBack = { if (state.running) session.cancel() else close() }, trailing = infoButton)
        if (state.cleanupIncomplete && !state.running) {
            Text(stringResource(R.string.forge_ecg_cleanup), style = Forge.type.subhead, color = ForgeTokens.Color.systemOrange.resolve())
        }
        when {
            state.running -> Running(state, onStop = session::cancel)
            state.phase == "completed" -> Completed(state.savedReadingId) { session.begin(wrist) }
            state.phase == "unreadable" -> Outcome(stringResource(R.string.forge_ecg_unreadable),
                state.unreadable + stringResource(R.string.forge_ecg_unreadable_tip),
                stringResource(R.string.forge_ecg_try_again)) { session.begin(wrist) }
            state.phase == "inconclusiveRetry" -> Outcome(stringResource(R.string.forge_ecg_inconclusive),
                listOf(stringResource(R.string.forge_ecg_inconclusive_tip)),
                stringResource(R.string.forge_ecg_one_more)) { session.retry() }
            !consent -> Consent(
                onAccept = { prefs.edit().putString(ECG_CONSENT_KEY, ECG_CONSENT_VERSION).apply(); consent = true },
                onDismiss = ::close)
            else -> {
                ExplainerClaspFingers()
                Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                    Text(stringResource(R.string.forge_ecg_record), style = Forge.type.title2, color = Forge.colors.text)
                    Text(stringResource(R.string.forge_ecg_record_hint), style = Forge.type.body, color = Forge.colors.textSecondary)
                }
                state.failure?.let {
                    Text(it, style = Forge.type.subhead,
                         color = if (state.phase == "failed") ForgeTokens.Color.systemOrange.resolve() else Forge.colors.textSecondary)
                }
                Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                    Text(stringResource(R.string.forge_ecg_wrist), style = Forge.type.overline, color = Forge.colors.textTertiary)
                    ForgeSegmented(listOf(stringResource(R.string.forge_ecg_left), stringResource(R.string.forge_ecg_right)),
                                   if (wrist == "right") 1 else 0, Modifier.fillMaxWidth()) {
                        wrist = if (it == 1) "right" else "left"
                        prefs.edit().putInt(ECG_WRIST_KEY, if (it == 1) WRIST_RIGHT else WRIST_LEFT).apply()
                    }
                }
                EcgPrimaryButton(stringResource(R.string.forge_ecg_start), enabled = ready) { session.begin(wrist) }
                if (!ready) {
                    Text(stringResource(R.string.forge_ecg_not_ready), style = Forge.type.caption, color = ForgeTokens.Color.systemOrange.resolve())
                }
            }
        }
    }
}

@Composable
private fun Running(state: CoreEcg.Capture, onStop: () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
        Text(state.title, style = Forge.type.headline,
             color = if (state.phase == "contactLost") ForgeTokens.Color.systemOrange.resolve() else Forge.colors.text)
        Text(state.hint, style = Forge.type.subhead, color = Forge.colors.textSecondary)
    }
    EcgLiveStrip(state.live)
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        LinearProgressIndicator(progress = { state.progress / 100f }, modifier = Modifier.fillMaxWidth(),
                                color = Forge.colors.accent, trackColor = Forge.colors.inset)
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text(stringResource(R.string.forge_ecg_percent, state.progress), style = Forge.type.caption, color = Forge.colors.textSecondary)
            // Before the strap counts down its own 30 s only the elapsed time is honest.
            Text(state.remaining?.let { stringResource(R.string.forge_ecg_left_s, it) } ?: stringResource(R.string.forge_ecg_s, state.elapsed),
                 style = Forge.type.caption, color = Forge.colors.textSecondary)
        }
    }
    ForgeTitledCard(title = null, blurb = null) {
        EcgStats(
            Triple(stringResource(R.string.forge_ecg_hr), state.liveHr?.toString() ?: "–", "bpm"),
            Triple(stringResource(R.string.forge_ecg_signal), stringResource(R.string.forge_ecg_quality_of, state.quality), ""),
            Triple(stringResource(R.string.forge_ecg_interruptions), stringResource(R.string.forge_ecg_quality_of, state.interruptions), ""))
    }
    OutlinedButton(onClick = onStop, enabled = state.phase != "stopping", modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp)) {
        Text(stringResource(R.string.forge_ecg_stop), color = Forge.colors.text)
    }
}

/** The just-saved reading, loaded back from the store so what is shown is what was kept. */
@Composable
private fun Completed(id: String?, onNew: () -> Unit) {
    val detail = rememberEcgDetail(id ?: return) ?: return
    EcgResultHeader(detail.reading)
    EcgPrintout(detail.trace, detail.analysis?.beats.orEmpty())
    EcgMeasurements(detail.analysis)
    OutlinedButton(onClick = onNew, modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp)) {
        Text(stringResource(R.string.forge_ecg_new), color = Forge.colors.text)
    }
}

@Composable
private fun Outcome(title: String, lines: List<String>, action: String, onAction: () -> Unit) {
    ForgeTitledCard(title = title, blurb = null) {
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
            lines.forEach { Text(it, style = Forge.type.body, color = Forge.colors.textSecondary) }
        }
    }
    EcgPrimaryButton(action, onClick = onAction)
}

@Composable
private fun Consent(onAccept: () -> Unit, onDismiss: () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        Text(stringResource(R.string.forge_ecg_experimental), style = Forge.type.caption, color = ForgeTokens.Color.systemOrange.resolve())
        Text(stringResource(R.string.forge_ecg_before), style = Forge.type.title2, color = Forge.colors.text)
    }
    ForgeTitledCard(title = null, blurb = null) { EcgPoints() }
    Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.fillMaxWidth()) {
        EcgPrimaryButton(stringResource(R.string.forge_ecg_accept), onClick = onAccept)
        TextButton(onClick = onDismiss) { Text(stringResource(R.string.forge_ecg_not_now), color = Forge.colors.textSecondary) }
    }
}

@Composable
internal fun EcgPrimaryButton(title: String, enabled: Boolean = true, onClick: () -> Unit) {
    Button(onClick = onClick, enabled = enabled, modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp),
           colors = ButtonDefaults.buttonColors(containerColor = Forge.colors.accent)) { Text(title, style = Forge.type.headline) }
}

// The same keys and values as iOS, so a restored setting means the same.
private const val ECG_CONSENT_KEY = "noopEcgReadingConsentVersion"
private const val ECG_CONSENT_VERSION = "2"
private const val ECG_WRIST_KEY = "noopEcgReadingWrist"
private const val WRIST_RIGHT = 1
private const val WRIST_LEFT = 2
