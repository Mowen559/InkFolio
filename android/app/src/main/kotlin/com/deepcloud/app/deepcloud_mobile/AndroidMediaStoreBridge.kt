package com.deepcloud.app.deepcloud_mobile

import android.Manifest
import android.app.Activity
import android.content.ContentValues
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

/**
 * Android 通用本地音频媒体库桥接器（MethodChannel: deepcloud/media_store）
 *
 * 专职处理 Android 13+ READ_MEDIA_AUDIO / 旧版 READ_EXTERNAL_STORAGE 运行时权限申请，
 * 并在授权后于工作线程安全查询 MediaStore.Audio.Media.EXTERNAL_CONTENT_URI。
 */
object AndroidMediaStoreBridge {
    private const val CHANNEL_NAME = "deepcloud/media_store"
    private const val REQUEST_CODE_AUDIO_PERMISSION = 40921

    private var channel: MethodChannel? = null
    private val pendingLock = Any()
    private val pendingResults = mutableListOf<MethodChannel.Result>()
    private var requestingPermission = false

    fun registerWith(messenger: BinaryMessenger, activity: Activity) {
        channel?.setMethodCallHandler(null)
        channel = MethodChannel(messenger, CHANNEL_NAME).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "queryAudioFiles" -> handleQueryAudio(activity, result)
                    "saveImage" -> handleSaveImage(activity, call, result)
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun release() {
        channel?.setMethodCallHandler(null)
        channel = null
        val stale = synchronized(pendingLock) {
            requestingPermission = false
            val copy = pendingResults.toList()
            pendingResults.clear()
            copy
        }
        stale.forEach { safeSuccess(it, emptyList<Map<String, Any>>()) }
    }

    fun onRequestPermissionsResult(
        activity: Activity,
        requestCode: Int,
        grantResults: IntArray
    ): Boolean {
        if (requestCode != REQUEST_CODE_AUDIO_PERMISSION) return false
        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        val waiting = synchronized(pendingLock) {
            requestingPermission = false
            val copy = pendingResults.toList()
            pendingResults.clear()
            copy
        }
        if (waiting.isEmpty()) return true
        if (!granted) {
            waiting.forEach { safeSuccess(it, emptyList<Map<String, Any>>()) }
            return true
        }
        queryAudioAsync(activity, waiting)
        return true
    }

    private fun requiredAudioPermission(): String? {
        return when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU -> Manifest.permission.READ_MEDIA_AUDIO
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.M -> Manifest.permission.READ_EXTERNAL_STORAGE
            else -> null
        }
    }

    private fun hasAudioPermission(activity: Activity): Boolean {
        val perm = requiredAudioPermission() ?: return true
        return activity.checkSelfPermission(perm) == PackageManager.PERMISSION_GRANTED
    }

    private fun handleQueryAudio(activity: Activity, result: MethodChannel.Result) {
        if (hasAudioPermission(activity)) {
            queryAudioAsync(activity, listOf(result))
            return
        }
        val perm = requiredAudioPermission()
        if (perm == null) {
            queryAudioAsync(activity, listOf(result))
            return
        }
        val shouldRequest = synchronized(pendingLock) {
            pendingResults.add(result)
            if (requestingPermission) {
                false
            } else {
                requestingPermission = true
                true
            }
        }
        if (shouldRequest) {
            activity.runOnUiThread {
                try {
                    activity.requestPermissions(arrayOf(perm), REQUEST_CODE_AUDIO_PERMISSION)
                } catch (_: Throwable) {
                    val waiting = synchronized(pendingLock) {
                        requestingPermission = false
                        val copy = pendingResults.toList()
                        pendingResults.clear()
                        copy
                    }
                    waiting.forEach { safeSuccess(it, emptyList<Map<String, Any>>()) }
                }
            }
        }
    }

