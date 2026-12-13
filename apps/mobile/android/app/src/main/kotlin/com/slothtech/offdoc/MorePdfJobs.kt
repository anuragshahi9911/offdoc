package com.slothtech.offdoc

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import com.tom_roush.pdfbox.cos.COSBase
import com.tom_roush.pdfbox.cos.COSName
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.PDDocumentInformation
import com.tom_roush.pdfbox.pdmodel.PDPage
import com.tom_roush.pdfbox.pdmodel.PDPageContentStream
import com.tom_roush.pdfbox.pdmodel.PDResources
import com.tom_roush.pdfbox.pdmodel.common.PDRectangle
import com.tom_roush.pdfbox.pdmodel.font.PDType1Font
import com.tom_roush.pdfbox.pdmodel.graphics.form.PDFormXObject
import com.tom_roush.pdfbox.pdmodel.graphics.image.JPEGFactory
import com.tom_roush.pdfbox.pdmodel.graphics.image.PDImageXObject
import com.tom_roush.pdfbox.pdmodel.graphics.state.RenderingMode
import com.tom_roush.pdfbox.pdmodel.interactive.form.PDCheckBox
import com.tom_roush.pdfbox.pdmodel.interactive.form.PDChoice
import com.tom_roush.pdfbox.pdmodel.interactive.form.PDRadioButton
import com.tom_roush.pdfbox.pdmodel.interactive.form.PDTextField
import com.tom_roush.pdfbox.rendering.PDFRenderer
import com.tom_roush.pdfbox.text.PDFTextStripper
import com.tom_roush.pdfbox.text.TextPosition
import com.tom_roush.pdfbox.util.Matrix
import java.io.File
import java.io.FileOutputStream
import java.text.SimpleDateFormat
import java.util.IdentityHashMap
import java.util.Locale
import kotlin.math.max

/** Crop, searchable OCR, forms, flatten, redact, image extraction, repair and metadata (PdfBox). */
class MorePdfJobs(private val context: Context, private val pdf: PdfJobs) {
    private fun str(a: Map<String, Any?>, k: String) = a[k] as String
    private fun opt(a: Map<String, Any?>, k: String) = a[k] as? String
    private fun d(m: Map<*, *>?, k: String) = (m?.get(k) as? Number)?.toDouble() ?: 0.0

    private fun rot(page: PDPage) = ((page.rotation % 360) + 360) % 360

    /** Upright (visual) size of a page. */
    private fun visual(page: PDPage): Pair<Float, Float> {
        val b = page.cropBox
        return if (rot(page) % 180 == 0) b.width to b.height else b.height to b.width
    }

    /** Maps an upright, bottom-left-origin view of the page onto the page's own space. */
    private fun uprightMatrix(page: PDPage): Matrix {
        val b = page.cropBox
        val w = b.width; val h = b.height; val llx = b.lowerLeftX; val lly = b.lowerLeftY
        return when (rot(page)) {
            90 -> Matrix(0f, 1f, -1f, 0f, llx + w, lly)
            180 -> Matrix(-1f, 0f, 0f, -1f, llx + w, lly + h)
            270 -> Matrix(0f, -1f, 1f, 0f, llx, lly + h)
            else -> Matrix(1f, 0f, 0f, 1f, llx, lly)
        }
    }

    fun crop(a: Map<String, Any?>): String {
        val m = a["margins"] as? Map<*, *>
        @Suppress("UNCHECKED_CAST") val only = (a["pages"] as? List<Number>)?.map { it.toInt() }
        pdf.open(str(a, "path"), opt(a, "password")).use { doc ->
            doc.isAllSecurityToBeRemoved = true
            for ((i, page) in doc.pages.withIndex()) {
                if (only != null && i !in only) continue
                val vl = d(m, "l"); val vt = d(m, "t"); val vr = d(m, "r"); val vb = d(m, "b")
                val (l, t, r, b) = when (rot(page)) {
                    90 -> listOf(vt, vr, vb, vl)
                    180 -> listOf(vr, vb, vl, vt)
                    270 -> listOf(vb, vl, vt, vr)
                    else -> listOf(vl, vt, vr, vb)
                }
                val box = page.cropBox
                val rect = PDRectangle(
                    (box.lowerLeftX + box.width * l).toFloat(), (box.lowerLeftY + box.height * b).toFloat(),
                    (box.width * max(0.05, 1 - l - r)).toFloat(), (box.height * max(0.05, 1 - t - b)).toFloat(),
                )
                page.cropBox = rect
                page.mediaBox = rect
            }
            return pdf.save(doc, str(a, "out"))
        }
    }

