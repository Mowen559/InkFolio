package com.deepcloud.app.deepcloud_mobile.node

import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.util.concurrent.Executors

/**
 * 中立 Android Node.js (`nodejs-mobile` libnode.so) 原生沙箱宿主通道。
 * 优先加载 APK `nativeLibraryDir/libnode.so`，其次探测外部导入到应用沙箱的 `libnode.so`。
 */
class AndroidNodeBridge(private val context: Context) : MethodChannel.MethodCallHandler {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newCachedThreadPool()

    companion object {
        private const val CHANNEL_NAME = "deepcloud/node_runtime"

        @Volatile
        private var nativeLibLoaded = false

        @Synchronized
        private fun ensureBridgeLoaded(): Boolean {
            if (nativeLibLoaded) return true
            return try {
                System.loadLibrary("catvod_node_bridge")
                nativeLibLoaded = true
                true
            } catch (_: Throwable) {
                false
            }
        }

        fun registerWith(messenger: BinaryMessenger, context: Context): MethodChannel {
            val channel = MethodChannel(messenger, CHANNEL_NAME)
            channel.setMethodCallHandler(AndroidNodeBridge(context.applicationContext))
            return channel
        }
    }

    private external fun nativeProbeNode(path: String, isAppNativeDir: Boolean): String
    private external fun nativeStartNode(path: String, isAppNativeDir: Boolean, args: Array<String>): String
    private external fun nativeGetStatus(): String

    private fun resolveCandidate(customPath: String?): Pair<File?, Boolean> {
        val nativeDir = context.applicationInfo.nativeLibraryDir
        if (!nativeDir.isNullOrBlank()) {
            val bundled = File(nativeDir, "libnode.so")
            if (bundled.isFile && bundled.length() > 0L) {
                return bundled to true
            }
        }
        val clean = customPath?.trim().orEmpty()
        if (clean.isNotEmpty()) {
            val customFile = File(clean)
            if (customFile.isFile && customFile.length() > 0L) {
                return customFile to false
            }
        }
        return null to false
    }

    private fun parseJsonMap(raw: String): MutableMap<String, Any?> {
        val obj = JSONObject(raw)
        val out = mutableMapOf<String, Any?>()
        val keys = obj.keys()
        while (keys.hasNext()) {
            val key = keys.next()
            val value = obj.get(key)
            out[key] = if (value == JSONObject.NULL) null else value
        }
        return out
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getAbiInfo" -> {
                val abis = Build.SUPPORTED_ABIS?.toList() ?: emptyList()
                result.success(
                    mapOf(
                        "primaryAbi" to (abis.firstOrNull() ?: ""),
                        "supportedAbis" to abis,
                        "nativeLibraryDir" to (context.applicationInfo.nativeLibraryDir ?: ""),
                        "sdkInt" to Build.VERSION.SDK_INT,
                    )
                )
            }
            "probeNode" -> {
                val customPath = call.argument<String>("customPath")
                executor.execute {
                    val reply = buildProbeResult(customPath)
                    mainHandler.post { result.success(reply) }
                }
            }
            "startHost" -> {
                val customPath = call.argument<String>("customPath")
                val rawArgs = call.argument<List<Any?>>("args")?.map { "${it ?: ""}" } ?: listOf("node")
                executor.execute {
                    val reply = startHostInternal(customPath, rawArgs.toTypedArray())
                    mainHandler.post { result.success(reply) }
                }
            }
            "status" -> {
                executor.execute {
                    val reply = if (ensureBridgeLoaded()) {
                        parseJsonMap(nativeGetStatus())
                    } else {
                        mapOf("running" to false, "started" to false, "path" to "", "error" to "JNI bridge unavailable")
                    }
                    mainHandler.post { result.success(reply) }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun buildProbeResult(customPath: String?): Map<String, Any?> {
        val abis = Build.SUPPORTED_ABIS?.toList() ?: emptyList()
        val primaryAbi = abis.firstOrNull() ?: ""
        val (candidate, isAppNativeDir) = resolveCandidate(customPath)
        if (candidate == null) {
            return mapOf(
                "ok" to true,
                "available" to false,
                "loadable" to false,
                "hasNodeStart" to false,
                "source" to "none",
                "path" to (customPath?.trim().orEmpty()),
                "primaryAbi" to primaryAbi,
                "sdkInt" to Build.VERSION.SDK_INT,
                "isSelinuxWxDenied" to false,
                "error" to "",
            )
        }
        if (!ensureBridgeLoaded()) {
            return mapOf(
                "ok" to false,
                "available" to false,
                "loadable" to false,
                "hasNodeStart" to false,
                "source" to if (isAppNativeDir) "apk_jniLibs" else "sandbox",
                "path" to candidate.absolutePath,
                "primaryAbi" to primaryAbi,
                "sdkInt" to Build.VERSION.SDK_INT,
                "isSelinuxWxDenied" to false,
                "error" to "catvod_node_bridge JNI library failed to load",
            )
        }
        val map = parseJsonMap(nativeProbeNode(candidate.absolutePath, isAppNativeDir))
        val loadable = map["loadable"] == true
        map["available"] = loadable
        map["source"] = if (isAppNativeDir) "apk_jniLibs" else "sandbox"
        map["primaryAbi"] = primaryAbi
        map["sdkInt"] = Build.VERSION.SDK_INT
        return map
    }

    private fun startHostInternal(customPath: String?, args: Array<String>): Map<String, Any?> {
        val (candidate, isAppNativeDir) = resolveCandidate(customPath)
        if (candidate == null) {
            return mapOf("ok" to false, "started" to false, "isSelinuxWxDenied" to false, "error" to "未找到 libnode.so")
        }
        if (!ensureBridgeLoaded()) {
            return mapOf("ok" to false, "started" to false, "isSelinuxWxDenied" to false, "error" to "JNI bridge 未就绪")
        }
        val map = parseJsonMap(nativeStartNode(candidate.absolutePath, isAppNativeDir, args))
        map["source"] = if (isAppNativeDir) "apk_jniLibs" else "sandbox"
        return map
    }
}
