package com.noop.ui.forge.studio

import com.noop.ui.forge.spokenChart
import com.noop.ui.forge.ForgeDisplaySize
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.core.CoreStudio
import com.noop.core.CoreStudio.int
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.str
import com.noop.core.StudioText
import com.noop.ui.forge.Forge
import com.noop.ui.forge.ForgeCard
import com.noop.ui.forge.ForgeTokens
import com.noop.ui.forge.resolve
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject

/*
 * Fork (DX23876), Training Studio on Android: iOS `StudioAuditView.swift` and `StudioAthleteProfileView.swift`. Their
 * numbers, findings and words come from the core (`studio.plan.audit`, `studio.plan.profile` in `CoreStudioPlan`, rules
 * in the shared `StudioPlanLogic.swift`); see docs/fork/android/studio-parity/plan.md.
 */

/** iOS `ForgeOpacity.band`: the soft band of a target range. */
private const val BAND_OPACITY = 0.24f

/**
 * The plan audit (ui-brief.md §6): the plan seen the way a coach checks it, in plain sections, each with one small chart
 * and the findings that belong to it. Effort mix per week against the easy-share floor, hard sets per muscle region, the
 * load ramp, the spacing of hard days and how well each goal is served. Repaired findings say what was changed; the
 * rest are notes, never alarms. [audit] is the shared `StudioAudit` Codable; [experience] the level it judged with.
 */
@Composable
fun StudioAuditView(plan: JSONObject, audit: JSONObject, experience: String? = null, onClose: () -> Unit = {}) {
    val context = LocalContext.current
    val density = LocalDensity.current
    var week by remember { mutableIntStateOf(0) }
    var model by remember { mutableStateOf<JSONObject?>(null) }
    var photoGone by remember { mutableStateOf(false) }
    LaunchedEffect(plan, audit, experience, week) {
        val args = JSONObject().put("plan", plan).put("audit", audit).put("week", week)
        experience?.let { args.put("experience", it) }
        model = withContext(Dispatchers.IO) { CoreStudio.call(context, "studio.plan.audit", args) }
    }
    val m = model
    StudioPhotoPage(title = m?.optString("title") ?: "", photoGone = photoGone, onClose = onClose) {
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
            StudioPhotoHeader(photo = m?.optString("photo") ?: "goalPhoto_fitness", title = m?.optString("title") ?: "",
                eyebrow = m?.str("eyebrow"), height = 300.dp,
                modifier = Modifier.onGloballyPositioned { photoGone = it.boundsInWindow().bottom < with(density) { 100.dp.toPx() } })
            if (m != null) {
                Column(Modifier.padding(16.dp).padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(28.dp)) {
                    WeekPicker(m.optInt("week"), m.optInt("totalWeeks"), m.str("phase")) { week = it }
                    val effort = m.optJSONObject("effort") ?: JSONObject()
                    AuditSection(StudioText.t("How hard the minutes are"), effort) { EffortMix(effort) }
                    val hard = m.optJSONObject("hardSets") ?: JSONObject()
                    AuditSection(StudioText.t("Hard sets per body region"), hard) { HardSets(hard) }
                    val ramp = m.optJSONObject("ramp") ?: JSONObject()
                    AuditSection(StudioText.t("How the load builds"), ramp) { LoadRamp(ramp, m.optInt("week")) }
                    val spacing = m.optJSONObject("spacing") ?: JSONObject()
                    AuditSection(StudioText.t("Time between hard days"), spacing) { Spacing(spacing) }
                    val coverage = m.optJSONObject("coverage") ?: JSONObject()
                    AuditSection(StudioText.t("How the plan serves your goals"), coverage) { Coverage(coverage) }
                    // Findings no section above holds (repairs of exercises, equipment, limits).
                    val others = m.optJSONArray("others").objects()
                    if (others.isNotEmpty()) {
                        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            Text(StudioText.t("Adjusted for you"), style = Forge.type.title2, color = Forge.colors.text)
                            for (f in others) FindingRow(f)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun WeekPicker(week: Int, total: Int, phase: String?, onWeek: (Int) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Chevron("chevron.left", StudioText.t("Previous week"), enabled = week > 0) { onWeek(maxOf(0, week - 1)) }
        Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(StudioText.t("Week %lld of %lld", week + 1, total), maxLines = 1, style = Forge.type.headline,
                color = Forge.colors.text)
            phase?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textSecondary) }
        }
        Chevron("chevron.right", StudioText.t("Next week"), enabled = week < total - 1) { onWeek(minOf(total - 1, week + 1)) }
    }
}

@Composable
private fun Chevron(symbol: String, label: String, enabled: Boolean, onClick: () -> Unit) {
    Box(Modifier.size(44.dp).clip(CircleShape).clickable(enabled = enabled, onClick = onClick)
        .semantics { role = Role.Button; if (!enabled) disabled() }, contentAlignment = Alignment.Center) {
        Icon(studioSymbol(symbol), label, tint = if (enabled) Forge.colors.text else Forge.colors.textTertiary)
    }
}

/** A section: its title, its chart, then the findings that belong to it for the chosen week. */
@Composable
private fun AuditSection(title: String, part: JSONObject, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(title, style = Forge.type.title2, color = Forge.colors.text)
        content()
        for (f in part.optJSONArray("findings").objects()) FindingRow(f)
    }
}

