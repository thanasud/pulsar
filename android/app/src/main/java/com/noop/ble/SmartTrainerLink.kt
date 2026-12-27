package com.noop.ble

import android.content.Context
import com.noop.core.CoreForeground
import com.noop.core.CoreSensors
import com.noop.core.CoreStudio.objects
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONObject
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/**
 * The one place in NOOP on Android that writes to a smart trainer (iOS `TrainingSensorHub+Trainer`). The rules
 * (docs/fork/TRAINER_CONTROL.md):
 *
 * - Only bytes the core's `FTMSTrainerControl` returned are written, and only to the control point (0x2AD9) of the
 *   trainer whose page is open.
 * - The control begins with the wearer's press on Start and never comes back by itself.
 * - It ends on Stop, when the page closes, when the app leaves the screen and when the connection breaks. A process that
 *   dies takes the connection with it. The control belongs to this object and not to a page, so a closed page cannot
 *   leave a trainer braking.
 */
object SmartTrainerLink {
    private val _page = MutableStateFlow<JSONObject?>(null)
    /** The core's page of the control: phase, words, range, watts. */
    val page: StateFlow<JSONObject?> = _page.asStateFlow()
    private val _log = MutableStateFlow<String?>(null)
    /** What was sent and answered, once a control ended. */
    val log: StateFlow<String?> = _log.asStateFlow()

    private val hub get() = TrainingSensorHub
    private var token: String? = null
    private var address: String? = null
    private var closing = false
    /** The page opened while another trainer is still being handed back. */
    private var next: String? = null
    private var ticking: ScheduledFuture<*>? = null
    /** 2ACC and 2AD8 as read, null inside for a trainer without; no entry while the answer is still out. */
    private val reads = HashMap<String, ByteArray?>()
    private var pointReady: Boolean? = null

    fun install(context: Context) {
        // Stop is out of reach once no NOOP screen is in front.
        CoreForeground.addBackgroundListener { hub.post { if (active) command("trainer.stop") } }
    }

    private val active: Boolean get() = _page.value?.optBoolean("active") == true

    /** The connection must stay until the trainer is handed back. */
    fun holds(address: String): Boolean = address == this.address && active

    // MARK: - The page

    /** The trainer page opened. Reads what the trainer can do and listens to its answers; nothing is commanded. */
    fun open(address: String) = hub.post {
        openNow(address)
    }

    private fun openNow(address: String) {
        // Another trainer is still being handed back: that comes first, then this one.
        if (this.address != null && this.address != address) { closeNow(); if (this.address != null) { next = address; return } }
        next = null
        closing = false
        hub.heldOff.remove(address)
        this.address = address
        if (token == null) {
            val p = CoreSensors.call("trainer.open")
            token = p?.optString("token")
            _page.value = p
            _log.value = null
        }
        hub.need(TrainingSensorHub.Need.TRAINER)
        if (hub.link(address)?.connected == true && phase == "disconnected") discovered(address)
    }

    /** The page closed. A trainer under control is stopped first and let go once it confirmed or the wait is over. */
    fun close(address: String) = hub.post {
        if (next == address) next = null
        if (this.address == address) closeNow()
    }

    private fun closeNow() {
        if (active) { closing = true; command("trainer.stop"); return }
        closing = false
        token?.let { CoreSensors.call("trainer.close", JSONObject().put("token", it)) }
        token = null; address = null; reads.clear(); pointReady = null
        _page.value = null
        hub.done(TrainingSensorHub.Need.TRAINER)
    }

    // MARK: - The wearer's presses

    /** Straight from the Start button; [pressedAt] is `SystemClock.elapsedRealtime() / 1000` of that tap. */
    fun start(watts: Int, pressedAt: Double) = hub.post {
        command("trainer.start") { put("wearerPressed", true).put("pressedAt", pressedAt).put("watts", watts) }
        if (active) runClock()
    }

