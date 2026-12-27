package com.noop.ble

import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothProfile
import android.os.Build
import com.noop.core.CoreSensors
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/**
 * The connection to one training sensor. Android carries out one GATT request at a time and drops a second one, so
 * requests wait in a queue. All methods run on the hub's thread; the callbacks come from Bluetooth's and hand over.
 */
@SuppressLint("MissingPermission")
internal class SensorLink(val address: String, val device: String) {
    var connected = false
        private set
    private var gatt: BluetoothGatt? = null
    private var tried = false
    private val hub get() = TrainingSensorHub

    private class Request(val stage: String, val uuid: String, val onRefused: (() -> Unit)? = null, val run: (BluetoothGatt) -> Boolean)
    private val waiting = ArrayDeque<Request>()
    private var running: Request? = null
    private var patience: ScheduledFuture<*>? = null

    // MARK: - The connection

    fun open(remote: BluetoothDevice) {
        if (gatt != null) return
        // The first try is quick; after that the system waits until the sensor wakes up.
        val wait = tried
        tried = true
        gatt = runCatching { remote.connectGatt(hub.context(), wait, callback, BluetoothDevice.TRANSPORT_LE) }.getOrNull()
        if (gatt == null) { error("connect", CALL, 0, null); hub.waitFor(address) }
    }

    fun close() {
        gatt?.let { runCatching { it.disconnect(); it.close() } }
        gatt = null
        connected = false
        clearQueue()
    }

    /** Ends the connection on purpose, for a trainer that does not answer any more. */
    fun cut() { close(); lost(null) }

    fun lost(status: Int?) {
        val had = connected
        runCatching { gatt?.close() }
        gatt = null
        connected = false
        clearQueue()
        if (status != null) error(if (had) "disconnect" else "connect", GATT, status, null)
        if (had) hub.note("sensor disconnected" + (status?.let { " (code $it)" } ?: ""))
        hub.gone(address)
        SmartTrainerLink.lost(address)
        hub.waitFor(address)
    }

