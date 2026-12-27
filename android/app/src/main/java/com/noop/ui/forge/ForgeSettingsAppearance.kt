package com.noop.ui.forge

import kotlinx.coroutines.withContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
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
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.border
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
import androidx.compose.material.icons.rounded.AccessTime
import androidx.compose.material.icons.rounded.CalendarToday
import androidx.compose.material.icons.rounded.DirectionsRun
import androidx.compose.material.icons.rounded.Straighten
import androidx.compose.material.icons.rounded.Thermostat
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
import androidx.compose.material.icons.rounded.TouchApp
import androidx.compose.material.icons.rounded.Add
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
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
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
import androidx.compose.foundation.selection.selectableGroup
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
import androidx.compose.ui.draw.clip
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
import com.noop.ui.waistInchesStep
import com.noop.ui.AppLanguage
import com.noop.ui.AccentColor
import com.noop.ui.AccentPrefs
import com.noop.ui.ChartStyle
import com.noop.ui.ChartStylePrefs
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

// Settings › Language and units, Appearance, Today cards and the background.

internal val ForgeColorProfile.settingsLabelRes: Int
    get() = when (this) {
        ForgeColorProfile.Colorful -> R.string.forge_ap_colorful
        ForgeColorProfile.Stone -> R.string.forge_ap_stone
        ForgeColorProfile.Slate -> R.string.forge_ap_slate
        ForgeColorProfile.Sage -> R.string.forge_ap_sage
        ForgeColorProfile.Ember -> R.string.forge_ap_ember
    }

