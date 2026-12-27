package com.noop.ui

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.NotificationsActive
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.rounded.ExpandLess
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.noop.R
import com.noop.ble.LiveState
import com.noop.notif.NoopWristChannels
import com.noop.notif.NotifPrefs
import com.noop.notif.WristAlertAccess
import com.noop.notif.WristAlertChannel
import com.noop.ui.forge.FeatureShortcut
import com.noop.ui.forge.Forge
import com.noop.ui.forge.ForgeBackdrop
import com.noop.ui.forge.ForgeSceneBackdrop
import com.noop.ui.forge.ForgeSettings
import com.noop.ui.forge.ForgeSettingsPage
import com.noop.ui.forge.ForgeTokens
import com.noop.ui.forge.Hosted
import com.noop.ui.forge.forgeFieldColors
import com.noop.ui.forge.resolve
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.withContext

/** A notification-capable app NOOP can mirror to the wrist. `id` is the persistence key. */
internal data class NotifApp(val id: String, val name: String)

// Some packages put the user-facing name on their launcher activity only.
@Suppress("DEPRECATION")
internal fun notificationAppLabel(manager: PackageManager, id: String): String {
    return try {
        val label = manager.getApplicationLabel(manager.getApplicationInfo(id, 0)).toString()
        if (label.isNotBlank() && label != id) return label
        val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setPackage(id)
        manager.queryIntentActivities(launcher, 0).firstOrNull()?.loadLabel(manager)
            ?.toString()?.takeIf { it.isNotBlank() } ?: id
    } catch (_: PackageManager.NameNotFoundException) {
        id
    }
}

internal fun notificationApps(
    context: Context,
    packageIds: Set<String>,
    ownName: String,
    previous: List<NotifApp> = emptyList(),
    resolve: (String) -> String = { notificationAppLabel(context.packageManager, it) },
): List<NotifApp> {
    val cached = previous.associateBy { it.id }
    val own = NotifApp(context.packageName, ownName)
    return listOf(own) + (packageIds - own.id).map { id ->
        cached[id]?.takeIf { it.name != id } ?: NotifApp(id, resolve(id))
    }.sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { app: NotifApp -> app.name }.thenBy { it.id })
}

// MARK: - Screen

@Composable
internal fun rememberWristAlertsEnabled(): Boolean {
    val context = LocalContext.current
    var enabled by remember(context) { mutableStateOf(NotifPrefs.getBool(context, NotifPrefs.MASTER, false)) }
    DisposableEffect(context) {
        val stopObserving = NotifPrefs.observeMaster(context) { enabled = it }
        onDispose { stopObserving() }
    }
    return enabled
}

private enum class StrapStatus { Disconnected, Connecting, Ready }

private fun LiveState.strapStatus() = when {
    !connected -> StrapStatus.Disconnected
    !bonded -> StrapStatus.Connecting
    else -> StrapStatus.Ready
}

@Composable
private fun rememberStrapStatus(vm: AppViewModel): StrapStatus {
    val flow = remember(vm) { vm.live.map { it.strapStatus() }.distinctUntilChanged() }
    val status by flow.collectAsStateWithLifecycle(initialValue = vm.live.value.strapStatus())
    return status
}

