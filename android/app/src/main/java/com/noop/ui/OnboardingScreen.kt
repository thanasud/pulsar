package com.noop.ui

import kotlin.math.roundToInt
import androidx.compose.material.icons.automirrored.filled.VolumeDown
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.Watch
import androidx.compose.material.icons.rounded.BatteryChargingFull
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.Sync
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.RadioButtonUnchecked
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.PhoneAndroid
import androidx.compose.material.icons.rounded.Spa
import androidx.compose.material.icons.rounded.FitnessCenter
import androidx.compose.material.icons.rounded.DirectionsRun
import androidx.compose.material.icons.rounded.MonitorWeight
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.MonitorHeart
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.Hotel
import androidx.compose.material.icons.rounded.BarChart
import androidx.compose.material.icons.rounded.EventAvailable
import androidx.compose.material.icons.rounded.LocalFireDepartment
import androidx.compose.material.icons.rounded.Whatshot
import androidx.compose.material.icons.rounded.Restaurant
import androidx.compose.material.icons.rounded.Air
import androidx.compose.material.icons.rounded.DarkMode
import androidx.compose.material.icons.rounded.HourglassBottom
import androidx.compose.material.icons.rounded.Speed
import androidx.compose.material.icons.rounded.DirectionsWalk
import androidx.compose.material.icons.rounded.Accessibility
import androidx.compose.material.icons.rounded.WbSunny
import androidx.compose.material.icons.rounded.Waves
import androidx.compose.material.icons.rounded.Contrast
import androidx.compose.material.icons.rounded.Star
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.runtime.produceState
import androidx.compose.material.icons.outlined.Circle
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.Psychology
import androidx.compose.material.icons.filled.Restore
import com.noop.R
import androidx.compose.ui.res.stringResource
import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.PermissionController
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.graphics.Brush
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoGraph
import androidx.compose.material.icons.filled.Bluetooth
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.FileUpload
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.MonitorHeart
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.Palette
import androidx.compose.material.icons.filled.Sensors
import androidx.compose.material.icons.filled.Storage
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import com.noop.ble.WhoopModel
import com.noop.data.ImportSummary
import com.noop.ingest.AppleHealthImporter
import com.noop.ingest.HealthConnectImporter
import com.noop.ingest.WhoopCsvImporter
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// MARK: - OnboardingScreen
//
// Android's first-run flow mirrors the macOS OnboardingWizard shape: a paged,
// full-screen sequence that sets expectations, scans/connects to the strap, captures
// the profile values that power zones/calories, imports history, and then hands off to
// the app shell. It uses the same AppViewModel/Repository/BLE client as the app itself.

@Composable
fun OnboardingScreen(viewModel: AppViewModel, onFinished: () -> Unit) {
    val context = LocalContext.current
    // The device the wearer sets up with, chosen on the device step (NOOP without a strap): the steps walked depend on it.
    var deviceName by rememberSaveable { mutableStateOf(OnboardingDevice.Strap.name) }
    val device = OnboardingDevice.valueOf(deviceName)
    val pages = remember(device) { OnboardingPage.flow(device) }
    // rememberSaveable so a config change (rotation, dark-mode, font-scale, locale,
    // multi-window) doesn't recreate the Activity and throw the user back to page 1.
    var pageIndex by rememberSaveable { mutableIntStateOf(0) }
    val page = pages[pageIndex.coerceIn(0, pages.lastIndex)]
    // What matters to the wearer, in tap order, and the proposed tiles they took off (onboarding round 7).
    var picked by rememberSaveable { mutableStateOf(listOf<String>()) }
    var dropped by rememberSaveable { mutableStateOf(listOf<String>()) }
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val live by viewModel.live.collectAsState()

    // The bonded celebration only makes sense once a strap is actually bonded. Auto-advance to it
    // the moment that happens on the Connect step (mirrors macOS's scan → celebration), and skip
    // it in both directions when nothing is bonded so it never shows a false "You're connected".
    LaunchedEffect(live.bonded) {
        if (live.bonded && page == OnboardingPage.Connect) pageIndex++
    }

    // The sound walks through the day with the steps, if the wearer wants it.
    LaunchedEffect(Unit) { OnboardingAmbience.resumeIfWanted(context) }
    // The sound belongs to the onboarding on screen: quiet in the background, gone once the screen is.
    val lifecycleOwner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    androidx.compose.runtime.DisposableEffect(lifecycleOwner) {
        val observer = androidx.lifecycle.LifecycleEventObserver { _, event ->
            when (event) {
                androidx.lifecycle.Lifecycle.Event.ON_STOP -> OnboardingAmbience.pause()
                androidx.lifecycle.Lifecycle.Event.ON_START -> OnboardingAmbience.resumeIfWanted(context)
                else -> {}
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
            OnboardingAmbience.finish()
        }
    }
    LaunchedEffect(pageIndex) { OnboardingAmbience.follow(pageIndex.toFloat() / (pages.size - 1).coerceAtLeast(1)) }

    var finishing by remember { mutableStateOf(false) }
    fun complete() {
        // The core is asked below, so a second tap can come before the screen closes.
        if (finishing) return
        finishing = true
        OnboardingAmbience.finish()
        // The watch chosen in setup is the device from now on, not only after the first Health Connect import
        // (as on iOS). The view model outlives this screen, so the switch finishes after it closes.
        if (device == OnboardingDevice.Watch) viewModel.chooseWatchFromSetup()
        // Onboarding deferred the foreground promotion; do it now if a strap is live.
        viewModel.promoteBackgroundConnectionIfActive()
        scope.launch {
            // Off the main thread, but before the app opens: Today asks for the tour as it appears.
            val daylight = withContext(Dispatchers.IO) {
                // The tour on Today starts as the onboarding ends (round 7), as on iOS.
                com.noop.core.CoreHelpTour.start()
                // The first week starts now; an import of older nights later does not end it (`FirstWeekLine`).
                com.noop.core.CoreHelp.markFirstWeekStart()
                // Someone who chose no look gets Daylight, as on iOS.
                if (context.getSharedPreferences(NoopPrefs.NAME, android.content.Context.MODE_PRIVATE)
                        .contains(com.noop.ui.forge.ForgeColorProfile.KEY)) null
                else com.noop.core.CoreLooks.list().firstOrNull { it.id == "daylight" }
            }
            daylight?.let { com.noop.core.CoreLooks.apply(context, it) }
            onFinished()
        }
    }

    // Each permission is requested as the user LEAVES the step that explains it — never on top of
    // the explaining screen, and never at launch: Bluetooth on the "before you connect" step,
    // notifications on the dedicated notifications step. We advance once the prompt is dismissed,
    // whatever the result. blePermissions() is the same shared source of truth Live/Settings use.
    val blePerms = remember { blePermissions() }
    val bleAdvanceLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions(),
    ) { pageIndex++ }
    val notifAdvanceLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { pageIndex++ }

    fun advance() {
        when (page) {
            OnboardingPage.Bluetooth -> {
                val granted = blePerms.all {
                    ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED
                }
                if (!granted) { bleAdvanceLauncher.launch(blePerms); return }
            }
            OnboardingPage.Connect -> {
                // No strap bonded → skip the celebration and go straight to Profile.
                if (!live.bonded) { pageIndex = pages.indexOf(OnboardingPage.Profile); return }
            }
            OnboardingPage.Notifications -> {
                val needsNotif = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                    ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) !=
                    PackageManager.PERMISSION_GRANTED
                if (needsNotif) { notifAdvanceLauncher.launch(Manifest.permission.POST_NOTIFICATIONS); return }
            }
            OnboardingPage.Tiles -> {
                // Leaving the tiles sets Today up: the kept tiles in their proposed order, as iOS's `applyTiles`.
                val keep = picked
                val drop = dropped.toSet()
                scope.launch {
                    val tiles = withContext(Dispatchers.IO) { com.noop.core.CoreOnboarding.tiles(keep, save = true) }
                        .filter { it.id !in drop }
                    // Nothing to place (the core unavailable, or every tile dropped) leaves Today as it is rather
                    // than empty.
                    val widgets = com.noop.ui.forge.TodayWidgets.fromOnboarding(tiles)
                    if (widgets.isNotEmpty()) com.noop.ui.forge.TodayWidgets.save(context, widgets)
                }
            }
            else -> {}
        }
        pageIndex++
    }

    Surface(
        modifier = Modifier.fillMaxSize(),
        color = Palette.surfaceBase,
    ) {
        // Design Reset: the flow sits on a flat opaque surfaceBase substrate — no scenic starfield
        // hero behind the steps (mirrors the iOS onboarding's clean surfaceBase background). Each
        // step's read-outs live on flat opaque NoopCards over this canvas, not floating on a scene.
        Box(modifier = Modifier.fillMaxSize()) {
        // The day the steps walk through (onboarding round 7, iOS `OnboardingDayPicture`): first light on the first
        // page, the summit at the end, under a veil that keeps the content legible.
        OnboardingDayPicture(progress = pageIndex.toFloat() / (pages.size - 1).coerceAtLeast(1),
                             hero = page == OnboardingPage.Welcome || page == OnboardingPage.Done)
        Column(
            modifier = Modifier
                .fillMaxSize()
                // Edge-to-edge (setDecorFitsSystemWindows=false) draws under the system bars,
                // so inset for them here — the onboarding has no Scaffold to do it for us.
                .statusBarsPadding()
                .navigationBarsPadding()
                .padding(horizontal = Metrics.screenPadding)
                .padding(top = 16.dp, bottom = 16.dp),
        ) {
            OnboardingTopBar(
                page = pageIndex + 1,
                total = pages.size,
                progress = (pageIndex + 1).toFloat() / pages.size.toFloat(),
            )

            Column(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(top = 44.dp, bottom = 18.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                when (page) {
                    OnboardingPage.Welcome -> WelcomeStep()
                    OnboardingPage.WhatItDoes -> WhatItDoesStep()
                    OnboardingPage.Expectations -> ExpectationsStep()
                    OnboardingPage.Device -> DeviceStep(device) { deviceName = it.name }
                    OnboardingPage.Watch -> ImportStep(viewModel, watchMode = true)
                    OnboardingPage.Ring -> RingSetupStep(viewModel)
                    OnboardingPage.Bluetooth -> BluetoothStep()
                    OnboardingPage.Wear -> WearStep()
                    OnboardingPage.Connect -> ConnectStep(viewModel)
                    OnboardingPage.Bonded -> BondedStep(viewModel)
                    OnboardingPage.Profile -> ProfileStep()
                    OnboardingPage.Priorities -> PrioritiesStep(picked) { picked = it }
                    OnboardingPage.Tiles -> TilesStep(picked, dropped) { dropped = it }
                    OnboardingPage.Import -> ImportStep(viewModel)
                    OnboardingPage.Backup -> BackupStep()
                    OnboardingPage.Memory -> MemoryStep()
                    OnboardingPage.Notifications -> NotificationsStep(device)
                    OnboardingPage.Appearance -> AppearanceStep()
                    OnboardingPage.Done -> DoneStep()
                }
            }

            OnboardingFooter(
                canGoBack = pageIndex > 0,
                // With nothing picked the priorities page is skipped, and its button says so, as on iOS.
                cta = uiString(if (page == OnboardingPage.Priorities && picked.isEmpty()) R.string.onboarding_cta_skip
                               else page.ctaRes),
                onBack = {
                    var target = pageIndex - 1
                    // Skip the bonded celebration going back when nothing is bonded.
                    if (target >= 0 && pages[target] == OnboardingPage.Bonded && !live.bonded) target--
                    if (target >= 0) pageIndex = target
                },
                onNext = {
                    if (pageIndex == pages.lastIndex) {
                        complete()
                    } else {
                        advance()
                    }
                },
            )
        }
        }
    }
}

