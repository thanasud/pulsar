package com.noop.ui.forge.studio

import com.noop.ui.TimeChip
import com.noop.ui.WristChannelShortcut
import android.Manifest
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.noop.core.CoreStudio
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.str
import com.noop.core.StudioText
import com.noop.ui.forge.Forge
import com.noop.ui.forge.ForgeCard
import com.noop.ui.forge.ForgeMetrics
import com.noop.ui.forge.RowDivider
import com.noop.ui.forge.ToggleRow
import com.noop.ui.forge.needsNotificationPermission
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

/*
 * Fork (DX23876), Training Studio on Android: iOS `StudioRemindersSheet.swift`. The reminder sheet of a Studio plan
 * (round-2 plan A.7): the switch, a time for each training weekday, the place and the if-then sentence the two make.
 * The times and the place belong to the plan (`StudioIntention`, saved through `studio.session.saveReminders`); the
 * switch to the device (`StudioReminderScheduler`). Nothing is sent before the switch is on and notifications are
 * allowed. Analysis migration required: no.
 */

/** [plan] is the `StudioPlan` Codable; [onClose] closes the sheet (iOS `dismiss`). */
@Composable
fun StudioRemindersSheet(plan: JSONObject, onClose: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var page by remember { mutableStateOf<JSONObject?>(null) }
    var on by remember { mutableStateOf(StudioReminderScheduler.isOn(context)) }
    var denied by remember { mutableStateOf(false) }
    val times = remember { mutableStateMapOf<Int, Int>() }
    var place by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(plan.optString("id")) {
        val p = withContext(Dispatchers.IO) {
            CoreStudio.call(context, "studio.session.reminders", JSONObject().put("plan", plan))
        } ?: return@LaunchedEffect
        // Prefill: the plan's place, and for each training weekday its own, the availability's or the usual time.
        place = p.str("place")
        p.optJSONArray("weekdays").objects().forEach { times[it.optInt("weekday")] = it.optInt("minute") }
        page = p
    }
    fun toggle(value: Boolean) {
        scope.launch {
            val allowed = StudioReminderScheduler.set(context, value)
            on = value && allowed
            denied = value && !allowed
        }
    }
    // Android 13 and later ask before the first notification.
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) toggle(true) else { on = false; denied = true }
    }
    fun save() {
        scope.launch {
            val json = JSONObject()
            times.forEach { (day, minute) -> json.put(day.toString(), minute) }
            withContext(Dispatchers.IO) {
                CoreStudio.call(context, "studio.session.saveReminders",
                                JSONObject().put("plan", plan).put("times", json).put("place", place ?: JSONObject.NULL))
            }
            StudioReminderScheduler.replan(context)
            onClose()
        }
    }
    SessionSheet(title = StudioText.t("Reminders"), onDismiss = onClose, trailing = StudioText.t("Done") to ::save) {
        val p = page
        val weekdays = p?.optJSONArray("weekdays").objects()
        Column(verticalArrangement = Arrangement.spacedBy(24.dp)) {
            ForgeCard(Modifier.fillMaxWidth()) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    ToggleRow(StudioText.t("Remind me before planned sessions"), null, on) { value ->
                        if (value && needsNotificationPermission(context)) ask.launch(Manifest.permission.POST_NOTIFICATIONS)
                        else toggle(value)
                    }
                    if (on) WristChannelShortcut(StudioReminderWorker.CHANNEL)
                    Text(StudioText.t("One quiet note on days with a session, at the time you name. Nothing on rest days, nothing if you skip."),
                         style = Forge.type.caption, color = Forge.colors.textSecondary)
                    if (denied) {
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.Top) {
                            Icon(studioSymbol("bell.slash"), contentDescription = null, tint = Forge.colors.textSecondary,
                                 modifier = Modifier.size(16.dp))
                            Text(StudioText.t("Notifications are off for NOOP. Turn them on in the Android settings to get these reminders."),
                                 style = Forge.type.caption, color = Forge.colors.textSecondary)
                        }
                    }
                }
            }
            if (weekdays.isNotEmpty()) {
                ForgeCard(Modifier.fillMaxWidth(), contentPadding = 0.dp) {
                    Column(Modifier.padding(vertical = 8.dp)) {
                        weekdays.forEachIndexed { index, day ->
                            if (index > 0) Box(Modifier.padding(start = 16.dp)) { RowDivider() }
                            val key = day.optInt("weekday")
                            Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).padding(horizontal = 16.dp, vertical = 8.dp),
                                verticalAlignment = Alignment.CenterVertically) {
                                Text(day.optString("name"), style = Forge.type.body, color = Forge.colors.text,
                                     modifier = Modifier.weight(1f))
                                TimeChip(times[key] ?: 18 * 60, day.optString("name")) { times[key] = it }
                            }
                        }
                    }
                }
            }
            ForgeCard(Modifier.fillMaxWidth()) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    // iOS's segmented "Where" picker.
                    val where = StudioText.t("Where")
                    Row(Modifier.fillMaxWidth().background(studioFill(), RoundedCornerShape(9.dp)).padding(2.dp)
                            .semantics { contentDescription = where }) {
                        p?.optJSONArray("places").objects().forEach { option ->
                            val raw = option.optString("raw")
                            val chosen = place == raw
                            Box(Modifier.weight(1f).heightIn(min = 32.dp)
                                    .background(if (chosen) Forge.colors.surface else androidx.compose.ui.graphics.Color.Transparent,
                                                RoundedCornerShape(7.dp))
                                    .clickable(role = Role.Tab) { place = raw }.semantics { selected = chosen },
                                contentAlignment = Alignment.Center) {
                                Text(option.optString("name"), style = Forge.type.subhead.copy(
                                         fontWeight = if (chosen) FontWeight.SemiBold else FontWeight.Normal),
                                     color = Forge.colors.text, textAlign = TextAlign.Center)
                            }
                        }
                    }
                    // "When it is 18:00 on Monday, I train at the gym." for the first training weekday, once a place is chosen.
                    val first = weekdays.firstOrNull()
                    val chosenPlace = p?.optJSONArray("places").objects().firstOrNull { it.optString("raw") == place }
                    val minute = first?.let { times[it.optInt("weekday")] }
                    if (first != null && chosenPlace != null && minute != null) {
                        Text(StudioText.t("When it is %@ on %@, I train %@.", StudioReminderScheduler.clock(context, minute),
                                          first.optString("name"), chosenPlace.optString("name")),
                             style = Forge.type.body, color = Forge.colors.text)
                    }
                    p?.str("ifThenNote")?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textSecondary) }
                }
            }
        }
    }
}
