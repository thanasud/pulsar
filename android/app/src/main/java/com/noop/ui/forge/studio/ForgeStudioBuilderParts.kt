package com.noop.ui.forge.studio

import android.app.TimePickerDialog
import android.text.format.DateFormat
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.noop.core.CoreStudio.bool
import com.noop.core.CoreStudio.dbl
import com.noop.core.CoreStudio.int
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.str
import com.noop.core.CoreStudio.strings
import com.noop.core.StudioText
import com.noop.ui.forge.Forge
import com.noop.ui.forge.ForgeCard
import com.noop.ui.forge.ForgeTokens
import com.noop.ui.forge.PlanSymbolTile
import com.noop.ui.forge.chartLabel
import com.noop.ui.forge.forgeSwitchColors
import com.noop.ui.forge.resolve
import org.json.JSONArray
import org.json.JSONObject
import java.time.LocalDate
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.format.TextStyle as DateTextStyle
import java.util.Locale

/*
 * Fork (DX23876), Training Studio on Android: the builder's cards, iOS `StudioMotiveCard.swift`,
 * `StudioWeekCard.swift`, `StudioFixedSessionsSheet.swift`, `StudioEatingCard.swift`, `StudioStrategyGrid.swift` and
 * `StudioForecastChart.swift`. Every rule and every computed word comes from the core (`CoreStudioBuilder`, the shared
 * `StudioBuilderLogic.swift`); these composables draw what the page says and hand each tap back as an op.
 *
 * Analysis migration required: no.
 */


// MARK: Pieces the builder's cards share

/** iOS `.forgeCard()`: the Forge card with the Studio's corner and 16 of padding. */
@Composable
internal fun BuilderCard(modifier: Modifier = Modifier, padding: Dp = 16.dp, content: @Composable ColumnScope.() -> Unit) {
    ForgeCard(modifier.fillMaxWidth(), radius = studioCardRadius, contentPadding = padding, content = content)
}

/** iOS `ForgeGroup`: rows on one card without padding, divided by [BuilderDivider]. */
@Composable
internal fun BuilderGroup(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    ForgeCard(modifier.fillMaxWidth(), radius = studioCardRadius, contentPadding = 0.dp, content = content)
}

/** iOS `ForgeRowDivider(inset:)`. */
@Composable
internal fun BuilderDivider(inset: Dp = 0.dp) {
    HorizontalDivider(Modifier.padding(start = inset), thickness = 0.5.dp, color = Forge.colors.divider.copy(alpha = 0.5f))
}

/** iOS `ForgeFont.section` (title 3, bold). */
@Composable
internal fun BuilderSection(text: String, modifier: Modifier = Modifier) {
    Text(text, modifier.semantics { heading() }, style = Forge.type.title2, color = Forge.colors.text)
}

/** iOS `ForgeFont.caption` in the secondary colour. */
@Composable
internal fun BuilderCaption(text: String, modifier: Modifier = Modifier, color: Color = Forge.colors.textSecondary) {
    Text(text, modifier, style = Forge.type.footnote, color = color)
}

/** Training's one control colour. */
@Composable
internal fun builderAccent(): Color = studioTint("trainingAccent")

/** iOS `ForgeSymbolTile`. */
@Composable
internal fun BuilderSymbolTile(symbol: String, tint: Color, size: Dp = 28.dp) {
    Box(Modifier.clearAndSetSemantics {}) { PlanSymbolTile(studioSymbol(symbol), tint, size) }
}

/** iOS `Toggle` in a row: the label (and an optional line under it) beside a switch. */
@Composable
internal fun BuilderToggle(title: String, checked: Boolean, onChange: (Boolean) -> Unit, modifier: Modifier = Modifier,
                           subtitle: String? = null, titleStyle: TextStyle = Forge.type.body) {
    Row(modifier.fillMaxWidth().heightIn(min = 44.dp)
            .toggleable(value = checked, role = Role.Switch, onValueChange = onChange),
        verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f).padding(end = 8.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = titleStyle, color = Forge.colors.text)
            if (subtitle != null) Text(subtitle, style = Forge.type.footnote, color = Forge.colors.textSecondary)
        }
        Switch(checked = checked, onCheckedChange = null, colors = forgeSwitchColors())
    }
}

