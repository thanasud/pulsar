package com.noop.ui.forge

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Restaurant
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.material3.Text
import com.noop.R
import com.noop.core.CoreDietPlan
import com.noop.core.CoreEnergyPlan
import com.noop.core.CoreFood
import com.noop.core.StudioText
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import com.noop.ui.logicalDayKeyNow
import kotlin.math.roundToInt

/**
 * Fork (DX23876), kit round 2026-11-19: Today's Nutrition tile, iOS's `ForgeNutritionWidget`.
 *
 * What the owner asked for on 2026-11-18: the Food page shows the plan's progress and the Energy card the
 * burn, and the macros stood nowhere at all, nor "what may I still eat today". One tile answers both.
 *
 * Over two columns it says what is left of the day, with the way to the goal as one bar and protein, the one macro
 * people count, beside it. The whole row adds protein as its own bar, the other two as a line and the week's calories.
 *
 * The goal is NOT resolved here. The core resolves it (`FoodTargets.dayGoal`, through `food.dayGoal`) over
 * the same reads the Food page makes, so the tile and the page cannot name different goals — which is the
 * one number in this app where that matters most.
 */
internal data class NutritionReading(
    val eatenKcal: Double?, val goalKcal: Double?,
    val proteinG: Double?, val carbsG: Double?, val fatG: Double?,
    val proteinGoal: Double?, val carbsGoal: Double?, val fatGoal: Double?,
    val weekKcal: List<Pair<String, Double>>,
) {
    /** How far the day is into its goal; null without a goal, so no bar claims one. */
    val eatenShare: Double? get() = goalKcal?.takeIf { it > 0 }?.let { (eatenKcal ?: 0.0) / it }
    val logged: Boolean get() = (eatenKcal ?: 0.0) > 0 || weekKcal.any { it.second > 0 }
}

@Composable
internal fun rememberNutritionReading(revision: Int): NutritionReading? {
    val context = LocalContext.current
    val reading by produceState<NutritionReading?>(null, revision) {
        value = withContext(Dispatchers.IO) {
            runCatching {
                // The logical day (rolls at 04:00), as iOS's tile, Today and the Energy page: a snack logged at 00:30
                // belongs to the evening it ends, so the tile does not empty at midnight while Today shows the day before.
                val today = logicalDayKeyNow()
                val dismissed = dismissedTrainingWorkouts(context)
                val plan = CoreEnergyPlan.plan(context, dismissed)
                val inputs = planInputs(plan)
                val person = dietPerson(context)
                val goals = CoreDietPlan.dayGoal(context, CoreDietPlan.load(context), person, inputs.first,
                                                 inputs.second, plan?.burnedByDay ?: emptyMap(), today,
                                                 dismissed, plan)
                val day = CoreFood.day(today)
                val week = CoreFood.week(today, today, withScore = false, sex = person.sex)
                NutritionReading(
                    // The core's own nutrient keys ("energy_kcal", not "kcal"), which is what every other
                    // Android reader of a day's totals already uses. Shortened names read as nothing at
                    // all, so the tile said "– left today" over a week of logged meals (2026-11-19).
                    eatenKcal = day?.totals?.get("energy_kcal"),
                    goalKcal = goals?.kcal,
                    proteinG = day?.totals?.get("protein_g"), carbsG = day?.totals?.get("carbs_g"),
                    fatG = day?.totals?.get("fat_g"),
                    proteinGoal = goals?.proteinG, carbsGoal = goals?.carbsG, fatGoal = goals?.fatG,
                    weekKcal = week?.days.orEmpty().map { it.day to (it.totals["energy_kcal"] ?: 0.0) },
                )
            }.getOrNull()
        }
    }
    return reading
}

private fun whole(v: Double): String =
    java.text.NumberFormat.getIntegerInstance(java.util.Locale.getDefault()).format(v.roundToInt().toLong())

private fun grams(value: Double, goal: Double?): String =
    goal?.let { "${whole(value)} / ${whole(it)} g" } ?: "${whole(value)} g"

/** The figure the tile leads with and what it is: what is left, how far past the goal, or without a goal what was
 *  eaten. Past the goal "0 left" hid by how much. */
