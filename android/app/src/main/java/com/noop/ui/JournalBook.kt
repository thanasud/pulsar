package com.noop.ui

import android.content.Context
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.DragHandle
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Brush
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Accessibility
import androidx.compose.material.icons.rounded.Air
import androidx.compose.material.icons.rounded.AutoFixHigh
import androidx.compose.material.icons.rounded.Autorenew
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.Cake
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.CheckCircleOutline
import androidx.compose.material.icons.rounded.CleanHands
import androidx.compose.material.icons.rounded.Coffee
import androidx.compose.material.icons.rounded.DarkMode
import androidx.compose.material.icons.rounded.DirectionsCar
import androidx.compose.material.icons.rounded.DirectionsRun
import androidx.compose.material.icons.rounded.Eco
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.EditNote
import androidx.compose.material.icons.rounded.ExpandLess
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.Fastfood
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.Flag
import androidx.compose.material.icons.rounded.FormatListBulleted
import androidx.compose.material.icons.rounded.FormatListNumbered
import androidx.compose.material.icons.rounded.Grain
import androidx.compose.material.icons.rounded.Healing
import androidx.compose.material.icons.rounded.Hearing
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material.icons.rounded.Hotel
import androidx.compose.material.icons.rounded.Landscape
import androidx.compose.material.icons.rounded.Layers
import androidx.compose.material.icons.rounded.Lightbulb
import androidx.compose.material.icons.rounded.LocalFireDepartment
import androidx.compose.material.icons.rounded.LocalHospital
import androidx.compose.material.icons.rounded.Medication
import androidx.compose.material.icons.rounded.MenuBook
import androidx.compose.material.icons.rounded.MonitorHeart
import androidx.compose.material.icons.rounded.Park
import androidx.compose.material.icons.rounded.People
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.PhoneIphone
import androidx.compose.material.icons.rounded.Psychology
import androidx.compose.material.icons.rounded.RadioButtonChecked
import androidx.compose.material.icons.rounded.Restaurant
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.material.icons.rounded.SelfImprovement
import androidx.compose.material.icons.rounded.SentimentSatisfied
import androidx.compose.material.icons.rounded.ShoppingBag
import androidx.compose.material.icons.rounded.Spa
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material.icons.rounded.Thermostat
import androidx.compose.material.icons.rounded.TrendingUp
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Verified
import androidx.compose.material.icons.rounded.VolumeUp
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material.icons.rounded.WaterDrop
import androidx.compose.material.icons.rounded.WbSunny
import androidx.compose.material.icons.rounded.WbTwilight
import androidx.compose.material.icons.rounded.WineBar
import androidx.compose.material.icons.rounded.AccessibilityNew
import androidx.compose.material.icons.rounded.Bathtub
import androidx.compose.material.icons.rounded.Battery2Bar
import androidx.compose.material.icons.rounded.Checklist
import androidx.compose.material.icons.rounded.Cloud
import androidx.compose.material.icons.rounded.EventAvailable
import androidx.compose.material.icons.rounded.FitnessCenter
import androidx.compose.material.icons.rounded.Flight
import androidx.compose.material.icons.rounded.Forum
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.Laptop
import androidx.compose.material.icons.rounded.Luggage
import androidx.compose.material.icons.rounded.Masks
import androidx.compose.material.icons.rounded.NightsStay
import androidx.compose.material.icons.rounded.PanTool
import androidx.compose.material.icons.rounded.PersonalInjury
import androidx.compose.material.icons.rounded.Pets
import androidx.compose.material.icons.rounded.SetMeal
import androidx.compose.material.icons.rounded.SmokingRooms
import androidx.compose.material.icons.rounded.Vaccines
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material.icons.rounded.WbIncandescent
import androidx.compose.material.icons.rounded.Work
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.foundation.BorderStroke
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.R
import com.noop.analytics.ClockFormat
import com.noop.core.CoreJournal
import java.time.LocalDate
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.time.format.TextStyle
import java.util.Locale
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// The journal on Android (journal plan 2026-12-07): the day page, what it went with, and the morning sheet, as the
// iPhone's JournalDayCard, JournalEffectsSection and JournalMorningSheet. Every rule is the core's (`CoreJournal`);
// this holds what the screen shows and runs the writes. Analysis migration required: no.

/** Native answers from before the journal plan were written under this source id; the strip still reads them. */
const val JOURNAL_DEVICE_ID = "noop-journal"

/** The journal day [daysBack] days before today's journal day (after midnight before sleep is still the evening). */
internal fun journalDayKey(daysBack: Long = 0L): String =
    LocalDate.parse(journalToday()).minusDays(daysBack).toString()

/** The journal page's state: the page, its sets and hints, the day's intakes, and the stored comparisons. */
@Stable
class JournalBookState(private val context: Context, private val scope: CoroutineScope) {
    var page by mutableStateOf<CoreJournal.Page?>(null); private set
    var stacks by mutableStateOf<List<CoreJournal.Stack>>(emptyList()); private set
    var hints by mutableStateOf<List<CoreJournal.Hint>>(emptyList()); private set
    var progress by mutableStateOf<List<CoreJournal.Progress>>(emptyList()); private set
    var unsorted by mutableStateOf<List<CoreJournal.Unsorted>>(emptyList()); private set
    /** The day's intakes by entry id, one chip each under a yes. */
    var intakes by mutableStateOf<Map<String, List<CoreJournal.Intake>>>(emptyMap()); private set
    /** The intakes as stored, before those waiting on the undo bar are left out of [intakes]. */
    private var storedIntakes: Map<String, List<CoreJournal.Intake>> = emptyMap()
    /** Intakes whose removal waits on the shared undo bar (decision 7, 2026-12-17). */
    private var hiddenIntakes: Set<String> = emptySet()
    /** The undo bar of every journal screen that shows this state (`ForgeUndoBarHost(journal.undo)`). */
    val undo = com.noop.ui.forge.ForgeUndoState(context.applicationContext)
    /** Every entry's question wordings (after merges), for "Asked as" and the wordings list. */
    var askedAs by mutableStateOf<Map<String, List<CoreJournal.AskedAs>>>(emptyMap()); private set
    /** The asked entries that tell least, first. */
    var leastDifference by mutableStateOf<List<String>>(emptyList()); private set
    /** The entries the larger catalogue added. */
    var newInCatalogue by mutableStateOf<List<String>>(emptyList()); private set
    /** This week's entries worth adding, without those already asked. */
    var suggestions by mutableStateOf<List<CoreJournal.AddSuggestion>>(emptyList()); private set
    /** The stored effects: the last 90 days, or all days when those hold nothing to show. */
    var effects by mutableStateOf<List<CoreJournal.Effect>>(emptyList()); private set
    var bodyCards by mutableStateOf<CoreJournal.Cards?>(null); private set
    var feelingCards by mutableStateOf<CoreJournal.Cards?>(null); private set
    var week by mutableStateOf<CoreJournal.Week?>(null); private set
    var busy by mutableStateOf(false); private set
    /** Counts the writes, so a screen that derives something from the journal knows when to catch up. */
    var revision by mutableIntStateOf(0); private set
    var day by mutableStateOf(""); private set

    val entries: Map<String, CoreJournal.Entry> get() = page?.byId ?: emptyMap()

    private class LoadedHistory(
        val hints: List<CoreJournal.Hint>, val progress: List<CoreJournal.Progress>,
        val unsorted: List<CoreJournal.Unsorted>, val effects: List<CoreJournal.Effect>, val body: CoreJournal.Cards?,
        val feelings: CoreJournal.Cards?, val week: CoreJournal.Week?, val askedAs: Map<String, List<CoreJournal.AskedAs>>,
        val least: List<String>, val newIn: List<String>,
    )

    /** What the history part was last read for: a day switch reuses it while nothing was written, here or by the
     *  core's other writers (a rescore, Today's day check, the coach), as iOS keys on `refreshSeq`. */
    private data class HistoryKey(val today: String, val revision: Int, val data: Long = com.noop.core.CoreShadow.dataRevision.value)
    private var historyKey: HistoryKey? = null
    private var historyJob: Job? = null

