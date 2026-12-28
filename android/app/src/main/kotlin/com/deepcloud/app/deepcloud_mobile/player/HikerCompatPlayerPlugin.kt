package com.deepcloud.app.deepcloud_mobile.player

import android.content.Context
import android.graphics.SurfaceTexture
import android.os.Handler
import android.os.Looper
import android.view.Surface
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.common.util.Util
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry

/**
 * 最小可用「海阔兼容内核」：
 * Android Media3 ExoPlayer 直接播放原始 HTTP/HLS（不经本地代理重写 playlist）。
 * 只提供视频画面 Texture + 基础播放控制/状态事件，复杂 UI 仍由 Flutter 层负责。
 */
@OptIn(UnstableApi::class)
class HikerCompatPlayerPlugin(
    private val messenger: BinaryMessenger,
    private val textureRegistry: TextureRegistry,
    private val appContext: Context,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        const val METHOD_CHANNEL = "deepcloud/hiker_compat_player"
        const val EVENT_CHANNEL = "deepcloud/hiker_compat_player/events"
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val methodChannel = MethodChannel(messenger, METHOD_CHANNEL)
    private val eventChannel = EventChannel(messenger, EVENT_CHANNEL)

    private var textureEntry: TextureRegistry.SurfaceTextureEntry? = null
    private var surfaceTexture: SurfaceTexture? = null
    private var surface: Surface? = null
    private var player: ExoPlayer? = null
    private var eventSink: EventChannel.EventSink? = null
    private var polling = false
    private var attached = false

    private var videoWidth = 0
    private var videoHeight = 0

    private val pollRunnable = object : Runnable {
        override fun run() {
            if (!polling) return
            emitState()
            mainHandler.postDelayed(this, 300L)
        }
    }

    private val playerListener = object : Player.Listener {
        override fun onPlaybackStateChanged(playbackState: Int) {
            emitState()
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            emitState()
        }

        override fun onVideoSizeChanged(videoSize: VideoSize) {
            if (videoSize.width > 0 && videoSize.height > 0) {
                videoWidth = videoSize.width
                videoHeight = videoSize.height
                try {
                    surfaceTexture?.setDefaultBufferSize(videoWidth, videoHeight)
                } catch (_: Throwable) {
                }
            }
            emitState()
        }

        override fun onPlayerError(error: PlaybackException) {
            emitError(error)
            emitState()
        }
    }

    fun register() {
        if (attached) return
        attached = true
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
    }

    fun release() {
        attached = false
        polling = false
        mainHandler.removeCallbacks(pollRunnable)
        try {
            methodChannel.setMethodCallHandler(null)
            eventChannel.setStreamHandler(null)
        } catch (_: Throwable) {
        }
        eventSink = null
        releasePlayer()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            mainHandler.post { onMethodCall(call, result) }
            return
        }
        when (call.method) {
            "create" -> {
                try {
                    ensurePlayer()
                    result.success(textureEntry?.id())
                } catch (error: Throwable) {
                    result.error("CREATE_FAILED", error.message, null)
                }
            }
            "open" -> {
                try {
                    val url = call.argument<String>("url")?.trim().orEmpty()
                    if (url.isEmpty()) {
                        result.error("BAD_URL", "empty url", null)
                        return
                    }
                    val headers = mutableMapOf<String, String>()
                    val rawHeaders = call.argument<Any>("headers")
                    if (rawHeaders is Map<*, *>) {
                        for ((k, v) in rawHeaders) {
                            if (k != null && v != null) headers[k.toString()] = v.toString()
                        }
                    }
                    val startPositionMs =
                        (call.argument<Any>("startPositionMs") as? Number)?.toLong() ?: 0L
                    val autoPlay = call.argument<Boolean>("autoPlay") ?: true
                    openInternal(url, headers, startPositionMs, autoPlay)
                    result.success(true)
                } catch (error: Throwable) {
                    result.error("OPEN_FAILED", error.message, null)
                }
            }
            "play" -> {
                player?.play()
                result.success(true)
            }
            "pause" -> {
                player?.pause()
                result.success(true)
            }
            "seek" -> {
                val pos = (call.argument<Any>("positionMs") as? Number)?.toLong() ?: 0L
                player?.let {
                    it.seekTo(pos.coerceAtLeast(0L))
                    emitState()
                }
                result.success(true)
            }
            "setSpeed" -> {
                val speed = (call.argument<Any>("speed") as? Number)?.toFloat() ?: 1f
                player?.let {
                    it.setPlaybackSpeed(speed.coerceIn(0.25f, 4f))
                    emitState()
                }
                result.success(true)
            }
            "setVolume" -> {
                val volume = (call.argument<Any>("volume") as? Number)?.toFloat() ?: 1f
                player?.volume = volume.coerceIn(0f, 1f)
                result.success(true)
            }
            "dispose" -> {
                polling = false
                mainHandler.removeCallbacks(pollRunnable)
                releasePlayer()
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun ensurePlayer() {
        if (player != null && textureEntry != null) return
        val entry = textureRegistry.createSurfaceTexture()
        val st = entry.surfaceTexture()
        st.setDefaultBufferSize(1280, 720)
        val s = Surface(st)
        val loadControl = DefaultLoadControl.Builder()
            .setBufferDurationsMs(15000, 50000, 1500, 3000)
            .build()
        val exo = ExoPlayer.Builder(appContext)
            .setLoadControl(loadControl)
            .build()
        exo.addListener(playerListener)
        exo.setVideoSurface(s)
        textureEntry = entry
        surfaceTexture = st
        surface = s
        player = exo
        polling = true
        mainHandler.removeCallbacks(pollRunnable)
        mainHandler.post(pollRunnable)
    }

    private fun openInternal(
        url: String,
        headers: Map<String, String>,
        startPositionMs: Long,
        autoPlay: Boolean,
    ) {
        ensurePlayer()
        val exo = player ?: return
        val requestHeaders = LinkedHashMap<String, String>()
        var userAgent = Util.getUserAgent(appContext, "MoHaiYunJi")
        for ((k, v) in headers) {
            if (k.equals("User-Agent", ignoreCase = true)) {
                if (v.isNotBlank()) userAgent = v
            } else {
                requestHeaders[k] = v
            }
        }
        val httpDataSourceFactory = DefaultHttpDataSource.Factory()
            .setUserAgent(userAgent)
            .setAllowCrossProtocolRedirects(true)
            .setConnectTimeoutMs(15000)
            .setReadTimeoutMs(15000)
            .setDefaultRequestProperties(requestHeaders)
        // DefaultDataSource 同时支持 http(s) 与本地 file:// 播放列表（瓜刮乐本地 m3u8 等），
        // 本地清单里的绝对 HTTPS 分片会继续走带自定义请求头的 HttpDataSource。
        val dataSourceFactory = DefaultDataSource.Factory(appContext, httpDataSourceFactory)
        val mediaItem = MediaItem.Builder()
            .setUri(url)
            .build()
        val lower = url.lowercase()
        val source = if (lower.contains(".m3u8") || lower.contains("/hls/") || lower.contains("mpegurl")) {
            HlsMediaSource.Factory(dataSourceFactory)
                .setAllowChunklessPreparation(true)
                .createMediaSource(mediaItem)
        } else {
            ProgressiveMediaSource.Factory(dataSourceFactory)
                .createMediaSource(mediaItem)
        }
        exo.stop()
        exo.clearMediaItems()
        exo.setMediaSource(source)
        if (startPositionMs > 0L) exo.seekTo(startPositionMs)
        exo.prepare()
        exo.playWhenReady = autoPlay
        emitState()
    }

    private fun releasePlayer() {
        val exo = player
        player = null
        try {
            exo?.removeListener(playerListener)
            exo?.release()
        } catch (_: Throwable) {
        }
        try {
            surface?.release()
        } catch (_: Throwable) {
        }
        surface = null
        surfaceTexture = null
        try {
            textureEntry?.release()
        } catch (_: Throwable) {
        }
        textureEntry = null
        videoWidth = 0
        videoHeight = 0
    }

    private fun emitState() {
        val sink = eventSink ?: return
        val exo = player
        val data = mutableMapOf<String, Any?>(
            "type" to "state",
            "positionMs" to (exo?.currentPosition ?: 0L),
            "durationMs" to ((exo?.duration ?: 0L).let { if (it < 0L) 0L else it }),
            "bufferedMs" to (exo?.bufferedPosition ?: 0L),
            "isPlaying" to (exo?.isPlaying ?: false),
            "isBuffering" to (exo?.playbackState == Player.STATE_BUFFERING),
            "playbackState" to (exo?.playbackState ?: Player.STATE_IDLE),
            "completed" to (exo?.playbackState == Player.STATE_ENDED),
            "speed" to (exo?.playbackParameters?.speed ?: 1f),
            "videoWidth" to videoWidth,
            "videoHeight" to videoHeight,
            "volume" to (exo?.volume ?: 1f),
        )
        mainHandler.post { sink.success(data) }
    }

    private fun emitError(error: PlaybackException) {
        val sink = eventSink ?: return
        var httpStatus: Int? = null
        var cause: Throwable? = error
        while (cause != null) {
            if (cause is HttpDataSource.InvalidResponseCodeException) {
                httpStatus = cause.responseCode
                break
            }
            cause = cause.cause
        }
        val message = error.message ?: error.errorCodeName
        if (httpStatus == null) {
            val match = Regex("Response code:\\s*(\\d+)").find(message)
            if (match != null) httpStatus = match.groupValues.getOrNull(1)?.toIntOrNull()
        }
        val code = when {
            httpStatus == 403 -> "HTTP_403"
            httpStatus == 404 -> "HTTP_404"
            httpStatus != null && httpStatus >= 400 -> "HTTP_$httpStatus"
            else -> error.errorCodeName
        }
        val data = mapOf(
            "type" to "error",
            "code" to code,
            "httpStatus" to httpStatus,
            "message" to message,
            "errorCodeName" to error.errorCodeName,
        )
        mainHandler.post { sink.success(data) }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        emitState()
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }
}
