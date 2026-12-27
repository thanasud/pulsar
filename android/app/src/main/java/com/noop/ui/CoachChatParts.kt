package com.noop.ui

import android.content.Context
import android.graphics.BitmapFactory
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.speech.tts.TextToSpeech
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.ChevronLeft
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.FormatQuote
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.Search
import androidx.compose.animation.core.animateFloat
import androidx.compose.material.icons.filled.StopCircle
import androidx.compose.material.icons.filled.ThumbDown
import androidx.compose.material.icons.filled.ThumbUp
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material.icons.outlined.ThumbDown
import androidx.compose.material.icons.outlined.ThumbUp
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.noop.ai.ChatMsg
import com.noop.core.CoreCoach
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale

/*
 * Fork (DX23876), the chat overhaul (docs/fork/COACH_CHAT_PLAN.md): the Android twins of
 * `Strand/Screens/CoachChatParts.swift`. Logic lives in the core; these are the pieces the chat draws.
 */

/** A1: the coach's large portrait at the top of the chat; it scrolls away and the header takes over. */
@Composable
internal fun CoachChatHeroAndroid(name: String, line: String, isPrivate: Boolean, breathing: Boolean) {
    Column(
        Modifier.fillMaxWidth().padding(top = 8.dp, bottom = 4.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(contentAlignment = Alignment.BottomEnd) {
            CoachAvatar(size = 176.dp, breathing = breathing)
            if (isPrivate) {
                Icon(Icons.Filled.VisibilityOff, contentDescription = null, tint = Palette.textPrimary,
                     modifier = Modifier.clip(CircleShape).background(Palette.surfaceInset).padding(6.dp).size(18.dp))
            }
        }
        Text(name, style = NoopType.title2, color = Palette.textPrimary)
        Text(line, style = NoopType.footnote, color = if (isPrivate) Palette.accent else Palette.textTertiary,
             textAlign = TextAlign.Center)
    }
}

/** A5: what the coach is doing while a reply is written, the tool it reads by name. */
@Composable
internal fun CoachThinkingLineAndroid(text: String, memoryLine: String? = null) {
    val still = rememberPoseStill()
    val alpha = if (still) 0.8f else androidx.compose.animation.core.rememberInfiniteTransition(label = "think").animateFloat(
        0.45f, 1f, androidx.compose.animation.core.infiniteRepeatable(
            androidx.compose.animation.core.tween(900), androidx.compose.animation.core.RepeatMode.Reverse), label = "think",
    ).value
    Row(
        Modifier.fillMaxWidth().semantics { contentDescription = text },
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        CoachAvatar(size = 40.dp, breathing = true)
        Text(text, style = NoopType.subhead, color = Palette.textSecondary, modifier = Modifier.graphicsLayer { this.alpha = alpha })
    }
    // Whether this answer draws on the memory: loading (it waits up to 15 seconds) or still being built.
    if (memoryLine != null) {
        Text(memoryLine, style = NoopType.caption, color = Palette.textSecondary, modifier = Modifier.padding(start = 50.dp))
    }
}

/** A4: the icon row under a finished reply. */
@Composable
internal fun CoachReplyActionsAndroid(
    msg: ChatMsg, chrome: CoreCoach.Chrome, vm: CoachViewModel, canRegenerate: Boolean, canDeepen: Boolean,
    onQuote: () -> Unit,
) {
    val context = LocalContext.current
    val clipboard = androidx.compose.ui.platform.LocalClipboardManager.current
    val speaking by CoachSpeakerAndroid.speakingId.collectAsStateWithLifecycle()
    Row(
        Modifier.padding(start = 48.dp).horizontalScroll(rememberScrollState()),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        ActionIcon(Icons.Filled.ContentCopy, chrome.w(CW.copy)) {
            clipboard.setText(androidx.compose.ui.text.AnnotatedString(msg.text))
        }
        ActionIcon(if (speaking == msg.id) Icons.Filled.StopCircle else Icons.AutoMirrored.Filled.VolumeUp,
                   if (speaking == msg.id) chrome.w(CW.stopReading) else chrome.w(CW.readAloud),
                   tint = if (speaking == msg.id) Palette.accent else Palette.textTertiary) {
            CoachSpeakerAndroid.toggle(context, msg.id, msg.text)
        }
        ActionIcon(if (msg.rating == 1) Icons.Filled.ThumbUp else Icons.Outlined.ThumbUp, chrome.w(CW.helpful),
                   tint = if (msg.rating == 1) Palette.accent else Palette.textTertiary) {
            vm.rate(msg.id, if (msg.rating == 1) null else 1)
        }
        ActionIcon(if (msg.rating == -1) Icons.Filled.ThumbDown else Icons.Outlined.ThumbDown, chrome.w(CW.notHelpful),
                   tint = if (msg.rating == -1) Palette.accent else Palette.textTertiary) {
            vm.rate(msg.id, if (msg.rating == -1) null else -1)
        }
        ActionIcon(Icons.Filled.FormatQuote, chrome.w(CW.quote), onClick = onQuote)
        ActionIcon(Icons.Filled.Share, chrome.w(CW.share)) {
            val send = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
                type = "text/plain"; putExtra(android.content.Intent.EXTRA_TEXT, msg.text)
            }
            context.startActivity(android.content.Intent.createChooser(send, null))
        }
        if (canRegenerate) {
            ActionIcon(Icons.Filled.Refresh, chrome.w(CW.regenerate)) { vm.regenerate() }
            if (canDeepen) {
                ActionIcon(Icons.Filled.Search, chrome.w(CW.deeper)) {
                    vm.regenerate(deeper = true)
                }
            }
        }
        // B9: "1 of 2" after a regenerate; the chat continues from the version shown.
        val shown = msg.versionIndex
        if (shown != null && msg.versionCount > 1) {
            ActionIcon(Icons.Filled.ChevronLeft, chrome.w(CW.earlier), enabled = shown > 0) {
                vm.showVersion(msg.id, shown - 1)
            }
            val counter = "${shown + 1} / ${msg.versionCount}"
            Text(counter, style = NoopType.caption, color = Palette.textSecondary)
            ActionIcon(Icons.Filled.ChevronRight, chrome.w(CW.later), enabled = shown < msg.versionCount - 1) {
                vm.showVersion(msg.id, shown + 1)
            }
        }
    }
}

