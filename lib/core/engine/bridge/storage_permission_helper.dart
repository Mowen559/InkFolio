import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Android 11+ 全文件访问权限探测与按需引导助手
///
/// 非 Android 平台与 Web 环境默认视为已具备本地文件系统访问能力，零开销直接放行。
class StoragePermissionHelper {
  StoragePermissionHelper._();

  static const MethodChannel _channel = MethodChannel('deepcloud/storage_permission');

  @visibleForTesting
  static Future<bool> Function()? debugAccessCheckerOverride;

  @visibleForTesting
  static Future<bool> Function()? debugAccessRequesterOverride;

  /// 判断目标路径是否指向 Android 外置共享存储目录
  static bool isAndroidExternalSharedPath(String rawPath) {
    final norm = rawPath.trim().replaceAll('\\', '/');
    return norm.startsWith('/storage/emulated/0') ||
        norm.startsWith('/sdcard') ||
        norm.startsWith('/mnt/sdcard');
  }

  /// 检测当前是否具备外置非媒体脚本文件的全量读取权限
  static Future<bool> hasAllFilesAccess() async {
    final override = debugAccessCheckerOverride;
    if (override != null) return override();
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      final res = await _channel.invokeMethod<bool>('hasAllFilesAccess');
      return res ?? true;
    } catch (_) {
      return true;
    }
  }

  /// 唤起 Android 系统「允许访问所有文件」授权设置页并返回授权结果
  static Future<bool> requestAllFilesAccess() async {
    final override = debugAccessRequesterOverride;
    if (override != null) return override();
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      final res = await _channel.invokeMethod<bool>('requestAllFilesAccess');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 针对 Android 11+ 外置非媒体路径按需弹出友好授权引导（若已授权或非外置路径则静默放行）
  static Future<bool> ensureExternalStorageAccessIfNeeded(
    BuildContext? context, {
    String? targetPath,
  }) async {
    if (kIsWeb || (!Platform.isAndroid && debugAccessCheckerOverride == null)) return true;
    if (targetPath != null &&
        targetPath.trim().isNotEmpty &&
        !isAndroidExternalSharedPath(targetPath)) {
      return true;
    }
    if (await hasAllFilesAccess()) return true;
    if (context == null || !context.mounted) return false;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('需要授予文件访问权限'),
        content: const Text(
          'Android 11 及以上系统默认隐藏外置目录中的 .py / .js / .json 等脚本文件。'
          '请授予“所有文件访问权限”以正常扫描并导入本地源。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('暂不'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('前往授权'),
          ),
        ],
      ),
    );
    if (confirmed != true) return false;
    return requestAllFilesAccess();
  }
}
