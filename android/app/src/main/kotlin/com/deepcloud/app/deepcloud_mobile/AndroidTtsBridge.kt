package com.deepcloud.app.deepcloud_mobile

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.Locale
import java.util.UUID

object AndroidTtsBridge {
    private var channel: MethodChannel? = null
    private var tts: TextToSpeech? = null
    private var isReady: Boolean = false
    private val mainHandler = Handler(Looper.getMainLooper())
    private var pendingUtterance: Pair<String, Float>? = null

    fun registerWith(messenger: BinaryMessenger, context: Context) {
        val methodChannel = MethodChannel(messenger, "deepcloud/tts")
        channel = methodChannel

        methodChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "speak" -> {
                    val text = call.argument<String>("text") ?: ""
                    val rate = (call.argument<Double>("rate") ?: 1.0).toFloat().coerceIn(0.5f, 2.5f)
                    if (text.isBlank()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    ensureInitialized(context)
                    if (isReady && tts != null) {
                        speakInternal(text, rate)
                    } else {
                        pendingUtterance = Pair(text, rate)
                    }
                    result.success(true)
                }
                "stop" -> {
                    pendingUtterance = null
                    tts?.stop()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun ensureInitialized(context: Context) {
        if (tts != null) return
        tts = TextToSpeech(context.applicationContext) { status ->
            isReady = status == TextToSpeech.SUCCESS
            if (isReady) {
                tts?.language = Locale.CHINESE
                tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onStart(utteranceId: String?) {}
                    override fun onDone(utteranceId: String?) {
                        mainHandler.post {
                            channel?.invokeMethod("onUtteranceDone", utteranceId)
                        }
                    }
                    @Deprecated("Deprecated in Java")
                    override fun onError(utteranceId: String?) {
                        mainHandler.post {
                            channel?.invokeMethod("onUtteranceError", utteranceId)
                        }
                    }
                })
                pendingUtterance?.let { (txt, r) ->
                    pendingUtterance = null
                    speakInternal(txt, r)
                }
            }
        }
    }

    private fun speakInternal(text: String, rate: Float) {
        tts?.setSpeechRate(rate)
        val id = UUID.randomUUID().toString()
        tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, id)
    }

    fun release() {
        pendingUtterance = null
        tts?.stop()
        tts?.shutdown()
        tts = null
        isReady = false
    }
}