/** iOS `Picker(...).pickerStyle(.menu)` in a row: the label, and the chosen value in the accent opening a menu. */
@Composable
internal fun <T> BuilderMenuRow(label: String, options: List<Pair<T, String>>, selected: T, onSelect: (T) -> Unit,
                                modifier: Modifier = Modifier) {
    var open by remember { mutableStateOf(false) }
    Row(modifier.fillMaxWidth().heightIn(min = 44.dp).padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f), style = Forge.type.body, color = Forge.colors.text)
        Box {
            Row(Modifier.clip(RoundedCornerShape(8.dp)).clickable(role = Role.DropdownList) { open = true }
                    .padding(horizontal = 8.dp, vertical = 6.dp)
                    .semantics { contentDescription = label },
                verticalAlignment = Alignment.CenterVertically) {
                Text(options.firstOrNull { it.first == selected }?.second ?: "", style = Forge.type.body,
                     color = builderAccent(), maxLines = 1, overflow = TextOverflow.Ellipsis)
                Icon(studioSymbol("chevron.down"), null, tint = builderAccent(), modifier = Modifier.size(16.dp))
            }
            DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
                for ((value, text) in options) {
                    DropdownMenuItem(text = { Text(text) }, onClick = { open = false; onSelect(value) })
                }
            }
        }
    }
}

/** A full-width capsule answer (iOS offer answers): the accent filled when picked. */
@Composable
internal fun BuilderAnswer(title: String, picked: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) {
    Box(modifier.heightIn(min = 44.dp).clip(CircleShape)
            .background(if (picked) builderAccent() else studioFill())
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { selected = picked }
            .padding(horizontal = 12.dp),
        contentAlignment = Alignment.Center) {
        Text(title, style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold),
             color = if (picked) studioOnAccent() else Forge.colors.text, textAlign = TextAlign.Center)
    }
}

/** A sheet presented over the builder (iOS `.sheet` with a NavigationStack): a bar with its title and buttons. */
@Composable
internal fun BuilderSheet(title: String, onDismiss: () -> Unit, leading: Pair<String, () -> Unit>? = null,
                          trailing: Pair<String, () -> Unit>? = null, content: @Composable ColumnScope.() -> Unit) {
    // A dialog rather than the Forge overlay: the builder itself may sit in a dialog (from AgeLess), and a sheet must
    // come over it.
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.fillMaxSize().background(Forge.colors.canvas)) {
            Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).padding(horizontal = 8.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f)) {
                    if (leading != null) BarButton(leading.first, bold = false, onClick = leading.second)
                }
                Text(title, style = Forge.type.headline, color = Forge.colors.text, maxLines = 1,
                     modifier = Modifier.semantics { heading() })
                Box(Modifier.weight(1f), contentAlignment = Alignment.CenterEnd) {
                    if (trailing != null) BarButton(trailing.first, bold = true, onClick = trailing.second)
                }
            }
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
                   verticalArrangement = Arrangement.spacedBy(20.dp), content = content)
        }
    }
}

/** A toolbar button: the accent word, bold for the confirming one. */
@Composable
internal fun BarButton(title: String, bold: Boolean, enabled: Boolean = true, onClick: () -> Unit) {
    Text(title, Modifier.clip(RoundedCornerShape(8.dp)).clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .alpha(if (enabled) 1f else 0.4f).padding(horizontal = 8.dp, vertical = 10.dp),
         style = Forge.type.headline.copy(fontWeight = if (bold) FontWeight.SemiBold else FontWeight.Normal),
         color = builderAccent())
}

/** A Form section as iOS draws it: a small header, the rows on a card, a footer under it. */
@Composable
internal fun BuilderFormSection(header: String?, footer: String? = null, content: @Composable ColumnScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        if (header != null) {
            Text(header.uppercase(), Modifier.padding(horizontal = 16.dp).semantics { heading() },
                 style = Forge.type.footnote, color = Forge.colors.textSecondary)
        }
        BuilderCard(padding = 0.dp) { Column(Modifier.padding(horizontal = 16.dp, vertical = 4.dp), content = content) }
        if (footer != null) {
            Text(footer, Modifier.padding(horizontal = 16.dp), style = Forge.type.footnote, color = Forge.colors.textSecondary)
        }
    }
}

/** iOS `Stepper` with its label: minus and plus around nothing, the label leading. */
@Composable
internal fun BuilderStepper(label: String, value: Int, range: IntRange, step: Int, onChange: (Int) -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 44.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f), style = Forge.type.body, color = Forge.colors.text)
        Row(Modifier.clip(RoundedCornerShape(8.dp)).background(studioFill())) {
            StepButton("−", enabled = value - step >= range.first) { onChange(value - step) }
            Box(Modifier.width(1.dp).height(32.dp).background(Forge.colors.divider.copy(alpha = 0.4f)))
            StepButton("+", enabled = value + step <= range.last) { onChange(value + step) }
        }
    }
}

@Composable
private fun StepButton(sign: String, enabled: Boolean, onClick: () -> Unit) {
    Box(Modifier.size(width = 46.dp, height = 32.dp).clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .alpha(if (enabled) 1f else 0.35f), contentAlignment = Alignment.Center) {
        Text(sign, style = Forge.type.headline, color = Forge.colors.text)
    }
}

// MARK: StudioMotiveCard

