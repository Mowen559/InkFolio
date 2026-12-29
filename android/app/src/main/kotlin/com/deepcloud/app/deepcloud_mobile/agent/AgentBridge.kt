package com.deepcloud.app.deepcloud_mobile.agent

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import com.deepcloud.app.deepcloud_mobile.MainActivity
import com.deepcloud.app.deepcloud_mobile.R
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CompletableFuture
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * Android 原生智能体通信桥梁：负责 DeepLink、系统文件打开方式、动态快捷方式、AppFunctions 与 MediaSession 转发
 */
object AgentBridge {
    private const val CHANNEL_NAME = "deepcloud/agent"
    private var channel: MethodChannel? = null
    private var pendingDeepLink: String? = null
    @Volatile
    private var pendingOpenFile: String? = null
    @Volatile
    private var pendingOpenUrl: String? = null
    private var mediaSessionManager: AgentMediaSessionManager? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val fileCopyExecutor = Executors.newSingleThreadExecutor()

    fun getMediaSessionToken(): android.media.session.MediaSession.Token? =
        mediaSessionManager?.sessionToken

    fun registerWith(messenger: BinaryMessenger, context: Context) {
        mediaSessionManager?.release()
        mediaSessionManager = AgentMediaSessionManager(context.applicationContext)

        val ch = MethodChannel(messenger, CHANNEL_NAME)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "consumePendingDeepLink" -> {
                    val uri = pendingDeepLink
                    pendingDeepLink = null
                    result.success(uri)
                }
                "consumePendingOpenFile" -> {
                    val filePath = pendingOpenFile
                    pendingOpenFile = null
                    result.success(filePath)
                }
                "consumePendingOpenUrl" -> {
                    val url = pendingOpenUrl
                    pendingOpenUrl = null
                    result.success(url)
                }
                "syncDynamicShortcuts" -> {
                    val raw = call.argument<List<Map<String, Any?>>>("shortcuts") ?: emptyList()
                    pushDynamicShortcuts(context.applicationContext, raw)
                    result.success(true)
                }
                "updateMediaSession" -> {
                    mediaSessionManager?.updateMetadata(
                        title = call.argument<String>("title") ?: "",
                        subtitle = call.argument<String>("subtitle") ?: "",
                        isPlaying = call.argument<Boolean>("isPlaying") ?: false,
                        positionMs = (call.argument<Number>("positionMs")?.toLong()) ?: 0L,
                        durationMs = (call.argument<Number>("durationMs")?.toLong()) ?: 0L,
                    )
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun handleIncomingIntent(intent: Intent?, context: Context? = null) {
        if (intent == null) return
        val data = intent.dataString
        if (data != null && data.startsWith("deepcloud://agent")) {
            val ch = channel
            if (ch != null) {
                mainHandler.post { ch.invokeMethod("onDeepLink", data) }
            } else {
                pendingDeepLink = data
            }
            return
        }
        if (data != null && (data.startsWith("http://", ignoreCase = true) || data.startsWith("https://", ignoreCase = true))) {
            val ch = channel
            if (ch != null) {
                mainHandler.post { ch.invokeMethod("onOpenUrl", data) }
            } else {
                pendingOpenUrl = data
            }
            return
        }
        val appCtx = context?.applicationContext
        fileCopyExecutor.execute {
            val resolvedPath = AndroidFileOpenHelper.resolveReadableFilePath(appCtx, intent) ?: return@execute
            mainHandler.post {
                val ch = channel
                if (ch != null) {
                    ch.invokeMethod("onOpenFile", resolvedPath)
                } else {
                    pendingOpenFile = resolvedPath
                }
            }
        }
    }

    fun dispatchMediaCommand(command: String, extras: Map<String, Any?> = emptyMap()) {
        val payload = HashMap<String, Any?>(extras)
        payload["command"] = command
        mainHandler.post {
            channel?.invokeMethod("onMediaCommand", payload)
        }
    }

    /**
     * 供 AppFunctionService 在后台线程同步调用 Dart 动作总线并返回结果
     */
    fun invokeDartAgentSync(
        tool: String,
        args: Map<String, Any?>,
        timeoutSeconds: Long = 8L,
    ): Map<String, Any?>? {
        val ch = channel ?: return null
        val future = CompletableFuture<Map<String, Any?>?>()
        mainHandler.post {
            ch.invokeMethod(
                "onAgentCall",
                mapOf(
                    "tool" to tool,
                    "args" to args,
                    "channelMode" to "interactive",
                ),
                object : MethodChannel.Result {
                    @Suppress("UNCHECKED_CAST")
                    override fun success(result: Any?) {
                        future.complete(result as? Map<String, Any?>)
                    }

                    override fun error(code: String, msg: String?, details: Any?) {
                        future.complete(mapOf("status" to "ERROR", "errorCode" to code, "message" to (msg ?: "")))
                    }

                    override fun notImplemented() {
                        future.complete(null)
                    }
                },
            )
        }
        return try {
            future.get(timeoutSeconds, TimeUnit.SECONDS)
        } catch (_: Throwable) {
            null
        }
    }

    private fun pushDynamicShortcuts(context: Context, items: List<Map<String, Any?>>) {
        try {
            val shortcuts = items.take(4).mapIndexedNotNull { idx, item ->
                val id = item["id"]?.toString() ?: "agent_$idx"
                val shortLabel = item["shortLabel"]?.toString()?.trim().orEmpty()
                val longLabel = item["longLabel"]?.toString()?.trim().orEmpty()
                val uriStr = item["uri"]?.toString()?.trim().orEmpty()
                if (shortLabel.isEmpty() || uriStr.isEmpty()) return@mapIndexedNotNull null

                val intent = Intent(Intent.ACTION_VIEW, Uri.parse(uriStr), context, MainActivity::class.java)
                ShortcutInfoCompat.Builder(context, id)
                    .setShortLabel(shortLabel)
                    .setLongLabel(if (longLabel.isNotEmpty()) longLabel else shortLabel)
                    .setIcon(IconCompat.createWithResource(context, R.mipmap.ic_launcher))
                    .setIntent(intent)
                    .build()
            }
            ShortcutManagerCompat.setDynamicShortcuts(context, shortcuts)
        } catch (_: Throwable) {
            // 部分定制桌面不支持动态快捷方式时静默降级
        }
    }

    fun release() {
        mediaSessionManager?.release()
        mediaSessionManager = null
        channel = null
    }
}
