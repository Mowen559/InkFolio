package com.deepcloud.app.deepcloud_mobile

import android.app.PictureInPictureParams
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import android.util.Rational
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pipChannel: MethodChannel? = null
    private var autoPipOnLeave: Boolean = false
    private var pipAspectWidth: Int = 16
    private var pipAspectHeight: Int = 9

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        pipChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "deepcloud/pip")
        pipChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "isSystemPipSupported" -> {
                    val supported = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                        packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
                    result.success(supported)
                }
                "setAutoPipOnLeave" -> {
                    autoPipOnLeave = call.argument<Boolean>("enabled") ?: false
                    result.success(true)
                }
                "enterSystemPip" -> {
                    val w = (call.argument<Int>("width") ?: 16).coerceAtLeast(1)
                    val h = (call.argument<Int>("height") ?: 9).coerceAtLeast(1)
                    pipAspectWidth = w
                    pipAspectHeight = h
                    result.success(tryEnterSystemPip(w, h))
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun tryEnterSystemPip(width: Int, height: Int): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        if (!packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)) return false
        return try {
            val safeW = width.coerceAtLeast(1)
            val safeH = height.coerceAtLeast(1)
            val params = PictureInPictureParams.Builder()
                .setAspectRatio(Rational(safeW, safeH))
                .build()
            enterPictureInPictureMode(params)
        } catch (_: Throwable) {
            false
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (autoPipOnLeave && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            if (!isInPictureInPictureMode) {
                tryEnterSystemPip(pipAspectWidth, pipAspectHeight)
            }
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        pipChannel?.invokeMethod("onSystemPipChanged", isInPictureInPictureMode)
    }
}