@Composable
private fun ActionIcon(icon: ImageVector, label: String, tint: Color = Palette.textTertiary, enabled: Boolean = true,
                       onClick: () -> Unit) {
    Box(
        Modifier.size(36.dp).clip(CircleShape).clickable(enabled = enabled, onClick = onClick)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, contentDescription = null, tint = if (enabled) tint else tint.copy(alpha = 0.35f), modifier = Modifier.size(18.dp))
    }
}

/** B3: a voice message in its bubble: play, pause, and a still waveform. */
@Composable
internal fun CoachVoiceBubbleAndroid(path: String, chrome: CoreCoach.Chrome) {
    var player by remember { mutableStateOf<MediaPlayer?>(null) }
    var playing by remember { mutableStateOf(false) }
    DisposableEffect(path) { onDispose { player?.release(); player = null } }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(if (playing) Icons.Filled.Pause else Icons.Filled.PlayArrow,
             contentDescription = if (playing) chrome.w(CW.pauseVoice) else chrome.w(CW.playVoice),
             tint = Palette.textPrimary,
             modifier = Modifier.size(32.dp).clip(CircleShape).background(Palette.surfaceBase.copy(alpha = 0.5f))
                 .clickable {
                     val p = player ?: runCatching {
                         MediaPlayer().apply { setDataSource(path); prepare(); setOnCompletionListener { playing = false } }
                     }.getOrNull()?.also { player = it }
                     if (p == null) return@clickable
                     if (playing) p.pause() else p.start()
                     playing = !playing
                 }.padding(6.dp))
        CoachWaveBarsAndroid(seed = path.hashCode())
    }
}

