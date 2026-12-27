package com.noop.ui.forge.studio

import com.noop.ui.forge.ForgePhoto
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas as AndroidCanvas
import android.graphics.Matrix
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.ParcelFileDescriptor
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import com.noop.core.CoreStudio
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.str
import com.noop.core.StudioText
import com.noop.ui.NoopPrefs
import com.noop.ui.forge.Forge
import com.noop.ui.forge.ForgeCard
import com.noop.ui.forge.ForgeMetrics
import com.noop.ui.forge.roundedFamily
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

/*
 * Fork (DX23876), Training Studio on Android: iOS `StudioStartSheet.swift`, the way into a new plan (ui-brief.md §6,
 * Entry): the quick start, four picture tiles (plan with the coach, build it yourself, proven systems, import a plan),
 * then the single-kind plans as rows. Proven systems and import open as pages inside the sheet; everything else closes
 * the sheet and the Training tab opens what was picked, so two sheets never stack. Words and figures come from the
 * core (`CoreStudioStart`, `StudioStartLogic`); a photo or PDF is read on the phone by the app's Tesseract.
 *
 * Analysis migration required: no.
 */

/** iOS `dynamicTypeSize.isAccessibilitySize`: the text is set large enough that two tiles a row cut their titles. */
@Composable
private fun accessibilitySize(): Boolean = LocalDensity.current.fontScale >= 1.3f

/** iOS `ForgeRadius.inner`. */
private val innerRadius = 10.dp

/** iOS `StudioPressStyle`: a slight give under the finger. */
@Composable
private fun Modifier.startPress(enabled: Boolean = true, onClick: () -> Unit): Modifier {
    val source = remember { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    val scale by animateFloatAsState(if (pressed) 0.97f else 1f, spring(stiffness = Spring.StiffnessMedium), label = "press")
    return this.graphicsLayer { scaleX = scale; scaleY = scale }
        .clickable(interactionSource = source, indication = null, enabled = enabled, role = Role.Button, onClick = onClick)
}

/** iOS caption2 (11 pt, regular): Forge's smallest face without its overline tracking and weight. */
@Composable
private fun caption2() = Forge.type.overline.copy(fontWeight = FontWeight.Normal, letterSpacing = TextUnit.Unspecified)

// MARK: - A picture tile

/** A photo with a soft fall to dark at its foot and a title on it: the shape of every large choice in the Studio. */
@Composable
fun StudioPictureTile(photo: String, title: String, modifier: Modifier = Modifier, subtitle: String? = null,
                      symbol: String? = null, ratio: Float = 4f / 3f) {
    // Wider at the accessibility sizes, where the tile has a row to itself.
    val shown = if (accessibilitySize()) maxOf(ratio, 16f / 9f) else ratio
    Box(modifier.fillMaxWidth().aspectRatio(shown).clip(RoundedCornerShape(studioCardRadius))) {
        StudioPhotoImage(photo, Modifier.matchParentSize())
        Box(Modifier.matchParentSize().background(Brush.verticalGradient(
            0f to ForgePhoto.shade.copy(alpha = 0f), 0.3f to ForgePhoto.shade.copy(alpha = 0f), 0.9f to ForgePhoto.shade.copy(alpha = 0.78f))))
        Column(Modifier.align(Alignment.BottomStart).padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            if (symbol != null) {
                Icon(studioSymbol(symbol), null, tint = ForgePhoto.ink, modifier = Modifier.size(15.dp))
            }
            Text(title, color = ForgePhoto.ink, maxLines = 2, overflow = TextOverflow.Ellipsis,
                 style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold, fontFamily = roundedFamily))
            if (subtitle != null) {
                Text(subtitle, color = ForgePhoto.ink, maxLines = 2, overflow = TextOverflow.Ellipsis,
                     style = Forge.type.caption, modifier = Modifier.alpha(0.85f))
            }
        }
    }
}

// MARK: - Start sheet

/** The pages the start sheet shows, as iOS's NavigationStack holds them. */
private sealed interface StartPage {
    object Start : StartPage
    object Systems : StartPage
    data class System(val id: String) : StartPage
    object Import : StartPage
}