@Composable
private fun FindingRow(finding: JSONObject) {
    val repaired = finding.optBoolean("repaired")
    Row(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Icon(studioSymbol(if (repaired) "wrench.adjustable.fill" else "info.circle"), null,
            tint = if (repaired) ForgeTokens.StrandPalette.forgeTrainingAccent.resolve() else Forge.colors.textSecondary,
            modifier = Modifier.width(20.dp).size(18.dp))
        Text(finding.optString("sentence"), style = Forge.type.body, color = Forge.colors.text)
    }
}

/** The week's minutes by effort as one bar, easy in Charge green, harder in Effort orange, with the easy floor marked. */
@Composable
private fun EffortMix(effort: JSONObject) {
    val total = maxOf(effort.optInt("total"), 1)
    val floor = effort.optDouble("floor", 0.0).toFloat()
    val line = StudioText.t("%lld %% easy · aim at least %lld %%", effort.optInt("easyPercent"), effort.optInt("floorPercent"))
    ForgeCard(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, contentPadding = 16.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            BoxWithConstraints(Modifier.fillMaxWidth().height(30.dp).clearAndSetSemantics {}) {
                val w = maxWidth
                Row(Modifier.clip(RoundedCornerShape(6.dp)), horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                    for (part in effort.optJSONArray("parts").objects()) {
                        // Easy minutes in Charge green, the harder ones in Effort orange that darkens with the effort,
                        // so the share the line below names is the green part.
                        val colour = if (part.optBoolean("easy"))
                            Forge.colors.charge.copy(alpha = if (part.optBoolean("recovery")) 0.55f else 0.85f)
                        else Forge.colors.effort.copy(alpha = (0.45 + 0.55 * part.optDouble("height", 0.0)).toFloat())
                        Box(Modifier.width(w * (part.optInt("minutes").toFloat() / total)).height(30.dp).background(colour))
                    }
                }
                Box(Modifier.offset(x = w * floor - 1.dp).width(2.dp).height(30.dp).background(Forge.colors.text))
            }
            Text(line, style = Forge.type.caption, color = Forge.colors.textSecondary)
        }
    }
}

/** Hard sets per region: the target range as a soft band, the week's hard sets as the bar over it. */
@Composable
private fun HardSets(hard: JSONObject) {
    val rows = hard.optJSONArray("rows").objects()
    val top = hard.optDouble("top", 1.0).coerceAtLeast(1.0).toFloat()
    val tint = studioTint(hard.str("tint"))
    ForgeCard(Modifier.fillMaxWidth(), contentPadding = 16.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (rows.isEmpty()) {
                Text(StudioText.t("No strength work this week."), style = Forge.type.body, color = Forge.colors.textSecondary)
            }
            for (row in rows) {
                val low = row.optInt("low")
                val high = row.optInt("high")
                val aim = StudioText.t("Aim %lld to %lld", low, high)
                Row(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Text(row.optString("name"), style = Forge.type.body, color = Forge.colors.text, modifier = Modifier.width(96.dp))
                    BoxWithConstraints(Modifier.weight(1f).height(10.dp).semantics { stateDescription = aim }) {
                        val w = maxWidth
                        Box(Modifier.fillMaxSize().background(studioFill(), CircleShape))
                        Box(Modifier.offset(x = w * (low / top)).width(maxOf(w * ((high - low) / top), 4.dp)).height(10.dp)
                            .background(tint.copy(alpha = BAND_OPACITY), CircleShape))
                        Box(Modifier.width(maxOf(w * (row.optDouble("count", 0.0).toFloat() / top), 4.dp)).height(10.dp)
                            .background(Brush.horizontalGradient(listOf(tint.copy(alpha = 0.75f), tint)), CircleShape))
                    }
                    Text(row.optString("countText"), color = Forge.colors.text, textAlign = TextAlign.End,
                        style = Forge.type.bodyNumber.copy(fontWeight = FontWeight.SemiBold), modifier = Modifier.width(28.dp))
                }
            }
            if (rows.isNotEmpty()) {
                Text(StudioText.t("The shaded part is the range to aim for at your level."), style = Forge.type.caption,
                    color = Forge.colors.textSecondary)
            }
        }
    }
}

