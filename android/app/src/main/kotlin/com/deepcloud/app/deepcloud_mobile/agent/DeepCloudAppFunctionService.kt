package com.deepcloud.app.deepcloud_mobile.agent

import android.content.Intent
import android.net.Uri
import android.os.CancellationSignal
import android.os.OutcomeReceiver
import android.app.appfunctions.AppFunctionException
import android.app.appfunctions.AppFunctionService
import android.app.appfunctions.ExecuteAppFunctionRequest
import android.app.appfunctions.ExecuteAppFunctionResponse
import android.app.appsearch.GenericDocument
import android.content.pm.SigningInfo
import androidx.annotation.RequiresApi
import com.deepcloud.app.deepcloud_mobile.MainActivity
import org.json.JSONObject

/**
 * Android 16 (API 36+) 原生 AppFunctionService 桥接实现
 * 低版本设备 (minSdk 21 ~ API 35) 不会实例化此 Service，确保 100% 向后兼容
 */
@RequiresApi(36)
class DeepCloudAppFunctionService : AppFunctionService() {

    override fun onExecuteFunction(
        request: ExecuteAppFunctionRequest,
        callingPackage: String,
        callingPackageSigningInfo: SigningInfo,
        cancellationSignal: CancellationSignal,
        callback: OutcomeReceiver<ExecuteAppFunctionResponse, AppFunctionException>,
    ) {
        val tool = normalizeToolName(request.functionIdentifier)
        val args = extractParameters(request.parameters)

        if (cancellationSignal.isCanceled) {
            callback.onError(AppFunctionException(AppFunctionException.ERROR_CANCELLED, "Request cancelled"))
            return
        }

        val dartResult = AgentBridge.invokeDartAgentSync(tool, args)
        if (dartResult != null) {
            val json = JSONObject(dartResult).toString()
            val doc = GenericDocument.Builder<GenericDocument.Builder<*>>(
                "deepcloud",
                tool,
                "AppFunctionResult",
            ).setPropertyString(ExecuteAppFunctionResponse.PROPERTY_RETURN_VALUE, json).build()
            callback.onResult(ExecuteAppFunctionResponse(doc))
            return
        }

        // 若 Flutter 引擎尚未拉起且调用属于 UI 动作，则通过 DeepLink 冷启动拉起主界面排队执行
        val deepLinkUri = buildFallbackDeepLink(tool, args)
        if (deepLinkUri != null) {
            val launchIntent = Intent(Intent.ACTION_VIEW, deepLinkUri, this, MainActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            }
            startActivity(launchIntent)
            val queuedJson = JSONObject(mapOf("status" to "QUEUED", "tool" to tool)).toString()
            val doc = GenericDocument.Builder<GenericDocument.Builder<*>>(
                "deepcloud",
                tool,
                "AppFunctionResult",
            ).setPropertyString(ExecuteAppFunctionResponse.PROPERTY_RETURN_VALUE, queuedJson).build()
            callback.onResult(ExecuteAppFunctionResponse(doc))
            return
        }

        callback.onError(
            AppFunctionException(
                AppFunctionException.ERROR_APP_UNKNOWN_ERROR,
                "DeepCloud Dart engine is not active for headless tool: $tool",
            ),
        )
    }

    private fun normalizeToolName(identifier: String): String {
        val trimmed = identifier.trim()
        val dotIdx = trimmed.lastIndexOf('.')
        return if (dotIdx >= 0 && dotIdx + 1 < trimmed.length) {
            trimmed.substring(dotIdx + 1)
        } else {
            trimmed
        }
    }

    private fun extractParameters(params: GenericDocument): Map<String, Any?> {
        val out = HashMap<String, Any?>()
        for (name in params.propertyNames) {
            val strVal = params.getPropertyString(name)
            if (strVal != null) {
                out[name] = strVal
            } else {
                out[name] = params.getProperty(name)
            }
        }
        return out
    }

    private fun buildFallbackDeepLink(tool: String, args: Map<String, Any?>): Uri? {
        val builder = Uri.Builder().scheme("deepcloud").authority("agent").appendPath(tool)
        var supported = false
        when (tool) {
            "open_search", "switch_rule", "scroll_view", "navigate", "play_episode", "toggle_favorite", "resume_history" -> {
                supported = true
                args.forEach { (k, v) ->
                    if (v != null) builder.appendQueryParameter(k, v.toString())
                }
            }
        }
        return if (supported) builder.build() else null
    }
}