    /**
     * Opens a day: the day's own part first, so the page is there at once, then the part read over the whole history
     * (effects, hints, wordings, the week), as on the iPhone.
     */
    suspend fun load(day: String) {
        this.day = day
        if (!loadDay()) return
        val key = HistoryKey(journalToday(), revision)
        if (key == historyKey) return
        historyJob?.cancel()
        loadHistory(key)
    }

    /** The day's own part: its rows, sets and intakes. Cheap: the core reads the last 90 days for it. */
    private suspend fun loadDay(): Boolean {
        val d = day
        val c = context
        val (page, stacks, intakes) = withContext(Dispatchers.IO) {
            Triple(CoreJournal.page(c, d), CoreJournal.stacks(c), CoreJournal.intakes(c, d))
        }
        if (this.day != d) return false
        this.page = page; this.stacks = stacks; this.storedIntakes = intakes
        publishIntakes()
        val active = page?.entries?.filter { it.active }?.map { it.id }?.toSet() ?: emptySet()
        suggestions = storedSuggestions().filter { it.behaviourId !in active }
        return true
    }

    /** The history part, read off the main thread and published together. */
    private suspend fun loadHistory(key: HistoryKey) {
        val d = day
        val c = context
        val loaded = withContext(Dispatchers.IO) {
            val effects = CoreJournal.effects(c)
            val window = if (effects.any { it.shown }) "90" else "all"
            LoadedHistory(CoreJournal.hints(c, d), CoreJournal.progress(c), CoreJournal.unsorted(c), effects,
                CoreJournal.cards(c, false, window), CoreJournal.cards(c, true, window), CoreJournal.week(c),
                CoreJournal.askedAs(c), CoreJournal.leastDifference(c, d), CoreJournal.newInCatalogue(c))
        }
        hints = loaded.hints; progress = loaded.progress; unsorted = loaded.unsorted; effects = loaded.effects
        bodyCards = loaded.body; feelingCards = loaded.feelings; week = loaded.week; askedAs = loaded.askedAs
        leastDifference = loaded.least; newInCatalogue = loaded.newIn
        historyKey = key
    }

    /**
     * After a write the history part follows in the background once the taps pause: filling in a day is a run of
     * taps, and each one used to wait for every read over the whole journal before the page answered.
     */
    private fun scheduleHistory() {
        historyJob?.cancel()
        historyJob = scope.launch {
            delay(1_200)
            loadHistory(HistoryKey(journalToday(), revision))
        }
    }

    /** Opens [day] and reads the history part again, after a write made outside this state (the experiment's mark). */
    suspend fun reload(day: String) {
        historyKey = null
        load(day)
    }

    /** Runs one write against the store and re-reads the day; the rest follows in the background. */
    suspend fun writeNow(body: (Context) -> Unit) {
        busy = true
        val d = day
        withContext(Dispatchers.IO) { runCatching { body(context) } }
        com.noop.notif.JournalReminder.noteLogged(context, d)
        revision++
        loadDay()
        busy = false
        scheduleHistory()
    }

    /** Runs one write against the store, then re-reads the page. */
    fun write(after: () -> Unit = {}, body: (Context) -> Unit) {
        scope.launch { writeNow(body); after() }
    }

    fun answer(id: String, yes: Boolean, amount: Double? = null, unit: String? = null, minute: Int? = null,
               duration: Double? = null, scale: Int? = null, origin: String = "new") {
        val d = day
        write { CoreJournal.answer(it, d, id, yes, amount, unit, minute, duration, scale, origin) }
    }

    suspend fun answerNow(id: String, yes: Boolean, amount: Double?, unit: String?, minute: Int?, duration: Double?,
                          origin: String) {
        val d = day
        writeNow { CoreJournal.answer(it, d, id, yes, amount, unit, minute, duration, null, origin) }
    }

    suspend fun addIntakeNow(id: String, amount: Double?, unit: String?, minute: Int?, duration: Double?) {
        val d = day
        writeNow { CoreJournal.addIntake(it, d, id, amount, unit, minute, duration) }
    }

    suspend fun updateIntakeNow(id: String, amount: Double?, unit: String?, minute: Int?, duration: Double?) =
        writeNow { CoreJournal.updateIntake(it, id, amount, unit, minute, duration) }

    suspend fun removeIntakeNow(id: String) = writeNow { CoreJournal.removeIntake(it, id) }

    private fun publishIntakes() {
        intakes = if (hiddenIntakes.isEmpty()) storedIntakes
                  else storedIntakes.mapValues { (_, list) -> list.filter { it.id !in hiddenIntakes } }.filterValues { it.isNotEmpty() }
    }

    /**
     * The intake leaves the page at once and is removed when the undo bar goes (decision 7, 2026-12-17; iOS
     * `JournalBookModel.removeIntakeWithUndo`). Undo shows it again as it was; a removal that fails shows it again and
     * says so.
     */
    fun removeIntakeWithUndo(id: String, label: String) {
        hiddenIntakes = hiddenIntakes + id
        publishIntakes()
        undo.offer(context.getString(R.string.forge_b_removed, label),
                   failure = context.getString(R.string.forge_b_not_removed_intake),
                   undo = { hiddenIntakes = hiddenIntakes - id; publishIntakes() },
                   commit = {
                       var removed = false
                       writeNow { removed = CoreJournal.removeIntake(it, id) }
                       hiddenIntakes = hiddenIntakes - id
                       publishIntakes()
                       removed
                   })
    }

    fun clear(id: String) { val d = day; write { CoreJournal.clear(it, d, id) } }
    fun confirmAll() { val d = day; write { CoreJournal.confirmAll(it, d) } }
    fun restNo() { val d = day; write { CoreJournal.restNo(it, d) } }

    fun apply(stack: CoreJournal.Stack) {
        val d = day
        val minute = if (d == journalToday()) minuteNow() else null
        write { CoreJournal.applyStack(it, stack.id, d, minute) }
    }

    fun save(stack: CoreJournal.Stack) = write { CoreJournal.saveStack(it, stack) }
    fun deleteStack(id: String) = write { CoreJournal.deleteStack(it, id) }
    fun setActive(id: String, on: Boolean) = write { CoreJournal.setting(it, id) { put("active", on) } }
    fun setSection(id: String, mostlySame: Boolean) =
        write { CoreJournal.setting(it, id) { put("section", if (mostlySame) "mostlySame" else "daily") } }
    fun setCoachPrivate(id: String, on: Boolean) = write { CoreJournal.setting(it, id) { put("coachPrivate", on) } }
    fun setAutoMissingIsNo(id: String, on: Boolean) = write { CoreJournal.setting(it, id) { put("autoMissingIsNo", on) } }

    fun create(own: CoreJournal.OwnEntry, onCreated: (String) -> Unit = {}) {
        var id: String? = null
        write(after = { id?.let(onCreated) }) { id = CoreJournal.create(it, own) }
    }

    fun decide(wording: String, behaviourId: String?, qualifier: String? = null) =
        write { CoreJournal.decide(it, wording, behaviourId, qualifier) }

    /** The tidy-up's batch: every ticked wording to one entry, or left out. */
    fun decide(wordings: List<String>, behaviourId: String?, qualifier: String? = null) =
        write { CoreJournal.decideMany(it, wordings, behaviourId, qualifier) }

    fun apply(suggestions: List<CoreJournal.Suggestion>) = write { CoreJournal.cleanupApply(it, suggestions) }

    fun release(wording: String) = write { CoreJournal.release(it, wording) }
    fun merge(id: String, into: String) = write { CoreJournal.merge(it, id, into) }
    fun split(id: String) = write { CoreJournal.split(it, id) }
    fun catalogueSeen() = write { CoreJournal.catalogueSeen(it) }

    suspend fun history(id: String): List<CoreJournal.Day> = withContext(Dispatchers.IO) { CoreJournal.history(context, id) }

    // MARK: Suggestions

    private fun storedSuggestions(): List<CoreJournal.AddSuggestion> {
        val text = NoopPrefs.of(context).getString(SUGGESTIONS_KEY, null) ?: return emptyList()
        return runCatching {
            val a = org.json.JSONArray(text)
            (0 until a.length()).mapNotNull { a.optJSONObject(it)?.let(CoreJournal.AddSuggestion::from) }
        }.getOrDefault(emptyList())
    }

