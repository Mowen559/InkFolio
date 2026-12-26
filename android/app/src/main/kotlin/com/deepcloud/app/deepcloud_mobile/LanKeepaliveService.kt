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
import androidx.core.app.NotificationCompat
import java.util.concurrent.ConcurrentHashMap

/**
 * 局域网协同与 MCP 共享前台保活服务（dataSync）：
 * 通过 owner 引用计数共存管理 `:19898` 协同 RPC、`:18100` MCP 与可选 `:52020` 兼容服务。
 */
class LanKeepaliveService : Service() {
    companion object {
        const val ACTION_START = "com.deepcloud.app.ACTION_START_LAN_KEEPALIVE"
        const val ACTION_STOP = "com.deepcloud.app.ACTION_STOP_LAN_KEEPALIVE"
        const val EXTRA_PORT = "port"
        const val EXTRA_OWNER = "owner"
        const val DEFAULT_OWNER = "lan_rpc"
        private const val CHANNEL_ID = "deepcloud_lan_keepalive"
        private const val PAIR_CHANNEL_ID = "deepcloud_lan_pairing"
        private const val NOTIFICATION_ID = 19898
        private const val PAIR_NOTIFICATION_ID = 19899

        @Volatile
        var isRunning: Boolean = false
            private set

        private val activeOwners = ConcurrentHashMap<String, Int>()

        fun start(context: Context, port: Int, owner: String = DEFAULT_OWNER) {
            val key = owner.trim().ifEmpty { DEFAULT_OWNER }
            activeOwners[key] = port
            val intent = Intent(context, LanKeepaliveService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_PORT, port)
                putExtra(EXTRA_OWNER, key)
            }
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (_: Throwable) {}
        }

        fun stop(context: Context, owner: String = DEFAULT_OWNER) {
            val key = owner.trim().ifEmpty { DEFAULT_OWNER }
            activeOwners.remove(key)
            if (activeOwners.isNotEmpty()) {
                val intent = Intent(context, LanKeepaliveService::class.java).apply {
                    action = ACTION_START
                }
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        context.startForegroundService(intent)
                    } else {
                        context.startService(intent)
                    }
                } catch (_: Throwable) {}
                return
            }
            try {
                context.stopService(Intent(context, LanKeepaliveService::class.java))
            } catch (_: Throwable) {}
            isRunning = false
        }

        fun activeOwnerSummary(): Map<String, Int> = HashMap(activeOwners)

        fun formatSummaryText(owners: Map<String, Int> = activeOwners): String {
            if (owners.isEmpty()) return "后台网络服务运行中"
            val parts = mutableListOf<String>()
            owners["mcp"]?.let { parts.add("MCP :$it") }
            owners["hiker_52020"]?.let { parts.add("兼容 :$it") }
            owners["lan_rpc"]?.let { parts.add("协同 :$it") }
            for ((k, v) in owners) {
                if (k != "mcp" && k != "hiker_52020" && k != "lan_rpc") parts.add("$k :$v")
            }
            return "${parts.joinToString(" · ")} · 后台持续保持连接"
        }

        fun notifyPairingRequest(context: Context, clientName: String) {
            try {
                val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    val ch = NotificationChannel(
                        PAIR_CHANNEL_ID,
                        "局域网配对请求",
                        NotificationManager.IMPORTANCE_HIGH
                    ).apply { description = "桌面或 TV 请求与本机配对时提醒" }
                    nm.createNotificationChannel(ch)
                }
                val tapIntent = Intent(context, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                }
                val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
                val pi = PendingIntent.getActivity(context, 19899, tapIntent, piFlags)
                val notif = NotificationCompat.Builder(context, PAIR_CHANNEL_ID)
                    .setSmallIcon(R.mipmap.ic_launcher)
                    .setContentTitle("收到局域网协同配对请求")
                    .setContentText("「$clientName」请求配对，请点按打开墨海并确认")
                    .setPriority(NotificationCompat.PRIORITY_HIGH)
                    .setAutoCancel(true)
                    .setContentIntent(pi)
                    .build()
                nm.notify(PAIR_NOTIFICATION_ID, notif)
            } catch (_: Throwable) {}
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val owner = intent?.getStringExtra(EXTRA_OWNER)?.trim()?.ifEmpty { DEFAULT_OWNER }
        if (intent?.action == ACTION_STOP) {
            if (owner != null) activeOwners.remove(owner) else activeOwners.clear()
            if (activeOwners.isEmpty()) {
                shutdownService()
                return START_NOT_STICKY
            }
        } else if (intent != null && intent.hasExtra(EXTRA_PORT) && owner != null) {
            activeOwners[owner] = intent.getIntExtra(EXTRA_PORT, 19898)
        }
        ensureChannel()
        val notif = buildNotification()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFICATION_ID, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else {
                startForeground(NOTIFICATION_ID, notif)
            }
            acquireLocks()
            isRunning = true
        } catch (_: Throwable) {
            isRunning = false
        }
        return START_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        shutdownService()
        super.onTimeout(startId, fgsType)
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        shutdownService()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        releaseLocks()
        isRunning = false
        super.onDestroy()
    }

    private fun shutdownService() {
        activeOwners.clear()
        releaseLocks()
        isRunning = false
        stopForegroundCompat()
        stopSelf()
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            val channel = NotificationChannel(
                CHANNEL_ID,
                "MCP 与局域网后台保活",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "保持 AI MCP 网关与局域网协同服务在后台持续可用"
                setShowBadge(false)
            }
            nm.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
        val pi = PendingIntent.getActivity(this, 19898, openIntent, piFlags)
        val hasMcp = activeOwners.containsKey("mcp")
        val title = if (hasMcp) "墨海 MCP 后台服务运行中" else "墨海局域网协同服务运行中"
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(formatSummaryText())
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(pi)
            .build()
    }

    private fun acquireLocks() {
        try {
            if (wakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                wakeLock = pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "deepcloud:LanKeepalive")
                wakeLock?.setReferenceCounted(false)
            }
            // 重新续约，防止长时后台连接 WakeLock 超时释放
            wakeLock?.acquire(6L * 60L * 60L * 1000L)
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
                wifiLock = wm?.createWifiLock(mode, "deepcloud:LanKeepaliveWifi")
                wifiLock?.setReferenceCounted(false)
            }
            if (wifiLock?.isHeld == false) {
                wifiLock?.acquire()
            }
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

    @Suppress("DEPRECATION")
    private fun stopForegroundCompat() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                stopForeground(true)
            }
        } catch (_: Throwable) {}
    }
}