/** Planned load per week as bars, the chosen week full, lighter weeks paler; weeks counted from one, every third named. */
@Composable
private fun LoadRamp(ramp: JSONObject, week: Int) {
    val loads = (0 until (ramp.optJSONArray("loads")?.length() ?: 0)).map { ramp.optJSONArray("loads")!!.optDouble(it, 0.0) }
    val lighter = (0 until (ramp.optJSONArray("lighter")?.length() ?: 0)).map { ramp.optJSONArray("lighter")!!.optBoolean(it) }
    val effort = Forge.colors.effort
    val label = StudioText.t("Planned load per week")
    ForgeCard(Modifier.fillMaxWidth(), contentPadding = 16.dp) {
        BoxWithConstraints(Modifier.fillMaxWidth().height(120.dp).spokenChart(label, loads)) {
            val n = maxOf(loads.size, 1)
            val slot: Dp = maxWidth / n
            val top = maxOf(loads.maxOrNull() ?: 0.0, 1.0)
            Canvas(Modifier.fillMaxWidth().height(100.dp)) {
                val s = size.width / n
                loads.forEachIndexed { i, load ->
                    val h = (load / top).toFloat() * size.height
                    val colour = if (i == week) effort else effort.copy(alpha = if (lighter.getOrNull(i) == true) 0.18f else 0.4f)
                    drawRoundRect(colour, Offset(i * s + s * 0.15f, size.height - h), Size(s * 0.7f, h),
                        CornerRadius(3.dp.toPx()))
                }
            }
            // Weeks count from one, as the board and the season band count them.
            for (i in loads.indices) {
                if (i % 3 != 0) continue
                Text(StudioText.t("%lld", i + 1), style = Forge.type.caption.copy(fontSize = ForgeDisplaySize.caption2), color = Forge.colors.textSecondary,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.offset(x = slot * i, y = 104.dp).width(slot))
            }
        }
    }
}

/** Hours between one hard session and the next, the short gaps in Effort orange. */
@Composable
private fun Spacing(spacing: JSONObject) {
    val gaps = spacing.optJSONArray("gaps").objects()
    ForgeCard(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, contentPadding = 16.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (gaps.isEmpty()) {
                Text(StudioText.t("At most one hard session this week."), style = Forge.type.body, color = Forge.colors.textSecondary)
            } else {
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    for (gap in gaps) {
                        Text(StudioText.t("%lld h", gap.optInt("hours")), modifier = Modifier.weight(1f),
                            textAlign = TextAlign.Center,
                            color = if (gap.optBoolean("short")) Forge.colors.effort else Forge.colors.text,
                            style = Forge.type.bodyNumber.copy(fontSize = ForgeDisplaySize.stat, fontWeight = FontWeight.SemiBold))
                    }
                }
                Text(StudioText.t("Hours between one hard session and the next"), style = Forge.type.caption,
                    color = Forge.colors.textSecondary)
            }
        }
    }
}

/** Each goal with its symbol, its coverage word and a meter of the share of its need the plan covers. */
@Composable
private fun Coverage(coverage: JSONObject) {
    ForgeCard(Modifier.fillMaxWidth(), contentPadding = 16.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            for (row in coverage.optJSONArray("rows").objects()) {
                val tint = studioTint(row.str("tint"))
                Row(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Icon(studioSymbol(row.optString("symbol")), null, tint = tint, modifier = Modifier.width(22.dp).size(20.dp))
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Row {
                            Text(row.optString("title"), color = Forge.colors.text,
                                style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), modifier = Modifier.weight(1f))
                            Text(row.optString("word"), style = Forge.type.caption, color = Forge.colors.textSecondary)
                        }
                        StudioMeterBar(row.optDouble("share", 0.0), tint)
                    }
                }
            }
        }
    }
}

