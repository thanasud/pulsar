package com.noop.ui

import android.app.Activity
import android.bluetooth.BluetoothAdapter
import android.content.BroadcastReceiver
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.app.ActivityCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.noop.ble.StrapRadio
import com.noop.core.SwiftCore
import org.json.JSONObject

/** The words for a Bluetooth cause, the iPhone's `StrapRadioText` through the core op `strap.radioText`. */
internal data class StrapRadioWords(val title: String, val detail: String, val button: String?) {
    companion object {
        /** Null when there is nothing to say, or the core is not loaded. */
        fun of(radio: StrapRadio): StrapRadioWords? {
            if (!radio.isProblem || !SwiftCore.available) return null
            // Before Android 12 the permission behind a search is the location one, so its words differ.
            val host = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) "android" else "androidLocation"
            val args = JSONObject().put("radio", radio.wire).put("host", host).toString()
            return parse(runCatching { SwiftCore.call("strap.radioText", args) }.getOrNull())
        }

        internal fun parse(json: String?): StrapRadioWords? {
            if (json == null || json == "null") return null
            return runCatching {
                val o = JSONObject(json)
                StrapRadioWords(o.getString("title"), o.getString("detail"),
                    if (o.isNull("button")) null else o.getString("button"))
            }.getOrNull()
        }
    }
}

/**
 * Bluetooth's state, read again when Android reports a change and whenever the page comes back (from the system
 * settings or a permission question), so a message about it goes away by itself.
 */
@Composable
internal fun rememberStrapRadio(): StrapRadio {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    var radio by remember { mutableStateOf(StrapRadio.read(context)) }
    DisposableEffect(context, owner) {
        val changed = object : BroadcastReceiver() {
            override fun onReceive(c: Context, intent: Intent) { radio = StrapRadio.read(context) }
        }
        val resumed = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) radio = StrapRadio.read(context)
        }
        context.registerReceiver(changed, IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED))
        owner.lifecycle.addObserver(resumed)
        onDispose {
            owner.lifecycle.removeObserver(resumed)
            runCatching { context.unregisterReceiver(changed) }
        }
    }
    return radio
}

/**
 * The one step for a Bluetooth cause: Android's own question to switch it on, the permission question, or NOOP's page
 * in the settings once Android no longer asks. Starts no search; the page does that itself.
 */
@Composable
internal fun rememberStrapRadioFix(radio: StrapRadio): () -> Unit {
    val context = LocalContext.current
    val enable = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) {}
    val permissions = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { result ->
        val activity = context.activity()
        // Refused for good: Android answers without asking, so only the settings can help.
        val silent = activity != null && result.isNotEmpty() && result.none { (permission, granted) ->
            granted || ActivityCompat.shouldShowRequestPermissionRationale(activity, permission)
        }
        if (silent) runCatching {
            context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package", context.packageName, null)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }
    return {
        when (radio) {
            StrapRadio.OFF -> runCatching { enable.launch(Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE)) }
                .onFailure {
                    runCatching {
                        context.startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    }
                }
            StrapRadio.NOT_ALLOWED -> permissions.launch(blePermissions())
            else -> Unit
        }
    }
}

private tailrec fun Context.activity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.activity()
    else -> null
}

/**
 * Why no strap can be found when that is Bluetooth itself, with the step that helps, as iOS's `StrapRadioNotice`.
 * Draws nothing while no cause is known.
 */
@Composable
internal fun StrapRadioNotice(radio: StrapRadio, modifier: Modifier = Modifier) {
    val words = remember(radio) { StrapRadioWords.of(radio) } ?: return
    val fix = rememberStrapRadioFix(radio)
    NoopCard(modifier = modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.space12)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Metrics.space12)) {
                Icon(Icons.Filled.Warning, contentDescription = null, tint = Palette.statusWarningForeground,
                    modifier = Modifier.size(20.dp))
                Text(words.title, style = NoopType.headline, color = Palette.textPrimary)
            }
            Text(words.detail, style = NoopType.subhead, color = Palette.textSecondary)
            words.button?.let { label ->
                OutlinedButton(onClick = fix) { Text(label, color = Palette.accent) }
            }
        }
    }
}