/** iOS `StudioMotiveCard`: up to three reasons in six groups, or the wearer's own words. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun StudioMotiveCard(card: JSONObject, onToggle: (String) -> Unit, onOwnWhy: (String) -> Unit) {
    var writing by remember { mutableStateOf(false) }
    var own by remember { mutableStateOf(card.optString("ownWhy")) }
    val max = card.optInt("maxOwnWhy", 140)
    Column(verticalArrangement = Arrangement.spacedBy(20.dp)) {
        Text(StudioText.t("Pick up to three, or write your own."), style = Forge.type.body, color = Forge.colors.textSecondary)
        for (group in card.optJSONArray("groups").objects()) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                BuilderSection(group.optString("title"))
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (m in group.optJSONArray("motives").objects()) {
                        val picked = m.optBoolean("picked")
                        val disabled = m.optBoolean("disabled")
                        Box(Modifier.heightIn(min = 44.dp).clip(CircleShape)
                                .background(if (picked) builderAccent() else Forge.colors.inset)
                                .clickable(enabled = !disabled, role = Role.Checkbox) { onToggle(m.optString("key")) }
                                .alpha(if (disabled) 0.5f else 1f)
                                .semantics { selected = picked }
                                .padding(horizontal = 14.dp),
                            contentAlignment = Alignment.Center) {
                            Text(m.optString("title"),
                                 style = Forge.type.body.copy(fontWeight = if (picked) FontWeight.SemiBold else FontWeight.Normal),
                                 color = if (picked) studioOnAccent() else Forge.colors.text)
                        }
                    }
                }
            }
        }
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(Modifier.heightIn(min = 44.dp).clickable(role = Role.Button) { writing = !writing },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(Icons.Rounded.Edit, null, tint = Forge.colors.effort, modifier = Modifier.size(18.dp))
                Text(StudioText.t("In my own words"), style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold),
                     color = Forge.colors.effort)
            }
            if (writing || own.isNotEmpty()) {
                Box(Modifier.fillMaxWidth().heightIn(min = 64.dp).clip(RoundedCornerShape(10.dp))
                        .background(Forge.colors.inset).padding(12.dp)) {
                    if (own.isEmpty()) {
                        Text(StudioText.t("For example: keep up with my kids"), style = Forge.type.body, color = Forge.colors.textTertiary)
                    }
                    BasicTextField(value = own, onValueChange = { v ->
                        own = v.take(max)
                        onOwnWhy(own)
                    }, textStyle = Forge.type.body.copy(color = Forge.colors.text), maxLines = 4,
                        modifier = Modifier.fillMaxWidth())
                }
            }
        }
    }
}

// MARK: StudioWeekCard

private fun timeText(minutes: Int): String =
    LocalTime.of((minutes / 60) % 24, minutes % 60).format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT))

/**
 * iOS `StudioWeekCard`: seven day rows with the minutes (presets), a preferred start and whether two sessions fit, the
 * calendar switch and the fixed sessions row. [onDay] gets the change's key (`dayMinutes`, `dayStart`, `dayDouble`)
 * and its value as the core's `set` reads it.
 */
