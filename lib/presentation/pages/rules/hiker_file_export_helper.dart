import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../../core/market/export/hiker_archive_export_service.dart';

enum _MobileExportTarget { systemPicker, downloadsDir }

/// 墨海云笈专属全量备份导出交互助手（支持桌面另存为与移动端 SAF / 下载目录保存）
class HikerFileExportHelper {
  HikerFileExportHelper._();

  static Future<void> exportAndSaveBackup({required BuildContext context}) async {
    final defaultName = HikerArchiveExportService.buildDefaultBackupFileName();

    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      await _exportOnDesktop(context, defaultName);
      return;
    }

    final choice = await _pickMobileSaveMode(context);
    if (choice == null || !context.mounted) return;
    if (choice == _MobileExportTarget.systemPicker) {
      await _exportViaMobileSystemPicker(context, defaultName);
    } else {
      await _exportToMobileDownloads(context, defaultName);
    }
  }

  static Future<void> _exportOnDesktop(BuildContext context, String defaultName) async {
    final pickedPath = await FilePicker.saveFile(
      dialogTitle: '导出墨海云笈专属全量备份包 (.dcbackup)',
      fileName: defaultName,
      type: FileType.custom,
      allowedExtensions: const ['dcbackup'],
    );
    if (pickedPath == null || pickedPath.trim().isEmpty || !context.mounted) return;

    final targetPath = pickedPath.toLowerCase().endsWith('.dcbackup')
        ? pickedPath
        : '$pickedPath.dcbackup';

    final res = await _runWithProgressDialog(
      context,
      () => HikerArchiveExportService.instance.exportToFile(targetPath),
    );
    if (!context.mounted) return;
    await _showExportResultDialog(context, res);
  }

  static Future<_MobileExportTarget?> _pickMobileSaveMode(BuildContext context) {
    return showModalBottomSheet<_MobileExportTarget>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '选择墨海云笈备份保存方式',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              Text(
                '将生成墨海云笈专属全量备份包 (.dcbackup)，仅支持墨海云笈双端无损互导（单条小程序仍可通过规则管理双向分享）。',
                style: TextStyle(fontSize: 12, color: Theme.of(ctx).hintColor),
              ),
              const SizedBox(height: 12),
              ListTile(
                leading: const Icon(Icons.folder_open_rounded, color: Colors.blue),
                title: const Text('选择保存目录（系统文件管理器）'),
                subtitle: const Text('通过系统文档选择器自由保存至任意位置'),
                onTap: () => Navigator.of(ctx).pop(_MobileExportTarget.systemPicker),
              ),
              ListTile(
                leading: const Icon(Icons.download_for_offline_rounded, color: Colors.green),
                title: const Text('快速保存到下载目录'),
                subtitle: const Text('一键写出至设备 Download 或应用导出目录'),
                onTap: () => Navigator.of(ctx).pop(_MobileExportTarget.downloadsDir),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Future<void> _exportViaMobileSystemPicker(BuildContext context, String defaultName) async {
    final tempDir = await Directory.systemTemp.createTemp('dc_mobile_export_');
    final tempPath = p.join(tempDir.path, defaultName);
    try {
      if (!context.mounted) return;
      final res = await _runWithProgressDialog(
        context,
        () => HikerArchiveExportService.instance.exportToFile(tempPath),
      );
      if (!context.mounted) return;
      if (!res.success) {
        await _showExportResultDialog(context, res);
        return;
      }

      final bytes = await File(tempPath).readAsBytes();
      final savedLocation = await FilePicker.saveFile(
        dialogTitle: '保存墨海云笈专属全量备份包',
        fileName: defaultName,
        type: FileType.custom,
        allowedExtensions: const ['dcbackup'],
        bytes: bytes,
      );
      if (!context.mounted) return;
      if (savedLocation == null || savedLocation.trim().isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已取消保存备份文件')),
        );
        return;
      }

      await _showExportResultDialog(
        context,
        HikerBackupExportResult(
          success: true,
          filePath: savedLocation,
          ruleCount: res.ruleCount,
          assetCount: res.assetCount,
          historyCount: res.historyCount,
          favoriteCount: res.favoriteCount,
          prefCount: res.prefCount,
          byteSize: res.byteSize,
        ),
      );
    } finally {
      if (await tempDir.exists()) {
        try {
          await tempDir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  static Future<void> _exportToMobileDownloads(BuildContext context, String defaultName) async {
    final dirPath = await _resolveQuickSaveDir();
    final targetPath = p.join(dirPath, defaultName);
    if (!context.mounted) return;
    final res = await _runWithProgressDialog(
      context,
      () => HikerArchiveExportService.instance.exportToFile(targetPath),
    );
    if (!context.mounted) return;
    await _showExportResultDialog(context, res);
  }

  static Future<String> _resolveQuickSaveDir() async {
    if (Platform.isAndroid) {
      final publicDownload = Directory('/storage/emulated/0/Download');
      try {
        if (await publicDownload.exists()) {
          final probe = File(p.join(publicDownload.path, '.dc_write_probe'));
          await probe.writeAsString('ok');
          await probe.delete();
          return publicDownload.path;
        }
      } catch (_) {}
      final extDir = await getExternalStorageDirectory();
      if (extDir != null) {
        final fallback = Directory(p.join(extDir.path, 'Backups'));
        await fallback.create(recursive: true);
        return fallback.path;
      }
    }
    final dlDir = await getDownloadsDirectory();
    if (dlDir != null) return dlDir.path;
    final docs = await getApplicationDocumentsDirectory();
    final fallback = Directory(p.join(docs.path, 'Backups'));
    await fallback.create(recursive: true);
    return fallback.path;
  }

  static Future<HikerBackupExportResult> _runWithProgressDialog(
    BuildContext context,
    Future<HikerBackupExportResult> Function() action,
  ) async {
    final rootNav = Navigator.of(context, rootNavigator: true);
    BuildContext? loadingDialogCtx;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (ctx) {
        loadingDialogCtx = ctx;
        return const AlertDialog(
          content: Row(
            children: [
              SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)),
              SizedBox(width: 16),
              Expanded(child: Text('正在打包墨海云笈专属全量备份包...')),
            ],
          ),
        );
      },
    );
    try {
      return await action();
    } finally {
      if (loadingDialogCtx != null && loadingDialogCtx!.mounted) {
        Navigator.of(loadingDialogCtx!).pop();
      } else if (rootNav.mounted && rootNav.canPop()) {
        rootNav.pop();
      }
    }
  }

  static Future<void> _showExportResultDialog(
    BuildContext context,
    HikerBackupExportResult res,
  ) async {
    if (!res.success) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('导出备份失败: ${res.error ?? "未知错误"}'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    final sizeText = _formatBytes(res.byteSize);
    final savedPath = res.filePath ?? '';
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.check_circle_rounded, color: Colors.green),
            SizedBox(width: 8),
            Expanded(child: Text('墨海云笈全量备份导出成功')),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('规则：${res.ruleCount} 条 · 历史：${res.historyCount} 条 · 收藏：${res.favoriteCount} 条'),
            const SizedBox(height: 4),
            Text('沙箱文件：${res.assetCount} 个 · 偏好变量：${res.prefCount} 项 · 大小：$sizeText'),
            const SizedBox(height: 10),
            const Text('保存位置：', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
            const SizedBox(height: 4),
            SelectableText(savedPath, style: const TextStyle(fontSize: 12)),
          ],
        ),
        actions: [
          if (savedPath.isNotEmpty)
            TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: savedPath));
                ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(content: Text('已复制备份文件路径')),
                );
              },
              child: const Text('复制路径'),
            ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('完成'),
          ),
        ],
      ),
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}
