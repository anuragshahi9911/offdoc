package com.slothtech.offdoc

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import java.io.File
import java.security.MessageDigest

/**
 * Folders the person links to OffDoc (Android's folder picker, no storage permission).
 * OffDoc keeps a lasting read grant for each folder and lists its documents live, without copying.
 * A file is copied only when it is opened (the document system lends bytes, not paths), into
 * a cache folder that is cleared after a day.
 */
class Folders(private val context: Context) {
    companion object {
        const val PICK = 7101
        private val DOCS = setOf(
            "pdf", "docx", "xlsx", "pptx", "csv", "txt", "md",
            "jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "tif", "tiff", "bmp",
        )
        private const val MAX_FILES = 3000
        private const val MAX_DEPTH = 4
    }

    fun pickIntent(): Intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
    }

    /** After the picker: keep the grant across restarts and describe the folder. */
    fun picked(resultCode: Int, data: Intent?): Map<String, Any?>? {
        val uri = data?.data ?: return null
        if (resultCode != Activity.RESULT_OK) return null
        context.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        val docId = DocumentsContract.getTreeDocumentId(uri)
        val name = displayName(DocumentsContract.buildDocumentUriUsingTree(uri, docId))
            ?: docId.substringAfterLast(':').substringAfterLast('/').ifBlank { "Folder" }
        return mapOf("ref" to uri.toString(), "name" to name)
    }

    fun unlink(ref: String) {
        try {
            context.contentResolver.releasePersistableUriPermission(Uri.parse(ref), Intent.FLAG_GRANT_READ_URI_PERMISSION)
        } catch (_: Exception) {}
    }

    /** Every document in the folder and its subfolders (a few levels deep), newest first. */
    fun list(ref: String): Map<String, Any?> {
        val tree = Uri.parse(ref)
        val granted = context.contentResolver.persistedUriPermissions.any { it.uri == tree && it.isReadPermission }
        if (!granted) return mapOf("files" to emptyList<Any>(), "lost" to true)
        val out = mutableListOf<Map<String, Any?>>()
        fun walk(docId: String, depth: Int, sub: String) {
            if (out.size >= MAX_FILES || depth > MAX_DEPTH) return
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, docId)
            val cols = arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_MIME_TYPE,
                DocumentsContract.Document.COLUMN_SIZE,
                DocumentsContract.Document.COLUMN_LAST_MODIFIED,
            )
            context.contentResolver.query(children, cols, null, null, null)?.use { c ->
                while (c.moveToNext() && out.size < MAX_FILES) {
                    val id = c.getString(0) ?: continue
                    val name = c.getString(1) ?: continue
                    if (name.startsWith(".")) continue
                    if (c.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR) {
                        walk(id, depth + 1, if (sub.isEmpty()) name else "$sub/$name")
                    } else if (name.substringAfterLast('.', "").lowercase() in DOCS) {
                        out.add(mapOf(
                            "id" to id, "name" to name, "folder" to sub,
                            "size" to (if (c.isNull(3)) 0L else c.getLong(3)),
                            "modified" to (if (c.isNull(4)) 0L else c.getLong(4)),
                        ))
                    }
                }
            }
        }
        walk(DocumentsContract.getTreeDocumentId(tree), 0, "")
        out.sortByDescending { it["modified"] as Long }
        return mapOf("files" to out, "lost" to false)
    }

    /** A readable path for one document: a cached copy, reused while the original is unchanged. */
    fun open(ref: String, id: String, name: String, size: Long, modified: Long): String {
        val doc = DocumentsContract.buildDocumentUriUsingTree(Uri.parse(ref), id)
        val key = MessageDigest.getInstance("SHA-1").digest("$doc|$size|$modified".toByteArray())
            .joinToString("") { "%02x".format(it) }.take(16)
        val dir = File(Opened.dir(context), key).apply { mkdirs() }
        val dest = File(dir, name.replace('/', '-'))
        if (!dest.exists() || dest.length() != size) {
            context.contentResolver.openInputStream(doc)?.use { input -> dest.outputStream().use { input.copyTo(it, 1 shl 16) } }
                ?: throw PdfJobs.JobError("unreadable", "OffDoc can't read this file any more. Link the folder again.")
        }
        return dest.absolutePath
    }

    private fun displayName(uri: Uri): String? = try {
        context.contentResolver.query(uri, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) c.getString(0) else null
        }
    } catch (_: Exception) { null }
}

/** Files opened only to read ("Open with OffDoc", linked folders): temporary, cleared after a day. */
object Opened {
    private const val DAY = 24L * 60 * 60 * 1000

    fun dir(context: Context): File = File(context.cacheDir, "opened").apply { mkdirs() }

    fun sweep(context: Context) {
        val cutoff = System.currentTimeMillis() - DAY
        dir(context).listFiles()?.forEach { if (it.lastModified() < cutoff) it.deleteRecursively() }
    }
}

/** Same bytes? Size first, then a streamed compare; used so the same shared file isn't kept twice. */
fun sameFile(a: File, b: File): Boolean {
    if (a.length() != b.length()) return false
    a.inputStream().use { x ->
        b.inputStream().use { y ->
            val bx = ByteArray(1 shl 16); val by = ByteArray(1 shl 16)
            while (true) {
                val n = fill(x, bx); val m = fill(y, by)
                if (n != m) return false
                if (n == 0) return true
                if (!bx.copyOf(n).contentEquals(by.copyOf(n))) return false
            }
        }
    }
}

/** Reads until [buf] is full or the stream ends; returns how many bytes were read. */
private fun fill(s: java.io.InputStream, buf: ByteArray): Int {
    var off = 0
    while (off < buf.size) {
        val r = s.read(buf, off, buf.size - off)
        if (r < 0) break
        off += r
    }
    return off
}
