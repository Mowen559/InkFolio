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
import io.flutter.plugin.common.MethodChannel
import java.io.File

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
                    "saveImage" -> handleSaveImage(
                        activity = activity,
                        bytes = call.argument<ByteArray>("bytes"),
                        filename = call.argument<String>("filename") ?: "image.jpg",
                        mimeType = call.argument<String>("mimeType") ?: "image/jpeg",
                        result = result,
                    )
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

    private fun handleSaveImage(
        activity: Activity,
        bytes: ByteArray?,
        filename: String,
        mimeType: String,
        result: MethodChannel.Result,
    ) {
        if (bytes == null || bytes.isEmpty()) {
            safeSuccess(result, mapOf("ok" to false, "error" to "图片数据为空"))
            return
        }
        val safeName = filename.replace(Regex("[^A-Za-z0-9._-]"), "_").ifBlank { "image.jpg" }
        Thread {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    val values = ContentValues().apply {
                        put(MediaStore.Images.Media.DISPLAY_NAME, safeName)
                        put(MediaStore.Images.Media.MIME_TYPE, mimeType)
                        put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/墨海云笈")
                        put(MediaStore.Images.Media.IS_PENDING, 1)
                    }
                    val resolver = activity.contentResolver
                    val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                        ?: throw IllegalStateException("无法创建相册条目")
                    resolver.openOutputStream(uri)?.use { it.write(bytes) }
                        ?: throw IllegalStateException("无法打开相册输出流")
                    values.clear()
                    values.put(MediaStore.Images.Media.IS_PENDING, 0)
                    resolver.update(uri, values, null, null)
                    activity.runOnUiThread {
                        safeSuccess(result, mapOf("ok" to true, "path" to "Pictures/墨海云笈/$safeName"))
                    }
                } else {
                    @Suppress("DEPRECATION")
                    val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES), "墨海云笈")
                    if (!dir.exists()) dir.mkdirs()
                    val out = File(dir, safeName)
                    out.writeBytes(bytes)
                    MediaScannerConnection.scanFile(activity, arrayOf(out.absolutePath), arrayOf(mimeType), null)
                    activity.runOnUiThread {
                        safeSuccess(result, mapOf("ok" to true, "path" to out.absolutePath))
                    }
                }
            } catch (e: Throwable) {
                activity.runOnUiThread {
                    safeSuccess(result, mapOf("ok" to false, "error" to (e.message ?: "保存相册失败")))
                }
            }
        }.start()
    }

    private fun safeSuccess(result: MethodChannel.Result, value: Any) {
        try {
            result.success(value)
        } catch (_: Throwable) {
        }
    }
}
