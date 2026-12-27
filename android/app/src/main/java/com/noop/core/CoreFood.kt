package com.noop.core

import org.json.JSONArray
import org.json.JSONObject

/**
 * Fork (DX23876), decision 2026-11-08: the food log from the shared core (`CoreFood.swift`). Search, the day,
 * logging, recipes, packs and the label reader all run in Swift; this only turns the JSON into Kotlin values.
 * Blocking; call off the main thread. Health Connect writing is [com.noop.ingest.FoodHealthConnect]'s.
 */
object CoreFood {
    /** A food, nutrients per 100 g under the canonical names (`energy_kcal`, `protein_g`, ...). */
    data class Item(
        val json: JSONObject, val id: String, val source: String, val name: String, val brand: String?,
        val servingG: Double?, val servingLabel: String?, val per100g: Map<String, Double>, val barcode: String?,
        val estimatedFrom: String? = null, val estimatedCount: Int = 0,
        /** A drink, measured in millilitres; one package piece and how many the pack holds (core `FoodItem`). */
        val liquid: Boolean = false, val packageAmount: Double? = null, val packageCount: Int? = null,
    ) {
        fun scaled(grams: Double): Map<String, Double> = per100g.mapValues { it.value * grams / 100.0 }
    }

    data class Entry(
        val id: String, val loggedAt: Long, val day: String, val meal: String?, val foodId: String?, val name: String,
        val brand: String?, val grams: Double?, val portionLabel: String?, val totals: Map<String, Double>,
        val per100g: Map<String, Double>?, val origin: String, val healthId: String?,
        /** The pot and the logged portion it belongs to (core `FoodPot`): a portion's entries are one dish. */
        val recipeId: String? = null, val portionId: String? = null,
        /** The amount was read off a meal photo (core `FoodEstimate.amountMark`): the row says "estimated". */
        val amountEstimated: Boolean = false,
    )

    /** [motif] names the still life the meal card shows (`FoodGroupMotif`), null without one. */
    data class Meal(val kind: String, val start: Long, val entries: List<Entry>, val totals: Map<String, Double>, val motif: String? = null,
                    val slot: Slot? = null)
    /** Where a food added from a meal's own plus goes (`FoodAddSlot` in the core): its time and the mark it is saved with. */
    data class Slot(val kind: String, val mark: String?, val at: Long)
    data class WeekDay(val day: String, val totals: Map<String, Double>) { val logged get() = totals.isNotEmpty() }
    data class ScorePart(val component: String, val points: Double, val amountPerDay: Double)
    data class Score(val score: Double, val parts: List<ScorePart>, val loggedDays: Int, val processedShare: Double?)
    data class Week(val days: List<WeekDay>, val loggedDays: Int, val score: Score?)
    data class Habit(val kind: String, val days: Int, val entries: List<Entry>, val motif: String?)
    data class SentencePoint(val nutrient: String, val plenty: Boolean, val watch: Boolean)
    data class Day(val day: String, val meals: List<Meal>, val totals: Map<String, Double>, val otherKcal: Double?, val otherSource: String?,
                   val empty: List<Slot> = emptyList())
    data class Pack(val country: String, val iso: String, val rows: Int, val builtAt: String, val sha256: String)
    data class Label(val per100: Map<String, Double>, val servingAmount: Double?, val complete: Boolean)
    /** [photoId] names a meal photo kept with the entry (core `FoodPhotoStore`); Android keeps none yet.
     *  [estimatedGrams] is the amount the coach read off a photo; while the line still holds it, the entry is saved
     *  as estimated (iOS `FoodCartLine.estimatedGrams`). */
    data class CartLine(val item: Item, val grams: Double, val portionLabel: String? = null, val photoId: String? = null,
                        val estimatedGrams: Double? = null) {
        val amountEstimated: Boolean get() = estimatedGrams?.let { kotlin.math.abs(it - grams) < 0.01 } == true
        companion object {
            /** A one-tap add: the stated portion keeps its name, a drink its millilitres (iOS `FoodItemRow.quickLine`). */
            fun quick(item: Item, amount: Double, portionName: (String) -> String): CartLine {
                val serving = item.servingG?.let { kotlin.math.abs(it - amount) < 0.01 } == true
                val named = if (serving) item.servingLabel?.let(portionName) else null
                val text = if (amount % 1.0 == 0.0) amount.toLong().toString() else "%.1f".format(java.util.Locale.ROOT, amount)
                return CartLine(item, amount, named ?: if (item.liquid) "$text ml" else null)
            }
        }
    }

