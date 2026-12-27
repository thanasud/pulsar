package com.noop.ui.forge

import kotlinx.coroutines.withContext
import kotlinx.coroutines.Dispatchers
import com.noop.core.CoreBackupChecks
import com.noop.ingest.WhoopCsvExporter
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.material.icons.rounded.Dashboard
import androidx.compose.runtime.CompositionLocalProvider
import com.noop.ui.LightTokens
import com.noop.ui.DarkTokens
import com.noop.ui.PaletteTokens
import com.noop.ui.HostedPalette
import com.noop.ui.LocalHostedChrome
import com.noop.ui.HostedChrome
import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Lightbulb
import androidx.compose.material.icons.rounded.DeviceHub
import androidx.compose.material.icons.rounded.Speed
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.FitnessCenter
import androidx.compose.material.icons.rounded.TrackChanges
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.Help
import androidx.compose.material.icons.rounded.AccountCircle
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Battery5Bar
import androidx.compose.material.icons.rounded.Functions
import androidx.compose.material.icons.rounded.NotificationsActive
import androidx.compose.material.icons.rounded.School
import androidx.compose.material.icons.rounded.Science
import androidx.compose.material.icons.rounded.SettingsInputAntenna
import androidx.compose.material.icons.rounded.Storage
import androidx.compose.material.icons.rounded.PanTool
import androidx.compose.material.icons.rounded.TouchApp
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.CloudSync
import androidx.compose.material.icons.rounded.Dns
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.IosShare
import androidx.compose.material.icons.rounded.TableChart
import androidx.compose.material.icons.rounded.Upload
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Contrast
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.Language
import androidx.compose.material.icons.rounded.Map
import androidx.compose.material.icons.rounded.Remove
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.UnfoldMore
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.foundation.selection.selectable
import androidx.compose.material.icons.rounded.Check
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.noop.BuildConfig
import com.noop.BuildIdentity
import com.noop.R
import android.widget.Toast
import androidx.lifecycle.viewmodel.compose.viewModel
import com.noop.analytics.ClockFormatPreference
import com.noop.analytics.DayCycleMode
import com.noop.analytics.SkinTempDisplay
import com.noop.ble.PuffinExperiment
import com.noop.core.CoreShadow
import com.noop.push.SelfHostedPushScreen
import com.noop.ui.AppViewModel
import com.noop.ui.CardAppearance
import com.noop.ui.BackupSyncScreen
import com.noop.ui.ClassicSettingsCard
import com.noop.ui.CoachSettingsScreen
import com.noop.ui.CoachViewModel
import com.noop.ui.DataSourcesScreen
import com.noop.ui.HealthConnectWeightSync
import com.noop.ui.HowNoopWorksScreen
import com.noop.ui.HrvWindow
import com.noop.ui.NoopLimitationsScreen
import com.noop.ui.NotificationsSettingsScreen
import com.noop.ui.Palette
import com.noop.ui.PowerSavingScreen
import com.noop.ui.ScoringGuideScreen
import com.noop.ui.SettingsScreen
import com.noop.ui.StepsCalibrationScreen
import com.noop.ui.TemperatureUnit
import com.noop.ui.TestCentreScreen
import com.noop.ui.WhatsNewSheet
import com.noop.ui.WhoopModelComparisonScreen
import com.noop.ui.setAppIcon
import com.noop.ui.waistCmStep
import com.noop.ui.watchActive
import com.noop.ui.waistInchesStep
import com.noop.ui.AppLanguage
import com.noop.ui.AppLanguagePrefs
import com.noop.ui.AppearanceMode
import com.noop.ui.AppearancePrefs
import com.noop.ui.ClockPrefs
import com.noop.ui.EffortScale
import com.noop.ui.NoopPrefs
import com.noop.ui.ProfileStore
import com.noop.ui.UnitFormatter
import com.noop.ui.UnitPrefs
import com.noop.ui.UnitSystem
import com.noop.update.UpdateCheck
import com.noop.update.UpdateWatch
import kotlin.math.roundToInt
import kotlinx.coroutines.launch