@Composable
fun StudioWeekCard(card: JSONObject, onDay: (String, JSONObject) -> Unit, onCalendar: (Boolean) -> Unit,
                   onAddFixed: () -> Unit) {
    val context = LocalContext.current
    val presets = (0 until (card.optJSONArray("presets")?.length() ?: 0)).map { card.getJSONArray("presets").getInt(it) }
    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Row(verticalAlignment = Alignment.Bottom) {
            Text(StudioText.t("Time you have"), Modifier.weight(1f).semantics { heading() }, style = Forge.type.title2,
                 color = Forge.colors.text)
            Text(card.optString("total"), style = Forge.type.title2.copy(fontWeight = FontWeight.SemiBold),
                 color = Forge.colors.text)
        }
        BuilderGroup {
            card.optJSONArray("days").objects().forEachIndexed { index, day ->
                if (index > 0) BuilderDivider(inset = 16.dp)
                val weekday = day.optInt("weekday")
                val minutes = day.optInt("minutes")
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(day.optString("name"), Modifier.weight(1f),
                             style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold),
                             color = if (minutes > 0) Forge.colors.text else Forge.colors.textSecondary)
                        // The chips say the minutes; only a value off the chips (from an older plan) reads here.
                        if (day.optBoolean("offPreset")) {
                            Text(StudioText.t("%lld min", minutes), style = Forge.type.body, color = Forge.colors.textSecondary)
                        }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        for (m in presets) {
                            val picked = minutes == m
                            val label = if (m == 0) StudioText.t("Rest day") else StudioText.t("%lld min", m)
                            Box(Modifier.weight(1f).heightIn(min = 36.dp).clip(CircleShape)
                                    .background(if (picked && m > 0) builderAccent() else studioFill())
                                    .then(if (picked && m == 0) Modifier.border(1.5.dp, Forge.colors.textSecondary, CircleShape)
                                          else Modifier)
                                    .clickable(role = Role.RadioButton) {
                                        onDay("dayMinutes", JSONObject().put("weekday", weekday).put("minutes", m))
                                    }
                                    .semantics { selected = picked; contentDescription = label },
                                contentAlignment = Alignment.Center) {
                                Text(if (m == 0) StudioText.t("Rest day") else StudioText.t("%lld", m), maxLines = 1,
                                     style = Forge.type.footnote.copy(fontWeight = if (picked) FontWeight.Bold else FontWeight.Normal),
                                     color = if (picked && m > 0) studioOnAccent() else Forge.colors.text)
                            }
                        }
                    }
                    if (minutes > 0) {
                        val start = day.optInt("start", 18 * 60)
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(StudioText.t("Start"), style = Forge.type.footnote, color = Forge.colors.textSecondary)
                            Spacer(Modifier.width(8.dp))
                            Text(timeText(start),
                                 Modifier.clip(RoundedCornerShape(6.dp)).background(studioFill())
                                     .clickable(role = Role.Button) {
                                         TimePickerDialog(context, { _, h, min ->
                                             onDay("dayStart", JSONObject().put("weekday", weekday).put("minutes", h * 60 + min))
                                         }, start / 60, start % 60, DateFormat.is24HourFormat(context)).show()
                                     }
                                     .padding(horizontal = 8.dp, vertical = 4.dp),
                                 style = Forge.type.footnote, color = Forge.colors.text)
                            Spacer(Modifier.weight(1f))
                            Row(Modifier.clickable(role = Role.Switch) {
                                    onDay("dayDouble", JSONObject().put("weekday", weekday).put("on", !day.optBoolean("double")))
                                }, verticalAlignment = Alignment.CenterVertically) {
                                Text(StudioText.t("Two sessions"), style = Forge.type.footnote, color = Forge.colors.textSecondary)
                                Spacer(Modifier.width(8.dp))
                                Switch(checked = day.optBoolean("double"), onCheckedChange = null, colors = forgeSwitchColors())
                            }
                        }
                    }
                }
            }
        }
        BuilderGroup {
            BuilderToggle(StudioText.t("Use my calendar"), card.optBoolean("usesCalendar"), onCalendar,
                          Modifier.padding(16.dp),
                          subtitle = StudioText.t("Only free times are read, never what is in your appointments."),
                          titleStyle = Forge.type.body.copy(fontWeight = FontWeight.SemiBold))
            BuilderDivider(inset = 16.dp)
            Row(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onAddFixed).padding(16.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                BuilderSymbolTile("sportscourt.fill", studioTint(card.str("fixedTint")), 34.dp)
                Column(Modifier.weight(1f)) {
                    Text(StudioText.t("Fixed sessions"), style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold),
                         color = Forge.colors.text)
                    Text(card.str("fixedLine") ?: StudioText.t("Team practice, a class, a match"), style = Forge.type.footnote,
                         color = Forge.colors.textSecondary)
                }
                Icon(studioSymbol("chevron.right"), null, tint = Forge.colors.textTertiary)
            }
        }
    }
}

// MARK: StudioFixedSessionsSheet

/**
 * iOS `StudioFixedSessionsSheet`: what the wearer does anyway at a set day. The played days of a sport goal are listed
 * but set in that goal's details; [onAdd] gets the session as `fixedAdd`, [onDelete] an id for `fixedDelete`.
 */
