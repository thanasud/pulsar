package com.noop.ui.forge

import android.content.Context
import android.text.format.DateFormat
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.RadioButtonUnchecked
import androidx.compose.material.icons.rounded.SentimentDissatisfied
import androidx.compose.material.icons.rounded.SentimentNeutral
import androidx.compose.material.icons.rounded.SentimentSatisfied
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.WbSunny
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.noop.R
import com.noop.core.CoreRead
import com.noop.notif.JournalReminder
import com.noop.ui.AppViewModel
import com.noop.ui.NoopPrefs
import com.noop.ui.loadJournalCatalogItems
import com.noop.ui.resolveJournalItems
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.Date
import kotlin.math.roundToInt
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// "Last night" as a sheet on the first open after waking, once per night (iOS `ForgeMorningSheet`): the night's span,
// how the wearer slept in three steps, and the journal questions they chose for the morning, answered in place.
//
// Everything it stores is journal data on the evening the night began, through the core. No new table. The sheet does not
// open when the night is missing, older than [ForgeMorningSheet.FRESH_HOURS], already shown, or when the wearer turned it
// off (Settings, next to the journal reminder). Analysis migration required: no.

/**
 * "Last night" over the journal's morning sheet (`JournalMorningSheet`), as iOS's `ForgeLastNightHeader`: the night's
 * span and how the wearer slept in three steps. The morning has one sheet (merge of main into 13.1, 2026-12-07); the
 * questions the 13.1 sheet asked are the journal page's own. The rating is the one Today's morning card and the journal
 * page ask for as well (`SleepRating` in the core), written on the tap, so an answer given in one place stands in all.
 */
object ForgeMorningSheet {
    /** A night that ended longer ago than this is no longer "last night". */
    const val FRESH_HOURS = 14.0

    /** A night as the header shows it; times in epoch seconds. */
    data class Night(val start: Long, val end: Long, val asleepMinutes: Double) {
        val id: Long get() = end
    }

    /** The night to show now, or null. Pure over its inputs so the gate can be tested. */
    fun fresh(latest: Night?, now: Long, zone: ZoneId = ZoneId.systemDefault()): Night? {
        if (latest == null || latest.asleepMinutes <= 0) return null
        val age = now - latest.end
        if (age < 0 || age > FRESH_HOURS * 3_600) return null
        val endDay = Instant.ofEpochSecond(latest.end).atZone(zone).toLocalDate()
        if (endDay != Instant.ofEpochSecond(now).atZone(zone).toLocalDate()) return null
        return latest
    }

    /** The local day a night ended on (`yyyy-MM-dd`), the day the rating is asked for. */
    fun dayOf(night: Night, zone: ZoneId = ZoneId.systemDefault()): String =
        Instant.ofEpochSecond(night.end).atZone(zone).toLocalDate().toString()

    /** The newest night the core knows of, with its minutes asleep as the Today timeline counts them. */
    internal fun latestNight(now: Long): Night? {
        val n = CoreRead.nights(now - 3 * 86_400L, now).maxByOrNull { it.endTs } ?: return null
        val m = n.minutes
        val awake = m?.get("wake") ?: 0.0
        val staged = (m?.get("deep") ?: 0.0) + (m?.get("rem") ?: 0.0) + (m?.get("light") ?: 0.0)
        val asleep = if (staged > 0) staged else (n.endTs - n.startTs) / 60.0 - awake
        return Night(n.startTs, n.endTs, asleep)
    }
}