    /** Makes scanned pages searchable: ML Kit reads each page, invisible text is laid over it. */
    fun ocrPdf(a: Map<String, Any?>): Map<String, Any> {
        val force = a["force"] == true
        val client = if (a["script"] == "devanagari") TextRecognition.getClient(DevanagariTextRecognizerOptions.Builder().build())
        else TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
        var read = 0
        try {
            pdf.open(str(a, "path"), opt(a, "password")).use { doc ->
                doc.isAllSecurityToBeRemoved = true
                val pages = PageImages(doc) // a snapshot of the pages as they are, drawn by Android's renderer
                try {
                val stripper = PDFTextStripper()
                val font = PDType1Font.HELVETICA
                val dpi = 200f
                for ((i, page) in doc.pages.withIndex()) {
                    if (!force) {
                        stripper.startPage = i + 1; stripper.endPage = i + 1
                        if (stripper.getText(doc).trim().length > 20) continue
                    }
                    val bmp = pages.render(i, dpi)
                    val result = try { Tasks.await(client.process(InputImage.fromBitmap(bmp, 0))) } finally { bmp.recycle() }
                    val (_, vh) = visual(page)
                    val s = 72f / dpi
                    PDPageContentStream(doc, page, PDPageContentStream.AppendMode.APPEND, true, true).use { cs ->
                        cs.transform(uprightMatrix(page))
                        for (block in result.textBlocks) for (line in block.lines) {
                            val box = line.boundingBox ?: continue
                            val text = line.text.filter { c -> try { font.encode(c.toString()); true } catch (e: Exception) { false } }
                            if (text.isBlank()) continue
                            val h = box.height() * s
                            val size = max(4f, h * 0.85f)
                            val natural = font.getStringWidth(text) / 1000f * size
                            if (natural <= 0f) continue
                            cs.beginText()
                            cs.setRenderingMode(RenderingMode.NEITHER)
                            cs.setFont(font, size)
                            cs.setHorizontalScaling(box.width() * s / natural * 100f)
                            cs.newLineAtOffset(box.left * s, vh - box.bottom * s + h * 0.2f)
                            cs.showText(text)
                            cs.endText()
                        }
                    }
                    read++
                }
                } finally { pages.close() }
                pdf.save(doc, str(a, "out"))
            }
        } finally { client.close() }
        return mapOf("out" to str(a, "out"), "pagesRead" to read)
    }

    fun formFields(a: Map<String, Any?>): List<Map<String, Any?>> {
        pdf.open(str(a, "path"), opt(a, "password")).use { doc ->
            val form = doc.documentCatalog.acroForm ?: return emptyList()
            val out = mutableListOf<Map<String, Any?>>()
            for (f in form.fieldTree) {
                val type = when (f) {
                    is PDCheckBox -> "check"
                    is PDRadioButton -> "radio"
                    is PDChoice -> "choice"
                    is PDTextField -> "text"
                    else -> continue
                }
                val page = f.widgets.firstOrNull()?.page?.let { p -> doc.pages.indexOf(p) } ?: 0
                val m = mutableMapOf<String, Any?>("id" to f.fullyQualifiedName, "name" to (f.alternateFieldName ?: f.partialName ?: "Field"),
                    "type" to type, "page" to page, "value" to f.valueAsString)
                when (f) {
                    is PDCheckBox -> m["value"] = f.isChecked.toString()
                    is PDRadioButton -> m["options"] = f.onValues.toList()
                    is PDChoice -> m["options"] = f.optionsDisplayValues
                }
                out.add(m)
            }
            return out
        }
    }

    fun fillForm(a: Map<String, Any?>): String {
        @Suppress("UNCHECKED_CAST") val values = (a["values"] as? Map<String, String>) ?: emptyMap()
        pdf.open(str(a, "path"), opt(a, "password")).use { doc ->
            doc.isAllSecurityToBeRemoved = true
            val form = doc.documentCatalog.acroForm ?: throw PdfJobs.JobError("noForm", "This PDF has no form fields.")
            for ((id, v) in values) {
                val f = form.getField(id) ?: continue
                try {
                    when (f) {
                        is PDCheckBox -> if (v == "true") f.check() else f.unCheck()
                        else -> f.setValue(v)
                    }
                } catch (e: Exception) {
                    // No usable font for an appearance: store the value and let viewers draw it.
                    f.cosObject.setString(COSName.V, v)
                    form.needAppearances = true
                }
            }
            if (a["flatten"] == true) form.flatten()
            return pdf.save(doc, str(a, "out"))
        }
    }