    private fun call(op: String, args: JSONObject = JSONObject()): JSONObject? {
        if (!SwiftCore.available) return null
        val text = SwiftCore.call(op, args.toString()) ?: return null
        if (text == "null") return null
        return runCatching { JSONObject(text) }.getOrNull()?.takeIf { !it.has("error") }
    }

    private fun numbers(json: JSONObject?): Map<String, Double> {
        if (json == null) return emptyMap()
        return json.keys().asSequence().associateWith { json.optDouble(it) }.filterValues { !it.isNaN() }
    }

    private fun JSONObject.text(key: String): String? = if (isNull(key) || !has(key)) null else optString(key).ifEmpty { null }
    private fun JSONObject.number(key: String): Double? = if (isNull(key) || !has(key)) null else optDouble(key).takeIf { !it.isNaN() }

    fun item(json: JSONObject) = Item(
        json, json.optString("id"), json.optString("source"), json.optString("name"), json.text("brand"),
        json.number("servingG"), json.text("servingLabel"), numbers(json.optJSONObject("per100g")), json.text("barcode"),
        json.text("estimatedFrom"), json.optJSONArray("estimatedKeys")?.length() ?: 0,
        json.optBoolean("liquid", false), json.number("packageAmount"),
        json.number("packageCount")?.toInt(),
    )

    /** One choice in the amount dialog, from the core (`FoodPortions`): [kind] is serving, lastTime, piece,
     *  halfPack, wholePack or amount; [amount] is grams, or millilitres for a drink. */
    data class Portion(val kind: String, val label: String?, val count: Int?, val amount: Double)

    fun portions(item: Item, lastGrams: Double?): List<Portion> {
        val args = JSONObject().put("item", item.json)
        lastGrams?.let { args.put("lastGrams", it) }
        val array = call("food.portions", args)?.optJSONArray("options") ?: return emptyList()
        return (0 until array.length()).mapNotNull { i ->
            array.optJSONObject(i)?.let { Portion(it.optString("kind"), it.text("label"), it.number("count")?.toInt(), it.optDouble("amount")) }
        }
    }

    private fun entry(json: JSONObject) = Entry(
        json.optString("id"), json.optLong("loggedAt"), json.optString("day"), json.text("meal"), json.text("foodId"),
        json.optString("name"), json.text("brand"), json.number("grams"), json.text("portionLabel"),
        numbers(json.optJSONObject("totals")), json.optJSONObject("per100g")?.let(::numbers), json.optString("origin"),
        json.text("healthId"), json.text("recipeId"), json.text("portionId"), json.optBoolean("amountEstimated", false),
    )

    private fun items(json: JSONObject?, key: String = "items"): List<Item> {
        val array = json?.optJSONArray(key) ?: return emptyList()
        return (0 until array.length()).mapNotNull { array.optJSONObject(it)?.let(::item) }
    }

    private fun entries(json: JSONObject?, key: String = "entries"): List<Entry> {
        val array = json?.optJSONArray(key) ?: return emptyList()
        return (0 until array.length()).mapNotNull { array.optJSONObject(it)?.let(::entry) }
    }

    /** The entries a core reply carries, for the kept meals' log (`CoreFoodNotes.log`). */
    fun entriesOf(json: JSONObject, key: String = "entries"): List<Entry> = entries(json, key)

    /** Builds the BLS search file on first use. */
    fun prepare(): Boolean = call("food.prepare")?.optBoolean("ok") == true

    fun search(query: String, limit: Int = 40): List<Item> = items(call("food.search", JSONObject().put("query", query).put("limit", limit)))

    fun recents(): List<Pair<Item, Double?>> {
        val array = call("food.recents")?.optJSONArray("items") ?: return emptyList()
        return (0 until array.length()).mapNotNull { index ->
            val row = array.optJSONObject(index) ?: return@mapNotNull null
            val item = row.optJSONObject("item")?.let(::item) ?: return@mapNotNull null
            item to row.number("lastGrams")
        }
    }