/** A short row of bars standing for a recording; fixed per file, so it does not jump. */
@Composable
internal fun CoachWaveBarsAndroid(seed: Int, level: Float? = null) {
    val random = remember(seed) { java.util.Random(seed.toLong()) }
    val heights = remember(seed) { List(18) { 0.3f + random.nextFloat() * 0.7f } }
    Row(horizontalArrangement = Arrangement.spacedBy(2.dp), verticalAlignment = Alignment.CenterVertically) {
        heights.forEach { h ->
            val scale = level?.let { (0.25f + it * 0.75f).coerceIn(0.2f, 1f) } ?: 1f
            Box(Modifier.width(3.dp).height((22 * h * scale).dp).clip(RoundedCornerShape(2.dp))
                    .background(Palette.textPrimary.copy(alpha = 0.7f)))
        }
    }
}

/** B1: a photo sent in the chat, from the copy kept on the device. */
@Composable
internal fun CoachPhotoThumbAndroid(path: String) {
    var bitmap by remember(path) { mutableStateOf<android.graphics.Bitmap?>(null) }
    LaunchedEffect(path) {
        bitmap = withContext(Dispatchers.IO) {
            runCatching {
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(path, bounds)
                val sample = generateSequence(1) { it * 2 }.first { bounds.outWidth / it <= 900 }
                BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = sample })
            }.getOrNull()
        }
    }
    bitmap?.let {
        Image(it.asImageBitmap(), contentDescription = null, contentScale = ContentScale.Crop,
              modifier = Modifier.widthIn(max = 220.dp).heightIn(max = 220.dp).clip(RoundedCornerShape(16.dp)))
    }
}

/** A7: the topic chips of an empty chat; tapping the chosen one clears it. */
@Composable
internal fun CoachTopicChipsAndroid(chrome: CoreCoach.Chrome, onPick: (String?) -> Unit) {
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        chrome.topics.forEach { (id, label) ->
            val chosen = chrome.topic == id
            Text(label, style = NoopType.footnote, color = if (chosen) Palette.surfaceBase else Palette.textSecondary,
                 modifier = Modifier.clip(RoundedCornerShape(50))
                     .background(if (chosen) Palette.accent else Palette.surfaceInset)
                     .clickable { onPick(if (chosen) null else id) }
                     .padding(horizontal = 12.dp, vertical = 7.dp))
        }
    }
}

/** A small removable chip over the composer: a waiting question, a quoted passage, a chosen photo. */
@Composable
internal fun CoachComposerChipAndroid(text: String, removeLabel: String, onRemove: () -> Unit) {
    Row(
        Modifier.clip(RoundedCornerShape(50)).background(Palette.surfaceInset).padding(start = 12.dp, end = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(text, style = NoopType.caption, color = Palette.textSecondary, maxLines = 1,
             overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis, modifier = Modifier.widthIn(max = 260.dp))
        Text("✕", style = NoopType.caption, color = Palette.textTertiary,
             modifier = Modifier.clip(CircleShape).clickable(onClick = onRemove).padding(8.dp)
                 .semantics { contentDescription = removeLabel })
    }
}

/** B10: pick a passage of a reply to ask about. */
@Composable
internal fun CoachPassagePickerAndroid(text: String, chrome: CoreCoach.Chrome, onPick: (String) -> Unit, onDismiss: () -> Unit) {
    val passages = remember(text) { coachPassages(text) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(chrome.w(CW.quote)) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                passages.forEach { p ->
                    Text(p, style = NoopType.subhead, color = Palette.textPrimary,
                         modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Palette.surfaceInset)
                             .clickable { onPick(p) }.padding(12.dp))
                }
            }
        },
        confirmButton = {},
        dismissButton = { TextButton(onClick = onDismiss) { Text(chrome.w(CW.cancel)) } },
    )
}

/** The lines of a reply worth quoting, as `CoachPassagePicker.passages` cuts them. */
internal fun coachPassages(text: String): List<String> =
    text.split("\n").map { coachPlain(it) }.filter { it.length > 12 }

