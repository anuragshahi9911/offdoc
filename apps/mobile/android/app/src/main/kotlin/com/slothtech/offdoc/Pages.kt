package com.slothtech.offdoc

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import com.tom_roush.pdfbox.cos.COSArray
import com.tom_roush.pdfbox.cos.COSName
import com.tom_roush.pdfbox.cos.COSStream
import com.tom_roush.pdfbox.cos.COSString
import com.tom_roush.pdfbox.cos.COSNumber
import com.tom_roush.pdfbox.pdmodel.PDDocument
import java.io.Closeable
import java.io.File
import kotlin.math.roundToInt

/**
 * Pages of an open PDF as pictures, drawn by Android's own PDF renderer.
 *
 * PdfBox-Android's renderer doesn't support ICC colour profiles (used by many PDFs from Word, Google Docs
 * and others): it paints such pages black. Android's renderer draws them correctly. It can't open a locked
 * file, so the document (already unlocked by PdfBox) is saved to a temporary copy first.
 */
class PageImages(doc: PDDocument) : Closeable {
    private val temp: File = File.createTempFile("offdoc-pages", ".pdf")
    private val fd: ParcelFileDescriptor
    private val renderer: PdfRenderer

    init {
        doc.isAllSecurityToBeRemoved = true
        doc.save(temp)
        fd = ParcelFileDescriptor.open(temp, ParcelFileDescriptor.MODE_READ_ONLY)
        renderer = PdfRenderer(fd)
    }

    val count get() = renderer.pageCount

    /** Page [i] at [dpi], on white, as it appears (rotation applied). */
    fun render(i: Int, dpi: Float): Bitmap = renderer.openPage(i).use { p ->
        val s = dpi / 72f
        val bmp = Bitmap.createBitmap((p.width * s).roundToInt(), (p.height * s).roundToInt(), Bitmap.Config.ARGB_8888)
        bmp.eraseColor(Color.WHITE)
        p.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_PRINT)
        bmp
    }

    override fun close() {
        renderer.close()
        fd.close()
        temp.delete()
    }
}

/**
 * Pictures inside a PDF as bitmaps, with the right colours.
 *
 * PdfBox-Android reads ICC-profiled pictures as if they were RGB (a grey one comes out as stripes) and has no
 * CMYK support. This reads the common cases itself: 8-bit grey, RGB or CMYK pixels, plain or ICC-profiled,
 * with the soft mask as transparency. It returns null for anything else, and the caller decides.
 */
object Pictures {
    /** Colour channels of the picture's colour space (1, 3 or 4) when it is grey, RGB or CMYK, plain or ICC; else null. */
    fun colours(img: com.tom_roush.pdfbox.pdmodel.graphics.image.PDImageXObject): Int? =
        when (val cs = img.cosObject.getDictionaryObject(com.tom_roush.pdfbox.cos.COSName.COLORSPACE)) {
            is com.tom_roush.pdfbox.cos.COSName -> when (cs.name) { "DeviceGray" -> 1; "DeviceRGB" -> 3; "DeviceCMYK" -> 4; else -> null }
            is com.tom_roush.pdfbox.cos.COSArray -> {
                if ((cs.getObject(0) as? com.tom_roush.pdfbox.cos.COSName)?.name != "ICCBased") null
                else ((cs.getObject(1) as? com.tom_roush.pdfbox.cos.COSStream)?.getInt(com.tom_roush.pdfbox.cos.COSName.N, -1) ?: -1)
                    .takeIf { it == 1 || it == 3 || it == 4 }
            }
            else -> null
        }

    /** A palette picture's colours as RGB triples, or null when it isn't one we can read. */
    private fun palette(img: com.tom_roush.pdfbox.pdmodel.graphics.image.PDImageXObject): IntArray? {
        val cs = img.cosObject.getDictionaryObject(COSName.COLORSPACE) as? COSArray ?: return null
        if ((cs.getObject(0) as? COSName)?.name != "Indexed" || cs.size() < 4) return null
        val base = when (val b = cs.getObject(1)) {
            is COSName -> when (b.name) { "DeviceGray" -> 1; "DeviceRGB" -> 3; "DeviceCMYK" -> 4; else -> return null }
            is COSArray -> if ((b.getObject(0) as? COSName)?.name == "ICCBased")
                ((b.getObject(1) as? COSStream)?.getInt(COSName.N, -1) ?: -1).takeIf { it == 1 || it == 3 || it == 4 } ?: return null else return null
            else -> return null
        }
        val hival = (cs.getObject(2) as? COSNumber)?.intValue() ?: return null
        val table = when (val t = cs.getObject(3)) {
            is COSString -> t.bytes
            is COSStream -> t.createInputStream().use { it.readBytes() }
            else -> return null
        }
        return IntArray(hival + 1) { i ->
            val o = i * base
            if (o + base > table.size) 0 else rgb(table, o, base)
        }
    }

