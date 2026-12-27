package com.noop.ui.forge

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.noop.R
import com.noop.core.CoreFood
import com.noop.ingest.FoodHealthConnect
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

/**
 * Fork (DX23876), 2026-11-30: correcting a product's values, as iOS `FoodProductEditSheet`. Open Food Facts rows are
 * filled in by volunteers and some are wrong, so every scanned or searched product can be put right here. The
 * correction is kept as the wearer's own food, which from then on stands in for that row everywhere, and never
 * leaves the phone. The energy check, the split and the correction itself all run in the shared core
 * (`food.energyCheck`, `food.correctable`, `food.correct` over `FoodEnergy` and `FoodLibrary.correct`), which iOS
 * calls too; this file only draws them.
 *
 * Analysis migration required: no. A correction is the wearer's own input, as typing a label is.
 */

/** The label's fields, in the order they are printed on a pack (iOS `FoodProductEditSheet.fields`). */
private val correctionFields = listOf("fat_g", "sat_fat_g", "carbs_g", "sugar_g", "fiber_g", "protein_g", "salt_g")
private val requiredForEnergy = listOf("protein_g", "carbs_g", "fat_g")

/** Where a product's values come from, in words (iOS `FoodText.sourceNote`). */
@Composable
internal fun foodSourceNote(item: CoreFood.Item): String = stringResource(when (item.source) {
    "bls" -> R.string.food_source_bls
    "off", "online" -> R.string.food_source_off
    "recipe" -> R.string.food_source_recipe
    else -> R.string.food_source_own
})

/** What the energy figure and the nutrients say about each other, from the core's one check; null when they agree. */
@Composable
internal fun foodEnergyWarning(item: CoreFood.Item): String? {
    val check by produceState<CoreFood.EnergyCheck?>(null, item.per100g) {
        value = withContext(Dispatchers.IO) { CoreFood.energyCheck(item.per100g) }
    }
    val c = check ?: return null
    return when {
        c.isMissing -> stringResource(R.string.food_fix_warn_computed)
        c.disagrees -> stringResource(R.string.food_fix_warn_disagrees)
        else -> null
    }
}

/** The row that opens the correction page: from a logged entry, or from the amount dialog with its [warning]. */
@Composable
internal fun FoodCorrectRow(title: String, warning: String?, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().background(Forge.colors.inset, RoundedCornerShape(14.dp))
        .clickable(role = Role.Button, onClick = onClick).padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(Icons.Rounded.Tune, null, tint = Forge.colors.food, modifier = Modifier.size(20.dp))
        Column(Modifier.weight(1f)) {
            Text(title, style = Forge.type.body, color = Forge.colors.text)
            if (warning != null) Text(warning, style = Forge.type.footnote, color = Forge.colors.effort)
        }
        Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = Forge.colors.textTertiary)
    }
}