@Composable
internal fun LanguageUnitsSection(context: Context, change: (() -> Unit) -> Unit) {
    val language = AppLanguagePrefs.selected(context)
    val scope = rememberCoroutineScope()
    val systemDefault = stringResource(R.string.settings_language_system)
    SettingsCard(title = stringResource(R.string.settings_language), blurb = null) {
        SettingRow(stringResource(R.string.settings_language)) {
            MenuPicker(if (language == AppLanguage.SYSTEM) systemDefault else language.autonym, AppLanguage.entries.toList(),
                       label = { if (it == AppLanguage.SYSTEM) systemDefault else it.autonym },
                       onSelect = { option ->
                           if (option != language) {
                               // Every string switches at once by recreating the activity, as the classic row does.
                               scope.launch {
                                   withContext(NonCancellable) { AppLanguagePrefs.set(context, option) }
                                   context.hostingActivity()?.recreate()
                               }
                           }
                       })
        }
        // The three scores keep WHOOP's English names unless the wearer asks for the app language's words
        // (`ScoreNames`); offered where the language has them written.
        if (com.noop.ui.ScoreNames.translatedHere()) {
            RowDivider()
            var named by remember { mutableStateOf(com.noop.ui.ScoreNames.inAppLanguage(context)) }
            ToggleRow(stringResource(R.string.score_names_in_my_language), stringResource(R.string.score_names_in_my_language_detail),
                      checked = named, onChange = { on ->
                          named = on
                          scope.launch {
                              withContext(NonCancellable) { com.noop.ui.ScoreNames.set(context, on) }
                              context.hostingActivity()?.recreate()
                          }
                      })
        }
        RowDivider()
        val clock = ClockPrefs.preference(context)
        val clockLabel: @Composable (ClockFormatPreference) -> String = {
            when (it) {
                ClockFormatPreference.TWELVE_HOUR -> stringResource(R.string.l10n_settings_screen_12_hour_41c18ba0)
                ClockFormatPreference.TWENTY_FOUR_HOUR -> stringResource(R.string.l10n_settings_screen_24_hour_18e86819)
                else -> systemDefault
            }
        }
        SettingsChoiceRow(
            stringResource(R.string.l10n_settings_screen_clock_04f6b3ea), Icons.Rounded.AccessTime,
            listOf(ClockFormatPreference.SYSTEM, ClockFormatPreference.TWELVE_HOUR, ClockFormatPreference.TWENTY_FOUR_HOUR),
            clock, clockLabel, tint = MenuTopic.device.color(),
        ) {
            change { ClockPrefs.setPreference(context, it) }
            // The core writes times too (a letter, "last seen at"), so it learns the choice at once.
            scope.launch { withContext(NonCancellable) { AppLanguagePrefs.applyToCore(context) } }
        }
        RowDivider()
        // The first day of the week (iOS `TrainingWeekStart`): training, the weekly review and the week strips follow it.
        val weekLabel: @Composable (Boolean) -> String = { stringResource(if (it) R.string.fsp4_sunday else R.string.fsp4_monday) }
        SettingsChoiceRow(
            stringResource(R.string.fsp4_week_start), Icons.Rounded.CalendarToday,
            listOf(false, true),
            // no topic of its own; a free hue for the calendar
            WeekStartPrefs.sundayFirst(context), weekLabel, tint = MenuHue.yellow.color(),
        ) { change { WeekStartPrefs.set(context, it) } }
        Text(stringResource(R.string.fsp4_week_start_note), style = Forge.type.caption, color = Forge.colors.textSecondary)
    }
    SettingsCard(title = stringResource(R.string.l10n_settings_screen_units_12748281),
                 blurb = stringResource(R.string.forge_settings_units_blurb)) {
        val bodyLabel: @Composable (UnitSystem) -> String = {
            stringResource(if (it == UnitSystem.METRIC) R.string.onboarding_metric else R.string.onboarding_imperial)
        }
        SettingsChoiceRow(
            stringResource(R.string.units_body_measurements), Icons.Rounded.Straighten,
            listOf(UnitSystem.METRIC, UnitSystem.IMPERIAL),
            UnitPrefs.system(context), bodyLabel, tint = MenuTopic.body.color(),
        ) { change { NoopPrefs.setUnitSystem(context, it) } }
        RowDivider()
        val distanceLabel: @Composable (UnitSystem) -> String = {
            stringResource(if (it == UnitSystem.METRIC) R.string.units_kilometres else R.string.units_miles)
        }
        SettingsChoiceRow(
            stringResource(R.string.units_exercise_distance_pace), Icons.Rounded.DirectionsRun,
            listOf(UnitSystem.METRIC, UnitSystem.IMPERIAL),
            UnitPrefs.distanceSystem(context), distanceLabel, tint = MenuTopic.training.color(),
        ) { change { NoopPrefs.setDistanceUnitSystem(context, it) } }
        RowDivider()
        // Unset follows the body measurements, which is what the first choice says.
        val temperatureRaw = NoopPrefs.of(context).getString(NoopPrefs.KEY_TEMPERATURE_UNIT, null)
            ?.takeIf { raw -> TemperatureUnit.entries.any { it.raw == raw } } ?: ""
        val temperatureLabel: @Composable (String) -> String = {
            when (it) {
                TemperatureUnit.CELSIUS.raw -> "°C"
                TemperatureUnit.FAHRENHEIT.raw -> "°F"
                else -> stringResource(R.string.units_follow_body)
            }
        }
        SettingsChoiceRow(
            stringResource(R.string.l10n_settings_screen_temperature_0a9062a9), Icons.Rounded.Thermostat,
            listOf("", TemperatureUnit.CELSIUS.raw, TemperatureUnit.FAHRENHEIT.raw),
            // no topic of its own; warmth in a free hue
            temperatureRaw, temperatureLabel, tint = MenuHue.red.color(),
        ) { change { NoopPrefs.setTemperatureUnit(context, TemperatureUnit.fromRaw(it)) } }
        RowDivider()
        val skinLabel: @Composable (SkinTempDisplay.Kind) -> String = {
            stringResource(if (it == SkinTempDisplay.Kind.ABSOLUTE) R.string.l10n_settings_screen_temperature_0a9062a9
                           else R.string.skin_temp_vs_baseline)
        }
        SettingsChoiceRow(
            stringResource(R.string.l10n_settings_screen_skin_temperature_fc103030), Icons.Rounded.TouchApp,
            listOf(SkinTempDisplay.Kind.ABSOLUTE, SkinTempDisplay.Kind.DEVIATION),
            // body pink is the measurements'; skin temperature is read through the night
            UnitPrefs.skinTempPreferred(context), skinLabel, tint = MenuTopic.sleep.color(),
        ) { change { NoopPrefs.setSkinTempDisplay(context, it) } }
        RowDivider()
        val effortLabel: @Composable (EffortScale) -> String = { if (it == EffortScale.HUNDRED) "0–100" else "0–21" }
        SettingsChoiceRow(
            stringResource(R.string.l10n_settings_screen_effort_scale_81afa9ef), Icons.Rounded.Speed,
            listOf(EffortScale.HUNDRED, EffortScale.WHOOP),
            // training orange is distance's; how a score is shown is the coach's subject
            UnitPrefs.effortScale(context), effortLabel, tint = MenuTopic.coach.color(),
        ) { change { UnitPrefs.setEffortScale(context, it) } }
    }
}

