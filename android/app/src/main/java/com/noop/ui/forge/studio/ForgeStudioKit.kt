package com.noop.ui.forge.studio

import com.noop.ui.forge.ForgeDisplaySize
import com.noop.ui.forge.systemFill
import com.noop.ui.forge.ForgePhoto
import android.annotation.SuppressLint
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.material.icons.automirrored.rounded.DirectionsRun
import androidx.compose.material.icons.automirrored.rounded.DirectionsWalk
import androidx.compose.material.icons.automirrored.rounded.MenuBook
import androidx.compose.material.icons.automirrored.rounded.ShowChart
import androidx.compose.material.icons.automirrored.rounded.Undo
import androidx.compose.material.icons.automirrored.rounded.VolumeOff
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.composed
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.core.CoreStudio.bool
import com.noop.core.CoreStudio.dbl
import com.noop.core.CoreStudio.int
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.str
import com.noop.core.CoreStudio.strings
import com.noop.core.StudioText
import com.noop.ui.forge.Forge
import com.noop.ui.forge.ForgeMetrics
import com.noop.ui.forge.ForgeTokens
import com.noop.ui.forge.forgeSportTint
import com.noop.ui.forge.resolve
import org.json.JSONObject

/*
 * Fork (DX23876), Training Studio on Android: the shared pieces of iOS `StudioKit.swift` and `StudioVisuals.swift`.
 * Every composable has the iOS view's name; a card's words come from the core (`CoreStudioKit`). See
 * docs/fork/android/STUDIO-PARITY.md.
 */

/** A `StudioTint` token (`sport:<key>`, `charge`, `rest`, `trainingAccent`, `food`) as the Forge colour iOS uses. */
@Composable
fun studioTint(token: String?): Color = when {
    token == null -> ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
    token.startsWith("sport:") -> forgeSportTint(token.removePrefix("sport:"))
    token == "charge" -> Forge.colors.charge
    token == "rest" -> Forge.colors.rest
    token == "food" -> Forge.colors.food
    else -> ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
}

/** iOS `ForgeColor.onTrainingAccent`: text on the Studio's orange buttons. */
@Composable
fun studioOnAccent(): Color = ForgeTokens.StrandPalette.forgeOnTrainingAccent.resolve()

/** iOS `ForgeColor.fill` (grey 0x767680 at 13 % light, 26 % dark): quiet tracks and the selected week's column. */
@Composable
fun studioFill(): Color = Forge.colors.systemFill

/** iOS `ForgeColor.onDarkPhoto` and `onDarkPhotoSecondary`: white, and white at 78 %. */
val studioOnPhoto = ForgePhoto.ink
val studioOnPhotoSecondary = ForgePhoto.ink.copy(alpha = 0.78f)

/** iOS `ForgeRadius.card`. */
val studioCardRadius: Dp get() = ForgeMetrics.cardRadius