/**
 * The way into a new plan. [onPick] gets `{"kind": "compose"|"quick"|"system"|"coach"|"importText"|"strength"|"walk"|
 * "run", "system": <id>?, "text": <import text>?}`; the caller closes the sheet and opens what was picked.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun StudioStartSheet(hasCoach: Boolean, offerWalk: Boolean, offerRun: Boolean, onDismiss: () -> Unit, offerSingle: Boolean = true,
                     onPick: (choice: JSONObject) -> Unit) {
    var stack by remember { mutableStateOf(listOf<StartPage>(StartPage.Start)) }
    val push: (StartPage) -> Unit = { stack = stack + it }
    val pop: () -> Unit = { stack = stack.dropLast(1) }
    ModalBottomSheet(onDismissRequest = onDismiss,
                     sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
                     containerColor = Forge.colors.canvas) {
        BackHandler(enabled = stack.size > 1) { pop() }
        Box(Modifier.fillMaxSize().imePadding()) {
            when (val page = stack.last()) {
                StartPage.Start -> StartContent(hasCoach, offerWalk, offerRun, offerSingle, onPick, push)
                StartPage.Systems -> StudioSystemsList(onPick = onPick, onOpen = { push(StartPage.System(it)) }, onBack = pop)
                is StartPage.System -> StudioSystemDetail(systemId = page.id, onPick = onPick, onBack = pop)
                StartPage.Import -> StudioImportView(onPick = onPick, onBack = pop)
            }
        }
    }
}

@Composable
private fun StartContent(hasCoach: Boolean, offerWalk: Boolean, offerRun: Boolean, offerSingle: Boolean,
                         onPick: (JSONObject) -> Unit, push: (StartPage) -> Unit) {
    val context = LocalContext.current
    val colors = Forge.colors
    val accent = studioTint("trainingAccent")
    val model by produceState<JSONObject?>(null, offerWalk, offerRun) {
        value = withContext(Dispatchers.IO) {
            CoreStudio.call(context, "studio.entry.startSheet",
                            JSONObject().put("offerWalk", offerWalk).put("offerRun", offerRun))
        }
    }
    fun pick(kind: String) = onPick(JSONObject().put("kind", kind))
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
           verticalArrangement = Arrangement.spacedBy(24.dp)) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(StudioText.t("New plan"), color = colors.text, modifier = Modifier.semantics { heading() },
                 style = Forge.type.heroNumber.copy(fontWeight = FontWeight.Bold))
            Text(StudioText.t("One plan for all your training, fitted to your goals and your week."),
                 style = Forge.type.body, color = colors.textSecondary)
        }
        // The fastest way in leads, as the one big picture with the Training orange to press.
        Box(Modifier.fillMaxWidth().heightIn(min = 240.dp).clip(RoundedCornerShape(studioCardRadius))
                .semantics(mergeDescendants = true) {}.startPress { pick("quick") }) {
            StudioPhotoImage("studioPhoto_quick", Modifier.matchParentSize())
            Box(Modifier.matchParentSize().background(Brush.verticalGradient(
                listOf(ForgePhoto.shade.copy(alpha = 0f), ForgePhoto.shade.copy(alpha = 0.75f)))))
            Row(Modifier.align(Alignment.BottomStart).fillMaxWidth().padding(20.dp),
                verticalAlignment = Alignment.Bottom) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(StudioText.t("Quick start"), color = studioOnPhoto,
                         style = Forge.type.title1.copy(fontFamily = roundedFamily, fontWeight = FontWeight.Bold))
                    Text(StudioText.t("Your goals, your time, done. Everything stays adjustable."),
                         color = studioOnPhotoSecondary, style = Forge.type.body.copy(fontWeight = FontWeight.Medium))
                }
                Spacer(Modifier.width(8.dp))
                Box(Modifier.size(52.dp).clip(CircleShape).background(accent).clearAndSetSemantics {},
                    contentAlignment = Alignment.Center) {
                    Icon(studioSymbol("bolt.fill"), null, tint = studioOnAccent(), modifier = Modifier.size(22.dp))
                }
            }
        }
        // Two picture tiles a row; one at the accessibility text sizes, where two would cut their titles off.
        val tiles: List<@Composable (Modifier) -> Unit> = listOf(
            { m -> StudioPictureTile("studioPhoto_coach", StudioText.t("Plan with the coach"),
                    m.alpha(if (hasCoach) 1f else 0.5f).startPress(enabled = hasCoach) { pick("coach") },
                    subtitle = if (hasCoach) null else StudioText.t("Needs the coach"), symbol = "sparkles") },
            { m -> StudioPictureTile("scene_wishes", StudioText.t("Build it yourself"),
                    m.startPress { pick("compose") }, symbol = "square.stack.3d.up.fill") },
            { m -> StudioPictureTile("goalPhoto_strength", model?.optString("systemsTitle").orEmpty(),
                    m.startPress { push(StartPage.Systems) }, symbol = "checkmark.seal.fill") },
            { m -> StudioPictureTile("studioPhoto_import", StudioText.t("Import a plan"),
                    m.alpha(if (hasCoach) 1f else 0.5f).startPress(enabled = hasCoach) { push(StartPage.Import) },
                    subtitle = if (hasCoach) null else StudioText.t("Needs the coach"), symbol = "doc.viewfinder") },
        )
        val perRow = if (accessibilitySize()) 1 else 2
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            for (row in tiles.chunked(perRow)) {
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    for (tile in row) tile(Modifier.weight(1f))
                }
            }
        }
        // The plans of one kind only; the Studio's own page leaves them to the Training tab.
        if (offerSingle) Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(StudioText.t("Just one kind"), style = Forge.type.title2, color = colors.text,
                 modifier = Modifier.semantics { heading() })
            ForgeCard(Modifier.fillMaxWidth(), radius = studioCardRadius, contentPadding = 0.dp) {
                model?.optJSONArray("rows").objects().forEachIndexed { index, row ->
                    // Each kind in its own colour, as its sessions wear it on the plan.
                    if (index > 0) Box(Modifier.padding(start = 72.dp).fillMaxWidth().height(ForgeMetrics.hairline)
                                           .background(colors.divider))
                    KindRow(row) { pick(row.optString("choice")) }
                }
            }
        }
    }
}

@Composable
private fun KindRow(row: JSONObject, onClick: () -> Unit) {
    val colors = Forge.colors
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}
            .clickable(role = Role.Button, onClick = onClick).padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        StudioDeepSymbol(row.optString("symbol"), studioTint(row.optString("tint")), size = 40.dp)
        Spacer(Modifier.width(16.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(row.optString("title"), style = Forge.type.headline, color = colors.text)
            Text(row.optString("subtitle"), style = Forge.type.caption, color = colors.textSecondary)
        }
        Spacer(Modifier.width(8.dp))
        Chevron()
    }
}

@Composable
private fun Chevron() {
    Icon(studioSymbol("chevron.right"), null, tint = Forge.colors.textTertiary, modifier = Modifier.size(14.dp))
}

/** A page inside the sheet: a bar with the way back and the inline title, the content, and an optional bottom bar. */
@Composable
private fun SheetPage(title: String, onBack: () -> Unit, bottom: (@Composable () -> Unit)? = null,
                      content: @Composable () -> Unit) {
    val colors = Forge.colors
    Column(Modifier.fillMaxSize()) {
        Box(Modifier.fillMaxWidth().heightIn(min = 44.dp).padding(horizontal = 8.dp)) {
            Box(Modifier.align(Alignment.CenterStart).size(44.dp).clip(CircleShape)
                    .semantics { contentDescription = StudioText.t("Back") }
                    .clickable(role = Role.Button, onClick = onBack), contentAlignment = Alignment.Center) {
                Icon(studioSymbol("chevron.left"), null, tint = studioTint("trainingAccent"))
            }
            Text(title, style = Forge.type.headline, color = colors.text, maxLines = 1, overflow = TextOverflow.Ellipsis,
                 modifier = Modifier.align(Alignment.Center).padding(horizontal = 52.dp).semantics { heading() })
        }
        Box(Modifier.weight(1f).fillMaxWidth()) { content() }
        if (bottom != null) {
            Box(Modifier.fillMaxWidth().background(colors.surface).padding(16.dp)) { bottom() }
        }
    }
}

