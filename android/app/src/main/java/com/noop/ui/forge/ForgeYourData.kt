package com.noop.ui.forge

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowCircleDown
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Block
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Cloud
import androidx.compose.material.icons.rounded.CloudOff
import androidx.compose.material.icons.rounded.DeleteForever
import androidx.compose.material.icons.rounded.DirectionsWalk
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.FitnessCenter
import androidx.compose.material.icons.rounded.Folder
import androidx.compose.material.icons.rounded.Groups
import androidx.compose.material.icons.rounded.MedicalServices
import androidx.compose.material.icons.rounded.MonitorHeart
import androidx.compose.material.icons.rounded.PersonOff
import androidx.compose.material.icons.rounded.PhoneAndroid
import androidx.compose.material.icons.rounded.Thermostat
import androidx.compose.material.icons.rounded.ThumbUp
import androidx.compose.material.icons.rounded.Upload
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material.icons.rounded.WaterDrop
import androidx.compose.material.icons.rounded.WbCloudy
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.SwiftCore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

// Analysis migration required: no. A page that presents settings; no derived value changes.

/** "Your data" from the core (`coach.yourData`, iOS `YourDataView` over `DataExits`). */
internal object CoreYourData {
    data class Row(val id: String, val title: String, val detail: String, val state: String?, val stateText: String?)
    data class Group(val title: String, val note: String?, val rows: List<Row>)
    data class Page(val title: String, val subtitle: String, val groups: List<Group>)

    /** The settings only Android knows, handed to the core's one resolver. */
    suspend fun read(context: android.content.Context): Page? {
        runCatching { com.noop.core.CoreCoach.configureFromStores(context) }
        com.noop.ui.forge.ProjectSharingState.read()
        val args = JSONObject()
            .put("coachEnabled", com.noop.ui.NoopPrefs.coachEnabled(context))
            .put("backupFolderChosen", com.noop.ui.BackupSyncPrefs.treeUri(context) != null)
            .put("autoBackup", com.noop.ui.BackupSyncPrefs.autoEnabled(context))
            .put("hevyConnected", runCatching { com.noop.core.CoreHevyImport.connected(context) }.getOrDefault(false))
            .put("hevyAutoSync", runCatching { com.noop.core.CoreHevyImport.autoPlan(context).seconds != null }.getOrDefault(false))
            .put("projectSharing", ProjectSharingState.isOn)
            .put("updateCheck", com.noop.update.UpdateWatch.isEnabled(context))
            .put("weather", com.noop.core.CoreRace.call(context, "weatherConsent")?.optBoolean("on") == true)
        val o = SwiftCore.call("coach.yourData", args.toString())?.let { runCatching { JSONObject(it) }.getOrNull() } ?: return null
        fun JSONObject.s(k: String) = if (!has(k) || isNull(k)) null else optString(k)
        val groups = o.optJSONArray("groups") ?: return null
        return Page(o.optString("title"), o.optString("subtitle"), (0 until groups.length()).map { groups.getJSONObject(it) }.map { g ->
            val rows = g.optJSONArray("rows")
            Group(g.optString("title"), g.s("note"), (0 until (rows?.length() ?: 0)).map { rows!!.getJSONObject(it) }.map {
                Row(it.optString("id"), it.optString("title"), it.optString("detail"), it.s("state"), it.s("stateText"))
            })
        })
    }
}

/**
 * Each fact's and route's picture, as iOS's symbols, in its menu colour (ForgeMenuHues): the topic it is about, with an
 * explicit hue where its section already carries that colour. What NOOP does not do stays neutral grey.
 */
@Composable
private fun yourDataIcon(id: String): Pair<ImageVector, Color> = when (id) {
    // What the strap records.
    "heart" -> Icons.Rounded.Favorite to MenuTopic.heart.color()
    "beats" -> Icons.Rounded.MonitorHeart to MenuHue.pink.color()          // heart red is heart rate's
    "movement" -> Icons.Rounded.DirectionsWalk to MenuTopic.training.color()
    "temperature" -> Icons.Rounded.Thermostat to MenuHue.yellow.color()    // no topic of its own; warmth
    "oxygen" -> Icons.Rounded.WaterDrop to MenuHue.blue.color()            // heart red is heart rate's
    "ecg" -> Icons.Rounded.MonitorHeart to MenuHue.mint.color()            // heart red is heart rate's
    "logged" -> Icons.Rounded.Edit to MenuTopic.journal.color()
    // Where it is kept.
    "device" -> Icons.Rounded.PhoneAndroid to MenuTopic.device.color()
    "server" -> Icons.Rounded.CloudOff to MenuTopic.neutral.color()
    "delete" -> Icons.Rounded.DeleteForever to ForgeTokens.Color.systemRed.resolve() // destructive, red by meaning
    // Every way out.
    "coach" -> Icons.Rounded.AutoAwesome to MenuTopic.coach.color()
    "backupFolder" -> Icons.Rounded.Folder to MenuTopic.water.color()
    "healthWriteBack" -> Icons.Rounded.Cloud to MenuHue.red.color()        // water teal is the backup's; the health store's heart
    "shortcutsExport" -> Icons.Rounded.Cloud to MenuHue.cyan.color()       // water teal is the backup's
    "hevy" -> Icons.Rounded.FitnessCenter to MenuTopic.training.color()
    "projectSharing" -> Icons.Rounded.ThumbUp to MenuTopic.goals.color()   // thumbs and wishes for the roadmap
    "updateCheck" -> Icons.Rounded.ArrowCircleDown to MenuTopic.device.color()
    "weather" -> Icons.Rounded.WbCloudy to MenuHue.brown.color()           // blue is the device's
    "manualExport" -> Icons.Rounded.Upload to MenuHue.indigo.color()       // water teal is the backup's
    // What NOOP does not do: statements, not menu rows.
    "account" -> Icons.Rounded.PersonOff to MenuTopic.neutral.color()
    "others" -> Icons.Rounded.Groups to MenuTopic.neutral.color()
    "diagnosis" -> Icons.Rounded.MedicalServices to MenuTopic.neutral.color()
    "tracking" -> Icons.Rounded.VisibilityOff to MenuTopic.neutral.color()
    else -> Icons.Rounded.Cloud to MenuTopic.neutral.color()
}