/**
 * iOS's `ThemePreset`: a one-tap bundle of accent, chart colours, sky and card transparency. Nothing is stored; the
 * name shown is the first recipe the live settings match, or Custom. A null [chart] leaves the chart colours alone
 * (Apple Health's own palette has no Android counterpart) and matches whatever they are.
 */
internal enum class ThemePresetChoice(val labelRes: Int, val accent: String, val chart: ChartStyle?, val sky: Boolean, val opacity: Int) {
    Health(R.string.fsp4_preset_health, "systemBlue", null, false, 100),
    Mint(R.string.forge_ap_mint, "mint", ChartStyle.TITANIUM, true, 100),
    Ocean(R.string.fsp4_preset_ocean, "whoopBlue", ChartStyle.TITANIUM, true, 100),
    Classic(R.string.forge_ap_classic, "whoopBlue", ChartStyle.CLASSIC, true, 100),
    Midnight(R.string.fsp4_preset_midnight, "mint", ChartStyle.TITANIUM, false, 100),
    Frosted(R.string.fsp4_preset_frosted, "mint", ChartStyle.TITANIUM, true, 85);

    companion object {
        fun matching(accent: String, chart: ChartStyle, sky: Boolean, opacity: Int): ThemePresetChoice? =
            entries.firstOrNull { it.accent == accent && (it.chart == null || it.chart == chart) && it.sky == sky && it.opacity == opacity }
    }
}

/** A choice from a menu: the current one in the accent, the options under it (iOS's `.pickerStyle(.menu)`). */
@Composable
internal fun <T> MenuPicker(current: String, options: List<T>, label: @Composable (T) -> String, onSelect: (T) -> Unit) {
    MenuPicker(true, current, options, label, onSelect)
}

@Composable
internal fun <T> MenuPicker(enabled: Boolean, current: String, options: List<T>, label: @Composable (T) -> String, onSelect: (T) -> Unit) {
    var open by remember(enabled) { mutableStateOf(false) }
    Box {
        Text(current, style = Forge.type.body, color = if (enabled) Forge.colors.accent else Forge.colors.textTertiary,
             modifier = Modifier.clickable(enabled = enabled, role = Role.Button) { open = true }.padding(vertical = 8.dp))
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            options.forEach { option -> DropdownMenuItem(text = { Text(label(option)) }, onClick = { open = false; onSelect(option) }) }
        }
    }
}

