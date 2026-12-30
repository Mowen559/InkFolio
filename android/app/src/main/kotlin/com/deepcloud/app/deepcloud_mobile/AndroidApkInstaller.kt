package com.deepcloud.app.deepcloud_mobile

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

object AndroidApkInstaller {
    private const val CHANNEL = "deepcloud/updater"

    fun registerWith(messenger: BinaryMessenger, activity: Activity) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "installApk" -> {
                    val path = call.argument<String>("filePath")
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "filePath is empty", null)
                        return@setMethodCallHandler
                    }
                    result.success(installApk(activity, path))
                }
                "hasInstallPermissionDeclared" -> {
                    result.success(hasInstallPermissionDeclared(activity))
                }
                "openContainingFolder" -> {
                    val path = call.argument<String>("filePath")
                    if (path.isNullOrBlank()) {
                        result.success("unavailable")
                        return@setMethodCallHandler
                    }
                    result.success(openContainingFolder(activity, path))
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun hasInstallPermissionDeclared(activity: Activity): Boolean {
        return try {
            val pm = activity.packageManager
            val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getPackageInfo(
                    activity.packageName,
                    PackageManager.PackageInfoFlags.of(PackageManager.GET_PERMISSIONS.toLong()),
                )
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageInfo(activity.packageName, PackageManager.GET_PERMISSIONS)
            }
            info.requestedPermissions?.contains(Manifest.permission.REQUEST_INSTALL_PACKAGES) == true
        } catch (_: Throwable) {
            true
        }
    }

    private fun installApk(activity: Activity, filePath: String): String {
        val file = File(filePath)
        if (!file.exists()) return "file_not_found"

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            if (!hasInstallPermissionDeclared(activity)) {
                return "no_install_permission_declared"
            }
            if (!activity.packageManager.canRequestPackageInstalls()) {
                val permIntent = Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${activity.packageName}"),
                ).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                activity.startActivity(permIntent)
                return "permission_required"
            }
        }

        val apkUri = FileProvider.getUriForFile(
            activity,
            "${activity.packageName}.fileprovider",
            file,
        )
        val installIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(apkUri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        activity.startActivity(installIntent)
        return "started"
    }

    private fun openContainingFolder(activity: Activity, filePath: String): String {
        val target = File(filePath).let { if (it.isDirectory) it else it.parentFile } ?: return "unavailable"
        if (!target.exists()) return "unavailable"
        return try {
            val dirUri = FileProvider.getUriForFile(activity, "${activity.packageName}.fileprovider", target)
            val viewIntent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(dirUri, "resource/folder")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            if (viewIntent.resolveActivity(activity.packageManager) != null) {
                activity.startActivity(viewIntent)
                return "opened"
            }
            val docIntent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(dirUri, "vnd.android.document/directory")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            if (docIntent.resolveActivity(activity.packageManager) != null) {
                activity.startActivity(docIntent)
                return "opened"
            }
            "unavailable"
        } catch (_: Throwable) {
            "unavailable"
        }
    }
}
