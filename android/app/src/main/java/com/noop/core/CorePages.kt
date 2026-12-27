package com.noop.core

import org.json.JSONObject

/**
 * Fork (DX23876): the app's pages as the shared core names them (`pages.all`, the Swift `AppPages`, which the iPhone reads
 * too): the search's names and words, and every tab's "All in" list in order, in the app's language. Kotlin adds the
 * symbol and opens the page.
 */
object CorePages {
    /** What decides whether some rows are there. */
    data class Switches(val cycle: Boolean, val ageless: Boolean, val dailyRhythm: Boolean, val beatToBeat: Boolean, val coach: Boolean)

    class Page(val title: String, val keywords: List<String>)
    /** [topic] and [hue] are `MenuTopic` and `MenuHue` names; [hue] stands in where the group already shows the topic's. */
    class Row(val id: String, val title: String, val subtitle: String, val topic: String, val hue: String?)
    class Group(val title: String?, val rows: List<Row>)
    class Table(val search: Map<String?, Page>, val lists: Map<String, List<Group>>)

    @Volatile private var kept: Pair<Switches, Table>? = null

    /** Forgets the names after a change of language ([com.noop.ui.AppLanguagePrefs.applyToCore]). */
    fun reset() { kept = null }

    /** The table last read for [switches], for a page that is drawn before the core is asked. */
    fun cached(switches: Switches): Table? = kept?.takeIf { it.first == switches }?.second

    /** Asks the core; null when it is not in this build. Not for the main thread. */
    fun load(switches: Switches): Table? {
        cached(switches)?.let { return it }
        val json = CoreMath.call("pages.all", JSONObject().put("cycle", switches.cycle).put("ageless", switches.ageless)
            .put("dailyRhythm", switches.dailyRhythm).put("beatToBeat", switches.beatToBeat).put("coach", switches.coach)) ?: return null
        return parse(json).also { kept = switches to it }
    }

    internal fun parse(json: JSONObject): Table {
        val search = LinkedHashMap<String?, Page>()
        json.objects("search").forEach { p ->
            val words = p.getJSONArray("keywords")
            search[p.getString("id")] = Page(p.getString("title"), (0 until words.length()).map(words::getString))
        }
        val lists = json.getJSONObject("lists")
        return Table(search, lists.keys().asSequence().associateWith { tab ->
            lists.objects(tab).map { g ->
                Group(g.text("title"), g.objects("rows").map {
                    Row(it.getString("id"), it.getString("title"), it.getString("subtitle"), it.getString("topic"), it.text("hue"))
                })
            }
        })
    }

    private fun JSONObject.objects(key: String): List<JSONObject> = getJSONArray(key).let { a -> (0 until a.length()).map(a::getJSONObject) }
    private fun JSONObject.text(key: String): String? = if (isNull(key)) null else getString(key)
}