// Settings › Calculations and Data and backup.

@Composable
internal fun CalculationsSection(viewModel: AppViewModel, change: (() -> Unit) -> Unit, onOpen: (ForgeSettingsSub) -> Unit) {
    val context = LocalContext.current
    val experiment = remember { PuffinExperiment.from(context) }
    // Day start rescores at once through the view model, as the classic row does.
    val dayCycle = NoopPrefs.dayCycleMode(context)
    // iOS `calculationGroups`, in its order: the page's note first, then one group per setting (Day start, HRV window,
    // Sleep stage method, Wake check), its menu or switch alone on the card and what it does as the footer under it.
    Text(stringResource(R.string.fsw4_calc_blurb), style = Forge.type.footnote, color = Forge.colors.textSecondary,
         modifier = Modifier.padding(horizontal = ForgeMetrics.space4))
    val dayLabel: @Composable (DayCycleMode) -> String = {
        stringResource(if (it == DayCycleMode.SLEEP_ONSET) R.string.fsw4_falling_asleep else R.string.fsw4_midnight)
    }
    SettingsCard(title = null, blurb = stringResource(if (dayCycle == DayCycleMode.SLEEP_ONSET) R.string.fsw4_day_sleep_note else R.string.fsw4_day_midnight_note)) {
        SettingRow(stringResource(R.string.fsw4_day_start)) {
            MenuPicker(dayLabel(dayCycle), listOf(DayCycleMode.SLEEP_ONSET, DayCycleMode.MIDNIGHT), label = dayLabel,
                       onSelect = { change { viewModel.setDayCycleMode(it) } })
        }
    }
    // No Effort-model switch: the shared core scores Effort with one fitted curve since #2438 and ignores the
    // former Banister preference (`CoreAnalysis.Settings.effortBanister`), as iOS removed its row.
    // The three sleep settings below act on a strap's own night (HRV window, stager, motion wake check). A watch night
    // keeps the watch's stages and HRV, so for a watch wearer they would change nothing: one line says so, as on iOS.
    if (viewModel.watchActive()) {
        Text(stringResource(R.string.watch_sleep_settings_note), style = Forge.type.footnote, color = Forge.colors.textSecondary,
             modifier = Modifier.padding(horizontal = ForgeMetrics.space4))
    } else {
        val hrvLabel: @Composable (HrvWindow) -> String = {
            stringResource(if (it == HrvWindow.DEEP_SLEEP) R.string.forge_settings_hrv_deep else R.string.forge_settings_hrv_night)
        }
        SettingsCard(title = null, blurb = stringResource(R.string.fsw4_hrv_note)) {
            SettingRow(stringResource(R.string.fsw4_hrv_window)) {
                MenuPicker(hrvLabel(UnitPrefs.hrvWindow(context)), listOf(HrvWindow.WHOLE_NIGHT, HrvWindow.DEEP_SLEEP), label = hrvLabel,
                           onSelect = {
                               // The classic row clears the analysis watermark and syncs, so recent nights are scored again.
                               change {
                                   UnitPrefs.setHrvWindow(context, it)
                                   NoopPrefs.setAnalyzeWatermark(context, "")
                                   viewModel.syncNow()
                               }
                               Toast.makeText(context, context.getString(R.string.forge_settings_hrv_rescoring), Toast.LENGTH_LONG).show()
                           })
            }
        }
        // V3 runs in the shared Swift core; the optional legacy Kotlin screen keeps its V1/V2 choice.
        if (com.noop.core.CoreDailyRows.coreReads(context)) {
            SettingsCard(title = null, blurb = stringResource(R.string.sleep_stager_method_detail)) {
                SettingRow(stringResource(R.string.sleep_stager_method)) {
                    MenuPicker(experiment.sleepStagerMethod.uppercase(java.util.Locale.ROOT),
                               com.noop.ble.PuffinExperiment.SLEEP_METHODS,
                               label = { it.uppercase(java.util.Locale.ROOT) }, onSelect = { method ->
                                   change { viewModel.setSleepStagerMethod(method) }
                               })
                }
            }
        } else {
            SettingsCard(title = null, blurb = stringResource(R.string.l10n_settings_screen_a_transparent_cardiorespiratory_recipe_that_recovers_eebe00c2)) {
                ToggleRow(stringResource(R.string.l10n_settings_screen_sleep_staging_v2_a4176770), null,
                          experiment.experimentalSleepV2) { on -> change { viewModel.setSleepStagerMethod(if (on) "v2" else "v1") } }
            }
        }
        SettingsCard(title = null, blurb = stringResource(R.string.fsw4_wake_note)) {
            ToggleRow(stringResource(R.string.fsw4_wake_check), null,
                      experiment.motionAwareWake) { on -> change { experiment.motionAwareWake = on } }
        }
    }
    // "If scores look wrong" (iOS `AnalysisMaintenanceSettingsCard`): the status of the engine, Refresh today,
    // Recalculate the last 21 days and Reset Charge baseline, in `ForgeSettingsScoreRepair.kt`. The Charge row that
    // opened the classic card is gone: its one button lives here, with the confirmation, as on iOS.
    ScoreRepairSection(viewModel)
}

