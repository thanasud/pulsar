package com.noop.ui.forge

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.health.connect.client.PermissionController
import com.noop.core.StudioText
import com.noop.ingest.TrainingHealthConnect
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * The switch for what a watch or a sensor app left in Health Connect about a workout (iOS `HealthMeasuresSetting`).
 * Health Connect asks only when it is turned on. Nothing without Health Connect on the phone.
 */
@Composable
internal fun HealthMeasuresSetting() {
    val context = LocalContext.current
    if (!remember { TrainingHealthConnect.isAvailable(context) }) return
    val scope = rememberCoroutineScope()
    var on by remember { mutableStateOf(TrainingHealthConnect.isOn(context)) }
    var busy by remember { mutableStateOf(false) }
    var outcome by remember { mutableStateOf<TrainingHealthConnect.Outcome?>(null) }
    suspend fun read() {
        busy = true
        outcome = withContext(Dispatchers.IO) { TrainingHealthConnect.run(context.applicationContext) }
        busy = false
    }
    val permission = rememberLauncherForActivityResult(PermissionController.createRequestPermissionResultContract()) {
        scope.launch {
            TrainingHealthConnect.setOn(context, true)
            on = true
            read()
        }
    }
    LaunchedEffect(Unit) { if (on) read() }
    SettingsCard(title = null, blurb = null) {
        ToggleRow(StudioText.t("Power and speed from Health Connect"),
                  StudioText.t("NOOP asks for power, speed, cadence and pool lengths, because the workout page shows them and thresholds are learned from them. NOOP only reads them."),
                  on, enabled = !busy) { wanted ->
            outcome = null
            if (wanted) permission.launch(TrainingHealthConnect.REQUEST) else { TrainingHealthConnect.setOn(context, false); on = false }
        }
    }
    when {
        !on -> Unit
        busy -> MarkedNote(StudioText.t("Reading your workouts…"), warning = false)
        outcome == TrainingHealthConnect.Outcome.NO_ACCESS ->
            MarkedNote(StudioText.t("Health Connect lets NOOP read none of this. Allow it in the Health Connect settings."), warning = true)
        outcome == TrainingHealthConnect.Outcome.FAILED -> MarkedNote(StudioText.t("Health Connect did not answer. Try again later."), warning = true)
    }
}
