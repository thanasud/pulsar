package com.noop.ui.forge.studio

import com.noop.ui.forge.ForgePhoto
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.core.CoreStudio
import com.noop.core.CoreStudio.int
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.str
import com.noop.core.StudioText
import com.noop.ui.forge.Forge
import com.noop.ui.forge.ForgeCard
import com.noop.ui.forge.ForgeOverlayPage
import com.noop.ui.forge.rememberDataKey
import com.noop.ui.forge.ForgeTokens
import com.noop.ui.forge.resolve
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.time.Duration
import java.time.LocalDateTime
import java.time.LocalTime

/*
 * Fork (DX23876), Training Studio on Android: iOS `StudioActiveCard.swift` and the Studio parts of
 * `ForgeTrainingFlagship.swift` (the draft rows). The card's words and its offers come from the core
 * (`studio.entry.activeCard`, `CoreStudioEntry`); see docs/fork/android/studio-parity/entry.md.
 */

/**
 * The followed Studio plan at the top of "Your plans": its photo header (the way into the plan), the season as a
 * compact band with this week lit, today's sessions with one Start each, "Not feeling it?" choices, then "Your week"
 * and any offer as cards of their own beside it.
 */
@Composable
fun StudioActiveCard(revision: Int, onStartRoutine: (String) -> Unit, onStartRoutineFromSheet: ((String) -> Unit)? = null,
                     heartRate: () -> Int? = { null }, onChanged: () -> Unit = {}) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var refresh by remember { mutableIntStateOf(0) }
    var card by remember { mutableStateOf<JSONObject?>(null) }
    var selected by remember { mutableIntStateOf(-1) }
    var openPlan by remember { mutableStateOf(false) }
    var guided by remember { mutableStateOf<JSONObject?>(null) }
    // The card's `.task`: the week behind, the lighter week, feedback and signals read again; at 17:00 on a day the
    // tab stays open, "Your week" is read once more (`StudioWeekRecap.showing`).
    val data = rememberDataKey("strength", "workouts")
    LaunchedEffect(revision, refresh, data) {
        card = withContext(Dispatchers.IO) {
            CoreStudio.call(context, "studio.entry.activeCard", JSONObject().put("refresh", true))
        }
        val opens = LocalDateTime.now().with(LocalTime.of(17, 0))
        val wait = Duration.between(LocalDateTime.now(), opens).toMillis()
        if (wait > 0) {
            delay(wait + 1000)
            card = withContext(Dispatchers.IO) {
                CoreStudio.call(context, "studio.entry.activeCard", JSONObject().put("refresh", true))
            }
        }
    }
    val c = card ?: return
    val plan = c.optJSONObject("plan") ?: return
    val current = c.int("current")
    if (selected < 0) selected = current ?: 0
    fun act(op: String, args: JSONObject = JSONObject()) {
        scope.launch {
            withContext(Dispatchers.IO) { CoreStudio.call(context, op, args) }
            refresh++
            onChanged()
        }
    }

    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        ForgeCard(Modifier.fillMaxWidth(), contentPadding = 0.dp) {
            Column {
                // The plan's photo with its name and week on it: the card's way into the plan.
                Box(Modifier.fillMaxWidth().height(200.dp).clip(RoundedCornerShape(topStart = studioCardRadius, topEnd = studioCardRadius))
                    .clickable(role = Role.Button) { openPlan = true }
                    .semantics(mergeDescendants = true) {}) {
                    StudioPhotoImage(c.str("photo"), Modifier.matchParentSize())
                    Box(Modifier.matchParentSize().background(Brush.verticalGradient(
                        0.3f to ForgePhoto.shade.copy(alpha = 0f), 1f to ForgePhoto.shade.copy(alpha = 0.75f))))
                    Row(Modifier.align(Alignment.BottomStart).fillMaxWidth().padding(16.dp),
                        verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(c.optString("title"), color = studioOnPhoto, maxLines = 2,
                                style = Forge.type.title2.copy(fontWeight = FontWeight.Bold))
                            Text(c.optString("weekLine"), color = studioOnPhotoSecondary,
                                style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold))
                        }
                        Box(Modifier.size(32.dp).background(ForgePhoto.ink.copy(alpha = 0.2f), CircleShape).clearAndSetSemantics {},
                            contentAlignment = Alignment.Center) {
                            Icon(studioSymbol("chevron.right"), null, tint = studioOnPhoto, modifier = Modifier.size(14.dp))
                        }
                    }
                }
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    c.str("firstLine")?.let { Text(it, color = Forge.colors.text, style = Forge.type.body) }
                    StudioSeasonBand(weeks = c.optJSONArray("seasonWeeks").objects(), currentWeek = current,
                                     eventWeek = c.int("eventWeek"), selected = selected,
                                     onSelectedChange = { selected = it }, compact = true)
                    val today = c.optJSONArray("today").objects()
                    if (today.isEmpty()) {
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
                            Icon(studioSymbol("calendar"), null, tint = studioTint("trainingAccent"), modifier = Modifier.size(20.dp))
                            Text(c.optString("nextLine"), color = Forge.colors.text, style = Forge.type.body)
                        }
                    } else {
                        for (row in today) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                StudioSessionCard(row.optJSONObject("card") ?: JSONObject(), Modifier.weight(1f), compact = true)
                                val start: (() -> Unit)? = when (row.str("start")) {
                                    "guided" -> { { guided = JSONObject().put("session", row.optJSONObject("session"))
                                        .put("planId", c.optString("planId")).put("profile", c.optJSONObject("profile")) } }
                                    "routine" -> row.str("routineId")?.let { id -> { onStartRoutine(id) } }
                                    else -> null
                                }
                                if (start != null) {
                                    Box(Modifier.size(44.dp).clip(CircleShape).background(studioTint(row.str("tint")))
                                        .clickable(role = Role.Button, onClick = start)
                                        .semantics { contentDescription = row.optString("startLabel") },
                                        contentAlignment = Alignment.Center) {
                                        Icon(studioSymbol("play.fill"), null, tint = ForgePhoto.ink, modifier = Modifier.size(20.dp))
                                    }
                                }
                            }
                        }
                    }
                    // "Not feeling it?": up to two later sessions of this week to do today instead, each one tap.
                    val choices = c.optJSONArray("choices").objects()
                    if (choices.isNotEmpty()) {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text(StudioText.t("Not feeling it? Pick another one this week:"), color = Forge.colors.textSecondary,
                                style = Forge.type.caption)
                            for (choice in choices) {
                                Row(Modifier.fillMaxWidth().clickable(role = Role.Button) {
                                        act("studio.entry.take", JSONObject().put("offer", choice.optJSONObject("offer")))
                                    }.clearAndSetSemantics { contentDescription = choice.optString("label") },
                                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    StudioSessionCard(choice.optJSONObject("card") ?: JSONObject(), Modifier.weight(1f), compact = true)
                                    Icon(studioSymbol("arrow.uturn.left"), null, tint = Forge.colors.textTertiary,
                                        modifier = Modifier.size(16.dp))
                                }
                            }
                        }
                    }
                    TrainingWeatherLine(refresh)
                    RaceLineCard(plan, bare = true) { refresh++; onChanged() }
                }
            }
        }
        if (c.optBoolean("hasWeekBehind")) {
            StudioYourWeekForActive(revision = refresh, onAct = ::act)
        }
        for (entry in c.optJSONArray("offers").objects()) {
            val offer = entry.optJSONObject("offer") ?: continue
            val before = entry.optJSONObject("before")
            when (entry.optString("kind")) {
                "lighter" -> StudioOfferCard(offer, null,
                    onTake = { act("studio.entry.lighter", JSONObject().put("take", true)) },
                    onKeep = { act("studio.entry.lighter", JSONObject().put("take", false)) })
                else -> StudioOfferCard(offer, before,
                    onTake = { act("studio.entry.take", JSONObject().put("offer", offer)) },
                    onKeep = { act("studio.entry.keep", JSONObject().put("offer", offer)) })
            }
        }
    }

    if (openPlan) {
        val close = { openPlan = false; refresh++; onChanged() }
        ForgeOverlayPage(onDismiss = close) {
            androidx.activity.compose.BackHandler { close() }
            // A host of its own, so the plan keeps its place while one of its pages opens over it.
            com.noop.ui.forge.ForgeOverlayHost {
                StudioPlanView(plan = plan, onClose = close, onStartRoutine = onStartRoutineFromSheet?.let { start ->
                    { routine: JSONObject -> close(); start(routine.optString("id")) }
                }, heartRate = heartRate)
            }
        }
    }
    guided?.let { script ->
        val close = { guided = null; refresh++; onChanged() }
        ForgeOverlayPage(onDismiss = close) {
            StudioGuidedSessionView(script = script, heartRate = heartRate, onFinish = { close() })
        }
    }
}

