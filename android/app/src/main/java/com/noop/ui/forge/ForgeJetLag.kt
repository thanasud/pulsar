package com.noop.ui.forge

import android.text.format.DateFormat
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
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Flight
import androidx.compose.material.icons.rounded.Hotel
import androidx.compose.material.icons.rounded.LocalCafe
import androidx.compose.material.icons.rounded.NotificationsOff
import androidx.compose.material.icons.rounded.WbSunny
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.R
import com.noop.core.CoreJetLag
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.util.Locale

/*
 * Fork (DX23876), Forge wave 2: the jet-lag plan, as iOS's `ForgeJetLag.swift`. Today's card while a plan day falls on
 * today (the core asks the conversation ledger), the plan page with its days, and the form for a trip entered ahead.
 * The detection, the plan and the ledger's questions are the core's (`CoreJetLag`); only the phone's own UTC offset is
 * read: no location, no network. Analysis migration required: no.
 */

/** "3 hours ahead", "5 h 30 min behind": the shift from home, east ahead. */
@Composable
internal fun jetLagShift(minutes: Int): String {
    val hours = kotlin.math.abs(minutes) / 60
    val rest = kotlin.math.abs(minutes) % 60
    return when {
        minutes >= 0 && rest == 0 -> pluralStringResource(R.plurals.w2_jetlag_hours_ahead, hours, hours)
        minutes >= 0 -> stringResource(R.string.w2_jetlag_hm_ahead, hours, rest)
        rest == 0 -> pluralStringResource(R.plurals.w2_jetlag_hours_behind, hours, hours)
        else -> stringResource(R.string.w2_jetlag_hm_behind, hours, rest)
    }
}

/** A clock time from minutes after midnight, in the wearer's clock format. */
@Composable
private fun rememberJetLagClock(): (Int) -> String {
    val format = rememberClockFormatter()
    return remember(format) { { m: Int -> val w = ((m % 1440) + 1440) % 1440; LocalTime.of(w / 60, w % 60).format(format) } }
}

/** "Fri, 18 Dec" in the device's language. */
@Composable
private fun rememberJetLagDay(): (String) -> String {
    val locale = Locale.getDefault()
    return remember(locale) {
        val format = DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(locale, "EEEdMMM"), locale)
        val f: (String) -> String = { day -> runCatching { LocalDate.parse(day).format(format) }.getOrDefault(day) }
        f
    }
}

private fun String.capitalizedFirst(): String = replaceFirstChar { if (it.isLowerCase()) it.titlecase() else it.toString() }

// MARK: - Today's card

/**
 * Today's card (iOS `ForgeJetLagCard`): the shift, today's step, the way to the plan and "Not for this trip". It looks
 * at the phone's zone first, so the first open after landing already shows it.
 */
@Composable
internal fun ForgeJetLagCard(onOpen: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val colors = Forge.colors
    val clock = rememberJetLagClock()
    val revision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    var declined by remember { mutableStateOf(false) }
    var card by remember { mutableStateOf<CoreJetLag.Card?>(null) }
    LaunchedEffect(revision) {
        card = withContext(Dispatchers.IO) {
            runCatching {
                CoreJetLag.observe(context, background = false)
                CoreJetLag.card(context)
            }.getOrNull()
        }
    }
    val c = card ?: return
    if (declined) return
    ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius) {
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.Flight, contentDescription = null, tint = colors.rest, modifier = Modifier.size(16.dp))
                Spacer(Modifier.width(ForgeMetrics.space2))
                Text(stringResource(R.string.w2_jetlag_title), style = Forge.type.headline, color = colors.text)
            }
            Text(stringResource(R.string.w2_jetlag_card_day, c.day.index, c.plan.days.size, jetLagShift(c.plan.shiftMinutes)),
                 style = Forge.type.subhead, color = colors.text)
            Text(stringResource(R.string.w2_jetlag_card_today, clock(c.day.lightStartMinute), clock(c.day.lightEndMinute),
                                clock(c.day.dimStartMinute), clock(c.day.dimEndMinute), clock(c.day.bedMinute)),
                 style = Forge.type.subhead, color = colors.textSecondary)
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.w2_jetlag_see_plan), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
                     color = colors.accent,
                     modifier = Modifier.heightIn(min = ForgeMetrics.minHitTarget)
                         .clickable(role = Role.Button) {
                             scope.launch(Dispatchers.IO) { CoreJetLag.opened(context) }
                             onOpen()
                         }
                         .wrapContentHeight(Alignment.CenterVertically))
                Spacer(Modifier.weight(1f))
                val hint = stringResource(R.string.w2_jetlag_not_this_trip_hint)
                Text(stringResource(R.string.w2_jetlag_not_this_trip), style = Forge.type.subhead, color = colors.textSecondary,
                     modifier = Modifier.heightIn(min = ForgeMetrics.minHitTarget)
                         .clickable(role = Role.Button, onClickLabel = hint) {
                             declined = true
                             scope.launch(Dispatchers.IO) { CoreJetLag.decline(context) }
                         }
                         .padding(horizontal = ForgeMetrics.space2)
                         .wrapContentHeight(Alignment.CenterVertically))
            }
        }
    }
}