/** An SF Symbol name as the Material icon the Studio shows for it; every name the Studio uses is listed. */
fun studioSymbol(name: String?): ImageVector = when (name) {
    "arrow.down" -> Icons.Rounded.ArrowDownward
    "arrow.up" -> Icons.Rounded.ArrowUpward
    "arrow.up.right" -> Icons.Rounded.NorthEast
    "arrow.down.right" -> Icons.Rounded.SouthEast
    "arrow.right" -> Icons.AutoMirrored.Rounded.ArrowForward
    "archivebox" -> Icons.Rounded.Inventory2
    "bag.fill" -> Icons.Rounded.ShoppingBag
    "bed.double.fill" -> Icons.Rounded.Bed
    "car.fill" -> Icons.Rounded.DirectionsCar
    "circle.grid.3x3.fill" -> Icons.Rounded.Grain
    "cloud.rain.fill" -> Icons.Rounded.Umbrella
    "cloud.sun.fill" -> Icons.Rounded.WbCloudy
    "cup.and.saucer.fill" -> Icons.Rounded.LocalCafe
    "doc.badge.plus" -> Icons.Rounded.UploadFile
    "drop.fill" -> Icons.Rounded.WaterDrop
    "flag" -> Icons.Rounded.OutlinedFlag
    "flashlight.on.fill" -> Icons.Rounded.FlashlightOn
    "location.fill" -> Icons.Rounded.MyLocation
    "map" -> Icons.Rounded.Map
    "mappin" -> Icons.Rounded.Place
    "moon.fill" -> Icons.Rounded.DarkMode
    "person.3.fill" -> Icons.Rounded.Groups
    "sun.max.fill" -> Icons.Rounded.WbSunny
    "arrow.forward.circle" -> Icons.AutoMirrored.Rounded.ArrowForward
    "arrow.left.arrow.right" -> Icons.Rounded.SwapHoriz
    "arrow.triangle.2.circlepath", "clock.arrow.circlepath" -> Icons.Rounded.Autorenew
    "arrow.uturn.left", "arrow.uturn.up" -> Icons.AutoMirrored.Rounded.Undo
    "bandage.fill" -> Icons.Rounded.Healing
    "bell.slash" -> Icons.Rounded.NotificationsOff
    "bolt.fill", "charge" -> Icons.Rounded.Bolt
    "bolt.heart.fill" -> Icons.Rounded.MonitorHeart
    "book.closed.fill", "books.vertical" -> Icons.AutoMirrored.Rounded.MenuBook
    "calendar" -> Icons.Rounded.CalendarMonth
    "calendar.badge.minus" -> Icons.Rounded.EventBusy
    "calendar.badge.plus" -> Icons.Rounded.EventAvailable
    "chair.fill" -> Icons.Rounded.Chair
    "chart.line.uptrend.xyaxis" -> Icons.AutoMirrored.Rounded.ShowChart
    "checkmark" -> Icons.Rounded.Check
    "checkmark.circle.fill" -> Icons.Rounded.CheckCircle
    "lightbulb.fill" -> Icons.Rounded.Lightbulb
    "checkmark.seal.fill" -> Icons.Rounded.Verified
    "chevron.down" -> Icons.Rounded.KeyboardArrowDown
    "chevron.up" -> Icons.Rounded.KeyboardArrowUp
    "chevron.left" -> Icons.Rounded.ChevronLeft
    "chevron.right" -> Icons.Rounded.ChevronRight
    "link" -> Icons.Rounded.Link
    "checklist" -> Icons.Rounded.Checklist
    "house.fill" -> Icons.Rounded.Home
    "tree.fill" -> Icons.Rounded.Park
    "bell", "bell.fill" -> Icons.Rounded.Notifications
    "metronome" -> Icons.Rounded.Speed
    "doc.richtext", "doc.text" -> Icons.Rounded.Description
    "doc.viewfinder" -> Icons.Rounded.DocumentScanner
    "dumbbell.fill", "figure.strengthtraining.traditional", "figure.strengthtraining.functional", "strength" ->
        Icons.Rounded.FitnessCenter
    "ellipsis" -> Icons.Rounded.MoreHoriz
    "equal.circle.fill" -> Icons.Rounded.DragHandle
    "exclamationmark.circle" -> Icons.Rounded.ErrorOutline
    "figure.flexibility", "mobility" -> Icons.Rounded.SelfImprovement
    "figure.hiking", "hiking" -> Icons.Rounded.Hiking
    "figure.mixed.cardio", "interval" -> Icons.Rounded.SportsGymnastics
    "figure.outdoor.cycle", "cycling" -> Icons.Rounded.DirectionsBike
    "figure.pool.swim", "swimming" -> Icons.Rounded.Pool
    "figure.rower", "rowing" -> Icons.Rounded.Rowing
    "figure.run", "running" -> Icons.AutoMirrored.Rounded.DirectionsRun
    "figure.stand" -> Icons.Rounded.Accessibility
    "figure.walk", "walking" -> Icons.AutoMirrored.Rounded.DirectionsWalk
    "flag.checkered" -> Icons.Rounded.SportsScore
    "flag.fill" -> Icons.Rounded.Flag
    "flame.fill" -> Icons.Rounded.LocalFireDepartment
    "fork.knife", "food" -> Icons.Rounded.Restaurant
    "forward.end.fill" -> Icons.Rounded.SkipNext
    "hand.point.up.left.fill" -> Icons.Rounded.TouchApp
    "hand.raised.fill" -> Icons.Rounded.PanTool
    "hand.thumbsdown" -> Icons.Rounded.ThumbDown
    "hand.thumbsup" -> Icons.Rounded.ThumbUp
    "heart.fill" -> Icons.Rounded.Favorite
    "heart.text.square.fill" -> Icons.Rounded.MonitorHeart
    "hourglass" -> Icons.Rounded.HourglassBottom
    "info.circle" -> Icons.Rounded.Info
    "key.fill" -> Icons.Rounded.Key
    "leaf", "leaf.fill" -> Icons.Rounded.Spa
    "link.badge.plus" -> Icons.Rounded.AddLink
    "moon.zzz.fill", "rest" -> Icons.Rounded.Bedtime
    "pause.circle" -> Icons.Rounded.PauseCircle
    "pause.fill" -> Icons.Rounded.Pause
    "person.text.rectangle" -> Icons.Rounded.Badge
    "photo.on.rectangle" -> Icons.Rounded.PhotoLibrary
    "play.fill" -> Icons.Rounded.PlayArrow
    "plus" -> Icons.Rounded.Add
    "plus.circle", "plus.circle.fill" -> Icons.Rounded.AddCircle
    "scalemass", "scalemass.fill" -> Icons.Rounded.MonitorWeight
    "slider.horizontal.3" -> Icons.Rounded.Tune
    "sparkles" -> Icons.Rounded.AutoAwesome
    "speaker.slash.fill" -> Icons.AutoMirrored.Rounded.VolumeOff
    "speaker.wave.2.fill" -> Icons.AutoMirrored.Rounded.VolumeUp
    "sportscourt.fill", "ball" -> Icons.Rounded.SportsTennis
    "square.and.pencil" -> Icons.Rounded.EditNote
    "square.stack.3d.up.fill" -> Icons.Rounded.Layers
    "star.fill" -> Icons.Rounded.Star
    "stopwatch.fill", "timer" -> Icons.Rounded.Timer
    "suitcase.fill" -> Icons.Rounded.Luggage
    "sunrise.fill" -> Icons.Rounded.WbTwilight
    "sunset.fill" -> Icons.Rounded.WbTwilight
    "trash" -> Icons.Rounded.Delete
    "waveform.path" -> Icons.Rounded.GraphicEq
    "wind" -> Icons.Rounded.Air
    "wrench.adjustable.fill" -> Icons.Rounded.Build
    "xmark" -> Icons.Rounded.Close
    else -> Icons.Rounded.Circle
}

