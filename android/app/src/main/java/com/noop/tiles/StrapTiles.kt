package com.noop.tiles

import android.app.PendingIntent
import android.content.Context
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import com.noop.NoopApplication
import com.noop.R

/**
 * Fork (DX23876), Forge wave 2: the Quick Settings tiles, Android's side of the iPhone's Control Center controls
 * (`NOOPControlWidgets`). "Sync strap" runs the same gated sync the app's sync button runs
 * ([com.noop.ble.WhoopBleClient.syncNow], a safe no-op while the strap is not ready); "Live heart rate" holds the
 * realtime stream the way a screen showing live heart rate does. Neither talks to the strap by itself: both go
 * through the Bluetooth client the app already runs. With no strap connected both open the app, which connects.
 */
internal object StrapTileActions {
    /** Opens NOOP from a tile and closes the shade (the strap connects when the app comes up). */
    fun openApp(service: TileService) {
        val intent = com.noop.ui.appLaunchIntent(service)
        if (Build.VERSION.SDK_INT >= 34) {
            service.startActivityAndCollapse(
                PendingIntent.getActivity(service, 0, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
        } else {
            @Suppress("DEPRECATION")
            service.startActivityAndCollapse(intent)
        }
    }

    fun connected(context: Context): Boolean =
        (context.applicationContext as NoopApplication).bleIfBuilt?.state?.value?.let { it.connected && it.bonded } ?: false
}

/**
 * The live heart rate tile's hold on the realtime stream. It lives in the app's process, as a screen's hold does, so
 * it ends with the process and the tile then reads off. [com.noop.ui.AppViewModel.releaseRealtimeHr] leaves the
 * stream on while it is held, and the tile leaves it on while a screen still wants it.
 */
object LiveHeartRateTileHold {
    @Volatile var held: Boolean = false
        private set

    /** How many screens showing live heart rate are up, as [com.noop.ui.AppViewModel] counts them. */
    @Volatile var screens: Int = 0

    fun set(context: Context, on: Boolean) {
        val ble = (context.applicationContext as NoopApplication).ble
        if (on == held) return
        held = on
        if (on) ble.startRealtime() else if (screens == 0) ble.stopRealtime()
    }
}

class SyncStrapTileService : TileService() {
    override fun onStartListening() {
        super.onStartListening()
        qsTile?.apply {
            state = Tile.STATE_INACTIVE
            label = getString(R.string.w23_tile_sync)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                subtitle = if (StrapTileActions.connected(this@SyncStrapTileService)) null else getString(R.string.w23_tile_not_connected)
            }
            updateTile()
        }
    }

    override fun onClick() {
        super.onClick()
        if (!StrapTileActions.connected(this)) { StrapTileActions.openApp(this); return }
        (applicationContext as NoopApplication).ble.syncNow()
        qsTile?.apply {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) subtitle = getString(R.string.w23_tile_syncing)
            updateTile()
        }
    }
}

class LiveHeartRateTileService : TileService() {
    override fun onStartListening() {
        super.onStartListening()
        show()
    }

    override fun onClick() {
        super.onClick()
        if (!LiveHeartRateTileHold.held && !StrapTileActions.connected(this)) { StrapTileActions.openApp(this); return }
        LiveHeartRateTileHold.set(this, !LiveHeartRateTileHold.held)
        show()
    }

    private fun show() {
        qsTile?.apply {
            state = if (LiveHeartRateTileHold.held) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
            label = getString(R.string.w23_tile_live_hr)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                subtitle = if (LiveHeartRateTileHold.held || StrapTileActions.connected(this@LiveHeartRateTileService)) null
                           else getString(R.string.w23_tile_not_connected)
            }
            updateTile()
        }
    }
}