@Composable
fun StudioFixedSessionsSheet(card: JSONObject, onAdd: (JSONObject) -> Unit, onDelete: (String) -> Unit,
                             onDone: () -> Unit) {
    var title by remember { mutableStateOf("") }
    var family by remember { mutableStateOf("other") }
    var weekday by remember { mutableIntStateOf(2) }
    var minutes by remember { mutableIntStateOf(60) }
    var hard by remember { mutableStateOf(false) }
    val range = card.optJSONArray("minutesRange")
    val low = range?.optInt(0) ?: 15
    val high = range?.optInt(1) ?: 240
    val step = range?.optInt(2) ?: 15
    BuilderSheet(StudioText.t("Fixed sessions"), onDismiss = onDone, trailing = StudioText.t("Done") to onDone) {
        val fixed = card.optJSONArray("fixed").objects()
        if (fixed.isNotEmpty()) {
            BuilderFormSection(StudioText.t("In your week")) {
                fixed.forEachIndexed { i, s ->
                    if (i > 0) BuilderDivider()
                    Row(Modifier.fillMaxWidth().padding(vertical = 8.dp).semantics(mergeDescendants = true) {},
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        BuilderSymbolTile(s.optString("symbol"), studioTint(s.str("tint")))
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(s.optString("title"), style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold),
                                 color = Forge.colors.text)
                            Text(s.optString("weekday") + " · " + StudioText.t("%lld min", s.optInt("minutes")),
                                 style = Forge.type.footnote, color = Forge.colors.textSecondary)
                        }
                        if (s.optBoolean("deletable")) {
                            Icon(Icons.Rounded.Delete, contentDescription = StudioText.t("Delete"),
                                 tint = ForgeTokens.Color.systemRed.resolve(),
                                 modifier = Modifier.size(44.dp).clip(CircleShape)
                                     .clickable(role = Role.Button) { onDelete(s.optString("id")) }.padding(10.dp))
                        }
                    }
                }
            }
        }
        BuilderFormSection(StudioText.t("Add a fixed session"),
                           footer = StudioText.t("The plan builds around these and keeps hard days apart. The days of a sport goal are set in its details.")) {
            Box(Modifier.fillMaxWidth().heightIn(min = 44.dp), contentAlignment = Alignment.CenterStart) {
                if (title.isEmpty()) Text(StudioText.t("Name, for example team practice"), style = Forge.type.body, color = Forge.colors.textTertiary)
                BasicTextField(title, { title = it }, singleLine = true,
                               textStyle = Forge.type.body.copy(color = Forge.colors.text), modifier = Modifier.fillMaxWidth())
            }
            BuilderDivider()
            BuilderMenuRow(StudioText.t("Kind"), card.optJSONArray("families").objects().map { it.optString("key") to it.optString("name") },
                           family, { family = it })
            BuilderDivider()
            BuilderMenuRow(StudioText.t("Day"), card.optJSONArray("weekdays").objects().map { it.optInt("weekday") to it.optString("name") },
                           weekday, { weekday = it })
            BuilderDivider()
            BuilderStepper(StudioText.t("%lld min", minutes), minutes, low..high, step) { minutes = it }
            BuilderDivider()
            BuilderToggle(StudioText.t("It is hard work"), hard, { hard = it })
            BuilderDivider()
            val canAdd = title.isNotBlank()
            Text(StudioText.t("Add to my week"),
                 Modifier.fillMaxWidth().heightIn(min = 44.dp)
                     .clickable(enabled = canAdd, role = Role.Button) {
                         onAdd(JSONObject().put("title", title).put("family", family).put("weekday", weekday)
                                   .put("minutes", minutes).put("hard", hard))
                         title = ""
                         hard = false
                     }
                     .alpha(if (canAdd) 1f else 0.4f).padding(vertical = 12.dp),
                 style = Forge.type.body, color = builderAccent())
        }
    }
}

// MARK: StudioEatingCard

/**
 * iOS `StudioEatingCard`: four eating goals, "Not now" as the default, the goal stack's suggestion one tap away. Shown
 * only while no eating plan exists; [onPick] gets the goal's key, or null for "Not now".
 */
@Composable
fun StudioEatingCard(eating: JSONObject, onPick: (String?) -> Unit) {
    val chosenKey = eating.str("eating")
    val food = Forge.colors.food
    BuilderCard {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                BuilderSection(StudioText.t("And your eating?"))
                BuilderCaption(StudioText.t("Set your daily calories to match. Optional."))
            }
            eating.optJSONArray("goals").objects().chunked(2).forEach { pair ->
                Row(Modifier.height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    for (goal in pair) {
                        val chosen = chosenKey == goal.optString("key")
                        Column(Modifier.weight(1f).fillMaxHeight().heightIn(min = 96.dp).clip(RoundedCornerShape(14.dp))
                                .background(if (chosen) food.copy(alpha = 0.14f) else studioFill())
                                .clickable(role = Role.RadioButton) { onPick(goal.optString("key")) }
                                .semantics { selected = chosen }
                                .padding(12.dp),
                            verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Top) {
                                BuilderSymbolTile(goal.optString("symbol"), food, 32.dp)
                                Spacer(Modifier.weight(1f))
                                Icon(studioSymbol(if (chosen) "checkmark.circle.fill" else "circle"), null,
                                     tint = if (chosen) food else Forge.colors.textTertiary, modifier = Modifier.size(22.dp))
                            }
                            Text(goal.optString("title"), style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold),
                                 color = Forge.colors.text)
                        }
                    }
                    if (pair.size == 1) Spacer(Modifier.weight(1f))
                }
            }
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clip(RoundedCornerShape(14.dp)).background(studioFill())
                    .clickable(role = Role.RadioButton) { onPick(null) }
                    .semantics { selected = chosenKey == null }
                    .padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Icon(studioSymbol("fork.knife"), null, tint = Forge.colors.textSecondary, modifier = Modifier.width(32.dp))
                Text(eating.optString("notNow"), Modifier.weight(1f), style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold),
                     color = Forge.colors.text)
                if (chosenKey == null) Icon(studioSymbol("checkmark"), null, tint = Forge.colors.textSecondary)
            }
            if (chosenKey == null) {
                Row(Modifier.heightIn(min = 44.dp).clickable(role = Role.Button) { onPick(eating.optString("suggested")) },
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Icon(studioSymbol(eating.optString("suggestionSymbol")), null, tint = Forge.colors.nutritionInk,
                         modifier = Modifier.size(16.dp))
                    Text(eating.optString("suggestion"), style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold),
                         color = Forge.colors.nutritionInk)
                }
            }
            BuilderCaption(if (chosenKey != null && !eating.optBoolean("hasWeight"))
                               StudioText.t("Add your weight first, then the eating goal can be set.")
                           else StudioText.t("Your calories and protein are set on the food page from this when you start the plan."))
        }
    }
}