@Composable
internal fun DataBackupSection(viewModel: AppViewModel, onOpen: (ForgeSettingsSub) -> Unit) {
    // One way to the Backup page (decision 2026-12-08): the folder, the checked list, and export, import and the CSV all
    // live there now, as on the iPhone. The row says when backups keep failing.
    var words by remember { mutableStateOf<Map<String, String>>(emptyMap()) }
    var failing by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        val (texts, failed) = withContext(Dispatchers.IO) { CoreBackupChecks.texts() to CoreBackupChecks.failing() }
        words = texts
        failing = failed
    }
    // "Your data" leads the page: what is recorded, where it is kept and every way it can leave (iOS `yourDataEntry`).
    SettingsCard(title = null, blurb = null) {
        // Symbols in their menu topics (ForgeMenuHues); no hue twice on this page.
        TileLinkRow(Icons.Rounded.PanTool, MenuTopic.journal.color(), stringResource(R.string.forge_your_data),
                    stringResource(R.string.forge_your_data_sub)) { onOpen(ForgeSettingsSub.YourData) }
        // What the app learned from the wearer's answers (iOS `CounterpartSettingsEntry.learned`).
        TileLinkRow(Icons.Rounded.Lightbulb, MenuTopic.coach.color(),
                    stringResource(R.string.learned_title), stringResource(R.string.learned_entry_sub)) {
            onOpen(ForgeSettingsSub.Learned)
        }
    }
    SettingsCard(title = stringResource(R.string.fsw4_backup_group), blurb = words["subtitle"]) {
        TileLinkRow(Icons.Rounded.CloudSync, MenuTopic.water.color(),
                    words["title"] ?: stringResource(R.string.fsw4_backup_sync),
                    if (failing) words["settingsFailing"] else words["settingsDetail"]) { onOpen(ForgeSettingsSub.BackupSync) }
    }
    SettingsCard(title = stringResource(R.string.fsw4_imports_group), blurb = stringResource(R.string.fsw4_imports_blurb)) {
        // Where the space goes and a one-tap clean-up (iOS `StorageView`), after Data sources as on iOS.
        // water teal is Backup & sync's; the neighbouring blue
        TileLinkRow(Icons.Rounded.Storage, MenuHue.blue.color(), stringResource(R.string.nav_data_sources),
                    stringResource(R.string.forge_settings_data_sources_detail)) { onOpen(ForgeSettingsSub.DataSources) }
        RowDivider()
        TileLinkRow(Icons.Rounded.Dns, MenuTopic.neutral.color(), stringResource(R.string.fsp5_storage_title),
                    stringResource(R.string.fsp5_storage_subtitle)) { onOpen(ForgeSettingsSub.Storage) }
        // Self-hosted push moved into the Lab (decision 13, navigation round 2026-12-17).
    }
}