private enum class OnboardingPage(val ctaRes: Int) {
    Welcome(R.string.onboarding_cta_get_started),
    WhatItDoes(R.string.onboarding_cta_continue),
    Expectations(R.string.onboarding_cta_understand),
    Device(R.string.onboarding_cta_continue),
    Watch(R.string.onboarding_cta_continue),
    Ring(R.string.onboarding_cta_continue),
    Bluetooth(R.string.onboarding_cta_continue),
    Wear(R.string.onboarding_cta_wearing),
    Connect(R.string.onboarding_cta_continue),
    Bonded(R.string.onboarding_cta_continue),
    Profile(R.string.onboarding_cta_save_continue),
    Priorities(R.string.onboarding_cta_continue),
    Tiles(R.string.onboarding_cta_set_up_today),
    Import(R.string.onboarding_cta_continue),
    Backup(R.string.onboarding_cta_continue),
    Memory(R.string.onboarding_cta_continue),
    Notifications(R.string.onboarding_cta_continue),
    Appearance(R.string.onboarding_cta_continue),
    Done(R.string.onboarding_cta_enter_forge);

    companion object {
        /**
         * The steps walked for the chosen device, as iOS `Step.flow(_:)`. A watch skips Bluetooth, wearing and the
         * connection, and gets a Health Connect step; an Oura ring skips them too and gets its takeover step.
         */
        fun flow(device: OnboardingDevice): List<OnboardingPage> = when (device) {
            OnboardingDevice.Strap -> entries.filter { it != Watch && it != Ring }
            OnboardingDevice.Watch -> entries.filter { it != Ring && it != Bluetooth && it != Wear && it != Connect && it != Bonded }
            OnboardingDevice.Oura -> entries.filter { it != Watch && it != Bluetooth && it != Wear && it != Connect && it != Bonded }
        }
    }
}

/** What the wearer sets up with. A watch replaces the strap: its readings come from Health Connect. */
private enum class OnboardingDevice { Strap, Watch, Oura }

// MARK: - Shell

@Composable
private fun OnboardingTopBar(page: Int, total: Int, progress: Float) {
    val animated by animateFloatAsState(
        targetValue = progress.coerceIn(0f, 1f),
        animationSpec = tween(Motion.durationStandard),
        label = uiString(R.string.l10n_onboarding_screen_onboardingprogress_6e1e5c29),
    )

    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            // The brand in its own ember, as the mark the flow opens with (iOS shows no word here).
            Overline(com.noop.ui.forge.BRAND, color = com.noop.ui.forge.ForgeTokens.StrandPalette.forgeEmber.onboard())
            Spacer(Modifier.weight(1f))
            // The calm sound, always one tap away (onboarding round 7, iOS's speaker button).
            val context = LocalContext.current
            val labels by produceState(emptyMap<String, String>()) {
                value = withContext(Dispatchers.IO) { com.noop.core.CoreOnboarding.packages().labels }
            }
            // A full 48 dp target that says whether the sound is on (a switch with its state, not a flipping label).
            Box(
                Modifier.size(48.dp).clip(CircleShape)
                    .toggleable(value = OnboardingAmbience.enabled, role = androidx.compose.ui.semantics.Role.Switch,
                                onValueChange = { OnboardingAmbience.toggle(context) })
                    .semantics { contentDescription = labels["sound"].orEmpty() },
                contentAlignment = Alignment.Center,
            ) {
                Icon(if (OnboardingAmbience.enabled) Icons.AutoMirrored.Filled.VolumeUp else Icons.AutoMirrored.Filled.VolumeOff,
                     contentDescription = null,
                     tint = if (OnboardingAmbience.enabled) com.noop.ui.forge.ForgeTokens.StrandPalette.forgeEmber.onboard()
                            else Palette.textTertiary,
                     modifier = Modifier.size(20.dp))
            }
            Spacer(Modifier.width(8.dp))
            Text(uiString(R.string.l10n_onboarding_screen_page_total_50b38f9a, page, total), style = NoopType.captionNumber, color = Palette.textTertiary)
        }
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(3.dp)
                .clip(RoundedCornerShape(50))
                .background(Palette.hairline),
        ) {
            Box(
                modifier = Modifier
                    .fillMaxWidth(animated)
                    .height(3.dp)
                    .clip(RoundedCornerShape(50))
                    // The Forge ember of the mark the flow opens with (owner 2026-11-28), as on iOS.
                    .background(com.noop.ui.forge.ForgeTokens.StrandPalette.forgeEmber.onboard()),
            )
        }
    }
}

@Composable
private fun OnboardingFooter(
    canGoBack: Boolean,
    cta: String,
    onBack: () -> Unit,
    onNext: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(top = Metrics.gap),
        horizontalArrangement = Arrangement.spacedBy(Metrics.gap),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        OutlinedButton(
            onClick = onBack,
            enabled = canGoBack,
            colors = ButtonDefaults.outlinedButtonColors(
                contentColor = Palette.textPrimary,
                disabledContentColor = Palette.textTertiary,
            ),
            modifier = Modifier.weight(0.9f),
        ) {
            Text(uiString(R.string.l10n_onboarding_screen_back_b52b36b7), style = NoopType.subhead)
        }
        Button(
            onClick = onNext,
            // The Forge ember with its own text colour, so the label holds 3:1 in both looks (iOS `PrimaryButtonStyle`).
            colors = ButtonDefaults.buttonColors(
                containerColor = com.noop.ui.forge.ForgeTokens.StrandPalette.forgeEmber.onboard(),
                contentColor = com.noop.ui.forge.ForgeTokens.StrandPalette.forgeOnEmber.onboard(),
            ),
            modifier = Modifier.weight(1.4f),
        ) {
            Text(cta, style = NoopType.headline)
        }
    }
}

@Composable
private fun StepShell(
    title: String? = null,
    subtitle: String? = null,
    content: @Composable () -> Unit,
) {
    Column(
        modifier = Modifier.fillMaxWidth(),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(20.dp),
    ) {
        if (title != null || subtitle != null) {
            Column(
                modifier = Modifier.fillMaxWidth(),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                title?.let {
                    // Big SF-Rounded hero headline — the onboarding's first-impression voice.
                    Text(
                        it,
                        style = NoopType.display(30f),
                        color = Palette.textPrimary,
                        textAlign = TextAlign.Center,
                    )
                }
                subtitle?.let {
                    Text(
                        it,
                        style = NoopType.body,
                        color = Palette.textSecondary,
                        textAlign = TextAlign.Center,
                    )
                }
            }
        }
        content()
    }
}

// MARK: - Steps

@Composable
private fun WelcomeStep() {
    StepShell {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 430.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            // The NOOP Forge mark (owner 2026-11-28), as on iOS: the app icon itself, in its light or dark form.
            ForgeWelcomeMark(120.dp)
            Spacer(Modifier.height(18.dp))
            Text(
                // The Forge line, said once and big (iOS `WelcomeStep`, owner 2026-11-28).
                uiString(R.string.l10n_onboarding_screen_all_your_data_none_of_the_6fc6f26d),
                style = NoopType.title1,
                color = Palette.textPrimary,
                textAlign = TextAlign.Center,
            )
            Spacer(Modifier.height(12.dp))
            Text(
                uiString(R.string.l10n_onboarding_screen_a_private_window_into_your_recovery_b8dd2ff2),
                style = NoopType.body,
                color = Palette.textTertiary,
                textAlign = TextAlign.Center,
            )
            // The calm sound plays from the start; this says so and turns it off with one tap.
            val context = LocalContext.current
            val labels by produceState(emptyMap<String, String>()) {
                value = withContext(Dispatchers.IO) { com.noop.core.CoreOnboarding.packages().labels }
            }
            Spacer(Modifier.height(20.dp))
            Row(
                Modifier.clip(CircleShape).background(Palette.surfaceRaised)
                    .clickable(role = androidx.compose.ui.semantics.Role.Switch) { OnboardingAmbience.toggle(context) }
                    .padding(horizontal = 16.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                val on = OnboardingAmbience.enabled
                // The ember, as the speaker in the top bar and iOS's invite.
                val ember = com.noop.ui.forge.ForgeTokens.StrandPalette.forgeEmber.onboard()
                Icon(if (on) Icons.AutoMirrored.Filled.VolumeUp else Icons.AutoMirrored.Filled.VolumeDown, contentDescription = null,
                     tint = if (on) ember else Palette.textSecondary, modifier = Modifier.size(18.dp))
                Text((if (on) labels["soundIsOn"] else labels["withSound"]).orEmpty(), style = NoopType.subhead,
                     color = if (on) ember else Palette.textSecondary)
            }
            // A new phone with a backup from the old one starts from that backup instead of from nothing (iOS
            // `WelcomeRestore`, package E).
            Spacer(Modifier.height(28.dp))
            WelcomeRestore()
        }
    }
}

/**
 * "Restore from a backup" on the first page (package E): the backup file from the old phone is restored, setup is
 * marked done because the backup brings the history and the settings, and NOOP starts again. A new install has
 * nothing to protect, so no safety copy is written first.
 */
