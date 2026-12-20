package com.esd.sis

import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.File

class DownloadsSaver(private val context: Context) {
    // Blocking file I/O: call off the main thread. True when the copy is complete.
    fun save(path: String, name: String): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return false

        val src = File(path).canonicalFile
        if (!src.isFile) return false
        val srcPath = src.canonicalPath
        val adminPrefix = File(context.filesDir, "admin_files").canonicalPath + File.separator
        if (!srcPath.startsWith(adminPrefix)) return false

        val clean = name.substringAfterLast('/').substringAfterLast('\\').trim()
        if (clean.isEmpty() || clean.length > 200) return false
        if (clean == "." || clean == ".." || clean.any { it.isISOControl() }) return false

        val ext = if (clean.contains('.')) clean.substringAfterLast('.').lowercase() else ""
        val mime = if (ext == "md") {
            "text/markdown"
        } else {
            android.webkit.MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)
                ?: "application/octet-stream"
        }

        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, clean)
            put(MediaStore.Downloads.MIME_TYPE, mime)
            put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
            put(MediaStore.Downloads.IS_PENDING, 1)
        }

        var uri: android.net.Uri? = null
        return try {
            val inserted = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: return false
            uri = inserted
            val out = resolver.openOutputStream(inserted)
                ?: throw java.io.IOException("no output stream")
            out.use { o -> src.inputStream().use { input -> input.copyTo(o) } }
            val done = ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }
            if (resolver.update(inserted, done, null, null) < 1) {
                throw java.io.IOException("not un-pended")
            }
            true
        } catch (e: Exception) {
            uri?.let { u ->
                try {
                    resolver.delete(u, null, null)
                } catch (ignored: Exception) {
                }
            }
            false
        }
    }
}