/** The question as sent: the passage quoted, then what was asked about it (`CoachPassagePicker.quoted`). */
internal fun coachQuoted(passage: String, question: String): String =
    passage.split("\n").joinToString("\n") { "> $it" } + "\n\n" + question

/** The passage a question quotes, or null (`CoachView.quotedPassage`). */
internal fun coachQuotedPassage(text: String): String? {
    val lines = text.split("\n")
    val quoted = lines.takeWhile { it.startsWith("> ") }.map { it.removePrefix("> ") }
    if (quoted.isEmpty() || lines.size <= quoted.size) return null
    return quoted.joinToString(" ")
}

/** The question without its quote (`CoachView.shownQuestion`). */
internal fun coachShownQuestion(text: String): String {
    if (coachQuotedPassage(text) == null) return text
    return text.split("\n").dropWhile { it.startsWith("> ") || it.isEmpty() }.joinToString("\n")
}

/** Markdown reduced to what a voice should say (`CoachSpeaker.plain`). */
internal fun coachPlain(markdown: String): String {
    var text = Regex("""\[([^\]]+)\]\([^)]*\)""").replace(markdown, "$1")
    for (pattern in listOf("""[*_`#>]+""", """(?m)^\s*[-+]\s+""", """(?m)^\s*\d+\.\s+""", """\|""", """(?m)^[-: ]{3,}$""")) {
        text = Regex(pattern).replace(text, " ")
    }
    return Regex("""[ \t]{2,}""").replace(text, " ").trim()
}

/** B2: reads a reply aloud with the device's own voices; nothing leaves the phone. */
internal object CoachSpeakerAndroid {
    val speakingId = kotlinx.coroutines.flow.MutableStateFlow<String?>(null)
    private var tts: TextToSpeech? = null
    private var ready = false
    private var pending: Pair<String, String>? = null
    private val voiceScope = kotlinx.coroutines.CoroutineScope(
        kotlinx.coroutines.SupervisorJob() + Dispatchers.Main.immediate)

    fun toggle(context: Context, id: String, text: String) {
        if (speakingId.value == id) { stop(); return }
        speak(context, id, text)
    }

    fun speak(context: Context, id: String, text: String) {
        val engine = tts ?: TextToSpeech(context.applicationContext) { status ->
            ready = status == TextToSpeech.SUCCESS
            if (ready) pending?.let { (i, t) -> pending = null; say(i, t) }
        }.also { t ->
            tts = t
            t.setOnUtteranceProgressListener(object : android.speech.tts.UtteranceProgressListener() {
                override fun onStart(utteranceId: String?) {}
                override fun onDone(utteranceId: String?) { if (speakingId.value == utteranceId) speakingId.value = null }
                @Deprecated("Deprecated in Java")
                override fun onError(utteranceId: String?) { speakingId.value = null }
            })
        }
        speakingId.value = id
        if (!ready) { pending = id to text; return }
        if (engine === tts) say(id, text)
    }

    private fun say(id: String, text: String) {
        val engine = tts ?: return
        // The chosen voice and language live in the core, so they are asked off the caller's main thread.
        voiceScope.launch {
            val prefs = withContext(Dispatchers.IO) { CoreCoach.chatPrefs() }
            // Stopped, or another message asked for, while the answer was on its way.
            if (speakingId.value != id) return@launch
            prefs?.voice?.let { chosen -> engine.voices?.firstOrNull { it.name == chosen }?.let { engine.voice = it } }
            if (prefs?.voice == null) prefs?.replyLanguage?.let { engine.language = Locale.forLanguageTag(it) }
            engine.speak(coachPlain(text), TextToSpeech.QUEUE_FLUSH, null, id)
        }
    }

    fun stop() {
        tts?.stop()
        speakingId.value = null
    }