    /** Makes this week's suggestions when a new set is due: from the coach's cheap model when the coach is on,
     *  otherwise computed. Kept until the next set, so the same two show all week. A failed call stores nothing. */
    suspend fun refreshSuggestions() {
        val c = context
        val made = withContext(Dispatchers.IO) {
            if (!CoreJournal.suggestDue(c)) return@withContext null
            val list = if (CoreJournal.coachReady(c)) CoreJournal.coachSuggest(c) else CoreJournal.suggestComputed(c)
            list?.also { l ->
                NoopPrefs.of(c).edit().putString(SUGGESTIONS_KEY, org.json.JSONArray(l.map { it.json() }).toString()).apply()
                CoreJournal.suggestMarkSet(c)
            }
        } ?: return
        val active = entries.values.filter { it.active }.map { it.id }.toSet()
        suggestions = made.filter { it.behaviourId !in active }
    }

    private fun dropSuggestion(id: String) {
        suggestions = suggestions.filter { it.behaviourId != id }
        val left = storedSuggestions().filter { it.behaviourId != id }
        NoopPrefs.of(context).edit().putString(SUGGESTIONS_KEY, org.json.JSONArray(left.map { it.json() }).toString()).apply()
    }

    fun accept(s: CoreJournal.AddSuggestion) { dropSuggestion(s.behaviourId); write { CoreJournal.suggestAccept(it, s) } }
    fun decline(s: CoreJournal.AddSuggestion) { dropSuggestion(s.behaviourId); write { CoreJournal.suggestDecline(it, s.behaviourId) } }

    companion object {
        /** How many days back the page can be filled in (the core's `canEdit` says the same for each page). */
        const val DAYS_BACK = 3
        private const val SUGGESTIONS_KEY = "journal.suggestions.current"

        fun day(offset: Int): String = journalDayKey(offset.toLong())

        fun minuteNow(time: LocalTime = LocalTime.now()): Int = time.hour * 60 + time.minute
    }
}

@Composable
fun rememberJournalBookState(): JournalBookState {
    val context = LocalContext.current.applicationContext
    val scope = rememberCoroutineScope()
    return remember { JournalBookState(context, scope) }
}

/** What the entry sheet opens on: the entry as a whole, one intake of it, or a new one. */
internal sealed interface JournalFocus {
    data object Entry : JournalFocus
    data class Intake(val id: String) : JournalFocus
    data object New : JournalFocus
}

internal data class JournalEditTarget(val row: CoreJournal.Row, val focus: JournalFocus = JournalFocus.Entry)

/** Which list "What to ask" opens on. */
internal enum class JournalCatalogMode { All, NewInCatalogue, LeastDifference }

// MARK: - Day page

/**
 * The journal for one day: a calm header with the day and a ring of what is answered, the day check as five faces
 * per feeling, then every entry as a row of its own grouped by category, "Mostly the same" folded at the bottom, the
 * hint with its buttons, and the two taps a normal day needs. As the iPhone's JournalDayCard.
 */
@Composable
fun JournalDayCard(
    state: JournalBookState,
    dayOffset: Int,
    onDayOffset: (Int) -> Unit,
    fixedDay: Boolean = false,
    /** Changes when the host's "today" moves, so a page left open over midnight re-reads. */
    dayAnchor: String = journalToday(),
    /** A title in place of the day's name, for a host that asks a question ("How was yesterday?"). */
    title: String? = null,
    /** One short line under the title, in place of the date. */
    subtitle: String? = null,
    /** Entries the host asks itself, right beside this card: they count in the ring but are not asked again here. */
    askedElsewhere: Set<String> = emptySet(),
) {
    var editing by remember { mutableStateOf<JournalEditTarget?>(null) }
    var catalogMode by remember { mutableStateOf<JournalCatalogMode?>(null) }
    var showTidyUp by remember { mutableStateOf(false) }
    var editingStack by remember { mutableStateOf<CoreJournal.Stack?>(null) }
    var showMostlySame by remember { mutableStateOf(false) }

    LaunchedEffect(dayOffset, dayAnchor) {
        state.load(JournalBookState.day(dayOffset))
        if (!fixedDay) state.refreshSuggestions()
    }

    fun newStack() {
        editingStack = CoreJournal.Stack(java.util.UUID.randomUUID().toString(), "", emptyList(), state.stacks.size,
            System.currentTimeMillis() / 1000)
    }

    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        val page = state.page
        if (page == null) {
            Box(Modifier.fillMaxWidth().heightIn(min = 200.dp), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = Palette.accent, modifier = Modifier.size(24.dp))
            }
            return@Column
        }
        JournalCard {
            DayHeader(page, title ?: journalDayTitle(dayOffset), subtitle ?: journalDateLine(page.day))
            if (!fixedDay) DayPills(dayOffset, onDayOffset)
        }
        JournalCard {
            Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                page.dayCheck.forEach { row -> ScaleRow(state, row, page.canEdit) }
            }
        }
        if (state.stacks.isNotEmpty()) JournalCard { StackRow(state, onEdit = { editingStack = it }, onNew = ::newStack) }
        val groups = page.groups.map { it to it.rows.filter { row -> row.id !in askedElsewhere } }.filter { it.second.isNotEmpty() }
        groups.forEach { (group, rows) ->
            val tint = JournalTint.category(group.category)
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                JournalOverline(group.name, JournalTint.symbol(group.category),
                    Modifier.padding(horizontal = 4.dp).padding(top = 8.dp),
                    symbolTint = JournalTint.menuSymbol(group.category))
                Tiles(state, rows, tint, page) { editing = it }
            }
        }
        if (page.mostlySame.isNotEmpty()) {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                val turn by animateFloatAsState(if (showMostlySame) 180f else 0f)
                Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).clickable { showMostlySame = !showMostlySame },
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    JournalOverline(stringResource(R.string.jb_mostly_same), Icons.Rounded.DragHandle,
                        Modifier.weight(1f))
                    Text(page.mostlySame.size.toString(), style = NoopType.subhead, color = Palette.textTertiary)
                    Icon(Icons.Rounded.ExpandMore, contentDescription = null, tint = Palette.textTertiary,
                        modifier = Modifier.size(18.dp).rotate(turn))
                }
                AnimatedVisibility(showMostlySame) {
                    Tiles(state, page.mostlySame, Palette.textSecondary, page) { editing = it }
                }
            }
        }
        // Below the questions: the morning's task comes first, and the hint sits beside the actions that act on it.
        HintCard(state, openCatalog = { catalogMode = it }, openTidyUp = { showTidyUp = true })
        Actions(state, page)
        Footer(state, openCatalog = { catalogMode = JournalCatalogMode.All }, newStack = ::newStack,
            openTidyUp = { showTidyUp = true })
    }

    editing?.let { target -> JournalEntryEditor(state, target.row, target.focus) { editing = null } }
    catalogMode?.let { mode -> JournalCatalogSheet(state, mode) { catalogMode = null } }
    if (showTidyUp) JournalTidyUpSheet(state) { showTidyUp = false }
    editingStack?.let { stack -> JournalStackEditor(state, stack) { editingStack = null } }
}

/** "Today", "Yesterday", then the weekday in full. */
@Composable
internal fun journalDayTitle(offset: Int): String = when (offset) {
    0 -> stringResource(R.string.jb_today)
    1 -> stringResource(R.string.jb_yesterday)
    else -> LocalDate.parse(JournalBookState.day(offset)).dayOfWeek.getDisplayName(TextStyle.FULL, Locale.getDefault())
        .replaceFirstChar { it.titlecase(Locale.getDefault()) }
}

/** "Today", "Yesterday", then the short weekday. */
@Composable
internal fun journalDayLabel(offset: Int): String = when (offset) {
    0 -> stringResource(R.string.jb_today)
    1 -> stringResource(R.string.jb_yesterday)
    else -> LocalDate.parse(JournalBookState.day(offset)).dayOfWeek.getDisplayName(TextStyle.SHORT, Locale.getDefault())
}

/** The weekday, the day and the month, as the iPhone's date line. */
internal fun journalDateLine(day: String): String = runCatching {
    val locale = Locale.getDefault()
    val pattern = android.text.format.DateFormat.getBestDateTimePattern(locale, "EEEEdMMMM")
    LocalDate.parse(day).format(DateTimeFormatter.ofPattern(pattern, locale))
}.getOrDefault(day)