/** The plan page over the current screen while [open], as the other Forge pages open (`ForgeOverlayPage`). */
@Composable
internal fun ForgeJetLagOverlay(open: Boolean, onClose: () -> Unit) {
    if (!open) return
    ForgeOverlayPage(onDismiss = onClose) {
        ForgeSceneBackdrop(ForgeBackdrop.Sky) {
            androidx.activity.compose.BackHandler { onClose() }
            ForgeJetLagPage(onBack = onClose)
        }
    }
}

// MARK: - The page

/**
 * The plan page (iOS `ForgeJetLagView`): the shift, what it rests on, each day's light, dim hours, bed and wake and
 * last coffee, and the trip's actions. Without a trip, the way to enter one ahead.
 */
@Composable
internal fun ForgeJetLagPage(onBack: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var reload by remember { mutableIntStateOf(0) }
    var loaded by remember { mutableStateOf(false) }
    var page by remember { mutableStateOf<CoreJetLag.Page?>(null) }
    var entering by rememberSaveable { mutableStateOf(false) }
    var confirmRemove by remember { mutableStateOf(false) }
    LaunchedEffect(reload) {
        page = withContext(Dispatchers.IO) { runCatching { CoreJetLag.page(context) }.getOrNull() }
        loaded = true
    }
    fun act(block: () -> Unit) {
        scope.launch {
            withContext(Dispatchers.IO) { runCatching { block() } }
            reload++
        }
    }
    SettingsColumn {
        PageTitle(stringResource(R.string.w2_jetlag_title), onBack)
        if (!loaded) {
            Box(Modifier.fillMaxWidth().heightIn(min = 200.dp), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = Forge.colors.rest)
            }
            return@SettingsColumn
        }
        if (entering) {
            JetLagEntryCard(onCancel = { entering = false }) { destination, start ->
                entering = false
                act { CoreJetLag.planTrip(context, destination, start.toString()) }
            }
        }
        val plan = page?.plan
        val trip = page?.trip
        when {
            plan != null && plan.days.isNotEmpty() -> {
                ForgePagePhoto(R.drawable.jet_lag_plan_photo, height = 96.dp)
                JetLagHeadline(plan)
                JetLagBasisCard(plan)
                val today = LocalDate.now().toString()
                plan.days.forEach { JetLagDayCard(it, today) }
                JetLagActions(trip ?: plan.trip, onPlan = { entering = true }, onDecline = { act { CoreJetLag.decline(context) } },
                              onRemove = { confirmRemove = true })
            }
            trip != null -> {
                Column(Modifier.padding(horizontal = 4.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(jetLagShift(page?.shiftMinutes ?: 0).capitalizedFirst(),
                         style = Forge.type.title1.copy(fontFamily = roundedFamily, fontWeight = FontWeight.SemiBold),
                         color = Forge.colors.text)
                    Text(stringResource(R.string.w2_jetlag_no_plan_needed), style = Forge.type.body, color = Forge.colors.textSecondary)
                }
                JetLagActions(trip, onPlan = { entering = true }, onDecline = { act { CoreJetLag.decline(context) } },
                              onRemove = { confirmRemove = true })
            }
            !entering -> JetLagEmpty { entering = true }
        }
    }
    if (confirmRemove) {
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { confirmRemove = false },
            title = { Text(stringResource(R.string.w2_jetlag_remove_confirm)) },
            confirmButton = {
                androidx.compose.material3.TextButton(onClick = {
                    confirmRemove = false
                    act { CoreJetLag.remove(context) }
                }) { Text(stringResource(R.string.w2_jetlag_remove)) }
            },
            dismissButton = {
                androidx.compose.material3.TextButton(onClick = { confirmRemove = false }) {
                    Text(stringResource(R.string.w2_jetlag_cancel))
                }
            },
        )
    }
}