    fun favourites(): List<Item> = items(call("food.favourites"))
    fun own(): List<Item> = items(call("food.own")) + items(call("food.recipes"))

    fun setFavourite(item: Item, on: Boolean) {
        call("food.setFavourite", JSONObject().put("foodId", item.id).put("name", item.name).put("on", on))
    }

    /** The fixed calorie goal kept in the core (D2), null while the plan's goal applies. [legacy] is the value
     *  these preferences kept before, handed over the first time only. Blocking; call off the main thread. */
    fun calorieGoal(legacy: Double?): Double? {
        val json = call("food.calorieGoal", JSONObject().apply { legacy?.let { put("legacy", it) } }) ?: return null
        return if (json.isNull("kcal")) null else json.optDouble("kcal").takeIf { !it.isNaN() }
    }

    /** Sets the fixed calorie goal in the core; 0 clears it. True once the core read it back. Blocking. */
    fun setCalorieGoal(kcal: Double): Boolean =
        call("food.setCalorieGoal", JSONObject().put("kcal", kcal))?.optBoolean("ok", false) ?: false

    fun barcode(code: String): Item? = call("food.barcode", JSONObject().put("code", code))?.let(::item)

    /** One day of the log; [hidden] are entries whose delete waits on the undo bar, left out by the core as the
     *  delete will take them (a pot portion whole). */
    fun day(day: String, hidden: Set<String> = emptySet()): Day? {
        val json = call("food.day", JSONObject().put("day", day).put("hidden", JSONArray(hidden.toList()))) ?: return null
        val meals = json.optJSONArray("meals") ?: JSONArray()
        return Day(json.optString("day"), (0 until meals.length()).mapNotNull { index ->
            val meal = meals.optJSONObject(index) ?: return@mapNotNull null
            Meal(meal.optString("kind"), meal.optLong("start"), entries(meal), numbers(meal.optJSONObject("totals")), meal.text("motif"),
                 slot(meal.optJSONObject("slot")))
        }, numbers(json.optJSONObject("totals")), json.number("otherKcal"), json.text("otherSource"),
           json.optJSONArray("empty")?.let { a -> (0 until a.length()).mapNotNull { slot(a.optJSONObject(it)) } } ?: emptyList())
    }

    private fun slot(json: JSONObject?): Slot? = json?.let { Slot(it.optString("kind"), it.text("mark"), it.optLong("at")) }

    /**
     * Logs a cart in one save through the core's one sequence (`FoodCartLog`, as iOS `ForgeFoodModel.log`): an
     * online result kept as the wearer's own food, the origin, the meal photo. With [coach] on it goes through the
     * coach (`coach.foodLogCart`), which fills missing nutrients first when [fillGaps] is set and classifies the
     * products after the save, so logging never waits for the model. Returns the stored entries for Health Connect.
     */
    fun logCart(lines: List<CartLine>, atEpoch: Long, meal: String?, coach: Boolean = false, fillGaps: Boolean = false): List<Entry> {
        val array = JSONArray()
        lines.forEach { line ->
            val wire = JSONObject().put("item", line.item.json).put("grams", line.grams).put("portionLabel", line.portionLabel)
            line.photoId?.let { wire.put("photoId", it) }
            if (line.amountEstimated) wire.put("amountEstimated", true)
            array.put(wire)
        }
        val args = JSONObject().put("items", array).put("at", atEpoch).put("fillGaps", fillGaps)
        if (meal != null) args.put("meal", meal)
        return entries(call(if (coach) "coach.foodLogCart" else "food.logCart", args))
    }

    fun quick(name: String, kcal: Double, protein: Double?, carbs: Double?, fat: Double?, atEpoch: Long, meal: String?): List<Entry> {
        val args = JSONObject().put("name", name).put("kcal", kcal).put("at", atEpoch)
        protein?.let { args.put("proteinG", it) }; carbs?.let { args.put("carbsG", it) }; fat?.let { args.put("fatG", it) }
        meal?.let { args.put("meal", it) }
        return entries(call("food.quick", args))
    }