@Composable
private fun WelcomeRestore() {
    val context = LocalContext.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }
    var oversize by remember { mutableStateOf<android.net.Uri?>(null) }

    fun run(uri: android.net.Uri, allowOversize: Boolean) {
        busy = true
        scope.launch {
            val r = withContext(Dispatchers.IO) {
                com.noop.data.DataBackup.importFrom(context, uri, allowOversize = allowOversize, withSafetyCopy = false)
            }
            busy = false
            when (r) {
                is com.noop.data.DataBackup.ImportResult.NeedsRestart -> {
                    context.getSharedPreferences(NoopPrefs.NAME, android.content.Context.MODE_PRIVATE).edit()
                        .putBoolean(NoopPrefs.KEY_ONBOARDED, true)
                        .putString(NoopPrefs.KEY_LAST_SEEN_CHANGELOG, AppChangelog.CURRENT_VERSION)
                        .commit()
                    android.widget.Toast.makeText(context, uiString(R.string.fsw2_bk_restored),
                                                  android.widget.Toast.LENGTH_LONG).show()
                    com.noop.ui.forge.ForgeUi.restart(context)
                }
                is com.noop.data.DataBackup.ImportResult.TooLarge -> oversize = uri
                is com.noop.data.DataBackup.ImportResult.Failed -> problem = r.message
            }
        }
    }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) run(uri, allowOversize = false)
    }

    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(
            Modifier.clip(CircleShape)
                .clickable(enabled = !busy, role = androidx.compose.ui.semantics.Role.Button) { pick.launch(arrayOf("*/*")) }
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            if (busy) {
                androidx.compose.material3.CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
            } else {
                Icon(Icons.Filled.Restore, contentDescription = null, tint = Palette.textSecondary, modifier = Modifier.size(18.dp))
            }
            Text(uiString(R.string.e_onboarding_restore), style = NoopType.subhead, color = Palette.textSecondary)
        }
        Text(uiString(R.string.e_onboarding_restore_note), style = NoopType.footnote, color = Palette.textTertiary,
             textAlign = TextAlign.Center)
    }

    problem?.let { message ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { problem = null },
            text = { Text(message) },
            confirmButton = {
                androidx.compose.material3.TextButton(onClick = { problem = null }) { Text(androidx.compose.ui.res.stringResource(com.noop.R.string.forge_library_ok)) }
            },
        )
    }
    oversize?.let { uri ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { oversize = null },
            text = { Text(uiString(R.string.forge_backup_too_large)) },
            confirmButton = {
                androidx.compose.material3.TextButton(onClick = { oversize = null; run(uri, allowOversize = true) }) {
                    Text(uiString(R.string.forge_backup_import_anyway))
                }
            },
            dismissButton = {
                androidx.compose.material3.TextButton(onClick = { oversize = null }) { Text(uiString(R.string.forge_cancel)) }
            },
        )
    }
}

@Composable
private fun WhatItDoesStep() {
    var accuracyOpen by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(false) }
    StepShell(
        title = uiString(R.string.l10n_onboarding_screen_what_noop_does_b25b362d),
        subtitle = uiString(R.string.onboarding_three_promises),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
            FeatureRow(
                icon = Icons.Filled.AutoGraph,
                role = "green",
                title = uiString(R.string.l10n_onboarding_screen_see_recovery_clearly_d8db34a9),
                body = uiString(R.string.onboarding_recovery_body),
            )
            FeatureRow(
                icon = Icons.Filled.MonitorHeart,
                role = "red",
                title = uiString(R.string.l10n_onboarding_screen_watch_your_heart_live_8c9c1267),
                body = uiString(R.string.onboarding_live_hr_body),
            )
            FeatureRow(
                icon = Icons.Filled.Lock,
                role = "blue",
                title = uiString(R.string.l10n_onboarding_screen_own_your_data_offline_997fe15e),
                body = uiString(R.string.onboarding_local_data_body),
            )
            // The scores are introduced here, so what they rest on is one tap away (iOS: the same line, a sheet).
            androidx.compose.material3.TextButton(
                onClick = { accuracyOpen = true },
                modifier = Modifier.align(Alignment.CenterHorizontally),
            ) {
                Text(uiString(R.string.w2_accuracy_onboarding_link), color = Palette.accent,
                     fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold)
            }
        }
    }
    if (accuracyOpen) {
        androidx.compose.ui.window.Dialog(
            onDismissRequest = { accuracyOpen = false },
            properties = androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false),
        ) {
            Box(Modifier.fillMaxSize().background(com.noop.ui.forge.Forge.colors.canvas)) {
                com.noop.ui.forge.ForgeAccuracyPage(onBack = { accuracyOpen = false })
            }
        }
    }
}

@Composable
private fun ExpectationsStep() {
    StepShell(
        title = uiString(R.string.l10n_onboarding_screen_what_to_expect_ed98f851),
        subtitle = uiString(R.string.onboarding_expectations_subtitle),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
            AppChangelog.expectations.forEachIndexed { index, e ->
                ExpectationCard(e, EXPECTATION_ROLES[index % EXPECTATION_ROLES.size])
            }
        }
    }
}

@Composable
private fun BluetoothStep() {
    StepShell(
        title = uiString(R.string.l10n_onboarding_screen_a_quick_word_before_you_connect_5a29015a),
        subtitle = uiString(R.string.onboarding_bluetooth_subtitle),
    ) {
        Column(
            modifier = Modifier.fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            IconBadge(icon = Icons.Filled.Bluetooth, tint = Palette.accent, size = 86)
            InfoCard(
                icon = Icons.Filled.Lock,
                role = "green",
                title = uiString(R.string.l10n_onboarding_screen_nothing_leaves_your_phone_502d5d0c),
                message = uiString(R.string.onboarding_bluetooth_local_body),
            )
            Checkline(uiString(R.string.onboarding_bluetooth_permission))
            Checkline(uiString(R.string.onboarding_whoop_pairing_mode))
            // Onboarding round 7: warn before anyone opens the official app, which can lock the strap for good.
            val warning by produceState("") {
                value = withContext(Dispatchers.IO) { com.noop.core.CoreOnboarding.packages().labels["whoopWarning"].orEmpty() }
            }
            if (warning.isNotEmpty()) Checkline(warning)
        }
    }
}

@Composable
private fun WearStep() {
    StepShell(
        title = uiString(R.string.l10n_onboarding_screen_put_your_strap_on_031d4807),
        subtitle = uiString(R.string.onboarding_wear_subtitle),
    ) {
        Column(
            modifier = Modifier.fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            IconBadge(icon = Icons.Filled.Sensors, tint = Palette.accent, size = 86)
            NoopCard(padding = 18.dp) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Checkline(uiString(R.string.onboarding_wear_snug))
                    Checkline(uiString(R.string.onboarding_wear_charge))
                    Checkline(uiString(R.string.onboarding_wear_nearby))
                }
            }
        }
    }
}

@Composable
private fun ConnectStep(viewModel: AppViewModel) {
    val context = LocalContext.current
    val live by viewModel.live.collectAsState()
    val selectedModel by viewModel.selectedModel.collectAsState()

    val blePerms = remember { blePermissions() }
    // The Scan button goes through the same shared gate as Live/Settings (requests the permission
    // if missing, then connects). Onboarding connects without promoting the foreground service —
    // OnboardingScreen promotes it on completion. See AppViewModel.connect(promoteService).
    val requestConnect = rememberRequestScan { viewModel.connect(promoteService = false) }
    val radio = rememberStrapRadio()
    var autoConnectStarted by rememberSaveable { mutableStateOf(false) }

    val bleGranted = blePerms.all {
        ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED
    }

    LaunchedEffect(Unit) {
        if (!autoConnectStarted && !live.bonded && !live.connected && !live.scanning) {
            autoConnectStarted = true
            // Only auto-scan if permission is already in hand (granted on the Bluetooth step). We
            // never raise the OS prompt here — that would land on top of this step's own content.
            if (bleGranted) viewModel.connect(promoteService = false)
        }
    }

    StepShell(
        title = uiString(R.string.l10n_onboarding_screen_find_your_strap_fe460461),
        subtitle = when {
            live.bonded -> uiString(R.string.onboarding_connect_bonded_subtitle)
            radio.isProblem && radio != com.noop.ble.StrapRadio.NOT_ALLOWED -> null
            bleGranted -> uiString(R.string.onboarding_connect_searching_subtitle)
            else -> uiString(R.string.onboarding_connect_permission_subtitle)
        },
    ) {
        Column(
            modifier = Modifier.fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            IconBadge(
                icon = if (live.bonded) Icons.Filled.CheckCircle else Icons.Filled.Bluetooth,
                tint = if (live.bonded) Palette.statusPositive else Palette.accent,
                size = 92,
            )

            val (label, tone, pulsing) = when {
                live.encryptedBond -> Triple(uiString(R.string.onboarding_state_bonded_streaming), StrandTone.Positive, true)
                live.bonded -> Triple(uiString(R.string.onboarding_state_live_hr_unpaired), StrandTone.Warning, true)
                live.connected -> Triple(uiString(R.string.onboarding_state_connected_pairing), StrandTone.Warning, true)
                radio.isProblem -> Triple(com.noop.core.StudioText.t("Not connected"), StrandTone.Warning, false)
                live.scanning -> Triple(uiString(R.string.onboarding_state_searching), StrandTone.Accent, true)
                else -> Triple(uiString(R.string.onboarding_state_ready_scan), StrandTone.Neutral, false)
            }
            StatePill(label, tone = tone, pulsing = pulsing, showsDot = true)

            // Bluetooth itself in the way: the system named it, so nothing here speaks of a search.
            if (!live.connected && radio.isProblem) StrapRadioNotice(radio)
            else live.statusNote?.let {
                Text(
                    it,
                    style = NoopType.footnote,
                    color = Palette.textSecondary,
                    textAlign = TextAlign.Center,
                )
            }

            // A first run is exactly when this install names no strap, so it is the likeliest place for
            // the scan to find several WHOOPs and ask which one is the wearer's. Above the connect card,
            // because nothing connects until it is answered.
            if (!live.bonded) StrapChoicePrompt(viewModel)
            if (!live.bonded) {
                NoopCard(padding = 16.dp) {
                    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Text(uiString(R.string.l10n_onboarding_screen_strap_02b88eeb), style = NoopType.footnote, color = Palette.textSecondary)
                            SegmentedPillControl(
                                items = WhoopModel.entries.toList(),
                                selection = selectedModel,
                                label = { it.displayName },
                                onSelect = {
                                    viewModel.setSelectedModel(it)
                                    if (!live.bonded) {
                                        viewModel.disconnect()
                                        requestConnect()
                                    }
                                },
                                modifier = Modifier.weight(1f),
                            )
                        }

                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                            Button(
                                onClick = { requestConnect() },
                                // With Bluetooth off or missing there is nothing to search; the card above helps.
                                enabled = radio != com.noop.ble.StrapRadio.OFF && radio != com.noop.ble.StrapRadio.UNSUPPORTED,
                                colors = ButtonDefaults.buttonColors(
                                    containerColor = Palette.accent,
                                    contentColor = Palette.surfaceBase,
                                ),
                                modifier = Modifier.weight(1f),
                            ) {
                                Icon(Icons.Filled.Bluetooth, contentDescription = null, modifier = Modifier.size(18.dp))
                                Spacer(Modifier.width(6.dp))
                                Text(uiString(R.string.onboarding_rescan), style = NoopType.body)
                            }
                            OutlinedButton(
                                onClick = { viewModel.disconnect() },
                                enabled = live.connected || live.scanning,
                                colors = ButtonDefaults.outlinedButtonColors(contentColor = Palette.statusCritical),
                                modifier = Modifier.weight(1f),
                            ) {
                                Text(uiString(R.string.l10n_onboarding_screen_stop_9e253470), style = NoopType.body)
                            }
                        }
                    }
                }
            }

            InfoCard(
                icon = Icons.Filled.Lock,
                role = "green",
                title = uiString(R.string.l10n_onboarding_screen_this_can_run_while_you_finish_cd7ef783),
                message = uiString(R.string.onboarding_connect_background_body),
            )

            // WHOOP is NOOP's primary band, so onboarding leads with it — but it isn't required.
            // Make that obvious so a non-WHOOP user doesn't feel stuck on this step (#415-adjacent):
            // they can continue now and pair a heart-rate strap or import data afterwards.
            if (!live.bonded) {
                Text(
                    uiString(R.string.l10n_onboarding_screen_no_whoop_you_can_still_continue_ec58d88d),
                    style = NoopType.footnote,
                    color = Palette.textTertiary,
                    textAlign = TextAlign.Center,
                )
            }
        }
    }
}

