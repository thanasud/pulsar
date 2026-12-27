package com.noop.push

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CloudUpload
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.ui.NoopButton
import com.noop.ui.NoopButtonKind
import com.noop.ui.NoopType
import com.noop.ui.Palette
import com.noop.ui.ScreenScaffold
import com.noop.ui.SettingsCard
import com.noop.ui.SettingsToggleRow
import com.noop.ui.forge.ForgePageLoading
import com.noop.ui.forge.ForgeWrites
import java.text.DateFormat
import java.util.Date
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private sealed interface CapabilityProbeUi {
    data object Idle : CapabilityProbeUi
    data object Testing : CapabilityProbeUi
    data class Success(val streams: List<String>, val offered: Int, val checkedAt: Long) : CapabilityProbeUi
    data class Failure(val failure: PushFailure) : CapabilityProbeUi
}

/** Experimental, explicit consent surface for raw one-way health-data egress. */
@Composable
fun SelfHostedPushScreen() {
    val context = LocalContext.current
    val settings = remember { SelfHostedPushSettings.from(context) }
    var endpoint by remember { mutableStateOf(settings.endpointText()) }
    var token by remember { mutableStateOf("") }
    // Null until the first read: the token sits in the keystore and the endpoint rule in the core, both too slow for
    // the main thread. A page of defaults would say "off, no token" until then.
    var read by remember { mutableStateOf<SelfHostedPushSettings.Snapshot?>(null) }
    var validEndpoint by remember { mutableStateOf<PushEndpointPolicy.ValidEndpoint?>(null) }
    // Counts the changes made here, so a read that began before one does not put the old value back.
    var changes by remember { mutableStateOf(0) }
    var validationMessage by remember { mutableStateOf<String?>(null) }
    var capabilityProbe by remember { mutableStateOf<CapabilityProbeUi>(CapabilityProbeUi.Idle) }
    var capabilityProbeGeneration by remember { mutableStateOf(0) }
    val scope = rememberCoroutineScope()

    // WorkManager runs outside this composition. Refresh while visible so progress and completion do
    // not require navigating away and back (and avoid retaining a UI listener in process globals).
    LaunchedEffect(settings) {
        while (currentCoroutineContext().isActive) {
            val before = changes
            val now = withContext(Dispatchers.IO) { settings.snapshot() }
            if (before == changes) {
                if (read == null) validEndpoint = now.endpoint
                read = now
            }
            delay(750)
        }
    }
    LaunchedEffect(endpoint) {
        validEndpoint = withContext(Dispatchers.IO) {
            (PushEndpointPolicy.validate(endpoint) as? PushEndpointPolicy.Result.Valid)?.endpoint
        }
    }

    val snapshot = read
    if (snapshot == null) {
        ScreenScaffold(
            title = stringResource(R.string.push_title),
            subtitle = stringResource(R.string.push_subtitle),
        ) { ForgePageLoading(2) }
        return
    }

    /**
     * Stores a change off the main thread, in the order of the taps, and shows what is stored then. [shown] is on
     * screen at once; [block] returns what to say about it, or null.
     */
    fun change(shown: SelfHostedPushSettings.Snapshot = snapshot, block: () -> String?) {
        changes++
        read = shown
        var message: String? = null
        var stored: SelfHostedPushSettings.Snapshot? = null
        ForgeWrites.run(after = {
            changes++
            stored?.let { read = it }
            message?.let { validationMessage = it }
        }) {
            // Read back even when the change threw, so the page never keeps a value that was not stored.
            try { message = block() } finally { stored = settings.snapshot() }
        }
    }

    val endpointValid = validEndpoint != null
    val tokenAvailable = token.isNotBlank() || snapshot.hasToken
    val active = snapshot.runState in setOf(
        SelfHostedPushSettings.RunState.QUEUED,
        SelfHostedPushSettings.RunState.RUNNING,
        SelfHostedPushSettings.RunState.CONTINUING,
        SelfHostedPushSettings.RunState.RETRYING,
    )

    ScreenScaffold(
        title = stringResource(R.string.push_title),
        subtitle = stringResource(R.string.push_subtitle),
    ) {
        SettingsCard(
            icon = Icons.Filled.CloudUpload,
            title = stringResource(R.string.push_destination_title),
            blurb = stringResource(R.string.push_disclosure),
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(
                    stringResource(R.string.push_one_way_warning),
                    style = NoopType.footnote,
                    color = Palette.statusWarningForeground,
                )
                PushTextField(
                    value = endpoint,
                    onValueChange = {
                        endpoint = it
                        validationMessage = null
                        capabilityProbe = CapabilityProbeUi.Idle
                        capabilityProbeGeneration++
                    },
                    label = stringResource(R.string.push_endpoint),
                    secret = false,
                )
                PushTextField(
                    value = token,
                    onValueChange = {
                        token = it
                        capabilityProbe = CapabilityProbeUi.Idle
                        capabilityProbeGeneration++
                    },
                    label = if (snapshot.hasToken) stringResource(R.string.push_token_saved) else stringResource(R.string.push_token),
                    secret = true,
                )
                validationMessage?.let {
                    Text(it, style = NoopType.footnote, color = Palette.statusWarningForeground)
                }
                NoopButton(
                    text = stringResource(R.string.push_save),
                    kind = NoopButtonKind.Secondary,
                    fullWidth = true,
                    enabled = endpointValid && tokenAvailable,
                    onClick = {
                        val typed = endpoint
                        val typedToken = token
                        val before = snapshot.endpoint?.url
                        change {
                            when (val result = settings.saveEndpoint(typed)) {
                                is PushEndpointPolicy.Result.Invalid ->
                                    pushEndpointProblemMessage(context, result.problem)
                                is PushEndpointPolicy.Result.Valid -> {
                                    if (typedToken.isNotBlank()) settings.saveToken(typedToken)
                                    if (before != result.endpoint.url && settings.snapshot().ready) {
                                        SelfHostedPushScheduler.destinationChanged(context)
                                    }
                                    // What was typed on meanwhile stays; what was saved shows as it is stored.
                                    scope.launch {
                                        if (endpoint == typed) endpoint = result.endpoint.url
                                        if (token == typedToken) token = ""
                                    }
                                    context.getString(R.string.push_saved)
                                }
                            }
                        }
                    },
                )
                NoopButton(
                    text = if (capabilityProbe == CapabilityProbeUi.Testing) {
                        stringResource(R.string.push_testing_connection)
                    } else {
                        stringResource(R.string.push_test_connection)
                    },
                    kind = NoopButtonKind.Secondary,
                    fullWidth = true,
                    enabled = endpointValid && tokenAvailable && capabilityProbe != CapabilityProbeUi.Testing,
                    onClick = {
                        val typed = endpoint
                        val typedToken = token
                        scope.launch {
                            val (valid, testToken) = withContext(Dispatchers.IO) {
                                (PushEndpointPolicy.validate(typed) as? PushEndpointPolicy.Result.Valid) to
                                    (typedToken.trim().takeIf(String::isNotEmpty) ?: settings.token())
                            }
                            // Edited since the tap: the test would answer for something no longer on screen.
                            if (endpoint != typed || token != typedToken || capabilityProbe == CapabilityProbeUi.Testing) {
                                return@launch
                            }
                            if (valid == null || testToken == null) {
                                validationMessage = context.getString(R.string.push_config_required)
                            } else if (!canStartPushConnectionTest(
                                    networkAvailable = isPushNetworkAvailable(
                                        context,
                                        wifiOnly = snapshot.wifiOnly,
                                    ),
                                    endpointValid = true,
                                    tokenAvailable = true,
                                )
                            ) {
                                validationMessage = context.getString(R.string.push_test_network_required)
                            } else {
                                val generation = capabilityProbeGeneration + 1
                                capabilityProbeGeneration = generation
                                val persistResult = token.isBlank() && valid.endpoint.url == snapshot.endpoint?.url
                                capabilityProbe = CapabilityProbeUi.Testing
                                val result = PushConnectionTester().test(valid.endpoint, testToken)
                                if (capabilityProbeGeneration != generation) return@launch
                                capabilityProbe = when (result) {
                                    is PushCapabilitiesResult.Available -> {
                                        val checkedAt = System.currentTimeMillis()
                                        if (persistResult) change(read ?: snapshot) {
                                            settings.recordCapabilities(
                                                valid.endpoint,
                                                result.capabilities.wireNames,
                                                result.capabilities.offeredCount,
                                                checkedAt,
                                            )
                                            null
                                        }
                                        CapabilityProbeUi.Success(
                                            result.capabilities.wireNames,
                                            result.capabilities.offeredCount,
                                            checkedAt,
                                        )
                                    }
                                    is PushCapabilitiesResult.Rejected -> CapabilityProbeUi.Failure(
                                        result.failure ?: PushFailure(PushFailureCode.NETWORK_IO),
                                    )
                                }
                            }
                        }
                    },
                )
                Text(
                    stringResource(R.string.push_test_connection_detail),
                    style = NoopType.footnote,
                    color = Palette.textSecondary,
                )
                val probeSuccess = capabilityProbe as? CapabilityProbeUi.Success
                val savedEndpointMatches = token.isBlank() &&
                    validEndpoint?.url == snapshot.endpoint?.url
                val shownStreams = probeSuccess?.streams ?: snapshot.supportedStreams.takeIf { savedEndpointMatches }
                val capabilitiesCheckedAt = probeSuccess?.checkedAt
                    ?: snapshot.capabilitiesCheckedAt.takeIf { savedEndpointMatches }
                when (val probe = capabilityProbe) {
                    is CapabilityProbeUi.Failure -> Text(
                        pushFailureMessage(context, probe.failure),
                        style = NoopType.footnote,
                        color = Palette.statusWarningForeground,
                    )
                    CapabilityProbeUi.Testing -> LinearProgressIndicator(
                        modifier = Modifier.fillMaxWidth(),
                        color = Palette.accent,
                    )
                    else -> Unit
                }
                shownStreams?.let { streams ->
                    Text(
                        stringResource(
                            R.string.push_capabilities_summary,
                            streams.size,
                            probeSuccess?.offered ?: snapshot.capabilitiesOffered,
                        ),
                        style = NoopType.body,
                        color = if (streams.isEmpty()) Palette.statusWarning else Palette.textPrimary,
                    )
                    capabilitiesCheckedAt?.let { checkedAt ->
                        val checked = DateFormat.getDateTimeInstance(
                            DateFormat.MEDIUM,
                            DateFormat.SHORT,
                        ).format(Date(checkedAt))
                        Text(
                            stringResource(R.string.push_capabilities_checked, checked),
                            style = NoopType.footnote,
                            color = Palette.textSecondary,
                        )
                    }
                    Text(
                        if (streams.isEmpty()) stringResource(R.string.push_capabilities_none)
                        else stringResource(R.string.push_capabilities_streams, streams.joinToString(" · ")),
                        style = NoopType.footnote,
                        color = if (streams.isEmpty()) Palette.statusWarning else Palette.textSecondary,
                    )
                }
                if (snapshot.hasToken) {
                    NoopButton(
                        text = stringResource(R.string.push_clear_token),
                        kind = NoopButtonKind.Secondary,
                        fullWidth = true,
                        onClick = {
                            change(snapshot.copy(hasToken = false, enabled = false)) {
                                settings.saveToken("")
                                settings.setEnabled(false)
                                SelfHostedPushScheduler.cancel(context)
                                context.getString(R.string.push_token_cleared)
                            }
                        },
                    )
                }
                SettingsToggleRow(
                    title = stringResource(R.string.push_wifi_only),
                    detail = stringResource(R.string.push_wifi_only_detail),
                    checked = snapshot.wifiOnly,
                    onCheckedChange = { requested ->
                        capabilityProbe = CapabilityProbeUi.Idle
                        capabilityProbeGeneration++
                        change(snapshot.copy(wifiOnly = requested)) {
                            settings.setWifiOnly(requested)
                            SelfHostedPushScheduler.networkPolicyChanged(context)
                            null
                        }
                    },
                )
                SettingsToggleRow(
                    title = stringResource(R.string.push_enabled),
                    detail = stringResource(R.string.push_enabled_detail),
                    checked = snapshot.enabled,
                    onCheckedChange = { requested ->
                        change(snapshot.copy(enabled = requested)) {
                            if (!requested) {
                                settings.setEnabled(false)
                                SelfHostedPushScheduler.cancel(context)
                                null
                            } else if (!settings.setEnabled(true)) {
                                context.getString(R.string.push_config_required)
                            } else {
                                SelfHostedPushScheduler.enqueueLaunchCatchUp(context)
                                null
                            }
                        }
                    },
                )
                NoopButton(
                    text = stringResource(R.string.push_export_now),
                    kind = NoopButtonKind.Secondary,
                    fullWidth = true,
                    enabled = snapshot.ready,
                    onClick = {
                        change { SelfHostedPushScheduler.enqueueManualCatchUp(context); null }
                    },
                )
                Text(
                    stringResource(R.string.push_export_now_detail),
                    style = NoopType.footnote,
                    color = Palette.textSecondary,
                )
                // The agent inbox (docs/AGENT_BRIDGE.md): food blocks only, into the preview only, off by default.
                SettingsToggleRow(
                    title = stringResource(R.string.push_inbox_title),
                    detail = stringResource(R.string.push_inbox_detail),
                    checked = snapshot.inboxEnabled,
                    onCheckedChange = { requested ->
                        change(snapshot.copy(inboxEnabled = requested)) {
                            if (settings.setInboxEnabled(requested)) null
                            else context.getString(R.string.push_inbox_requires_push)
                        }
                    },
                )
            }
        }

        SettingsCard(
            icon = Icons.Filled.CloudUpload,
            title = stringResource(R.string.push_status_title),
            blurb = stringResource(R.string.push_status_detail),
        ) {
            if (active) {
                LinearProgressIndicator(modifier = Modifier.fillMaxWidth(), color = Palette.accent)
            }
            val state = when (snapshot.runState) {
                SelfHostedPushSettings.RunState.IDLE -> stringResource(R.string.push_state_idle)
                SelfHostedPushSettings.RunState.QUEUED -> stringResource(R.string.push_state_queued)
                SelfHostedPushSettings.RunState.RUNNING -> stringResource(R.string.push_state_running)
                SelfHostedPushSettings.RunState.CONTINUING -> stringResource(R.string.push_state_continuing)
                SelfHostedPushSettings.RunState.RETRYING -> stringResource(R.string.push_state_retrying)
                SelfHostedPushSettings.RunState.COMPLETE -> stringResource(R.string.push_state_complete)
                SelfHostedPushSettings.RunState.FAILED -> stringResource(R.string.push_state_failed)
            }
            Text(stringResource(R.string.push_current_state, state), style = NoopType.body, color = Palette.textPrimary)
            Text(
                stringResource(R.string.push_progress, snapshot.acceptedBatches, snapshot.acceptedRecords),
                style = NoopType.footnote,
                color = Palette.textSecondary,
            )
            snapshot.currentStream?.let { stream ->
                Text(
                    stringResource(R.string.push_current_stream, stream),
                    style = NoopType.footnote,
                    color = Palette.textSecondary,
                )
            }
            val success = snapshot.lastSuccessAt?.let {
                DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(it))
            } ?: stringResource(R.string.push_never)
            Text(stringResource(R.string.push_last_success, success), style = NoopType.body, color = Palette.textPrimary)
            snapshot.lastError?.let {
                Text(stringResource(R.string.push_last_error, it), style = NoopType.footnote, color = Palette.statusWarningForeground)
            }
        }
    }
}

@Composable
private fun PushTextField(value: String, onValueChange: (String) -> Unit, label: String, secret: Boolean) {
    OutlinedTextField(
        value = value,
        onValueChange = onValueChange,
        label = { Text(label) },
        singleLine = true,
        visualTransformation = if (secret) PasswordVisualTransformation() else VisualTransformation.None,
        textStyle = NoopType.mono(13f),
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(14.dp),
        colors = OutlinedTextFieldDefaults.colors(
            focusedTextColor = Palette.textPrimary,
            unfocusedTextColor = Palette.textPrimary,
            focusedBorderColor = Palette.accent,
            unfocusedBorderColor = androidx.compose.ui.graphics.Color.Transparent,
            cursorColor = Palette.accent,
            focusedContainerColor = Palette.surfaceInset,
            unfocusedContainerColor = Palette.surfaceInset,
        ),
    )
}