    /** The edited entry and the one it replaced, so the Health Connect record can be swapped. */
    fun edit(id: String, grams: Double?, atEpoch: Long?, meal: String?, changeMeal: Boolean): Pair<Entry, Entry>? {
        val args = JSONObject().put("id", id)
        grams?.let { args.put("grams", it) }; atEpoch?.let { args.put("at", it) }
        if (changeMeal) args.put("meal", meal ?: JSONObject.NULL)
        val json = call("food.edit", args) ?: return null
        return entry(json.getJSONObject("entry")) to entry(json.getJSONObject("previous"))
    }

    fun delete(ids: List<String>): List<Entry> = entries(call("food.delete", JSONObject().put("ids", JSONArray(ids))), "removed")

    fun copy(ids: List<String>, days: List<String>): List<Entry> =
        entries(call("food.copy", JSONObject().put("ids", JSONArray(ids)).put("days", JSONArray(days))))

    /** The days after [day] up to and including [until] on one of [weekdays] (Apple numbering, 1 = Sunday), from
     *  the core's `FoodLog.repeatDays`. */
    fun repeatDays(day: String, until: String, weekdays: List<Int>): List<String> {
        val json = call("food.repeatDays", JSONObject().put("day", day).put("until", until).put("weekdays", JSONArray(weekdays)))
            ?: return emptyList()
        val days = json.optJSONArray("days") ?: return emptyList()
        return (0 until days.length()).map { days.getString(it) }
    }

    fun setHealthId(id: String, healthId: String?) {
        call("food.setHealthId", JSONObject().put("id", id).put("healthId", healthId ?: JSONObject.NULL))
    }

    fun saveOwn(item: Item, origin: String): Item? =
        call("food.saveOwn", JSONObject().put("item", item.json).put("origin", origin))?.let(::item)

    /** A food by its id, the wearer's own copy first (core `FoodLibrary.item(store:id:)`). */
    fun itemById(id: String): Item? = call("food.item", JSONObject().put("id", id))?.let(::item)

    /** How a product's stated energy stands to what its nutrients come to (core `FoodEnergy.check`), with the split
     *  per nutrient; null until protein, carbohydrate and fat are all known. */
    data class EnergyCheck(val computed: Double, val stated: Double?, val difference: Double?, val isMissing: Boolean,
                           val disagrees: Boolean, val parts: List<Pair<String, Double>>)

    fun energyCheck(per100g: Map<String, Double>): EnergyCheck? {
        val json = call("food.energyCheck", JSONObject().put("per100g", JSONObject(per100g))) ?: return null
        val parts = json.optJSONArray("parts") ?: JSONArray()
        return EnergyCheck(json.optDouble("computed"), json.number("stated"), json.number("difference"),
                           json.optBoolean("isMissing"), json.optBoolean("disagrees"),
                           (0 until parts.length()).mapNotNull { i ->
                               parts.optJSONObject(i)?.let { it.optString("nutrient") to it.optDouble("kcal") }
                           })
    }

    /** The entries of the last 14 days a correction to [item] may restate (core `FoodLog.recentEntries`). */
    fun correctable(item: Item): List<Entry> = entries(call("food.correctable", JSONObject().put("item", item.json)))

    /** A corrected product as kept, and each restated entry beside the one it replaced, so Health Connect can be
     *  swapped (core `FoodLibrary.correct`, which iOS calls too). */
    fun correct(item: Item, restate: List<String>): Pair<Item, List<Pair<Entry, Entry>>>? {
        val json = call("food.correct", JSONObject().put("item", item.json).put("restate", JSONArray(restate))) ?: return null
        val pairs = json.optJSONArray("restated") ?: JSONArray()
        return item(json.getJSONObject("item")) to (0 until pairs.length()).mapNotNull { i ->
            pairs.optJSONObject(i)?.let { entry(it.getJSONObject("entry")) to entry(it.getJSONObject("previous")) }
        }
    }

    fun makeRecipe(name: String, ids: List<String>, servings: Double): Item? =
        call("food.makeRecipe", JSONObject().put("name", name).put("ids", JSONArray(ids)).put("servings", servings))?.let(::item)

