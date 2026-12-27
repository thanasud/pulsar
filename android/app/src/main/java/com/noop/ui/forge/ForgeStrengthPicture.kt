package com.noop.ui.forge

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Picture
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Canvas
import androidx.compose.ui.graphics.drawscope.draw
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import com.noop.core.CoreStrengthRound
import com.noop.core.StudioText
import com.noop.ui.forge.studio.StudioPhotoImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

/**
 * The workout as one picture to share (iOS `StrengthWorkoutPictureSheet`): what was done, the muscles, and nothing
 * from the body. The wearer sees it first and decides about the weights; it leaves the phone only through the share sheet.
 *
 * Analysis migration required: no.
 */
@Composable
internal fun StrengthPictureSheet(workoutId: String, startTs: Long, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var showsWeights by remember { mutableStateOf(true) }
    var content by remember { mutableStateOf<CoreStrengthRound.Picture?>(null) }
    var failed by remember { mutableStateOf(false) }
    val recording = remember { Picture() }
    LaunchedEffect(workoutId, showsWeights) {
        val read = core(context) { CoreStrengthRound.picture(workoutId, showsWeights) }
        failed = read == null
        if (read != null) content = read
    }
    StrengthSheet(StudioText.t("Share as a picture"), onDismiss, confirm = StudioText.t("Share"), canConfirm = content != null,
                  onConfirm = {
                      val app = context
                      scope.launch(Dispatchers.Main.immediate + kotlinx.coroutines.NonCancellable) { sharePicture(app, recording, startTs) }
                  }) {
        val shown = content
        when {
            shown != null -> StrengthPictureCard(shown, Modifier.align(Alignment.CenterHorizontally).clip(RoundedCornerShape(24.dp)).recordInto(recording))
            failed -> ReportNote(StudioText.t("That could not be read. Try again."))
            else -> ForgePageLoading(cards = 1)
        }
        ToggleRow(StudioText.t("Show weights"), null, showsWeights) { showsWeights = it }
    }
}

/** Draws as usual and keeps what was drawn, so that the file is exactly the picture on the screen. */
private fun Modifier.recordInto(picture: Picture): Modifier = drawWithContent {
    val canvas = Canvas(picture.beginRecording(size.width.toInt(), size.height.toInt()))
    draw(this, layoutDirection, canvas, size) { this@drawWithContent.drawContent() }
    picture.endRecording()
    drawIntoCanvas { it.nativeCanvas.drawPicture(picture) }
}

/** Always dark over the photo, at a fixed size and text size, so that it looks the same from every phone. */
@Composable
private fun StrengthPictureCard(content: CoreStrengthRound.Picture, modifier: Modifier) {
    CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = 1f)) {
        Box(modifier.size(340.dp, 510.dp).semantics(mergeDescendants = true) {}) {
            StudioPhotoImage("goalPhoto_strength", Modifier.fillMaxSize())
            Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(
                ForgePhoto.shade.copy(alpha = 0.55f), ForgePhoto.shade.copy(alpha = 0.35f), ForgePhoto.shade.copy(alpha = 0.85f)))))
            Column(Modifier.fillMaxSize().padding(20.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        PictureText(content.title, 26, FontWeight.Bold, lines = 2)
                        PictureText(content.day, 14, alpha = 0.8f)
                    }
                    if (content.muscles.isNotEmpty()) ForgeTheme(dark = true) { MiniMusclePreview(content.muscles) }
                }
                Spacer(Modifier.weight(1f))
                Row(horizontalArrangement = Arrangement.spacedBy(18.dp)) {
                    content.facts.forEach { (value, label) ->
                        Column { PictureText(value, 22, FontWeight.Bold); PictureText(label, 12, alpha = 0.8f) }
                    }
                }
                content.lines.forEach { line ->
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        PictureText(line.title, 13, FontWeight.SemiBold, modifier = Modifier.weight(1f))
                        PictureText(line.detail, 13, alpha = 0.85f)
                    }
                }
                content.more?.let { PictureText(it, 12, alpha = 0.8f) }
                PictureText("NOOP Forge", 12, FontWeight.SemiBold, alpha = 0.7f)
            }
        }
    }
}

@Composable
private fun PictureText(text: String, size: Int, weight: FontWeight = FontWeight.Normal, alpha: Float = 1f, lines: Int = 1,
                        modifier: Modifier = Modifier) =
    Text(text, color = ForgePhoto.ink.copy(alpha = alpha), style = Forge.type.body.copy(fontSize = size.sp, fontWeight = weight),
         maxLines = lines, overflow = TextOverflow.Ellipsis, modifier = modifier)

/** Writes the picture as a PNG 1080 wide and opens the phone's share sheet. */
private suspend fun sharePicture(context: Context, picture: Picture, startTs: Long) {
    if (picture.width <= 0) return
    val day = java.time.Instant.ofEpochSecond(startTs).atZone(java.time.ZoneId.systemDefault()).toLocalDate()
    val file = withContext(Dispatchers.IO) {
        runCatching {
            val scale = 1080f / picture.width
            val bitmap = Bitmap.createBitmap(1080, (picture.height * scale).toInt(), Bitmap.Config.ARGB_8888)
            android.graphics.Canvas(bitmap).apply { scale(scale, scale); drawPicture(picture) }
            File(File(context.cacheDir, "exports").apply { mkdirs() }, "forge-workout-$day.png").also { out ->
                out.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
            }
        }.getOrNull()
    } ?: return
    val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
    val send = Intent(Intent.ACTION_SEND).setType("image/png").putExtra(Intent.EXTRA_STREAM, uri)
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    context.startActivity(Intent.createChooser(send, StudioText.t("Share as a picture")))
}