@Composable
internal fun AppearanceSection(change: (() -> Unit) -> Unit) {
    val context = LocalContext.current
    SettingsCard(title = stringResource(R.string.fsw4_style), blurb = stringResource(R.string.fsw4_style_blurb)) {
        // The preset first, as iOS: recipes of accent, chart colours, sky and card transparency, derived from the live
        // settings, so changing any of them below turns the name into Custom.
        val matching = ThemePresetChoice.matching(ForgeAccent.raw, ChartStylePrefs.style, ForgeBackground.dayCycle,
                                                  (CardAppearance.opacity * 100).roundToInt())
        SettingRow(stringResource(R.string.fsp4_preset)) {
            MenuPicker(stringResource(matching?.labelRes ?: R.string.forge_ap_custom), ThemePresetChoice.entries.toList(),
                       label = { stringResource(it.labelRes) },
                       onSelect = { p ->
                           change {
                               ForgeAccent.set(context, p.accent)
                               p.chart?.let { ChartStylePrefs.set(context, it) }
                               ForgeBackground.setDayCycle(context, p.sky)
                               ForgeBackground.setCardOpacity(context, p.opacity)
                           }
                       })
        }
        RowDivider()
        AppearanceModeChoices { change { AppearancePrefs.set(context, it) } }
        // The new design's colour profiles, as iOS's Design card: colourful by default, Stone, Slate and Sage calm.
        if (ForgeDesign.preview) {
            RowDivider()
            SettingRow(stringResource(R.string.forge_ap_color_profile)) {
                val profileLabel: @Composable (ForgeColorProfile) -> String = { stringResource(it.settingsLabelRes) }
                MenuPicker(profileLabel(ForgeColorProfile.current), ForgeColorProfile.entries.toList(), label = profileLabel,
                          onSelect = { profile ->
                              change {
                                  // The profile brings its backdrop along, as on iOS: the sky under Colorful, none under
                                  // the calm ones; the switch stays the wearer's after that.
                                  ForgeColorProfile.set(context, profile)
                                  ForgeBackground.setDayCycle(context, profile == ForgeColorProfile.Colorful)
                              }
                          })
            }
        }
        // The score rings, a look choice since there are three: under the colour profile, as iOS (2026-11-27).
        RowDivider()
        ScoreRingsRow(change)
        if (ForgeDesign.preview) {
            // iOS shows the accent choice only for the colourful profile; the calm ones bring their own.
            if (ForgeColorProfile.current == ForgeColorProfile.Colorful) {
                RowDivider()
                val accents = listOf("systemBlue", "mint", "whoopBlue", "custom")
                val accentLabel: @Composable (String) -> String = { stringResource(when (it) {
                    "mint" -> R.string.forge_ap_mint
                    "whoopBlue" -> R.string.forge_ap_whoop_blue
                    "custom" -> R.string.forge_ap_custom
                    else -> R.string.forge_ap_system_blue
                }) }
                SettingRow(stringResource(R.string.forge_ap_accent)) {
                    val chosen = ForgeAccent.raw.takeIf { it in accents } ?: "systemBlue"
                    MenuPicker(accentLabel(chosen), accents, label = accentLabel, onSelect = { change { ForgeAccent.set(context, it) } })
                }
                // The colour itself, only while the accent is Custom (iOS shows its colour well then).
                if (ForgeAccent.raw == "custom") {
                    RowDivider()
                    SettingRow(stringResource(R.string.fsp4_custom_colour)) {
                        Box(Modifier.size(28.dp).background(Forge.colors.accent, CircleShape)
                                .border(ForgeMetrics.hairline, Forge.colors.border, CircleShape))
                    }
                    ForgeColorWell(AccentPrefs.customHex) { hex -> change { AccentPrefs.setCustomHex(context, hex) } }
                }
            }
        }
        RowDivider()
        // The launcher icon swaps manifest aliases through the classic helper; the launcher may take a moment.
        SettingRow(stringResource(R.string.l10n_settings_screen_app_icon_abde7a74)) {
            val iconLabel: @Composable (Boolean) -> String = {
                stringResource(if (it) R.string.forge_settings_icon_blue else R.string.forge_settings_icon_titanium)
            }
            MenuPicker(iconLabel(NoopPrefs.appIconNavy(context)), listOf(false, true), label = iconLabel,
                       onSelect = { navy -> change { setAppIcon(context, navy) } })
        }
    }
    // iOS's `chartsCard`: the seven chart colour styles (generated from the Swift palette, `ChartStyleTable`) and the
    // trend chart style. Display only; the data stays the same.
    SettingsCard(title = stringResource(R.string.forge_ch_cards_title), blurb = stringResource(R.string.forge_ch_blurb)) {
        val styleLabel: @Composable (ChartStyle) -> String = { stringResource(when (it) {
            ChartStyle.SIGNATURE -> R.string.forge_ch_signature
            ChartStyle.TITANIUM -> R.string.forge_ch_titanium
            ChartStyle.CLASSIC -> R.string.forge_ch_classic
            ChartStyle.HEALTH -> R.string.forge_ch_health
            ChartStyle.AURORA -> R.string.forge_ch_aurora
            ChartStyle.SUNSET -> R.string.forge_ch_sunset
            ChartStyle.FOREST -> R.string.forge_ch_forest
        }) }
        SettingRow(stringResource(R.string.forge_ch_colours)) {
            MenuPicker(styleLabel(ChartStylePrefs.style), ChartStyle.entries.toList(), label = styleLabel,
                       onSelect = { change { ChartStylePrefs.set(context, it) } })
        }
        RowDivider()
        var trend by remember { mutableStateOf(com.noop.ui.UnitPrefs.trendChartStyle(context)) }
        val trendLabel: @Composable (com.noop.ui.TrendChartStyle) -> String = {
            stringResource(if (it == com.noop.ui.TrendChartStyle.BAR) R.string.settings_trend_bars else R.string.settings_trend_line)
        }
        SettingRow(stringResource(R.string.forge_ch_trend)) {
            MenuPicker(trendLabel(trend), com.noop.ui.TrendChartStyle.entries.toList(), label = trendLabel,
                       onSelect = { s -> trend = s; change { com.noop.ui.UnitPrefs.setTrendChartStyle(context, s) } })
        }
    }
    // iOS's `appIconColorToggle` under the Style group, its meaning as the footer.
    SettingsCard(title = null, blurb = stringResource(R.string.forge_ap_coloured_icons_note)) {
        ToggleRow(stringResource(R.string.forge_ap_coloured_icons), null, ForgeIconColors.enabled) { on ->
            change { ForgeIconColors.set(context, on) }
        }
    }
    BackgroundCard()
    // iOS's Motion, one group per setting as `motionGroups`: its control on the card, what it does as the footer under it.
    // The first group carries the header. Reduce motion holds every looping surface still; the rings are chosen in Style.
    var quiet by remember { mutableStateOf(NoopPrefs.quietMotion(context)) }
    SettingsCard(title = stringResource(R.string.forge_ap_motion), blurb = stringResource(R.string.forge_ap_reduce_motion_note)) {
        ToggleRow(stringResource(R.string.forge_ap_reduce_motion), null, quiet) { on ->
            quiet = on; change { NoopPrefs.setQuietMotion(context, on) }
        }
    }
    // iOS's `heroMovementToggle`: the living rings lean and ripple as the phone moves; off, they keep their own slow
    // movement. Reduce motion above and the still ring styles hold them still regardless.
    var reacts by remember { mutableStateOf(com.noop.ui.OrganicMotion.reactsToMovement(context)) }
    SettingsCard(title = null, blurb = stringResource(R.string.forge_ap_motion_effect_note)) {
        ToggleRow(stringResource(R.string.forge_ap_motion_effect), null, reacts,
                  enabled = !quiet && ScoreRingStyle.current == ScoreRingStyle.Organic) { on ->
            reacts = on; change { com.noop.ui.OrganicMotion.setReactsToMovement(context, on) }
        }
    }
    // The coach button's slow pulse (iOS `CoachTilePrefs.breathingKey`); Reduce motion above still holds it still.
    SettingsCard(title = null, blurb = stringResource(R.string.fsp4_coach_animation_note)) {
        ToggleRow(stringResource(R.string.fsp4_coach_animation), null,
                  CoachBreathPrefs.enabled(context)) { on -> change { CoachBreathPrefs.set(context, on) } }
    }
}