    fun parseLabel(lines: List<String>): Label? {
        val json = call("food.parseLabel", JSONObject().put("lines", JSONArray(lines))) ?: return null
        return Label(numbers(json.optJSONObject("per100")), json.number("servingAmount"), json.optBoolean("complete"))
    }

    fun packs(): List<Pack> {
        val array = call("food.packs")?.optJSONArray("packs") ?: return emptyList()
        return (0 until array.length()).mapNotNull { index ->
            val p = array.optJSONObject(index) ?: return@mapNotNull null
            Pack(p.optString("country"), p.optString("iso"), p.optInt("rows"), p.optString("builtAt"), p.optString("sha256"))
        }
    }

    /** Null on success, else the core's failure name (`checksumMismatch`, `notEnoughSpace`, ...). */
    fun installPack(path: String, sha256: String): String? {
        if (!SwiftCore.available) return "unavailable"
        val text = SwiftCore.call("food.installPack", JSONObject().put("path", path).put("sha256", sha256).toString()) ?: return "unavailable"
        return runCatching { JSONObject(text).optString("error").ifEmpty { null } }.getOrDefault("invalidArchive")
    }

    data class NutrientRow(val nutrient: String, val average: Double, val today: Double, val reference: Double?,
                           val atMost: Boolean, val source: String?, val coverage: Double, val estimatedShare: Double,
                           val modelShare: Double, val status: String,
                           val topFoods: List<Pair<String, Double>>)
    data class NutrientReport(val loggedDays: Int, val rows: List<NutrientRow>) {
        val fine get() = rows.count { it.status == "fine" }
        val judged get() = rows.count { it.status == "fine" || it.status == "attention" }
    }

    /** Seven days against the EFSA references for this person (`FoodNutrientReport` in the core). */
    data class Goals(val kcal: Double, val basis: String, val burnKcal: Double, val planDeltaKcal: Double,
                     val proteinG: Double?, val carbsG: Double?, val fatG: Double?)

    fun nutrients(day: String, sex: String, age: Int, weightKg: Double?, heightCm: Double?, energyKcal: Double?,
                  span: String = "week"): NutrientReport? {
        val args = JSONObject().put("day", day).put("sex", sex).put("age", age).put("span", span)
        weightKg?.let { args.put("weightKg", it) }; heightCm?.let { args.put("heightCm", it) }; energyKcal?.let { args.put("energyKcal", it) }
        val json = call("food.nutrients", args) ?: return null
        val rows = json.optJSONArray("rows") ?: return null
        return NutrientReport(json.optInt("loggedDays"), (0 until rows.length()).mapNotNull { i ->
            val r = rows.optJSONObject(i) ?: return@mapNotNull null
            val ref = r.optJSONObject("reference")
            val top = r.optJSONArray("topFoods") ?: JSONArray()
            NutrientRow(r.optString("nutrient"), r.optDouble("average"), r.optDouble("today"),
                ref?.optDouble("amount"), ref?.optString("kind") == "atMost", ref?.optString("source"),
                r.optDouble("coverage"), r.optDouble("estimatedShare", 0.0), r.optDouble("modelShare", 0.0), r.optString("status"),
                (0 until top.length()).mapNotNull { j -> top.optJSONObject(j)?.let { it.optString("name") to it.optDouble("amount") } })
        })
    }

    fun removePack(country: String) { call("food.removePack", JSONObject().put("country", country)) }

    /** Open Food Facts online (only in the online mode); null when the network failed. */
    fun onlineSearch(query: String, countries: List<String>, language: String): List<Item>? {
        val json = callRaw("food.onlineSearch", JSONObject().put("query", query).put("countries", JSONArray(countries)).put("language", language))
            ?: return null
        if (json.has("error")) return null
        return items(json)
    }

    fun onlineBarcode(code: String, language: String): Item? =
        call("food.onlineBarcode", JSONObject().put("code", code).put("language", language))?.let(::item)

    /**
     * The wearer's own foods kept before the coach classified products, classified once each, a few per call
     * (`AICoachEngine.classifyingKeptFoods`). Returns how many were, so the page knows to work its notes out again.
     */
    fun coachClassifyKept(): Int = call("coach.foodClassifyKept")?.optInt("classified") ?: 0

    fun coachReadsPhotos(): Boolean = call("coach.foodPhotos")?.optBoolean("reads") == true