/** The night's span and the sleep rating, at the top of the journal's morning sheet. Nothing when no fresh night. */
@Composable
fun ForgeLastNightHeader(onShown: () -> Unit = {}, onSaved: suspend () -> Unit = {}) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var night by remember { mutableStateOf<ForgeMorningSheet.Night?>(null) }
    var rating by remember { mutableStateOf<Int?>(null) }
    // The last tap was not stored: the choice went back to what is stored, and the card says so (iOS, decision 7).
    var saveFailed by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        val now = System.currentTimeMillis() / 1000L
        val found = withContext(Dispatchers.IO) {
            runCatching { CoreRead.open(context); ForgeMorningSheet.fresh(ForgeMorningSheet.latestNight(now), now) }.getOrNull()
        }
        if (found != null) {
            val day = ForgeMorningSheet.dayOf(found)
            rating = withContext(Dispatchers.IO) { com.noop.core.CoreJournal.sleepRating(context, day) }
            onShown()
        }
        night = found
    }
    val shown = night ?: return
    val day = ForgeMorningSheet.dayOf(shown)
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
        MorningSpan(shown)
        MorningRatingCard(rating, saveFailed) { picked ->
            val previous = rating
            val value = if (rating == picked) null else picked
            rating = value
            saveFailed = false
            scope.launch {
                val stored = withContext(Dispatchers.IO) { com.noop.core.CoreJournal.saveSleepRating(context, day, value) }
                if (stored) {
                    // The answer is kept on the evening the night began.
                    if (value != null) JournalReminder.noteLogged(context, LocalDate.parse(day).minusDays(1).toString())
                    com.noop.core.CoreShadow.noteDataChanged()
                    onSaved()
                } else if (rating == value) {
                    rating = previous
                    saveFailed = true
                }
            }
        }
    }
}

/** Fell asleep, slept for, woke: the night in one line over a bar from night to morning. */
@Composable
private fun MorningSpan(night: ForgeMorningSheet.Night) {
    val colors = Forge.colors
    val context = LocalContext.current
    val amber = ForgeTokens.StrandPalette.metricAmber.resolve()
    fun clock(ts: Long) = DateFormat.getTimeFormat(context).format(Date(ts * 1000L))
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Icon(Icons.Rounded.Bedtime, contentDescription = null, tint = colors.sleepLight, modifier = Modifier.size(16.dp))
                    Text(clock(night.start), style = Forge.type.headline, color = colors.sleepLight)
                }
                Text(forgeDurationWords(night.asleepMinutes.roundToInt()), style = Forge.type.title2, color = colors.text)
                Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.End)) {
                    Text(clock(night.end), style = Forge.type.headline, color = amber)
                    Icon(Icons.Rounded.WbSunny, contentDescription = null, tint = amber, modifier = Modifier.size(16.dp))
                }
            }
            Box(Modifier.fillMaxWidth().height(6.dp).clip(RoundedCornerShape(50))
                    .background(Brush.horizontalGradient(listOf(colors.sleepLight, amber))))
        }
    }
}

@Composable
private fun MorningRatingCard(rating: Int?, saveFailed: Boolean, onPick: (Int) -> Unit) {
    val colors = Forge.colors
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
            Text(stringResource(R.string.forge_morning_how_slept), style = Forge.type.headline, color = colors.text)
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                MorningRatingButton(1, stringResource(R.string.forge_morning_poorly), Icons.Rounded.SentimentDissatisfied,
                                    ForgeTokens.StrandPalette.metricAmber.resolve(), rating == 1, onPick, Modifier.weight(1f))
                MorningRatingButton(2, stringResource(R.string.forge_morning_okay), Icons.Rounded.SentimentNeutral,
                                    colors.sleepLight, rating == 2, onPick, Modifier.weight(1f))
                MorningRatingButton(3, stringResource(R.string.forge_morning_rested), Icons.Rounded.SentimentSatisfied,
                                    ForgeTokens.StrandPalette.statusPositive.resolve(), rating == 3, onPick, Modifier.weight(1f))
            }
            if (saveFailed) {
                Text(stringResource(R.string.forge_b_rating_not_saved), style = Forge.type.footnote,
                     color = ForgeTokens.Color.systemRed.resolve())
            }
        }
    }
}

@Composable
private fun MorningRatingButton(value: Int, label: String, icon: ImageVector, tint: Color, on: Boolean,
                                onPick: (Int) -> Unit, modifier: Modifier) {
    val shape = RoundedCornerShape(ForgeMetrics.space3)
    Column(modifier.heightIn(min = 96.dp).clip(shape).background(tint.copy(alpha = if (on) 0.28f else 0.08f))
               .border(1.5.dp, tint.copy(alpha = if (on) 0.8f else 0f), shape)
               .clickable(role = Role.RadioButton) { onPick(value) }
               .semantics { selected = on },
           horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(30.dp))
        Text(label, style = Forge.type.subhead.copy(fontWeight = FontWeight.Medium), color = Forge.colors.text,
             modifier = Modifier.padding(top = 8.dp))
    }
}