// MARK: StudioStrategyHero

/** iOS `StudioStrategyHero`: the chosen way on the leading goal's photo, why in a sentence, each goal's share. */
@Composable
fun StudioStrategyHero(hero: JSONObject) {
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(studioCardRadius)).background(Forge.colors.surface)) {
        StudioPhotoHeader(hero.optString("photo"), hero.optString("title"),
                          figures = hero.optJSONArray("figures").objects().map { it.optString("value") to it.optString("label") },
                          height = 200.dp)
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            hero.str("reason")?.let { Text(it, style = Forge.type.body, color = Forge.colors.textSecondary) }
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                for (g in hero.optJSONArray("goals").objects()) {
                    val tint = studioTint(g.str("tint"))
                    Column(Modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Icon(studioSymbol(g.optString("symbol")), null, tint = tint, modifier = Modifier.width(16.dp).size(14.dp))
                            Text(g.optString("title"), Modifier.weight(1f), style = Forge.type.body, color = Forge.colors.text)
                            Text(g.optString("word"), style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold),
                                 color = Forge.colors.textSecondary)
                        }
                        StudioMeterBar(g.optDouble("coverage"), tint)
                    }
                }
            }
        }
    }
}

// MARK: StudioStrategyGrid

/**
 * iOS `StudioStrategyGrid`: goals as rows in rank order, the three ways as columns, each cell a coverage bar with a word;
 * under each column the hours, the sessions and what that way gives up. The chosen column stands raised.
 */