@Composable
private fun DayHeader(page: CoreJournal.Page, title: String, subtitle: String) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(title, style = NoopType.title1, fontWeight = FontWeight.SemiBold, color = Palette.textPrimary)
            Text(subtitle, style = NoopType.subhead, color = Palette.textSecondary)
        }
        JournalProgressRing(page.answered, page.asked, stringResource(R.string.jb_answered_of, page.answered, page.asked))
    }
}

/** The days that can still be filled in, newest first, as quiet pills. */
@Composable
private fun DayPills(selected: Int, onSelect: (Int) -> Unit) {
    val label = stringResource(R.string.jb_journal_day)
    Row(Modifier.semantics { contentDescription = label }, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        (0..JournalBookState.DAYS_BACK).forEach { offset ->
            val on = offset == selected
            Box(Modifier.clip(RoundedCornerShape(50)).background(if (on) Palette.textPrimary else Palette.surfaceInset)
                    .clickable { onSelect(offset) }.heightIn(min = 32.dp).padding(horizontal = 12.dp)
                    .semantics { this.selected = on },
                contentAlignment = Alignment.Center) {
                Text(journalDayLabel(offset), style = NoopType.footnote,
                    fontWeight = if (on) FontWeight.SemiBold else FontWeight.Normal,
                    color = if (on) Palette.surfaceBase else Palette.textSecondary, maxLines = 1)
            }
        }
    }
}

// MARK: Hints

/** One hint and the buttons that act on it, so a hint is never only a remark. */
private class HintItem(val text: String, val actions: List<Pair<String, () -> Unit>> = emptyList())

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun HintCard(state: JournalBookState, openCatalog: (JournalCatalogMode) -> Unit, openTidyUp: () -> Unit) {
    val context = LocalContext.current
    val items = state.hints.mapNotNull { hint ->
        val name = hint.behaviourId?.let { journalName(state, it) } ?: ""
        val n = hint.count ?: 0
        when (hint.kind) {
            "welcomeBack" -> HintItem(context.getString(R.string.jb_hint_welcome_back))
            "unsorted" -> HintItem(context.resources.getQuantityString(R.plurals.jb_hint_unsorted, n, n),
                listOf(context.getString(R.string.jb_tidy_up) to openTidyUp))
            "newInCatalogue" -> HintItem(context.resources.getQuantityString(R.plurals.jb_hint_new_in_catalogue, n, n),
                listOf(context.getString(R.string.jb_show_them) to { openCatalog(JournalCatalogMode.NewInCatalogue); state.catalogueSeen() },
                    context.getString(R.string.jb_not_now) to { state.catalogueSeen() }))
            "manyQuestions" -> HintItem(context.getString(R.string.jb_hint_many_questions, n),
                listOf(context.getString(R.string.jb_show_least) to { openCatalog(JournalCatalogMode.LeastDifference) }))
            "weekdayPattern" -> HintItem(context.getString(R.string.jb_hint_weekday, name))
            "mostlyCarried" -> HintItem(context.getString(R.string.jb_hint_carried, name))
            "unchanged" -> HintItem(context.getString(R.string.jb_hint_unchanged, name),
                listOf(context.getString(R.string.jb_move_mostly_same) to { hint.behaviourId?.let { state.setSection(it, true) }; Unit }))
            "unchangedSeveral" -> HintItem(context.resources.getQuantityString(R.plurals.jb_hint_unchanged_several, n, n),
                listOf(context.getString(R.string.jb_show_them) to { openCatalog(JournalCatalogMode.LeastDifference) }))
            else -> null
        }
    }
    if (items.isEmpty()) return
    JournalCard(wash = Palette.metricAmber) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
            Icon(Icons.Rounded.Lightbulb, contentDescription = null, tint = Palette.metricAmber, modifier = Modifier.size(16.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                items.forEach { item ->
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(item.text, style = NoopType.footnote, color = Palette.textSecondary)
                        if (item.actions.isNotEmpty()) {
                            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                item.actions.forEachIndexed { index, (label, run) ->
                                    JournalCapsule(label, if (index == 0) Palette.metricAmber.copy(alpha = 0.24f) else Palette.surfaceInset,
                                        onClick = run)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: Day check

@Composable
internal fun ScaleRow(state: JournalBookState, row: CoreJournal.Row, canEdit: Boolean) {
    val entry = state.entries[row.id]
    // The good end sits on the right on every scale: tension's calm end is its lowest step, so it runs reversed.
    val steps = (entry?.steps ?: emptyList()).let { if (row.id in JournalTint.lowIsGood) it.reversed() else it }
    val chosen = steps.firstOrNull { it.value == row.scale }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(entry?.name ?: row.id, style = NoopType.body, fontWeight = FontWeight.SemiBold,
                color = Palette.textPrimary, modifier = Modifier.weight(1f))
            if (chosen != null) {
                Text(chosen.word, style = NoopType.footnote, fontWeight = FontWeight.SemiBold,
                    color = JournalTint.step(row.id, chosen.value))
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            steps.forEach { step ->
                val on = row.scale == step.value
                val dim = row.scale != null && !on
                // Colour only on the chosen step: before a choice the steps are one quiet set.
                val color = if (on) JournalTint.step(row.id, step.value) else Palette.textSecondary
                val label = "${entry?.name ?: row.id}: ${step.word}"
                Box(Modifier.weight(1f).heightIn(min = 44.dp).clip(RoundedCornerShape(12.dp))
                        .background(if (on) color.copy(alpha = 0.24f) else Palette.surfaceInset)
                        .then(if (on) Modifier.journalEdge(color.copy(alpha = 0.7f), 12.dp) else Modifier)
                        .clickable(enabled = canEdit) {
                            if (on) state.clear(row.id) else state.answer(row.id, yes = true, scale = step.value)
                        }
                        .semantics { contentDescription = label; selected = on },
                    contentAlignment = Alignment.Center) {
                    Box(Modifier.alpha(if (dim) 0.5f else 1f)) { JournalScaleGlyph(row.id, step.value, color) }
                }
            }
        }
    }
}

// MARK: Sets

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun StackRow(state: JournalBookState, onEdit: (CoreJournal.Stack) -> Unit, onNew: () -> Unit) {
    val logsHint = stringResource(R.string.jb_set_logs_all)
    val context = LocalContext.current
    JournalOverline(stringResource(R.string.jb_your_sets), Icons.Rounded.Layers)
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        state.stacks.forEach { stack ->
            var menu by remember { mutableStateOf(false) }
            Box {
                Column(Modifier.clip(RoundedCornerShape(12.dp)).background(Palette.accent.copy(alpha = 0.14f))
                        .combinedClickable(onClickLabel = logsHint, onLongClick = { menu = true }) { state.apply(stack) }
                        .heightIn(min = 44.dp).padding(horizontal = 12.dp, vertical = 8.dp),
                    verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(stack.name, style = NoopType.body, fontWeight = FontWeight.SemiBold, color = Palette.textPrimary)
                    Text(context.resources.getQuantityString(R.plurals.jb_entries_count, stack.items.size, stack.items.size),
                        style = NoopType.footnote, color = Palette.textSecondary)
                }
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    DropdownMenuItem(text = { Text(stringResource(R.string.jb_edit)) }, onClick = { menu = false; onEdit(stack) })
                    DropdownMenuItem(text = { Text(stringResource(R.string.jb_delete), color = Palette.statusCritical) },
                        onClick = { menu = false; state.deleteStack(stack.id) })
                }
            }
        }
        Row(Modifier.clip(RoundedCornerShape(12.dp)).background(Palette.surfaceInset).clickable(onClick = onNew)
                .heightIn(min = 44.dp).padding(horizontal = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.Add, contentDescription = null, tint = Palette.textSecondary, modifier = Modifier.size(16.dp))
            Text(stringResource(R.string.jb_new_set), style = NoopType.body, fontWeight = FontWeight.Medium, color = Palette.textSecondary)
        }
    }
}

// MARK: Rows

@Composable
private fun Tiles(state: JournalBookState, rows: List<CoreJournal.Row>, tint: Color, page: CoreJournal.Page,
                  open: (JournalEditTarget) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        rows.forEach { row ->
            if (state.entries[row.id]?.isFeeling == true) {
                // A felt scale (sleep quality, soreness, tiredness) answers with its five steps in its category.
                // The same ground as the entry rows beside it: the card with its category's faint wash.
                Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(JournalShape.tileRadius)).background(Palette.surfaceRaised)
                    .background(Brush.horizontalGradient(listOf(tint.copy(alpha = 0.08f), Color.Transparent)))
                    .padding(12.dp)) { ScaleRow(state, row, page.canEdit) }
            } else {
                JournalEntryRow(row, state.entries[row.id], state.intakes[row.id] ?: emptyList(), tint, page.canEdit,
                    confirm = {
                        state.answer(row.id, row.answer ?: true, row.amount, row.unit, row.minuteOfDay, row.durationMinutes,
                            origin = when (row.basis) { "yesterday" -> "yesterday"; "usual" -> "new"; else -> "data" })
                    },
                    answer = { yes ->
                        state.answer(row.id, yes, amount = if (yes) row.amount else null, unit = if (yes) row.unit else null,
                            minute = if (yes) row.minuteOfDay else null, duration = if (yes) row.durationMinutes else null,
                            origin = if (row.state == "suggested") "edited" else "new")
                    },
                    clear = { state.clear(row.id) },
                    open = { focus -> open(JournalEditTarget(row, focus)) })
            }
        }
    }
}