/** An iOS asset name (`goalPhoto_run`) as the Android drawable (`R.drawable.goal_photo_run`), 0 when there is none. */
@SuppressLint("DiscouragedApi")
@Composable
fun studioPhoto(name: String?): Int {
    if (name.isNullOrEmpty()) return 0
    val context = LocalContext.current
    val snake = name.replace(Regex("([a-z0-9])([A-Z])"), "$1_$2").lowercase()
    return context.resources.getIdentifier(snake, "drawable", context.packageName)
}

/** iOS `GoalHeroImage`: the photo filling its box, cropped. */
@Composable
fun StudioPhotoImage(name: String?, modifier: Modifier = Modifier) {
    val id = studioPhoto(name)
    if (id != 0) {
        Image(painterResource(id), contentDescription = null, contentScale = ContentScale.Crop, modifier = modifier)
    } else {
        Box(modifier.background(Color.DarkGray))
    }
}

// MARK: Effort as height

/**
 * An endurance session drawn as its steps (`StudioProfileBar` from the core: `start`, `width`, `height` as shares,
 * `role`, `id`): width by time, height by effort, in the kind colour; recovery and warm-up lighter.
 */
@Composable
fun StudioStepProfile(bars: List<JSONObject>, tint: Color, modifier: Modifier = Modifier, highlight: Int? = null,
                      gap: Dp = 2.dp, unitHeight: Dp? = null) {
    val density = LocalDensity.current
    Canvas(modifier.clearAndSetSemantics {}) {
        val w = size.width
        val h = unitHeight?.let { with(density) { it.toPx() } } ?: size.height
        val gapPx = with(density) { gap.toPx() }
        for (bar in bars) {
            val lit = highlight == null || highlight == bar.optInt("id")
            val width = maxOf(bar.optDouble("width").toFloat() * w - gapPx, with(density) { 1.5.dp.toPx() })
            val alpha = profileOpacity(bar.optString("role"), lit)
            val height = bar.optDouble("height").toFloat() * h
            val left = bar.optDouble("start").toFloat() * w
            val top = size.height - height
            val r = minOf(with(density) { 4.dp.toPx() }, width / 2)
            val path = Path().apply {
                addRoundRect(RoundRect(Rect(left, top, left + width, size.height),
                    topLeft = CornerRadius(r), topRight = CornerRadius(r)))
            }
            drawPath(path, Brush.verticalGradient(listOf(tint.copy(alpha = alpha), tint.copy(alpha = alpha * 0.55f)),
                startY = top, endY = size.height))
        }
    }
}

private fun profileOpacity(role: String, lit: Boolean): Float {
    if (!lit) return 0.18f
    return when (role) {
        "work", "strides" -> 1f
        "steady" -> 0.8f
        else -> 0.42f
    }
}

// MARK: The session card

