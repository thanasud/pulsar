package com.noop.ui.forge.studio

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.noop.core.CoreStudio
import com.noop.core.CoreStudio.str
import com.noop.core.CoreTrainingFlagship
import com.noop.core.StudioText
import com.noop.ui.forge.Forge
import com.noop.ui.forge.ForgeCard
import com.noop.ui.forge.ForgeLinesLoading
import com.noop.ui.forge.ForgeOverlayHost
import com.noop.ui.forge.ForgeOverlayPage
import com.noop.ui.forge.SafetyNotes
import com.noop.ui.forge.rememberTrainingGuidance
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

/*
 * Fork (DX23876), navigation round 2026-12-23: iOS `StudioHomePage.swift`. The Training Studio and the race as pages of
 * their own, from Training's list and the search. With a plan each shows what is there; without one it says what it is
 * for and leads into the builder.
 */

/**
 * [race] shows the followed plan's race instead of the plan. [onStartRoutine] gets the id of a routine of today and
 * [onAsk] a request for the coach, null while the coach is off; both leave this page first.
 */
@Composable
internal fun StudioHomePage(race: Boolean, title: String, onBack: () -> Unit, onStartRoutine: (String) -> Unit,
                            onAsk: ((String) -> Unit)?, heartRate: () -> Int?) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var revision by remember { mutableIntStateOf(0) }
    var studio by remember { mutableStateOf<JSONObject?>(null) }
    var loaded by remember { mutableStateOf(false) }
    val guidance = rememberTrainingGuidance(revision)
    LaunchedEffect(revision) {
        studio = withContext(Dispatchers.IO) { CoreStudio.load(context) }
        loaded = true
    }
    // A plan started, moved or ended here plans its reminders again, as the Training tab does; the page's own scope ends
    // with it, so the work runs in the app's.
    DisposableEffect(Unit) {
        onDispose {
            CoroutineScope(SupervisorJob() + Dispatchers.Default).launch {
                runCatching { StudioReminderScheduler.replanIfChanged(context.applicationContext) }
            }
        }
    }
    val plan = studio?.optJSONObject("active")
    val raceId = studio?.str("race")
    // A host of its own, so the page keeps its place while one of its pages opens over it.
    ForgeOverlayHost {
        when {
            plan != null && !race -> StudioPlanView(plan = plan, onClose = onBack, heartRate = heartRate,
                onStartRoutine = { routine -> onStartRoutine(routine.optString("id")) })
            plan != null && raceId != null -> RacePageView(plan, raceId, onClose = onBack)
            else -> StudioHomeStart(race, title, loaded, plan != null, revision, onBack, onAsk, onChanged = { revision++ },
                safety = guidance?.safety?.takeIf { it.stop }, onSafety = { args ->
                    scope.launch {
                        withContext(Dispatchers.IO) { CoreTrainingFlagship.updateSafety(context, args) }
                        revision++
                    }
                })
        }
    }
}

@Composable
private fun StudioHomeStart(race: Boolean, title: String, loaded: Boolean, hasPlan: Boolean, revision: Int, onBack: () -> Unit,
                            onAsk: ((String) -> Unit)?, onChanged: () -> Unit,
                            safety: com.noop.core.CoreTrainingGuidance.Safety?, onSafety: (JSONObject) -> Unit) {
    val density = LocalDensity.current
    var photoGone by remember { mutableStateOf(false) }
    var choosing by remember { mutableStateOf(false) }
    var building by remember { mutableStateOf<JSONObject?>(null) }
    val texts by produceState<CoreTrainingFlagship.Texts?>(null) { value = withContext(Dispatchers.IO) { CoreTrainingFlagship.texts() } }
    StudioPhotoPage(title = title, photoGone = photoGone, onClose = onBack) {
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
            StudioPhotoHeader(photo = if (race) "studioPhoto_race" else "studioPhoto_hybrid", title = title, height = 340.dp,
                modifier = Modifier.onGloballyPositioned { photoGone = it.boundsInWindow().bottom < with(density) { 100.dp.toPx() } })
            Column(Modifier.padding(16.dp).padding(top = 8.dp).navigationBarsPadding(), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                if (!loaded) {
                    ForgeCard(Modifier.fillMaxWidth(), contentPadding = 16.dp) { ForgeLinesLoading(lines = 3) }
                    return@Column
                }
                val about = if (race) StudioText.t("Put a race into your training plan. This page then shows what time you can reach, how to pace it, what to eat and what weather to expect.")
                            else StudioText.t("One plan for all your training, fitted to your goals and your week.")
                Text(about, style = Forge.type.body, color = Forge.colors.text)
                if (safety != null) {
                    // The safety layer has stopped training: its own note says why, and nothing new is offered.
                    texts?.let { SafetyNotes(safety, it, onSafety) }
                } else {
                    if (hasPlan) Text(StudioText.t("Your current plan has no race. It stays as it is until you start a new one."),
                                      style = Forge.type.caption, color = Forge.colors.textSecondary)
                    Box(Modifier.fillMaxWidth().heightIn(min = 50.dp).clip(CircleShape).background(studioTint("trainingAccent"))
                            .clickable(role = Role.Button) { if (race) building = JSONObject().put("race", true) else choosing = true },
                        contentAlignment = Alignment.Center) {
                        val label = if (race) StudioText.t("Plan a race") else StudioText.t("New plan")
                        Text(label, style = Forge.type.headline, color = studioOnAccent())
                    }
                }
                if (!race) StudioDraftRows(revision = revision, onAsk = onAsk, onChanged = onChanged)
            }
        }
    }
    if (choosing) StudioStartSheet(hasCoach = onAsk != null, offerWalk = false, offerRun = false, offerSingle = false,
                                   onDismiss = { choosing = false }) { choice ->
        // The chooser closes first, then the builder or the coach opens: two sheets never stack.
        choosing = false
        when (choice.optString("kind")) {
            "compose" -> building = JSONObject()
            "quick" -> building = JSONObject().put("quick", true)
            "system" -> building = JSONObject().put("system", choice.optString("system"))
            "coach" -> onAsk?.invoke(StudioCoachTexts.build())
            "importText" -> onAsk?.invoke(StudioCoachTexts.import(choice.optString("text")))
        }
    }
    building?.let { request ->
        val close = { building = null }
        ForgeOverlayPage(onDismiss = close) {
            BackHandler { close() }
            StudioBuilderView(onFinished = { building = null; onChanged() }, onClose = close,
                              system = request.optString("system").takeIf { it.isNotEmpty() },
                              quick = request.optBoolean("quick"), fromRace = request.optBoolean("race"))
        }
    }
}
