package com.noop.core

import org.json.JSONArray
import org.json.JSONObject

/**
 * Fork (DX23876), plan "Topf aus Zutaten" 2026-12-16: food blocks from a cooking chat and meal-prep pots from the
 * shared core (`CoreFoodBlock.swift`, `FoodBlockImport`, `FoodPot`). Reading, matching, portions and the rest of a pot
 * all run in Swift; this only turns the JSON into Kotlin values. Blocking; call off the main thread.
 */
object CoreFoodBlock {
    /** One block line as matched: [status] is `sure`, `check` or `unresolved`; [item] the food chosen, if any. */
    data class Line(
        val original: String, val search: String?, val amount: Double?, val unit: String?, val pieceWord: String?,
        val brand: String?, val product: String?, val status: String, val reasons: List<String>,
        val item: CoreFood.Item?, val alternatives: List<CoreFood.Item>,
        /** The chat stated its own values (at least energy per 100 g), so "use the chat's values" can be offered. */
        val hasChatValues: Boolean = false,
    ) {
        val grams: Double? get() = if ((unit == "g" || unit == "ml") && (amount ?: 0.0) > 0) amount else null
    }

    /** A block with its figures. [json] is what goes back to the core to resolve a line or to log it. */
    data class Block(
        val json: JSONObject, val name: String, val servings: Double, val meal: String?, val eatenAt: Long?,
        val lines: List<Line>, val portionTotals: Map<String, Double>, val potTotals: Map<String, Double>,
        val allSure: Boolean, val loggable: Boolean, val toCheck: Int, val unresolved: Int,
    )

    data class Preview(val blocks: List<Block>, val chosen: Int, val issues: List<String>, val skipsPreview: Boolean)

    data class PotItem(val foodId: String?, val name: String, val grams: Double, val per100g: Map<String, Double>)
    data class Pot(val json: JSONObject, val id: String, val name: String, val servings: Double, val left: Double,
                   val items: List<PotItem>, val kcalPerPortion: Double)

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

    private fun line(json: JSONObject): Line {
        val l = json.optJSONObject("line") ?: JSONObject()
        val reasons = json.optJSONArray("reasons") ?: JSONArray()
        val alternatives = json.optJSONArray("alternatives") ?: JSONArray()
        return Line(
            l.optString("original"), l.text("search"), l.number("amount"), l.text("unit"), l.text("pieceWord"),
            l.text("brand"), l.text("product"), json.optString("status"),
            (0 until reasons.length()).map { reasons.optString(it) },
            json.optJSONObject("item")?.let(CoreFood::item),
            (0 until alternatives.length()).mapNotNull { alternatives.optJSONObject(it)?.let(CoreFood::item) },
            l.optJSONObject("check")?.number("kcal") != null,
        )
    }

    private fun block(json: JSONObject): Block {
        val b = json.optJSONObject("block") ?: JSONObject()
        val lines = json.optJSONArray("lines") ?: JSONArray()
        // What the core reads back: the block, its lines and its time, as it sent them.
        val back = JSONObject().put("block", b).put("lines", lines)
        json.number("eatenAt")?.let { back.put("eatenAt", it.toLong()) }
        return Block(
            back, b.optString("name"), b.optDouble("servings", 1.0), b.text("meal"), json.number("eatenAt")?.toLong(),
            (0 until lines.length()).mapNotNull { lines.optJSONObject(it)?.let(::line) },
            numbers(json.optJSONObject("portionTotals")), numbers(json.optJSONObject("potTotals")),
            json.optBoolean("allSure"), json.optBoolean("loggable"), json.optInt("toCheck"), json.optInt("unresolved"),
        )
    }

    private fun pot(json: JSONObject): Pot {
        val items = json.optJSONArray("items") ?: JSONArray()
        return Pot(json, json.optString("id"), json.optString("name"), json.optDouble("servings", 1.0),
                   json.optDouble("left", 0.0),
                   (0 until items.length()).mapNotNull { i ->
                       items.optJSONObject(i)?.let { PotItem(it.text("foodId"), it.optString("name"), it.optDouble("grams"), numbers(it.optJSONObject("per100g"))) }
                   }, json.optDouble("kcalPerPortion", 0.0))
    }

    /** The text the wearer copies into a chat app, in the app's language. */
    fun template(language: String): String = call("food.blockTemplate", JSONObject().put("language", language))?.optString("text") ?: ""

    /** Everything a pasted or shared text would log; nothing is written. [skipSwitch] is the wearer's
     *  "log sure blocks without a preview" ([com.noop.data.BackupSettingsBridge.FOOD_BLOCK_SKIP_PREVIEW]). */
    fun preview(text: String, skipSwitch: Boolean, nowEpoch: Long = System.currentTimeMillis() / 1000): Preview? {
        val json = call("food.blockPreview", JSONObject().put("text", text).put("skipSwitch", skipSwitch).put("now", nowEpoch)) ?: return null
        val blocks = json.optJSONArray("blocks") ?: JSONArray()
        val issues = json.optJSONArray("issues") ?: JSONArray()
        return Preview((0 until blocks.length()).mapNotNull { blocks.optJSONObject(it)?.let(::block) }, json.optInt("chosen"),
                       (0 until issues.length()).map { issues.optString(it) }, json.optBoolean("skipsPreview"))
    }

    /** The block with line [index] settled: [item] chosen and its [grams]. */
    fun resolve(block: Block, index: Int, item: CoreFood.Item, grams: Double): Block? =
        call("food.blockResolve", JSONObject().put("block", block.json).put("index", index).put("item", item.json).put("grams", grams))?.let(::block)