/**
 * One session as the board, the season band's week and the Today offer show it (`CoreStudioKit.sessionCard`): the
 * kind's deep tile, title, minutes and either the step profile along the foot or the first exercises.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun StudioSessionCard(card: JSONObject, modifier: Modifier = Modifier, compact: Boolean = false) {
    val tint = studioTint(card.str("tint"))
    val symbol = studioSymbol(card.str("symbol"))
    val foot = if (compact) emptyList() else card.optJSONArray("profileFoot").objects()
    val footMax = foot.maxOfOrNull { it.optDouble("height") } ?: 0.0
    val shape = RoundedCornerShape(studioCardRadius)
    Box(modifier.fillMaxWidth().clip(shape)
        .semantics(mergeDescendants = false) {}
        .clearAndSetSemantics { contentDescription = card.optString("accessibility") }) {
        StudioTileBackground(tint, Modifier.matchParentSize())
        if (foot.isEmpty()) {
            Icon(symbol, null, tint = ForgePhoto.ink.copy(alpha = 0.1f),
                modifier = Modifier.align(Alignment.BottomEnd).offset(x = 12.dp, y = 18.dp).size(if (compact) 44.dp else 64.dp))
        } else {
            StudioStepProfile(foot, ForgePhoto.ink, Modifier.align(Alignment.BottomCenter).fillMaxWidth()
                .height((30 * footMax).dp).alpha(0.5f), gap = 2.dp, unitHeight = 30.dp)
        }
        Column(Modifier.fillMaxWidth().padding(if (compact) 12.dp else 16.dp)
            .padding(bottom = if (foot.isEmpty()) 0.dp else 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Icon(symbol, null, tint = studioOnPhoto, modifier = Modifier.size(14.dp))
                        Text(card.optString("title"), color = studioOnPhoto, maxLines = 2, overflow = TextOverflow.Ellipsis,
                            style = (if (compact) Forge.type.subhead else Forge.type.headline).copy(fontWeight = FontWeight.Bold),
                            modifier = Modifier.weight(1f, fill = false))
                        if (card.optBoolean("isKey")) {
                            Icon(studioSymbol("key.fill"), null, tint = studioOnPhoto, modifier = Modifier.size(11.dp))
                        }
                    }
                    card.str("detail")?.let {
                        Text(it, color = studioOnPhoto, maxLines = 2,
                            style = Forge.type.caption.copy(fontWeight = FontWeight.Medium))
                    }
                }
                Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(StudioText.t("%lld", card.optInt("minutes")), color = studioOnPhoto,
                        style = (if (compact) Forge.type.title2 else Forge.type.title1).copy(fontWeight = FontWeight.Bold))
                    Text(StudioText.t("min"), color = studioOnPhotoSecondary,
                        style = Forge.type.caption.copy(fontWeight = FontWeight.SemiBold),
                        modifier = Modifier.padding(bottom = 3.dp))
                }
            }
            if (!compact) {
                when (card.optString("content")) {
                    "endurance" -> if (foot.isNotEmpty()) Spacer(Modifier.height(maxOf(30 * footMax - 18, 4.0).dp))
                    "strength" -> Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                        for (row in card.optJSONArray("exercises").objects()) {
                            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                Text(row.optString("name"), maxLines = 1, overflow = TextOverflow.Ellipsis,
                                    color = studioOnPhotoSecondary, style = Forge.type.caption.copy(fontWeight = FontWeight.Medium),
                                    modifier = Modifier.weight(1f))
                                Text(row.optString("sets"), color = studioOnPhotoSecondary,
                                    style = Forge.type.captionNumber.copy(fontWeight = FontWeight.Medium))
                            }
                        }
                        card.int("more")?.let { more ->
                            Text(StudioText.t("+%lld more", more), color = studioOnPhotoSecondary.copy(alpha = 0.8f * 0.78f),
                                style = Forge.type.caption.copy(fontWeight = FontWeight.Medium))
                        }
                    }
                    "mobility" -> Text(StudioText.t("%lld drills", card.optInt("drills")), color = studioOnPhotoSecondary,
                        style = Forge.type.caption.copy(fontWeight = FontWeight.Medium))
                }
            }
        }
    }
}

/**
 * A week's minutes by kind as one capsule in the kinds' colours, the total at its end and the kinds named under it
 * (`CoreStudioKit.weekMix`: `parts` [{family, name, tint, minutes}], `total`, `totalText`). Draws nothing for a rest week.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun StudioWeekMix(mix: JSONObject, modifier: Modifier = Modifier) {
    val parts = mix.optJSONArray("parts").objects()
    val total = mix.optInt("total")
    if (total <= 0) return
    val label = parts.joinToString(", ") { "${it.optString("name")} ${StudioText.t("%lld min", it.optInt("minutes"))}" }
    Column(modifier.clearAndSetSemantics { contentDescription = label }, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            BoxWithConstraints(Modifier.weight(1f).height(12.dp)) {
                val full = maxWidth
                Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                    for (part in parts) {
                        val tint = studioTint(part.optString("tint"))
                        Box(Modifier.width(maxOf(full * (part.optInt("minutes").toFloat() / total) - 3.dp, 6.dp))
                            .height(12.dp).background(Brush.verticalGradient(listOf(tint, tint.copy(alpha = 0.7f))), CircleShape))
                    }
                }
            }
            Text(mix.optString("totalText"), color = Forge.colors.text,
                style = Forge.type.subhead.copy(fontWeight = FontWeight.Bold))
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            for (part in parts) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Box(Modifier.size(8.dp).background(studioTint(part.optString("tint")), CircleShape))
                    Text(part.optString("name"), color = Forge.colors.text, style = Forge.type.caption.copy(fontWeight = FontWeight.Medium))
                    Text(StudioText.t("%lld min", part.optInt("minutes")), color = Forge.colors.textSecondary,
                        style = Forge.type.captionNumber.copy(fontWeight = FontWeight.Medium))
                }
            }
        }
    }
}

// MARK: Drawn surfaces

/** A kind as a deep surface: the colour darkened so white reads on it, with a soft light from the top edge. */
@Composable
fun StudioTileBackground(tint: Color, modifier: Modifier = Modifier, radius: Dp? = null) {
    val shape = RoundedCornerShape(radius ?: studioCardRadius)
    Box(modifier.clip(shape).background(tint)) {
        Box(Modifier.matchParentSize().background(ForgePhoto.shade.copy(alpha = 0.3f)))
        Box(Modifier.matchParentSize().background(Brush.verticalGradient(
            0f to ForgePhoto.ink.copy(alpha = 0.16f), 0.5f to ForgePhoto.ink.copy(alpha = 0f))))
    }
}