@Composable
fun NotificationsSettingsScreen(vm: AppViewModel, targetChannel: String? = null) {
    val context = LocalContext.current
    val status = rememberStrapStatus(vm)
    val masterEnabled = rememberWristAlertsEnabled()
    var appIds by remember(context) { mutableStateOf<Set<String>>(emptySet()) }
    DisposableEffect(context) {
        val stopObserving = NotifPrefs.observeApps(context) { appIds = it }
        onDispose { stopObserving() }
    }
    val ownName = stringResource(R.string.app_name)
    val locales = LocalConfiguration.current.locales
    val channels = remember(context, locales) { mutableStateMapOf<String, List<WristAlertChannel>>() }
    var indexed by remember(context, locales) { mutableStateOf(false) }
    LaunchedEffect(context, locales) {
        val labels = withContext(Dispatchers.IO) { NoopWristChannels.labels(context) }
        val stop = NotifPrefs.observeChannelIndex(context, labels) { app, rows ->
            if (rows.isEmpty()) channels.remove(app) else channels[app] = rows
        }
        try {
            indexed = true
            awaitCancellation()
        } finally {
            stop()
        }
    }
    // Scope cached names to this page and locale. A new package only needs one extra lookup.
    val ids = appIds
    val apps by key(context, locales) {
        produceState<List<NotifApp>>(emptyList(), ids, ownName) {
            val previous = value
            value = withContext(Dispatchers.IO) { notificationApps(context, ids, ownName, previous) }
        }
    }
    if (indexed && apps.isNotEmpty()) {
        AppNotificationsCard(
            apps = apps,
            targetChannel = targetChannel,
            channels = channels,
            masterEnabled = masterEnabled,
            onTest = if (status == StrapStatus.Ready) vm::testChannelAlert else null,
        )
    }
}

@Composable
internal fun rememberEnabledChannels(): Int {
    val context = LocalContext.current
    var counts by remember(context) { mutableStateOf(0) }
    val access = rememberNotificationAccess()
    DisposableEffect(context, access) {
        val stopObserving = NotifPrefs.observeEnabledChannels(context, access) { counts = it }
        onDispose { stopObserving() }
    }
    return counts
}

@Composable
private fun rememberNotificationAccess(): Boolean {
    val context = LocalContext.current
    var granted by remember(context) { mutableStateOf(WristAlertAccess.granted(context)) }
    LifecycleResumeEffect(context) {
        granted = WristAlertAccess.granted(context)
        onPauseOrDispose { }
    }
    return granted
}

@Composable
internal fun NotificationAccessPrompt(onDismiss: () -> Unit, launch: (Intent) -> Unit) {
    val context = LocalContext.current
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.notif_access_title)) },
        text = { Text(stringResource(R.string.notif_access_explanation)) },
        confirmButton = {
            TextButton(onClick = {
                onDismiss()
                if (!WristAlertAccess.openSettings(context, launch)) {
                    android.widget.Toast.makeText(context, R.string.notif_access_unavailable, android.widget.Toast.LENGTH_LONG).show()
                }
            }) { Text(stringResource(R.string.onboarding_cta_continue)) }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.forge_cancel)) }
        },
    )
}

// MARK: - Strap status

@Composable
internal fun WristAlertStatus(vm: AppViewModel) {
    val status = rememberStrapStatus(vm)
    Column(Modifier.padding(vertical = Metrics.space8)) {
        if (status != StrapStatus.Disconnected) {
            PillButton(
                label = uiString(R.string.l10n_notifications_settings_screen_test_buzz_deeab5ae),
                icon = Icons.Filled.GraphicEq,
                enabled = status == StrapStatus.Ready,
                onClick = { vm.buzzWristAlert(2) },
            )
        } else {
            StatePill(stringResource(R.string.forge_w_strap_not_connected), tone = StrandTone.Critical)
        }
    }
}

// MARK: - App notifications

internal fun filterNotificationApps(apps: List<NotifApp>, query: String): List<NotifApp> {
    val term = query.trim()
    if (term.isEmpty()) return apps
    return apps.filter { it.name.contains(term, ignoreCase = true) || it.id.contains(term, ignoreCase = true) }
}

internal fun ownChannelListIndex(rows: List<WristAlertChannel>, target: String): Int? {
    // The discovery header, help and NOOP app row precede its channels. NOOP is always first.
    val index = rows.indexOfFirst { it.id == target }
    return if (index < 0) null else index + 3
}