@Composable
private fun JetLagHeadline(plan: CoreJetLag.Plan) {
    val today = LocalDate.now().toString()
    val dayLabel = rememberJetLagDay()
    Column(Modifier.padding(horizontal = 4.dp).semantics(mergeDescendants = true) {},
           verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(jetLagShift(plan.shiftMinutes).capitalizedFirst(),
             style = Forge.type.title1.copy(fontFamily = roundedFamily, fontWeight = FontWeight.SemiBold, fontSize = 30.sp),
             color = Forge.colors.text)
        val current = plan.days.firstOrNull { it.day == today }
        val first = plan.days.first()
        val line = when {
            current != null -> stringResource(R.string.w2_jetlag_day_of, current.index, plan.days.size)
            first.day > today -> stringResource(R.string.w2_jetlag_starts, dayLabel(first.day), plan.days.size)
            else -> stringResource(R.string.w2_jetlag_ended)
        }
        Text(line, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.rest)
    }
}

@Composable
private fun JetLagBasisCard(plan: CoreJetLag.Plan) {
    val clock = rememberJetLagClock()
    ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius) {
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
            Text(stringResource(R.string.w2_jetlag_pace, plan.days.size), style = Forge.type.body, color = Forge.colors.text)
            val basis = if (plan.usual.nights == 0) {
                stringResource(R.string.w2_jetlag_basis_standard, clock(plan.usual.bedMinute), clock(plan.usual.wakeMinute))
            } else {
                stringResource(R.string.w2_jetlag_basis_nights, clock(plan.usual.bedMinute), clock(plan.usual.wakeMinute),
                               plan.usual.nights)
            }
            Text(basis, style = Forge.type.body, color = Forge.colors.text)
            Text(stringResource(R.string.w2_jetlag_guidance), style = Forge.type.caption, color = Forge.colors.textSecondary)
        }
    }
}

@Composable
private fun JetLagDayCard(d: CoreJetLag.Day, today: String) {
    val clock = rememberJetLagClock()
    val dayLabel = rememberJetLagDay()
    ForgeCard(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, radius = ForgeMetrics.groupedRadius) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.w2_jetlag_day, d.index), style = Forge.type.headline, color = Forge.colors.text)
                Spacer(Modifier.width(ForgeMetrics.space2))
                Text(dayLabel(d.day), style = Forge.type.subhead, color = Forge.colors.textSecondary, modifier = Modifier.weight(1f))
                if (d.day == today) ForgeBadgePill(stringResource(R.string.w2_jetlag_today), ForgeBadgeTone.Neutral)
            }
            JetLagStep(Icons.Rounded.WbSunny, stringResource(R.string.w2_jetlag_light, clock(d.lightStartMinute), clock(d.lightEndMinute)))
            JetLagStep(Icons.Rounded.Bedtime, stringResource(R.string.w2_jetlag_dim, clock(d.dimStartMinute), clock(d.dimEndMinute)))
            JetLagStep(Icons.Rounded.Hotel, stringResource(R.string.w2_jetlag_bed, clock(d.bedMinute), clock(d.wakeMinute)))
            d.caffeineCutoffMinute?.let { JetLagStep(Icons.Rounded.LocalCafe, stringResource(R.string.w2_jetlag_coffee, clock(it))) }
        }
    }
}

@Composable
private fun JetLagStep(icon: ImageVector, text: String) {
    Row(verticalAlignment = Alignment.Top) {
        Icon(icon, contentDescription = null, tint = Forge.colors.rest, modifier = Modifier.size(18.dp).padding(top = 1.dp))
        Spacer(Modifier.width(10.dp))
        Text(text, style = Forge.type.body, color = Forge.colors.text, modifier = Modifier.weight(1f))
    }
}

@Composable
private fun JetLagActions(trip: CoreJetLag.Trip, onPlan: () -> Unit, onDecline: () -> Unit, onRemove: () -> Unit) {
    ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius) {
        ActionRow(Icons.Rounded.Flight, stringResource(R.string.w2_jetlag_plan_different), onClick = onPlan)
        if (!trip.declined) {
            RowDivider()
            Row(Modifier.fillMaxWidth().heightIn(min = ForgeMetrics.minHitTarget).clickable(role = Role.Button, onClick = onDecline)
                    .padding(vertical = ForgeMetrics.space2),
                verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.NotificationsOff, contentDescription = null, tint = Forge.colors.accent, modifier = Modifier.size(20.dp))
                Spacer(Modifier.width(ForgeMetrics.space3))
                Column(Modifier.weight(1f)) {
                    Text(stringResource(R.string.w2_jetlag_decline), style = Forge.type.body, color = Forge.colors.accent)
                    Text(stringResource(R.string.w2_jetlag_decline_sub), style = Forge.type.caption, color = Forge.colors.textSecondary)
                }
            }
        }
        RowDivider()
        ActionRow(Icons.Rounded.Delete, stringResource(R.string.w2_jetlag_remove), destructive = true, onClick = onRemove)
    }
}