/** A share drawn as a bar: a quiet track and a fill in the colour with a lighter top, rounded at both ends. */
@Composable
fun StudioMeterBar(value: Double, tint: Color, modifier: Modifier = Modifier, height: Dp = 10.dp) {
    BoxWithConstraints(modifier.fillMaxWidth().height(height).clearAndSetSemantics {}) {
        Box(Modifier.matchParentSize().background(studioFill(), CircleShape))
        val w = maxOf(maxWidth * value.coerceIn(0.0, 1.0).toFloat(), height)
        Box(Modifier.width(w).height(height).clip(CircleShape)
            .background(Brush.horizontalGradient(listOf(tint.copy(alpha = 0.75f), tint)))) {
            Box(Modifier.matchParentSize().background(Brush.verticalGradient(
                listOf(ForgePhoto.ink.copy(alpha = 0.28f), ForgePhoto.ink.copy(alpha = 0f)))))
        }
    }
}

/**
 * The plan's photo with its name, week line and figures on it, the one hero of the plan page
 * (`CoreStudioKit.planHero`: `photo`, `title`, `subtitle`, `figures` [{value, label}]).
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun StudioPlanHero(hero: JSONObject, modifier: Modifier = Modifier, height: Dp = 400.dp, topInset: Dp = 120.dp) {
    Box(modifier.fillMaxWidth().heightIn(min = height)) {
        StudioPhotoImage(hero.str("photo"), Modifier.matchParentSize())
        Box(Modifier.matchParentSize().background(Brush.verticalGradient(
            0f to ForgePhoto.shade.copy(alpha = 0.35f), 0.25f to ForgePhoto.shade.copy(alpha = 0f),
            0.45f to ForgePhoto.shade.copy(alpha = 0.35f), 1f to ForgePhoto.shade.copy(alpha = 0.8f))))
        Column(Modifier.align(Alignment.BottomStart).fillMaxWidth()
            .padding(start = 20.dp, end = 20.dp, top = topInset, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Column(Modifier.semantics(mergeDescendants = true) { heading() }, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(hero.optString("title"), color = studioOnPhoto,
                    style = Forge.type.title1.copy(fontWeight = FontWeight.Bold, fontSize = ForgeDisplaySize.largeTitle, lineHeight = ForgeDisplaySize.largeTitleLine))
                Text(hero.optString("subtitle"), color = studioOnPhotoSecondary,
                    style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold))
            }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(24.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                for (f in hero.optJSONArray("figures").objects()) StudioPhotoFigure(f.optString("value"), f.optString("label"))
            }
        }
    }
}

/** One figure on a photo: its name small above, the value large below, as a scoreboard heads its columns. */
@Composable
fun StudioPhotoFigure(value: String, label: String, modifier: Modifier = Modifier) {
    Column(modifier.semantics(mergeDescendants = true) {}) {
        Text(label, color = studioOnPhotoSecondary, maxLines = 1, style = Forge.type.caption.copy(fontWeight = FontWeight.SemiBold))
        Text(value, color = studioOnPhoto, maxLines = 1,
            style = Forge.type.title1.copy(fontWeight = FontWeight.Bold, fontSize = ForgeDisplaySize.title))
    }
}