    /** The block without line [index]. */
    fun remove(block: Block, index: Int): Block? =
        call("food.blockRemove", JSONObject().put("block", block.json).put("index", index))?.let(::block)

    /** The chat's own values for line [index] as a food marked as estimated, null when the line states none. */
    fun chatValues(block: Block, index: Int): CoreFood.Item? =
        call("food.blockChatValues", JSONObject().put("block", block.json).put("index", index))?.let(CoreFood::item)

    /** Logs the block: a single plate as its foods, a pot by saving it (or filling the same pot kept already) and
     *  logging [servings] portions of it. The pot is null for a plate; the entries come back for Health Connect. */
    fun log(block: Block, servings: Double): Pair<Pot?, List<CoreFood.Entry>>? {
        val json = call("food.blockLog", JSONObject().put("block", block.json).put("servings", servings)) ?: return null
        return json.optJSONObject("pot")?.let(::pot) to CoreFood.entriesOf(json)
    }

    /** Every pot, the most recently changed first. */
    fun pots(): List<Pot> {
        val array = call("food.pots")?.optJSONArray("pots") ?: return emptyList()
        return (0 until array.length()).mapNotNull { array.optJSONObject(it)?.let(::pot) }
    }

    /** The name of every dish a logged portion can belong to, the hidden single plates' included. */
    fun dishNames(): Map<String, String> {
        val names = call("food.pots")?.optJSONObject("names") ?: return emptyMap()
        return names.keys().asSequence().associateWith { names.optString(it) }
    }

    /** The recipe ids of hidden single plates, the dishes the diary offers to keep. */
    fun hiddenDishIds(): Set<String> {
        val array = call("food.pots")?.optJSONArray("hidden") ?: return emptySet()
        return (0 until array.length()).map { array.optString(it) }.toSet()
    }

    /** Keeps a single plate's dish (core `FoodPot.keepDish`): named [name], as [servings] plates like it. */
    fun keepDish(entryIds: List<String>, name: String, servings: Double): Pot? =
        call("food.potKeepDish", JSONObject().put("ids", org.json.JSONArray(entryIds)).put("name", name)
            .put("servings", servings))?.optJSONObject("pot")?.let(::pot)

    /** Logs [servings] portions of a pot at [atEpoch]; the pot counts them off. */
    fun logPortion(potId: String, servings: Double, atEpoch: Long, meal: String?): List<CoreFood.Entry> {
        val args = JSONObject().put("id", potId).put("servings", servings).put("at", atEpoch)
        meal?.let { args.put("meal", it) }
        return call("food.potLog", args)?.let { CoreFood.entriesOf(it) } ?: emptyList()
    }

    /** Removes one logged portion whole and gives it back to its pot; the removed entries come back. */
    fun deletePortion(portionId: String): List<CoreFood.Entry> =
        call("food.portionDelete", JSONObject().put("portionId", portionId))?.let { CoreFood.entriesOf(it, "removed") } ?: emptyList()

    /** Every entry of the logged portions [portionIds], as stored now (one meal per portion in Health Connect). */
    fun portionEntries(portionIds: Collection<String>): List<CoreFood.Entry> =
        call("food.portionEntries", JSONObject().put("portionIds", org.json.JSONArray(portionIds.toList())))
            ?.let { CoreFood.entriesOf(it) } ?: emptyList()

    /** The pot cooked again: every portion is there once more. */
    fun refill(potId: String): Pot? = call("food.potRefill", JSONObject().put("id", potId))?.optJSONObject("pot")?.let(::pot)

    /** Logged ingredients become a pot of [servings] portions; they leave the day and come back for Health Connect. */
    fun split(name: String, ids: List<String>, servings: Double): Pair<Pot, List<CoreFood.Entry>>? {
        val json = call("food.potSplit", JSONObject().put("name", name).put("ids", JSONArray(ids)).put("servings", servings)) ?: return null
        return pot(json.getJSONObject("pot")) to CoreFood.entriesOf(json, "removed")
    }

    /** How many portions were logged from a pot, for "Also adjust the N portions already logged?". */
    fun loggedPortions(potId: String): Int = call("food.potLoggedPortions", JSONObject().put("id", potId))?.optInt("portions") ?: 0

    /** Changes a pot; with [restate], every portion already logged follows it. Saved and removed entries come back. */
    fun change(pot: Pot, restate: Boolean): Pair<List<CoreFood.Entry>, List<CoreFood.Entry>>? {
        val json = call("food.potChange", JSONObject().put("pot", pot.json).put("restate", restate)) ?: return null
        return CoreFood.entriesOf(json, "saved") to CoreFood.entriesOf(json, "removed")
    }

    /** [pot] as the wearer edited it: a new name and portion count, and the amount of every ingredient kept (by its
     *  index in [Pot.items]); ingredients left out of [grams] are dropped. Only shapes the JSON for [change]. */
    fun edited(pot: Pot, name: String, servings: Double, grams: Map<Int, Double>): Pot {
        val source = pot.json.optJSONArray("items") ?: JSONArray()
        val items = JSONArray()
        for (index in 0 until source.length()) {
            val amount = grams[index] ?: continue
            val item = source.optJSONObject(index) ?: continue
            items.put(JSONObject(item.toString()).put("grams", amount))
        }
        val json = JSONObject(pot.json.toString()).put("name", name).put("servings", servings).put("items", items)
        return pot(json)
    }

    fun deletePot(potId: String): Boolean = call("food.potDelete", JSONObject().put("id", potId))?.optBoolean("ok") ?: false
}