    fun flatten(a: Map<String, Any?>): String {
        pdf.open(str(a, "path"), opt(a, "password")).use { doc ->
            doc.isAllSecurityToBeRemoved = true
            doc.documentCatalog.acroForm?.flatten()
            return pdf.save(doc, str(a, "out"))
        }
    }

    private class Finder : PDFTextStripper() {
        val chars = StringBuilder()
        val positions = mutableListOf<TextPosition?>()
        override fun writeString(text: String, textPositions: MutableList<TextPosition>) {
            for (tp in textPositions) {
                val u = tp.unicode ?: continue
                for (c in u) { chars.append(c); positions.add(tp) }
            }
            chars.append(' '); positions.add(null)
        }
    }

    /** Black boxes that really remove what's under them: pages with redactions become pictures. */
    fun redact(a: Map<String, Any?>): Map<String, Any> {
        val boxes = HashMap<Int, MutableList<FloatArray>>()
        @Suppress("UNCHECKED_CAST") val given = (a["boxes"] as? List<Map<String, Any?>>) ?: emptyList()
        for (b in given) {
            val p = (b["page"] as? Number)?.toInt() ?: 0
            boxes.getOrPut(p) { mutableListOf() }.add(floatArrayOf(d(b, "x").toFloat(), d(b, "y").toFloat(), d(b, "w").toFloat(), d(b, "h").toFloat()))
        }
        @Suppress("UNCHECKED_CAST") val terms = ((a["terms"] as? List<String>) ?: emptyList()).map { it.trim().lowercase() }.filter { it.isNotEmpty() }
        var found = 0
        val src = pdf.open(str(a, "path"), opt(a, "password"))
        try {
            src.isAllSecurityToBeRemoved = true
            if (terms.isNotEmpty()) {
                for (i in 0 until src.numberOfPages) {
                    val page = src.getPage(i)
                    val (vw, vh) = visual(page)
                    val f = Finder().apply { startPage = i + 1; endPage = i + 1; sortByPosition = true }
                    f.getText(src)
                    val hay = f.chars.toString().lowercase()
                    for (t in terms) {
                        var at = hay.indexOf(t)
                        while (at >= 0) {
                            var x0 = Float.MAX_VALUE; var y0 = Float.MAX_VALUE; var x1 = 0f; var y1 = 0f
                            for (k in at until at + t.length) {
                                val tp = f.positions[k] ?: continue
                                x0 = minOf(x0, tp.x); x1 = max(x1, tp.x + tp.width)
                                y0 = minOf(y0, tp.y - tp.height); y1 = max(y1, tp.y + tp.height * 0.25f)
                            }
                            if (x1 > x0) {
                                boxes.getOrPut(i) { mutableListOf() }.add(floatArrayOf(x0 / vw - 0.002f, y0 / vh - 0.002f, (x1 - x0) / vw + 0.004f, (y1 - y0) / vh + 0.004f))
                                found++
                            }
                            at = hay.indexOf(t, at + t.length)
                        }
                    }
                }
            }
            if (boxes.isEmpty()) throw PdfJobs.JobError("nothing", "Nothing to black out: the words weren't found and no boxes were drawn.")
            val pages = PageImages(src) // Android's renderer: PdfBox's paints ICC-coloured pages black
            try { PDDocument(pdf.mem()).use { dest ->
                for (i in 0 until src.numberOfPages) {
                    val rects = boxes[i]
                    if (rects == null) { dest.importPage(src.getPage(i)); continue }
                    val (vw, vh) = visual(src.getPage(i))
                    val bmp = pages.render(i, 200f)
                    val c = Canvas(bmp)
                    val paint = Paint().apply { color = Color.BLACK; style = Paint.Style.FILL }
                    for (r in rects) c.drawRect(r[0] * bmp.width, r[1] * bmp.height, (r[0] + r[2]) * bmp.width, (r[1] + r[3]) * bmp.height, paint)
                    val page = PDPage(PDRectangle(vw, vh))
                    dest.addPage(page)
                    val img = JPEGFactory.createFromImage(dest, bmp, 0.85f)
                    bmp.recycle()
                    PDPageContentStream(dest, page).use { it.drawImage(img, 0f, 0f, vw, vh) }
                }
                pdf.save(dest, str(a, "out"))
            } } finally { pages.close() }
        } finally { src.close() }
        return mapOf("out" to str(a, "out"), "found" to found, "pages" to boxes.size)
    }