// A short celebration once the strap bonds — the Connect step auto-advances here on bond, and
// the nav skips it entirely when nothing is bonded (mirrors the macOS scan → bonded moment).
@Composable
private fun BondedStep(viewModel: AppViewModel) {
    val live by viewModel.live.collectAsState()
    StepShell {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 430.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            Box(contentAlignment = Alignment.Center) {
                RecoveryRing(score = 100.0, diameter = 200.dp, lineWidth = 14.dp, showsLabel = false)
                Icon(
                    Icons.Filled.Check,
                    contentDescription = null,
                    tint = Palette.statusPositive,
                    modifier = Modifier.size(54.dp),
                )
            }
            Spacer(Modifier.height(24.dp))
            Text(
                uiString(R.string.l10n_onboarding_screen_you_re_connected_7e06aee0),
                style = NoopType.title1,
                color = Palette.textPrimary,
                textAlign = TextAlign.Center,
            )
            Spacer(Modifier.height(10.dp))
            Text(
                live.batteryPct?.let { uiString(R.string.onboarding_strap_bonded_battery, it.toInt()) }
                    ?: uiString(R.string.onboarding_strap_bonded_ready),
                style = NoopType.body,
                color = Palette.textSecondary,
                textAlign = TextAlign.Center,
            )
            // The first real moment (onboarding round 7): the wearer's own heart, live, before anything else.
            live.heartRate?.let { bpm ->
                val line by produceState("", bpm) { value = withContext(Dispatchers.IO) { com.noop.core.CoreOnboarding.heartLine(bpm) } }
                if (line.isNotEmpty()) {
                    Spacer(Modifier.height(12.dp))
                    Text(line, style = NoopType.headline, color = Palette.statusPositive, textAlign = TextAlign.Center)
                }
            }
            // Said at pairing, from the strap's own hello (iOS `BondedStep`): a locked strap keeps its history.
            // A core call, so off the main thread (`strap.historyAccess`).
            val access by produceState("open", live.strapLockState, live.historySyncExperimental, live.strapFirmware,
                live.connected) { value = withContext(Dispatchers.IO) { viewModel.ble.historyAccess() } }
            if (access != "open") {
                Spacer(Modifier.height(20.dp))
                com.noop.ui.forge.StrapHistoryAccessNote(
                    access,
                    Modifier.fillMaxWidth()
                        .clip(RoundedCornerShape(Metrics.cardRadius))
                        .background(Palette.surfaceRaised)
                        .padding(Metrics.space16),
                )
            }
        }
    }
}