@Composable
private fun AppNotificationsCard(
    apps: List<NotifApp>,
    targetChannel: String?,
    channels: Map<String, List<WristAlertChannel>>,
    masterEnabled: Boolean,
    onTest: ((String, String) -> Unit)?,
) {
    var query by rememberSaveable { mutableStateOf("") }
    val chrome = LocalHostedChrome.current
    val gap = chrome?.rowSpacing ?: Metrics.gap
    val radius = chrome?.cardRadius ?: Metrics.cardRadius
    // Expansion belongs to the package, including when filtering or recycling off-screen rows.
    val context = LocalContext.current
    val own = context.packageName
    val access = rememberNotificationAccess()
    val matches = remember(apps, query, own, access) {
        if (access) filterNotificationApps(apps, query) else apps.filter { it.id == own }
    }
    var accessPrompt by rememberSaveable { mutableStateOf(false) }
    if (!access && accessPrompt) {
        NotificationAccessPrompt(onDismiss = { accessPrompt = false }) { context.startActivity(it) }
    }
    var enableNewApps by remember(context) {
        mutableStateOf(NotifPrefs.getBool(context, NotifPrefs.ENABLE_NEW_APPS, false))
    }
    var expandedApps by rememberSaveable {
        val active = channels.filterValues { rows -> rows.any { it.enabled } }.keys.toSet()
        mutableStateOf(if (targetChannel == null) active else active + own)
    }
    val listState = rememberLazyListState()
    var pending by rememberSaveable(targetChannel) { mutableStateOf(targetChannel) }
    var highlighted by remember { mutableStateOf<String?>(null) }
    val targetIndex = pending?.takeIf { (!access || query.isEmpty()) && own in expandedApps }?.let {
        ownChannelListIndex(channels[own].orEmpty(), it)
    }
    LaunchedEffect(targetIndex) {
        if (targetIndex != null) {
            listState.scrollToItem(targetIndex, -listState.layoutInfo.viewportSize.height / 4)
            highlighted = pending
            pending = null
        }
    }
    LaunchedEffect(highlighted) {
        if (highlighted != null) {
            delay(3000)
            highlighted = null
        }
    }
    val help = when {
        matches.isEmpty() -> R.string.forge_more_no_results
        !access || apps.size <= 1 -> R.string.notif_discovered_apps_empty
        else -> R.string.notif_app_gestures
    }
    val modifier = if (chrome == null) Modifier else Modifier.widthIn(max = chrome.maxContentWidth)
    LazyColumn(
        modifier.fillMaxSize().padding(horizontal = chrome?.horizontalPadding ?: Metrics.screenPadding),
        state = listState,
        contentPadding = androidx.compose.foundation.layout.PaddingValues(bottom = Metrics.space24),
    ) {
        item(key = "header") {
            Column(verticalArrangement = Arrangement.spacedBy(gap), modifier = Modifier.padding(bottom = gap)) {
                chrome?.header?.invoke(null, null, null)
                if (access) {
                    FormToggleRow(
                        label = stringResource(R.string.notif_enable_new_apps),
                        checked = enableNewApps,
                        enabled = masterEnabled,
                    ) { enabled ->
                        NotifPrefs.setBool(context, NotifPrefs.ENABLE_NEW_APPS, enabled)
                        enableNewApps = enabled
                    }
                    Text(stringResource(R.string.notif_apps_discovery), style = NoopType.subhead, color = Palette.textSecondary)
                    AppSearch(query) { query = it }
                }
            }
        }
        item(key = "help") {
            val shape = if (access && matches.isEmpty()) RoundedCornerShape(radius)
                else RoundedCornerShape(topStart = radius, topEnd = radius)
            Text(stringResource(help), style = NoopType.subhead, color = Palette.textSecondary,
                 modifier = Modifier.fillMaxWidth().clip(shape).frostedCardSurface(cornerRadius = 0.dp)
                     .padding(Metrics.space16))
        }
        matches.forEachIndexed { index, app ->
            val rows = channels[app.id].orEmpty()
            val interactive = masterEnabled
            val active = interactive && rows.any { it.enabled }
            val expanded = app.id in expandedApps
            val last = access && index == matches.lastIndex
            item(key = "app:${app.id}", contentType = "app") {
                AlertListRow(last && (!expanded || rows.isEmpty()), interactive) {
                    if (index > 0) RowDivider()
                    AppRow(app, active, expanded, interactive) {
                        expandedApps = if (expanded) expandedApps - app.id else expandedApps + app.id
                    }
                    if (expanded) {
                        Column(Modifier.padding(start = Metrics.space16, top = Metrics.space8)) {
                            Text(stringResource(R.string.notif_app_channels), style = NoopType.subhead, color = Palette.textSecondary)
                            if (rows.isEmpty()) {
                                Text(stringResource(R.string.notif_app_channels_empty), style = NoopType.footnote, color = Palette.textTertiary)
                            }
                        }
                    }
                }
            }
            if (expanded) {
                items(rows, key = { "channel:${app.id}:${it.id}" }, contentType = { "channel" }) { channel ->
                    val target = app.id == own && channel.id == targetChannel
                    AlertListRow(last && channel.id == rows.last().id, interactive,
                        highlighted = target && highlighted == channel.id) {
                        AppChannelRow(app.id, channel, interactive, onTest)
                        if (target && NoopWristChannels.shared(channel.id)) {
                            Text(stringResource(R.string.wrist_shared_help), style = NoopType.footnote,
                                color = Palette.textSecondary, modifier = Modifier.padding(start = Metrics.space16))
                        }
                    }
                }
            }
        }
        if (!access) {
            item(key = "notification-access") {
                AlertListRow(last = true, enabled = true) {
                    RowDivider()
                    Button(
                        onClick = { accessPrompt = true },
                        enabled = masterEnabled,
                        modifier = Modifier.fillMaxWidth().padding(top = gap),
                        colors = ButtonDefaults.buttonColors(
                            containerColor = Palette.statusWarning,
                            contentColor = DarkTokens.surfaceBase,
                        ),
                        contentPadding = androidx.compose.foundation.layout.PaddingValues(
                            horizontal = Metrics.space16, vertical = Metrics.space12,
                        ),
                    ) {
                        Icon(Icons.Filled.NotificationsActive, contentDescription = null,
                            modifier = Modifier.size(Metrics.iconSmall))
                        Spacer(Modifier.width(Metrics.space8))
                        Text(stringResource(R.string.notif_access_other_apps), style = NoopType.subhead)
                    }
                }
            }
        }
    }
}