    fun extractImages(a: Map<String, Any?>): List<String> {
        val dir = str(a, "outDir"); val base = str(a, "base")
        val outs = mutableListOf<String>()
        val seen = IdentityHashMap<COSBase, Boolean>()
        fun visit(res: PDResources) {
            for (name in res.xObjectNames) {
                val xo = try { res.getXObject(name) } catch (e: Exception) { null } ?: continue
                if (seen.put(xo.cosObject, true) != null) continue
                when (xo) {
                    is PDFormXObject -> xo.resources?.let { visit(it) }
                    is PDImageXObject -> {
                        if (xo.width < 32 || xo.height < 32) continue
                        val n = outs.size + 1
                        try {
                            val filters = xo.cosObject.filters
                            val onlyDct = filters is COSName && filters == COSName.DCT_DECODE
                            if (onlyDct) {
                                val f = File(dir, "$base image $n.jpg")
                                xo.cosObject.createRawInputStream().use { input -> f.outputStream().use { input.copyTo(it) } }
                                outs.add(f.path)
                            } else {
                                val bmp = Pictures.bitmap(xo) ?: xo.image ?: continue
                                val f = File(dir, "$base image $n.png")
                                FileOutputStream(f).buffered().use { bmp.compress(Bitmap.CompressFormat.PNG, 100, it) }
                                bmp.recycle()
                                outs.add(f.path)
                            }
                        } catch (e: Throwable) { /* an image PdfBox can't decode: skip it */ }
                    }
                }
            }
        }
        pdf.open(str(a, "path"), opt(a, "password")).use { doc -> for (p in doc.pages) p.resources?.let { visit(it) } }
        return outs
    }

    fun repair(a: Map<String, Any?>): String {
        val doc = try { PDDocument.load(File(str(a, "path")), opt(a, "password") ?: "", pdf.mem()) } catch (e: Exception) {
            throw PdfJobs.JobError("unreadable", "This PDF is too damaged to open.")
        }
        doc.use {
            it.isAllSecurityToBeRemoved = true
            return pdf.save(it, str(a, "out"))
        }
    }

    fun metadata(a: Map<String, Any?>): Map<String, Any?> {
        pdf.open(str(a, "path"), opt(a, "password")).use { doc ->
            val i = doc.documentInformation
            val fmt = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ssXXX", Locale.US)
            return mapOf(
                "title" to (i.title ?: ""), "author" to (i.author ?: ""), "subject" to (i.subject ?: ""),
                "keywords" to (i.keywords ?: ""), "creator" to (i.creator ?: ""), "producer" to (i.producer ?: ""),
                "created" to (i.creationDate?.let { fmt.format(it.time) } ?: ""),
                "modified" to (i.modificationDate?.let { fmt.format(it.time) } ?: ""),
                "pages" to doc.numberOfPages, "version" to doc.version.toString(), "encrypted" to doc.isEncrypted,
            )
        }
    }

    fun setMetadata(a: Map<String, Any?>): String {
        @Suppress("UNCHECKED_CAST") val v = (a["values"] as? Map<String, String>) ?: emptyMap()
        pdf.open(str(a, "path"), opt(a, "password")).use { doc ->
            doc.isAllSecurityToBeRemoved = true
            val info = PDDocumentInformation()
            v["title"]?.takeIf { it.isNotEmpty() }?.let { info.title = it }
            v["author"]?.takeIf { it.isNotEmpty() }?.let { info.author = it }
            v["subject"]?.takeIf { it.isNotEmpty() }?.let { info.subject = it }
            v["keywords"]?.takeIf { it.isNotEmpty() }?.let { info.keywords = it }
            v["creator"]?.takeIf { it.isNotEmpty() }?.let { info.creator = it }
            v["producer"]?.takeIf { it.isNotEmpty() }?.let { info.producer = it }
            doc.documentInformation = info
            doc.documentCatalog.metadata = null // the XMP copy can hold the old details
            return pdf.save(doc, str(a, "out"))
        }
    }
}
