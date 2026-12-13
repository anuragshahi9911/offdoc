package com.slothtech.offdoc

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/** "offdoc/native": PDF jobs and the share-sheet inbox. Work runs off the main thread. */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private val pool = Executors.newFixedThreadPool(maxOf(2, Runtime.getRuntime().availableProcessors() - 1))
    private val main = Handler(Looper.getMainLooper())
    private val folders by lazy { Folders(this) }
    private var pickResult: MethodChannel.Result? = null
    private val pending = mutableListOf<String>()
    @Volatile private var pendingView = true
    private val pdf by lazy { PdfJobs(applicationContext) }
    private val more by lazy { MorePdfJobs(applicationContext, pdf) }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "offdoc/native")
        channel = ch
        ch.setMethodCallHandler { call, result ->
            if (call.method == "pickFolder") {
                if (pickResult != null) { result.error("busy", "A folder picker is already open.", null); return@setMethodCallHandler }
                pickResult = result
                @Suppress("DEPRECATION")
                startActivityForResult(folders.pickIntent(), Folders.PICK)
                return@setMethodCallHandler
            }
            if (call.method == "takeInbox") {
                // "view": every file came from "Open with" (show it); otherwise it was shared (offer tools).
                val out = synchronized(pending) {
                    mapOf("files" to pending.toList(), "view" to pendingView).also { pending.clear(); pendingView = true }
                }
                result.success(out)
                return@setMethodCallHandler
            }
            @Suppress("UNCHECKED_CAST")
            val a = (call.arguments as? Map<String, Any?>) ?: emptyMap()
            pool.execute {
                try {
                    val reply: Any? = when (call.method) {
                        "detectPage" -> PageScan.detect(a)
                        "warpPage" -> PageScan.warp(a)
                        "listFolder" -> folders.list(a["ref"] as String)
                        "openLinked" -> folders.open(
                            a["ref"] as String, a["id"] as String, a["name"] as String,
                            (a["size"] as Number).toLong(), (a["modified"] as Number).toLong(),
                        )
                        "unlinkFolder" -> { folders.unlink(a["ref"] as String); null }
                        "info" -> pdf.info(a)
                        "merge" -> pdf.merge(a)
                        "organize" -> pdf.organize(a)
                        "split" -> pdf.split(a)
                        "unlock" -> pdf.unlock(a)
                        "protect" -> pdf.protect(a)
                        "compress" -> pdf.compress(a)
                        "text" -> pdf.text(a)
                        "toImages" -> pdf.toImages(a)
                        "stamp" -> pdf.stamp(a)
                        "richToPdf" -> RichPdf.render(a, resources)
                        "imageInfo" -> ImageJobs.info(a)
                        "image" -> ImageJobs.image(a)
                        "ocr" -> Ocr.read(applicationContext, a)
                        "crop" -> more.crop(a)
                        "ocrPdf" -> more.ocrPdf(a)
                        "formFields" -> more.formFields(a)
                        "fillForm" -> more.fillForm(a)
                        "flatten" -> more.flatten(a)
                        "redact" -> more.redact(a)
                        "extractImages" -> more.extractImages(a)
                        "repair" -> more.repair(a)
                        "metadata" -> more.metadata(a)
                        "setMetadata" -> more.setMetadata(a)
                        "encodeRgba" -> ImageJobs.encodeRgba(a)
                        "imageMeta" -> ImageJobs.meta(a)
                        "removeBackground" -> ImageJobs.removeBackground(applicationContext, a)
                        "barcodes" -> ImageJobs.barcodes(applicationContext, a)
                        else -> { main.post { result.notImplemented() }; return@execute }
                    }
                    main.post { result.success(reply) }
                } catch (e: PdfJobs.JobError) {
                    main.post { result.error(e.code, e.message, null) }
                } catch (e: Throwable) {
                    main.post { result.error("failed", e.message ?: e.javaClass.simpleName, null) }
                }
            }
        }
    }

    @Deprecated("Uses the platform activity result for the folder picker")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != Folders.PICK) return
        val r = pickResult ?: return
        pickResult = null
        try { r.success(folders.picked(resultCode, data)) } catch (e: Exception) { r.error("failed", e.message, null) }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) receive(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        receive(intent)
    }

    /** Files from the share sheet ("Send to OffDoc") or "Open with OffDoc". */
    private fun receive(intent: Intent?) {
        intent ?: return
        val uris = mutableListOf<Uri>()
        var text: String? = null
        when (intent.action) {
            Intent.ACTION_SEND -> {
                stream(intent)?.let { uris.add(it) }
                if (uris.isEmpty()) text = intent.getStringExtra(Intent.EXTRA_TEXT)
            }
            Intent.ACTION_SEND_MULTIPLE -> uris.addAll(streams(intent))
            Intent.ACTION_VIEW, Intent.ACTION_EDIT -> intent.data?.let { uris.add(it) }
            else -> return
        }
        val isView = intent.action == Intent.ACTION_VIEW || intent.action == Intent.ACTION_EDIT
        // Don't take the same intent twice (e.g. after rotation).
        intent.action = "offdoc.handled"
        if (uris.isEmpty() && text.isNullOrBlank()) return
        val sharedText = text
        val viewing = isView && uris.size == 1 && text == null
        pool.execute {
            // Opened to read: a temporary copy (Android lends the file only briefly), cleared after a day.
            // Shared in: kept in the Inbox, and an identical file already there is reused, not duplicated.
            val inbox = File(filesDir, "Inbox").apply { mkdirs() }
            if (viewing) Opened.sweep(this)
            val dir = if (viewing) File(Opened.dir(this), "v${System.currentTimeMillis()}").apply { mkdirs() } else inbox
            val saved = mutableListOf<String>()
            for (u in uris) copyIn(u, dir)?.let { saved.add(if (viewing) it else dedupe(File(it), inbox)) }
            if (!sharedText.isNullOrBlank()) {
                val f = unique(dir, "Shared text.txt")
                f.writeText(sharedText)
                saved.add(f.absolutePath)
            }
            if (saved.isNotEmpty()) {
                synchronized(pending) {
                    pending.addAll(saved)
                    if (!viewing) pendingView = false
                }
                main.post { channel?.invokeMethod("inboxChanged", null) }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun stream(i: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 33) i.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else i.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri

    @Suppress("DEPRECATION")
    private fun streams(i: Intent): List<Uri> =
        (if (Build.VERSION.SDK_INT >= 33) i.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else i.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)) ?: emptyList()

    private fun copyIn(uri: Uri, dir: File): String? = try {
        var name: String? = null
        if (uri.scheme == "content") {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) name = c.getString(0)
            }
        }
        var n = name
        if (n.isNullOrBlank()) n = uri.lastPathSegment?.substringAfterLast('/') ?: "File"
        if (!n.contains('.')) {
            val ext = android.webkit.MimeTypeMap.getSingleton()
                .getExtensionFromMimeType(contentResolver.getType(uri) ?: "")
            if (ext != null) n = "$n.$ext"
        }
        val dest = unique(dir, n.replace('/', '-'))
        contentResolver.openInputStream(uri)?.use { input -> dest.outputStream().use { input.copyTo(it, 1 shl 16) } }
        dest.absolutePath
    } catch (e: Exception) { null }

    /** If the Inbox already holds the same bytes, drop the new copy and use the one already there. */
    private fun dedupe(f: File, inbox: File): String {
        val twin = inbox.listFiles()?.firstOrNull { it != f && it.isFile && it.length() == f.length() && sameFile(it, f) }
        if (twin != null) { f.delete(); return twin.absolutePath }
        return f.absolutePath
    }

    private fun unique(dir: File, name: String): File {
        var f = File(dir, name)
        val base = name.substringBeforeLast('.', name)
        val ext = if (name.contains('.')) "." + name.substringAfterLast('.') else ""
        var n = 2
        while (f.exists()) { f = File(dir, "$base $n$ext"); n++ }
        return f
    }
}
