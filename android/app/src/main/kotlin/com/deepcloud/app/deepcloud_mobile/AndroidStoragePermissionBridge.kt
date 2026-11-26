package com.deepcloud.app.deepcloud_mobile

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Android 11+ 全文件访问权限（MANAGE_EXTERNAL_STORAGE）探测与授权引导桥接器
 *
 * 专职处理 Android API 30+ 环境下读取外置目录中 `.py` / `.js` / `.json` 等非媒体脚本文件的权限检测与系统授权跳转。
 */
object AndroidStoragePermissionBridge {
    private const val CHANNEL_NAME = "deepcloud/storage_permission"
    private const val REQUEST_CODE_MANAGE_STORAGE = 40922

    private var channel: MethodChannel? = null
    private var pendingResult: MethodChannel.Result? = null

    fun registerWith(messenger: BinaryMessenger, activity: Activity) {
        channel?.setMethodCallHandler(null)
        channel = MethodChannel(messenger, CHANNEL_NAME).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasAllFilesAccess" -> result.success(hasAllFilesAccess())
                    "requestAllFilesAccess" -> handleRequestAllFilesAccess(activity, result)
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun hasAllFilesAccess(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return true
        return Environment.isExternalStorageManager()
    }

    private fun handleRequestAllFilesAccess(activity: Activity, result: MethodChannel.Result) {
        if (hasAllFilesAccess()) {
            result.success(true)
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            result.success(true)
            return
        }
        pendingResult?.let { safeSuccess(it, hasAllFilesAccess()) }
        pendingResult = result
        try {
            val intent = Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION).apply {
                data = Uri.parse("package:${activity.packageName}")
            }
            activity.startActivityForResult(intent, REQUEST_CODE_MANAGE_STORAGE)
        } catch (_: Throwable) {
            try {
                val fallback = Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION)
                activity.startActivityForResult(fallback, REQUEST_CODE_MANAGE_STORAGE)
            } catch (_: Throwable) {
                val pending = pendingResult
                pendingResult = null
                if (pending != null) safeSuccess(pending, false)
            }
        }
    }

    fun onActivityResult(requestCode: Int): Boolean {
        if (requestCode != REQUEST_CODE_MANAGE_STORAGE) return false
        val pending = pendingResult
        pendingResult = null
        if (pending != null) safeSuccess(pending, hasAllFilesAccess())
        return true
    }

    fun release() {
        channel?.setMethodCallHandler(null)
        channel = null
        val pending = pendingResult
        pendingResult = null
        if (pending != null) safeSuccess(pending, false)
    }

    private fun safeSuccess(result: MethodChannel.Result, value: Boolean) {
        try {
            result.success(value)
        } catch (_: Throwable) {}
    }
}