@Composable
private fun AlertListRow(last: Boolean, enabled: Boolean, highlighted: Boolean = false, content: @Composable () -> Unit) {
    val radius = LocalHostedChrome.current?.cardRadius ?: Metrics.cardRadius
    val edge = if (last) Modifier.clip(RoundedCornerShape(bottomStart = radius, bottomEnd = radius)) else Modifier
    Column(edge.fillMaxWidth().frostedCardSurface(cornerRadius = 0.dp)
        .then(if (highlighted) Modifier.background(Palette.accent.copy(alpha = 0.18f)) else Modifier)
        .padding(horizontal = Metrics.space16).padding(bottom = if (last) Metrics.space16 else 0.dp)
        .alpha(if (enabled) 1f else Palette.disabledOpacity)) {
        content()
    }
}

@Composable
private fun AppSearch(query: String, onChange: (String) -> Unit) {
    OutlinedTextField(
        value = query,
        onValueChange = onChange,
        modifier = Modifier.fillMaxWidth(),
        label = { Text(stringResource(R.string.notif_search_apps)) },
        leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null) },
        trailingIcon = {
            if (query.isNotEmpty()) {
                IconButton(onClick = { onChange("") }) {
                    Icon(Icons.Filled.Clear, stringResource(R.string.l10n_workouts_screen_clear_search_67300d0f))
                }
            }
        },
        colors = forgeFieldColors(),
        singleLine = true,
    )
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun AppRow(
    app: NotifApp,
    active: Boolean,
    channelsExpanded: Boolean,
    interactive: Boolean,
    onToggle: () -> Unit,
) {
    val context = LocalContext.current
    var confirmRemoval by rememberSaveable(app.id) { mutableStateOf(false) }
    val removable = app.id != context.packageName
    val removeLabel = stringResource(R.string.l10n_devices_screen_remove_e963907d)
    if (confirmRemoval) {
        AlertDialog(
            onDismissRequest = { confirmRemoval = false },
            title = { Text(stringResource(R.string.notif_remove_app, app.name)) },
            text = { Text(stringResource(R.string.notif_remove_app_detail)) },
            confirmButton = {
                TextButton(onClick = {
                    confirmRemoval = false
                    NotifPrefs.removeApp(context, app.id)
                }) { Text(removeLabel) }
            },
            dismissButton = {
                TextButton(onClick = { confirmRemoval = false }) { Text(stringResource(R.string.forge_cancel)) }
            },
        )
    }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .minimumInteractiveComponentSize()
            .clip(RoundedCornerShape(Metrics.space10))
            .combinedClickable(
                enabled = interactive,
                onClickLabel = stringResource(R.string.notif_app_channels),
                onClick = onToggle,
                onLongClickLabel = if (removable) removeLabel else null,
                onLongClick = if (removable) ({ confirmRemoval = true }) else null,
            )
            .padding(horizontal = Metrics.space8, vertical = Metrics.space4),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Metrics.space12),
    ) {
        Box(
            modifier = Modifier
                .size(Metrics.iconButton)
                .clip(RoundedCornerShape(Metrics.space8))
                .background(Palette.surfaceInset),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                Icons.Filled.NotificationsActive,
                contentDescription = null,
                tint = if (active) ForgeTokens.Color.systemBlue.resolve() else Palette.textSecondary,
                modifier = Modifier.size(Metrics.iconSmall),
            )
        }

        Row(
            modifier = Modifier.weight(1f)
                .minimumInteractiveComponentSize(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(app.name, style = NoopType.body, color = Palette.textPrimary, modifier = Modifier.weight(1f))
            Icon(
                if (channelsExpanded) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore,
                contentDescription = null,
                tint = Palette.textSecondary,
                modifier = Modifier.size(Metrics.iconSmall),
            )
        }
    }
}

