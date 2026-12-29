package com.deepcloud.app.deepcloud_mobile

import android.app.Notification
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.drawable.Icon
import android.os.Build
import android.util.Rational
import androidx.annotation.RequiresApi
import com.deepcloud.app.deepcloud_mobile.agent.AgentBridge
import io.flutter.plugin.common.MethodChannel

/**
 * Android 系统画中画 (PiP) 原生 3 键 RemoteAction 与 MediaStyle 通知动作助手。
 *
 * 固定按钮顺序：上一集 / 播放·暂停 / 下一集。
 */
object PipRemoteActionsHelper {
    const val ACTION_PREV = "com.deepcloud.pip.CONTROL_PREV"
    const val ACTION_TOGGLE = "com.deepcloud.pip.CONTROL_TOGGLE"
    const val ACTION_NEXT = "com.deepcloud.pip.CONTROL_NEXT"

    private const val REQ_PREV = 42101
    private const val REQ_TOGGLE = 42102
    private const val REQ_NEXT = 42103

    @Volatile
    private var currentTitle: String = "墨海云笈 · 小窗播放中"

    @Volatile
    private var currentPlaying: Boolean = true

    @Volatile
    private var currentCanPrev: Boolean = false

    @Volatile
    private var currentCanNext: Boolean = false

    val title: String get() = currentTitle
    val isPlaying: Boolean get() = currentPlaying
    val canPrev: Boolean get() = currentCanPrev
    val canNext: Boolean get() = currentCanNext

    fun updateState(
        title: String? = null,
        isPlaying: Boolean? = null,
        canPrev: Boolean? = null,
        canNext: Boolean? = null,
    ) {
        if (!title.isNullOrBlank()) currentTitle = title.trim()
        if (isPlaying != null) currentPlaying = isPlaying
        if (canPrev != null) currentCanPrev = canPrev
        if (canNext != null) currentCanNext = canNext
    }

    @RequiresApi(Build.VERSION_CODES.O)
    fun buildPipParams(
        context: Context,
        width: Int,
        height: Int,
        autoEnter: Boolean,
    ): PictureInPictureParams {
        val safeW = width.coerceAtLeast(1)
        val safeH = height.coerceAtLeast(1)
        val builder = PictureInPictureParams.Builder()
            .setAspectRatio(Rational(safeW, safeH))
            .setActions(buildRemoteActions(context))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setAutoEnterEnabled(autoEnter)
            builder.setSeamlessResizeEnabled(true)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && currentTitle.isNotBlank()) {
            builder.setTitle(currentTitle)
        }
        return builder.build()
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun buildRemoteActions(context: Context): List<RemoteAction> {
        val prevAction = RemoteAction(
            Icon.createWithResource(context, R.drawable.ic_pip_prev),
            "上一集",
            "上一集",
            buildBroadcastPendingIntent(context, ACTION_PREV, REQ_PREV),
        ).apply { isEnabled = currentCanPrev }

        val toggleIcon = if (currentPlaying) R.drawable.ic_pip_pause else R.drawable.ic_pip_play
        val toggleLabel = if (currentPlaying) "暂停" else "播放"
        val toggleAction = RemoteAction(
            Icon.createWithResource(context, toggleIcon),
            toggleLabel,
            toggleLabel,
            buildBroadcastPendingIntent(context, ACTION_TOGGLE, REQ_TOGGLE),
        )

        val nextAction = RemoteAction(
            Icon.createWithResource(context, R.drawable.ic_pip_next),
            "下一集",
            "下一集",
            buildBroadcastPendingIntent(context, ACTION_NEXT, REQ_NEXT),
        ).apply { isEnabled = currentCanNext }

        return listOf(prevAction, toggleAction, nextAction)
    }

    fun buildNotificationActions(context: Context): List<Notification.Action> {
        val prev = Notification.Action.Builder(
            Icon.createWithResource(context, R.drawable.ic_pip_prev),
            "上一集",
            buildServicePendingIntent(context, ACTION_PREV, REQ_PREV),
        ).build()

        val toggleIcon = if (currentPlaying) R.drawable.ic_pip_pause else R.drawable.ic_pip_play
        val toggleLabel = if (currentPlaying) "暂停" else "播放"
        val toggle = Notification.Action.Builder(
            Icon.createWithResource(context, toggleIcon),
            toggleLabel,
            buildServicePendingIntent(context, ACTION_TOGGLE, REQ_TOGGLE),
        ).build()

        val next = Notification.Action.Builder(
            Icon.createWithResource(context, R.drawable.ic_pip_next),
            "下一集",
            buildServicePendingIntent(context, ACTION_NEXT, REQ_NEXT),
        ).build()

        return listOf(prev, toggle, next)
    }

    fun dispatchControlAction(action: String?, pipChannel: MethodChannel? = null): Boolean {
        val command = when (action) {
            ACTION_PREV -> "prev"
            ACTION_TOGGLE -> if (currentPlaying) "pause" else "play"
            ACTION_NEXT -> "next"
            else -> return false
        }
        if (command == "play") currentPlaying = true
        if (command == "pause") currentPlaying = false
        AgentBridge.dispatchMediaCommand(command)
        if (pipChannel != null) {
            pipChannel.invokeMethod("onSystemPipAction", command)
        } else {
            MainActivity.dispatchPipActionToDart(command)
        }
        return true
    }

    fun registerReceiver(
        context: Context,
        onAction: (String) -> Unit,
    ): BroadcastReceiver {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(ctx: Context?, intent: Intent?) {
                val act = intent?.action ?: return
                onAction(act)
            }
        }
        val filter = IntentFilter().apply {
            addAction(ACTION_PREV)
            addAction(ACTION_TOGGLE)
            addAction(ACTION_NEXT)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            context.registerReceiver(receiver, filter)
        }
        return receiver
    }

    private fun buildBroadcastPendingIntent(
        context: Context,
        action: String,
        requestCode: Int,
    ): PendingIntent {
        val intent = Intent(action).setPackage(context.packageName)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        return PendingIntent.getBroadcast(context, requestCode, intent, flags)
    }

    private fun buildServicePendingIntent(
        context: Context,
        action: String,
        requestCode: Int,
    ): PendingIntent {
        val intent = Intent(context, PipTaskMonitorService::class.java).apply {
            this.action = action
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        return PendingIntent.getService(context, requestCode, intent, flags)
    }
}
