package com.slothtech.offdoc

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import java.io.File
import java.io.FileOutputStream
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * OffDoc's own document scanner pieces, all on the phone (no Google Play services):
 * find the sheet of paper in a photo, then straighten and clean it.
 */
object PageScan {
    /**
     * Corners of the page as fractions of the photo: [tlX, tlY, trX, trY, brX, brY, blX, blY].
     * Paper is brighter than what it lies on: threshold a small grey copy (Otsu), keep the largest
     * bright region, and take its extreme points along the two diagonals. Falls back to a frame
     * just inside the photo when no clear page stands out.
     */
    fun detect(a: Map<String, Any?>): List<Double> {
        val bmp = ImageJobs.decode(a["path"] as String, 480)
        val w = bmp.width; val h = bmp.height
        val px = IntArray(w * h); bmp.getPixels(px, 0, w, 0, 0, w, h); bmp.recycle()
        val gray = IntArray(w * h) { i -> val c = px[i]; ((c shr 16 and 255) * 77 + (c shr 8 and 255) * 150 + (c and 255) * 29) shr 8 }
        val blurred = boxBlur(boxBlur(gray, w, h), w, h)
        val t = otsu(blurred)
        val on = BooleanArray(w * h) { blurred[it] > t }

        // Largest bright region (4-connected), scanned with an explicit stack.
        val seen = BooleanArray(w * h)
        var best: IntArray? = null; var bestN = 0
        val stack = IntArray(w * h)
        val region = IntArray(w * h)
        for (start in 0 until w * h) {
            if (!on[start] || seen[start]) continue
            var sp = 0; var n = 0
            stack[sp++] = start; seen[start] = true
            while (sp > 0) {
                val i = stack[--sp]; region[n++] = i
                val x = i % w; val y = i / w
                if (x > 0 && on[i - 1] && !seen[i - 1]) { seen[i - 1] = true; stack[sp++] = i - 1 }
                if (x < w - 1 && on[i + 1] && !seen[i + 1]) { seen[i + 1] = true; stack[sp++] = i + 1 }
                if (y > 0 && on[i - w] && !seen[i - w]) { seen[i - w] = true; stack[sp++] = i - w }
                if (y < h - 1 && on[i + w] && !seen[i + w]) { seen[i + w] = true; stack[sp++] = i + w }
            }
            if (n > bestN) { bestN = n; best = region.copyOf(n) }
        }
        val fallback = listOf(.06, .06, .94, .06, .94, .94, .06, .94)
        val area = bestN.toDouble() / (w * h)
        if (best == null || area < .12 || area > .97) return fallback

        var tl = 0; var tr = 0; var br = 0; var bl = 0
        var tlV = Int.MAX_VALUE; var brV = Int.MIN_VALUE; var trV = Int.MIN_VALUE; var blV = Int.MAX_VALUE
        for (i in best) {
            val x = i % w; val y = i / w
            if (x + y < tlV) { tlV = x + y; tl = i }
            if (x + y > brV) { brV = x + y; br = i }
            if (x - y > trV) { trV = x - y; tr = i }
            if (x - y < blV) { blV = x - y; bl = i }
        }
        fun fx(i: Int) = (i % w + .5) / w
        fun fy(i: Int) = (i / w + .5) / h
        val quad = listOf(fx(tl), fy(tl), fx(tr), fy(tr), fx(br), fy(br), fx(bl), fy(bl))
        // A sliver or a twisted shape is not a page.
        val top = hypot(quad[2] - quad[0], quad[3] - quad[1]); val left = hypot(quad[6] - quad[0], quad[7] - quad[1])
        return if (top < .2 || left < .2) fallback else quad
    }

