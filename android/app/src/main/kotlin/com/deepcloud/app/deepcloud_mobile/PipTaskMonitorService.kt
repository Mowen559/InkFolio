package com.deepcloud.app.deepcloud_mobile

import android.app.Service
import android.content.Intent
import android.os.IBinder

/**
 * 轻量级任务移除监听器：仅在启用系统画中画或处于系统画中画期间运行。
 * 当用户在手机最近任务界面划掉/删除墨海进程任务时，立即触发清理残留的 PiP 小窗与媒体会话。
 */
class PipTaskMonitorService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        MainActivity.forceClosePipOnTaskRemoved()
        stopSelf()
        super.onTaskRemoved(rootIntent)
    }
}
