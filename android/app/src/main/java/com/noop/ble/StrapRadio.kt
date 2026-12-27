package com.noop.ble

import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.pm.PackageManager
import androidx.core.content.ContextCompat

/**
 * What Android says about Bluetooth for the strap, the core's `StrapRadioState` by its wire name. Only read here:
 * nothing about searching, connecting or pairing depends on it. Setup, Today's strap warning and the Live page name
 * the cause from it, so they cannot disagree.
 */
enum class StrapRadio(val wire: String) {
    READY("ready"), OFF("off"), NOT_ALLOWED("notAllowed"), UNSUPPORTED("unsupported"),
    /** Switching on, or nothing reported. Claims nothing. */
    UNKNOWN("unknown");

    /** The system named a reason why no strap can be reached. */
    val isProblem: Boolean get() = this == OFF || this == NOT_ALLOWED || this == UNSUPPORTED

    companion object {
        fun read(context: Context): StrapRadio = runCatching {
            val adapter = (context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter
            of(hasBluetooth = adapter != null &&
                   context.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE),
               allowed = com.noop.ui.blePermissions().all {
                   ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED
               },
               adapterState = adapter?.state)
        }.getOrDefault(UNKNOWN)

        /** The permission comes before the switch: without it Android refuses to switch Bluetooth on from an app. */
        internal fun of(hasBluetooth: Boolean, allowed: Boolean, adapterState: Int?): StrapRadio = when {
            !hasBluetooth -> UNSUPPORTED
            !allowed -> NOT_ALLOWED
            adapterState == BluetoothAdapter.STATE_ON -> READY
            adapterState == BluetoothAdapter.STATE_OFF || adapterState == BluetoothAdapter.STATE_TURNING_OFF -> OFF
            else -> UNKNOWN
        }
    }
}
