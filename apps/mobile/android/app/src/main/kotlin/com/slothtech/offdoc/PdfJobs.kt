package com.slothtech.offdoc

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.cos.COSBase
import com.tom_roush.pdfbox.io.MemoryUsageSetting
import com.tom_roush.pdfbox.multipdf.PDFMergerUtility
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.PDPage

import com.tom_roush.pdfbox.pdmodel.PDPageContentStream
import com.tom_roush.pdfbox.pdmodel.PDResources
import com.tom_roush.pdfbox.pdmodel.encryption.AccessPermission
import com.tom_roush.pdfbox.pdmodel.encryption.InvalidPasswordException
import com.tom_roush.pdfbox.pdmodel.encryption.StandardProtectionPolicy
import com.tom_roush.pdfbox.pdmodel.font.PDType1Font
import com.tom_roush.pdfbox.pdmodel.graphics.form.PDFormXObject
import com.tom_roush.pdfbox.pdmodel.graphics.image.JPEGFactory
import com.tom_roush.pdfbox.pdmodel.graphics.image.LosslessFactory
import com.tom_roush.pdfbox.pdmodel.graphics.image.PDImageXObject
import com.tom_roush.pdfbox.pdmodel.graphics.state.PDExtendedGraphicsState
import com.tom_roush.pdfbox.rendering.PDFRenderer
import com.tom_roush.pdfbox.text.PDFTextStripper
import com.tom_roush.pdfbox.util.Matrix
import java.io.File
import java.io.FileOutputStream
import java.util.IdentityHashMap
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.roundToInt
import kotlin.math.sin

/** Every PDF job on Android, with PdfBox (Apache 2.0). Large files stream through temp files. */
class PdfJobs(context: Context) {
    class JobError(val code: String, message: String) : Exception(message)

    init { PDFBoxResourceLoader.init(context) }

    fun mem() = MemoryUsageSetting.setupMixed(48L * 1024 * 1024)

    fun open(path: String, password: String?): PDDocument = try {
        PDDocument.load(File(path), password ?: "", mem())
    } catch (e: InvalidPasswordException) {
        if (password.isNullOrEmpty()) throw JobError("password", "This PDF needs its password.")
        throw JobError("wrongPassword", "That password didn't open the PDF.")
    } catch (e: JobError) { throw e } catch (e: Exception) {
        throw JobError("unreadable", "This file isn't a PDF OffDoc can read.")
    }

    fun save(doc: PDDocument, out: String): String {
        File(out).delete()
        FileOutputStream(out).buffered(1 shl 16).use { doc.save(it) }
        return out
    }

    private fun str(a: Map<String, Any?>, k: String) = a[k] as String
    private fun optStr(a: Map<String, Any?>, k: String) = a[k] as? String
    private fun num(a: Map<String, Any?>, k: String, d: Double) = (a[k] as? Number)?.toDouble() ?: d

    fun info(a: Map<String, Any?>): Map<String, Any> {
        val path = str(a, "path")
        return try {
            PDDocument.load(File(path), optStr(a, "password") ?: "", mem()).use {
                mapOf("pages" to it.numberOfPages, "encrypted" to it.isEncrypted, "locked" to false)
            }
        } catch (e: InvalidPasswordException) {
            mapOf("pages" to 0, "encrypted" to true, "locked" to true)
        } catch (e: Exception) {
            throw JobError("unreadable", "This file isn't a PDF OffDoc can read.")
        }
    }

    fun merge(a: Map<String, Any?>): String {
        @Suppress("UNCHECKED_CAST") val paths = a["paths"] as List<String>
        @Suppress("UNCHECKED_CAST") val pw = (a["passwords"] as? Map<String, String>) ?: emptyMap()
        val sources = mutableListOf<PDDocument>()
        try {
            PDDocument(mem()).use { dest ->
                val merger = PDFMergerUtility()
                for (p in paths) {
                    val src = open(p, pw[p]).also { sources.add(it) }
                    src.isAllSecurityToBeRemoved = true
                    merger.appendDocument(dest, src)
                }
                return save(dest, str(a, "out"))
            }
        } finally { sources.forEach { it.close() } }
    }