    private fun rgb(b: ByteArray, o: Int, n: Int): Int {
        fun v(i: Int) = b[o + i].toInt() and 255
        return when (n) {
            1 -> (v(0) shl 16) or (v(0) shl 8) or v(0)
            3 -> (v(0) shl 16) or (v(1) shl 8) or v(2)
            else -> {
                val k = 255 - v(3)
                (((255 - v(0)) * k / 255) shl 16) or (((255 - v(1)) * k / 255) shl 8) or ((255 - v(2)) * k / 255)
            }
        }
    }

    private fun filters(img: com.tom_roush.pdfbox.pdmodel.graphics.image.PDImageXObject): List<String?> = when (val f = img.cosObject.filters) {
        null -> emptyList()
        is com.tom_roush.pdfbox.cos.COSName -> listOf(f.name)
        is com.tom_roush.pdfbox.cos.COSArray -> (0 until f.size()).map { (f.getObject(it) as? com.tom_roush.pdfbox.cos.COSName)?.name }
        else -> listOf(null)
    }

    /** Channels when this reader can decode the raw pixels itself, else null. */
    private fun channels(img: com.tom_roush.pdfbox.pdmodel.graphics.image.PDImageXObject): Int? {
        if (img.isStencil) return null
        if (img.cosObject.getDictionaryObject(COSName.DECODE) != null) return null
        if (filters(img).any { it != "FlateDecode" && it != "LZWDecode" }) return null
        if (palette(img) != null) return if (img.bitsPerComponent in listOf(1, 2, 4, 8)) 1 else null
        return if (img.bitsPerComponent == 8) colours(img) else null
    }

    /** The picture with the right colours: read here, or by PdfBox where it reads it right, else null. */
    fun bitmap(img: com.tom_roush.pdfbox.pdmodel.graphics.image.PDImageXObject): Bitmap? {
        read(img)?.let { return it }
        val jpeg = filters(img).let { it.size == 1 && it[0] == "DCTDecode" }
        val n = colours(img)
        val safe = pdfBoxReadsRight(img) || (jpeg && (n == 1 || n == 3))
        return if (safe) img.image else null
    }

    private fun read(img: com.tom_roush.pdfbox.pdmodel.graphics.image.PDImageXObject): Bitmap? {
        val n = channels(img) ?: return null
        val w = img.width; val h = img.height
        val pal = palette(img)
        val bpc = img.bitsPerComponent
        val row = if (pal != null) (w * bpc + 7) / 8 else w * n
        val raw = img.cosObject.createInputStream().use { it.readBytes() }
        if (raw.size < row * h) return null
        val alpha = img.softMask?.takeIf { it.bitsPerComponent == 8 && colours(it) == 1 && it.width == w && it.height == h }
            ?.cosObject?.createInputStream()?.use { it.readBytes() }?.takeIf { it.size >= w * h }
        val px = IntArray(w * h)
        for (y in 0 until h) for (x in 0 until w) {
            val i = y * w + x
            val c = if (pal != null) {
                val bit = x * bpc
                val idx = ((raw[y * row + bit / 8].toInt() and 255) shr (8 - bpc - bit % 8)) and ((1 shl bpc) - 1)
                if (idx < pal.size) pal[idx] else 0
            } else rgb(raw, y * row + x * n, n)
            val a = alpha?.let { it[i].toInt() and 255 } ?: 255
            px[i] = (a shl 24) or c
        }
        return Bitmap.createBitmap(px, w, h, Bitmap.Config.ARGB_8888)
    }

    /** Whether PdfBox's own reader gets this picture's colours right (plain grey or RGB). */
    private fun pdfBoxReadsRight(img: com.tom_roush.pdfbox.pdmodel.graphics.image.PDImageXObject): Boolean {
        val cs = img.cosObject.getDictionaryObject(COSName.COLORSPACE)
        return cs is COSName && (cs.name == "DeviceGray" || cs.name == "DeviceRGB")
    }
}