@Composable
private fun ProfileStep() {
    val context = LocalContext.current
    val profile = remember { ProfileStore.from(context.applicationContext) }
    // The stored profile is always SI. Body measurements and exercise distance can follow regional
    // conventions independently; an unset distance choice follows the body choice for compatibility.
    var unitSystem by remember { mutableStateOf(UnitPrefs.system(context)) }
    var distanceSystemRaw by remember {
        mutableStateOf(NoopPrefs.of(context).getString(NoopPrefs.KEY_DISTANCE_UNIT_SYSTEM, "") ?: "")
    }
    val distanceUnitSystem = UnitPrefs.resolveDistance(unitSystem, distanceSystemRaw)
    var rev by remember { mutableIntStateOf(0) }
    fun mutate(block: () -> Unit) {
        block()
        rev++
    }
    @Suppress("UNUSED_VARIABLE") val tick = rev

    // Wheel-picker option lists — replace the +/- stepper tap-spamming with a tap-to-scroll selector. The
    // stored profile stays SI; Weight/Height option labels re-format per the live unit system, and the
    // picker maps the chosen index back to SI on select. Age is 13..100 (matches setAge's clamp).
    val ageSteps = remember { (13..100).toList() }
    val weightSteps = remember { generateSequence(30.0) { it + 0.5 }.takeWhile { it <= 250.0001 }.toList() }
    val heightSteps = remember { (120..230).toList() }
    val ageOptions = remember { ageSteps.map { "$it" } }
    val weightOptions = remember(unitSystem) { weightSteps.map { UnitFormatter.massFromKilograms(it, unitSystem) } }
    val heightOptions = remember(unitSystem) { heightSteps.map { UnitFormatter.heightFromCentimeters(it.toDouble(), unitSystem) } }

    StepShell(
        title = uiString(R.string.l10n_onboarding_screen_about_you_5c4698b6),
        subtitle = uiString(R.string.onboarding_profile_subtitle),
    ) {
        NoopCard(padding = 18.dp) {
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                // The name the app and the coach call the wearer by (owner 2026-12-13), as iOS's setup.
                var name by remember { mutableStateOf(profile.name) }
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Overline(androidx.compose.ui.res.stringResource(R.string.ob_your_name), color = Palette.textTertiary)
                    androidx.compose.material3.OutlinedTextField(
                        value = name, onValueChange = { name = it; profile.name = it }, singleLine = true,
                        colors = noopFieldColors(), modifier = Modifier.fillMaxWidth(),
                        placeholder = { Text(androidx.compose.ui.res.stringResource(R.string.forge_profile_name_hint), color = Palette.textTertiary) },
                    )
                }
                ThinDivider()
                ProfileFieldRow(label = uiString(R.string.l10n_onboarding_screen_age_ff9f1ff3)) {
                    WheelPickerField(
                        value = "${profile.age}",
                        unit = uiString(R.string.onboarding_years),
                        accessibility = uiString(R.string.onboarding_age_accessibility, profile.age),
                        options = ageOptions,
                        selectedIndex = ageSteps.indexOf(profile.age).coerceAtLeast(0),
                        dialogTitle = uiString(R.string.l10n_onboarding_screen_age_ff9f1ff3),
                        // #146: age derives from a stored date of birth; setAge re-anchors it (clamped 13..100).
                        onSelected = { mutate { profile.setAge(ageSteps[it]) } },
                    )
                }
                ThinDivider()
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Overline(uiString(R.string.onboarding_sex), color = Palette.textTertiary)
                    SegmentedPillControl(
                        items = ONBOARDING_SEX_OPTIONS,
                        selection = ONBOARDING_SEX_OPTIONS.firstOrNull { it.tag == profile.sex }
                            ?: ONBOARDING_SEX_OPTIONS[0],
                        label = { uiString(it.labelRes) },
                        onSelect = { mutate { profile.sex = it.tag } },
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
                ThinDivider()
                // Keep the two choices explicit: "Metric/Imperial" alone cannot describe common mixed
                // conventions such as Canadian pounds with kilometres.
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Overline(uiString(R.string.units_body_measurements), color = Palette.textTertiary)
                    SegmentedPillControl(
                        items = listOf(UnitSystem.METRIC, UnitSystem.IMPERIAL),
                        selection = unitSystem,
                        label = { if (it == UnitSystem.METRIC) uiString(R.string.onboarding_metric) else uiString(R.string.onboarding_imperial) },
                        onSelect = {
                            unitSystem = it
                            NoopPrefs.setUnitSystem(context, it)
                        },
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
                ThinDivider()
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Overline(uiString(R.string.units_exercise_distance_pace), color = Palette.textTertiary)
                    SegmentedPillControl(
                        items = listOf(UnitSystem.METRIC, UnitSystem.IMPERIAL),
                        selection = distanceUnitSystem,
                        label = {
                            if (it == UnitSystem.METRIC) uiString(R.string.units_kilometres)
                            else uiString(R.string.units_miles)
                        },
                        onSelect = {
                            distanceSystemRaw = it.raw
                            NoopPrefs.setDistanceUnitSystem(context, it)
                        },
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
                ThinDivider()
                ProfileFieldRow(label = uiString(R.string.l10n_onboarding_screen_weight_69c0b815)) {
                    WheelPickerField(
                        // Full re-labelled string (e.g. "74.5 kg" / "164.2 lb"); unit folded into value.
                        value = UnitFormatter.massFromKilograms(profile.weightKg, unitSystem),
                        accessibility = uiString(R.string.l10n_onboarding_screen_weight_69c0b815),
                        options = weightOptions,
                        selectedIndex = weightSteps.indices.minByOrNull { kotlin.math.abs(weightSteps[it] - profile.weightKg) } ?: 0,
                        dialogTitle = uiString(R.string.l10n_onboarding_screen_weight_69c0b815),
                        onSelected = { mutate { profile.weightKg = weightSteps[it] } },
                    )
                }
                ThinDivider()
                ProfileFieldRow(label = uiString(R.string.l10n_onboarding_screen_height_3f608b49)) {
                    WheelPickerField(
                        value = UnitFormatter.heightFromCentimeters(profile.heightCm, unitSystem),
                        accessibility = uiString(R.string.l10n_onboarding_screen_height_3f608b49),
                        options = heightOptions,
                        selectedIndex = heightSteps.indices.minByOrNull { kotlin.math.abs(heightSteps[it] - profile.heightCm) } ?: 0,
                        dialogTitle = uiString(R.string.l10n_onboarding_screen_height_3f608b49),
                        onSelected = { mutate { profile.heightCm = heightSteps[it].toDouble() } },
                    )
                }
            }
        }

        Row(
            modifier = Modifier.semantics { contentDescription = uiString(R.string.l10n_onboarding_screen_estimated_max_heart_rate_profile_hrmax_622da889, profile.hrMax) },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Icon(Icons.Filled.FavoriteBorder, contentDescription = null, tint = Palette.accent, modifier = Modifier.size(17.dp))
            Text(
                uiString(R.string.l10n_onboarding_screen_estimated_max_heart_rate_profile_hrmax_06356290, profile.hrMax),
                style = NoopType.footnote,
                color = Palette.textTertiary,
            )
        }
    }
}

@Composable
private fun ImportStep(viewModel: AppViewModel, watchMode: Boolean = false) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    // busy stays transient: a config change / process death cancels the import coroutine,
    // so a persisted busy=true would strand the buttons disabled with nothing running.
    var busy by remember { mutableStateOf(false) }
    var status by rememberSaveable { mutableStateOf<String?>(null) }
    var hcReadTypes by remember {
        val stored = HealthConnectImporter.selectedTypes(context)
        // A watch wearer's steps, workouts and calories come from the watch, so they start on with recovery.
        val watchDefaults = HealthConnectImporter.DEFAULT_TYPES + listOf(
            HealthConnectImporter.ImportCategory.STEPS, HealthConnectImporter.ImportCategory.TRAINING,
            HealthConnectImporter.ImportCategory.CALORIES,
        ).flatMap { it.types }
        // Only shown here; stored when the wearer asks for the import (`startHealthConnect`), so looking at
        // the step and going back to the strap leaves the stored scope alone.
        mutableStateOf(if (watchMode && stored == HealthConnectImporter.DEFAULT_TYPES) watchDefaults else stored)
    }
    val importingText = uiString(R.string.onboarding_importing)
    val importLabel = uiString(R.string.onboarding_import_label)
    val importFailed = uiString(R.string.onboarding_failed)
    val healthConnectDenied = uiString(R.string.onboarding_health_connect_denied)

    /**
     * Run an importer through the shared [ImportRunner], which puts it on the VIEW MODEL's scope.
     *
     * It used to run on this screen's `rememberCoroutineScope`, and leaving onboarding is the next thing
     * anybody does: a tester's log of 2026-11-22 has his Health Connect import dying at 195 000 records
     * with "The coroutine scope left the composition", on his very first import. `DataSourcesScreen` was
     * moved off that scope on 2026-11-15 and this twin was missed.
     */
    fun runImport(block: suspend () -> ImportSummary) {
        val started = ImportRunner.run(context, viewModel, onDone = { summary ->
            busy = false
            status = summary.message
            Toast.makeText(context, summary.message, Toast.LENGTH_LONG).show()
        }, block = block)
        if (started) {
            busy = true
            status = importingText
        } else {
            // Another import is already running. Its own step label says so, and is already translated.
            com.noop.ingest.ImportProgress.state.value?.let {
                status = com.noop.ingest.ImportProgress.stepLabel(context, it)
                Toast.makeText(context, status, Toast.LENGTH_LONG).show()
            }
        }
    }

    val whoopImportLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocument(),
    ) { uri -> if (uri != null) runImport { WhoopCsvImporter.importZip(context, uri, viewModel.repo) } }

    val appleImportLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocument(),
    ) { uri -> if (uri != null) runImport { AppleHealthImporter.importExport(context, uri, viewModel.repo) } }

    // Import with whatever Android grants NOW, not with the dialog's answer: that covers only what it asked
    // about, so declining the new types used to cancel an import whose other types were long granted
    // (2026-11-14). The same rule as DataSourcesScreen. Counts and group keys only, never permission names.
    fun importWithCurrentGrants(afterDialog: Boolean) {
        scope.launch {
            val granted = HealthConnectImporter.grantedPermissions(context)
            val selectedPermissions = HealthConnectImporter.permissionsFor(hcReadTypes)
            val hit = granted.count { it in selectedPermissions }
            val without = HealthConnectImporter.categoriesWithoutGrant(hcReadTypes, granted)
            viewModel.ble.externalLog("Health Connect: ${if (afterDialog) "after the permission request " else ""}" +
                                          "$hit of ${selectedPermissions.size} selected permission(s) granted" +
                                          if (without.isEmpty()) "" else ", still without a grant: ${without.joinToString(",")}")
            if (HealthConnectImporter.anySelectedGranted(hcReadTypes, granted)) {
                runImport { HealthConnectImporter.importAll(context, viewModel.repo, ProfileStore.from(context).heightCm) }
            } else {
                status = healthConnectDenied
                Toast.makeText(context, healthConnectDenied, Toast.LENGTH_LONG).show()
            }
        }
    }

    val hcPermissionLauncher = rememberLauncherForActivityResult(
        PermissionController.createRequestPermissionResultContract(),
    ) { _ ->
        // Marked HERE, not before the launch: the contract answers even when the system shows nothing, so
        // a request that never reached the wearer used to count as asked while leaving no trace at all.
        HealthConnectImporter.markPermissionsAsked(context, hcReadTypes)
        importWithCurrentGrants(afterDialog = true)
    }

    val healthConnectAvailable = remember {
        HealthConnectImporter.sdkStatus(context) == HealthConnectClient.SDK_AVAILABLE
    }

    fun startHealthConnect() {
        scope.launch {
            val granted = HealthConnectImporter.grantedPermissions(context)
            // #645: a user who predates the selector has nothing stored. Recover their real scope from
            // what Android already grants BEFORE the switches are read back, or a first visit would
            // show Recovery-only and saving it would lock in the narrowing.
            HealthConnectImporter.migrateSelectionFromGrants(context, granted)
            // A watch wearer's shown defaults (steps, workouts, calories with recovery) are stored now, as they ask
            // for the import, and only over the untouched default scope.
            if (watchMode && hcReadTypes != HealthConnectImporter.DEFAULT_TYPES &&
                HealthConnectImporter.selectedTypes(context) == HealthConnectImporter.DEFAULT_TYPES) {
                HealthConnectImporter.setSelectedTypes(context, hcReadTypes)
            }
            hcReadTypes = HealthConnectImporter.selectedTypes(context)
            if (hcReadTypes.isEmpty()) return@launch
            // Only what was never asked, the same decision as DataSourcesScreen: a declined type is not asked
            // for again on every tap; a newly selected type and the history permission are asked once.
            val request = HealthConnectImporter.permissionsToRequest(context, hcReadTypes, granted)
            viewModel.ble.externalLog("Health Connect: sdk=${HealthConnectImporter.sdkStatus(context)} " +
                                          "types=${hcReadTypes.size} new to ask=${request.size}")
            if (request.isEmpty()) {
                importWithCurrentGrants(afterDialog = false)
            } else {
                hcPermissionLauncher.launch(request)
            }
        }
    }

    fun openHealthConnectSettings() {
        runCatching {
            context.startActivity(Intent(HealthConnectClient.ACTION_HEALTH_CONNECT_SETTINGS))
        }.onFailure {
            Toast.makeText(context, healthConnectDenied, Toast.LENGTH_LONG).show()
        }
    }

    // A watch wearer connects Health Connect here (the same permission flow the import page runs): the history is read at
    // once. The three habits below make the scores as good as the watch allows (iOS `WatchSetupStep`).
    if (watchMode) {
        StepShell(
            title = uiString(R.string.onboarding_watch_title),
            subtitle = uiString(R.string.onboarding_watch_subtitle),
        ) {
            Column(
                modifier = Modifier.fillMaxWidth(),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                NoopCard(padding = 16.dp) {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        if (healthConnectAvailable) ImportDepthChooser(enabled = !busy)
                        OnboardingActionButton(
                            label = uiString(R.string.l10n_onboarding_screen_import_from_health_connect_35d55e21),
                            icon = Icons.Filled.MonitorHeart,
                            enabled = !busy && healthConnectAvailable && hcReadTypes.isNotEmpty(),
                        ) { startHealthConnect() }
                        if (healthConnectAvailable) {
                            val routesAwaitingConsent = remember(busy) { HealthConnectImporter.routesAwaitingConsent(context) }
                            HealthConnectCategorySelector(
                                selected = hcReadTypes,
                                onSelectionChange = { types ->
                                    hcReadTypes = types
                                    HealthConnectImporter.setSelectedTypes(context, types)
                                },
                                routesAwaitingConsent = routesAwaitingConsent,
                                onOpenHealthConnect = { openHealthConnectSettings() },
                            )
                        }
                    }
                }
                if (!healthConnectAvailable) {
                    Text(
                        uiString(R.string.l10n_onboarding_screen_health_connect_is_not_available_on_0336b16d),
                        style = NoopType.footnote,
                        color = Palette.textTertiary,
                        textAlign = TextAlign.Center,
                    )
                }
                status?.let {
                    Text(
                        it,
                        style = NoopType.footnote,
                        color = if (busy) Palette.accent else Palette.textSecondary,
                        textAlign = TextAlign.Center,
                    )
                }
                FeatureRow(Icons.Rounded.Hotel, "indigo", uiString(R.string.onboarding_watch_night_title),
                           uiString(R.string.onboarding_watch_night_body))
                FeatureRow(Icons.Rounded.Bedtime, "purple", uiString(R.string.onboarding_watch_sleep_title),
                           uiString(R.string.onboarding_watch_sleep_body))
                FeatureRow(Icons.Rounded.BatteryChargingFull, "green", uiString(R.string.onboarding_watch_charge_title),
                           uiString(R.string.onboarding_watch_charge_body))
                FeatureRow(Icons.Rounded.Info, "blue", uiString(R.string.onboarding_watch_differs_title),
                           uiString(R.string.onboarding_watch_differs_body))
            }
        }
        return
    }

    StepShell(
        title = uiString(R.string.l10n_onboarding_screen_bring_your_history_5b8775c9),
        subtitle = uiString(R.string.onboarding_import_subtitle),
    ) {
        Column(
            modifier = Modifier.fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            IconBadge(icon = Icons.Filled.Storage, tint = Palette.accent, size = 82)
            InfoCard(
                icon = Icons.Filled.AutoGraph,
                role = "blue",
                title = uiString(R.string.l10n_onboarding_screen_history_fills_the_dashboard_immediately_9728dde5),
                message = uiString(R.string.onboarding_import_history_body),
            )

            NoopCard(padding = 16.dp) {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    OnboardingActionButton(
                        label = uiString(R.string.l10n_onboarding_screen_import_whoop_export_zip_16f4176b),
                        icon = Icons.Filled.FileUpload,
                        enabled = !busy,
                    ) { whoopImportLauncher.launch(arrayOf("*/*")) }
                    // Beside the Health Connect button and not above both: a file import reads whatever
                    // the file holds, and only the Health Connect read takes a window. This is the first
                    // import anybody runs, which is the one a decade-wide read kills on a strict phone.
                    if (healthConnectAvailable) ImportDepthChooser(enabled = !busy)
                    OnboardingActionButton(
                        label = uiString(R.string.l10n_onboarding_screen_import_from_health_connect_35d55e21),
                        icon = Icons.Filled.MonitorHeart,
                        enabled = !busy && healthConnectAvailable && hcReadTypes.isNotEmpty(),
                    ) { startHealthConnect() }
                    if (healthConnectAvailable) {
                        val routesAwaitingConsent = remember(busy) { HealthConnectImporter.routesAwaitingConsent(context) }
                        HealthConnectCategorySelector(
                            selected = hcReadTypes,
                            onSelectionChange = { types ->
                                hcReadTypes = types
                                HealthConnectImporter.setSelectedTypes(context, types)
                            },
                            routesAwaitingConsent = routesAwaitingConsent,
                            onOpenHealthConnect = { openHealthConnectSettings() },
                        )
                    }
                    OnboardingActionButton(
                        label = uiString(R.string.l10n_onboarding_screen_import_apple_health_export_077b5624),
                        icon = Icons.Filled.FavoriteBorder,
                        enabled = !busy,
                    ) { appleImportLauncher.launch(arrayOf("*/*")) }
                }
            }

            if (!healthConnectAvailable) {
                Text(
                    uiString(R.string.l10n_onboarding_screen_health_connect_is_not_available_on_0336b16d),
                    style = NoopType.footnote,
                    color = Palette.textTertiary,
                    textAlign = TextAlign.Center,
                )
            }
            status?.let {
                Text(
                    it,
                    style = NoopType.footnote,
                    color = if (busy) Palette.accent else Palette.textSecondary,
                    textAlign = TextAlign.Center,
                )
            }
        }
    }
}