    private fun pagesInto(src: PDDocument, indexes: List<Int>, rotations: List<Int>?, out: String): String {
        src.isAllSecurityToBeRemoved = true
        PDDocument(mem()).use { dest ->
            indexes.forEachIndexed { n, i ->
                if (i < 0 || i >= src.numberOfPages) return@forEachIndexed
                val page = src.getPage(i)
                // importPage copies the page dictionary and its inherited boxes and resources.
                val imported = dest.importPage(page)
                val r = rotations?.getOrNull(n) ?: 0
                imported.rotation = (((page.rotation + r) % 360) + 360) % 360
            }
            if (dest.numberOfPages == 0) throw JobError("empty", "Keep at least one page.")
            return save(dest, out)
        }
    }

    fun organize(a: Map<String, Any?>): String {
        @Suppress("UNCHECKED_CAST") val pages = a["pages"] as List<Map<String, Any?>>
        open(str(a, "path"), optStr(a, "password")).use { src ->
            return pagesInto(src, pages.map { (it["i"] as Number).toInt() }, pages.map { (it["r"] as? Number)?.toInt() ?: 0 }, str(a, "out"))
        }
    }

    fun split(a: Map<String, Any?>): List<String> {
        @Suppress("UNCHECKED_CAST") val ranges = a["ranges"] as List<List<Number>>
        val dir = str(a, "outDir"); val base = str(a, "base")
        open(str(a, "path"), optStr(a, "password")).use { src ->
            val outs = mutableListOf<String>()
            ranges.forEachIndexed { n, r ->
                val lo = max(0, r[0].toInt()); val hi = minOf(src.numberOfPages - 1, r[1].toInt())
                if (lo > hi) return@forEachIndexed
                val name = if (ranges.size == 1) "$base.pdf" else "$base part ${n + 1}.pdf"
                outs.add(pagesInto(src, (lo..hi).toList(), null, File(dir, name).path))
            }
            return outs
        }
    }

    fun unlock(a: Map<String, Any?>): String {
        open(str(a, "path"), optStr(a, "password")).use { doc ->
            doc.isAllSecurityToBeRemoved = true
            return save(doc, str(a, "out"))
        }
    }

    fun protect(a: Map<String, Any?>): String {
        open(str(a, "path"), optStr(a, "current")).use { doc ->
            doc.isAllSecurityToBeRemoved = true
            val pw = str(a, "password")
            val policy = StandardProtectionPolicy(pw, pw, AccessPermission())
            policy.encryptionKeyLength = 256
            doc.protect(policy)
            return save(doc, str(a, "out"))
        }
    }

    /** Re-encodes the pictures inside the PDF; text and vector drawings stay as they are. */
    fun compress(a: Map<String, Any?>): Map<String, Any> {
        val path = str(a, "path"); val out = str(a, "out")
        val (maxSide, quality) = when (optStr(a, "level") ?: "medium") {
            "light" -> 2200 to 0.8f
            "strong" -> 1100 to 0.45f
            else -> 1600 to 0.62f
        }
        open(path, optStr(a, "password")).use { doc ->
            doc.isAllSecurityToBeRemoved = true
            val done = IdentityHashMap<COSBase, PDImageXObject>()
            val seenForms = IdentityHashMap<COSBase, Boolean>()
            for (page in doc.pages) page.resources?.let { shrink(doc, it, maxSide, quality, done, seenForms) }
            save(doc, out)
        }
        return mapOf("out" to out, "before" to File(path).length(), "after" to File(out).length())
    }

    private fun shrink(doc: PDDocument, res: PDResources, maxSide: Int, quality: Float,
                       done: IdentityHashMap<COSBase, PDImageXObject>, seenForms: IdentityHashMap<COSBase, Boolean>) {
        for (name in res.xObjectNames.toList()) {
            val xo = try { res.getXObject(name) } catch (e: Exception) { null } ?: continue
            when (xo) {
                is PDFormXObject -> if (seenForms.put(xo.cosObject, true) == null) xo.resources?.let { shrink(doc, it, maxSide, quality, done, seenForms) }
                is PDImageXObject -> {
                    done[xo.cosObject]?.let { res.put(name, it); continue }
                    val replacement = recompress(doc, xo, maxSide, quality) ?: continue
                    done[xo.cosObject] = replacement
                    res.put(name, replacement)
                }
            }
        }
    }