/** iOS `.borderedProminent` in Training's orange, full width, at least 44 high; grey text while disabled. */
@Composable
private fun ProminentButton(text: String, enabled: Boolean = true, onClick: () -> Unit) {
    val accent = studioTint("trainingAccent")
    Box(Modifier.fillMaxWidth().heightIn(min = 44.dp).clip(RoundedCornerShape(12.dp))
            .background(if (enabled) accent else studioFill())
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 10.dp), contentAlignment = Alignment.Center) {
        Text(text, style = Forge.type.headline, color = if (enabled) studioOnAccent() else Forge.colors.textSecondary)
    }
}

// MARK: - Proven systems

/** Proven systems by area: each a photo, its name, who it suits and its figures. */
@Composable
fun StudioSystemsList(onPick: (JSONObject) -> Unit, onOpen: (String) -> Unit, onBack: () -> Unit) {
    val context = LocalContext.current
    val colors = Forge.colors
    val model by produceState<JSONObject?>(null) {
        value = withContext(Dispatchers.IO) { CoreStudio.call(context, "studio.entry.systems") }
    }
    val large = accessibilitySize()
    SheetPage(model?.optString("title").orEmpty(), onBack) {
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
               verticalArrangement = Arrangement.spacedBy(24.dp)) {
            Text(StudioText.t("Methods with a long record. Each one is fitted to your week, your data and your limits, like any plan."),
                 style = Forge.type.body, color = colors.textSecondary)
            for (area in model?.optJSONArray("areas").objects()) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(area.optString("title"), style = Forge.type.title2, color = colors.text,
                         modifier = Modifier.semantics { heading() })
                    for (system in area.optJSONArray("systems").objects()) {
                        SystemRow(system, large) { onOpen(system.optString("id")) }
                    }
                }
            }
        }
    }
}

