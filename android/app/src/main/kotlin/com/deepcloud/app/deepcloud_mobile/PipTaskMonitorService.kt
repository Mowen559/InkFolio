package com.deepcloud.app.deepcloud_mobile

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.content.ContextCompat
import com.deepcloud.app.deepcloud_mobile.agent.AgentBridge

/**
 * 系统画中画 / 应用内小窗 `mediaPlayback` 前台保活服务。
 *
 * 1. 仅在启用自动画中画或处于小窗播放期间运行，展示低优先级静默通知；
 * 2. 持有带 6 小时超时保护的 `PARTIAL_WAKE_LOCK` 与 `WifiLock`，防止后台/息屏断流或杀进程；
 * 3. 在 `onTimeout()`（Android 15+）与 `onTaskRemoved()` 时安全清理残留 PiP 与锁资源。
 */
class PipTaskMonitorService : Service() {
    companion object {
        private const val CHANNEL_ID = "deepcloud_pip_keepalive"
        private const val NOTIFICATION_ID = 42081
        private const val ACTION_START = "com.deepcloud.pip.ACTION_START"
        private const val ACTION_UPDATE = "com.deepcloud.pip.ACTION_UPDATE"
        private const val ACTION_STOP = "com.deepcloud.pip.ACTION_STOP"
        private const val EXTRA_TITLE = "title"
        private const val EXTRA_PLAYING = "isPlaying"
        private const val EXTRA_CAN_PREV = "canPrev"
        private const val EXTRA_CAN_NEXT = "canNext"
        private const val WAKELOCK_TIMEOUT_MS = 6L * 60L * 60L * 1000L

        @Volatile
        private var currentTitle: String = "墨海云笈 · 小窗播放中"

        @Volatile
        private var currentPlaying: Boolean = true

        @Volatile
        private var isRunning: Boolean = false

        fun start(context: Context, title: String? = null, isPlaying: Boolean? = null) {
            if (!title.isNullOrBlank()) currentTitle = title.trim()
            if (isPlaying != null) currentPlaying = isPlaying
            PipRemoteActionsHelper.updateState(title = currentTitle, isPlaying = currentPlaying)
            val intent = Intent(context, PipTaskMonitorService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_TITLE, currentTitle)
                putExtra(EXTRA_PLAYING, currentPlaying)
            }
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    ContextCompat.startForegroundService(context, intent)
                } else {
                    context.startService(intent)
                }
            } catch (_: Throwable) {}
        }

        fun updateMetadata(
            context: Context,
            title: String?,
            isPlaying: Boolean?,
            canPrev: Boolean? = null,
            canNext: Boolean? = null,
        ) {
            if (!title.isNullOrBlank()) currentTitle = title.trim()
            if (isPlaying != null) currentPlaying = isPlaying
            PipRemoteActionsHelper.updateState(
                title = currentTitle,
                isPlaying = currentPlaying,
                canPrev = canPrev,
                canNext = canNext,
            )
            if (!isRunning) return
            try {
                val intent = Intent(context, PipTaskMonitorService::class.java).apply {
                    action = ACTION_UPDATE
                    putExtra(EXTRA_TITLE, currentTitle)
                    putExtra(EXTRA_PLAYING, currentPlaying)
                    if (canPrev != null) putExtra(EXTRA_CAN_PREV, canPrev)
                    if (canNext != null) putExtra(EXTRA_CAN_NEXT, canNext)
                }
                context.startService(intent)
            } catch (_: Throwable) {}
        }

        fun stop(context: Context) {
            if (!isRunning) {
                try {
                    context.stopService(Intent(context, PipTaskMonitorService::class.java))
                } catch (_: Throwable) {}
                return
            }
            try {
                val intent = Intent(context, PipTaskMonitorService::class.java).apply {
                    action = ACTION_STOP
                }
                context.startService(intent)
            } catch (_: Throwable) {
                try {
                    context.stopService(Intent(context, PipTaskMonitorService::class.java))
                } catch (_: Throwable) {}
            }
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        intent?.getStringExtra(EXTRA_TITLE)?.takeIf { it.isNotBlank() }?.let { currentTitle = it }
        if (intent?.hasExtra(EXTRA_PLAYING) == true) {
            currentPlaying = intent.getBooleanExtra(EXTRA_PLAYING, currentPlaying)
        }
        val canPrev = if (intent?.hasExtra(EXTRA_CAN_PREV) == true) intent.getBooleanExtra(EXTRA_CAN_PREV, false) else null
        val canNext = if (intent?.hasExtra(EXTRA_CAN_NEXT) == true) intent.getBooleanExtra(EXTRA_CAN_NEXT, false) else null
        PipRemoteActionsHelper.updateState(title = currentTitle, isPlaying = currentPlaying, canPrev = canPrev, canNext = canNext)
        if (intent?.action == ACTION_STOP) {
            shutdownService()
            return START_NOT_STICKY
        }
        if (PipRemoteActionsHelper.dispatchControlAction(intent?.action)) {
            currentPlaying = PipRemoteActionsHelper.isPlaying
            MainActivity.refreshActivePipParams()
        }

        ensureChannel()
        val notif = buildNotification()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFICATION_ID, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
            } else {
                startForeground(NOTIFICATION_ID, notif)
            }
            isRunning = true
            if (currentPlaying) acquireLocks() else releaseLocks()
        } catch (_: Throwable) {
            isRunning = false
            releaseLocks()
            stopSelf()
            return START_NOT_STICKY
        }
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        shutdownService()
        super.onTimeout(startId, fgsType)
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        MainActivity.forceClosePipOnTaskRemoved()
        shutdownService()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        releaseLocks()
        isRunning = false
        super.onDestroy()
    }

    private fun shutdownService() {
        releaseLocks()
        isRunning = false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        val ch = NotificationChannel(
            CHANNEL_ID,
            "小窗播放保活",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "在系统画中画或悬浮小窗播放期间保持流畅运行"
            setShowBadge(false)
            enableVibration(false)
            setSound(null, null)
        }
        nm.createNotificationChannel(ch)
    }

    private fun buildNotification(): Notification {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val piFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val pendingIntent = PendingIntent.getActivity(this, 0, launchIntent, piFlags)
        val statusText = if (currentPlaying) "正在小窗播放，点击返回" else "小窗已暂停，点击返回"
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val mediaStyle = Notification.MediaStyle().setShowActionsInCompactView(0, 1, 2)
        AgentBridge.getMediaSessionToken()?.let { mediaStyle.setMediaSession(it) }
        builder
            .setSmallIcon(applicationInfo.icon)
            .setContentTitle(currentTitle)
            .setContentText(statusText)
            .setContentIntent(pendingIntent)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setStyle(mediaStyle)
            .setOngoing(currentPlaying)
            .setOnlyAlertOnce(true)
        PipRemoteActionsHelper.buildNotificationActions(this).forEach { builder.addAction(it) }
        return builder.build()
    }

    private fun acquireLocks() {
        try {
            if (wakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                wakeLock = pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "deepcloud:PipKeepalive")
                wakeLock?.setReferenceCounted(false)
            }
            wakeLock?.acquire(WAKELOCK_TIMEOUT_MS)
        } catch (_: Throwable) {}
        try {
            if (wifiLock == null) {
                val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                } else {
                    @Suppress("DEPRECATION")
                    WifiManager.WIFI_MODE_FULL_HIGH_PERF
                }
                wifiLock = wm?.createWifiLock(mode, "deepcloud:PipWifiKeepalive")
                wifiLock?.setReferenceCounted(false)
            }
            if (wifiLock?.isHeld == false) wifiLock?.acquire()
        } catch (_: Throwable) {}
    }

    private fun releaseLocks() {
        try {
            if (wakeLock?.isHeld == true) wakeLock?.release()
        } catch (_: Throwable) {}
        try {
            if (wifiLock?.isHeld == true) wifiLock?.release()
        } catch (_: Throwable) {}
    }
}