/**
 * One entry as a row of its own: a soft round symbol in the section's colour, the name with a short line for amount,
 * time or where a prefill came from, and a switch for no and yes. An entry that takes an amount, a time or minutes
 * opens its details from the name, and a yes unfolds into one chip per intake.
 */
@OptIn(ExperimentalFoundationApi::class, ExperimentalLayoutApi::class)
@Composable
private fun JournalEntryRow(row: CoreJournal.Row, entry: CoreJournal.Entry?, intakes: List<CoreJournal.Intake>, tint: Color,
                            canEdit: Boolean, confirm: () -> Unit, answer: (Boolean) -> Unit, clear: () -> Unit,
                            open: (JournalFocus) -> Unit) {
    val context = LocalContext.current
    val isYes = row.state == "answered" && row.answer == true
    val isNo = row.state == "answered" && row.answer == false
    val isSuggested = row.state == "suggested"
    val captures = entry?.captures ?: emptyList()
    val hasDetails = captures.isNotEmpty()
    val takesDetails = "amount" in captures || "time" in captures || "duration" in captures
    val showsIntakes = isYes && takesDetails && canEdit && intakes.isNotEmpty()
    val detail = journalRowDetail(row, entry, showsIntakes)
    val stateWord = when {
        isYes -> stringResource(R.string.jb_yes)
        isNo -> stringResource(R.string.jb_no)
        isSuggested -> stringResource(R.string.jb_suggested)
        else -> null
    }
    val description = listOfNotNull(entry?.name ?: row.id, stateWord, detail).joinToString(", ")
    val shape = RoundedCornerShape(JournalShape.cardRadius - 4.dp)
    var menu by remember { mutableStateOf(false) }
    val wash by animateFloatAsState(if (isYes) 0.24f else 0.08f)

    Box {
        Column(Modifier.fillMaxWidth().clip(shape).background(Palette.surfaceRaised)
                .background(Brush.horizontalGradient(listOf(tint.copy(alpha = wash), Color.Transparent)))
                .combinedClickable(onLongClick = { menu = true }, onClick = {})
                .heightIn(min = 52.dp).padding(start = 12.dp, end = 8.dp, top = 8.dp, bottom = 8.dp)
                .animateContentSize()
                .semantics(mergeDescendants = false) { contentDescription = description },
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Row(Modifier.weight(1f).clickable(enabled = hasDetails && canEdit) { open(JournalFocus.Entry) },
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    // The entry's symbol on its section's menu-hue tile (the menu-colour rule of 2026-12-18,
                    // ForgeMenuIcon), faded on a no; it keeps its 32 dp box so the names and the intake chips stay
                    // where they were (iOS `icon`).
                    Box(Modifier.size(32.dp).alpha(if (isNo) 0.4f else 1f), contentAlignment = Alignment.Center) {
                        com.noop.ui.forge.ForgeMenuIcon(journalSymbol(entry?.symbol), JournalTint.menuSymbol(entry?.category))
                    }
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(entry?.name ?: row.id, style = NoopType.body, fontWeight = FontWeight.SemiBold, maxLines = 2,
                                color = if (isNo) Palette.textSecondary else Palette.textPrimary,
                                modifier = Modifier.weight(1f, fill = false))
                            if (hasDetails && canEdit) {
                                Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = Palette.textTertiary,
                                    modifier = Modifier.size(14.dp))
                            }
                        }
                        if (detail != null) {
                            Text(detail, style = NoopType.footnote, maxLines = 2,
                                color = when {
                                    row.askStillTrue -> Palette.accent
                                    isYes -> tint
                                    else -> Palette.textSecondary
                                })
                        }
                    }
                }
                val switchState = when {
                    (row.state == "answered" || isSuggested) && row.answer == true -> JournalChoice.Yes
                    (row.state == "answered" || isSuggested) && row.answer == false -> JournalChoice.No
                    else -> JournalChoice.Open
                }
                JournalAnswerSwitch(switchState, isSuggested, tint, canEdit, stringResource(R.string.jb_no),
                    stringResource(R.string.jb_yes)) { choice ->
                    when (choice) {
                        JournalChoice.No -> when {
                            isNo -> clear()
                            isSuggested && row.answer == false -> confirm()
                            else -> answer(false)
                        }
                        JournalChoice.Yes -> when {
                            isYes -> clear()
                            isSuggested && row.answer == true -> confirm()
                            else -> answer(true)
                        }
                        JournalChoice.Open -> if (row.state == "answered") clear()
                    }
                }
            }
            if (showsIntakes) {
                FlowRow(Modifier.padding(start = 44.dp, bottom = 4.dp), horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    intakes.forEach { intake ->
                        val figures = journalIntakeFigures(context, intake, entry)
                        val time = intake.minuteOfDay?.let { JournalFormat.time(context, it) }
                        val plain = figures == null && time == null
                        val chip = Modifier.clip(RoundedCornerShape(50))
                            .then(if (plain) Modifier.dashedBorder(Palette.textTertiary.copy(alpha = 0.6f), 14.dp, 1.dp, 3f, 3f)
                                  else Modifier.background(tint.copy(alpha = 0.16f)))
                            .clickable { if (intake.editable) open(JournalFocus.Intake(intake.id)) }
                            .heightIn(min = 28.dp).padding(horizontal = 10.dp)
                        Row(chip, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                            if (plain) Icon(Icons.Rounded.Add, contentDescription = null, tint = Palette.textSecondary, modifier = Modifier.size(12.dp))
                            Text(if (plain) journalAskFor(context, entry) else listOfNotNull(time, figures).joinToString(" · "),
                                style = NoopType.footnote, fontWeight = FontWeight.SemiBold,
                                color = if (plain) Palette.textSecondary else tint)
                        }
                    }
                    if (intakes.any { it.amount != null || it.minuteOfDay != null || it.durationMinutes != null }) {
                        val addLabel = stringResource(R.string.jb_add_another)
                        Box(Modifier.size(28.dp).clip(CircleShape).background(tint.copy(alpha = 0.16f))
                                .clickable { open(JournalFocus.New) }.semantics { contentDescription = addLabel },
                            contentAlignment = Alignment.Center) {
                            Icon(Icons.Rounded.Add, contentDescription = null, tint = tint, modifier = Modifier.size(14.dp))
                        }
                    }
                }
            }
        }
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            if (canEdit) {
                DropdownMenuItem(text = { Text(stringResource(R.string.jb_yes)) }, onClick = { menu = false; answer(true) })
                DropdownMenuItem(text = { Text(stringResource(R.string.jb_no)) }, onClick = { menu = false; answer(false) })
                if (row.state != "open") {
                    DropdownMenuItem(text = { Text(stringResource(R.string.jb_clear), color = Palette.statusCritical) },
                        onClick = { menu = false; clear() })
                }
            }
            DropdownMenuItem(text = { Text(stringResource(R.string.jb_details)) }, onClick = { menu = false; open(JournalFocus.Entry) })
        }
    }
}

