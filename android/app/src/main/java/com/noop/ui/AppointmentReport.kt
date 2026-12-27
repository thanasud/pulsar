package com.noop.ui

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.pdf.PdfDocument
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.noop.core.CoreAppointmentReport
import com.noop.core.CoreAppointmentReport.Figure
import com.noop.core.CoreAppointmentReport.Part
import com.noop.core.CoreAppointmentReport.Row as ReportRow
import com.noop.core.StudioText
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** The own records a report carries: nothing until the wearer chooses, and the choice is remembered (iOS `AppointmentReportChoices`). */
internal object AppointmentReportChoice {
    private const val PREF_PARTS = "report.appointment.parts"
    /** The id the health records are filed under on Android (`LabBookScreen`). */
    private const val RECORDS_DEVICE = "my-whoop"

    fun parts(context: Context): Set<Part> {
        val stored = NoopPrefs.of(context).getString(PREF_PARTS, null).orEmpty().split(",")
        return Part.entries.filter { it.raw in stored }.toSet()
    }

    fun setParts(context: Context, parts: Set<Part>) {
        NoopPrefs.of(context).edit().putString(PREF_PARTS, Part.entries.filter { it in parts }.joinToString(",") { it.raw }).apply()
    }

    /** What the core holds of the chosen parts for the report's range. */
    suspend fun read(context: Context, parts: Set<Part>, range: ReportRange): CoreAppointmentReport.Content? {
        val today = LocalDate.now()
        val from = range.days?.let { today.minusDays(it - 1L).toString() } ?: "0000-01-01"
        return withContext(Dispatchers.IO) {
            runCatching { CoreAppointmentReport.read(context.applicationContext, RECORDS_DEVICE, parts, from, today.toString()) }.getOrNull()
        }
    }
}

@Composable
internal fun AppointmentReportChoices(parts: Set<Part>, content: CoreAppointmentReport.Content?, onChange: (Set<Part>) -> Unit) {
    val context = LocalContext.current
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(StudioText.t("Add your own records"), style = NoopType.headline, color = Palette.textPrimary)
        Text(StudioText.t("For an appointment, for example. Only what you switch on is in the file."),
             style = NoopType.footnote, color = Palette.textSecondary)
        Part.entries.forEach { part ->
            val on = part in parts
            Row(
                Modifier.fillMaxWidth().toggleable(value = on, role = Role.Switch) { wanted ->
                    val next = if (wanted) parts + part else parts - part
                    AppointmentReportChoice.setParts(context, next)
                    onChange(next)
                },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Column(Modifier.weight(1f)) {
                    Text(StudioText.t(part.key), style = NoopType.subhead, color = Palette.textPrimary)
                    content?.sections?.firstOrNull { it.part == part }?.takeIf { on }?.let {
                        Text(if (it.entries == 0) StudioText.t("No entries in this period.")
                             else StudioText.t("Entries in this period: %lld", it.entries),
                             style = NoopType.footnote, color = Palette.textSecondary)
                    }
                }
                Switch(checked = on, onCheckedChange = null)
            }
        }
    }
}

/**
 * The own records as further pages of the report's PDF, in the wearer's language: averages, lowest and highest with
 * their dates, and no value is rated (iOS `AppointmentReportSections`).
 */
internal object AppointmentReportPdf {
    private const val PAD = 16f
    private val R = TrendsReportRenderer
    private const val RIGHT = TrendsReportRenderer.PAGE_W - TrendsReportRenderer.MARGIN - PAD
    private const val LEFT = TrendsReportRenderer.MARGIN + PAD
    private const val BOTTOM = TrendsReportRenderer.PAGE_H - TrendsReportRenderer.MARGIN - 20f

    /** One measured line or block of a card: its height and how it is drawn from its top. */
    private class Block(val height: Float, val draw: (Canvas, Float) -> Unit)

    fun draw(context: Context, doc: PdfDocument, content: CoreAppointmentReport.Content) {
        val system = UnitPrefs.system(context)
        var number = 2
        var page = start(doc, number)
        var y = heading(page.canvas)
        for (section in content.sections) {
            val title = StudioText.t(section.part.key)
            val rows = if (section.rows.isEmpty()) listOf(listOf(wrapped(StudioText.t("No entries in this period."))))
                       else section.rows.map { if (section.part == Part.MEDICATION) medication(it) else reading(it, section.part, system) }
            var next = 0
            while (next < rows.size) {
                // As many rows as fit; a card that does not end here goes on with its title on the next page.
                var height = HEAD
                var last = next
                while (last < rows.size && y + height + rows[last].sumOf { it.height.toDouble() }.toFloat() + GAP <= BOTTOM) {
                    height += rows[last].sumOf { it.height.toDouble() }.toFloat() + GAP
                    last++
                }
                if (last == next && y > R.MARGIN) {
                    finish(doc, page)
                    page = start(doc, ++number)
                    y = R.MARGIN
                    continue
                }
                if (last == next) { height += rows[next].sumOf { it.height.toDouble() }.toFloat() + GAP; last++ }
                R.drawCard(page.canvas, R.MARGIN, y, R.PAGE_W - R.MARGIN, y + height, null)
                R.text(page.canvas, title, LEFT, y + 26f, 15f, R.sansBold, R.TEXT_PRIMARY)
                var at = y + HEAD
                for (i in next until last) {
                    if (i > next) R.line(page.canvas, LEFT, at - GAP / 2, RIGHT, at - GAP / 2, R.HAIRLINE)
                    rows[i].forEach { it.draw(page.canvas, at); at += it.height }
                    at += GAP
                }
                y += height + 12f
                next = last
            }
        }
        finish(doc, page)
    }

