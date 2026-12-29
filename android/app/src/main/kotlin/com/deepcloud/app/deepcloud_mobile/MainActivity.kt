package com.deepcloud.app.deepcloud_mobile

import android.Manifest
import android.app.PictureInPictureParams
import android.app.UiModeManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.WindowManager
import androidx.annotation.RequiresApi
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import com.deepcloud.app.deepcloud_mobile.agent.AgentBridge
import com.deepcloud.app.deepcloud_mobile.node.AndroidNodeBridge
import com.deepcloud.app.deepcloud_mobile.player.HikerCompatPlayerPlugin
import com.deepcloud.app.deepcloud_mobile.thunder.ThunderBridge
import com.deepcloud.app.deepcloud_mobile.tvbox.NativeBytecodeBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

class MainActivity : FlutterActivity() {
    companion object {
        @Volatile
        private var activeInstance: WeakReference<MainActivity>? = null

        fun dispatchPipActionToDart(command: String) {
            val activity = activeInstance?.get() ?: return
            activity.runOnUiThread { activity.pipChannel?.invokeMethod("onSystemPipAction", command) }
        }

        fun refreshActivePipParams() {
            val activity = activeInstance?.get() ?: return
            activity.runOnUiThread { activity.updateAutoPipParams(activity.autoPipOnLeave) }
        }

        fun forceClosePipOnTaskRemoved() {
            AgentBridge.release()
            val activity = activeInstance?.get() ?: return
            activity.runOnUiThread {
                try {
                    activity.autoPipOnLeave = false
                    activity.updateAutoPipParams(false)
                    if (!activity.isFinishing && !activity.isDestroyed) {
                        activity.finishAndRemoveTask()
                    }
                } catch (_: Throwable) {}
            }
        }
    }