/**
 * iOS `.studioPhotoPage(title:photoGone:)`: a page that opens on an edge-to-edge photo under a clear bar; the bar takes
 * its surface and the page's name back once the photo has scrolled away ([photoGone]). [action] is the bar's one button
 * at the end: its symbol, the words a screen reader says and what it does.
 */
@Composable
fun StudioPhotoPage(title: String, photoGone: Boolean, onClose: () -> Unit, action: Triple<String, String, () -> Unit>? = null,
                    content: @Composable () -> Unit) {
    PhotoStatusBar(onPhoto = !photoGone)
    Box(Modifier.fillMaxSize().background(Forge.colors.canvas)) {
        content()
        Row(Modifier.fillMaxWidth()
            .background(if (photoGone) Forge.colors.surface else Color.Transparent)
            .statusBarsPadding().padding(horizontal = 8.dp, vertical = 8.dp).heightIn(min = 44.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(44.dp).clip(CircleShape)
                .background(if (photoGone) Color.Transparent else ForgePhoto.shade.copy(alpha = 0.3f))
                .semantics { contentDescription = StudioText.t("Close") }
                .clickable(onClick = onClose), contentAlignment = Alignment.Center) {
                Icon(studioSymbol("chevron.left"), null, tint = if (photoGone) Forge.colors.text else ForgePhoto.ink)
            }
            Text(if (photoGone) title else "", modifier = Modifier.weight(1f).padding(horizontal = 8.dp),
                color = Forge.colors.text, maxLines = 1, style = Forge.type.headline.copy(fontWeight = FontWeight.Bold))
            if (action == null) Spacer(Modifier.size(44.dp))
            else Box(Modifier.size(44.dp).clip(CircleShape)
                .background(if (photoGone) Color.Transparent else ForgePhoto.shade.copy(alpha = 0.3f))
                .semantics { contentDescription = action.second }
                .clickable(role = androidx.compose.ui.semantics.Role.Button, onClick = action.third), contentAlignment = Alignment.Center) {
                Icon(studioSymbol(action.first), null, tint = if (photoGone) builderAccent() else ForgePhoto.ink)
            }
        }
    }
}

/** The clock and battery in white while a dark photo lies under them, and as they were before once the page is left. */
@Composable
private fun PhotoStatusBar(onPhoto: Boolean) {
    val view = androidx.compose.ui.platform.LocalView.current
    val dark = Forge.colors.dark
    fun bars() = (view.context as? android.app.Activity)?.window?.let { androidx.core.view.WindowCompat.getInsetsController(it, view) }
    androidx.compose.runtime.DisposableEffect(view) {
        val before = bars()?.isAppearanceLightStatusBars
        onDispose { if (before != null) bars()?.isAppearanceLightStatusBars = before }
    }
    androidx.compose.runtime.SideEffect { bars()?.isAppearanceLightStatusBars = !onPhoto && !dark }
}

/** A photo with a bold title, an optional short line under it and up to three figures: the head of a session sheet. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun StudioPhotoHeader(photo: String, title: String, modifier: Modifier = Modifier, eyebrow: String? = null,
                      figures: List<Pair<String, String>> = emptyList(), height: Dp = 220.dp,
                      fadesInto: Color = ForgePhoto.shade) {
    Box(modifier.fillMaxWidth().heightIn(min = height)) {
        StudioPhotoImage(photo, Modifier.matchParentSize())
        Box(Modifier.matchParentSize().background(Brush.verticalGradient(
            0f to ForgePhoto.shade.copy(alpha = 0.3f), 0.28f to ForgePhoto.shade.copy(alpha = 0f),
            0.62f to fadesInto.copy(alpha = 0.55f), 1f to fadesInto.copy(alpha = 0.9f))))
        Column(Modifier.align(Alignment.BottomStart).fillMaxWidth()
            .padding(start = 20.dp, end = 20.dp, top = 72.dp, bottom = 16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Column(Modifier.semantics(mergeDescendants = true) { heading() }, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(title, color = studioOnPhoto, style = Forge.type.title1.copy(fontWeight = FontWeight.Bold, fontSize = ForgeDisplaySize.title))
                if (eyebrow != null) {
                    Text(eyebrow, color = studioOnPhotoSecondary, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold))
                }
            }
            if (figures.isNotEmpty()) {
                FlowRow(horizontalArrangement = Arrangement.spacedBy(24.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    for ((value, label) in figures) StudioPhotoFigure(value, label)
                }
            }
        }
    }
}

/** A white symbol on a deep tile of the colour. */
@Composable
fun StudioDeepSymbol(symbol: String, tint: Color, modifier: Modifier = Modifier, size: Dp = 40.dp) {
    Box(modifier.size(size).clearAndSetSemantics {}, contentAlignment = Alignment.Center) {
        StudioTileBackground(tint, Modifier.matchParentSize(), radius = size * 0.3f)
        Icon(studioSymbol(symbol), null, tint = ForgePhoto.ink, modifier = Modifier.size(size * 0.45f))
    }
}