@Composable
fun StudioStrategyGrid(grid: JSONObject, onPick: (String) -> Unit) {
    val columns = grid.optJSONArray("columns").objects()
    val goalColumn = 96.dp
    val wash = builderAccent().copy(alpha = 0.16f)
    BuilderCard(padding = 12.dp) {
        Box {
            // The chosen way as a raised column behind its cells.
            Row(Modifier.matchParentSize(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Spacer(Modifier.width(goalColumn))
                for (c in columns) {
                    Box(Modifier.weight(1f).fillMaxHeight().clip(RoundedCornerShape(10.dp))
                            .background(if (c.optBoolean("chosen")) wash else Color.Transparent))
                }
            }
            Column {
                Row(Modifier.padding(bottom = 8.dp), verticalAlignment = Alignment.Bottom,
                    horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Spacer(Modifier.width(goalColumn))
                    for (c in columns) {
                        val chosen = c.optBoolean("chosen")
                        Column(Modifier.weight(1f).heightIn(min = 44.dp)
                                .clickable(role = Role.RadioButton) { onPick(c.optString("strategy")) }
                                .semantics(mergeDescendants = true) { selected = chosen; contentDescription = c.optString("name") }
                                .padding(top = 8.dp),
                            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Icon(studioSymbol(if (chosen) "checkmark.circle.fill" else "circle"), null,
                                 tint = if (chosen) builderAccent() else Forge.colors.textTertiary, modifier = Modifier.size(20.dp))
                            Text(c.optString("name"), style = Forge.type.caption.copy(fontWeight = FontWeight.SemiBold),
                                 color = Forge.colors.text, textAlign = TextAlign.Center, maxLines = 2)
                        }
                    }
                }
                for (row in grid.optJSONArray("rows").objects()) {
                    val tint = studioTint(row.str("tint"))
                    Row(Modifier.padding(vertical = 12.dp), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Row(Modifier.width(goalColumn), verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Icon(studioSymbol(row.optString("symbol")), null, tint = tint, modifier = Modifier.size(14.dp))
                            Text(row.optString("title"), style = Forge.type.caption, color = Forge.colors.text, maxLines = 3)
                        }
                        row.optJSONArray("cells").objects().forEachIndexed { i, cell ->
                            val column = columns.getOrNull(i)
                            val chosen = column?.optBoolean("chosen") == true
                            val label = StudioText.t("%@, %@", column?.optString("name") ?: "", row.optString("title"))
                            Column(Modifier.weight(1f).padding(horizontal = 8.dp)
                                    .clearAndSetSemantics { contentDescription = label; stateDescription = cell.optString("word") },
                                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                StudioMeterBar(cell.optDouble("coverage"), tint, Modifier.alpha(if (chosen) 1f else 0.5f))
                                Text(cell.optString("word"),
                                     style = Forge.type.overline.copy(letterSpacing = Forge.type.caption.letterSpacing,
                                                                      fontWeight = if (chosen) FontWeight.SemiBold else FontWeight.Normal),
                                     color = if (chosen) Forge.colors.text else Forge.colors.textSecondary)
                            }
                        }
                    }
                }
                if (grid.optBoolean("ageLess")) {
                    Row(Modifier.padding(vertical = 12.dp), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Row(Modifier.width(goalColumn), verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Icon(studioSymbol("hourglass"), null, tint = Forge.colors.charge, modifier = Modifier.size(14.dp))
                            Text(StudioText.t("AgeLess"), style = Forge.type.caption, color = Forge.colors.text)
                        }
                        for (c in columns) {
                            val chosen = c.optBoolean("chosen")
                            val cell = c.str("ageLess")
                            Text(cell ?: "–",
                                 Modifier.weight(1f).clickable { onPick(c.optString("strategy")) }
                                     .semantics { contentDescription = StudioText.t("%@, %@", c.optString("name"), StudioText.t("AgeLess")) + ", " + (cell ?: "") },
                                 style = Forge.type.overline.copy(letterSpacing = Forge.type.caption.letterSpacing,
                                                                  fontWeight = if (chosen) FontWeight.SemiBold else FontWeight.Normal),
                                 color = if (chosen) Forge.colors.text else Forge.colors.textSecondary, textAlign = TextAlign.Center)
                        }
                    }
                }
                Row(Modifier.padding(top = 12.dp), verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(StudioText.t("Per week"), Modifier.width(goalColumn), style = Forge.type.overline.copy(letterSpacing = Forge.type.caption.letterSpacing),
                         color = Forge.colors.textSecondary)
                    for (c in columns) {
                        Column(Modifier.weight(1f).clickable { onPick(c.optString("strategy")) }.padding(bottom = 8.dp)
                                .semantics(mergeDescendants = true) {},
                            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(c.optString("hours"), style = Forge.type.title2.copy(fontWeight = FontWeight.Bold), color = Forge.colors.text)
                            Text(StudioText.t("%lld sessions", c.optInt("sessions")), style = Forge.type.overline.copy(
                                letterSpacing = Forge.type.caption.letterSpacing), color = Forge.colors.textSecondary)
                            c.str("givesUp")?.let {
                                Text(it, style = Forge.type.overline.copy(letterSpacing = Forge.type.caption.letterSpacing),
                                     color = Forge.colors.textSecondary, textAlign = TextAlign.Center)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: StudioForecastChart

private fun epochDay(day: String?): Long? = day?.let { runCatching { LocalDate.parse(it).toEpochDay() }.getOrNull() }

/**
 * iOS `StudioForecastChart`: the form curve from the wearer's past into the plan, the planned weekly trend over a soft
 * area, recovery valleys shaded, the event flagged, the zones named beside it. What is drawn and every word come from
 * the shared `StudioForecastChartModel` (`CoreStudioBuilder.chart`).
 */
@Composable
fun StudioForecastChart(chart: JSONObject, modifier: Modifier = Modifier, height: Dp = 180.dp) {
    val colors = Forge.colors
    val charge = colors.charge
    val rest = colors.rest
    val measurer = rememberTextMeasurer()
    val labelStyle = Forge.type.overline.copy(letterSpacing = Forge.type.caption.letterSpacing, color = colors.textSecondary)
    val eventStyle = Forge.type.overline.copy(letterSpacing = Forge.type.caption.letterSpacing, color = colors.text,
                                              fontWeight = FontWeight.SemiBold)
    val trend = chart.optJSONArray("trend").objects()
    val drawn = chart.optJSONArray("drawn").objects()
    val zones = chart.optJSONArray("zones").objects()
    val valleys = chart.optJSONArray("valleys").strings()
    val event = chart.optJSONObject("event")
    val first = epochDay(chart.str("first"))
    val last = epochDay(chart.str("last"))
    // Swift Charts names the plotted values for VoiceOver; the same names describe the chart here.
    val description = listOf(StudioText.t("Form curve"), chart.optString("summary")).filter { it.isNotEmpty() }.joinToString(". ")
    Canvas(modifier.fillMaxWidth().height(height).clearAndSetSemantics { contentDescription = description }) {
        val all = trend + drawn
        if (first == null || last == null || all.isEmpty()) return@Canvas
        val span = maxOf(1L, last - first).toFloat()
        val forms = all.map { it.optDouble("form") } + zones.map { it.optDouble("y") } + 0.0
        val top = (forms.maxOrNull() ?: 1.0).let { if (it <= 0) 1.0 else it * 1.1 }
        val bottom = (forms.minOrNull() ?: -1.0).let { if (it >= 0) -1.0 else it * 1.1 }
        val gutter = zones.maxOfOrNull { measurer.measure(it.optString("name"), labelStyle).size.width.toFloat() + 8.dp.toPx() } ?: 0f
        val axisHeight = 18.dp.toPx()
        val plotTop = 16.dp.toPx()
        val plotHeight = size.height - axisHeight - plotTop
        val plotWidth = size.width - gutter
        fun x(day: Long): Float = gutter + (day - first) / span * plotWidth
        fun y(form: Double): Float = plotTop + ((top - form) / (top - bottom)).toFloat() * plotHeight
        // Months along the foot, with a quiet grid line each.
        var month = LocalDate.ofEpochDay(first).withDayOfMonth(1).plusMonths(1)
        while (month.toEpochDay() <= last) {
            val mx = x(month.toEpochDay())
            drawLine(colors.divider.copy(alpha = 0.25f), Offset(mx, plotTop), Offset(mx, plotTop + plotHeight), 1f)
            val name = month.month.getDisplayName(DateTextStyle.SHORT, Locale.getDefault())
            chartLabel(measurer, name, Offset(mx + 2.dp.toPx(), plotTop + plotHeight + 2.dp.toPx()), labelStyle)
            month = month.plusMonths(1)
        }
        // Recovery valleys, two days either side.
        for (v in valleys) {
            val d = epochDay(v) ?: continue
            val x0 = x(d - 2).coerceAtLeast(gutter)
            val x1 = x(d + 2).coerceAtMost(size.width)
            if (x1 > x0) drawRect(rest.copy(alpha = 0.16f), Offset(x0, plotTop), Size(x1 - x0, plotHeight))
        }
        // The usual line.
        drawLine(colors.divider, Offset(gutter, y(0.0)), Offset(size.width, y(0.0)), 1.dp.toPx())
        fun path(points: List<JSONObject>): Path = Path().apply {
            points.forEachIndexed { i, p ->
                val px = x(epochDay(p.optString("day")) ?: return@forEachIndexed)
                val py = y(p.optDouble("form"))
                if (i == 0) moveTo(px, py) else lineTo(px, py)
            }
        }
        // The trend's soft area down to the usual line.
        if (trend.size > 1) {
            val area = path(trend).apply {
                lineTo(x(epochDay(trend.last().optString("day")) ?: last), y(0.0))
                lineTo(x(epochDay(trend.first().optString("day")) ?: first), y(0.0))
                close()
            }
            drawPath(area, Brush.verticalGradient(listOf(charge.copy(alpha = 0.38f), charge.copy(alpha = 0.02f)),
                                                  startY = plotTop, endY = plotTop + plotHeight))
        }
        // The past in the secondary colour, the daily planned values faint.
        val past = drawn.filter { !it.optBoolean("planned") }
        val daily = drawn.filter { it.optBoolean("planned") }
        if (past.size > 1) drawPath(path(past), colors.textSecondary,
                                    style = Stroke(2.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
        if (daily.size > 1) drawPath(path(daily), charge.copy(alpha = 0.3f),
                                     style = Stroke(1.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
        if (trend.size > 1) drawPath(path(trend), charge,
                                     style = Stroke(3.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
        // The event day: a dashed rule with its word and a flag over it.
        if (event != null) {
            epochDay(event.optString("day"))?.let { d ->
                val ex = x(d)
                drawLine(colors.text.copy(alpha = 0.5f), Offset(ex, plotTop), Offset(ex, plotTop + plotHeight), 1.dp.toPx(),
                         pathEffect = PathEffect.dashPathEffect(floatArrayOf(2.dp.toPx(), 3.dp.toPx())))
                val word = (event.str("word") ?: "") + " ⚑"
                val measured = measurer.measure(word.trim(), eventStyle)
                drawText(measured, topLeft = Offset((ex - measured.size.width).coerceAtLeast(gutter), 0f))
            }
        }
        // Today: the trend's first day as a dot.
        trend.firstOrNull()?.let { p ->
            epochDay(p.optString("day"))?.let { d -> drawCircle(colors.text, 3.dp.toPx(), Offset(x(d), y(p.optDouble("form")))) }
        }
        // The zone names on the leading side.
        for (z in zones) {
            val measured = measurer.measure(z.optString("name"), labelStyle)
            drawText(measured, topLeft = Offset(0f, y(z.optDouble("y")) - measured.size.height / 2f))
        }
    }
}