    private fun recompress(doc: PDDocument, img: PDImageXObject, maxSide: Int, quality: Float): PDImageXObject? {
        if (img.isStencil || img.softMask != null || img.width * img.height < 160 * 160) return null
        val oldLength = img.cosObject.length
        var bmp: Bitmap? = null
        var scaled: Bitmap? = null
        return try {
            bmp = Pictures.bitmap(img) ?: return null // colours we can't read right: leave the picture as it is
            val side = max(bmp.width, bmp.height)
            scaled = if (side > maxSide) {
                val s = maxSide.toFloat() / side
                Bitmap.createScaledBitmap(bmp, (bmp.width * s).roundToInt().coerceAtLeast(1), (bmp.height * s).roundToInt().coerceAtLeast(1), true)
            } else bmp
            val jpeg = JPEGFactory.createFromImage(doc, scaled, quality)
            if (jpeg.cosObject.length < oldLength * 0.95) jpeg else null
        } catch (e: Throwable) { null } finally {
            if (scaled != null && scaled !== bmp) scaled.recycle()
            bmp?.recycle()
        }
    }

    fun text(a: Map<String, Any?>): String {
        open(str(a, "path"), optStr(a, "password")).use { doc ->
            val s = PDFTextStripper()
            s.pageEnd = "\n\n\u000C"
            return s.getText(doc)
        }
    }