@Composable
internal fun WristChannelShortcut(id: String) {
    val context = LocalContext.current
    val app = context.packageName
    val master = rememberWristAlertsEnabled()
    val label = NoopWristChannels.label(id) { context.getString(it) }
    fun read() = WristAlertChannel(id, label, NotifPrefs.channelEnabled(context, app, id),
        NotifPrefs.channelPattern(context, app, id))
    var channel by remember(context, id, label) { mutableStateOf(read()) }
    DisposableEffect(context, id, label) {
        val stop = NotifPrefs.observeOwnChannel(context, id) { channel = read() }
        onDispose { stop() }
    }
    val shared = NoopWristChannels.shared(id)
    val pattern = if (channel.enabled) channel.pattern.localizedLabel() else stringResource(R.string.forge_st_off)
    val detail = when {
        !master -> stringResource(R.string.wrist_master_off)
        shared -> stringResource(R.string.wrist_shared_pattern, pattern)
        else -> pattern
    }
    FeatureShortcut(R.string.wrist_channel_link, detail = detail) { close ->
        val vm = viewModel<AppViewModel>()
        if (!master) {
            ForgeSettings(vm, onClose = close, initialPage = ForgeSettingsPage.WristAlerts)
        } else {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) {
                Hosted(stringResource(R.string.fsp3_wrist_apps), close) {
                    NotificationsSettingsScreen(vm, targetChannel = id)
                }
            }
        }
    }
}