    private fun queryAudioAsync(activity: Activity, results: List<MethodChannel.Result>) {
        val appContext = activity.applicationContext
        Thread {
            val items = try {
                queryMediaStoreAudio(appContext.contentResolver)
            } catch (_: Throwable) {
                emptyList()
            }
            activity.runOnUiThread {
                results.forEach { safeSuccess(it, items) }
            }
        }.start()
    }

    private fun queryMediaStoreAudio(
        resolver: android.content.ContentResolver
    ): List<Map<String, Any>> {
        val list = mutableListOf<Map<String, Any>>()
        val cols = mutableListOf(
            MediaStore.Audio.Media.DATA,
            MediaStore.Audio.Media.SIZE,
            MediaStore.Audio.Media.DISPLAY_NAME,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.DURATION,
            MediaStore.Audio.Media.MIME_TYPE,
            MediaStore.Audio.Media.DATE_MODIFIED
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            cols.add(MediaStore.Audio.Media.RELATIVE_PATH)
        }
        val externalRoot = try {
            Environment.getExternalStorageDirectory().absolutePath.trimEnd('/')
        } catch (_: Throwable) {
            "/storage/emulated/0"
        }

        resolver.query(
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
            cols.toTypedArray(),
            null,
            null,
            "${MediaStore.Audio.Media.DATE_MODIFIED} DESC"
        )?.use { cursor ->
            val dataIdx = cursor.getColumnIndex(MediaStore.Audio.Media.DATA)
            val sizeIdx = cursor.getColumnIndex(MediaStore.Audio.Media.SIZE)
            val nameIdx = cursor.getColumnIndex(MediaStore.Audio.Media.DISPLAY_NAME)
            val titleIdx = cursor.getColumnIndex(MediaStore.Audio.Media.TITLE)
            val artistIdx = cursor.getColumnIndex(MediaStore.Audio.Media.ARTIST)
            val albumIdx = cursor.getColumnIndex(MediaStore.Audio.Media.ALBUM)
            val durationIdx = cursor.getColumnIndex(MediaStore.Audio.Media.DURATION)
            val mimeIdx = cursor.getColumnIndex(MediaStore.Audio.Media.MIME_TYPE)
            val mtimeIdx = cursor.getColumnIndex(MediaStore.Audio.Media.DATE_MODIFIED)
            val relPathIdx = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                cursor.getColumnIndex(MediaStore.Audio.Media.RELATIVE_PATH)
            } else {
                -1
            }

            while (cursor.moveToNext()) {
                val displayName = if (nameIdx >= 0) cursor.getString(nameIdx).orEmpty() else ""
                var filePath = if (dataIdx >= 0) cursor.getString(dataIdx).orEmpty() else ""
                if (filePath.isBlank() && relPathIdx >= 0 && displayName.isNotBlank()) {
                    val rel = cursor.getString(relPathIdx).orEmpty().trimStart('/')
                    filePath = if (rel.isEmpty()) "$externalRoot/$displayName" else "$externalRoot/$rel$displayName"
                }
                if (filePath.isBlank()) continue
                var fileSize = if (sizeIdx >= 0) cursor.getLong(sizeIdx) else 0L
                if (fileSize <= 0L) {
                    fileSize = try {
                        File(filePath).length()
                    } catch (_: Throwable) {
                        0L
                    }
                }
                val title = if (titleIdx >= 0) cursor.getString(titleIdx).orEmpty() else ""
                val artist = if (artistIdx >= 0) cursor.getString(artistIdx).orEmpty() else ""
                val album = if (albumIdx >= 0) cursor.getString(albumIdx).orEmpty() else ""
                val duration = if (durationIdx >= 0) cursor.getLong(durationIdx) else 0L
                val mime = if (mimeIdx >= 0) cursor.getString(mimeIdx).orEmpty() else ""
                val dateMod = if (mtimeIdx >= 0) cursor.getLong(mtimeIdx) else 0L

                list.add(
                    mapOf(
                        "_data" to filePath,
                        "path" to filePath,
                        "_size" to fileSize,
                        "size" to fileSize,
                        "_display_name" to displayName,
                        "name" to displayName,
                        "title" to title,
                        "artist" to artist,
                        "album" to album,
                        "duration" to duration,
                        "mime_type" to mime,
                        "date_modified" to dateMod
                    )
                )
            }
        }
        return list
    }

    /** 保存图片字节到系统相册（Pictures/InkFolio），返回 {ok, path, uri} 或 {ok=false, error} */
    private fun handleSaveImage(activity: Activity, call: MethodCall, result: MethodChannel.Result) {
        val bytes = call.argument<ByteArray>("bytes")
        if (bytes == null || bytes.isEmpty()) {
            safeSuccess(result, mapOf("ok" to false, "error" to "empty image"))
            return
        }
        val rawName = call.argument<String>("name")?.trim().orEmpty()
        val fileName = if (rawName.isEmpty()) "inkfolio_${System.currentTimeMillis()}.jpg" else rawName
        val mime = call.argument<String>("mimeType")?.trim().orEmpty().ifEmpty { guessImageMime(fileName) }
        val appContext = activity.applicationContext
        Thread {
            val saved = try {
                saveImageToGallery(appContext, bytes, fileName, mime)
            } catch (t: Throwable) {
                mapOf(
                    "ok" to false,
                    "error" to (t.message ?: t.javaClass.simpleName)
                )
            }
            activity.runOnUiThread { safeSuccess(result, saved) }
        }.start()
    }

    private fun guessImageMime(fileName: String): String {
        val lower = fileName.lowercase()
        return when {
            lower.endsWith(".png") -> "image/png"
            lower.endsWith(".gif") -> "image/gif"
            lower.endsWith(".webp") -> "image/webp"
            lower.endsWith(".bmp") -> "image/bmp"
            lower.endsWith(".heic") || lower.endsWith(".heif") -> "image/heic"
            else -> "image/jpeg"
        }
    }

    private fun saveImageToGallery(
        context: android.content.Context,
        bytes: ByteArray,
        fileName: String,
        mimeType: String
    ): Map<String, Any> {
        val relativeDir = Environment.DIRECTORY_PICTURES + "/InkFolio"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = context.contentResolver
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
                put(MediaStore.Images.Media.MIME_TYPE, mimeType)
                put(MediaStore.Images.Media.RELATIVE_PATH, relativeDir)
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                ?: return mapOf("ok" to false, "error" to "insert failed")
            try {
                val out = resolver.openOutputStream(uri)
                    ?: return mapOf("ok" to false, "error" to "open stream failed")
                out.use { it.write(bytes) }
                val done = ContentValues().apply {
                    put(MediaStore.Images.Media.IS_PENDING, 0)
                }
                resolver.update(uri, done, null, null)
                return mapOf(
                    "ok" to true,
                    "path" to "$relativeDir/$fileName",
                    "uri" to uri.toString()
                )
            } catch (t: Throwable) {
                try {
                    resolver.delete(uri, null, null)
                } catch (_: Throwable) {
                }
                return mapOf("ok" to false, "error" to (t.message ?: "write failed"))
            }
        }
        @Suppress("DEPRECATION")
        val dir = File(
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES),
            "InkFolio"
        )
        if (!dir.exists() && !dir.mkdirs()) {
            return mapOf("ok" to false, "error" to "mkdir failed")
        }
        val outFile = File(dir, fileName)
        FileOutputStream(outFile).use { it.write(bytes) }
        try {
            MediaScannerConnection.scanFile(
                context,
                arrayOf(outFile.absolutePath),
                arrayOf(mimeType),
                null
            )
        } catch (_: Throwable) {
        }
        return mapOf("ok" to true, "path" to outFile.absolutePath)
    }

    private fun safeSuccess(result: MethodChannel.Result, value: Any) {
        try {
            result.success(value)
        } catch (_: Throwable) {
        }
    }
}