/**
 * "What your training shows about you" (ui-brief.md §6): the athlete model in words. Strength, endurance, recovery and
 * habits, each value with its range and where it comes from (measured, yours, or typical values while there is too
 * little of your own). Simple mode keeps the words and the ranges; Detailed adds the basis line under every value.
 * [profile] is the shared `AthleteProfile` Codable.
 */
@Composable
fun StudioAthleteProfileView(profile: JSONObject, detailed: Boolean, setup: JSONObject? = null, onThreshold: () -> Unit = {},
                             onClose: () -> Unit = {}) {
    val context = LocalContext.current
    val density = LocalDensity.current
    var model by remember { mutableStateOf<JSONObject?>(null) }
    var photoGone by remember { mutableStateOf(false) }
    LaunchedEffect(profile, detailed) {
        model = withContext(Dispatchers.IO) {
            CoreStudio.call(context, "studio.plan.profile", JSONObject().put("profile", profile).put("detailed", detailed))
        }
    }
    val title = StudioText.t("What your training shows")
    val m = model
    StudioPhotoPage(title = title, photoGone = photoGone, onClose = onClose) {
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
            StudioPhotoHeader(photo = "goalPhoto_daily", title = title, height = 280.dp,
                modifier = Modifier.onGloballyPositioned { photoGone = it.boundsInWindow().bottom < with(density) { 100.dp.toPx() } })
            if (m != null) {
                Column(Modifier.padding(16.dp).padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(28.dp)) {
                    val story = m.optJSONArray("story").objects()
                    if (story.isNotEmpty()) StoryCard(story)
                    // The plan's setup names what the wearer typed; without a plan there is nothing to offer for.
                    if (setup != null) LearnedThresholdsView(setup, missing = detailed, onChanged = onThreshold)
                    if (m.optBoolean("showsStrength")) {
                        ProfileSection(StudioText.t("Strength"), "goalPhoto_strength", "dumbbell.fill", studioTint(m.str("strengthTint"))) {
                            for (lift in m.optJSONArray("lifts").objects()) ValueRow(lift.optString("title"), lift)
                            m.optJSONObject("gain")?.let { ValueRow(StudioText.t("Gain per week"), it) }
                        }
                    }
                    if (m.optBoolean("showsEndurance")) {
                        ProfileSection(StudioText.t("Endurance"), "trainingPlanRun", "figure.run", studioTint(m.str("runningTint"))) {
                            m.optJSONObject("easyPace")?.let {
                                ValueRow(StudioText.t("Easy pace"), it, StudioText.t("slower than this stays easy"))
                            }
                            m.optJSONObject("thresholdPace")?.let {
                                ValueRow(StudioText.t("Threshold pace"), it, StudioText.t("about what you can hold for half an hour"))
                            }
                            m.optJSONObject("cyclingPower")?.let {
                                ValueRow(StudioText.t("Cycling power"), it,
                                    StudioText.t("Your own value: about what you can hold on the bike for half an hour"))
                            }
                            m.optJSONObject("swimPace")?.let {
                                ValueRow(StudioText.t("Swim threshold pace"), it, StudioText.t("Your own value, from your swim test"))
                            }
                            m.optJSONObject("maxHeartRate")?.let { ValueRow(StudioText.t("Highest pulse"), it) }
                            m.optJSONObject("restingHeartRate")?.let { ValueRow(StudioText.t("Resting pulse"), it) }
                        }
                    }
                    if (m.optBoolean("showsRecovery")) {
                        ProfileSection(StudioText.t("Recovery"), "goalPhoto_sleep", "leaf.fill", Forge.colors.charge) {
                            for (row in m.optJSONArray("recovery").objects()) {
                                ValueRow(row.optString("title"), row, StudioText.t("until your Charge is back to usual"))
                            }
                        }
                    }
                    if (m.optBoolean("showsHabits")) {
                        ProfileSection(StudioText.t("Habits"), "goalPhoto_habits", "calendar", Forge.colors.rest) {
                            m.str("reliableDays")?.let { days ->
                                Column(Modifier.padding(vertical = 6.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    Text(StudioText.t("Days you train most reliably"), color = Forge.colors.text,
                                        style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold))
                                    Text(days, style = Forge.type.body, color = Forge.colors.textSecondary)
                                }
                            }
                            m.optJSONObject("durationKept")?.let { ValueRow(StudioText.t("Share of a session you usually do"), it) }
                        }
                    }
                    if (m.optBoolean("empty")) {
                        EmptyProfile(studioTint(m.str("strengthTint")), studioTint(m.str("runningTint")))
                    } else {
                        Text(StudioText.t("Values marked typical come from people like you until your own sessions show more. Each new session moves them toward yours."),
                            style = Forge.type.caption, color = Forge.colors.textSecondary)
                    }
                }
            }
        }
    }
}

