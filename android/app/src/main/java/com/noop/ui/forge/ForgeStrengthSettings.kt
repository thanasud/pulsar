package com.noop.ui.forge

import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.RemoveCircleOutline
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.noop.core.CorePlans
import com.noop.core.CoreStrengthRound
import com.noop.core.StudioText
import com.noop.ui.UnitFormatter
import kotlinx.coroutines.launch
import org.json.JSONObject

// Fork (DX23876): settings of the strength logger, as iOS `StrengthSettingsPages.swift`: the warm-up's steps, how the rest
// timer behaves, and the weights that exist at a place. All three are kept by the core, which the logger asks.
//
// Analysis migration required: no.

/** The warm-up every exercise gets, unless it has its own. */
@Composable
internal fun WarmupStepsSettingsPage(title: String, onBack: () -> Unit) {
    val context = LocalContext.current
    val stored = rememberCorePrefs()
    SettingsColumn {
        PageTitle(title, onBack)
        if (!stored.loaded) { ForgePageLoading(1); return@SettingsColumn }
        val steps = storedWarmupSteps(stored.string(WARMUP_STEPS))
        fun save(new: List<CorePlans.WarmupStep>) = stored.write(context, WARMUP_STEPS, CorePlans.WarmupStep.wire(new).toString())
        SettingsCard(StudioText.t("Share of the working weight, repetitions"),
                     StudioText.t("“Add warm-up sets” in a workout follows these steps. An exercise can have its own in its routine.")) {
            WarmupStepsRows(steps, ::save)
        }
        if (steps != CorePlans.WarmupStep.STANDARD) SettingsCard(null, null) {
            LinkRow(StudioText.t("Back to Forge's steps"), null) { save(CorePlans.WarmupStep.STANDARD) }
        }
    }
}

private val REST_SOUNDS = listOf("standard" to "Standard", "soft" to "Soft", "bell" to "Bell")

/** What the rest timer does at zero and between the exercises of a superset. */
@Composable
internal fun RestRulesSettingsPage(title: String, onBack: () -> Unit) {
    val context = LocalContext.current
    val stored = rememberCorePrefs()
    SettingsColumn {
        PageTitle(title, onBack)
        if (!stored.loaded) { ForgePageLoading(3); return@SettingsColumn }
        val raw = stored.string(RestRules.KEY)
        val rules = remember(raw) { raw?.let { runCatching { JSONObject(it) }.getOrNull() } ?: JSONObject() }
        fun set(key: String, value: Any) {
            // Every key by name: the core reads the object as a whole.
            val next = JSONObject().put("countPastZero", rules.optBoolean("countPastZero"))
                .put("sound", rules.optString("sound").ifEmpty { "standard" })
                .put("betweenSupersetMembersS", rules.optInt("betweenSupersetMembersS")).put(key, value).toString()
            RestRules.take(next)
            stored.write(context, RestRules.KEY, next)
        }
        SettingsCard(null, StudioText.t("Shows how much longer than planned you have rested.")) {
            ToggleRow(StudioText.t("Keep counting after zero"), null, rules.optBoolean("countPastZero")) { set("countPastZero", it) }
        }
        SettingsCard(null, StudioText.t("Whether a sound plays at all stays under “When a timer ends”.")) {
            val sound = REST_SOUNDS.firstOrNull { it.first == rules.optString("sound") } ?: REST_SOUNDS.first()
            SettingRow(StudioText.t("Sound")) { MenuPicker(StudioText.t(sound.second), REST_SOUNDS, { StudioText.t(it.second) }) { set("sound", it.first) } }
        }
        SettingsCard(null, StudioText.t("Time to walk to the next exercise of a superset.")) {
            val between = rules.optInt("betweenSupersetMembersS")
            Count(if (between == 0) StudioText.t("Within a superset: no timer") else StudioText.t("Within a superset: %lld s", between),
                  between, 0..120, step = 5) { set("betweenSupersetMembersS", it) }
        }
    }
}

private val PLACES: List<Pair<String?, String>> = listOf(null to "Usual equipment", "gym" to "Gym", "home" to "Home", "away" to "Away")

/** The dumbbells, kettlebells and fixed barbells that exist at a place, so a target is always one that can be loaded. */
@Composable
internal fun OwnedWeightsSettingsPage(title: String, onBack: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val units = strengthUnits()
    var place by rememberSaveable { mutableStateOf<String?>(null) }
    var rows by remember { mutableStateOf<List<CoreStrengthRound.OwnedRow>?>(null) }
    var failed by remember { mutableStateOf(false) }
    var adding by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(place) {
        val read = core(context) { CoreStrengthRound.owned(place) }
        failed = read == null
        rows = read
    }
    fun save(row: CoreStrengthRound.OwnedRow, weights: List<Double>) {
        scope.launch {
            val next = core(context) { CoreStrengthRound.setOwned(place, row.kind, weights) }
            failed = next == null
            if (next != null) rows = next
        }
    }
    SettingsColumn {
        PageTitle(title, onBack)
        SettingsCard(null, StudioText.t("Name the weights you have and Forge only suggests those. Without a list nothing changes.")) {
            SettingRow(StudioText.t("Place")) {
                MenuPicker(StudioText.t(PLACES.first { it.first == place }.second), PLACES, { StudioText.t(it.second) }) { place = it.first }
            }
        }
        val shown = rows
        if (failed) { if (shown != null) StrengthNotSaved() else ReportNote(StudioText.t("That could not be read. Try again.")) }
        if (shown == null && !failed) ForgePageLoading(3)
        shown?.forEach { row ->
            SettingsCard(row.title, null) {
                row.weightsKg.forEach { kg -> OwnedWeightRow(strengthWeight(kg, units)) { save(row, row.weightsKg - kg) } }
                TextButton(onClick = { adding = row.kind }) { Text(StudioText.t("Add a weight"), color = strengthAccent()) }
            }
        }
    }
    val open = adding?.let { kind -> rows?.firstOrNull { it.kind == kind } }
    open?.let { row ->
        AddWeightSheet(row.title, onDismiss = { adding = null }) { kg -> save(row, row.weightsKg + kg); adding = null }
    }
}

@Composable
private fun OwnedWeightRow(weight: String, onRemove: () -> Unit) =
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(weight, style = Forge.type.body.copy(fontFeatureSettings = "tnum"), color = Forge.colors.text, modifier = Modifier.weight(1f))
        IconButton(onClick = onRemove) {
            Icon(Icons.Rounded.RemoveCircleOutline, StudioText.t("Remove %@", weight), tint = Forge.colors.textSecondary)
        }
    }

@Composable
private fun AddWeightSheet(kind: String, onDismiss: () -> Unit, onAdd: (Double) -> Unit) {
    val units = strengthUnits()
    var text by rememberSaveable { mutableStateOf("") }
    val kg = strengthKilograms(text, units)
    StrengthSheet(StudioText.t("Add a weight"), onDismiss, confirm = StudioText.t("Add"), canConfirm = kg != null, onConfirm = { kg?.let(onAdd) }) {
        OutlinedTextField(text, { new -> text = new.filter { it.isDigit() || it == '.' || it == ',' }.take(7) }, singleLine = true,
                          label = { Text(kind) }, suffix = { Text(UnitFormatter.massUnit(units)) }, colors = forgeFieldColors(),
                          keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal), modifier = Modifier.fillMaxWidth())
    }
}
