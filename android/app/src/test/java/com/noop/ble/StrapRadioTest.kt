package com.noop.ble

import android.bluetooth.BluetoothAdapter
import com.noop.ui.forge.StrapSyncWarning
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** What Android reported about Bluetooth, as the state the pages name: only a named cause is a problem. */
class StrapRadioTest {
    private fun read(hasBluetooth: Boolean = true, allowed: Boolean = true, state: Int? = BluetoothAdapter.STATE_ON) =
        StrapRadio.of(hasBluetooth, allowed, state)

    @Test
    fun everyCauseIsNamedAsTheSystemReportedIt() {
        assertEquals(StrapRadio.READY, read())
        assertEquals(StrapRadio.OFF, read(state = BluetoothAdapter.STATE_OFF))
        assertEquals(StrapRadio.OFF, read(state = BluetoothAdapter.STATE_TURNING_OFF))
        assertEquals(StrapRadio.UNSUPPORTED, read(hasBluetooth = false, allowed = false, state = null))
        // Without the permission an app may not switch Bluetooth on, so that is asked for first.
        assertEquals(StrapRadio.NOT_ALLOWED, read(allowed = false, state = BluetoothAdapter.STATE_OFF))
    }

    @Test
    fun switchingOnClaimsNothing() {
        assertEquals(StrapRadio.UNKNOWN, read(state = BluetoothAdapter.STATE_TURNING_ON))
        assertEquals(StrapRadio.UNKNOWN, read(state = null))
        assertEquals(listOf(StrapRadio.OFF, StrapRadio.NOT_ALLOWED, StrapRadio.UNSUPPORTED),
            StrapRadio.entries.filter { it.isProblem })
    }

    @Test
    fun todaysWarningKnowsWhichCauseItStandsFor() {
        fun radio(cause: String) = StrapSyncWarning("noBluetooth", cause, null, false).radio
        assertEquals(StrapRadio.OFF, radio("bluetoothOff"))
        assertEquals(StrapRadio.NOT_ALLOWED, radio("bluetoothNotAllowed"))
        assertEquals(StrapRadio.UNSUPPORTED, radio("bluetoothUnsupported"))
        assertNull(radio("unknown"))
    }
}
