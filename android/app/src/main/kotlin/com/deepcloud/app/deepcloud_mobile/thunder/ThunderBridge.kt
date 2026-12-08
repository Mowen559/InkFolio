package com.deepcloud.app.deepcloud_mobile.thunder

import android.content.Context
import android.os.Handler
import android.os.Looper
import com.xunlei.downloadlib.XLTaskHelper
import com.xunlei.downloadlib.parameter.TorrentFileInfo
import com.xunlei.downloadlib.parameter.TorrentInfo
import com.xunlei.downloadlib.parameter.XLConstant
import com.xunlei.downloadlib.parameter.XLTaskInfo
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.URLDecoder
import java.util.concurrent.Executors

class ThunderBridge(private val context: Context) : MethodChannel.MethodCallHandler {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newCachedThreadPool()
    @Volatile
    private var isEngineInitialized = false
    @Volatile
    private var activeTaskId: Long = -1L
    private val engineInitLock = Any()

    companion object {
        private const val CHANNEL_NAME = "deepcloud/thunder"
        // 海阔视界原生验证特征密钥
        private const val THUNDER_APP_KEY = "axzNjAwMQ^^yb==0^852^083dbcf^^cee25055f125a2fde"
        private const val THUNDER_APP_VER = "21.01.07.800002"

        fun registerWith(messenger: BinaryMessenger, context: Context): MethodChannel {
            val channel = MethodChannel(messenger, CHANNEL_NAME)
            val bridge = ThunderBridge(context)
            channel.setMethodCallHandler(bridge)
            return channel
        }
    }

