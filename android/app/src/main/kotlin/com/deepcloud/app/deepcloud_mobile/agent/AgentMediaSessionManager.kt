package com.deepcloud.app.deepcloud_mobile.agent

import android.content.Context
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState

/**
 * 系统 MediaSession 联动管理器：接收耳机/车载/手机语音助手的播控指令并同步播放元数据
 */
class AgentMediaSessionManager(context: Context) {
    private val mediaSession: MediaSession = MediaSession(context, "DeepCloudMediaSession").apply {
        setCallback(object : MediaSession.Callback() {
            override fun onPlay() {
                AgentBridge.dispatchMediaCommand("play")
            }

            override fun onPause() {
                AgentBridge.dispatchMediaCommand("pause")
            }

            override fun onSkipToNext() {
                AgentBridge.dispatchMediaCommand("next")
            }

            override fun onSkipToPrevious() {
                AgentBridge.dispatchMediaCommand("prev")
            }

            override fun onSeekTo(pos: Long) {
                AgentBridge.dispatchMediaCommand("seekTo", mapOf("positionMs" to pos))
            }
        })
        isActive = true
    }

    val sessionToken: MediaSession.Token
        get() = mediaSession.sessionToken

    fun updateMetadata(
        title: String,
        subtitle: String,
        isPlaying: Boolean,
        positionMs: Long,
        durationMs: Long,
    ) {
        val metadata = MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, title)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, subtitle)
            .putLong(MediaMetadata.METADATA_KEY_DURATION, durationMs)
            .build()
        mediaSession.setMetadata(metadata)

        val stateCode = if (isPlaying) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED
        val actions = PlaybackState.ACTION_PLAY or
            PlaybackState.ACTION_PAUSE or
            PlaybackState.ACTION_PLAY_PAUSE or
            PlaybackState.ACTION_SKIP_TO_NEXT or
            PlaybackState.ACTION_SKIP_TO_PREVIOUS or
            PlaybackState.ACTION_SEEK_TO
        val state = PlaybackState.Builder()
            .setActions(actions)
            .setState(stateCode, positionMs, 1.0f)
            .build()
        mediaSession.setPlaybackState(state)
    }

    fun release() {
        try {
            mediaSession.isActive = false
            mediaSession.release()
        } catch (_: Throwable) {}
    }
}