/** The light, dark and split system previews in the Style card, as on iOS. */
@Composable
private fun AppearanceModeChoices(onSelect: (AppearanceMode) -> Unit) {
    val title = stringResource(R.string.l10n_settings_screen_theme_a797e309)
    val modes = listOf(AppearanceMode.SYSTEM, AppearanceMode.LIGHT, AppearanceMode.DARK)
    val label: @Composable (AppearanceMode) -> String = { stringResource(when (it) {
        AppearanceMode.LIGHT -> R.string.settings_theme_light
        AppearanceMode.DARK -> R.string.settings_theme_dark
        AppearanceMode.SYSTEM -> R.string.fsw4_system
    }) }
    if (!ForgeDesign.preview) {
        SettingRow(title) { MenuPicker(label(AppearancePrefs.mode), modes, label, onSelect) }
        return
    }

    val colors = Forge.colors
    val shape = RoundedCornerShape(ForgeMetrics.space4)
    Column(Modifier.fillMaxWidth().padding(vertical = ForgeMetrics.space1),
           verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
        Text(title, style = Forge.type.body, color = colors.text)
        Row(Modifier.fillMaxWidth().selectableGroup(), horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
            for (mode in modes) {
                val selected = mode == AppearancePrefs.mode
                Column(
                    Modifier.weight(1f).clip(shape).background(colors.inset)
                        .then(if (selected) Modifier.border(ForgeMetrics.hairline, colors.accent, shape) else Modifier)
                        .selectable(selected, role = Role.RadioButton, onClick = { onSelect(mode) })
                        .padding(ForgeMetrics.space2),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2),
                ) {
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(ForgeMetrics.space2))) {
                        if (mode != AppearanceMode.DARK) AppearanceModeSample(false, Modifier.weight(1f))
                        if (mode != AppearanceMode.LIGHT) AppearanceModeSample(true, Modifier.weight(1f))
                    }
                    Text(label(mode), style = Forge.type.footnote,
                         color = if (selected) colors.text else colors.textSecondary)
                }
            }
        }
    }
}