    private fun ensureEngineInit() {
        if (isEngineInitialized) return
        synchronized(engineInitLock) {
            if (!isEngineInitialized) {
                try {
                    XLTaskHelper.init(context.applicationContext, THUNDER_APP_KEY, THUNDER_APP_VER)
                    isEngineInitialized = true
                } catch (e: Throwable) {
                    e.printStackTrace()
                }
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isSupported" -> {
                result.success(true)
            }
            "initEngine" -> {
                executor.execute {
                    ensureEngineInit()
                    replySuccess(result, isEngineInitialized)
                }
            }
            "parseMagnet" -> {
                val url = call.argument<String>("url")
                if (url.isNullOrEmpty()) {
                    result.error("INVALID_PARAM", "Magnet URL cannot be empty", null)
                    return
                }
                executor.execute {
                    ensureEngineInit()
                    handleParseMagnet(url, result)
                }
            }
            "startStreaming" -> {
                val torrentPath = call.argument<String>("torrentPath")
                val fileIndex = call.argument<Int>("fileIndex") ?: 0
                if (torrentPath.isNullOrEmpty()) {
                    result.error("INVALID_PARAM", "Torrent path cannot be empty", null)
                    return
                }
                executor.execute {
                    ensureEngineInit()
                    handleStartStreaming(torrentPath, fileIndex, result)
                }
            }
            "getTaskInfo" -> {
                val taskId = (call.argument<Number>("taskId"))?.toLong() ?: activeTaskId
                val fileIndex = call.argument<Int>("fileIndex")
                executor.execute {
                    handleGetTaskInfo(taskId, fileIndex, result)
                }
            }
            "stopTask" -> {
                val taskId = (call.argument<Number>("taskId"))?.toLong() ?: activeTaskId
                executor.execute {
                    handleStopTask(taskId, result)
                }
            }
            "release" -> {
                val taskToStop = activeTaskId
                activeTaskId = -1L
                executor.execute {
                    if (taskToStop > 0) {
                        try {
                            XLTaskHelper.instance().stopTask(taskToStop)
                        } catch (_: Throwable) {}
                    }
                    replySuccess(result, true)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun handleParseMagnet(magnetUrl: String, result: MethodChannel.Result) {
        try {
            val cacheDir = File(context.externalCacheDir ?: context.cacheDir, "thunder_torrents")
            if (!cacheDir.exists()) cacheDir.mkdirs()

            // 提取磁力哈希值作为种子文件名
            val decodedUrl = try { URLDecoder.decode(magnetUrl, "UTF-8") } catch (_: Throwable) { magnetUrl }
            val hashMatch = Regex("btih:([a-zA-Z0-9]+)", RegexOption.IGNORE_CASE).find(decodedUrl)
            val hash = hashMatch?.groupValues?.getOrNull(1)?.lowercase() ?: System.currentTimeMillis().toString()
            val torrentFileName = "$hash.torrent"
            val targetTorrentFile = File(cacheDir, torrentFileName)

            // 若已有下载成功的种子文件，直接解析返回
            if (targetTorrentFile.exists() && targetTorrentFile.length() > 0) {
                val torrentInfo = XLTaskHelper.instance().getTorrentInfo(targetTorrentFile.absolutePath)
                if (torrentInfo != null && torrentInfo.mSubFileInfo != null && torrentInfo.mSubFileInfo.isNotEmpty()) {
                    replySuccess(result, formatTorrentResult(targetTorrentFile.absolutePath, torrentInfo))
                    return
                }
            }

            val helper = XLTaskHelper.instance()
            val taskId = helper.addMagentTask(magnetUrl, cacheDir.absolutePath, torrentFileName)
            if (taskId <= 0) {
                replyError(result, "TASK_CREATE_FAILED", "Failed to add magnet task, taskId=$taskId")
                return
            }

            // 轮询等待种子元数据抓取完成 (最多等待 45 秒)
            val startWait = System.currentTimeMillis()
            var isSuccess = false
            while (System.currentTimeMillis() - startWait < 45000) {
                Thread.sleep(1000)
                val info = helper.getTaskInfo(taskId)
                if (info == null) continue

                if (info.mTaskStatus == XLConstant.XLTaskStatus.TASK_SUCCESS) {
                    isSuccess = true
                    break
                } else if (info.mTaskStatus == XLConstant.XLTaskStatus.TASK_FAILED) {
                    break
                }
            }

            helper.stopTask(taskId)

            if (isSuccess && targetTorrentFile.exists() && targetTorrentFile.length() > 0) {
                val torrentInfo = helper.getTorrentInfo(targetTorrentFile.absolutePath)
                if (torrentInfo != null && torrentInfo.mSubFileInfo != null) {
                    replySuccess(result, formatTorrentResult(targetTorrentFile.absolutePath, torrentInfo))
                    return
                }
            }

            replyError(result, "METADATA_TIMEOUT", "Fetch magnet metadata timed out or failed")
        } catch (e: Throwable) {
            replyError(result, "PARSE_EXCEPTION", e.message ?: "Unknown error")
        }
    }

    private fun formatTorrentResult(torrentPath: String, torrentInfo: TorrentInfo): Map<String, Any?> {
        val files = mutableListOf<Map<String, Any?>>()
        val subFiles = torrentInfo.mSubFileInfo ?: emptyArray<TorrentFileInfo>()
        for (f in subFiles) {
            files.add(
                mapOf(
                    "fileIndex" to f.mFileIndex,
                    "fileName" to (f.mFileName ?: "unknown"),
                    "fileSize" to f.mFileSize,
                    "subPath" to (f.mSubPath ?: "")
                )
            )
        }
        return mapOf(
            "torrentPath" to torrentPath,
            "multiFile" to torrentInfo.mMultiFileBaseFolder.isNotEmpty(),
            "fileCount" to torrentInfo.mFileCount,
            "files" to files
        )
    }

    private fun handleStartStreaming(torrentPath: String, fileIndex: Int, result: MethodChannel.Result) {
        try {
            val downloadDir = File(context.getExternalFilesDir(null) ?: context.filesDir, "thunder_media")
            if (!downloadDir.exists()) downloadDir.mkdirs()

            val helper = XLTaskHelper.instance()
            val torrentInfo = helper.getTorrentInfo(torrentPath)
            if (torrentInfo == null) {
                replyError(result, "TORRENT_NOT_FOUND", "Torrent info is null")
                return
            }

            // 查找选中的目标文件
            var targetFileName = "video_$fileIndex.mp4"
            val subFiles = torrentInfo.mSubFileInfo
            if (subFiles != null) {
                for (f in subFiles) {
                    if (f.mFileIndex == fileIndex) {
                        targetFileName = f.mFileName ?: targetFileName
                        break
                    }
                }
            }

            // 停止之前的活跃任务
            if (activeTaskId > 0) {
                try { helper.stopTask(activeTaskId) } catch (_: Throwable) {}
            }

            val taskId = helper.addTorrentTask(torrentPath, downloadDir.absolutePath, fileIndex)
            activeTaskId = taskId

            // 计算目标本地文件路径
            val videoFile = if (torrentInfo.mMultiFileBaseFolder.isNotEmpty()) {
                File(File(downloadDir, torrentInfo.mMultiFileBaseFolder), targetFileName)
            } else {
                File(downloadDir, targetFileName)
            }

            // 获取迅雷本地 HTTP 回环播放直链
            val localHttpUrl = helper.getLoclUrl(videoFile.absolutePath)
            replySuccess(
                result,
                mapOf(
                    "taskId" to taskId,
                    "streamUrl" to localHttpUrl,
                    "filePath" to videoFile.absolutePath,
                    "fileName" to targetFileName
                )
            )
        } catch (e: Throwable) {
            replyError(result, "STREAM_EXCEPTION", e.message ?: "Unknown error")
        }
    }

    private fun handleGetTaskInfo(taskId: Long, fileIndex: Int?, result: MethodChannel.Result) {
        if (taskId <= 0) {
            replySuccess(result, mapOf("status" to 0, "downloadSpeed" to 0L, "downloadSize" to 0L, "fileSize" to 0L))
            return
        }
        try {
            val helper = XLTaskHelper.instance()
            val info: XLTaskInfo? = if (fileIndex != null && fileIndex >= 0) {
                val sub = helper.getBtSubTaskInfo(taskId, fileIndex)
                sub?.mTaskInfo
            } else {
                helper.getTaskInfo(taskId)
            }

            if (info != null) {
                replySuccess(
                    result,
                    mapOf(
                        "status" to info.mTaskStatus,
                        "downloadSpeed" to info.mDownloadSpeed,
                        "downloadSize" to info.mDownloadSize,
                        "fileSize" to info.mFileSize,
                        "errorCode" to info.mErrorCode
                    )
                )
            } else {
                replySuccess(result, mapOf("status" to 0, "downloadSpeed" to 0L, "downloadSize" to 0L, "fileSize" to 0L))
            }
        } catch (e: Throwable) {
            replySuccess(result, mapOf("status" to 0, "downloadSpeed" to 0L, "downloadSize" to 0L, "fileSize" to 0L))
        }
    }

    private fun handleStopTask(taskId: Long, result: MethodChannel.Result) {
        if (taskId > 0) {
            try {
                XLTaskHelper.instance().stopTask(taskId)
                if (activeTaskId == taskId) activeTaskId = -1L
                replySuccess(result, true)
                return
            } catch (e: Throwable) {
                replyError(result, "STOP_FAILED", e.message)
                return
            }
        }
        replySuccess(result, true)
    }

    private fun replySuccess(result: MethodChannel.Result, data: Any?) {
        mainHandler.post { result.success(data) }
    }

    private fun replyError(result: MethodChannel.Result, code: String, msg: String?) {
        mainHandler.post { result.error(code, msg, null) }
    }
}