// MARK: The season curve

/** Catmull-Rom through the points as cubic curves, control points kept inside the points' own height (iOS `StudioSmoothPath`). */
internal fun smoothLine(points: List<Offset>): Path {
    val path = Path()
    val first = points.firstOrNull() ?: return path
    path.moveTo(first.x, first.y)
    if (points.size < 2) return path
    val minY = points.minOf { it.y }
    val maxY = points.maxOf { it.y }
    fun clamp(p: Offset) = Offset(p.x, p.y.coerceIn(minY, maxY))
    for (i in 0 until points.size - 1) {
        val p0 = points[maxOf(i - 1, 0)]; val p1 = points[i]; val p2 = points[i + 1]
        val p3 = points[minOf(i + 2, points.size - 1)]
        val c1 = clamp(Offset(p1.x + (p2.x - p0.x) / 6, p1.y + (p2.y - p0.y) / 6))
        val c2 = clamp(Offset(p2.x - (p3.x - p1.x) / 6, p2.y - (p3.y - p1.y) / 6))
        path.cubicTo(c1.x, c1.y, c2.x, c2.y, p2.x, p2.y)
    }
    return path
}

internal fun smoothArea(points: List<Offset>, baseline: Float): Path {
    val path = smoothLine(points)
    val first = points.firstOrNull() ?: return path
    val last = points.last()
    path.lineTo(last.x, baseline)
    path.lineTo(first.x, baseline)
    path.close()
    return path
}

/** iOS `StudioSeasonCurve.levelY`: where the curve draws a level, from the curve's top. */
fun studioSeasonLevelY(minutes: Int, maxMinutes: Int, height: Float): Float =
    height - minutes.toFloat() / maxOf(maxMinutes, 1) * (height - 16f)

/**
 * The season's minutes as smooth stacked areas, one per kind (`CoreStudioKit.seasonWeeks`: [{id, parts [{family,
 * tint, minutes}], ...}], kinds in the band's fixed order); the selected week stands in a soft column with a dot on the
 * top curve, the event week carries a flag.
 */