    fun toImages(a: Map<String, Any?>): List<String> {
        val path = str(a, "path"); val dir = str(a, "outDir"); val base = str(a, "base")
        val dpi = num(a, "dpi", 150.0); val png = optStr(a, "format") == "png"
        val quality = (num(a, "quality", 0.85) * 100).roundToInt()
        @Suppress("UNCHECKED_CAST") val only = (a["pages"] as? List<Number>)?.map { it.toInt() }
        val password = optStr(a, "password")
        val outs = mutableListOf<String>()
        fun write(bmp: Bitmap, i: Int) {
            val f = File(dir, "$base page ${i + 1}.${if (png) "png" else "jpg"}")
            FileOutputStream(f).buffered(1 shl 16).use {
                bmp.compress(if (png) Bitmap.CompressFormat.PNG else Bitmap.CompressFormat.JPEG, quality, it)
            }
            outs.add(f.path)
        }
        if (password.isNullOrEmpty()) {
            // The phone's own renderer: fastest, but it can't open locked files.
            try {
                ParcelFileDescriptor.open(File(path), ParcelFileDescriptor.MODE_READ_ONLY).use { fd ->
                    PdfRenderer(fd).use { r ->
                        for (i in only ?: (0 until r.pageCount).toList()) {
                            if (i < 0 || i >= r.pageCount) continue
                            r.openPage(i).use { p ->
                                val s = dpi / 72.0
                                val bmp = Bitmap.createBitmap((p.width * s).roundToInt(), (p.height * s).roundToInt(), Bitmap.Config.ARGB_8888)
                                bmp.eraseColor(Color.WHITE)
                                p.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_PRINT)
                                write(bmp, i); bmp.recycle()
                            }
                        }
                    }
                }
                return outs
            } catch (e: SecurityException) { /* locked: fall through to PdfBox */ } catch (e: java.io.IOException) { outs.clear() }
        }
        // Locked: PdfBox unlocks it, and Android's renderer draws an unlocked copy.
        open(path, password).use { doc ->
            PageImages(doc).use { pages ->
                for (i in only ?: (0 until pages.count).toList()) {
                    if (i < 0 || i >= pages.count) continue
                    val bmp = pages.render(i, dpi.toFloat())
                    write(bmp, i); bmp.recycle()
                }
            }
        }
        return outs
    }

    /** Watermark text, page numbers and signature images over pages (see the iOS twin). */
    fun stamp(a: Map<String, Any?>): String {
        @Suppress("UNCHECKED_CAST") val overlays = a["overlays"] as List<Map<String, Any?>>
        open(str(a, "path"), optStr(a, "password")).use { doc ->
            doc.isAllSecurityToBeRemoved = true
            val images = HashMap<String, PDImageXObject>()
            val total = doc.numberOfPages
            for ((i, page) in doc.pages.withIndex()) {
                val box = page.cropBox
                val w = box.width; val h = box.height; val llx = box.lowerLeftX; val lly = box.lowerLeftY
                val rot = ((page.rotation % 360) + 360) % 360
                val vw = if (rot % 180 == 0) w else h; val vh = if (rot % 180 == 0) h else w
                // Maps an upright, bottom-left-origin view of the page onto the page's own space.
                val m = when (rot) {
                    90 -> Matrix(0f, 1f, -1f, 0f, llx + w, lly)
                    180 -> Matrix(-1f, 0f, 0f, -1f, llx + w, lly + h)
                    270 -> Matrix(0f, -1f, 1f, 0f, llx, lly + h)
                    else -> Matrix(1f, 0f, 0f, 1f, llx, lly)
                }
                PDPageContentStream(doc, page, PDPageContentStream.AppendMode.APPEND, true, true).use { cs ->
                    cs.transform(m)
                    for (o in overlays) {
                        @Suppress("UNCHECKED_CAST") val pages = (o["pages"] as? List<Number>)?.map { it.toInt() }
                        if (pages != null && i !in pages) continue
                        drawOverlay(doc, cs, o, i, total, vw, vh, images)
                    }
                }
            }
            return save(doc, str(a, "out"))
        }
    }

    private fun drawOverlay(doc: PDDocument, cs: PDPageContentStream, o: Map<String, Any?>, page: Int, total: Int,
                            vw: Float, vh: Float, images: HashMap<String, PDImageXObject>) {
        val kind = (o["kind"] as? String) ?: "text"
        val cx = num(o, "x", 0.5).toFloat() * vw
        val cy = vh - num(o, "y", 0.5).toFloat() * vh
        val w = num(o, "w", 0.3).toFloat() * vw
        val angle = Math.toRadians(-num(o, "angle", 0.0))
        cs.saveGraphicsState()
        val gs = PDExtendedGraphicsState()
        gs.nonStrokingAlphaConstant = num(o, "opacity", 1.0).toFloat()
        cs.setGraphicsStateParameters(gs)
        cs.transform(Matrix(cos(angle).toFloat(), sin(angle).toFloat(), -sin(angle).toFloat(), cos(angle).toFloat(), cx, cy))
        val imagePath = o["imagePath"] as? String
        if (kind == "rect") {
            val h = num(o, "h", 0.03).toFloat() * vh
            val argb = (o["color"] as? Number)?.toLong() ?: 0xFFFFEB3B
            cs.setNonStrokingColor(((argb shr 16) and 0xFF).toInt(), ((argb shr 8) and 0xFF).toInt(), (argb and 0xFF).toInt())
            cs.addRect(-w / 2, -h / 2, w, h)
            cs.fill()
        } else if (kind == "image" && imagePath != null) {
            val img = images.getOrPut(imagePath) {
                val bmp = BitmapFactory.decodeFile(imagePath)
                LosslessFactory.createFromImage(doc, bmp).also { bmp.recycle() }
            }
            val given = num(o, "h", 0.0).toFloat()
            val ih = if (given > 0) given * vh else w * img.height / max(1, img.width)
            cs.drawImage(img, -w / 2, -ih / 2, w, ih)
        } else {
            var text = (o["text"] as? String) ?: ""
            if (kind == "pageNumber") {
                text = if (text.isEmpty()) "${page + 1}" else text.replace("{n}", "${page + 1}").replace("{total}", "$total")
            }
            val bold = (o["bold"] as? Boolean) ?: (kind == "text")
            val font = if (bold) PDType1Font.HELVETICA_BOLD else PDType1Font.HELVETICA
            text = text.filter { c -> try { font.encode(c.toString()); true } catch (e: Exception) { false } }
            val size = num(o, "size", 12.0).toFloat()
            val argb = (o["color"] as? Number)?.toLong() ?: 0xFF000000
            cs.setNonStrokingColor(((argb shr 16) and 0xFF).toInt(), ((argb shr 8) and 0xFF).toInt(), (argb and 0xFF).toInt())
            val tw = font.getStringWidth(text) / 1000f * size
            cs.beginText()
            cs.setFont(font, size)
            cs.newLineAtOffset(-tw / 2, -size * 0.35f)
            cs.showText(text)
            cs.endText()
        }
        cs.restoreGraphicsState()
    }
}