@Composable
private fun JetLagEmpty(onPlan: () -> Unit) {
    // The page's own picture, the evening a new time zone asks the body to sleep in. Decorative only.
    ForgePagePhoto(R.drawable.jet_lag_hero)
    Column(Modifier.padding(horizontal = 4.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(stringResource(R.string.w2_jetlag_empty_title),
             style = Forge.type.title1.copy(fontFamily = roundedFamily, fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
        Text(stringResource(R.string.w2_jetlag_empty_body), style = Forge.type.body, color = Forge.colors.textSecondary)
    }
    PillButton(Icons.Rounded.Flight, stringResource(R.string.w2_jetlag_plan_trip), onClick = onPlan)
    Text(stringResource(R.string.w2_jetlag_guidance), style = Forge.type.caption, color = Forge.colors.textSecondary,
         modifier = Modifier.padding(horizontal = 4.dp))
}

// MARK: - Entering a trip

/** The form for a trip ahead (iOS `ForgeJetLagEntrySheet`): the difference to here in half hours and the travel day. */
@Composable
@OptIn(ExperimentalMaterial3Api::class)
private fun JetLagEntryCard(onCancel: () -> Unit, onSave: (destinationOffsetMinutes: Int, start: LocalDate) -> Unit) {
    var difference by rememberSaveable { mutableIntStateOf(180) }
    var startEpochDay by rememberSaveable { mutableStateOf(LocalDate.now().toEpochDay()) }
    var picking by remember { mutableStateOf(false) }
    val start = LocalDate.ofEpochDay(startEpochDay)
    val dayLabel = rememberJetLagDay()
    ForgeTitledCard(title = stringResource(R.string.w2_jetlag_plan_trip), blurb = stringResource(R.string.w2_jetlag_only_difference)) {
        val shift = if (difference == 0) stringResource(R.string.w2_jetlag_same_time)
                    else stringResource(R.string.w2_jetlag_of_here, jetLagShift(difference))
        Column {
            Text(stringResource(R.string.w2_jetlag_difference), style = Forge.type.body, color = Forge.colors.text)
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(shift, style = Forge.type.footnote, color = Forge.colors.textSecondary, modifier = Modifier.weight(1f))
                Stepper("", onMinus = { difference = (difference - 30).coerceAtLeast(-720) },
                        onPlus = { difference = (difference + 30).coerceAtMost(840) })
            }
        }
        RowDivider()
        SettingRow(stringResource(R.string.w2_jetlag_travel_day)) {
            Text(dayLabel(start.toString()), style = Forge.type.body, color = Forge.colors.accent,
                 modifier = Modifier.heightIn(min = ForgeMetrics.minHitTarget).clickable(role = Role.Button) { picking = true }
                     .wrapContentHeight(Alignment.CenterVertically))
        }
        Spacer(Modifier.size(ForgeMetrics.space2))
        Row(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2), verticalAlignment = Alignment.CenterVertically) {
            PillButton(Icons.Rounded.Flight, stringResource(R.string.w2_jetlag_make_plan), enabled = difference != 0) {
                onSave(com.noop.core.CoreJetLag.deviceOffsetMinutes() + difference, start)
            }
            Text(stringResource(R.string.w2_jetlag_cancel), style = Forge.type.body, color = Forge.colors.textSecondary,
                 modifier = Modifier.heightIn(min = ForgeMetrics.minHitTarget).clickable(role = Role.Button, onClick = onCancel)
                     .padding(horizontal = ForgeMetrics.space2).wrapContentHeight(Alignment.CenterVertically))
        }
    }
    if (picking) {
        val todayMillis = LocalDate.now().atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()
        val state = androidx.compose.material3.rememberDatePickerState(
            initialSelectedDateMillis = start.atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli(),
            selectableDates = object : androidx.compose.material3.SelectableDates {
                override fun isSelectableDate(utcTimeMillis: Long) = utcTimeMillis >= todayMillis
            })
        androidx.compose.material3.DatePickerDialog(onDismissRequest = { picking = false }, confirmButton = {
            androidx.compose.material3.TextButton(onClick = {
                state.selectedDateMillis?.let {
                    startEpochDay = java.time.Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate().toEpochDay()
                }
                picking = false
            }) { Text(stringResource(R.string.w2_jetlag_choose)) }
        }) { androidx.compose.material3.DatePicker(state) }
    }
}
