package com.deepcloud.app.deepcloud_mobile.agent

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import java.io.File
import java.io.FileOutputStream

/**
 * 将外部文件管理器/分享面板传入的 `file://` 或 Android Scoped Storage `content://` URI
 * 标准化为应用私有缓存内可读的本地真实文件路径。
 */
object AndroidFileOpenHelper {
    private const val MAX_CACHE_AGE_MS = 48L * 60L * 60L * 1000L

    fun resolveReadableFilePath(context: Context?, intent: Intent?): String? {
        if (intent == null) return null
        val uri = extractIncomingUri(intent) ?: return null
        val scheme = uri.scheme?.lowercase() ?: return null
        if (scheme == "deepcloud" || scheme == "http" || scheme == "https") return null
        if (scheme == "file") return uri.path?.takeIf { it.isNotBlank() }
        if (scheme != "content" || context == null) return null
        return copyContentUriToCache(context.applicationContext, uri)
    }

    @Suppress("DEPRECATION")
    private fun extractIncomingUri(intent: Intent): Uri? {
        if (intent.action == Intent.ACTION_VIEW) return intent.data
        if (intent.action == Intent.ACTION_SEND) {
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                intent.getParcelableExtra(Intent.EXTRA_STREAM)
            }
        }
        return intent.data
    }

    private fun copyContentUriToCache(context: Context, uri: Uri): String? {
        return try {
            val dir = File(context.cacheDir, "incoming_files").apply { mkdirs() }
            purgeOldTempFiles(dir)
            val displayName = sanitizeFileName(queryDisplayName(context, uri))
            val outFile = File(dir, "${System.currentTimeMillis()}_$displayName")
            context.contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(outFile).use { output ->
                    input.copyTo(output, 64 * 1024)
                }
            } ?: return null
            if (outFile.exists() && outFile.length() > 0L) outFile.absolutePath else null
        } catch (_: Throwable) {
            null
        }
    }

    private fun queryDisplayName(context: Context, uri: Uri): String {
        try {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) {
                        val name = cursor.getString(idx)?.trim().orEmpty()
                        if (name.isNotEmpty()) return name
                    }
                }
            }
        } catch (_: Throwable) {}
        val tail = uri.lastPathSegment?.substringAfterLast('/')?.trim().orEmpty()
        return if (tail.isNotEmpty()) tail else "incoming.hkzip"
    }

    private fun sanitizeFileName(raw: String): String {
        val clean = raw.replace(Regex("""[\\/:*?"<>|]+"""), "_").trim()
        return if (clean.isEmpty()) "incoming.hkzip" else clean
    }

    private fun purgeOldTempFiles(dir: File) {
        val cutoff = System.currentTimeMillis() - MAX_CACHE_AGE_MS
        dir.listFiles()?.forEach { file ->
            if (file.isFile && file.lastModified() < cutoff) {
                try { file.delete() } catch (_: Throwable) {}
            }
        }
    }
}