/**
 * "Your data" (Settings › Data & backup, iOS `YourDataView`): what the strap records, where it is kept, every way
 * anything can leave with its current state and a way to its setting, and what NOOP does not do.
 */
@Composable
internal fun YourDataPage(onBack: () -> Unit, onOpen: (ForgeSettingsSub) -> Unit, onOpenPage: (ForgeSettingsPage) -> Unit = {}) {
    val context = LocalContext.current
    // "Export everything" opens over this page, as a pushed page does on the iPhone.
    var exportOpen by rememberSaveable { mutableStateOf(false) }
    if (exportOpen) { ExportEverythingPage(onBack = { exportOpen = false }); return }
    var weatherOpen by rememberSaveable { mutableStateOf(false) }
    if (weatherOpen) { WeatherSettingsPage(onBack = { weatherOpen = false }); return }
    // "Delete everything on this phone" (iOS `DeleteEverythingView`): what goes and what stays first, then a
    // confirmation that it cannot be undone.
    var deleteStep by rememberSaveable { mutableIntStateOf(0) }
    var read by remember { mutableStateOf(false) }
    val page by produceState<CoreYourData.Page?>(null) {
        value = withContext(Dispatchers.IO) { runCatching { CoreYourData.read(context) }.getOrNull() }
        read = true
    }
    val onPhone = stringResource(R.string.forge_your_data_on_phone)
    val ecg = stringResource(R.string.forge_your_data_ecg)
    SettingsColumn {
        PageTitle(page?.title ?: stringResource(R.string.forge_your_data), onBack)
        val p = page ?: run { if (!read) ForgePageLoading(cards = 3); return@SettingsColumn }
        Text(p.subtitle, style = Forge.type.subhead, color = Forge.sceneInk.secondary)
        p.groups.forEach { g ->
            SettingsCard(title = g.title, blurb = g.note) {
                g.rows.forEachIndexed { i, r ->
                    if (i > 0) RowDivider()
                    // The two lines that name the device are Android's own words.
                    val row = when (r.id) {
                        "device" -> r.copy(title = onPhone)
                        "ecg" -> r.copy(detail = ecg)
                        else -> r
                    }
                    // Each route opens its own setting, as on the iPhone; the exports by hand sit on the page this one
                    // was opened from.
                    val open: (() -> Unit)? = when (r.id) {
                        "backupFolder" -> { { onOpen(ForgeSettingsSub.BackupSync) } }
                        "hevy" -> { { onOpen(ForgeSettingsSub.DataSources) } }
                        "projectSharing" -> { { onOpen(ForgeSettingsSub.ProjectRoadmap) } }
                        "coach" -> { { onOpenPage(ForgeSettingsPage.Coach) } }
                        "updateCheck" -> { { onOpenPage(ForgeSettingsPage.About) } }
                        "weather" -> { { weatherOpen = true } }
                        "manualExport" -> { { exportOpen = true } }
                        else -> null
                    }
                    YourDataRow(row, open)
                }
            }
            // Before "What NOOP does not do", as on the iPhone: everything at once, to take along.
            if (g === p.groups.getOrNull(p.groups.size - 2)) {
                SettingsCard(title = stringResource(R.string.e_your_data_all_title), blurb = null) {
                    LinkRow(stringResource(R.string.e_export_title), stringResource(R.string.e_export_row_detail)) {
                        exportOpen = true
                    }
                    RowDivider()
                    ActionRow(null, stringResource(R.string.e_delete_title), destructive = true) { deleteStep = 1 }
                }
            }
        }
    }
    DeleteEverythingDialogs(deleteStep, onStep = { deleteStep = it }, onExportFirst = { exportOpen = true })
}

/**
 * The two steps of "Delete everything on this phone": what goes and what stays, with the export first on offer, then
 * the confirmation. Android clears the app's data itself (`ActivityManager.clearApplicationUserData`), which ends the
 * app; the next start shows setup.
 */