    /** A described or photographed meal as cart lines and the foods the coach named but the phone did not find. */
    fun coachCart(description: String, imageBase64: String?): Pair<List<CartLine>, List<String>>? {
        val args = JSONObject().put("description", description)
        imageBase64?.let { args.put("image", it).put("mimeType", "image/jpeg") }
        val json = call("coach.foodCart", args) ?: return null
        val lines = json.optJSONArray("lines") ?: JSONArray()
        val unmatched = json.optJSONArray("unmatched") ?: JSONArray()
        return (0 until lines.length()).mapNotNull { index ->
            val line = lines.optJSONObject(index) ?: return@mapNotNull null
            // An amount read off a photo is an estimate, and its entry stays marked as one.
            val grams = line.optDouble("grams")
            CartLine(item(line.getJSONObject("item")), grams, estimatedGrams = if (imageBase64 != null) grams else null)
        } to (0 until unmatched.length()).mapNotNull { unmatched.optJSONObject(it)?.optString("name") }
    }

    private fun callRaw(op: String, args: JSONObject): JSONObject? {
        if (!SwiftCore.available) return null
        val text = SwiftCore.call(op, args.toString()) ?: return null
        return runCatching { JSONObject(text) }.getOrNull()
    }

    /** A food item from an online result (Open Food Facts JSON already converted by Kotlin into the shared shape). */
    fun itemJson(id: String, source: String, name: String, brand: String?, servingG: Double?, servingLabel: String?,
                 per100g: Map<String, Double>, barcode: String?): Item {
        val json = JSONObject().put("id", id).put("source", source).put("name", name).put("per100g", JSONObject(per100g))
        brand?.let { json.put("brand", it) }; servingG?.let { json.put("servingG", it) }
        servingLabel?.let { json.put("servingLabel", it) }; barcode?.let { json.put("barcode", it) }
        return item(json)
    }

    /** The week strip's seven days and, when [withScore], the week's nutrition score (null below five logged days). */
    fun week(day: String, today: String, withScore: Boolean, sex: String): Week? {
        val json = call("food.week", JSONObject().put("day", day).put("today", today).put("score", withScore).put("sex", sex)) ?: return null
        val days = json.optJSONArray("days") ?: JSONArray()
        val score = json.optJSONObject("score")?.let { s ->
            val parts = s.optJSONArray("parts") ?: JSONArray()
            Score(s.optDouble("score"), (0 until parts.length()).mapNotNull { i ->
                parts.optJSONObject(i)?.let { ScorePart(it.optString("component"), it.optDouble("points"), it.optDouble("amountPerDay")) }
            }, s.optInt("loggedDays"), s.number("processedShare"))
        }
        return Week((0 until days.length()).mapNotNull { i ->
            days.optJSONObject(i)?.let { WeekDay(it.optString("day"), numbers(it.optJSONObject("totals"))) }
        }, json.optInt("loggedDays"), score)
    }

    /** "As usual": a meal eaten on several of the last days, offered at its time of day; null without one. */
    fun habit(day: String, nowEpoch: Long): Habit? {
        val json = call("food.habit", JSONObject().put("day", day).put("now", nowEpoch)) ?: return null
        return Habit(json.optString("kind"), json.optInt("days"), entries(json), json.text("motif"))
    }

    /** The evening sentence's observations for [day], read against the same goals as the plate and the card. */
    fun sentence(day: String, proteinGoalG: Double?, sex: String, age: Int, weightKg: Double?, heightCm: Double?, energyKcal: Double?): List<SentencePoint> {
        val args = JSONObject().put("day", day).put("sex", sex).put("age", age)
        proteinGoalG?.let { args.put("proteinGoalG", it) }; weightKg?.let { args.put("weightKg", it) }
        heightCm?.let { args.put("heightCm", it) }; energyKcal?.let { args.put("energyKcal", it) }
        val array = call("food.sentence", args)?.optJSONArray("points") ?: return emptyList()
        return (0 until array.length()).mapNotNull { i ->
            array.optJSONObject(i)?.let { SentencePoint(it.optString("nutrient"), it.optBoolean("plenty"), it.optBoolean("watch")) }
        }
    }
}