@Composable
private fun SystemRow(system: JSONObject, large: Boolean, onClick: () -> Unit) {
    val colors = Forge.colors
    ForgeCard(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}.startPress(onClick = onClick),
              radius = studioCardRadius, contentPadding = 12.dp) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            // Photo beside the text; above it at the accessibility sizes, where the text needs the whole width.
            val text: @Composable () -> Unit = {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(system.optString("name"), color = colors.text,
                         style = Forge.type.headline.copy(fontFamily = roundedFamily))
                    Text(system.optString("suits"), style = Forge.type.caption, color = colors.textSecondary,
                         maxLines = if (large) Int.MAX_VALUE else 2, overflow = TextOverflow.Ellipsis)
                    // The figures in the text colour: the kind's colours are too light on the card for small type.
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                        Box(Modifier.size(8.dp).clip(CircleShape).background(studioTint(system.optString("tint")))
                                .clearAndSetSemantics {})
                        Text(system.optString("summary"), color = colors.text,
                             style = Forge.type.captionNumber.copy(fontFamily = roundedFamily, fontWeight = FontWeight.Normal))
                    }
                }
            }
            if (large) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    StudioPhotoImage(system.optString("photo"),
                                     Modifier.fillMaxWidth().height(120.dp).clip(RoundedCornerShape(innerRadius)))
                    text()
                }
            } else {
                Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    StudioPhotoImage(system.optString("photo"), Modifier.size(72.dp).clip(RoundedCornerShape(innerRadius)))
                    text()
                }
            }
            Spacer(Modifier.width(4.dp))
            Chevron()
        }
    }
}

