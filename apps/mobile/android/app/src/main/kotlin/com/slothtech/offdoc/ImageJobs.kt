package com.slothtech.offdoc

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.media.ExifInterface
import android.os.Build
import java.io.File
import java.io.FileOutputStream
import kotlin.math.max
import kotlin.math.roundToInt

/** Images on Android: decodes at the size needed, applies orientation, drops metadata unless asked. */
object ImageJobs {
    private class Err(val code: String, msg: String) : Exception(msg)

    fun bounds(path: String): Pair<Int, Int> {
        val o = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, o)
        var w = o.outWidth; var h = o.outHeight
        if (w <= 0 || h <= 0) {
            if (Build.VERSION.SDK_INT >= 28) {
                var iw = 0; var ih = 0
                ImageDecoder.decodeBitmap(ImageDecoder.createSource(File(path))) { d, info, _ ->
                    iw = info.size.width; ih = info.size.height
                    d.setTargetSize(1, 1)
                }.recycle()
                return iw to ih // ImageDecoder already reports upright size
            }
            throw PdfJobs.JobError("unreadable", "This image can't be opened.")
        }
        val rot = rotation(path)
        if (rot == 90 || rot == 270) { val t = w; w = h; h = t }
        return w to h
    }

    private fun rotation(path: String): Int = try {
        when (ExifInterface(path).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
            ExifInterface.ORIENTATION_ROTATE_90, ExifInterface.ORIENTATION_TRANSPOSE -> 90
            ExifInterface.ORIENTATION_ROTATE_180 -> 180
            ExifInterface.ORIENTATION_ROTATE_270, ExifInterface.ORIENTATION_TRANSVERSE -> 270
            else -> 0
        }
    } catch (e: Exception) { 0 }

    fun info(a: Map<String, Any?>): Map<String, Any> {
        val path = a["path"] as String
        val (w, h) = bounds(path)
        @Suppress("DEPRECATION") val gps = try { ExifInterface(path).getLatLong(FloatArray(2)) } catch (e: Exception) { false }
        return mapOf("width" to w, "height" to h, "bytes" to File(path).length(), "hasLocation" to gps)
    }

    /** Decodes upright, no bigger than maxSide on its longer side. */
    fun decode(path: String, maxSide: Int?): Bitmap {
        val (w, h) = bounds(path)
        val side = max(w, h)
        val target = if (maxSide != null && maxSide in 1 until side) maxSide else side
        val scale = target.toFloat() / side
        val tw = (w * scale).roundToInt().coerceAtLeast(1); val th = (h * scale).roundToInt().coerceAtLeast(1)
        if (Build.VERSION.SDK_INT >= 28) {
            try {
                return ImageDecoder.decodeBitmap(ImageDecoder.createSource(File(path))) { d, _, _ ->
                    d.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                    d.setTargetSize(tw, th)
                }
            } catch (e: Exception) { /* fall back below */ }
        }
        val rot = rotation(path)
        val rawW = if (rot % 180 == 0) w else h
        val rawSide = max(rawW, if (rot % 180 == 0) h else w)
        var sample = 1
        while (rawSide / (sample * 2) >= target) sample *= 2
        val bmp = BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = sample })
            ?: throw PdfJobs.JobError("unreadable", "This image can't be opened.")
        val m = Matrix()
        if (rot != 0) m.postRotate(rot.toFloat())
        val s = target.toFloat() / max(bmp.width, bmp.height)
        if (s < 1f) m.postScale(s, s)
        if (m.isIdentity) return bmp
        return Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, m, true).also { if (it !== bmp) bmp.recycle() }
    }

    fun image(a: Map<String, Any?>): Map<String, Any> {
        val path = a["path"] as String; val out = a["out"] as String
        val format = a["format"] as? String ?: "jpg"
        val quality = (((a["quality"] as? Number)?.toDouble() ?: 0.85) * 100).roundToInt().coerceIn(1, 100)
        val keep = a["keepMetadata"] == true
        var bmp = decode(path, (a["maxSide"] as? Number)?.toInt())
        val rot = (a["rotate"] as? Number)?.toInt() ?: 0
        if (rot % 360 != 0) {
            val r = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, Matrix().apply { postRotate(rot.toFloat()) }, true)
            if (r !== bmp) bmp.recycle(); bmp = r
        }
        val ew = (a["width"] as? Number)?.toInt() ?: 0
        val eh = (a["height"] as? Number)?.toInt() ?: 0
        if (ew > 0 && eh > 0) {
            // Cover exactly ew x eh and trim the overflow evenly (centre crop).
            val out = Bitmap.createBitmap(ew, eh, Bitmap.Config.ARGB_8888)
            val sc = maxOf(ew.toFloat() / bmp.width, eh.toFloat() / bmp.height)
            val m = Matrix().apply { postScale(sc, sc); postTranslate((ew - bmp.width * sc) / 2, (eh - bmp.height * sc) / 2) }
            Canvas(out).drawBitmap(bmp, m, android.graphics.Paint(android.graphics.Paint.FILTER_BITMAP_FLAG or android.graphics.Paint.ANTI_ALIAS_FLAG))
            bmp.recycle(); bmp = out
        }
        if (format == "jpg" && bmp.hasAlpha()) {
            val flat = Bitmap.createBitmap(bmp.width, bmp.height, Bitmap.Config.ARGB_8888)
            Canvas(flat).apply { drawColor(Color.WHITE); drawBitmap(bmp, 0f, 0f, null) }
            bmp.recycle(); bmp = flat
        }
        val fmt = when (format) {
            "png" -> Bitmap.CompressFormat.PNG
            "webp" -> if (Build.VERSION.SDK_INT >= 30) Bitmap.CompressFormat.WEBP_LOSSY else @Suppress("DEPRECATION") Bitmap.CompressFormat.WEBP
            "heic" -> throw PdfJobs.JobError("unsupported", "HEIC can't be saved on Android. Pick JPG or WEBP.")
            else -> Bitmap.CompressFormat.JPEG
        }
        File(out).delete()
        FileOutputStream(out).buffered(1 shl 16).use { bmp.compress(fmt, quality, it) }
        val w = bmp.width; val h = bmp.height
        bmp.recycle()
        if (keep && format == "jpg") copyExif(path, out)
        (a["dpi"] as? Number)?.toInt()?.let { if (it > 0 && format == "jpg") setDpi(out, it) }
        return mapOf("out" to out, "width" to w, "height" to h, "bytes" to File(out).length())
    }

    private fun setDpi(path: String, dpi: Int) = try {
        val e = ExifInterface(path)
        e.setAttribute(ExifInterface.TAG_X_RESOLUTION, "$dpi/1")
        e.setAttribute(ExifInterface.TAG_Y_RESOLUTION, "$dpi/1")
        e.setAttribute(ExifInterface.TAG_RESOLUTION_UNIT, "2")
        e.saveAttributes()
    } catch (e: Exception) { }

    /** Writes a bitmap with format, quality and DPI from the call's arguments. */
    fun save(bitmap: Bitmap, a: Map<String, Any?>): Map<String, Any> {
        var bmp = bitmap
        val out = a["out"] as String
        val format = a["format"] as? String ?: "jpg"
        val quality = (((a["quality"] as? Number)?.toDouble() ?: 0.9) * 100).roundToInt().coerceIn(1, 100)
        if (format == "jpg" && bmp.hasAlpha()) {
            val flat = Bitmap.createBitmap(bmp.width, bmp.height, Bitmap.Config.ARGB_8888)
            Canvas(flat).apply { drawColor(Color.WHITE); drawBitmap(bmp, 0f, 0f, null) }
            bmp = flat
        }
        val fmt = when (format) {
            "png" -> Bitmap.CompressFormat.PNG
            "webp" -> if (Build.VERSION.SDK_INT >= 30) Bitmap.CompressFormat.WEBP_LOSSY else @Suppress("DEPRECATION") Bitmap.CompressFormat.WEBP
            else -> Bitmap.CompressFormat.JPEG
        }
        File(out).delete()
        FileOutputStream(out).buffered(1 shl 16).use { bmp.compress(fmt, quality, it) }
        (a["dpi"] as? Number)?.toInt()?.let { if (it > 0 && format == "jpg") setDpi(out, it) }
        return mapOf("out" to out, "width" to bmp.width, "height" to bmp.height, "bytes" to File(out).length())
    }

    /** Raw RGBA pixels (premultiplied, written by Flutter to a file) to an image file. */
    fun encodeRgba(a: Map<String, Any?>): Map<String, Any> {
        val w = (a["width"] as Number).toInt(); val h = (a["height"] as Number).toInt()
        val bytes = File(a["raw"] as String).readBytes()
        val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        bmp.copyPixelsFromBuffer(java.nio.ByteBuffer.wrap(bytes))
        return save(bmp, a).also { bmp.recycle() }
    }

    fun meta(a: Map<String, Any?>): Map<String, String> {
        val path = a["path"] as String
        val (w, h) = bounds(path)
        val m = linkedMapOf("Width" to "$w", "Height" to "$h")
        try {
            val e = ExifInterface(path)
            fun put(k: String, tag: String, suffix: String = "") { e.getAttribute(tag)?.takeIf { it.isNotBlank() }?.let { m[k] = it + suffix } }
            put("Taken", ExifInterface.TAG_DATETIME_ORIGINAL); put("Camera make", ExifInterface.TAG_MAKE); put("Camera model", ExifInterface.TAG_MODEL)
            put("Lens", "LensModel"); put("Aperture", ExifInterface.TAG_F_NUMBER); put("Exposure", ExifInterface.TAG_EXPOSURE_TIME, " s")
            put("ISO", ExifInterface.TAG_ISO_SPEED_RATINGS); put("Focal length", ExifInterface.TAG_FOCAL_LENGTH); put("Software", ExifInterface.TAG_SOFTWARE)
            put("DPI", ExifInterface.TAG_X_RESOLUTION); put("Orientation", ExifInterface.TAG_ORIENTATION)
            val ll = FloatArray(2)
            @Suppress("DEPRECATION") if (e.getLatLong(ll)) m["Location"] = String.format(java.util.Locale.US, "%.5f, %.5f", ll[0], ll[1])
            put("Altitude", ExifInterface.TAG_GPS_ALTITUDE)
        } catch (ex: Exception) { }
        return m
    }

    /** Cuts out the main subject with ML Kit subject segmentation (on device). */
    fun removeBackground(context: android.content.Context, a: Map<String, Any?>): Map<String, Any> {
        val bmp = decode(a["path"] as String, (a["maxSide"] as? Number)?.toInt() ?: 2500)
        val seg = com.google.mlkit.vision.segmentation.subject.SubjectSegmentation.getClient(
            com.google.mlkit.vision.segmentation.subject.SubjectSegmenterOptions.Builder().enableForegroundBitmap().build())
        try {
            val res = try {
                com.google.android.gms.tasks.Tasks.await(seg.process(com.google.mlkit.vision.common.InputImage.fromBitmap(bmp, 0)))
            } catch (e: Exception) {
                throw PdfJobs.JobError("unavailable", "The cut-out model is still being set up by Google Play services. Try again in a minute.")
            }
            var fg = res.foregroundBitmap ?: throw PdfJobs.JobError("nothing", "No clear subject found in this photo.")
            if (a["crop"] == true) {
                var x0 = fg.width; var y0 = fg.height; var x1 = 0; var y1 = 0
                val row = IntArray(fg.width)
                for (y in 0 until fg.height) {
                    fg.getPixels(row, 0, fg.width, 0, y, fg.width, 1)
                    for (x in row.indices) if ((row[x] ushr 24) > 8) { if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y }
                }
                if (x1 > x0 && y1 > y0) fg = Bitmap.createBitmap(fg, x0, y0, x1 - x0 + 1, y1 - y0 + 1)
            }
            return save(fg, a + ("format" to "png"))
        } finally { seg.close(); bmp.recycle() }
    }

    fun barcodes(context: android.content.Context, a: Map<String, Any?>): List<Map<String, String>> {
        val scanner = com.google.mlkit.vision.barcode.BarcodeScanning.getClient()
        try {
            val img = com.google.mlkit.vision.common.InputImage.fromFilePath(context, android.net.Uri.fromFile(File(a["path"] as String)))
            return com.google.android.gms.tasks.Tasks.await(scanner.process(img)).mapNotNull { b ->
                b.rawValue?.let { mapOf("value" to it, "type" to if (b.format == com.google.mlkit.vision.barcode.common.Barcode.FORMAT_QR_CODE) "QR" else "Barcode") }
            }
        } finally { scanner.close() }
    }

    private fun copyExif(from: String, to: String) = try {
        val src = ExifInterface(from); val dst = ExifInterface(to)
        val tags = listOf(ExifInterface.TAG_DATETIME, ExifInterface.TAG_DATETIME_ORIGINAL, ExifInterface.TAG_MAKE,
            ExifInterface.TAG_MODEL, ExifInterface.TAG_GPS_LATITUDE, ExifInterface.TAG_GPS_LATITUDE_REF,
            ExifInterface.TAG_GPS_LONGITUDE, ExifInterface.TAG_GPS_LONGITUDE_REF, ExifInterface.TAG_GPS_ALTITUDE,
            ExifInterface.TAG_GPS_ALTITUDE_REF, ExifInterface.TAG_F_NUMBER, ExifInterface.TAG_EXPOSURE_TIME,
            ExifInterface.TAG_ISO_SPEED_RATINGS, ExifInterface.TAG_FOCAL_LENGTH)
        for (t in tags) src.getAttribute(t)?.let { dst.setAttribute(t, it) }
        dst.saveAttributes()
    } catch (e: Exception) { }
}