/**
 * The correction page, full screen over the dialog that opened it. [onSaved] receives the product as kept, after
 * the chosen entries were restated and their Health Connect records swapped.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun FoodProductEditPage(item: CoreFood.Item, onDismiss: () -> Unit, onSaved: (CoreFood.Item) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val values = remember(item.id) { mutableStateMapOf<String, Double>().apply { putAll(item.per100g) } }
    var name by remember(item.id) { mutableStateOf(item.name) }
    var brand by remember(item.id) { mutableStateOf(item.brand ?: "") }
    var serving by remember(item.id) { mutableStateOf(item.servingG) }
    var restate by remember { mutableStateOf(true) }
    var saving by remember { mutableStateOf(false) }
    val recent by produceState<List<CoreFood.Entry>>(emptyList(), item.id) {
        value = withContext(Dispatchers.IO) { CoreFood.correctable(item) }
    }
    val snapshot = values.toMap()
    val check by produceState<CoreFood.EnergyCheck?>(null, snapshot) {
        value = withContext(Dispatchers.IO) { CoreFood.energyCheck(snapshot) }
    }
    val complete = name.isNotBlank() && requiredForEnergy.all { values[it] != null }

    fun save() {
        saving = true
        val json = JSONObject(item.json.toString())
            .put("name", name.trim())
            .put("per100g", JSONObject(values.toMap()))
        val trimmedBrand = brand.trim()
        if (trimmedBrand.isEmpty()) json.remove("brand") else json.put("brand", trimmedBrand)
        serving?.let { json.put("servingG", it) } ?: json.remove("servingG")
        val next = CoreFood.item(json)
        scope.launch {
            val result = withContext(Dispatchers.IO) {
                CoreFood.correct(next, if (restate) recent.map { it.id } else emptyList())?.also { (_, pairs) ->
                    pairs.forEach { (new, old) -> FoodHealthConnect.replaced(context, old, new) }
                }
            }
            saving = false
            result?.let { onSaved(it.first) } ?: onDismiss()
        }
    }

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.fillMaxSize().background(Forge.colors.canvas).statusBarsPadding().navigationBarsPadding().imePadding()) {
            Box(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 4.dp)) {
                TextButton(onClick = onDismiss, modifier = Modifier.align(Alignment.CenterStart)) {
                    Text(stringResource(R.string.food_cancel), color = Forge.colors.food)
                }
                Text(stringResource(R.string.food_fix_title), style = Forge.type.headline, color = Forge.colors.text,
                     modifier = Modifier.align(Alignment.Center))
            }
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 12.dp),
                   verticalArrangement = Arrangement.spacedBy(16.dp)) {
                EnergyCard(check, values)
                SectionLabel(stringResource(R.string.food_fix_per100))
                CorrectionGroup {
                    NutrientField("energy_kcal", values)
                    correctionFields.forEach { key ->
                        HorizontalDivider(color = Forge.colors.divider)
                        NutrientField(key, values)
                    }
                }
                SectionLabel(stringResource(R.string.food_fix_product))
                CorrectionGroup {
                    LabelledText(stringResource(R.string.food_fix_name), name) { name = it }
                    HorizontalDivider(color = Forge.colors.divider)
                    LabelledText(stringResource(R.string.food_fix_brand), brand) { brand = it }
                    HorizontalDivider(color = Forge.colors.divider)
                    LabelledNumber(stringResource(R.string.food_fix_portion), serving, "g") { serving = it }
                    item.barcode?.let { code ->
                        HorizontalDivider(color = Forge.colors.divider)
                        Row(Modifier.padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text(stringResource(R.string.food_fix_barcode), style = Forge.type.body, color = Forge.colors.text)
                            Text(code, style = Forge.type.bodyNumber, color = Forge.colors.textSecondary,
                                 textAlign = TextAlign.End, modifier = Modifier.weight(1f))
                        }
                    }
                }
                if (recent.isNotEmpty()) {
                    SectionLabel(stringResource(R.string.food_fix_logged))
                    CorrectionGroup {
                        Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f)) {
                                Text(stringResource(R.string.food_fix_restate),
                                     style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
                                Text(pluralStringResource(R.plurals.food_fix_restate_detail, recent.size, recent.size),
                                     style = Forge.type.footnote, color = Forge.colors.textSecondary)
                            }
                            Spacer(Modifier.width(12.dp))
                            Switch(restate, { restate = it },
                                   colors = SwitchDefaults.colors(checkedTrackColor = Forge.colors.nutritionAccent))
                        }
                    }
                }
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(stringResource(R.string.food_fix_stays), style = Forge.type.footnote, color = Forge.colors.textSecondary)
                    Text(foodSourceNote(item), style = Forge.type.footnote, color = Forge.colors.textSecondary)
                }
                val enabled = complete && !saving
                Box(Modifier.fillMaxWidth().heightIn(min = 50.dp)
                    .background(if (complete) Forge.colors.nutritionAccent else Forge.colors.inset, CircleShape)
                    .clickable(enabled = enabled, role = Role.Button) { save() }, contentAlignment = Alignment.Center) {
                    Text(stringResource(if (saving) R.string.food_fix_saving else R.string.food_fix_save),
                         style = Forge.type.headline,
                         color = if (complete) Forge.colors.onNutritionAccent else Forge.colors.textTertiary)
                }
                Spacer(Modifier.height(8.dp))
            }
        }
    }
}

/** The product's energy: the figure from the nutrients, the split, and the one note on how the stated figure fits. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun EnergyCard(check: CoreFood.EnergyCheck?, values: MutableMap<String, Double>) {
    ForgeCard {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.food_fix_energy), style = Forge.type.headline, color = Forge.colors.text,
                     modifier = Modifier.weight(1f))
                val (text, tone) = when {
                    check == null -> stringResource(R.string.food_fix_incomplete) to ForgeBadgeTone.Neutral
                    check.isMissing -> stringResource(R.string.food_fix_worked_out) to ForgeBadgeTone.Neutral
                    check.disagrees -> stringResource(R.string.food_fix_not_fit) to ForgeBadgeTone.Attention
                    else -> stringResource(R.string.food_fix_fits) to ForgeBadgeTone.Good
                }
                ForgeBadgePill(text, tone)
            }
            // The figure is what the NUTRIENTS come to, never a second copy of the stated value (that is the field).
            Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(kcalText(check?.computed), style = Forge.type.title1.copy(fontSize = 40.sp, fontWeight = FontWeight.Bold),
                     color = Forge.colors.text)
                Text(stringResource(R.string.food_fix_from_nutrients), style = Forge.type.body, color = Forge.colors.textSecondary,
                     modifier = Modifier.padding(bottom = 6.dp))
            }
            if (check != null) {
                EnergySplit(check)
                Text(energyNote(check), style = Forge.type.caption, color = Forge.colors.textSecondary)
                if (check.isMissing || check.disagrees) {
                    Text(stringResource(R.string.food_fix_use, kcalText(check.computed)),
                         style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.food,
                         modifier = Modifier.background(Forge.colors.food.copy(alpha = 0.14f), CircleShape)
                             .clickable(role = Role.Button) { values["energy_kcal"] = Math.round(check.computed * 10) / 10.0 }
                             .padding(horizontal = 14.dp, vertical = 9.dp))
                }
            } else {
                Text(stringResource(R.string.food_fix_fill_three), style = Forge.type.caption, color = Forge.colors.textSecondary)
            }
        }
    }
}

@Composable
private fun energyNote(check: CoreFood.EnergyCheck): String {
    if (check.isMissing) return stringResource(R.string.food_fix_missing)
    val difference = check.difference
    if (!check.disagrees || difference == null) return stringResource(R.string.food_fix_agrees)
    val computed = stringResource(R.string.food_fix_come_to, kcalText(check.computed))
    val tail = stringResource(if (difference > 0) R.string.food_fix_higher else R.string.food_fix_lower)
    return "$computed $tail"
}

/** One bar, a segment per nutrient that carries energy, in the nutrient's colour (iOS `FoodEnergySplitBar`). */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun EnergySplit(check: CoreFood.EnergyCheck) {
    val dark = Forge.colors.dark
    val total = check.computed
    val labels = check.parts.map { (key, kcal) -> "${nutrientName(key)} ${kcalText(kcal)} kcal" }
    Column(Modifier.semantics { contentDescription = labels.joinToString(", ") }, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.fillMaxWidth().height(10.dp), horizontalArrangement = Arrangement.spacedBy(2.dp)) {
            if (check.parts.isEmpty() || total <= 0) {
                Box(Modifier.fillMaxSize().background(Forge.colors.inset, CircleShape))
            } else {
                check.parts.forEach { (key, kcal) ->
                    val share = (kcal / total).toFloat()
                    if (share > 0f) Box(Modifier.weight(share).fillMaxSize().background(nutrientTint(key, dark), CircleShape))
                }
            }
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            check.parts.forEachIndexed { i, (key, _) ->
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Box(Modifier.size(8.dp).background(nutrientTint(key, dark), CircleShape))
                    Text(labels[i], style = Forge.type.caption, color = Forge.colors.textSecondary)
                }
            }
        }
    }
}