@Composable
private fun AppearanceModeSample(dark: Boolean, modifier: Modifier) {
    val sample = forgeColors(dark, profile = ForgeColorProfile.Colorful)
    Column(modifier.background(sample.canvas).padding(ForgeMetrics.space1),
           horizontalAlignment = Alignment.CenterHorizontally,
           verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
        Canvas(Modifier.size(ForgeMetrics.space6)) {
            val stroke = ForgeMetrics.space1.toPx()
            drawArc(sample.charge, -90f, 260f, useCenter = false,
                    topLeft = androidx.compose.ui.geometry.Offset(stroke / 2, stroke / 2),
                    size = androidx.compose.ui.geometry.Size(size.width - stroke, size.height - stroke),
                    style = androidx.compose.ui.graphics.drawscope.Stroke(stroke, cap = androidx.compose.ui.graphics.StrokeCap.Round))
        }
        repeat(2) {
            Box(Modifier.fillMaxWidth().height(ForgeMetrics.space1).background(sample.surfaceTop, CircleShape))
        }
    }
}

/** The ring style menu of the Style card (iOS `scoreRingsRow`), with what the chosen style looks like under it. */
@Composable
private fun ScoreRingsRow(change: (() -> Unit) -> Unit) {
    val context = LocalContext.current
    val ringLabel: @Composable (ScoreRingStyle) -> String = { stringResource(when (it) {
        ScoreRingStyle.Organic -> R.string.forge_ap_living
        ScoreRingStyle.Classic -> R.string.forge_ap_classic
        ScoreRingStyle.Colored -> R.string.forge_ap_colored
    }) }
    SettingRow(stringResource(R.string.forge_ap_score_rings)) {
        MenuPicker(ringLabel(ScoreRingStyle.current), ScoreRingStyle.entries.toList(), label = ringLabel,
                   onSelect = { change { ScoreRingStyle.set(context, it) } })
    }
    Text(stringResource(when (ScoreRingStyle.current) {
             ScoreRingStyle.Organic -> R.string.forge_ap_rings_living_detail
             ScoreRingStyle.Classic -> R.string.forge_ap_rings_classic_detail
             ScoreRingStyle.Colored -> R.string.forge_ap_rings_colored_detail
         }),
         style = Forge.type.footnote, color = Forge.colors.textSecondary,
         modifier = Modifier.padding(bottom = ForgeMetrics.space2))
}

