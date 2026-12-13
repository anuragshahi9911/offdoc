package com.slothtech.offdoc

import android.content.Context
import android.net.Uri
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import java.io.File

/** Reads printed text with ML Kit's bundled models: no download, no network. */
object Ocr {
    fun read(context: Context, a: Map<String, Any?>): String {
        @Suppress("UNCHECKED_CAST") val paths = (a["paths"] as? List<String>) ?: emptyList()
        val client = if (a["script"] == "devanagari") TextRecognition.getClient(DevanagariTextRecognizerOptions.Builder().build())
        else TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
        try {
            return paths.joinToString("\n\n") { path ->
                val image = InputImage.fromFilePath(context, Uri.fromFile(File(path)))
                Tasks.await(client.process(image)).text
            }
        } finally { client.close() }
    }
}