@Composable
private fun SectionLabel(text: String) {
    Text(text, style = Forge.type.title2, color = Forge.colors.text, modifier = Modifier.padding(top = 4.dp))
}

@Composable
private fun CorrectionGroup(content: @Composable () -> Unit) {
    Column(Modifier.fillMaxWidth().background(Forge.colors.surface, RoundedCornerShape(ForgeMetrics.cardRadius))) { content() }
}

/** One nutrient's value: its mark, its name and the figure, empty meaning unknown (iOS `FoodEditField`). */
@Composable
private fun NutrientField(key: String, values: MutableMap<String, Double>) {
    Row(Modifier.padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        NutrientBadge(key)
        Text(if (key == "energy_kcal") stringResource(R.string.food_energy) else nutrientName(key),
             style = Forge.type.body, color = Forge.colors.text, maxLines = 2, modifier = Modifier.weight(1f))
        NumberInput(values[key], Modifier.widthIn(min = 64.dp, max = 110.dp)) { v ->
            if (v == null) values.remove(key) else values[key] = v
        }
        Text(nutrientUnit(key), style = Forge.type.caption, color = Forge.colors.textSecondary, modifier = Modifier.width(30.dp))
    }
}

private fun nutrientUnit(key: String): String = when {
    key.endsWith("_kcal") -> "kcal"
    key.endsWith("_mg") -> "mg"
    key.endsWith("_ug") -> "µg"
    else -> "g"
}