@Composable
private fun DeleteEverythingDialogs(step: Int, onStep: (Int) -> Unit, onExportFirst: () -> Unit) {
    val context = LocalContext.current
    val colors = Forge.colors
    val critical = ForgeTokens.StrandPalette.statusCritical.resolve()
    when (step) {
        1 -> AlertDialog(
            onDismissRequest = { onStep(0) },
            containerColor = colors.surface,
            title = { Text(stringResource(R.string.e_delete_title), style = Forge.type.title2, color = colors.text) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                    Text(stringResource(R.string.e_delete_goes), style = Forge.type.subhead, color = colors.textSecondary)
                    Text(stringResource(R.string.e_delete_stays), style = Forge.type.subhead, color = colors.textSecondary)
                    Text(stringResource(R.string.e_delete_export_first), style = Forge.type.body, color = colors.accent,
                         modifier = Modifier.fillMaxWidth().heightIn(min = ForgeMetrics.minHitTarget)
                             .clickable(role = Role.Button) { onStep(0); onExportFirst() }
                             .padding(vertical = ForgeMetrics.space2))
                }
            },
            confirmButton = {
                TextButton(onClick = { onStep(2) }) { Text(stringResource(R.string.e_delete_continue), color = critical) }
            },
            dismissButton = {
                TextButton(onClick = { onStep(0) }) { Text(stringResource(R.string.forge_cancel), color = colors.textSecondary) }
            },
        )
        2 -> AlertDialog(
            onDismissRequest = { onStep(0) },
            containerColor = colors.surface,
            title = { Text(stringResource(R.string.e_delete_confirm_title), style = Forge.type.title2, color = colors.text) },
            text = { Text(stringResource(R.string.e_delete_confirm_text), style = Forge.type.subhead, color = colors.textSecondary) },
            confirmButton = {
                TextButton(onClick = {
                    onStep(0)
                    val am = context.getSystemService(android.content.Context.ACTIVITY_SERVICE) as? android.app.ActivityManager
                    if (am?.clearApplicationUserData() != true) {
                        android.widget.Toast.makeText(context, context.getString(R.string.e_delete_failed),
                                                      android.widget.Toast.LENGTH_LONG).show()
                    }
                }) { Text(stringResource(R.string.e_delete_now), color = critical) }
            },
            dismissButton = {
                TextButton(onClick = { onStep(0) }) { Text(stringResource(R.string.forge_cancel), color = colors.textSecondary) }
            },
        )
        else -> {}
    }
}

/** iOS `WeatherSettingsView`: the weather's one switch. Off until the wearer said yes; off again, nothing more is asked. */
@Composable
internal fun WeatherSettingsPage(onBack: () -> Unit) {
    val context = LocalContext.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    var consent by remember { mutableStateOf<JSONObject?>(null) }
    androidx.compose.runtime.LaunchedEffect(Unit) { consent = com.noop.core.CoreRace.call(context, "weatherConsent") }
    SettingsColumn {
        PageTitle(com.noop.core.StudioText.t("Weather"), onBack)
        val c = consent
        if (c == null) { ForgePageLoading(cards = 1); return@SettingsColumn }
        SettingsCard(title = null, blurb = null) {
            com.noop.ui.forge.studio.BuilderToggle(com.noop.core.StudioText.t("Read the weather"), c.optBoolean("on"), { on ->
                scope.launch { com.noop.core.CoreRace.call(context, "weatherConsent", JSONObject().put("on", on))?.let { consent = it } }
            }, subtitle = c.optString("info"))
        }
        Text(com.noop.core.StudioText.t("Weather: Open-Meteo"), style = Forge.type.footnote, color = Forge.colors.textSecondary)
    }
}

@Composable
private fun YourDataRow(r: CoreYourData.Row, onClick: (() -> Unit)?) {
    val colors = Forge.colors
    val (icon, tint) = yourDataIcon(r.id)
    Row(Modifier.fillMaxWidth().heightIn(min = ForgeMetrics.minHitTarget)
            .then(if (onClick != null) Modifier.clickable(role = Role.Button, onClick = onClick) else Modifier)
            .semantics(mergeDescendants = true) {}
            .padding(vertical = ForgeMetrics.space2),
        verticalAlignment = Alignment.CenterVertically) {
        ForgeMenuIcon(icon, tint, SettingsGlyphSize)
        Spacer(Modifier.width(ForgeMetrics.space3))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(r.title, style = Forge.type.body, color = colors.text)
            Text(r.detail, style = Forge.type.footnote, color = colors.textSecondary)
        }
        r.stateText?.let {
            Spacer(Modifier.width(ForgeMetrics.space2))
            Text(it, style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold), maxLines = 1,
                 color = when (r.state) {
                     "automatic" -> colors.charge
                     "whenYouAct" -> colors.textSecondary
                     else -> colors.textTertiary
                 })
        }
        if (onClick != null) {
            Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = colors.textTertiary, modifier = Modifier.size(18.dp))
        }
    }
}