    fun setTarget(watts: Int) = hub.post { command("trainer.target") { put("watts", watts) } }
    fun pause() = hub.post { command("trainer.pause") }
    fun resume() = hub.post { command("trainer.resume") }
    fun stop() = hub.post { command("trainer.stop") }

    // MARK: - The machine

    private val phase: String get() = _page.value?.optString("phase").orEmpty()

    private fun command(op: String, more: JSONObject.() -> Unit = {}) {
        val t = token ?: return
        val p = CoreSensors.call(op, JSONObject().put("token", t).put("now", hub.clock()).apply(more)) ?: return
        _page.value = p
        for (action in p.optJSONArray("actions").objects()) carryOut(action)
        settle()
    }

    private fun carryOut(action: JSONObject) {
        val a = address ?: return
        if (action.optBoolean("disconnect")) {
            hub.heldOff.add(a)
            // Nothing else in NOOP may keep it either, or the trainer would not be free.
            hub.alsoHolding.remove(a)?.invoke()
            hub.link(a)?.cut()
            return
        }
        val link = hub.link(a)
        val point = link?.takeIf { it.connected && pointReady == true }?.characteristic("2AD9")
        if (link == null || point == null) { command("trainer.writeFailed"); return }
        link.write(point, CoreSensors.bytes(action.getString("write")))
    }

    /** Once a second while the control runs, and on until the trainer is handed back. */
    private fun runClock() {
        ticking?.cancel(false)
        ticking = hub.worker.scheduleAtFixedRate({ hub.post { if (ticking != null) command("trainer.tick") } }, 1, 1, TimeUnit.SECONDS)
    }

    private fun settle() {
        if (active || ticking == null) return
        ticking?.cancel(false)
        ticking = null
        val text = CoreSensors.call("trainer.log", JSONObject().put("token", token))?.optString("log")
        _log.value = text
        hub.note("trainer control ended\n$text")
        if (closing) {
            closeNow()
            next?.let(::openNow)
        }
    }

    // MARK: - From the connection

    /** Asks what the trainer can do, then listens to its answers. */
    internal fun discovered(address: String) {
        if (address != this.address) return
        val link = hub.link(address) ?: return
        if (link.characteristic("2AD9") == null && link.characteristic("2ACC") == null && link.characteristic("2AD2") == null) return
        reads.clear()
        pointReady = null
        for (id in listOf("2ACC", "2AD8")) link.characteristic(id)?.let(link::read) ?: reads.put(id, null)
        link.characteristic("2ADA")?.let(link::subscribe)
        link.characteristic("2AD9")?.let(link::subscribe) ?: run { pointReady = false }
        announce()
    }

    /** Without its answers a trainer is not controlled, so the control point counts only once it is subscribed. */
    internal fun subscribed(address: String, uuid: String, ok: Boolean) {
        if (address != this.address || uuid != "2AD9" || pointReady != null) return
        pointReady = ok
        announce()
    }

    internal fun value(address: String, uuid: String, bytes: ByteArray?) {
        if (address != this.address) return
        when (uuid) {
            "2ACC", "2AD8" -> if (phase == "disconnected") { reads[uuid] = bytes; announce() }
            "2AD9" -> bytes?.let { command("trainer.answer") { put("hex", CoreSensors.hex(it)) } }
            "2ADA" -> bytes?.let { command("trainer.status") { put("hex", CoreSensors.hex(it)) } }
        }
    }

    internal fun writeFailed(address: String, code: Int?) {
        if (address == this.address) command("trainer.writeFailed") { code?.let { put("code", it) } }
    }

    internal fun lost(address: String) {
        if (address != this.address) return
        reads.clear()
        pointReady = null
        command("trainer.disconnected")
    }

    private fun announce() {
        val ready = pointReady ?: return
        if (phase != "disconnected" || "2ACC" !in reads || "2AD8" !in reads) return
        command("trainer.connected") {
            if (ready) reads["2ACC"]?.let { put("featureHex", CoreSensors.hex(it)) }
            reads["2AD8"]?.let { put("powerRangeHex", CoreSensors.hex(it)) }
        }
    }
}