@Composable
private fun AppChannelRow(
    appId: String,
    channel: WristAlertChannel,
    interactive: Boolean,
    onTest: ((String, String) -> Unit)?,
) {
    val context = LocalContext.current
    Column(Modifier.padding(start = Metrics.space16)) {
        val label = if (channel.label.isBlank()) stringResource(R.string.notif_default_channel) else channel.label
        FormToggleRow(
            label = label,
            checked = channel.enabled,
            enabled = interactive,
            onChange = { NotifPrefs.setChannelEnabled(context, appId, channel.id, it) },
        )
        if (channel.enabled) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(Metrics.space8),
            ) {
                BuzzPatternButton(channel.pattern, interactive, label) {
                    NotifPrefs.setChannelPattern(context, appId, channel.id, it)
                }
                if (onTest != null) TestIconButton(interactive, label) { onTest(appId, channel.id) }
            }
        }
    }
}

// MARK: - Test buttons

@Composable
internal fun TestIconButton(enabled: Boolean, appName: String, onClick: () -> Unit) {
    val shape = RoundedCornerShape(Metrics.space8)
    val tint = if (enabled) Palette.accent else Palette.textTertiary
    Box(
        modifier = Modifier
            .size(Metrics.sectionGap)
            .clip(shape)
            .background(Palette.accent.copy(alpha = if (enabled) 0.12f else 0.04f))
            .border(Metrics.divider, tint.copy(alpha = 0.30f), shape)
            .clickable(enabled = enabled, onClick = onClick)
            .semantics { contentDescription = uiString(R.string.l10n_notifications_settings_screen_test_appname_buzz_dbae5be3, appName) },
        contentAlignment = Alignment.Center,
    ) {
        Icon(Icons.Filled.PlayArrow, contentDescription = null, tint = tint, modifier = Modifier.size(Metrics.space16))
    }
}

@Composable
private fun PillButton(label: String, icon: ImageVector, enabled: Boolean, onClick: () -> Unit) {
    val shape = RoundedCornerShape(50)
    val colors = Forge.colors
    val tint = if (enabled) colors.accent else colors.textTertiary
    Row(
        modifier = Modifier
            .clip(shape)
            .background(colors.accent.copy(alpha = if (enabled) 0.12f else 0.04f))
            .border(Metrics.divider, tint.copy(alpha = 0.30f), shape)
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = Metrics.space12, vertical = Metrics.space6),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Metrics.space6),
    ) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(Metrics.space14))
        Text(label, style = NoopType.caption, color = tint)
    }
}

// MARK: - Label + help + switch row (mirrors FormToggleRow)

@Composable
internal fun FormToggleRow(
    label: String,
    help: String? = null,
    checked: Boolean,
    enabled: Boolean = true,
    onChange: (Boolean) -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .minimumInteractiveComponentSize()
            .padding(vertical = Metrics.space4),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(Metrics.space2)) {
            Text(label, style = NoopType.body, color = Palette.textPrimary)
            if (help != null) Text(help, style = NoopType.footnote, color = Palette.textTertiary)
        }
        Spacer(Modifier.width(Metrics.space16))
        NoopSwitch(checked = checked, onChange = onChange, enabled = enabled, label = label)
    }
}

// MARK: - Shared bits

@Composable
private fun NoopSwitch(
    checked: Boolean,
    onChange: (Boolean) -> Unit,
    enabled: Boolean = true,
    label: String,
) {
    Switch(
        checked = checked,
        onCheckedChange = onChange,
        enabled = enabled,
        colors = SwitchDefaults.colors(
            checkedThumbColor = Palette.surfaceBase,
            checkedTrackColor = Palette.accent,
            uncheckedThumbColor = Palette.textSecondary,
            uncheckedTrackColor = Palette.surfaceInset,
            uncheckedBorderColor = Palette.hairline,
        ),
        modifier = Modifier.semantics { contentDescription = label },
    )
}

@Composable
private fun RowDivider() {
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(Metrics.divider)
            .padding(vertical = Metrics.space4)
            .background(Palette.hairline),
    )
}