/**
 * The iOS "Cards on Today" card: water gates the water card, its page and hydration goals; the journal switch gates
 * the journal card. Its Dashboard card is above it.
 */
@Composable
internal fun TodayCardsSection(change: (() -> Unit) -> Unit) {
    val context = LocalContext.current
    SettingsCard(title = null, blurb = stringResource(R.string.fsw8_today_footer)) {
        ToggleRow(stringResource(R.string.forge_settings_water), stringResource(R.string.forge_settings_water_detail),
                  NoopPrefs.hydrationTracking(context)) { on -> change { NoopPrefs.setHydrationTracking(context, on) } }
        RowDivider()
        ToggleRow(stringResource(R.string.forge_settings_journal_card), stringResource(R.string.forge_settings_journal_card_detail),
                  NoopPrefs.journalReminderEnabled(context)) { on -> change { NoopPrefs.setJournalReminderEnabled(context, on) } }
    }
    // The coach's entry on Today (banner, floating button, its corner), moved here from the coach settings as on iOS.
    if (com.noop.ui.NoopPrefs.coachEnabled(context)) {
        com.noop.ui.CoachTodayCard(vm = androidx.lifecycle.viewmodel.compose.viewModel<com.noop.ui.CoachViewModel>())
    }
}

/** The iOS Appearance "Background" card: time-of-day sky, sky behind cards and card transparency. */
@Composable
private fun BackgroundCard() {
    val context = LocalContext.current
    val opacityPercent = (CardAppearance.opacity * 100).roundToInt()
    // iOS `backgroundGroups`: one group per setting, its control on the card and what it does as the footer under it.
    // A sub-option (the transparency slider) stays on its parent's card.
    SettingsCard(title = null, blurb = stringResource(R.string.forge_settings_day_sky_detail)) {
        ToggleRow(stringResource(R.string.forge_settings_day_sky), null,
                  ForgeBackground.dayCycle) { ForgeBackground.setDayCycle(context, it) }
    }
    if (ForgeBackground.dayCycle) {
        SettingsCard(title = null, blurb = stringResource(R.string.forge_settings_sky_behind_cards_detail)) {
            ToggleRow(stringResource(R.string.forge_settings_sky_behind_cards), null,
                      ForgeBackground.behindCards) { ForgeBackground.setBehindCards(context, it) }
        }
    }
    // The switch is a shortcut over the same percentage, as on iOS: on starts at 70 % unless already set lower. Its footer
    // carries the slider's note too while the slider is shown, as iOS joins them.
    val transparentFooter = if (opacityPercent < 100) {
        stringResource(R.string.forge_settings_transparent_cards_detail) + "\n\n" +
            stringResource(R.string.forge_settings_card_transparency_detail)
    } else stringResource(R.string.forge_settings_transparent_cards_detail)
    SettingsCard(title = null, blurb = transparentFooter) {
        ToggleRow(stringResource(R.string.forge_settings_transparent_cards), null, opacityPercent < 100) { on ->
            ForgeBackground.setCardOpacity(context, if (on) (if (opacityPercent >= 100) 70 else opacityPercent) else 100)
        }
        if (opacityPercent < 100) {
            RowDivider()
            SettingRow(stringResource(R.string.forge_settings_card_transparency)) {
                Text(stringResource(R.string.forge_percent, 100 - opacityPercent), style = Forge.type.bodyNumber, color = Forge.colors.accent)
            }
            Slider(value = (100 - opacityPercent).toFloat(), valueRange = 0f..100f,
                   onValueChange = { ForgeBackground.setCardOpacity(context, 100 - it.roundToInt()) },
                   colors = SliderDefaults.colors(thumbColor = Forge.colors.accent, activeTrackColor = Forge.colors.accent))
        }
    }
    SettingsCard(title = null, blurb = null) {
        BackgroundPhotoControls()
    }
}

private fun Context.hostingActivity(): Activity? {
    var current: Context = this
    while (current is ContextWrapper) {
        if (current is Activity) return current
        current = current.baseContext
    }
    return null
}