@Composable
private fun NotificationsStep(device: OnboardingDevice = OnboardingDevice.Strap) {
    StepShell(
        title = uiString(R.string.l10n_onboarding_screen_stay_in_the_loop_f54254af),
        subtitle = uiString(if (device == OnboardingDevice.Strap) R.string.onboarding_notifications_subtitle
                            else R.string.onboarding_notifications_subtitle_nostrap),
    ) {
        Column(
            modifier = Modifier.fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            IconBadge(icon = Icons.Filled.Notifications, tint = Palette.accent, size = 86)
            // A watch or a ring has no strap to tap: NOOP's alerts reach a watch as any phone notification does, so the
            // step says that instead of promising a strap buzz (iOS `NotificationsStep(device:)`).
            if (device == OnboardingDevice.Watch) {
                InfoCard(
                    icon = Icons.Rounded.Watch,
                    role = "green",
                    title = uiString(R.string.onboarding_notifications_watch_title),
                    message = uiString(R.string.onboarding_notifications_watch_body),
                )
                Checkline(uiString(R.string.onboarding_notifications_watch_alerts))
                Checkline(uiString(R.string.onboarding_notifications_nostrap_local))
            } else if (device == OnboardingDevice.Oura) {
                InfoCard(
                    icon = Icons.Rounded.PhoneAndroid,
                    role = "green",
                    title = uiString(R.string.onboarding_notifications_ring_title),
                    message = uiString(R.string.onboarding_notifications_ring_body),
                )
                Checkline(uiString(R.string.onboarding_notifications_ring_alerts))
                Checkline(uiString(R.string.onboarding_notifications_nostrap_local))
            } else {
                InfoCard(
                    icon = Icons.Filled.Bluetooth,
                    role = "green",
                    title = uiString(R.string.l10n_onboarding_screen_a_quiet_ongoing_status_97bf2a44),
                    message = uiString(R.string.onboarding_notifications_status_body),
                )
                // What the permission is for on the wrist, as the iPhone's page says it.
                InfoCard(
                    icon = Icons.Filled.Notifications,
                    role = "green",
                    title = uiString(R.string.onboarding_notifications_buzz_title),
                    message = uiString(R.string.onboarding_notifications_buzz_body),
                )
                Checkline(uiString(R.string.onboarding_notifications_pick_apps))
                Checkline(uiString(R.string.onboarding_notifications_alerts))
            }
            Checkline(uiString(R.string.onboarding_notifications_permission))
        }
    }
}

// A late step that tells new users NOOP's look is theirs to set — the same System / Light / Dark
// choice that lives in Settings → Appearance, with a live preview. Writing the choice flips the whole
// app immediately (AppearancePrefs.mode is snapshot state; Palette re-resolves live), so the picker
// IS the preview — and two mini swatches show both the warm-paper Light and dark blue-grey looks.
@Composable
private fun AppearanceStep() {
    val context = LocalContext.current
    var mode by remember { mutableStateOf(AppearancePrefs.mode) }

    StepShell(
        title = uiString(R.string.l10n_onboarding_screen_make_it_yours_54135155),
        subtitle = uiString(R.string.onboarding_appearance_subtitle),
    ) {
        Column(
            modifier = Modifier.fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            // Four ready looks (onboarding round 7, iOS `ForgeLook`); light or dark below, every detail later in Settings.
            val looks by produceState(emptyList<com.noop.core.CoreLooks.Look>()) {
                value = withContext(Dispatchers.IO) { com.noop.core.CoreLooks.list() }
            }
            var chosen by remember { mutableStateOf<String?>(null) }
            LaunchedEffect(looks) { if (looks.isNotEmpty()) chosen = com.noop.core.CoreLooks.current(context, looks) }
            looks.forEach { look ->
                val on = chosen == look.id
                Row(
                    Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Palette.surfaceRaised)
                        .border(2.dp, if (on) onboardingColor(look.color) else androidx.compose.ui.graphics.Color.Transparent, RoundedCornerShape(14.dp))
                        .clickable(role = androidx.compose.ui.semantics.Role.RadioButton) {
                            com.noop.core.CoreLooks.apply(context, look); chosen = look.id
                        }
                        .padding(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    OnboardingIcon(look.symbol, look.color, 40.dp)
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(look.title, style = NoopType.headline, color = Palette.textPrimary)
                        Text(look.blurb, style = NoopType.footnote, color = Palette.textSecondary)
                    }
                    Icon(if (on) Icons.Filled.CheckCircle else Icons.Outlined.Circle, contentDescription = null,
                         tint = if (on) onboardingColor(look.color) else Palette.textTertiary)
                }
            }
            // Two mini look-swatches so the choice is concrete, in the Forge colours the app actually
            // wears (the classic warm-paper tokens are not shown anywhere any more). The one matching the
            // live theme carries an accent rim; System shows whichever the phone is currently on.
            val lightLook = remember { com.noop.ui.forge.hostedTokens(com.noop.ui.forge.forgeColors(dark = false)) }
            val darkLook = remember { com.noop.ui.forge.hostedTokens(com.noop.ui.forge.forgeColors(dark = true)) }
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(Metrics.gap),
            ) {
                ThemeSwatch(
                    title = uiString(R.string.l10n_onboarding_screen_light_a36ef8ab),
                    tokens = lightLook,
                    selected = Palette.isLight,
                    modifier = Modifier.weight(1f),
                )
                ThemeSwatch(
                    title = uiString(R.string.l10n_onboarding_screen_dark_ae1ef014),
                    tokens = darkLook,
                    selected = !Palette.isLight,
                    modifier = Modifier.weight(1f),
                )
            }

            NoopCard(padding = 18.dp) {
                Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    ProfileFieldRow(label = uiString(R.string.l10n_onboarding_screen_theme_a797e309)) {
                        SegmentedPillControl(
                            items = listOf(AppearanceMode.SYSTEM, AppearanceMode.LIGHT, AppearanceMode.DARK),
                            selection = mode,
                            label = { appearance ->
                                when (appearance) {
                                    AppearanceMode.SYSTEM -> uiString(R.string.onboarding_system)
                                    AppearanceMode.LIGHT -> uiString(R.string.l10n_onboarding_screen_light_a36ef8ab)
                                    AppearanceMode.DARK -> uiString(R.string.l10n_onboarding_screen_dark_ae1ef014)
                                }
                            },
                            onSelect = {
                                mode = it
                                // Persist + flip live — the rest of the onboarding (and the app) re-themes
                                // instantly, so the user sees their choice land before tapping Continue.
                                AppearancePrefs.set(context, it)
                            },
                        )
                    }
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Icon(
                            Icons.Filled.Palette,
                            contentDescription = null,
                            tint = Palette.accent,
                            modifier = Modifier.size(17.dp),
                        )
                        Text(
                            when (mode) {
                                AppearanceMode.SYSTEM -> uiString(R.string.onboarding_theme_follow_system)
                                AppearanceMode.LIGHT -> uiString(R.string.onboarding_theme_light_description)
                                AppearanceMode.DARK -> uiString(R.string.onboarding_theme_dark_description)
                            },
                            style = NoopType.footnote,
                            color = Palette.textTertiary,
                        )
                    }
                }
            }
        }
    }
}

/** A small fixed-palette look-swatch (a surface chip + accent ring + hairline) so the user can see a
 *  theme without switching to it. Uses the passed token set directly (not the live Palette) so Light
 *  always renders Light and Dark always renders Dark, whatever the current theme. */
@Composable
private fun ThemeSwatch(
    title: String,
    tokens: PaletteTokens,
    selected: Boolean,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier = modifier,
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(76.dp)
                .clip(RoundedCornerShape(14.dp))
                .background(tokens.surfaceBase)
                .border(
                    width = if (selected) 2.dp else 1.dp,
                    color = if (selected) Palette.accent else tokens.hairline,
                    shape = RoundedCornerShape(14.dp),
                )
                .padding(12.dp),
            contentAlignment = Alignment.CenterStart,
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                // A mini score bead in the live accent (reset blue — gold is killed), on the theme's
                // raised card. Uses the live Palette.accent, not tokens.gold (whose LIGHT value is still
                // the retired gold), so the bead reads as the reset accent on both swatches.
                Box(
                    modifier = Modifier
                        .size(26.dp)
                        .clip(CircleShape)
                        .background(Palette.accent),
                )
                Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                    Box(
                        modifier = Modifier
                            .width(46.dp)
                            .height(7.dp)
                            .clip(RoundedCornerShape(50))
                            .background(tokens.surfaceRaised),
                    )
                    Box(
                        modifier = Modifier
                            .width(32.dp)
                            .height(7.dp)
                            .clip(RoundedCornerShape(50))
                            .background(tokens.hairlineStrong),
                    )
                }
            }
        }
        Text(
            title,
            style = NoopType.footnote,
            color = if (selected) Palette.accent else Palette.textTertiary,
        )
    }
}

@Composable
private fun DoneStep() {
    StepShell {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 430.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            // The flow closes on the mark it opened with (owner 2026-11-28, iOS `DoneStep`).
            ForgeWelcomeMark(104.dp)
            Spacer(Modifier.height(22.dp))
            Text(
                uiString(R.string.onboarding_welcome_forge),
                style = NoopType.title1,
                color = Palette.textPrimary,
                textAlign = TextAlign.Center,
            )
            Spacer(Modifier.height(10.dp))
            Text(
                uiString(R.string.onboarding_done_picture),
                style = NoopType.body,
                color = Palette.textSecondary,
                textAlign = TextAlign.Center,
            )
        }
    }
}

// MARK: - Device choice (NOOP without a strap)

/**
 * Strap, watch or Oura ring, as iOS `DeviceStep`. The watch is read through Health Connect, so it is greyed out, with the
 * reason, where this phone has none.
 */
@Composable
private fun DeviceStep(device: OnboardingDevice, onChange: (OnboardingDevice) -> Unit) {
    val context = LocalContext.current
    val healthConnectAvailable = remember { HealthConnectImporter.sdkStatus(context) == HealthConnectClient.SDK_AVAILABLE }
    StepShell(
        title = uiString(R.string.onboarding_device_title),
        subtitle = uiString(R.string.onboarding_device_subtitle),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            DeviceChoice(OnboardingDevice.Strap, device, R.drawable.device_strap,
                         uiString(R.string.onboarding_device_strap_title), uiString(R.string.onboarding_device_strap_body),
                         unusable = null, onChange = onChange)
            DeviceChoice(OnboardingDevice.Watch, device, R.drawable.device_watch,
                         uiString(R.string.onboarding_device_watch_title), uiString(R.string.onboarding_device_watch_body),
                         unusable = if (healthConnectAvailable) null
                                    else uiString(R.string.l10n_onboarding_screen_health_connect_is_not_available_on_0336b16d),
                         onChange = onChange)
            DeviceChoice(OnboardingDevice.Oura, device, R.drawable.device_ring,
                         uiString(R.string.onboarding_device_oura_title), uiString(R.string.onboarding_device_oura_body),
                         unusable = null, onChange = onChange)
        }
    }
}