/** What a plain yes is still missing, in the entry's own terms. */
internal fun journalAskFor(context: Context, entry: CoreJournal.Entry?): String {
    val c = entry?.captures ?: emptyList()
    return context.getString(when {
        "amount" in c -> R.string.jb_ask_amount_time
        "duration" in c -> R.string.jb_ask_when_how_long
        else -> R.string.jb_ask_what_time
    })
}

/** An intake's amount and minutes in one short line; null when it has neither. */
internal fun journalIntakeFigures(context: Context, intake: CoreJournal.Intake, entry: CoreJournal.Entry?): String? {
    val parts = mutableListOf<String>()
    intake.amount?.let { parts += JournalFormat.amount(it, entry?.unitName(it) ?: intake.unit) }
    intake.durationMinutes?.takeIf { it > 0 }?.let { parts += JournalFormat.minutes(context, it) }
    return parts.takeIf { it.isNotEmpty() }?.joinToString(" · ")
}

/** Amount, time and where a prefill came from, in one short line. */
@Composable
private fun journalRowDetail(row: CoreJournal.Row, entry: CoreJournal.Entry?, showsIntakes: Boolean): String? {
    val context = LocalContext.current
    if (row.askStillTrue) return stringResource(R.string.jb_still_true)
    if (row.state == "answered" && row.answer == false) return null
    // The chips under a yes carry its amounts and times; the line does not say them a second time.
    if (showsIntakes) return null
    val parts = mutableListOf<String>()
    if (row.amount != null && row.answer != false) parts += JournalFormat.amount(row.amount, entry?.unitName(row.amount) ?: row.unit)
    if (row.count > 1) parts += context.resources.getQuantityString(R.plurals.jb_times, row.count, row.count)
    if (row.minuteOfDay != null && row.answer != false) parts += JournalFormat.time(context, row.minuteOfDay)
    if (row.durationMinutes != null && row.answer != false) parts += JournalFormat.minutes(context, row.durationMinutes)
    if (row.state == "suggested") {
        when (row.basis) {
            "yesterday" -> parts += context.getString(R.string.jb_like_yesterday)
            "usual" -> parts += context.getString(R.string.jb_by_default)
            "measured" -> parts += context.getString(R.string.jb_from_your_data)
            "derived" -> parts += context.getString(R.string.jb_from_the_times)
        }
    }
    return parts.takeIf { it.isNotEmpty() }?.joinToString(" · ")
}

// MARK: Actions

@Composable
private fun Actions(state: JournalBookState, page: CoreJournal.Page) {
    val rows = page.groups.flatMap { it.rows } + page.mostlySame
    val suggested = rows.any { it.state == "suggested" }
    val open = rows.any { it.state == "open" }
    val enabled = !state.busy
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        if (page.canEdit && suggested) {
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clip(RoundedCornerShape(50)).background(Palette.accent)
                    .clickable(enabled = enabled) { state.confirmAll() },
                horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.Check, contentDescription = null, tint = Palette.surfaceBase, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(6.dp))
                Text(stringResource(R.string.jb_confirm_all), style = NoopType.headline, color = Palette.surfaceBase)
            }
        }
        if (page.canEdit && open) {
            Box(Modifier.fillMaxWidth().heightIn(min = if (suggested) 44.dp else 48.dp).clip(RoundedCornerShape(50))
                    .background(Palette.surfaceRaised).clickable(enabled = enabled) { state.restNo() },
                contentAlignment = Alignment.Center) {
                Text(stringResource(R.string.jb_rest_no), style = if (suggested) NoopType.subhead else NoopType.headline,
                    fontWeight = if (suggested) FontWeight.Medium else FontWeight.SemiBold, color = Palette.textPrimary)
            }
        }
        if (page.canEdit && !suggested && !open) {
            Row(Modifier.heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(Icons.Rounded.Verified, contentDescription = null, tint = Palette.chargeColor, modifier = Modifier.size(20.dp))
                Text(stringResource(R.string.jb_all_answered), style = NoopType.headline, color = Palette.chargeColor)
            }
        }
        if (!page.canEdit) {
            Text(stringResource(R.string.jb_days_further_back), style = NoopType.footnote, color = Palette.textTertiary)
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Footer(state: JournalBookState, openCatalog: () -> Unit, newStack: () -> Unit, openTidyUp: () -> Unit) {
    val context = LocalContext.current
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        val n = state.suggestions.size
        JournalCapsule(if (n == 0) stringResource(R.string.jb_what_to_ask)
                       else context.resources.getQuantityString(R.plurals.jb_what_to_ask_ideas, n, n),
            Palette.surfaceRaised, icon = if (n == 0) Icons.Rounded.Tune else Icons.Rounded.AutoAwesome, minHeight = 44.dp,
            onClick = openCatalog)
        if (state.stacks.isEmpty()) {
            JournalCapsule(stringResource(R.string.jb_new_set), Palette.surfaceRaised, icon = Icons.Rounded.Layers,
                minHeight = 44.dp, onClick = newStack)
        }
        if (state.unsorted.isNotEmpty()) {
            JournalCapsule(stringResource(R.string.jb_tidy_up_count, state.unsorted.size), Palette.surfaceRaised,
                icon = Icons.Rounded.AutoFixHigh, minHeight = 44.dp, onClick = openTidyUp)
        }
    }
}

// MARK: - Shared pieces

/** A pill chip, filled with the accent when selected. */
@Composable
internal fun JournalChip(label: String, selected: Boolean, enabled: Boolean = true, onClick: () -> Unit) {
    Text(label, style = NoopType.footnote, fontWeight = FontWeight.SemiBold,
        color = if (selected) Palette.surfaceBase else Palette.textSecondary,
        modifier = Modifier.clip(RoundedCornerShape(50)).background(if (selected) Palette.accent else Palette.surfaceInset)
            .clickable(enabled = enabled, onClick = onClick).padding(horizontal = 12.dp, vertical = 7.dp)
            .semantics { this.selected = selected })
}

@Composable
internal fun JournalOutlinedButton(label: String, icon: ImageVector?, onClick: () -> Unit) {
    OutlinedButton(onClick = onClick, border = BorderStroke(1.dp, Palette.hairlineStrong)) {
        if (icon != null) {
            Icon(icon, contentDescription = null, tint = Palette.accent, modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(6.dp))
        }
        Text(label, style = NoopType.subhead, color = Palette.accent)
    }
}