private fun lead(r: NutritionReading): Pair<String, String>? {
    val goal = r.goalKcal?.takeIf { it > 0 }
        ?: return r.eatenKcal?.let { whole(it) to StudioText.t("Eaten today") }
    val left = goal - (r.eatenKcal ?: 0.0)
    return if (left >= 0) whole(left) to StudioText.t("left today") else whole(-left) to StudioText.t("Over goal")
}

/** The tile itself, at whichever size it was placed. */
@Composable
internal fun TodayNutrition(compact: TileSize?, onOpen: () -> Unit) {
    val reading = rememberNutritionReading(0)
    val colors = Forge.colors
    val tint = ForgeTokens.StrandPalette.energyHighlight.resolve()
    val lead = reading?.let(::lead)
    if (compact != null) {
        val protein = reading?.proteinG?.let { StudioText.t("Protein") + " " + grams(it, reading.proteinGoal) }
        ForgeCardTile(Icons.Rounded.Restaurant, stringResource(R.string.forge_nut_title),
                      lead?.first, if (lead == null) "" else stringResource(R.string.forge_unit_kcal),
                      if (compact == TileSize.Medium) listOfNotNull(lead?.second, protein).joinToString(" · ").ifEmpty { null }
                      else lead?.second,
                      tint, foot = reading?.eatenShare?.let { ForgeTileFoot.Share(it) }, onOpen = onOpen)
        return
    }
    ForgeCard(Modifier.fillMaxWidth().clickable(onClick = onOpen)) {
        ForgeTileHeader(stringResource(R.string.forge_nut_title), Icons.Rounded.Restaurant, tint)
        val r = reading
        Column(Modifier.padding(top = 12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (r == null || lead == null) {
                ForgeTileEmpty(null, stringResource(R.string.forge_ew_nothing), tint)
                return@Column
            }
            ForgeLeadFigure(lead.first, stringResource(R.string.forge_unit_kcal) + " " + lead.second)
            r.eatenShare?.let { share ->
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    ForgeShareBar(share, tint)
                    Text(stringResource(R.string.forge_nut_eaten_of, whole(r.eatenKcal ?: 0.0), whole(r.goalKcal ?: 0.0)),
                         style = Forge.type.caption, color = colors.textSecondary)
                }
            }
            Macros(r)
            if (r.weekKcal.any { it.second > 0 }) {
                HubDivider(0.dp)
                val goal = r.goalKcal?.takeIf { it > 0 }
                Row(Modifier.fillMaxWidth()) {
                    Text(stringResource(R.string.forge_nut_week), style = Forge.type.caption, color = colors.textSecondary,
                         modifier = Modifier.weight(1f))
                    goal?.let { Text(StudioText.t("goal %@ kcal", whole(it)), style = Forge.type.caption, color = colors.textTertiary) }
                }
                ForgeWeekBars(r.weekKcal.map { it.first }, r.weekKcal.map { it.second }, logicalDayKeyNow(), goal, tint, 56.dp)
            }
        }
    }
}

/** Protein against its goal as its own bar; carbs and fat as one line, since few eat towards those. */
@Composable
private fun Macros(r: NutritionReading) {
    val protein = r.proteinG ?: return
    val colors = Forge.colors
    HubDivider(0.dp)
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(Modifier.fillMaxWidth()) {
            Text(stringResource(R.string.food_protein), style = Forge.type.subhead, color = colors.text, modifier = Modifier.weight(1f))
            Text(grams(protein, r.proteinGoal), style = Forge.type.subhead, color = colors.text)
        }
        r.proteinGoal?.takeIf { it > 0 }?.let { ForgeShareBar(protein / it, colors.protein, 6.dp) }
        val rest = listOfNotNull(
            r.carbsG?.let { stringResource(R.string.food_carbs) + " " + grams(it, r.carbsGoal) },
            r.fatG?.let { stringResource(R.string.food_fat) + " " + grams(it, r.fatGoal) })
        if (rest.isNotEmpty()) Text(rest.joinToString(" · "), style = Forge.type.caption, color = colors.textSecondary)
    }
}