/** "Your week" on the active card, with the weekly question and the review's smaller week (`StudioYourWeekCard`). */
@Composable
private fun StudioYourWeekForActive(revision: Int, onAct: (String, JSONObject) -> Unit) {
    val context = LocalContext.current
    var week by remember { mutableStateOf<JSONObject?>(null) }
    LaunchedEffect(revision) {
        week = withContext(Dispatchers.IO) { CoreStudio.call(context, "studio.session.yourWeek") }
    }
    val w = week ?: return
    AnimatedVisibility(visible = true, enter = fadeIn(), exit = fadeOut()) {
        StudioYourWeekCard(
            week = w,
            onAnswer = { answer -> onAct("studio.entry.weekAnswer", JSONObject().put("answer", answer)) },
            onTakeAnswer = { offer -> onAct("studio.entry.take", JSONObject().put("offer", offer).put("thenCloseWeek", true)) },
            onKeepAnswer = { offer -> onAct("studio.entry.keep", JSONObject().put("offer", offer).put("thenCloseWeek", true)) },
            onTakeSmaller = { onAct("studio.entry.weekClose", JSONObject().put("take", true)) },
            onClose = { onAct("studio.entry.weekClose", JSONObject().put("take", false)) })
    }
}

/**
 * The Studio's drafts under "Your plans" (iOS `ForgeTrainingFlagship`): a symbol (sparkles for a coach or imported
 * plan), the plan's title and where it came from; a tap opens `StudioDraftReview`.
 */
