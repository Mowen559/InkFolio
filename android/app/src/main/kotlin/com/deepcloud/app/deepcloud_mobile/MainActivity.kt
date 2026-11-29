package com.deepcloud.app.deepcloud_mobile

import android.app.PictureInPictureParams
import android.app.UiModeManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.util.Rational
import android.view.WindowManager
import androidx.core.view.WindowCompat
import com.deepcloud.app.deepcloud_mobile.agent.AgentBridge
import com.deepcloud.app.deepcloud_mobile.thunder.ThunderBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pipChannel: MethodChannel? = null
    private var windowChannel: MethodChannel? = null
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

        windowChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "deepcloud/window")
        windowChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "setBrightness" -> {
                    val brightness = call.argument<Double>("brightness") ?: 0.5
                    val lp = window.attributes
                    lp.screenBrightness = brightness.toFloat().coerceIn(0.01f, 1.0f)
                    window.attributes = lp
                    result.success(true)
                }
                "getBrightness" -> {
                    val lp = window.attributes
                    var b = lp.screenBrightness
                    if (b < 0) {
                        b = try {
                            Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS) / 255.0f
                        } catch (_: Throwable) {
                            0.5f
                        }
                    }
                    result.success(b.toDouble())
                }
                "resetBrightness" -> {
                    val lp = window.attributes
                    lp.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                    window.attributes = lp
                    result.success(true)
                }
                "setFullscreen" -> {
                    applyDisplayCutoutSymmetry()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        val deviceChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "deepcloud/device")
        deviceChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getHardwareId" -> {
                    try {
                        val androidId = Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID) ?: ""
                        val hardware = "${Build.MANUFACTURER}_${Build.MODEL}_${androidId}"
                        result.success(hardware)
                    } catch (e: Throwable) {
                        result.error("DEVICE_ERROR", e.message, null)
                    }
                }
                "getDeviceCapabilities" -> {
                    try {
                        val uiModeMgr = getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
                        val configUiTv = (resources.configuration.uiMode and Configuration.UI_MODE_TYPE_MASK) == Configuration.UI_MODE_TYPE_TELEVISION
                        val mgrUiTv = uiModeMgr?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION
                        result.success(
                            mapOf(
                                "isTelevisionUiMode" to (configUiTv || mgrUiTv),
                                "isTelevisionFeature" to packageManager.hasSystemFeature("android.hardware.type.television"),
                                "hasLeanback" to packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK),
                                "hasTouchscreen" to packageManager.hasSystemFeature(PackageManager.FEATURE_TOUCHSCREEN),
                                "hasTelephony" to packageManager.hasSystemFeature(PackageManager.FEATURE_TELEPHONY)
                            )
                        )
                    } catch (e: Throwable) {
                        result.error("DEVICE_CAP_ERROR", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "deepcloud/tvbox_jar")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "checkSupport" -> result.success(
                        mapOf(
                            "supported" to true,
                            "platform" to "android",
                            "sdkInt" to Build.VERSION.SDK_INT
                        )
                    )
                    else -> result.notImplemented()
                }
            }

        ThunderBridge.registerWith(flutterEngine.dartExecutor.binaryMessenger, this)
        AgentBridge.registerWith(flutterEngine.dartExecutor.binaryMessenger, this)
        AndroidMediaStoreBridge.registerWith(flutterEngine.dartExecutor.binaryMessenger, this)
        AndroidTtsBridge.registerWith(flutterEngine.dartExecutor.binaryMessenger, this)
        AndroidStoragePermissionBridge.registerWith(flutterEngine.dartExecutor.binaryMessenger, this)
        AndroidApkInstaller.registerWith(flutterEngine.dartExecutor.binaryMessenger, this)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        applyDisplayCutoutSymmetry()
        AgentBridge.handleIncomingIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        applyDisplayCutoutSymmetry()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        applyDisplayCutoutSymmetry()
    }

    private fun applyDisplayCutoutSymmetry() {
        WindowCompat.setDecorFitsSystemWindows(window, false)
        window.statusBarColor = android.graphics.Color.TRANSPARENT
        window.navigationBarColor = android.graphics.Color.TRANSPARENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isNavigationBarContrastEnforced = false
            window.isStatusBarContrastEnforced = false
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val lp = window.attributes
            if (lp.layoutInDisplayCutoutMode != WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES) {
                lp.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
                window.attributes = lp
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        AgentBridge.handleIncomingIntent(intent)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        if (AndroidMediaStoreBridge.onRequestPermissionsResult(this, requestCode, grantResults)) {
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (AndroidStoragePermissionBridge.onActivityResult(requestCode)) {
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        AndroidStoragePermissionBridge.release()
        AndroidTtsBridge.release()
        AndroidMediaStoreBridge.release()
        AgentBridge.release()
        super.onDestroy()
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
