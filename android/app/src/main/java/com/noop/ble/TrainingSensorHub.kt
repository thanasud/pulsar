package com.noop.ble

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.ParcelUuid
import android.os.SystemClock
import com.noop.core.CoreSensors
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit

/**
 * The sensors around a workout beside the strap: power meter, foot pod, cadence sensor, treadmill, rower and smart
 * trainer (iOS `TrainingSensorHub`). It has connections of its own, so nothing here touches the strap's. The sensors are
 * connected only while someone needs them (a running workout, the sensor page, the sensor test, the trainer page) and let
 * go after.
 *
 * Reading only, with one exception: [SmartTrainerLink] writes what the core's `FTMSTrainerControl` returns to a
 * trainer's control point, after a press on Start. Everything else is notifications.
 *
 * Everything runs on [worker], one thread: the core hears packets in the order they came and the screens never wait.
 *
 * Nobody has tried this with a real sensor yet.
 */
@SuppressLint("MissingPermission") // every Bluetooth call sits in `quietly`, which answers a missing permission
object TrainingSensorHub {
    /** A sensor the wearer added. Kept on this device only. */
    data class Saved(val address: String, val name: String, val device: String)
    data class Found(val address: String, val name: String, val device: String, val kind: String, val symbol: String, val rssi: Int)
    /** [page] is the core's `SensorCheck`. */
    data class Link(val connected: Boolean = false, val page: JSONObject? = null)
    enum class Need { WORKOUT, GUIDED, PAGE, TEST, TRAINER }
    enum class Radio { ON, OFF, NOT_ALLOWED, MISSING }

    data class State(val saved: List<Saved> = emptyList(), val found: List<Found> = emptyList(),
                     val links: Map<String, Link> = emptyMap(), val searching: Boolean = false, val radio: Radio = Radio.ON)

    private val _state = MutableStateFlow(State())
    val state: StateFlow<State> = _state.asStateFlow()

    private val _live = MutableStateFlow(StandardHrSource.SensorMetrics())
    /** What the sensors say now, for the workout screen. */
    val live: StateFlow<StandardHrSource.SensorMetrics> = _live.asStateFlow()

    internal val worker: ScheduledExecutorService =
        Executors.newSingleThreadScheduledExecutor { r -> Thread(r, "training-sensors").apply { isDaemon = true } }
    private lateinit var app: Context
    private var log: (String) -> Unit = {}
    private val needs = HashSet<Need>()
    private val links = HashMap<String, SensorLink>()
    private var trying: Saved? = null
    private var pagesDue = false
    /** Counts the searches, so the end of an old one does not stop a new one. */
    private var searchNumber = 0
    /** Other parts of NOOP that hold a connection to a machine, by its address: how each lets go. */
    internal val alsoHolding = java.util.concurrent.ConcurrentHashMap<String, () -> Unit>()
    /** A trainer NOOP let go of because it did not answer: not connected again before its page is opened anew. */
    internal val heldOff = HashSet<String>()

    private val adapter: BluetoothAdapter?
        get() = (app.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter

    /** Once, from the application. Asks for nothing and starts nothing. */
    fun install(context: Context, log: (String) -> Unit) {
        app = context.applicationContext
        this.log = log
        post {
            val list = runCatching { JSONArray(prefs().getString(KEY, "[]")) }.getOrDefault(JSONArray())
            _state.update { s ->
                s.copy(saved = (0 until list.length()).mapNotNull { list.optJSONObject(it) }
                    .map { Saved(it.getString("address"), it.getString("name"), it.getString("device")) })
            }
        }
        SmartTrainerLink.install(app)
        app.registerReceiver(radioChanged, IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED))
    }

