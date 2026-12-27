package com.noop.ui.forge.studio

import android.content.Context
import android.content.Intent
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.str
import com.noop.core.StudioText
import com.noop.core.SwiftCore
import com.noop.ui.ProfileStore
import com.noop.ui.forge.Forge
import com.noop.ui.forge.ForgeCard
import com.noop.ui.forge.ForgeTokens
import com.noop.ui.forge.RowDivider
import com.noop.ui.forge.resolve
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File

/**
 * "Save as a file" on a planned endurance session, iOS `SessionFileSheet`: one row per kind of device or app, each
 * with the share sheet. The core writes the files and words the rows (`sessionFile.offers`); nothing leaves the phone
 * before the wearer shares one. Nobody has opened one on a device yet, so the sheet says so.
 *
 * Analysis migration required: no.
 */
@Composable
internal fun SessionFileSheet(session: JSONObject, profile: JSONObject, poolLengthM: Int, onClose: () -> Unit) {
    val context = LocalContext.current
    var offers by remember { mutableStateOf<List<JSONObject>?>(null) }
    LaunchedEffect(Unit) {
        offers = withContext(Dispatchers.IO) {
            runCatching {
                // The app's shared cache folder (`file_paths.xml`), emptied so an older session's file cannot be sent.
                val folder = File(context.cacheDir, "exports/session").apply { deleteRecursively(); mkdirs() }
                val args = JSONObject().put("session", session).put("profile", profile)
                    .put("poolLengthM", poolLengthM).put("directory", folder.absolutePath)
                val hrMax = ProfileStore.from(context).hrMax
                if (hrMax > 0) args.put("populationMaxHR", hrMax)
                SwiftCore.call("sessionFile.offers", args.toString())
                    ?.let { JSONObject(it).optJSONArray("offers").objects() }
            }.getOrNull()
        } ?: emptyList()
    }
    SessionSheet(title = StudioText.t("Save as a file"), onDismiss = onClose, trailing = StudioText.t("Done") to onClose) {
        Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Text(StudioText.t("Open the session on your bike computer, your watch or your trainer app."),
                 style = Forge.type.body, color = Forge.colors.text)
            val rows = offers
            when {
                rows == null -> Box(Modifier.fillMaxWidth().heightIn(min = 120.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve())
                }
                rows.isEmpty() -> Text(StudioText.t("This session cannot be written as a file."),
                                       style = Forge.type.body, color = Forge.colors.textSecondary)
                else -> ForgeCard(Modifier.fillMaxWidth(), contentPadding = 0.dp) {
                    Column {
                        rows.forEachIndexed { index, offer ->
                            if (index > 0) Box(Modifier.padding(start = 16.dp)) { RowDivider() }
                            OfferRow(offer) { path -> shareSessionFile(context, path, offer.optString("mimeType")) }
                        }
                    }
                }
            }
            Text(StudioText.t("New, please test. No one has opened these files on a device yet."),
                 style = Forge.type.caption, color = Forge.colors.textSecondary)
        }
    }
}

@Composable
private fun OfferRow(offer: JSONObject, onShare: (String) -> Unit) {
    val path = offer.str("path")
    val press = if (path != null) Modifier.clickable(onClickLabel = StudioText.t("Opens the share sheet"), role = Role.Button) { onShare(path) } else Modifier
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).then(press).semantics(mergeDescendants = true) {}
            .padding(horizontal = 16.dp, vertical = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(offer.optString("title"), style = Forge.type.body,
                 color = if (path != null) Forge.colors.text else Forge.colors.textSecondary)
            offer.str("line")?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textSecondary) }
        }
        if (path != null) {
            Icon(Icons.Rounded.Share, contentDescription = null, modifier = Modifier.size(20.dp),
                 tint = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve())
        }
    }
}

private fun shareSessionFile(context: Context, path: String, mimeType: String) {
    runCatching {
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", File(path))
        val send = Intent(Intent.ACTION_SEND).apply {
            type = mimeType
            putExtra(Intent.EXTRA_STREAM, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        context.startActivity(Intent.createChooser(send, null))
    }
}