/** What the numbers below say, in up to three sentences (round-2 plan B.4.7): the page's one lead, read first. */
@Composable
private fun StoryCard(story: List<JSONObject>) {
    ForgeCard(Modifier.fillMaxWidth(), contentPadding = 16.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            for (s in story) {
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    StudioDeepSymbol(s.optString("symbol"), studioTint(s.str("tint")), size = 36.dp)
                    Text(s.optString("text"), color = Forge.colors.text,
                        style = Forge.type.title2.copy(fontSize = ForgeDisplaySize.stat, fontWeight = FontWeight.SemiBold))
                }
            }
        }
    }
}

/** Nothing measured yet: what the page will show and what fills it, instead of an empty page. */
@Composable
private fun EmptyProfile(strength: androidx.compose.ui.graphics.Color, running: androidx.compose.ui.graphics.Color) {
    ForgeCard(Modifier.fillMaxWidth(), contentPadding = 16.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Row(Modifier.clearAndSetSemantics {}, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                StudioDeepSymbol("dumbbell.fill", strength, size = 48.dp)
                StudioDeepSymbol("figure.run", running, size = 48.dp)
                StudioDeepSymbol("leaf.fill", Forge.colors.charge, size = 48.dp)
                StudioDeepSymbol("calendar", Forge.colors.rest, size = 48.dp)
            }
            Text(StudioText.t("This fills in as you train"), style = Forge.type.headline, color = Forge.colors.text)
            Text(StudioText.t("After a few logged runs and strength sessions, this page shows your paces, your strength, how long you take to recover and the days you really train. The plan uses each of them as soon as it is known."),
                style = Forge.type.body, color = Forge.colors.textSecondary)
        }
    }
}

/**
 * One part of the profile: its photo with the title on it, the values in a card joined to its foot (design round
 * 2026-12-11, "big photos, bold"; the symbol stands in the photo's corner).
 */
@Composable
private fun ProfileSection(title: String, photo: String, symbol: String, tint: androidx.compose.ui.graphics.Color,
                           content: @Composable () -> Unit) {
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(studioCardRadius))) {
        Box {
            StudioPhotoHeader(photo = photo, title = title, height = 120.dp)
            StudioDeepSymbol(symbol, tint, Modifier.align(Alignment.TopEnd).padding(12.dp), size = 34.dp)
        }
        Column(Modifier.fillMaxWidth().background(Forge.colors.surface).padding(horizontal = 16.dp, vertical = 8.dp)) {
            content()
        }
    }
}

/** A value with its title, an optional note and, in detailed mode or for a typical value, where it comes from. */
@Composable
private fun ValueRow(title: String, value: JSONObject, note: String? = null) {
    Column(Modifier.fillMaxWidth().padding(vertical = 8.dp).semantics(mergeDescendants = true) {},
        verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Row(verticalAlignment = Alignment.Bottom) {
            Text(title, color = Forge.colors.text, style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold),
                modifier = Modifier.weight(1f))
            Spacer(Modifier.width(8.dp))
            Text(value.optString("value"), color = Forge.colors.text,
                style = Forge.type.bodyNumber.copy(fontSize = ForgeDisplaySize.stat, fontWeight = FontWeight.Bold))
        }
        note?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textSecondary) }
        value.str("basis")?.let {
            Text(it, style = Forge.type.caption.copy(fontSize = ForgeDisplaySize.caption2),
                color = if (value.optBoolean("typical")) Forge.colors.textTertiary else Forge.colors.textSecondary)
        }
    }
}
