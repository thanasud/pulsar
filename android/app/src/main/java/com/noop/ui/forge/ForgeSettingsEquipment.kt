package com.noop.ui.forge

import androidx.activity.compose.BackHandler
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import com.noop.R
import com.noop.core.CoreProfile
import com.noop.ui.NoopPrefs
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

// Settings › Training › Available equipment (iOS `TrainingEquipmentSettingsView`): the pieces of equipment the wearer can
// use, which the exercise library and the plan builder filter by. The key is the one the library's own filter writes.

/** The key the exercise library and the plan builder read: the ids of the equipment in use, one per line; none means every exercise stays available. */
internal const val AVAILABLE_EQUIPMENT_KEY = "training.availableEquipment"

/** A list of switches, one per piece of equipment, saved as they are flipped. */
@Composable
internal fun EquipmentSettingsPage(onBack: () -> Unit) {
    val context = LocalContext.current
    val prefs = remember { NoopPrefs.of(context) }
    var choices by remember { mutableStateOf<List<String>>(emptyList()) }
    var selected by remember {
        mutableStateOf(prefs.getString(AVAILABLE_EQUIPMENT_KEY, "").orEmpty().lineSequence().filter { it.isNotBlank() }.toSet())
    }
    var read by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        choices = withContext(Dispatchers.IO) { CoreProfile.equipmentChoices() }.orEmpty()
        read = true
    }
    BackHandler(onBack = onBack)

    // Q73: today's other place and the saved places, with the core's words.
    var profiles by remember { mutableStateOf(prefs.getString("training.equipmentProfiles", null)) }
    var places by remember { mutableStateOf<org.json.JSONObject?>(null) }
    LaunchedEffect(profiles, selected) {
        places = withContext(Dispatchers.IO) { com.noop.core.CoreTraining.equipmentRead(context, selected.toList()) }
    }
    fun editPlaces(change: (org.json.JSONObject) -> Unit) {
        val o = runCatching { org.json.JSONObject(profiles ?: "{}") }.getOrDefault(org.json.JSONObject())
        if (!o.has(EQ_SAVED)) o.put(EQ_SAVED, org.json.JSONObject())
        change(o)
        profiles = o.toString()
        prefs.edit().putString("training.equipmentProfiles", profiles).apply()
    }

    SettingsColumn {
        PageTitle(stringResource(R.string.fsp1_equipment_title), onBack)
        places?.let { p ->
            val today = java.time.LocalDate.now().toString()
            val list = p.optJSONArray(EQ_PLACES)
            SettingsCard(p.optString(EQ_TODAY_TITLE), null) {
                val current = if (p.has(EQ_TODAY_PLACE) && !p.isNull(EQ_TODAY_PLACE)) p.optString(EQ_TODAY_PLACE) else null
                ToggleRow(p.optString(EQ_USUAL), null, current == null) { on ->
                    if (on) editPlaces { it.remove(EQ_TODAY_PLACE); it.remove(EQ_TODAY_DAY) }
                }
                if (list != null) for (i in 0 until list.length()) {
                    val row = list.getJSONArray(i)
                    if (row.optString(2).isEmpty()) continue
                    RowDivider()
                    ToggleRow(row.optString(1), null, current == row.optString(0)) { on ->
                        editPlaces { if (on) it.put(EQ_TODAY_PLACE, row.optString(0)).put(EQ_TODAY_DAY, today) else { it.remove(EQ_TODAY_PLACE); it.remove(EQ_TODAY_DAY) } }
                    }
                }
            }
            SettingsCard(p.optString(EQ_PLACES_TITLE), null) {
                if (list != null) for (i in 0 until list.length()) {
                    val row = list.getJSONArray(i)
                    if (i > 0) RowDivider()
                    androidx.compose.foundation.layout.Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                        androidx.compose.foundation.layout.Column(androidx.compose.ui.Modifier.weight(1f)) {
                            androidx.compose.material3.Text(row.optString(1), style = Forge.type.body, color = Forge.colors.text)
                            androidx.compose.material3.Text(row.optString(2).ifEmpty { p.optString(EQ_NOTHING_SAVED) },
                                style = Forge.type.caption, color = Forge.colors.textSecondary)
                        }
                        androidx.compose.material3.TextButton(onClick = {
                            editPlaces { it.getJSONObject(EQ_SAVED).put(row.optString(0), org.json.JSONArray(selected.sorted())) }
                        }) { androidx.compose.material3.Text(p.optString(EQ_SAVE_HERE)) }
                        if (row.optString(2).isNotEmpty()) androidx.compose.material3.TextButton(onClick = {
                            val saved = org.json.JSONObject(profiles ?: "{}").optJSONObject(EQ_SAVED)?.optJSONArray(row.optString(0))
                            if (saved != null) {
                                selected = (0 until saved.length()).map(saved::getString).toSet()
                                prefs.edit().putString(AVAILABLE_EQUIPMENT_KEY, selected.sorted().joinToString("\n")).apply()
                            }
                        }) { androidx.compose.material3.Text(p.optString(EQ_USE)) }
                    }
                }
                androidx.compose.material3.Text(p.optString(EQ_NOTE), style = Forge.type.caption, color = Forge.colors.textTertiary)
            }
        }
        SettingsCard(null, null) {
            if (!read) ForgeLinesLoading(lines = 5)
            choices.forEachIndexed { index, id ->
                if (index > 0) RowDivider()
                ToggleRow(equipmentName(id), null, id in selected) { value ->
                    selected = if (value) selected + id else selected - id
                    prefs.edit().putString(AVAILABLE_EQUIPMENT_KEY, selected.sorted().joinToString("\n")).apply()
                }
            }
            androidx.compose.material3.Text(stringResource(R.string.fsp1_equipment_note), style = Forge.type.caption,
                                            color = Forge.colors.textTertiary)
        }
    }
}

/** Field names of the core's `training.equipment` answer and of the stored places (`EquipmentProfiles`). */
private const val EQ_TODAY_TITLE = "todayTitle"
private const val EQ_PLACES_TITLE = "placesTitle"
private const val EQ_SAVE_HERE = "saveHere"
private const val EQ_USUAL = "usual"
private const val EQ_USE = "use"
private const val EQ_NOTHING_SAVED = "nothingSaved"
private const val EQ_NOTE = "note"
private const val EQ_TODAY_PLACE = "todayPlace"
private const val EQ_TODAY_DAY = "todayDay"
private const val EQ_PLACES = "places"
private const val EQ_SAVED = "saved"