    private var pipChannel: MethodChannel? = null
    private var windowChannel: MethodChannel? = null
    private var hikerCompatPlayerPlugin: HikerCompatPlayerPlugin? = null
    private var pipControlReceiver: BroadcastReceiver? = null
    private var autoPipOnLeave: Boolean = false
    private var pipAspectWidth: Int = 16
    private var pipAspectHeight: Int = 9
    private var isActivityStarted: Boolean = false
    private var isActivityResumed: Boolean = false
    private var lastReportedPipState: Boolean = false
    private val mainHandler = Handler(Looper.getMainLooper())
    private val dismissCheckRunnable = Runnable {
        val currentlyInPip = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode
        if (!currentlyInPip && !isActivityResumed && !isActivityStarted && !isFinishing && !isDestroyed) {
            pipChannel?.invokeMethod("onSystemPipDismissed", null)
        }
    }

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
                "isInSystemPip" -> {
                    val inPip = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode
                    lastReportedPipState = inPip
                    result.success(inPip)
                }
                "setAutoPipOnLeave" -> {
                    autoPipOnLeave = call.argument<Boolean>("enabled") ?: false
                    updateAutoPipParams(autoPipOnLeave)
                    syncPipTaskMonitorService()
                    result.success(true)
                }
                "enterSystemPip" -> {
                    val w = (call.argument<Int>("width") ?: 16).coerceAtLeast(1)
                    val h = (call.argument<Int>("height") ?: 9).coerceAtLeast(1)
                    pipAspectWidth = w
                    pipAspectHeight = h
                    val entered = tryEnterSystemPip(w, h)
                    if (entered) {
                        startPipTaskMonitorService()
                    }
                    result.success(entered)
                }
                "updateKeepaliveMeta" -> {
                    val title = call.argument<String>("title")
                    val playing = call.argument<Boolean>("isPlaying")
                    val canPrev = call.argument<Boolean>("canPrev")
                    val canNext = call.argument<Boolean>("canNext")
                    PipTaskMonitorService.updateMetadata(this, title, playing, canPrev, canNext)
                    if (autoPipOnLeave || (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode)) {
                        updateAutoPipParams(autoPipOnLeave)
                    }
                    result.success(true)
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
                "getSystemProxy" -> {
                    result.success(resolveAndroidSystemProxy())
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
                                "sdkInt" to Build.VERSION.SDK_INT,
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
                "getNetworkStatus" -> {
                    try {
                        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                        var isConnected = false
                        var isWifiOrEthernet = false
                        var isMetered = false
                        if (cm != null) {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                                val net = cm.activeNetwork
                                val caps = if (net != null) cm.getNetworkCapabilities(net) else null
                                if (caps != null && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) {
                                    isConnected = true
                                    isWifiOrEthernet = caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                                        caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) ||
                                        caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
                                    isMetered = !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) &&
                                        !caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) &&
                                        !caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
                                }
                            } else {
                                @Suppress("DEPRECATION")
                                val info = cm.activeNetworkInfo
                                @Suppress("DEPRECATION")
                                if (info != null && info.isConnected) {
                                    isConnected = true
                                    @Suppress("DEPRECATION")
                                    isWifiOrEthernet = info.type == ConnectivityManager.TYPE_WIFI ||
                                        info.type == ConnectivityManager.TYPE_ETHERNET
                                    isMetered = !isWifiOrEthernet
                                }
                            }
                        }
                        result.success(
                            mapOf(
                                "isConnected" to isConnected,
                                "isWifiOrEthernet" to isWifiOrEthernet,
                                "isMetered" to isMetered
                            )
                        )
                    } catch (_: Throwable) {
                        result.success(mapOf("isConnected" to true, "isWifiOrEthernet" to false, "isMetered" to false))
                    }
                }
                else -> result.notImplemented()
            }
        }

        NativeBytecodeBridge.registerWith(flutterEngine.dartExecutor.binaryMessenger, this)

        hikerCompatPlayerPlugin?.release()
        hikerCompatPlayerPlugin = HikerCompatPlayerPlugin(
            flutterEngine.dartExecutor.binaryMessenger,
            flutterEngine.renderer,
            applicationContext
        ).also { it.register() }

        ThunderBridge.registerWith(flutterEngine.dartExecutor.binaryMessenger, this)
        OsControlsBridge.registerWith(flutterEngine.dartExecutor.binaryMessenger, this)
        AgentBridge.registerWith(flutterEngine.dartExecutor.binaryMessenger, this)
        AndroidMediaStoreBridge.registerWith(flutterEngine.dartExecutor.binaryMessenger, this)
        AndroidTtsBridge.registerWith(flutterEngine.dartExecutor.binaryMessenger, this)
        AndroidStoragePermissionBridge.registerWith(flutterEngine.dartExecutor.binaryMessenger, this)
        AndroidApkInstaller.registerWith(flutterEngine.dartExecutor.binaryMessenger, this)
        AndroidJavaBridge.registerWith(flutterEngine.dartExecutor.binaryMessenger, this)
        AndroidNodeBridge.registerWith(flutterEngine.dartExecutor.binaryMessenger, this)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "deepcloud/lan_service").setMethodCallHandler { call, result ->
            when (call.method) {
                "startKeepalive" -> {
                    val port = call.argument<Int>("port") ?: 19898
                    val owner = call.argument<String>("owner") ?: LanKeepaliveService.DEFAULT_OWNER
                    requestPostNotificationIfNeeded()
                    LanKeepaliveService.start(this, port, owner)
                    result.success(LanKeepaliveService.isRunning)
                }
                "stopKeepalive" -> {
                    val owner = call.argument<String>("owner") ?: LanKeepaliveService.DEFAULT_OWNER
                    LanKeepaliveService.stop(this, owner)
                    result.success(true)
                }
                "isKeepaliveRunning" -> result.success(LanKeepaliveService.isRunning)
                "isIgnoringBatteryOptimizations" -> {
                    val pm = getSystemService(Context.POWER_SERVICE) as? android.os.PowerManager
                    val ignoring = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) pm?.isIgnoringBatteryOptimizations(packageName) == true else true
                    result.success(ignoring)
                }
                "openBatteryOptimizationSettings" -> {
                    val opened = try {
                        val intent = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) }
                        startActivity(intent); true
                    } catch (_: Throwable) { false }
                    result.success(opened)
                }
                "isForeground" -> result.success(isActivityResumed)
                "notifyPairingRequest" -> {
                    val clientName = call.argument<String>("clientName") ?: "局域网设备"
                    LanKeepaliveService.notifyPairingRequest(this, clientName)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun requestPostNotificationIfNeeded() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.POST_NOTIFICATIONS), 19897)
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        activeInstance = WeakReference(this)
        pipControlReceiver = PipRemoteActionsHelper.registerReceiver(this) { act ->
            if (PipRemoteActionsHelper.dispatchControlAction(act, pipChannel)) {
                PipTaskMonitorService.updateMetadata(this, PipRemoteActionsHelper.title, PipRemoteActionsHelper.isPlaying)
                updateAutoPipParams(autoPipOnLeave)
            }
        }
        applyDisplayCutoutSymmetry()
        AgentBridge.handleIncomingIntent(intent, this)
    }

    override fun onStart() {
        super.onStart(); isActivityStarted = true; mainHandler.removeCallbacks(dismissCheckRunnable)
    }

    override fun onResume() {
        super.onResume(); isActivityResumed = true; mainHandler.removeCallbacks(dismissCheckRunnable)
        applyDisplayCutoutSymmetry(); syncActualPipStateOnResume()
    }

    override fun onPause() { isActivityResumed = false; super.onPause() }
    override fun onStop() { isActivityStarted = false; super.onStop() }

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
        AgentBridge.handleIncomingIntent(intent, this)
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
        mainHandler.removeCallbacks(dismissCheckRunnable)
        pipControlReceiver?.let { try { unregisterReceiver(it) } catch (_: Throwable) {} }
        pipControlReceiver = null
        stopPipTaskMonitorService()
        if (activeInstance?.get() === this) {
            activeInstance = null
        }
        hikerCompatPlayerPlugin?.release()
        hikerCompatPlayerPlugin = null
        AndroidStoragePermissionBridge.release()
        AndroidJavaBridge.release()
        AndroidTtsBridge.release()
        AndroidMediaStoreBridge.release()
        AgentBridge.release()
        super.onDestroy()
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun buildPipParams(width: Int, height: Int, autoEnter: Boolean): PictureInPictureParams =
        PipRemoteActionsHelper.buildPipParams(this, width, height, autoEnter)

    private fun updateAutoPipParams(enabled: Boolean) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        if (!packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)) return
        try {
            setPictureInPictureParams(buildPipParams(pipAspectWidth, pipAspectHeight, enabled))
        } catch (_: Throwable) {}
    }

    private fun startPipTaskMonitorService() {
        val currentlyInPip = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode
        if (!isActivityStarted && !isActivityResumed && !currentlyInPip) return
        PipTaskMonitorService.start(this)
    }

    private fun stopPipTaskMonitorService() {
        PipTaskMonitorService.stop(this)
    }

    private fun syncPipTaskMonitorService() {
        val currentlyInPip = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode
        if (autoPipOnLeave || currentlyInPip) {
            startPipTaskMonitorService()
        } else {
            stopPipTaskMonitorService()
        }
    }

    private fun syncActualPipStateOnResume() {
        val currentlyInPip = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode
        if (lastReportedPipState && !currentlyInPip) {
            lastReportedPipState = false
            pipChannel?.invokeMethod("onSystemPipChanged", false)
        }
        syncPipTaskMonitorService()
    }

    private fun tryEnterSystemPip(width: Int, height: Int): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        if (isFinishing || isDestroyed) return false
        if (!packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)) return false
        return try {
            enterPictureInPictureMode(buildPipParams(width, height, autoPipOnLeave))
        } catch (_: Throwable) {
            false
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (autoPipOnLeave && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !isFinishing && !isDestroyed) {
            if (!isInPictureInPictureMode) {
                if (tryEnterSystemPip(pipAspectWidth, pipAspectHeight)) {
                    startPipTaskMonitorService()
                }
            }
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        lastReportedPipState = isInPictureInPictureMode
        pipChannel?.invokeMethod("onSystemPipChanged", isInPictureInPictureMode)
        if (isInPictureInPictureMode) {
            mainHandler.removeCallbacks(dismissCheckRunnable)
            startPipTaskMonitorService()
        } else {
            syncPipTaskMonitorService()
            mainHandler.removeCallbacks(dismissCheckRunnable)
            mainHandler.postDelayed(dismissCheckRunnable, 550L)
        }
    }

    private fun resolveAndroidSystemProxy(): String? {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                val proxyInfo = cm?.defaultProxy
                    ?: cm?.activeNetwork?.let { cm.getLinkProperties(it)?.httpProxy }
                val host = proxyInfo?.host?.trim()
                val port = proxyInfo?.port ?: -1
                if (!host.isNullOrEmpty() && port > 0) {
                    return "PROXY $host:$port"
                }
            }
            val propHost = System.getProperty("https.proxyHost")?.trim()
                ?.takeIf { it.isNotEmpty() }
                ?: System.getProperty("http.proxyHost")?.trim()?.takeIf { it.isNotEmpty() }
            val propPort = System.getProperty("https.proxyPort")?.toIntOrNull()
                ?: System.getProperty("http.proxyPort")?.toIntOrNull()
            if (!propHost.isNullOrEmpty() && propPort != null && propPort > 0) {
                "PROXY $propHost:$propPort"
            } else {
                null
            }
        } catch (_: Throwable) {
            null
        }
    }
}