@Composable
private fun LabelledText(title: String, value: String, onChange: (String) -> Unit) {
    Row(Modifier.padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(title, style = Forge.type.body, color = Forge.colors.text)
        BasicTextField(value, onChange, singleLine = true, cursorBrush = SolidColor(Forge.colors.food),
                       textStyle = Forge.type.body.copy(color = Forge.colors.text, textAlign = TextAlign.End),
                       modifier = Modifier.weight(1f).semantics { contentDescription = title })
    }
}

@Composable
private fun LabelledNumber(title: String, value: Double?, unit: String, onChange: (Double?) -> Unit) {
    Row(Modifier.padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(title, style = Forge.type.body, color = Forge.colors.text, modifier = Modifier.weight(1f))
        NumberInput(value, Modifier.widthIn(min = 64.dp, max = 110.dp), onChange)
        Text(unit, style = Forge.type.body, color = Forge.colors.textSecondary)
    }
}

/** A decimal field over one value: the text is kept while typing (so "1," stays), the value follows it. */
@Composable
private fun NumberInput(value: Double?, modifier: Modifier, onChange: (Double?) -> Unit) {
    var text by remember { mutableStateOf(value?.let(::numberText) ?: "") }
    // A value set from outside (the "Use … kcal" button) replaces the text when it no longer reads as that value.
    LaunchedEffect(value) {
        if (text.replace(',', '.').toDoubleOrNull() != value) text = value?.let(::numberText) ?: ""
    }
    BasicTextField(text, { next ->
        text = next
        onChange(next.replace(',', '.').trim().toDoubleOrNull()?.takeIf { it >= 0 && it.isFinite() })
    }, singleLine = true, cursorBrush = SolidColor(Forge.colors.food),
       keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
       textStyle = Forge.type.bodyNumber.copy(color = Forge.colors.text, textAlign = TextAlign.End),
       decorationBox = { inner ->
           Box(contentAlignment = Alignment.CenterEnd) {
               if (text.isEmpty()) Text("–", style = Forge.type.bodyNumber, color = Forge.colors.textTertiary)
               inner()
           }
       },
       modifier = modifier)
}

private fun numberText(value: Double): String {
    val rounded = Math.round(value * 100) / 100.0
    return if (rounded % 1.0 == 0.0) rounded.toLong().toString() else rounded.toString()
}
