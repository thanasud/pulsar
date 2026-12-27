package com.noop.ui.forge.studio

import android.content.Context
import android.content.Intent
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import android.widget.Toast
import androidx.core.content.FileProvider
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.strings
import com.noop.core.StudioText
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File
import java.time.LocalDate

/**
 * Fork (DX23876): iOS `RaceSheetPDF`. The run card and the handlebar strip as a PDF to print or share (G36), black on
 * white at the size it is carried: a card of 10 cm, or a strip of 6 cm for the handlebar, as long as its lines need.
 */
internal object RaceSheetPdf {
    suspend fun share(context: Context, sheet: JSONObject) {
        val file = withContext(Dispatchers.IO) { runCatching { write(context, sheet) }.getOrNull() }
        if (file == null) {
            Toast.makeText(context, StudioText.t("The card could not be made."), Toast.LENGTH_LONG).show()
            return
        }
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
        val send = Intent(Intent.ACTION_SEND).apply {
            type = "application/pdf"
            putExtra(Intent.EXTRA_STREAM, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        runCatching { context.startActivity(Intent.createChooser(send, StudioText.t("Share as PDF"))) }
    }

    private const val PAD = 12f

    private fun write(context: Context, sheet: JSONObject): File {
        val strip = sheet.optBoolean("strip")
        val width = if (strip) 170 else 283
        // Drawn twice: once on nothing to learn the height, once on the page.
        val height = draw(null, sheet, width.toFloat(), if (strip) 8f else 10f)
        val doc = PdfDocument()
        val page = doc.startPage(PdfDocument.PageInfo.Builder(width, height.toInt() + 1, 1).create())
        page.canvas.drawColor(Color.WHITE)
        draw(page.canvas, sheet, width.toFloat(), if (strip) 8f else 10f)
        doc.finishPage(page)
        val dir = File(context.cacheDir, "exports").apply { mkdirs() }
        val file = File(dir, "${if (strip) "handlebar-card" else "run-card"}-${LocalDate.now()}.pdf")
        file.outputStream().use { doc.writeTo(it) }
        doc.close()
        return file
    }

    /** Returns the height the sheet needs. */
    private fun draw(canvas: Canvas?, sheet: JSONObject, width: Float, size: Float): Float {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.BLACK }
        var y = PAD
        fun line(text: String, textSize: Float, bold: Boolean) {
            paint.textSize = textSize; paint.typeface = if (bold) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
            for (part in wrap(text, paint, width - 2 * PAD)) { y += textSize * 1.25f; canvas?.drawText(part, PAD, y, paint) }
        }
        line(sheet.optString("title"), size + 4, true)
        line(sheet.optString("subtitle"), size, true)
        y += 6
        val rows = sheet.optJSONArray("rows").objects().map { listOf(it.optString("place"), it.optString("target"), it.optString("clock"), it.optString("note")) }
        val columns = sheet.optJSONArray("columns").strings()
        paint.textSize = size; paint.typeface = Typeface.DEFAULT_BOLD
        // The first three columns take what their longest entry needs, the note the rest.
        val widths = (0..2).map { c -> (rows.map { it[c] } + columns.getOrElse(c) { "" }).maxOf { paint.measureText(it) } + 8 }
        val left = widths.runningFold(PAD) { a, w -> a + w }
        fun row(cells: List<String>, bold: (Int) -> Boolean) {
            val top = y + size * 1.3f
            y = top
            cells.forEachIndexed { c, text ->
                paint.textSize = if (c == 3) size - 1.5f else size
                paint.typeface = if (bold(c)) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
                if (c < 3) canvas?.drawText(text, left[c], top, paint)
                else wrap(text, paint, maxOf(20f, width - PAD - left[3])).forEachIndexed { i, part ->
                    canvas?.drawText(part, left[3], top + i * size * 1.1f, paint); y = maxOf(y, top + i * size * 1.1f)
                }
            }
            y += 3
        }
        row(columns.take(3) + "", { true })
        for (cells in rows) {
            paint.strokeWidth = 0.5f; paint.alpha = 64
            canvas?.drawLine(PAD, y, width - PAD, y, paint)
            paint.alpha = 255
            row(cells) { it == 1 }
        }
        y += 4
        for (text in sheet.optJSONArray("foot").strings()) line(text, size, true)
        return y + PAD
    }

    private fun wrap(text: String, paint: Paint, width: Float): List<String> {
        if (text.isEmpty()) return emptyList()
        val out = mutableListOf<String>()
        var line = ""
        for (word in text.split(" ")) {
            val next = if (line.isEmpty()) word else "$line $word"
            if (paint.measureText(next) > width && line.isNotEmpty()) { out += line; line = word } else line = next
        }
        return out + line
    }
}