/** One proven system: its picture, three figures, how it works, a usual week, and "Fit it to my week". */
@Composable
fun StudioSystemDetail(systemId: String, onPick: (JSONObject) -> Unit, onBack: () -> Unit) {
    val context = LocalContext.current
    val colors = Forge.colors
    val model by produceState<JSONObject?>(null, systemId) {
        value = withContext(Dispatchers.IO) {
            val weekStartsOn = NoopPrefs.of(context).getString("training.weekStartsOn", null) ?: "monday"
            CoreStudio.call(context, "studio.entry.system", JSONObject().put("id", systemId).put("weekStartsOn", weekStartsOn))
        }
    }
    // The picture carries the name; the bar keeps only the way back.
    SheetPage("", onBack, bottom = {
        ProminentButton(StudioText.t("Fit it to my week")) {
            onPick(JSONObject().put("kind", "system").put("system", systemId))
        }
    }) {
        val m = model ?: return@SheetPage
        val large = accessibilitySize()
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
               verticalArrangement = Arrangement.spacedBy(24.dp)) {
            StudioPictureTile(m.optString("photo"), m.optString("name"), subtitle = m.optString("area"), ratio = 16f / 10f)
            // Three figures in a row; under each other at the accessibility sizes, where their labels would break.
            val figures = listOf(m.optString("weeks") to StudioText.t("weeks"),
                                 m.optString("days") to StudioText.t("days a week"),
                                 m.optString("clock") to StudioText.t("hours a week"))
            if (large) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    for ((value, label) in figures) Figure(value, label, Modifier.fillMaxWidth())
                }
            } else {
                Row { for ((value, label) in figures) Figure(value, label, Modifier.weight(1f)) }
            }
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(StudioText.t("How it works"), style = Forge.type.title2, color = colors.text,
                     modifier = Modifier.semantics { heading() })
                Text(m.optString("method"), style = Forge.type.body, color = colors.text)
                Text(m.optString("suits"), style = Forge.type.body, color = colors.textSecondary)
            }
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(StudioText.t("A usual week"), style = Forge.type.title2, color = colors.text,
                     modifier = Modifier.semantics { heading() })
                WeekStrip(m)
                Text(StudioText.t("The figures are minutes. You change the days and minutes on the next step."),
                     style = Forge.type.caption, color = colors.textSecondary)
            }
        }
    }
}

@Composable
private fun Figure(value: String, label: String, modifier: Modifier) {
    Column(modifier.semantics(mergeDescendants = true) {}) {
        Text(value, color = Forge.colors.text, style = Forge.type.title2.copy(fontFamily = roundedFamily))
        Text(label, style = Forge.type.caption, color = Forge.colors.textSecondary)
    }
}

/** The week as seven columns, each as tall as its minutes, in the system's colour: the rhythm at a glance. */
@Composable
private fun WeekStrip(m: JSONObject) {
    val colors = Forge.colors
    val tint = studioTint(m.optString("tint"))
    val most = maxOf(m.optInt("most", 1), 1)
    ForgeCard(Modifier.fillMaxWidth(), radius = studioCardRadius, contentPadding = 16.dp) {
        Row(Modifier.fillMaxWidth().height(112.dp), verticalAlignment = Alignment.Bottom,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (day in m.optJSONArray("week").objects()) {
                val minutes = day.optInt("minutes")
                Column(Modifier.weight(1f).fillMaxHeight().clearAndSetSemantics { contentDescription = day.optString("label") },
                       verticalArrangement = Arrangement.spacedBy(4.dp, Alignment.Bottom),
                       horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(if (minutes > 0) StudioText.t("%lld", minutes) else "", style = caption2().copy(fontFamily = roundedFamily),
                         color = colors.textSecondary)
                    val height: Dp = if (minutes > 0) maxOf(8f, 72f * minutes / most).dp else 4.dp
                    Box(Modifier.fillMaxWidth().height(height).clip(RoundedCornerShape(4.dp))
                            .background(if (minutes > 0) tint else studioFill()))
                    Text(day.optString("short"), style = caption2(), color = colors.textSecondary, maxLines = 1)
                }
            }
        }
    }
}

// MARK: - Import

/**
 * Import a plan: a photo, a PDF or pasted text. The text is read on the phone (the app's Tesseract for a photo and for
 * each page of a PDF); only that text goes to the coach, which turns it into a draft the engine checks.
 */