@Composable
private fun DeviceChoice(value: OnboardingDevice, chosen: OnboardingDevice, @androidx.annotation.DrawableRes photo: Int,
                         title: String, body: String, unusable: String?, onChange: (OnboardingDevice) -> Unit) {
    val selected = chosen == value
    Box(Modifier.alpha(if (unusable != null) 0.5f else 1f)
            .then(if (unusable == null) Modifier.clickable(role = androidx.compose.ui.semantics.Role.RadioButton) { onChange(value) } else Modifier)
            .semantics { this.selected = selected }) {
        NoopCard(padding = 14.dp) {
            Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.Top) {
                // The device itself as a rounded square photo; a greyed choice fades with the card. Decorative only.
                androidx.compose.foundation.Image(androidx.compose.ui.res.painterResource(photo), contentDescription = null,
                    contentScale = androidx.compose.ui.layout.ContentScale.Crop,
                    modifier = Modifier.size(64.dp).clip(RoundedCornerShape(14.dp)))
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(title, style = NoopType.headline, color = Palette.textPrimary)
                    Text(unusable ?: body, style = NoopType.subhead, color = Palette.textSecondary)
                }
                Icon(if (selected) Icons.Rounded.CheckCircle else Icons.Rounded.RadioButtonUnchecked, contentDescription = null,
                     tint = if (selected) Palette.accent else Palette.textTertiary)
            }
        }
    }
}

/**
 * The Oura ring's setup, as iOS `RingSetupStep`: what taking the ring over means, then the takeover the Devices screen
 * already runs (`AddDeviceWizard`, the Oura gate with its consent tick). Nothing here talks to the ring itself.
 */
@Composable
private fun RingSetupStep(viewModel: AppViewModel) {
    var showTakeover by rememberSaveable { mutableStateOf(false) }
    val phase by viewModel.ouraAdoptPhase.collectAsState()
    val connected = phase == com.noop.ble.OuraLiveSource.AdoptPhase.Streaming
    StepShell(
        title = uiString(R.string.onboarding_ring_title),
        subtitle = uiString(R.string.onboarding_ring_subtitle),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            FeatureRow(Icons.Rounded.Sync, "orange", uiString(R.string.onboarding_ring_takeover_title),
                       uiString(R.string.onboarding_ring_takeover_body))
            FeatureRow(Icons.Rounded.Lock, "green", uiString(R.string.onboarding_ring_private_title),
                       uiString(R.string.onboarding_ring_private_body))
            FeatureRow(Icons.Rounded.Hotel, "indigo", uiString(R.string.onboarding_ring_night_title),
                       uiString(R.string.onboarding_ring_night_body))
            FeatureRow(Icons.Rounded.Info, "blue", uiString(R.string.onboarding_ring_keep_title),
                       uiString(R.string.onboarding_ring_keep_body))
            NoopCard(padding = 16.dp) {
                OnboardingActionButton(
                    label = uiString(if (connected) R.string.onboarding_ring_connected else R.string.onboarding_ring_take_over),
                    icon = if (connected) Icons.Filled.CheckCircle else Icons.Rounded.Sync,
                    enabled = !connected,
                ) { showTakeover = true }
            }
        }
    }
    if (showTakeover) {
        androidx.compose.ui.window.Dialog(
            onDismissRequest = { showTakeover = false },
            properties = androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false),
        ) {
            Surface(Modifier.fillMaxSize(), color = Palette.surfaceBase) {
                AddDeviceWizard(viewModel = viewModel, onClose = { showTakeover = false }, startAtOura = true)
            }
        }
    }
}

// MARK: - Pieces

@Composable
private fun FeatureRow(icon: ImageVector, role: String, title: String, body: String) {
    NoopCard(padding = 16.dp) {
        Row(
            horizontalArrangement = Arrangement.spacedBy(14.dp),
            verticalAlignment = Alignment.Top,
        ) {
            OnboardingIcon(icon, role, 44.dp)
            Column(verticalArrangement = Arrangement.spacedBy(5.dp), modifier = Modifier.weight(1f)) {
                Text(title, style = NoopType.headline, color = Palette.textPrimary)
                Text(body, style = NoopType.subhead, color = Palette.textSecondary)
            }
        }
    }
}

@Composable
private fun ExpectationCard(e: AppChangelog.Expectation, role: String) {
    NoopCard(padding = 14.dp) {
        Row(
            horizontalArrangement = Arrangement.spacedBy(14.dp),
            verticalAlignment = Alignment.Top,
        ) {
            OnboardingIcon(e.icon, role, 32.dp)
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(e.title, style = NoopType.headline, color = Palette.textPrimary)
                Text(e.body, style = NoopType.subhead, color = Palette.textSecondary)
            }
        }
    }
}

@Composable
private fun InfoCard(icon: ImageVector, role: String, title: String, message: String) {
    NoopCard(padding = 16.dp) {
        Row(
            horizontalArrangement = Arrangement.spacedBy(14.dp),
            verticalAlignment = Alignment.Top,
        ) {
            OnboardingIcon(icon, role, 40.dp)
            Column(verticalArrangement = Arrangement.spacedBy(5.dp), modifier = Modifier.weight(1f)) {
                Text(title, style = NoopType.headline, color = Palette.textPrimary)
                Text(message, style = NoopType.subhead, color = Palette.textSecondary)
            }
        }
    }
}

@Composable
private fun OnboardingActionButton(
    label: String,
    icon: ImageVector,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    Button(
        onClick = onClick,
        enabled = enabled,
        modifier = Modifier.fillMaxWidth(),
        colors = ButtonDefaults.buttonColors(
            containerColor = Palette.accent,
            contentColor = Palette.surfaceBase,
            disabledContainerColor = Palette.surfaceInset,
            disabledContentColor = Palette.textTertiary,
        ),
    ) {
        Icon(icon, contentDescription = null, modifier = Modifier.size(18.dp))
        Spacer(Modifier.width(8.dp))
        Text(label, style = NoopType.body)
    }
}

@Composable
private fun Checkline(text: String) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.Top,
    ) {
        Icon(Icons.Filled.Check, contentDescription = null, tint = Palette.statusPositive, modifier = Modifier.size(17.dp))
        Text(text, style = NoopType.subhead, color = Palette.textSecondary, modifier = Modifier.weight(1f))
    }
}

@Composable
private fun IconBadge(icon: ImageVector, tint: Color, size: Int) {
    Box(
        modifier = Modifier
            .size(size.dp)
            .clip(CircleShape)
            .background(tint.copy(alpha = 0.13f))
            .border(1.dp, tint.copy(alpha = 0.28f), CircleShape),
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size((size * 0.42f).dp))
    }
}

/** Label-left, control-right form row — mirrors Settings' FormRow so profile editors match. */
@Composable
private fun ProfileFieldRow(label: String, control: @Composable () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 44.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Text(label, style = NoopType.body, color = Palette.textPrimary, modifier = Modifier.weight(1f))
        control()
    }
}

@Composable
private fun ThinDivider() {
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(1.dp)
            .background(Palette.hairline),
    )
}

private data class OnboardingSexOption(val tag: String, val labelRes: Int)

private val ONBOARDING_SEX_OPTIONS = listOf(
    OnboardingSexOption("male", R.string.onboarding_male),
    OnboardingSexOption("female", R.string.onboarding_female),
    OnboardingSexOption("nonbinary", R.string.onboarding_other),
)

// MARK: - What matters to you (onboarding round 7)

/** Up to three packages, ranked by tap order, as iOS's `PrioritiesStep`. Words and packages come from the core. */
@Composable
private fun PrioritiesStep(picked: List<String>, onChange: (List<String>) -> Unit) {
    val data by produceState(com.noop.core.CoreOnboarding.Packages(emptyList(), 3, emptyMap())) {
        value = withContext(Dispatchers.IO) { com.noop.core.CoreOnboarding.packages() }
    }
    StepShell(title = data.labels["prioritiesTitle"].orEmpty(), subtitle = data.labels["prioritiesSubtitle"].orEmpty()) {
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            data.packages.chunked(2).forEach { row ->
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    row.forEach { p ->
                        val rank = picked.indexOf(p.id).takeIf { it >= 0 }?.plus(1)
                        PackageCard(p, rank, Modifier.weight(1f)) {
                            onChange(when {
                                rank != null -> picked - p.id
                                picked.size < data.maxPicked -> picked + p.id
                                else -> picked
                            })
                        }
                    }
                    if (row.size == 1) Spacer(Modifier.weight(1f))
                }
            }
        }
    }
}

@Composable
private fun PackageCard(p: com.noop.core.CoreOnboarding.Package, rank: Int?, modifier: Modifier, onClick: () -> Unit) {
    val shape = RoundedCornerShape(16.dp)
    val color = onboardingColor(p.color)
    Column(
        modifier
            .heightIn(min = 156.dp)
            .clip(shape)
            .background(Palette.surfaceRaised)
            .background(color.copy(alpha = if (rank != null) 0.12f else 0f))
            .border(2.dp, if (rank != null) color else androidx.compose.ui.graphics.Color.Transparent, shape)
            .clickable(role = androidx.compose.ui.semantics.Role.Button, onClick = onClick)
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Top) {
            OnboardingIcon(p.symbol, p.color, 44.dp)
            Spacer(Modifier.weight(1f))
            if (rank != null) {
                Box(Modifier.size(28.dp).clip(CircleShape).background(color), contentAlignment = Alignment.Center) {
                    Text(rank.toString(), style = NoopType.headline, color = onboardingGlyph(p.color))
                }
            }
        }
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(p.title, style = NoopType.headline, color = Palette.textPrimary)
            Text(p.blurb, style = NoopType.footnote, color = Palette.textSecondary)
        }
    }
}