    private const val HEAD = 40f
    private const val GAP = 14f

    private fun start(doc: PdfDocument, number: Int): PdfDocument.Page =
        doc.startPage(PdfDocument.PageInfo.Builder(TrendsReportRenderer.PAGE_W, TrendsReportRenderer.PAGE_H, number).create())
            .also { it.canvas.drawColor(R.SURFACE_BASE) }

    private fun finish(doc: PdfDocument, page: PdfDocument.Page) {
        R.text(page.canvas, StudioText.t("Informational only, not medical advice."), R.MARGIN, R.PAGE_H - R.MARGIN, 10f, R.sans, R.TEXT_TERTIARY)
        doc.finishPage(page)
    }

    private fun heading(canvas: Canvas): Float {
        R.text(canvas, StudioText.t("Your own records"), R.MARGIN, R.MARGIN + 20f, 22f, R.sansBold, R.TEXT_PRIMARY)
        val note = wrapped(StudioText.t("Entered by you or taken over from your health app. NOOP counts them and does not rate them."), left = R.MARGIN)
        note.draw(canvas, R.MARGIN + 30f)
        return R.MARGIN + 30f + note.height + 14f
    }

    // MARK: Rows

    private fun reading(row: ReportRow, part: Part, system: UnitSystem): List<Block> = buildList {
        // The weight has no name of its own: its card says it.
        add(titled(if (part == Part.WEIGHT) StudioText.t("Latest") else StudioText.t(row.name), dated(row.latest, row, system)))
        if (row.average != null && row.low != null && row.high != null) add(columns(listOf(
            StudioText.t("Average") to value(row.average, row, system), StudioText.t("Lowest") to dated(row.low, row, system),
            StudioText.t("Highest") to dated(row.high, row, system), StudioText.t("Readings") to row.count.toString())))
        row.reference?.let { add(wrapped(StudioText.t("Range on your report: %@", it))) }
    }

    private fun medication(row: ReportRow): List<Block> = buildList {
        add(titled(row.name, StudioText.t("%lld days", row.count)))
        val stretches = row.stretches ?: listOf(row.first.day to row.latest.day)
        add(wrapped(stretches.joinToString(", ") { (from, to) -> listOf(from, to).distinct().joinToString(" - ", transform = ::date) }))
        if (row.average != null && row.low != null && row.high != null) add(columns(listOf(
            StudioText.t("Average a day") to value(row.average, row, UnitSystem.METRIC),
            StudioText.t("Lowest") to dated(row.low, row, UnitSystem.METRIC), StudioText.t("Highest") to dated(row.high, row, UnitSystem.METRIC))))
    }

    private fun titled(name: String, value: String) = Block(20f) { canvas, top ->
        val taken = Paint(Paint.ANTI_ALIAS_FLAG).apply { typeface = R.sansMedium; textSize = 13f }.measureText(value)
        R.text(canvas, name, LEFT, top + 12f, 12f, R.sans, R.TEXT_PRIMARY, maxWidth = (RIGHT - LEFT - taken - 12f).coerceAtLeast(60f))
        R.textRight(canvas, value, RIGHT, top + 12f, 13f, R.sansMedium, R.TEXT_PRIMARY)
    }

    private fun columns(items: List<Pair<String, String>>) = Block(30f) { canvas, top ->
        val width = (RIGHT - LEFT) / items.size
        items.forEachIndexed { i, (label, value) ->
            R.text(canvas, label, LEFT + i * width, top + 11f, 9f, R.sans, R.TEXT_TERTIARY, maxWidth = width - 6f)
            R.text(canvas, value, LEFT + i * width, top + 24f, 10f, R.sansMedium, R.TEXT_SECONDARY, maxWidth = width - 6f)
        }
    }

    private fun wrapped(text: String, left: Float = LEFT): Block {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { typeface = R.sans; textSize = 10f }
        val width = R.PAGE_W - left * 2
        val lines = ArrayList<String>()
        var rest = text
        while (rest.isNotEmpty()) {
            val fits = paint.breakText(rest, true, width, null).coerceAtLeast(1)
            // Break at a space; a language without spaces breaks where the line is full.
            val cut = if (fits >= rest.length) rest.length else rest.lastIndexOf(' ', fits).takeIf { it > 0 } ?: fits
            lines += rest.substring(0, cut).trim()
            rest = rest.substring(cut).trimStart()
        }
        return Block(lines.size * 14f + 2f) { canvas, top ->
            lines.forEachIndexed { i, l -> R.text(canvas, l, left, top + 11f + i * 14f, 10f, R.sans, R.TEXT_SECONDARY) }
        }
    }

    // MARK: Text

    private fun value(number: Double, row: ReportRow, system: UnitSystem): String =
        if (row.id == Part.WEIGHT.raw) UnitFormatter.massFromKilograms(number, system)
        else listOf(String.format(Locale.getDefault(), "%.${row.decimals}f", number), row.unit).filter { it.isNotEmpty() }.joinToString(" ")

    private fun dated(figure: Figure, row: ReportRow, system: UnitSystem): String =
        listOf(figure.value?.let { value(it, row, system) } ?: figure.text.orEmpty(), date(figure.day)).joinToString(" · ")

    private fun date(day: String): String = runCatching {
        LocalDate.parse(day).format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(Locale.getDefault()))
    }.getOrDefault(day)
}