@Composable
fun StudioImportView(onPick: (JSONObject) -> Unit, onBack: () -> Unit) {
    val context = LocalContext.current
    val colors = Forge.colors
    val accent = studioTint("trainingAccent")
    val scope = rememberCoroutineScope()
    var text by rememberSaveable { mutableStateOf("") }
    var reading by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }
    val ready by produceState(false, text, reading) {
        value = withContext(Dispatchers.IO) {
            CoreStudio.call(context, "studio.entry.importReady", JSONObject().put("text", text).put("reading", reading))
                ?.optBoolean("ready") == true
        }
    }

    /** Adds what was read below the text (core `StudioStartLogic.appended`), or says nothing was found in it. */
    suspend fun append(read: String?, failed: String) {
        if (read == null) { problem = failed; return }
        val out = withContext(Dispatchers.IO) {
            CoreStudio.call(context, "studio.entry.importAppend", JSONObject().put("text", text).put("read", read))
        } ?: return
        if (out.optBoolean("empty")) problem = StudioText.t("No text found in it.")
        else { problem = null; text = out.optString("text") }
    }

    val photoPicker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            reading = true
            val read = withContext(Dispatchers.IO) { StudioImportReader.photo(context, uri) }
            append(read, StudioText.t("That photo could not be opened."))
            reading = false
        }
    }
    val pdfPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            reading = true
            val read = withContext(Dispatchers.IO) { StudioImportReader.pdf(context, uri) }
            append(read, StudioText.t("That PDF could not be opened."))
            reading = false
        }
    }

    SheetPage(StudioText.t("Import a plan"), onBack, bottom = {
        ProminentButton(StudioText.t("Give it to the coach"), enabled = ready) {
            onPick(JSONObject().put("kind", "importText").put("text", text))
        }
    }) {
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
               verticalArrangement = Arrangement.spacedBy(24.dp)) {
            Text(StudioText.t("A plan from a coach, a book or another app. The coach reads it and builds it in the Studio as a draft; you see it before anything changes."),
                 style = Forge.type.body, color = colors.textSecondary)
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                ImportSource("photo.on.rectangle", StudioText.t("Photo"), Modifier.weight(1f)) {
                    photoPicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                }
                ImportSource("doc.richtext", StudioText.t("PDF"), Modifier.weight(1f)) {
                    pdfPicker.launch(arrayOf("application/pdf"))
                }
            }
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(StudioText.t("The plan as text"), style = Forge.type.title2, color = colors.text,
                         modifier = Modifier.weight(1f))
                    if (reading) CircularProgressIndicator(Modifier.size(20.dp), color = colors.textSecondary, strokeWidth = 2.dp)
                }
                ForgeCard(Modifier.fillMaxWidth(), radius = studioCardRadius, contentPadding = 8.dp) {
                    Box(Modifier.fillMaxWidth().heightIn(min = 200.dp)) {
                        BasicTextField(text, { text = it }, textStyle = Forge.type.body.copy(color = colors.text),
                                       cursorBrush = SolidColor(accent),
                                       modifier = Modifier.fillMaxWidth().heightIn(min = 200.dp).padding(8.dp))
                        if (text.isEmpty()) {
                            Text(StudioText.t("Paste it here, or pick a photo or PDF above."), style = Forge.type.body,
                                 color = colors.textTertiary, modifier = Modifier.padding(8.dp).clearAndSetSemantics {})
                        }
                    }
                }
                problem?.let { Text(it, style = Forge.type.caption, color = colors.textSecondary) }
                Text(StudioText.t("Photos and PDFs are read on your phone. Only the text goes to your coach."),
                     style = Forge.type.caption, color = colors.textSecondary)
            }
        }
    }
}

@Composable
private fun ImportSource(symbol: String, title: String, modifier: Modifier, onClick: () -> Unit) {
    ForgeCard(modifier.semantics(mergeDescendants = true) {}.startPress(onClick = onClick),
              radius = studioCardRadius, contentPadding = 0.dp) {
        Column(Modifier.fillMaxWidth().heightIn(min = 88.dp), verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically),
               horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(studioSymbol(symbol), null, tint = studioTint("trainingAccent"), modifier = Modifier.size(22.dp))
            Text(title, style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
        }
    }
}

/**
 * Text from a photo or a PDF, read on the phone by the app's Tesseract (the fast German and English models the food
 * label scan ships in assets/tessdata). iOS reads a photo with Vision and a PDF's own text layer with PDFKit; Android
 * has no PDF text reader, so each page is drawn and read like a photo. Null when the file could not be opened.
 */
