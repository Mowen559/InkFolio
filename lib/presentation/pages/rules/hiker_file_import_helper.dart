import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../../core/market/import/hiker_archive_import_service.dart';
import '../../../core/market/import/hiker_archive_models.dart';
import '../../../core/market/rule_clipboard_detector.dart';

/// 海阔视界小程序包（.hkzip / .hkpkg / .hiker）与备份压缩包（hikerV*.zip / .db）交互式文件导入助手
class HikerFileImportHelper {
  HikerFileImportHelper._();

  /// 唤起系统文件选择器并执行自动识别与解包入库
  static Future<HikerArchiveImportResult?> pickAndImportFile({
    required BuildContext context,
    Future<void> Function()? onImported,
  }) async {
    RuleClipboardDetector.instance.beginSuppress();
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.any,
        allowMultiple: false,
        dialogTitle: '选择海阔小程序包 (.hkzip/.hkpkg/.hiker) 或备份压缩包 (.zip/.db)',
      );
      if (picked == null || picked.files.isEmpty) return null;
      final path = picked.files.single.path;
      if (path == null || path.trim().isEmpty) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: Colors.red.shade700,
              content: const Text('无法读取所选文件路径，请改用本地存储中的文件'),
            ),
          );
        }
        return null;
      }

      if (!context.mounted) return null;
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
                SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
                SizedBox(width: 16),
                Expanded(
                  child: Text(
                    '正在解析并导入海阔文件包，请稍候...',
                    style: TextStyle(fontSize: 14),
                  ),
                ),
              ],
            ),
          );
        },
      );

      // 让转圈弹窗先完成首帧渲染，避免同步前置操作阻塞弹窗上屏
      await Future<void>.delayed(const Duration(milliseconds: 30));

      HikerArchiveImportResult result;
      try {
        result = await HikerArchiveImportService.instance.importFile(path);
      } catch (e) {
        result = HikerArchiveImportResult(success: false, message: '导入异常: $e');
      } finally {
        if (loadingDialogCtx != null && loadingDialogCtx!.mounted) {
          Navigator.of(loadingDialogCtx!).pop();
        } else if (rootNav.mounted && rootNav.canPop()) {
          rootNav.pop();
        }
      }

      if (result.success && onImported != null) {
        try {
          await onImported();
        } catch (_) {}
      }

      final resultCtx = context.mounted ? context : (rootNav.mounted ? rootNav.context : null);
      if (resultCtx != null && resultCtx.mounted) {
        await _showResultDialog(resultCtx, result);
      }
      return result;
    } finally {
      RuleClipboardDetector.instance.endSuppress();
    }
  }

  static Future<void> _showResultDialog(
    BuildContext context,
    HikerArchiveImportResult result,
  ) async {
    final theme = Theme.of(context);
    final badge = result.kind?.displayLabel;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: [
            Icon(
              result.success ? Icons.check_circle_rounded : Icons.error_outline_rounded,
              color: result.success ? Colors.green.shade600 : Colors.red.shade600,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                result.success ? '导入完成' : '导入失败',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (badge != null) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    badge,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              Text(result.message, style: const TextStyle(fontSize: 14)),
              if (result.success) ...[
                const SizedBox(height: 10),
                _buildStatLine('小程序规则', '${result.ruleCount} 个'),
                if (result.assetFileCount > 0) _buildStatLine('依赖与数据文件', '${result.assetFileCount} 个'),
                if (result.historyCount > 0) _buildStatLine('历史记录', '${result.historyCount} 条'),
                if (result.favoriteCount > 0) _buildStatLine('收藏记录', '${result.favoriteCount} 条'),
                if (result.varCount > 0) _buildStatLine('配置与变量', '${result.varCount} 项'),
              ],
              if (result.warnings.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  '部分提示 (${result.warnings.length} 条)：',
                  style: TextStyle(fontSize: 12, color: Colors.orange.shade800, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                ...result.warnings.take(3).map(
                      (w) => Text('• $w', style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                    ),
              ],
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  static Widget _buildStatLine(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 13)),
          Text(value, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}