    /**
     * Straightens the page inside [corners] (fractions, as from detect) and cleans it:
     * "color" keeps colour with a little lift, "gray" is greyscale, "clean" makes paper white and ink dark.
     */
    fun warp(a: Map<String, Any?>): Map<String, Any> {
        val src = ImageJobs.decode(a["path"] as String, (a["maxSide"] as? Number)?.toInt() ?: 3000)
        @Suppress("UNCHECKED_CAST")
        val c = (a["corners"] as List<Number>).map { it.toDouble() }
        val sw = src.width.toFloat(); val sh = src.height.toFloat()
        val pts = FloatArray(8) { i -> (c[i] * if (i % 2 == 0) sw else sh).toFloat() }
        val outW = max(hypot(pts[2] - pts[0], pts[3] - pts[1]), hypot(pts[4] - pts[6], pts[5] - pts[7])).roundToInt().coerceAtLeast(8)
        val outH = max(hypot(pts[6] - pts[0], pts[7] - pts[1]), hypot(pts[4] - pts[2], pts[5] - pts[3])).roundToInt().coerceAtLeast(8)
        val m = Matrix()
        m.setPolyToPoly(pts, 0, floatArrayOf(0f, 0f, outW.toFloat(), 0f, outW.toFloat(), outH.toFloat(), 0f, outH.toFloat()), 0, 4)
        val out = Bitmap.createBitmap(outW, outH, Bitmap.Config.ARGB_8888)
        Canvas(out).apply {
            drawColor(android.graphics.Color.WHITE)
            drawBitmap(src, m, Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG))
        }
        src.recycle()
        enhance(out, a["mode"] as? String ?: "clean")
        val dest = File(a["out"] as String)
        FileOutputStream(dest).use { out.compress(Bitmap.CompressFormat.JPEG, 90, it) }
        val r = mapOf("out" to dest.absolutePath, "width" to outW, "height" to outH)
        out.recycle()
        return r
    }

    /** Levels from the page's own histogram: paper goes white, ink goes dark. */
    private fun enhance(b: Bitmap, mode: String) {
        val w = b.width; val h = b.height
        val px = IntArray(w * h); b.getPixels(px, 0, w, 0, 0, w, h)
        val hist = IntArray(256)
        for (c in px) hist[((c shr 16 and 255) * 77 + (c shr 8 and 255) * 150 + (c and 255) * 29) shr 8]++
        fun pct(p: Double): Int { var acc = 0L; val target = (px.size * p).toLong(); for (i in 0..255) { acc += hist[i]; if (acc >= target) return i }; return 255 }
        val (lo, hi) = when (mode) {
            "color" -> pct(.01) to pct(.99)
            "gray" -> pct(.02) to pct(.97)
            else -> (pct(.05) * .7).toInt() to max(pct(.55) + 10, pct(.85)).coerceAtMost(250)
        }
        val span = max(1, hi - lo).toFloat()
        val lut = IntArray(256) { v -> (((v - lo) / span) * 255f).roundToInt().coerceIn(0, 255) }
        for (i in px.indices) {
            val c = px[i]
            val r = c shr 16 and 255; val g = c shr 8 and 255; val bl = c and 255
            px[i] = if (mode == "color") {
                (0xFF shl 24) or (lut[r] shl 16) or (lut[g] shl 8) or lut[bl]
            } else {
                var y = lut[(r * 77 + g * 150 + bl * 29) shr 8]
                if (mode == "clean") y = if (y > 200) 255 else min(255, (y * y) / 200)
                (0xFF shl 24) or (y shl 16) or (y shl 8) or y
            }
        }
        b.setPixels(px, 0, w, 0, 0, w, h)
    }

    private fun boxBlur(s: IntArray, w: Int, h: Int): IntArray {
        val o = IntArray(s.size)
        for (y in 0 until h) for (x in 0 until w) {
            var sum = 0; var n = 0
            for (dy in -2..2) { val yy = y + dy; if (yy < 0 || yy >= h) continue
                for (dx in -2..2) { val xx = x + dx; if (xx < 0 || xx >= w) continue; sum += s[yy * w + xx]; n++ } }
            o[y * w + x] = sum / n
        }
        return o
    }

    private fun otsu(g: IntArray): Int {
        val hist = IntArray(256); for (v in g) hist[v]++
        val total = g.size; var sum = 0.0; for (i in 0..255) sum += i * hist[i].toDouble()
        var sumB = 0.0; var wB = 0; var best = 0.0; var t = 127
        for (i in 0..255) {
            wB += hist[i]; if (wB == 0) continue
            val wF = total - wB; if (wF == 0) break
            sumB += i * hist[i].toDouble()
            val mB = sumB / wB; val mF = (sum - sumB) / wF
            val between = wB.toDouble() * wF * (mB - mF) * (mB - mF)
            if (between > best) { best = between; t = i }
        }
        return t
    }
}