@Composable
fun StudioDraftRows(revision: Int, onAsk: ((String) -> Unit)?, onChanged: () -> Unit) {
    val context = LocalContext.current
    var drafts by remember { mutableStateOf<List<JSONObject>>(emptyList()) }
    var open by remember { mutableStateOf<JSONObject?>(null) }
    var local by remember { mutableIntStateOf(0) }
    LaunchedEffect(revision, local) {
        drafts = withContext(Dispatchers.IO) {
            CoreStudio.call(context, "studio.entry.drafts")?.optJSONArray("drafts").objects()
        }
    }
    val accent = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
    for (draft in drafts) {
        ForgeCard(Modifier.fillMaxWidth(), contentPadding = 0.dp) {
            Row(Modifier.fillMaxWidth().clickable(role = Role.Button) { open = draft.optJSONObject("plan") }
                .padding(horizontal = 16.dp).heightIn(min = 56.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Box(Modifier.size(32.dp).clip(RoundedCornerShape(8.dp)).background(accent.copy(alpha = 0.16f)),
                    contentAlignment = Alignment.Center) {
                    Icon(studioSymbol(draft.str("symbol")), null, tint = accent, modifier = Modifier.size(18.dp))
                }
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(draft.optString("title"), color = Forge.colors.text, style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold))
                    Text(draft.optString("line"), color = Forge.colors.textSecondary, style = Forge.type.caption)
                }
                Icon(studioSymbol("chevron.right"), null, tint = Forge.colors.textTertiary, modifier = Modifier.size(16.dp))
            }
        }
    }
    open?.let { plan ->
        val close = { open = null; local++; onChanged() }
        ForgeOverlayPage(onDismiss = close) {
            androidx.activity.compose.BackHandler { close() }
            StudioDraftReview(plan = plan, onClose = close, onChanged = { local++; onChanged() }, onAsk = onAsk)
        }
    }
}

/** The coach's two Studio requests, worded as iOS hands them to the coach (`ForgeTrainingFlagship.openPicked`). */
object StudioCoachTexts {
    fun build(): String = StudioText.t(
        "Let us build a new training plan in the Training Studio together. Look at my data first and only ask me what you cannot find there.")

    fun import(text: String): String = StudioText.t("Import this training plan into the Training Studio as a draft:") + "\n\n" + text
}