    private val callback = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) = on(g) {
            if (newState == BluetoothProfile.STATE_CONNECTED) {
                connected = true
                hub.note("$device connected")
                event("connected")
                enqueue(Request("discover", "") { it.discoverServices() })
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED) lost(status)
        }

        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) = on(g) {
            finished(status)
            if (status == BluetoothGatt.GATT_SUCCESS) listen(g)
        }

        override fun onDescriptorWrite(g: BluetoothGatt, d: BluetoothGattDescriptor, status: Int) = on(g) {
            val uuid = hub.short(d.characteristic.uuid)
            finished(status)
            SmartTrainerLink.subscribed(address, uuid, status == BluetoothGatt.GATT_SUCCESS)
        }

        override fun onCharacteristicWrite(g: BluetoothGatt, c: BluetoothGattCharacteristic, status: Int) = on(g) {
            finished(status)
            if (status != BluetoothGatt.GATT_SUCCESS) SmartTrainerLink.writeFailed(address, status)
        }

        override fun onCharacteristicRead(g: BluetoothGatt, c: BluetoothGattCharacteristic, value: ByteArray, status: Int) = on(g) {
            finished(status)
            SmartTrainerLink.value(address, hub.short(c.uuid), value.takeIf { status == BluetoothGatt.GATT_SUCCESS })
        }

        @Deprecated("Deprecated in Java")
        @Suppress("DEPRECATION")
        override fun onCharacteristicRead(g: BluetoothGatt, c: BluetoothGattCharacteristic, status: Int) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) onCharacteristicRead(g, c, c.value ?: ByteArray(0), status)
        }

        override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic, value: ByteArray) {
            val bytes = value.copyOf()
            val uuid = hub.short(c.uuid)
            if (uuid in TrainingSensorHub.MEASUREMENTS) hub.received(uuid, bytes, address)
            else on(g) { SmartTrainerLink.value(address, uuid, bytes) }
        }

        @Deprecated("Deprecated in Java")
        @Suppress("DEPRECATION")
        override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) onCharacteristicChanged(g, c, c.value ?: return)
        }
    }

    /** On the hub's thread, and only for the connection that is open now: a late answer of an old one counts for nothing. */
    private fun on(g: BluetoothGatt, block: () -> Unit) = hub.post {
        if (g === gatt) { block(); hub.show(address) } else runCatching { g.close() }
    }

    private fun listen(g: BluetoothGatt) {
        for (s in g.services) {
            val list = s.characteristics.map { hub.short(it.uuid) }
            event("service") { put("uuid", hub.short(s.uuid)).put("characteristics", JSONArray(list)) }
            s.characteristics.filter { hub.short(it.uuid) in TrainingSensorHub.MEASUREMENTS }.forEach(::subscribe)
        }
        SmartTrainerLink.discovered(address)
    }

    // MARK: - Requests

    fun characteristic(short: String): BluetoothGattCharacteristic? =
        gatt?.getService(hub.uuid("1826"))?.getCharacteristic(hub.uuid(short))

    fun subscribe(c: BluetoothGattCharacteristic) {
        val uuid = hub.short(c.uuid)
        val refused = { SmartTrainerLink.subscribed(address, uuid, false) }
        enqueue(Request("subscribe", uuid, refused) { g ->
            val d = c.getDescriptor(CCCD) ?: return@Request false
            g.setCharacteristicNotification(c, true)
            val value = if (c.properties and BluetoothGattCharacteristic.PROPERTY_NOTIFY != 0)
                BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE else BluetoothGattDescriptor.ENABLE_INDICATION_VALUE
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) g.writeDescriptor(d, value) == 0
            else {
                @Suppress("DEPRECATION")
                d.value = value
                @Suppress("DEPRECATION")
                g.writeDescriptor(d)
            }
        })
    }

    fun read(c: BluetoothGattCharacteristic) {
        val uuid = hub.short(c.uuid)
        enqueue(Request("read", uuid, { SmartTrainerLink.value(address, uuid, null) }) { it.readCharacteristic(c) })
    }

    /** To the trainer's control point, with an answer. Goes before everything that waits. */
    fun write(c: BluetoothGattCharacteristic, bytes: ByteArray) {
        enqueue(Request("write", hub.short(c.uuid), { SmartTrainerLink.writeFailed(address, null) }) { g ->
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU)
                g.writeCharacteristic(c, bytes, BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT) == 0
            else {
                @Suppress("DEPRECATION")
                c.writeType = BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
                @Suppress("DEPRECATION")
                c.value = bytes
                @Suppress("DEPRECATION")
                g.writeCharacteristic(c)
            }
        }, first = true)
    }

    private fun enqueue(r: Request, first: Boolean = false) {
        // Commands keep their own order: behind the writes that already wait.
        if (first) waiting.add(waiting.indexOfFirst { it.stage != "write" }.let { if (it < 0) waiting.size else it }, r)
        else waiting.addLast(r)
        next()
    }

    private fun next() {
        if (running != null) return
        val g = gatt ?: return
        val r = waiting.removeFirstOrNull() ?: return
        running = r
        if (runCatching { r.run(g) }.getOrDefault(false)) {
            // An answer that never comes must not hold up the rest.
            patience = hub.worker.schedule({
                hub.post { if (running === r) { error(r.stage, CALL, -1, r.uuid); refuse(r) } }
            }, 6, TimeUnit.SECONDS)
        } else { error(r.stage, CALL, 0, r.uuid); refuse(r) }
    }

    private fun refuse(r: Request) {
        running = null
        patience?.cancel(false)
        r.onRefused?.invoke()
        next()
    }

    private fun finished(status: Int) {
        val r = running ?: return
        running = null
        patience?.cancel(false)
        if (status != BluetoothGatt.GATT_SUCCESS) error(r.stage, GATT, status, r.uuid)
        next()
    }

    private fun clearQueue() { waiting.clear(); running = null; patience?.cancel(false) }

    // MARK: - The record of the test

    private fun event(type: String, more: JSONObject.() -> Unit = {}) {
        CoreSensors.call("sensors.link.event", JSONObject().put("sensor", address).put("at", hub.now()).put("type", type).apply(more))
    }

    private fun error(stage: String, domain: String, code: Int, uuid: String?) = event("error") {
        put("stage", stage).put("domain", domain).put("code", code)
        if (!uuid.isNullOrEmpty()) put("uuid", uuid)
    }

    private companion object {
        /** A status of a GATT callback and what a call of the platform returned are two different lists of numbers. */
        const val GATT = "androidGatt"
        const val CALL = "androidCall"
        val CCCD: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
    }
}