    private val radioChanged = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.getIntExtra(BluetoothAdapter.EXTRA_STATE, -1)) {
                BluetoothAdapter.STATE_ON -> post { readRadio(); connectWanted() }
                // The system ends every connection with the radio and does not report each one.
                BluetoothAdapter.STATE_OFF -> post { readRadio(); links.values.toList().forEach { it.lost(null) } }
            }
        }
    }

    internal fun post(block: () -> Unit) {
        worker.execute { runCatching(block).onFailure { log("Sensors: ${it.javaClass.simpleName}: ${it.message}") } }
    }

    internal fun note(line: String) = log("Sensors: $line")
    private fun prefs() = app.getSharedPreferences("training_sensors", Context.MODE_PRIVATE)
    internal fun context(): Context = app

    // MARK: - Needs

    /** Bluetooth is used here for the first time when an added sensor or a page asks for it. */
    fun need(need: Need) = post {
        if (needs.add(need)) { readRadio(); connectWanted() }
    }

    fun done(need: Need) = post {
        if (needs.remove(need) && needs.isEmpty()) {
            endSearch()
            links.keys.toList().forEach(::drop)
            _live.value = StandardHrSource.SensorMetrics()
        }
    }

    /** After the wearer answered the permission question. */
    fun refresh() = post { readRadio(); connectWanted() }

    private fun readRadio() {
        val a = adapter
        val radio = when {
            a == null -> Radio.MISSING
            com.noop.ui.blePermissions().any {
                androidx.core.content.ContextCompat.checkSelfPermission(app, it) != android.content.pm.PackageManager.PERMISSION_GRANTED
            } -> Radio.NOT_ALLOWED
            !a.isEnabled -> Radio.OFF
            else -> Radio.ON
        }
        _state.update { it.copy(radio = radio) }
    }

    // MARK: - The list

    fun search() = post {
        _state.update { it.copy(found = emptyList(), searching = true) }
        readRadio()
        startScan()
        val number = ++searchNumber
        worker.schedule({ post { if (number == searchNumber) endSearch() } }, SEARCH_SECONDS, TimeUnit.SECONDS)
    }

    fun stopSearch() = post { endSearch() }

    private fun startScan() {
        if (_state.value.radio != Radio.ON) return
        val filters = SERVICES.map { ScanFilter.Builder().setServiceUuid(ParcelUuid(uuid(it))).build() }
        val settings = ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build()
        val scanner = runCatching { adapter?.bluetoothLeScanner }.getOrNull() ?: return
        // Android refuses a second start of the same search.
        runCatching { scanner.stopScan(scan) }
        runCatching { scanner.startScan(filters, settings, scan) }
    }

    private fun endSearch() {
        _state.update { it.copy(searching = false) }
        runCatching { adapter?.bluetoothLeScanner?.stopScan(scan) }
    }

    private val scan = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, result: ScanResult) = post { sighted(result) }
        override fun onScanFailed(errorCode: Int) = post {
            if (errorCode == SCAN_FAILED_ALREADY_STARTED) return@post
            note("search failed (code $errorCode)")
            _state.update { it.copy(searching = false) }
        }
    }

    private fun sighted(result: ScanResult) {
        val address = result.device?.address ?: return
        val s = _state.value
        wanted().firstOrNull { it.address == address }?.let { mine -> connect(mine); return }
        if (s.found.any { it.address == address }) return
        val record = result.scanRecord
        val guess = JSONObject().put("services", JSONArray(record?.serviceUuids.orEmpty().map { short(it.uuid) }))
        record?.getServiceData(ParcelUuid(uuid("1826")))?.let { guess.put("machine", CoreSensors.hex(it)) }
        val known = CoreSensors.call("sensors.link.guess", guess) ?: return
        val kind = known.optString("name")
        val name = record?.deviceName ?: runCatching { result.device.name }.getOrNull() ?: kind
        val f = Found(address, name, known.optString("device"), kind, known.optString("symbol"), result.rssi)
        _state.update { st -> st.copy(found = (st.found + f).sortedByDescending { it.rssi }) }
    }

    fun add(f: Found) = post {
        if (_state.value.saved.any { it.address == f.address }) return@post
        val s = Saved(f.address, f.name, f.device)
        _state.update { st -> st.copy(saved = st.saved + s, found = st.found.filterNot { it.address == f.address }) }
        store()
        connect(s)
    }

    fun remove(address: String) = post {
        _state.update { st -> st.copy(saved = st.saved.filterNot { it.address == address }) }
        store()
        drop(address)
    }

    private fun store() {
        val list = JSONArray(_state.value.saved.map {
            JSONObject().put("address", it.address).put("name", it.name).put("device", it.device)
        })
        prefs().edit().putString(KEY, list.toString()).apply()
    }

    // MARK: - The test

    /** Connects one device for the sensor test and starts a fresh record of it. */
    fun test(address: String, name: String, device: String) = post {
        forgetTried()
        if (_state.value.saved.none { it.address == address }) trying = Saved(address, name, device)
        drop(address)
        connect(Saved(address, name, device))
    }

    fun endTest() = post { forgetTried() }

    private fun forgetTried() { trying?.let { trying = null; drop(it.address) } }

    // MARK: - Connecting

    private fun wanted(): List<Saved> = _state.value.saved + listOfNotNull(trying)

    private fun connectWanted() {
        if (_state.value.radio != Radio.ON || needs.isEmpty()) return
        wanted().forEach(::connect)
        if (_state.value.searching) startScan()
    }

    private fun connect(s: Saved) {
        if (_state.value.radio != Radio.ON || needs.isEmpty() || s.address in heldOff) return
        val link = links.getOrPut(s.address) {
            CoreSensors.call("sensors.link.begin", JSONObject().put("sensor", s.address).put("device", s.device).put("at", now()))
            SensorLink(s.address, s.device)
        }
        val device: BluetoothDevice = runCatching { adapter?.getRemoteDevice(s.address) }.getOrNull() ?: return
        link.open(device)
        show(s.address)
    }

    private fun drop(address: String) {
        if (SmartTrainerLink.holds(address)) return
        links.remove(address)?.close()
        CoreSensors.call("sensors.live.disconnected", JSONObject().put("sensor", address).put("at", now()))
        CoreSensors.call("sensors.link.end", JSONObject().put("sensor", address))
        _state.update { it.copy(links = it.links - address) }
    }

    internal fun link(address: String): SensorLink? = links[address]

    /** A sensor that fell asleep is waited for as long as someone needs it. */
    internal fun waitFor(address: String) {
        worker.schedule({
            post { wanted().firstOrNull { it.address == address }?.takeIf { needs.isNotEmpty() }?.let(::connect) }
        }, 2, TimeUnit.SECONDS)
    }

    /** True while the hub hears this device itself, so the strap's own source does not count its packets again. */
    fun listensTo(address: String?): Boolean = address != null && _state.value.links[address]?.connected == true

    // MARK: - Packets

    /** Every source sends its packets through here: the recording keeps them for the workout, the screens show them. */
    fun received(uuid16: String, bytes: ByteArray, address: String) {
        val at = now()
        post {
            val said = CoreSensors.call("sensors.live.packet", JSONObject().put("sensor", address).put("uuid", uuid16)
                .put("hex", CoreSensors.hex(bytes)).put("at", at)) ?: return@post
            _live.value = StandardHrSource.SensorMetrics(
                speedKmh = said.number("speed")?.let { it * 3.6 }, cadence = said.number("cadence"),
                powerWatts = said.number("watts")?.let { Math.round(it).toInt() })
            showSoon()
        }
    }

    /** The strap's own source lost a device it listened to. */
    fun sourceLost(address: String) {
        if (!listensTo(address)) post { gone(address) }
    }

    internal fun gone(address: String) {
        CoreSensors.call("sensors.live.disconnected", JSONObject().put("sensor", address).put("at", now()))
        // The last value must not stand on the screen as if it were measured now.
        if (links.values.none { it.connected }) _live.value = StandardHrSource.SensorMetrics()
        show(address)
    }

    /** The pages are drawn twice a second at most, however fast the packets come, and only while one is open. */
    private fun showSoon() {
        if (pagesDue || needs.none { it != Need.WORKOUT && it != Need.GUIDED }) return
        pagesDue = true
        worker.schedule({ post { pagesDue = false; links.keys.toList().forEach(::show) } }, 500, TimeUnit.MILLISECONDS)
    }

    internal fun show(address: String) {
        val link = links[address] ?: return
        val page = CoreSensors.call("sensors.link.page", JSONObject().put("sensor", address).put("imperial", CoreSensors.imperial(app)))
        _state.update { it.copy(links = it.links + (address to Link(link.connected, page))) }
    }

    // MARK: - The recording beside a workout

    /** The packets are also written down, so a workout that outlives a killed app keeps them. */
    fun beginRecording(startTs: Long) {
        post {
            CoreSensors.call("sensors.live.begin", JSONObject().put("startTs", startTs).put("path", journal()))
        }
        need(Need.WORKOUT)
    }

    fun restoreRecording(startTs: Long, paused: Boolean) {
        post { CoreSensors.call("sensors.live.restore", JSONObject().put("startTs", startTs).put("path", journal())) }
        pauseRecording(paused)
        need(Need.WORKOUT)
    }

    fun pauseRecording(paused: Boolean) = post {
        CoreSensors.call("sensors.live.pause", JSONObject().put("paused", paused).put("at", now()))
    }

    fun discardRecording() {
        post { CoreSensors.call("sensors.live.discard") }
        done(Need.WORKOUT)
    }

    /** The workout is over: what the sensors say from here on belongs to none. */
    fun endRecording() {
        pauseRecording(true)
        done(Need.WORKOUT)
    }

    /** The workout was saved: its sensor values go with it, unless another one began in the meantime. */
    fun saveRecording(deviceId: String, startTs: Long, sport: String, endTs: Long) = post {
        com.noop.core.CoreRead.open(app)
        val out = CoreSensors.call("measures.finishSensors", JSONObject().put("deviceId", deviceId).put("startTs", startTs)
            .put("sport", sport).put("endTs", endTs))
        if (out?.optBoolean("ok") != true) note("the sensor values were not saved")
    }

    private fun journal(): String = java.io.File(app.filesDir, "active-session-sensors.txt").path

    internal fun now(): Double = System.currentTimeMillis() / 1000.0
    internal fun clock(): Double = SystemClock.elapsedRealtime() / 1000.0
    internal fun uuid(short: String): UUID = UUID.fromString("0000$short-0000-1000-8000-00805f9b34fb".lowercase())
    /** "2A63" of a Bluetooth SIG number, the whole number otherwise. */
    internal fun short(uuid: UUID): String {
        val s = uuid.toString().uppercase()
        return if (s.startsWith("0000") && s.endsWith("-0000-1000-8000-00805F9B34FB")) s.substring(4, 8) else s
    }

    private fun JSONObject.number(key: String): Double? = if (has(key) && !isNull(key)) optDouble(key) else null

    private const val KEY = "sensors.v1"
    /** A search nobody ends would run as long as the page is open. */
    private const val SEARCH_SECONDS = 120L
    private val SERVICES = listOf("1814", "1816", "1818", "1826", "180D")
    internal val MEASUREMENTS = setOf("2A37", "2A53", "2A5B", "2A63", "2ACD", "2ACE", "2AD1", "2AD2")
}