internal object StudioImportReader {
    /** The most PDF pages read: each page is recognised like a photo, which takes a second or two. */
    private const val PDF_PAGES = 30

    fun photo(context: Context, uri: Uri): String? = runCatching {
        val bytes = context.contentResolver.openInputStream(uri)?.use { it.readBytes() } ?: return null
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth <= 0) return null
        // At most about 3000 pixels on the long side: enough for print on a page, small enough for the phone's memory.
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= 3000) sample *= 2
        val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size,
                                                    BitmapFactory.Options().apply { inSampleSize = sample }) ?: return null
        // A phone photo is often stored on its side with the turn in its EXIF; the text has to stand upright.
        val degrees = runCatching {
            when (android.media.ExifInterface(bytes.inputStream()).getAttributeInt(
                android.media.ExifInterface.TAG_ORIENTATION, android.media.ExifInterface.ORIENTATION_NORMAL)) {
                android.media.ExifInterface.ORIENTATION_ROTATE_90 -> 90f
                android.media.ExifInterface.ORIENTATION_ROTATE_180 -> 180f
                android.media.ExifInterface.ORIENTATION_ROTATE_270 -> 270f
                else -> 0f
            }
        }.getOrDefault(0f)
        val upright = if (degrees == 0f) decoded else
            Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, Matrix().apply { postRotate(degrees) }, true)
                .also { if (it !== decoded) decoded.recycle() }
        try { recognise(context, upright) } finally { upright.recycle() }
    }.getOrNull()

    fun pdf(context: Context, uri: Uri): String? = runCatching {
        val descriptor: ParcelFileDescriptor = context.contentResolver.openFileDescriptor(uri, "r") ?: return null
        // The renderer owns the descriptor and closes it with itself.
        run {
            PdfRenderer(descriptor).use { renderer ->
                (0 until minOf(renderer.pageCount, PDF_PAGES)).mapNotNull { index ->
                    renderer.openPage(index).use { page ->
                        // Three pixels a point: print of 10 points stands about 20 pixels high for the recogniser.
                        val bitmap = Bitmap.createBitmap(page.width * 3, page.height * 3, Bitmap.Config.ARGB_8888)
                        try {
                            AndroidCanvas(bitmap).drawColor(android.graphics.Color.WHITE)
                            page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                            recognise(context, bitmap)
                        } finally { bitmap.recycle() }
                    }
                }.joinToString("\n")
            }
        }
    }.getOrNull()

    /** The lines Tesseract reads in [bitmap], one per line as Vision's results are joined on the iPhone. */
    private fun recognise(context: Context, bitmap: Bitmap): String? {
        val root = java.io.File(context.filesDir, "tesseract")
        val data = java.io.File(root, "tessdata").apply { mkdirs() }
        for (name in listOf("deu.traineddata", "eng.traineddata")) {
            val target = java.io.File(data, name)
            if (!target.isFile || target.length() == 0L) {
                context.assets.open("tessdata/$name").use { input -> target.outputStream().use { input.copyTo(it) } }
            }
        }
        val api = com.googlecode.tesseract.android.TessBaseAPI()
        try {
            if (!api.init(root.absolutePath, "deu+eng")) return null
            api.setImage(bitmap)
            return api.getUTF8Text().orEmpty().lines().map { it.trim() }.filter { it.isNotEmpty() }.joinToString("\n")
        } finally {
            api.recycle()
        }
    }
}

// MARK: - Demo pages (debug screenshots)

/**
 * iOS `StudioDemoPage` (DEBUG only): the Intent string extra `demo_studio` (iOS `--demo-studio <page>`) opens one
 * Studio page over the Training tab once the followed plan has loaded, so a photo round needs no taps. Pages: plan,
 * audit, forecast, profile, guided, builder, completion (the screen after a guided session), strength (a strength
 * session's editor), triathlon (the plan of one) and triathlonRace (the race page of one in nine days), both
 * written when they are asked for, and of a plan with a race: race, raceSetup, shoes, sweat and weather. Release builds never read the extra; it opens once per launch.
 */