/** The catalogue's symbol names (SF Symbols on Apple) as the closest Material icon. */
internal fun journalSymbol(symbol: String?): ImageVector = when (symbol) {
    "cup.and.saucer.fill" -> Icons.Rounded.Coffee
    "wineglass.fill" -> Icons.Rounded.WineBar
    "drop.fill", "drop.triangle.fill" -> Icons.Rounded.WaterDrop
    "fork.knife" -> Icons.Rounded.Restaurant
    "takeoutbag.and.cup.and.straw.fill" -> Icons.Rounded.Fastfood
    "carrot.fill", "leaf.arrow.triangle.circlepath" -> Icons.Rounded.Eco
    "birthday.cake.fill" -> Icons.Rounded.Cake
    "flame.fill" -> Icons.Rounded.LocalFireDepartment
    "pills.fill" -> Icons.Rounded.Medication
    "cross.case.fill" -> Icons.Rounded.LocalHospital
    "circle.hexagongrid.fill" -> Icons.Rounded.Grain
    "circle.circle.fill", "circle.dotted" -> Icons.Rounded.RadioButtonChecked
    "bolt.fill" -> Icons.Rounded.Bolt
    "bolt.heart.fill", "waveform.path.ecg" -> Icons.Rounded.MonitorHeart
    "heart.fill" -> Icons.Rounded.Favorite
    "moon.fill" -> Icons.Rounded.DarkMode
    "moon.zzz.fill" -> Icons.Rounded.Bedtime
    "bed.double.fill" -> Icons.Rounded.Hotel
    "iphone" -> Icons.Rounded.PhoneIphone
    "book.fill" -> Icons.Rounded.MenuBook
    "speaker.wave.2.fill" -> Icons.Rounded.VolumeUp
    "ear.fill" -> Icons.Rounded.Hearing
    "figure.run" -> Icons.Rounded.DirectionsRun
    "figure.flexibility", "figure.mind.and.body" -> Icons.Rounded.SelfImprovement
    "thermometer.medium" -> Icons.Rounded.Thermostat
    "mountain.2.fill" -> Icons.Rounded.Landscape
    "tree.fill" -> Icons.Rounded.Park
    "sun.max", "sun.max.fill" -> Icons.Rounded.WbSunny
    "sunrise.fill", "sunset.fill", "sun.horizon.fill" -> Icons.Rounded.WbTwilight
    "brain.head.profile" -> Icons.Rounded.Psychology
    "face.smiling" -> Icons.Rounded.SentimentSatisfied
    "chart.line.uptrend.xyaxis" -> Icons.Rounded.TrendingUp
    "checkmark.seal.fill" -> Icons.Rounded.Verified
    "flag.fill" -> Icons.Rounded.Flag
    "lightbulb.fill" -> Icons.Rounded.Lightbulb
    "list.number" -> Icons.Rounded.FormatListNumbered
    "pencil.and.scribble", "square.and.pencil" -> Icons.Rounded.EditNote
    "hands.sparkles.fill" -> Icons.Rounded.CleanHands
    "person.fill" -> Icons.Rounded.Person
    "person.2.fill", "person.3.fill", "person.2.wave.2.fill" -> Icons.Rounded.People
    "house.fill" -> Icons.Rounded.Home
    "car.fill" -> Icons.Rounded.DirectionsCar
    "bag.fill" -> Icons.Rounded.ShoppingBag
    "wind" -> Icons.Rounded.Air
    "bandage.fill" -> Icons.Rounded.Healing
    "exclamationmark.triangle.fill" -> Icons.Rounded.Warning
    "square.stack.3d.up.fill", "square.stack.fill" -> Icons.Rounded.Layers
    "clock.fill" -> Icons.Rounded.Schedule
    "leaf.fill" -> Icons.Rounded.Spa
    "figure.stand" -> Icons.Rounded.Accessibility
    "pencil" -> Icons.Rounded.Edit
    "arrow.triangle.2.circlepath" -> Icons.Rounded.Autorenew
    "moon.stars.fill" -> Icons.Rounded.NightsStay
    "fish.fill" -> Icons.Rounded.SetMeal
    "bed.double.circle.fill" -> Icons.Rounded.Hotel
    "laptopcomputer" -> Icons.Rounded.Laptop
    "checklist" -> Icons.Rounded.Checklist
    "bathtub.fill" -> Icons.Rounded.Bathtub
    "lightbulb.max.fill", "lamp.desk.fill" -> Icons.Rounded.WbIncandescent
    "thermometer.sun.fill", "thermometer.high" -> Icons.Rounded.Thermostat
    "speaker.wave.3.fill" -> Icons.Rounded.VolumeUp
    "eye.slash.fill" -> Icons.Rounded.VisibilityOff
    "pawprint.fill" -> Icons.Rounded.Pets
    "suitcase.fill" -> Icons.Rounded.Luggage
    "zzz" -> Icons.Rounded.Bedtime
    "dumbbell.fill" -> Icons.Rounded.FitnessCenter
    "figure.run.circle.fill" -> Icons.Rounded.DirectionsRun
    "hand.raised.fill" -> Icons.Rounded.PanTool
    "figure.cooldown" -> Icons.Rounded.AccessibilityNew
    "syringe.fill" -> Icons.Rounded.Vaccines
    "bolt.trianglebadge.exclamationmark.fill" -> Icons.Rounded.PersonalInjury
    "allergens.fill" -> Icons.Rounded.Masks
    "battery.25percent" -> Icons.Rounded.Battery2Bar
    "cloud.rain.fill", "cloud.fill" -> Icons.Rounded.Cloud
    "bubble.left.and.exclamationmark.bubble.right.fill" -> Icons.Rounded.Forum
    "briefcase.fill" -> Icons.Rounded.Work
    "airplane" -> Icons.Rounded.Flight
    "calendar.badge.checkmark" -> Icons.Rounded.EventAvailable
    "moon.circle.fill" -> Icons.Rounded.DarkMode
    "drop.circle.fill" -> Icons.Rounded.WaterDrop
    "waveform.path" -> Icons.Rounded.GraphicEq
    "pills.circle.fill" -> Icons.Rounded.Medication
    "smoke.fill" -> Icons.Rounded.SmokingRooms
    "leaf.circle.fill" -> Icons.Rounded.Spa
    else -> Icons.Rounded.Star
}

/** The journal's figures in the reader's words. */
internal object JournalFormat {
    fun number(value: Double): String =
        if (value == Math.rint(value)) value.toLong().toString()
        else String.format(Locale.getDefault(), "%.1f", value)

    fun amount(value: Double, unit: String?): String = when {
        // Minutes are whole, as iOS's `JournalFormat.amount`: a measured strength session read "80,6 min".
        unit == "min" -> "${Math.round(value)} min"
        unit.isNullOrEmpty() -> number(value)
        else -> "${number(value)} $unit"
    }

    fun time(context: Context, minuteOfDay: Int): String {
        val m = ((minuteOfDay % 1440) + 1440) % 1440
        return LocalTime.of(m / 60, m % 60)
            .format(DateTimeFormatter.ofPattern(ClockFormat.hourMinutePattern(ClockPrefs.uses24Hour(context))))
    }

    fun minutes(context: Context, value: Double): String = context.getString(R.string.jb_minutes_short, Math.round(value).toInt())
}

// MARK: - Effect wording

/** What a stored comparison says, in plain words: never a cause, only what went together. */
internal object JournalEffectText {
    fun outcome(context: Context, key: String, name: (String) -> String): String = when (key) {
        "recovery" -> context.getString(R.string.jb_outcome_charge)
        "hrv" -> "HRV"
        "rhr" -> context.getString(R.string.jb_outcome_resting_hr)
        "sleep_performance" -> context.getString(R.string.jb_outcome_rest)
        "deep_share" -> context.getString(R.string.jb_outcome_deep_sleep)
        else -> name(key)
    }

    fun amount(effect: CoreJournal.Effect): String {
        val delta = Math.abs(effect.shownDelta ?: 0.0)
        val number = if (delta == Math.rint(delta)) delta.toLong().toString() else String.format(Locale.getDefault(), "%.1f", delta)
        return when (effect.outcome) {
            "hrv" -> "$number ms"
            "rhr" -> "$number bpm"
            "deep_share" -> "$number %"
            else -> number
        }
    }

    fun lag(context: Context, days: Int): String = when (days) {
        0 -> context.getString(R.string.jb_lag_same_day)
        1 -> context.getString(R.string.jb_lag_next_morning)
        else -> context.resources.getQuantityString(R.plurals.jb_lag_days_later, days, days)
    }

    /** One sentence for one row, for example "Charge 8 lower the next morning on days with it". */
    fun line(context: Context, effect: CoreJournal.Effect, step: String? = null, name: (String) -> String): String {
        val higher = (effect.shownDelta ?: 0.0) > 0
        val what = outcome(context, effect.outcome, name)
        val size = amount(effect)
        val whenText = lag(context, effect.lag)
        return when (effect.kind) {
            "amount" -> {
                val step = step ?: context.getString(if (effect.behaviourId == "caffeine") R.string.jb_step_100mg else R.string.jb_step_unit)
                context.getString(if (higher) R.string.jb_line_amount_higher else R.string.jb_line_amount_lower, what, size, whenText, step)
            }
            "timing" -> context.getString(if (higher) R.string.jb_line_late_higher else R.string.jb_line_late_lower, what, size, whenText)
            else -> context.getString(if (higher) R.string.jb_line_with_higher else R.string.jb_line_with_lower, what, size, whenText)
        }
    }

    fun stage(context: Context, effect: CoreJournal.Effect): String = when (effect.stage) {
        "clear" -> context.getString(R.string.jb_stage_clear)
        "tendency" -> context.getString(R.string.jb_stage_tendency)
        else -> context.getString(R.string.jb_stage_collecting)
    }

    /** How far an entry is from its first insight, without streaks or points. */
    fun progress(context: Context, p: CoreJournal.Progress, name: String): String {
        val withIt = p.side == "with"
        val res = if (p.nextStage == "clear") {
            if (withIt) R.string.jb_progress_clear_with else R.string.jb_progress_clear_without
        } else {
            if (withIt) R.string.jb_progress_tendency_with else R.string.jb_progress_tendency_without
        }
        return context.getString(res, name, p.daysNeeded)
    }
}