/** The tiles the picks propose, each with what it tells you, as iOS's `TilesStep`. Tapping one keeps or drops it. */
@Composable
private fun TilesStep(picked: List<String>, dropped: List<String>, onChange: (List<String>) -> Unit) {
    val labels by produceState(emptyMap<String, String>()) {
        value = withContext(Dispatchers.IO) { com.noop.core.CoreOnboarding.packages().labels }
    }
    val tiles by produceState(emptyList<com.noop.core.CoreOnboarding.Tile>(), picked) {
        value = withContext(Dispatchers.IO) { com.noop.core.CoreOnboarding.tiles(picked, save = false) }
    }
    StepShell(title = labels["tilesTitle"].orEmpty(), subtitle = labels["tilesSubtitle"].orEmpty()) {
        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(Palette.surfaceRaised)) {
            tiles.forEachIndexed { i, t ->
                val kept = t.id !in dropped
                if (i > 0) androidx.compose.material3.HorizontalDivider(color = Palette.hairline, modifier = Modifier.padding(start = 60.dp))
                Row(
                    Modifier.fillMaxWidth()
                        .clickable(role = androidx.compose.ui.semantics.Role.Checkbox) {
                            onChange(if (kept) dropped + t.id else dropped - t.id)
                        }
                        .padding(horizontal = 12.dp, vertical = 12.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Box(Modifier.graphicsLayer { alpha = if (kept) 1f else 0.4f }) { OnboardingIcon(t.symbol, t.color, 36.dp) }
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(t.title, style = NoopType.headline, color = Palette.textPrimary)
                        Text(t.sentence, style = NoopType.footnote, color = Palette.textSecondary)
                    }
                    Icon(if (kept) Icons.Filled.CheckCircle else Icons.Outlined.Circle, contentDescription = null,
                         tint = if (kept) Palette.accent else Palette.textTertiary, modifier = Modifier.size(24.dp))
                }
            }
        }
    }
}

/** Everything stays on this phone, so a backup folder early keeps a lost phone from losing the data. */
@Composable
private fun BackupStep() {
    val context = LocalContext.current
    val labels by produceState(emptyMap<String, String>()) {
        value = withContext(Dispatchers.IO) { com.noop.core.CoreOnboarding.packages().labels }
    }
    var chosen by remember { mutableStateOf(BackupSyncPrefs.treeUri(context) != null) }
    val pickFolder = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        runCatching {
            context.contentResolver.takePersistableUriPermission(
                uri, android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION or android.content.Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        }
        BackupSyncPrefs.setTreeUri(context, uri)
        runCatching { BackupSync.reschedule(context) }
        chosen = true
    }
    StepShell(title = labels["backupTitle"].orEmpty(), subtitle = labels["backupSubtitle"].orEmpty()) {
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally,
               verticalArrangement = Arrangement.spacedBy(18.dp)) {
            InfoCard(icon = Icons.Filled.Folder, role = "blue",
                     title = labels["backupCardTitle"].orEmpty(), message = labels["backupCardMessage"].orEmpty())
            // Said once, plainly (package E, as on iOS): the app is the only place the data lives.
            Text(uiString(R.string.e_onboarding_backup_warning), style = NoopType.footnote, color = Palette.textSecondary,
                 textAlign = TextAlign.Center)
            androidx.compose.material3.OutlinedButton(onClick = { pickFolder.launch(null) }) {
                Icon(if (chosen) Icons.Filled.CheckCircle else Icons.Filled.Folder, contentDescription = null)
                Spacer(Modifier.width(8.dp))
                Text(labels["backupChoose"].orEmpty())
            }
            Text(labels["backupLater"].orEmpty(), style = NoopType.footnote, color = Palette.textTertiary, textAlign = TextAlign.Center)
        }
    }
}

/**
 * The coach's memory model (owner, 2026-12-12), as iOS `MemoryStep`: a download of its own, offered once here; the
 * coach's memory settings offer it again.
 */
@Composable
private fun MemoryStep() {
    val labels by produceState(emptyMap<String, String>()) {
        value = withContext(Dispatchers.IO) { com.noop.core.CoreOnboarding.packages().labels }
    }
    StepShell(title = labels["memoryTitle"].orEmpty(), subtitle = labels["memorySubtitle"].orEmpty()) {
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally,
               verticalArrangement = Arrangement.spacedBy(18.dp)) {
            InfoCard(icon = Icons.Filled.Psychology, role = "purple",
                     title = labels["memoryCardTitle"].orEmpty(), message = labels["memoryCardMessage"].orEmpty())
            CoachMemoryModelRow(allowsDelete = false)
            Text(labels["memoryLater"].orEmpty(), style = NoopType.footnote, color = Palette.textTertiary, textAlign = TextAlign.Center)
        }
    }
}

/**
 * A coloured symbol tile for the onboarding's choices, as iOS's `OnboardingIcon`: the choice's system colour as a soft
 * gradient, a white symbol, a shadow in the same colour, so each choice reads by its colour before its words.
 */
@Composable
private fun OnboardingIcon(symbol: String, role: String, size: androidx.compose.ui.unit.Dp) =
    OnboardingIcon(onboardingSymbol(symbol), role, size)

/** A Forge token in the look the onboarding shows (the app's Appearance choice, as the Forge screens read it). */
@Composable
private fun com.noop.ui.forge.ForgeColor.onboard(): androidx.compose.ui.graphics.Color =
    androidx.compose.ui.graphics.Color(if (com.noop.ui.forge.forgeDark()) dark else light)

/** The expectation rows' colours in turn, as iOS's `ExpectationsStep.roles`. */
private val EXPECTATION_ROLES = listOf("purple", "blue", "orange", "teal", "pink")

/** The NOOP Forge mark the onboarding opens and closes with, as iOS's `ForgeWelcomeMark`. */
@Composable
private fun ForgeWelcomeMark(size: androidx.compose.ui.unit.Dp) {
    val ember = com.noop.ui.forge.ForgeTokens.StrandPalette.forgeEmber.onboard()
    val shape = RoundedCornerShape(size * 0.225f)
    androidx.compose.foundation.Image(
        painter = androidx.compose.ui.res.painterResource(R.drawable.forge_welcome_icon),
        contentDescription = com.noop.ui.forge.BRAND,
        modifier = Modifier.size(size).shadow(16.dp, shape, ambientColor = ember, spotColor = ember).clip(shape),
    )
}

/** The symbol or number on a choice's colour: ink on the bright ones, where white stays under 3:1 (iOS `glyph`). */
@Composable
private fun onboardingGlyph(role: String): androidx.compose.ui.graphics.Color =
    if (role in setOf("mint", "yellow", "cyan")) com.noop.ui.forge.ForgeTokens.StrandPalette.inkOnBright.onboard()
    else androidx.compose.ui.graphics.Color.White

@Composable
private fun OnboardingIcon(vector: ImageVector, role: String, size: androidx.compose.ui.unit.Dp) {
    val color = onboardingColor(role)
    val shape = RoundedCornerShape(size * 0.28f)
    Box(
        Modifier.size(size)
            .shadow(6.dp, shape, ambientColor = color, spotColor = color)
            .clip(shape)
            .background(androidx.compose.ui.graphics.Brush.verticalGradient(
                listOf(androidx.compose.ui.graphics.lerp(color, androidx.compose.ui.graphics.Color.White, 0.18f), color))),
        contentAlignment = Alignment.Center,
    ) {
        Icon(vector, contentDescription = null, tint = onboardingGlyph(role),
             modifier = Modifier.size(size * 0.5f))
    }
}

/** The colour role the core names (`AppleInspiredColorRole` on iOS) from the system palette both apps share. */
@Composable
private fun onboardingColor(role: String): androidx.compose.ui.graphics.Color {
    val t = com.noop.ui.forge.ForgeTokens.Color
    val c = when (role) {
        "blue" -> t.systemBlue; "teal" -> t.systemTeal; "cyan" -> t.systemCyan; "indigo" -> t.systemIndigo
        "purple" -> t.systemPurple; "pink" -> t.systemPink; "red" -> t.systemRed; "orange" -> t.systemOrange
        "yellow" -> t.systemYellow; "green" -> t.systemGreen; "mint" -> t.systemMint; "brown" -> t.systemBrown
        else -> t.systemGray
    }
    return androidx.compose.ui.graphics.Color(if (androidx.compose.foundation.isSystemInDarkTheme()) c.dark else c.light)
}

/** The SF Symbol the core names, as the nearest Material icon. */
private fun onboardingSymbol(symbol: String): androidx.compose.ui.graphics.vector.ImageVector = when (symbol) {
    "moon.stars.fill", "moon.zzz.fill" -> Icons.Rounded.Bedtime
    "leaf.fill" -> Icons.Rounded.Spa
    "dumbbell.fill" -> Icons.Rounded.FitnessCenter
    "figure.run" -> Icons.Rounded.DirectionsRun
    "scalemass.fill" -> Icons.Rounded.MonitorWeight
    "heart.fill", "bolt.heart.fill" -> Icons.Rounded.Favorite
    "waveform.path.ecg" -> Icons.Rounded.MonitorHeart
    "bolt.fill" -> Icons.Rounded.Bolt
    "bed.double.fill" -> Icons.Rounded.Hotel
    "chart.bar.fill" -> Icons.Rounded.BarChart
    "calendar.badge.clock" -> Icons.Rounded.EventAvailable
    "flame.fill" -> Icons.Rounded.LocalFireDepartment
    "flame.circle.fill" -> Icons.Rounded.Whatshot
    "fork.knife" -> Icons.Rounded.Restaurant
    "wind", "lungs.fill" -> Icons.Rounded.Air
    "moon.fill" -> Icons.Rounded.DarkMode
    "hourglass" -> Icons.Rounded.HourglassBottom
    "gauge.with.dots.needle.33percent" -> Icons.Rounded.Speed
    "figure.walk" -> Icons.Rounded.DirectionsWalk
    "figure.stand" -> Icons.Rounded.Accessibility
    "sun.max.fill" -> Icons.Rounded.WbSunny
    "water.waves" -> Icons.Rounded.Waves
    "circle.lefthalf.filled" -> Icons.Rounded.Contrast
    else -> Icons.Rounded.Star
}

private val DAY_PICTURES = listOf(R.drawable.onboarding_day1, R.drawable.onboarding_day2, R.drawable.onboarding_day3,
                                  R.drawable.onboarding_day4, R.drawable.onboarding_day5, R.drawable.onboarding_day6)

/** Six photos through a day of movement and recovery, crossfading with onboarding progress. */
@Composable
private fun OnboardingDayPicture(progress: Float, hero: Boolean) {
    val index = (progress * 5).roundToInt().coerceIn(0, 5)
    val base = Palette.surfaceBase
    val stops = if (hero) arrayOf(0f to base.copy(alpha = 0f), 0.32f to base.copy(alpha = 0.38f),
                                  0.55f to base.copy(alpha = 0.55f), 0.82f to base.copy(alpha = 0.8f), 1f to base.copy(alpha = 0.9f))
                else arrayOf(0f to base.copy(alpha = 0.1f), 0.22f to base.copy(alpha = 0.35f),
                             0.42f to base.copy(alpha = 0.86f), 1f to base.copy(alpha = 0.96f))
    Box(Modifier.fillMaxSize()) {
        androidx.compose.animation.Crossfade(targetState = index, animationSpec = tween(900), label = "") { i ->
            androidx.compose.foundation.Image(
                painter = androidx.compose.ui.res.painterResource(DAY_PICTURES[i]), contentDescription = null,
                contentScale = androidx.compose.ui.layout.ContentScale.Crop, alignment = Alignment.TopCenter,
                modifier = Modifier.fillMaxSize(),
            )
        }
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(colorStops = stops)))
    }
}
