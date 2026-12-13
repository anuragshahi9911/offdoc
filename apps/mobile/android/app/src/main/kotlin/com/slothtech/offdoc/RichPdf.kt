package com.slothtech.offdoc

import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import android.text.Layout
import android.text.SpannableStringBuilder
import android.text.Spanned
import android.text.StaticLayout
import android.text.TextPaint
import android.text.style.AbsoluteSizeSpan
import android.text.style.AlignmentSpan
import android.text.style.ForegroundColorSpan
import android.text.style.ImageSpan
import android.text.style.LeadingMarginSpan
import android.text.style.StrikethroughSpan
import android.text.style.StyleSpan
import android.text.style.UnderlineSpan
import android.graphics.drawable.BitmapDrawable
import java.io.File
import java.io.FileOutputStream
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Word documents, notes and text files to PDF. Text is laid out by Android's own text engine,
 * so every script the phone supports (Hindi, Tamil, …) is shaped correctly.
 * Block format matches the iOS twin in OffDocNative.swift.
 */
object RichPdf {
    private const val PAGE_W = 595
    private const val PAGE_H = 842
    private const val MARGIN = 54
    private const val PX = 2f // draw at 2x for crisp text, scaled back on the canvas

    fun render(a: Map<String, Any?>, resources: android.content.res.Resources): String {
        @Suppress("UNCHECKED_CAST") val blocks = (a["blocks"] as? List<Map<String, Any?>>) ?: emptyList()
        val out = a["out"] as String
        val cw = ((PAGE_W - 2 * MARGIN) * PX).roundToInt()
        val ch = ((PAGE_H - 2 * MARGIN) * PX).roundToInt()
        val sections = mutableListOf(SpannableStringBuilder())
        for (b in blocks) {
            val type = b["type"] as? String ?: "p"
            if (type == "pagebreak") { sections.add(SpannableStringBuilder()); continue }
            val sb = sections.last()
            val start = sb.length
            when (type) {
                "img" -> {
                    val path = b["path"] as? String ?: continue
                    val bmp = BitmapFactory.decodeFile(path) ?: continue
                    var w = min(cw.toFloat(), ((b["w"] as? Number)?.toFloat() ?: bmp.width.toFloat()) * PX)
                    var h = w * bmp.height / maxOf(1, bmp.width)
                    if (h > ch * 0.95f) { h = ch * 0.95f; w = h * bmp.width / maxOf(1, bmp.height) }
                    val d = BitmapDrawable(resources, bmp).apply { setBounds(0, 0, w.roundToInt(), h.roundToInt()) }
                    sb.append("￼")
                    sb.setSpan(ImageSpan(d, ImageSpan.ALIGN_BOTTOM), start, start + 1, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                    sb.append("\n")
                    sb.setSpan(AlignmentSpan.Standard(Layout.Alignment.ALIGN_CENTER), start, sb.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                }
                "rule" -> {
                    sb.append("─".repeat(30)).append("\n")
                    sb.setSpan(ForegroundColorSpan(Color.LTGRAY), start, sb.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                    sb.setSpan(AlignmentSpan.Standard(Layout.Alignment.ALIGN_CENTER), start, sb.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                }
                else -> {
                    val heading = ((b["heading"] as? Number)?.toInt() ?: 0).coerceIn(0, 3)
                    val base = floatArrayOf(11f, 20f, 16f, 13.5f)[heading]
                    val bullet = b["bullet"] as? String
                    val indent = ((b["indent"] as? Number)?.toInt() ?: 0) * 18 * PX
                    if (heading > 0 && start > 0) sb.append("\n")
                    val pStart = sb.length
                    if (bullet != null) sb.append(bullet).append("  ")
                    @Suppress("UNCHECKED_CAST") val runs = (b["runs"] as? List<Map<String, Any?>>) ?: emptyList()
                    for (r in runs) {
                        val t = r["t"] as? String ?: ""
                        if (t.isEmpty()) continue
                        val rs = sb.length
                        sb.append(t)
                        val re = sb.length
                        val size = ((r["s"] as? Number)?.toFloat() ?: base) * PX
                        sb.setSpan(AbsoluteSizeSpan(size.roundToInt()), rs, re, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                        val bold = r["b"] == true || heading > 0
                        val italic = r["i"] == true
                        val style = when { bold && italic -> Typeface.BOLD_ITALIC; bold -> Typeface.BOLD; italic -> Typeface.ITALIC; else -> Typeface.NORMAL }
                        if (style != Typeface.NORMAL) sb.setSpan(StyleSpan(style), rs, re, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                        if (r["u"] == true) sb.setSpan(UnderlineSpan(), rs, re, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                        if (r["x"] == true) sb.setSpan(StrikethroughSpan(), rs, re, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                        (r["c"] as? Number)?.let { c ->
                            sb.setSpan(ForegroundColorSpan(Color.rgb(((c.toLong() shr 16) and 0xFF).toInt(), ((c.toLong() shr 8) and 0xFF).toInt(), (c.toLong() and 0xFF).toInt())), rs, re, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                        }
                    }
                    if (sb.length == pStart) sb.append(" ")
                    sb.setSpan(AbsoluteSizeSpan((base * PX).roundToInt()), pStart, sb.length, Spanned.SPAN_INCLUSIVE_EXCLUSIVE)
                    sb.append("\n")
                    val align = when (b["align"] as? String) {
                        "center" -> Layout.Alignment.ALIGN_CENTER
                        "right" -> Layout.Alignment.ALIGN_OPPOSITE
                        else -> Layout.Alignment.ALIGN_NORMAL
                    }
                    sb.setSpan(AlignmentSpan.Standard(align), pStart, sb.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                    if (indent > 0 || bullet != null) {
                        sb.setSpan(LeadingMarginSpan.Standard(indent.roundToInt(), (indent + if (bullet != null) 16 * PX else 0f).roundToInt()), pStart, sb.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                    }
                }
            }
        }

        val paint = TextPaint(TextPaint.ANTI_ALIAS_FLAG).apply { color = Color.BLACK; textSize = 11f * PX }
        val doc = PdfDocument()
        var pageNo = 1
        try {
            for (section in sections) {
                val text = if (section.isEmpty()) SpannableStringBuilder(" ") else section
                val layout = StaticLayout.Builder.obtain(text, 0, text.length, paint, cw)
                    .setLineSpacing(0f, 1.15f)
                    .setBreakStrategy(Layout.BREAK_STRATEGY_HIGH_QUALITY)
                    .setHyphenationFrequency(Layout.HYPHENATION_FREQUENCY_NORMAL)
                    .build()
                var line = 0
                while (line < layout.lineCount) {
                    val top = layout.getLineTop(line)
                    var end = line
                    while (end < layout.lineCount && layout.getLineBottom(end) - top <= ch) end++
                    if (end == line) end = line + 1 // a line taller than the page: give it its own page
                    val bottom = layout.getLineBottom(end - 1)
                    val page = doc.startPage(PdfDocument.PageInfo.Builder(PAGE_W, PAGE_H, pageNo++).create())
                    val c = page.canvas
                    c.save()
                    c.translate(MARGIN.toFloat(), MARGIN.toFloat())
                    c.scale(1 / PX, 1 / PX)
                    c.clipRect(0f, 0f, cw.toFloat(), (bottom - top).toFloat())
                    c.translate(0f, -top.toFloat())
                    layout.draw(c)
                    c.restore()
                    doc.finishPage(page)
                    line = end
                }
            }
            File(out).delete()
            FileOutputStream(out).buffered(1 shl 16).use { doc.writeTo(it) }
        } finally { doc.close() }
        return out
    }
}