@Composable
fun StudioSeasonCurve(weeks: List<JSONObject>, selected: Int, eventWeek: Int?, slot: Dp, maxMinutes: Int,
                      modifier: Modifier = Modifier, labelled: Boolean = false) {
    val order = listOf("strength", "walking", "hiking", "running", "cycling", "swimming", "rowing", "hiit", "mobility", "other")
    val families = order.filter { f -> weeks.any { w -> w.optJSONArray("parts").objects().any { it.optString("family") == f } } }
    val tints = families.associateWith { f ->
        val token = weeks.firstNotNullOfOrNull { w -> w.optJSONArray("parts").objects().firstOrNull { it.optString("family") == f }?.str("tint") }
        studioTint(token)
    }
    val fill = studioFill()
    val separator = Forge.colors.divider
    val card = Forge.colors.surface
    val flag = rememberVectorPainter(studioSymbol("flag.fill"))
    val flagTint = Forge.colors.text
    val density = LocalDensity.current
    Canvas(modifier.clearAndSetSemantics {}) {
        val slotPx = with(density) { slot.toPx() }
        val top = with(density) { 16.dp.toPx() }
        val usable = size.height - top
        val baseline = size.height
        fun y(m: Int) = baseline - m.toFloat() / maxOf(maxMinutes, 1) * usable
        fun x(i: Int) = (i + 0.5f) * slotPx
        val selIndex = weeks.indexOfFirst { it.optInt("id") == selected }
        if (selIndex >= 0) {
            drawRoundRect(fill, Offset(selIndex * slotPx + 2, 0f), Size(slotPx - 4, size.height),
                CornerRadius(with(density) { 8.dp.toPx() }))
        }
        if (labelled) {
            for (level in listOf(maxMinutes, maxMinutes / 2)) {
                if (level <= 0) continue
                val ly = y(level)
                drawLine(separator, Offset(0f, ly), Offset(size.width, ly), strokeWidth = with(density) { 1.dp.toPx() },
                    pathEffect = PathEffect.dashPathEffect(floatArrayOf(3f * density.density, 4f * density.density)))
            }
        }
        val cumulative = IntArray(weeks.size)
        val layers = mutableListOf<Pair<String, List<Int>>>()
        for (f in families) {
            weeks.forEachIndexed { i, w ->
                cumulative[i] += w.optJSONArray("parts").objects().firstOrNull { it.optString("family") == f }?.optInt("minutes") ?: 0
            }
            layers += f to cumulative.toList()
        }
        for ((family, totals) in layers.reversed()) {
            val points = totals.mapIndexed { i, m -> Offset(x(i), y(m)) }.toMutableList()
            if (points.isNotEmpty()) {
                points.add(0, Offset(0f, points.first().y))
                points.add(Offset(weeks.size * slotPx, points.last().y))
            }
            val tint = tints[family] ?: flagTint
            drawPath(smoothArea(points, baseline), Brush.verticalGradient(
                listOf(tint.copy(alpha = 0.85f), tint.copy(alpha = 0.35f)), startY = top, endY = baseline))
            drawPath(smoothLine(points), tint, style = Stroke(width = 2 * density.density, cap = StrokeCap.Round, join = StrokeJoin.Round))
        }
        val topLayer = layers.lastOrNull()
        if (selIndex >= 0 && topLayer != null) {
            val p = Offset(x(selIndex), y(topLayer.second[selIndex]))
            drawCircle(card, radius = 7 * density.density, center = p)
            drawCircle(tints[topLayer.first] ?: flagTint, radius = 5 * density.density, center = p)
        }
        val eventIndex = eventWeek?.let { e -> weeks.indexOfFirst { it.optInt("id") == e } } ?: -1
        if (eventIndex >= 0) {
            val peak = topLayer?.let { y(it.second[eventIndex]) } ?: baseline
            val s = 12 * density.density
            translate(x(eventIndex) - s / 2, maxOf(peak - 12 * density.density, 8 * density.density) - s / 2) {
                with(flag) { draw(Size(s, s), colorFilter = androidx.compose.ui.graphics.ColorFilter.tint(flagTint)) }
            }
        }
    }
}

/** iOS `StudioSeasonCurve.scaleLabel`: an hour mark at the band's edge. */
@Composable
fun StudioSeasonScaleLabel(text: String, modifier: Modifier = Modifier) {
    Text(text, modifier = modifier.background(Forge.colors.surface.copy(alpha = 0.85f), CircleShape)
        .padding(horizontal = 4.dp, vertical = 1.dp),
        color = Forge.colors.textSecondary, style = Forge.type.caption.copy(fontWeight = FontWeight.SemiBold, fontSize = ForgeDisplaySize.caption2))
}

/**
 * Reports when this photo header has scrolled under the page's bar (iOS `studioPhotoGone`: its bottom above 110 pt),
 * for [StudioPhotoPage]'s `photoGone`.
 */
fun Modifier.studioPhotoGone(onChange: (Boolean) -> Unit): Modifier = composed {
    val density = androidx.compose.ui.platform.LocalDensity.current
    val limit = with(density) { 110.dp.toPx() }
    var last by remember { mutableStateOf<Boolean?>(null) }
    onGloballyPositioned { coordinates ->
        val gone = coordinates.boundsInWindow().bottom < limit
        if (gone != last) { last = gone; onChange(gone) }
    }
}

/**
 * The press feedback of the Studio's tiles and cards (iOS `StudioPressStyle`): a slight give under the finger (0.97 with
 * a 0.2 s spring), with reduced motion a dim to 0.8 instead.
 */
fun Modifier.studioPressStyle(interaction: androidx.compose.foundation.interaction.MutableInteractionSource): Modifier = composed {
    val pressed by interaction.collectIsPressedAsState()
    val reduce = studioReduceMotion()
    val scale by animateFloatAsState(if (pressed && !reduce) 0.97f else 1f, spring(stiffness = Spring.StiffnessMedium))
    graphicsLayer {
        scaleX = scale
        scaleY = scale
        alpha = if (pressed && reduce) 0.8f else 1f
    }
}

/**
 * Text on the Studio's prominent buttons (iOS `StudioProminentText`): the colour made for the accent fill while the
 * button works, the secondary text colour while it is off (the off fill is pale, where the on-accent colour would vanish).
 */
@Composable
fun studioProminentText(enabled: Boolean, on: Color = studioOnAccent()): Color =
    if (enabled) on else Forge.colors.textSecondary

/** Whether the system asks for less motion, iOS `accessibilityReduceMotion` (the app's one reader, `NoopMotion.kt`). */
@Composable
fun studioReduceMotion(): Boolean = com.noop.ui.rememberReduceMotion()