    /** The installed voices for a language tag ("de"), best first, for the settings picker. */
    fun voices(context: Context, language: String, onVoices: (List<Pair<String, String>>) -> Unit) {
        var probe: TextToSpeech? = null
        probe = TextToSpeech(context.applicationContext) { status ->
            val list = if (status == TextToSpeech.SUCCESS) probe?.voices.orEmpty()
                .filter { it.locale.language == Locale.forLanguageTag(language).language && !it.isNetworkConnectionRequired }
                .sortedByDescending { it.quality }
                .map { it.name to "${it.locale.displayName} · ${it.name.substringAfterLast('-')}" } else emptyList()
            onVoices(list)
            probe?.shutdown()
        }
    }
}

/**
 * B3: records a voice message as 16 kHz mono 16-bit PCM and hands it back as a WAV, the format the core sends
 * to the provider. The level drives the bars while recording.
 */
internal class CoachVoiceRecorder {
    private var record: AudioRecord? = null
    private var thread: Thread? = null
    private val buffer = ByteArrayOutputStream()
    @Volatile var level: Float = 0f
        private set
    @Volatile private var running = false

    @android.annotation.SuppressLint("MissingPermission")
    fun start(): Boolean {
        val rate = 16_000
        val min = AudioRecord.getMinBufferSize(rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        if (min <= 0) return false
        val r = runCatching {
            AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, rate, AudioFormat.CHANNEL_IN_MONO,
                        AudioFormat.ENCODING_PCM_16BIT, min * 2)
        }.getOrNull() ?: return false
        if (r.state != AudioRecord.STATE_INITIALIZED) { r.release(); return false }
        buffer.reset()
        record = r
        running = true
        r.startRecording()
        thread = Thread {
            val chunk = ByteArray(min)
            while (running) {
                val n = r.read(chunk, 0, chunk.size)
                if (n > 0) {
                    synchronized(buffer) { buffer.write(chunk, 0, n) }
                    var peak = 0
                    var i = 0
                    while (i + 1 < n) {
                        val v = (chunk[i].toInt() and 0xff) or (chunk[i + 1].toInt() shl 8)
                        peak = maxOf(peak, kotlin.math.abs(v.toShort().toInt())); i += 2
                    }
                    level = (peak / 32768f).coerceIn(0f, 1f)
                }
            }
        }.also { it.start() }
        return true
    }

    /** Stops and returns the recording as WAV bytes, or null when nothing was heard. */
    fun stop(): ByteArray? {
        running = false
        thread?.join(500)
        record?.runCatching { stop(); release() }
        record = null
        val pcm = synchronized(buffer) { buffer.toByteArray() }
        if (pcm.size < 16_000) return null // under half a second
        return wavHeader(pcm.size, 16_000) + pcm
    }

    fun cancel() { stop() }

    companion object {
        fun wavHeader(dataSize: Int, rate: Int): ByteArray = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN).apply {
            put("RIFF".toByteArray()); putInt(36 + dataSize); put("WAVE".toByteArray())
            put("fmt ".toByteArray()); putInt(16); putShort(1); putShort(1); putInt(rate); putInt(rate * 2)
            putShort(2); putShort(16)
            put("data".toByteArray()); putInt(dataSize)
        }.array()
    }
}

/** Reads a picked image (gallery or camera) as a JPEG no wider than 1600 px, as iOS's `coachJPEG`. */
internal fun coachJpeg(context: Context, uri: android.net.Uri): ByteArray? = runCatching {
    val bytes = context.contentResolver.openInputStream(uri)?.use { it.readBytes() } ?: return null
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
    val sample = generateSequence(1) { it * 2 }.first { bounds.outWidth / it <= 1600 }
    val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample })
    ByteArrayOutputStream().also { bitmap.compress(android.graphics.Bitmap.CompressFormat.JPEG, 80, it) }.toByteArray()
}.getOrNull()

/** A file in the app cache the camera writes into, shared through the app's FileProvider. */
internal fun coachCameraFile(context: Context): File =
    File(context.cacheDir, "coach-camera").apply { mkdirs() }.let { File(it, "shot.jpg") }
