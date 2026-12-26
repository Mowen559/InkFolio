package com.deepcloud.app.deepcloud_mobile

import android.app.Activity
import android.os.Build
import android.provider.Settings
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** 原生系统主题强调色（Android 12+）与 Activity 窗口亮度控制桥 (`com.deepcloud/os_controls`)。 */
object OsControlsBridge {
    private const val CHANNEL = "com.deepcloud/os_controls"

    fun registerWith(messenger: BinaryMessenger, activity: Activity) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getAccentColor" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        try {
                            val colorInt = ContextCompat.getColor(activity, android.R.color.system_accent1_500)
                            result.success(colorInt.toLong() and 0xFFFFFFFFL)
                        } catch (_: Throwable) {
                            result.success(null)
                        }
                    } else {
                        result.success(null)
                    }
                }
                "getBrightness" -> {
                    try {
                        val lp = activity.window.attributes
                        val raw = if (lp.screenBrightness >= 0f) {
                            lp.screenBrightness
                        } else {
                            val sys = Settings.System.getInt(activity.contentResolver, Settings.System.SCREEN_BRIGHTNESS, 180)
                            sys / 255f
                        }
                        result.success(raw.coerceIn(0.05f, 1.0f).toDouble())
                    } catch (e: Throwable) {
                        result.error("BRIGHTNESS_ERROR", e.message, null)
                    }
                }
                "setBrightness" -> {
                    try {
                        val target = (call.argument<Number>("brightness")?.toFloat() ?: 0.8f).coerceIn(0.05f, 1.0f)
                        activity.runOnUiThread {
                            val lp = activity.window.attributes
                            lp.screenBrightness = target
                            activity.window.attributes = lp
                        }
                        result.success(null)
                    } catch (e: Throwable) {
                        result.error("BRIGHTNESS_ERROR", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