/** The step an entry's amount is compared in, as the core wrote it for the entry. */
internal fun journalStep(state: JournalBookState, key: String): String? =
    state.entries[key]?.effectStep ?: state.entries[key.substringBefore('.')]?.effectStep

/** An entry's name, or a stored key's (a feeling with its end, `mood.low`), as the page names it. */
internal fun journalName(state: JournalBookState, key: String): String {
    state.entries[key]?.let { return it.name }
    val id = key.substringBefore('.')
    val entry = state.entries[id] ?: return CoreJournal.names[key] ?: CoreJournal.names[id] ?: key
    val qualifier = key.substringAfter('.', "")
    return when (qualifier) {
        "low" -> "${entry.name}: ${entry.steps.firstOrNull()?.word ?: qualifier}"
        "high" -> "${entry.name}: ${entry.steps.lastOrNull()?.word ?: qualifier}"
        else -> entry.name
    }
}

// MARK: - What it went with

/** The stored comparisons of the daily analysis pass: what helps and what holds back, for the body and the feelings. */
@Composable
fun JournalEffectsSection(state: JournalBookState) {
    val context = LocalContext.current
    var feelings by remember { mutableStateOf(false) }
    val name: (String) -> String = { journalName(state, it) }
    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        val week = state.week
        if (LocalDate.now().dayOfWeek == java.time.DayOfWeek.SUNDAY && week != null && week.daysAnswered > 0) WeekCard(state, week)
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            listOf(false to R.string.jb_side_body, true to R.string.jb_side_feelings).forEach { (side, res) ->
                val on = feelings == side
                Box(Modifier.weight(1f).clip(RoundedCornerShape(50)).background(if (on) Palette.accent else Palette.surfaceInset)
                        .clickable { feelings = side }.padding(vertical = 9.dp).semantics { selected = on },
                    contentAlignment = Alignment.Center) {
                    Text(stringResource(res), style = NoopType.caption, color = if (on) Palette.surfaceBase else Palette.textSecondary)
                }
            }
        }
        val cards = (if (feelings) state.feelingCards else state.bodyCards) ?: CoreJournal.Cards(emptyList(), emptyList())
        if (cards.helps.isEmpty() && cards.holdsBack.isEmpty()) {
            NoopCard(padding = 16.dp) {
                Text(stringResource(if (feelings) R.string.jb_nothing_clear_feelings else R.string.jb_nothing_clear_body),
                    style = NoopType.subhead, color = Palette.textSecondary)
            }
        }
        if (cards.helps.isNotEmpty()) {
            EffectList(stringResource(if (feelings) R.string.jb_what_lifts_you else R.string.jb_what_helps_you), cards.helps,
                Palette.chargeColor, { journalStep(state, it) }, name)
        }
        if (cards.holdsBack.isNotEmpty()) {
            EffectList(stringResource(if (feelings) R.string.jb_what_weighs_on_you else R.string.jb_what_holds_you_back),
                cards.holdsBack, Palette.effortColor, { journalStep(state, it) }, name)
        }
        val lines = state.progress.take(4)
        if (lines.isNotEmpty()) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Overline(stringResource(R.string.jb_on_the_way))
                NoopCard(padding = 16.dp) {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        lines.forEach { p ->
                            Text(JournalEffectText.progress(context, p, name(p.behaviourId)), style = NoopType.subhead,
                                color = Palette.textSecondary)
                        }
                    }
                }
            }
        }
        Text(stringResource(R.string.jb_effects_footnote), style = NoopType.footnote, color = Palette.textTertiary)
    }
}

@Composable
private fun EffectList(title: String, rows: List<CoreJournal.Effect>, color: Color, step: (String) -> String?,
                       name: (String) -> String) {
    val context = LocalContext.current
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Overline(title)
        NoopCard(padding = 16.dp) {
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                rows.take(6).forEach { row ->
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
                        Box(Modifier.padding(top = 6.dp).size(8.dp).clip(CircleShape).background(color))
                        Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(name(row.behaviourId), style = NoopType.subhead, fontWeight = FontWeight.SemiBold,
                                color = Palette.textPrimary)
                            Text(JournalEffectText.line(context, row, step(row.behaviourId), name), style = NoopType.subhead, color = Palette.textSecondary)
                            Text(listOf(JournalEffectText.stage(context, row),
                                        context.getString(R.string.jb_days_with_without, row.nWith, row.nWithout)).joinToString(" · "),
                                style = NoopType.footnote, color = Palette.textTertiary)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun WeekCard(state: JournalBookState, week: CoreJournal.Week) {
    val context = LocalContext.current
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Overline(stringResource(R.string.jb_your_week))
        NoopCard(padding = 16.dp) {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(stringResource(R.string.jb_week_filled, week.daysAnswered), style = NoopType.subhead, color = Palette.textPrimary)
                val top = week.totals.take(3).map { t ->
                    val amount = t.amount?.let { " (" + JournalFormat.amount(it, state.entries[t.behaviourId]?.unitName(it)) + ")" } ?: ""
                    "${journalName(state, t.behaviourId)} ${t.days}×$amount"
                }
                if (top.isNotEmpty()) Text(top.joinToString(" · "), style = NoopType.subhead, color = Palette.textSecondary)
                week.highlight?.let { h ->
                    Text(listOf(journalName(state, h.behaviourId), JournalEffectText.line(context, h, journalStep(state, h.behaviourId)) { journalName(state, it) })
                            .joinToString(": "),
                        style = NoopType.subhead, color = Palette.textSecondary)
                }
            }
        }
    }
}

// MARK: - Morning sheet

/** When yesterday's page opens over Today: the rule is the core's (`journal.morningDue`); this keeps the switch and
 *  the day it last opened. */
object JournalMorning {
    const val ENABLED_KEY = "journal.morning.enabled"
    private const val SHOWN_ON_KEY = "journal.morning.shownOn"

    /** Off unless the wearer turned it on (plan "lebendig" 2026-12-17): the morning talk offers yesterday's page. */
    fun isEnabled(context: Context): Boolean = NoopPrefs.of(context).getBoolean(ENABLED_KEY, false)
    fun setEnabled(context: Context, on: Boolean) = NoopPrefs.of(context).edit().putBoolean(ENABLED_KEY, on).apply()

    /** Whether to open the sheet now. Marks the day as shown when it says yes, so it opens once a morning. Blocking. */
    fun due(context: Context): Boolean {
        if (!isEnabled(context)) return false
        val prefs = NoopPrefs.of(context)
        val today = journalToday()
        val shownOn = prefs.getString(SHOWN_ON_KEY, null)
        val hour = LocalTime.now().hour
        if (shownOn == today || hour !in 4 until 12) return false
        val due = CoreJournal.morningDue(context, shownOn, hour)
        if (due) prefs.edit().putString(SHOWN_ON_KEY, today).apply()
        return due
    }
}

/** Yesterday's page alone, with a title that says which day it is. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun JournalMorningSheet(onDismiss: () -> Unit) {
    val state = rememberJournalBookState()
    // Last night's rating is asked above the page, so the page does not ask it a second time.
    var sleepAskedAbove by remember { mutableStateOf(false) }
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = Palette.surfaceBase) {
        Column(Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 20.dp).padding(bottom = 32.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Spacer(Modifier.weight(1f))
                TextButton(onClick = onDismiss) { Text(stringResource(R.string.jb_done), color = Palette.accent) }
            }
            Column(Modifier.verticalScroll(rememberScrollState()).padding(top = 8.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp)) {
                // Last night's span and the sleep rating from the 13.1 "Last night" sheet: the morning keeps one sheet.
                com.noop.ui.forge.ForgeLastNightHeader(onShown = { sleepAskedAbove = true }, onSaved = { state.load(state.day) })
                JournalDayCard(state, dayOffset = 1, onDayOffset = {}, fixedDay = true,
                    title = stringResource(R.string.jb_how_was_yesterday), subtitle = stringResource(R.string.jb_morning_lead),
                    askedElsewhere = if (sleepAskedAbove) setOf(CoreJournal.SLEEP_SCALE) else emptySet())
            }
            com.noop.ui.forge.ForgeUndoBarHost(state.undo)
        }
    }
}