object StudioDemoPage {
    const val EXTRA = "demo_studio"
    val pages = setOf("plan", "audit", "forecast", "profile", "guided", "builder", "completion", "strength",
                      "triathlon", "triathlonRace", "race", "raceSetup", "shoes", "sweat", "weather")
    /** These pages need a race; the demo's is written when they are asked for. */
    val racePages = setOf("triathlonRace", "race", "raceSetup", "shoes", "sweat", "weather")
    private var opened = false

    /** The requested page, once per launch; null in a release build, without the extra or for an unknown name. */
    fun requested(context: Context): String? {
        if (!com.noop.BuildConfig.DEMO_ROUTES || opened) return null
        var c: Context? = context
        while (c is android.content.ContextWrapper && c !is android.app.Activity) c = c.baseContext
        val name = (c as? android.app.Activity)?.intent?.getStringExtra(EXTRA) ?: return null
        opened = true
        return name.takeIf { it in pages }
    }
}

/** One Studio page over the followed plan, as iOS's `StudioDemoPageView` shows it; nothing while no plan is followed. */
@Composable
fun StudioDemoPageView(page: String, onClose: () -> Unit, heartRate: () -> Int? = { null }) {
    val context = LocalContext.current
    var race by remember { mutableStateOf<String?>(null) }
    val model by produceState<JSONObject?>(null) {
        if (page in StudioDemoPage.racePages) race = com.noop.core.CoreRace.call(context, "demo", JSONObject().put("page", page))?.str("goalId")
        value = withContext(Dispatchers.IO) { CoreStudio.call(context, "studio.entry.demoPage", JSONObject().put("page", page)) }
    }
    val m = model ?: return
    val plan = m.optJSONObject("plan") ?: return
    when (page) {
        "plan", "triathlon" -> com.noop.ui.forge.ForgeOverlayHost { StudioPlanView(plan, onClose = onClose, heartRate = heartRate) }
        "audit" -> m.optJSONObject("audit")?.let { StudioAuditView(plan, it, experience = m.optString("experience"), onClose = onClose) }
        "forecast" -> StudioForecastPage(plan, onClose = onClose)
        "profile" -> m.optJSONObject("profile")?.let {
            StudioAthleteProfileView(it, detailed = m.optBoolean("detailed"), setup = plan.optJSONObject("setup"), onClose = onClose)
        }
        "guided" -> m.optJSONObject("endurance")?.let { session ->
            StudioGuidedSessionView(JSONObject().put("session", session).put("profile", m.optJSONObject("profile"))
                                        .put("records", false),
                                    heartRate = heartRate, onFinish = { onClose() })
        }
        "completion" -> m.optJSONObject("endurance")?.let { session ->
            val recap by produceState<JSONObject?>(null, session.toString()) {
                value = withContext(Dispatchers.IO) {
                    CoreStudio.call(context, "studio.session.recap",
                                    JSONObject().put("session", session).put("plan", plan).put("week", m.optInt("week")))
                }?.optJSONObject("recap")
            }
            com.noop.ui.forge.ForgeTheme(dark = true) {
                Box(Modifier.fillMaxSize().background(Forge.colors.canvas).padding(24.dp)) {
                    StudioCompletionView(session, seconds = 41 * 60, recap = recap,
                                         tint = studioTint(m.optString("enduranceTint")), onSave = {}, onNotNow = {})
                }
            }
        }
        "strength" -> m.optJSONObject("strength")?.let { session ->
            StudioSessionSheet(session, detailed = m.optBoolean("detailed"), onSave = {}, onRemove = {},
                               setup = plan.optJSONObject("setup"), onDismiss = onClose)
        }
        "race", "triathlonRace" -> RacePageView(plan, race, onClose = onClose)
        "raceSetup" -> race?.let { RaceSetupPage(JSONObject().put("plan", plan).put("goalId", it), onClose = onClose, onSaved = { onClose() }) }
        "shoes" -> RaceShoesPage(onClose)
        "sweat" -> RaceSweatPage(onClose)
        "weather" -> Box(Modifier.fillMaxSize().background(Forge.colors.canvas)) { com.noop.ui.forge.WeatherSettingsPage(onClose) }
        // iOS shows nothing for the builder page (`EmptyView`).
        else -> Unit
    }
}
