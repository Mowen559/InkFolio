import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../../core/market/import/hiker_archive_extract_utils.dart';
import '../../../core/market/import/hiker_archive_import_service.dart';
import '../../../core/market/import/hiker_archive_models.dart';
import '../../../core/market/rule_clipboard_detector.dart';
import '../../../core/market/rule_import_service.dart';
import '../../../domain/models/rule.dart';
import 'rule_import_group_selector.dart';
import 'rule_import_post_prompt.dart';

/// 海阔视界小程序包（.hkzip / .hkpkg / .hiker）与备份压缩包（hikerV*.zip / .db）交互式文件导入助手
class HikerFileImportHelper {
  HikerFileImportHelper._();

  /// 唤起系统文件选择器并执行分组选择、自动推荐与无跳转入库
  static Future<HikerArchiveImportResult?> pickAndImportFile({
    required BuildContext context,
    Future<void> Function()? onImported,
    ValueChanged<HikerRule>? onOpenRule,
  }) async {
    RuleClipboardDetector.instance.beginSuppress();
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.any,
        allowMultiple: false,
        dialogTitle: '选择规则包 / Python 脚本 (.py/.hkzip/.hiker) 或备份包 (.zip/.db)',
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
      return await importFileFromPath(
        context,
        path,
        onImported: onImported,
        onOpenRule: onOpenRule,
      );
    } finally {
      RuleClipboardDetector.instance.endSuppress();
    }
  }

  /// 直接导入已知本地文件路径（供系统「打开方式」或外部拖拽回调复用）
  static Future<HikerArchiveImportResult?> importFileFromPath(
    BuildContext context,
    String path, {
    Future<void> Function()? onImported,
    ValueChanged<HikerRule>? onOpenRule,
  }) async {
    if (!context.mounted || path.trim().isEmpty) return null;
    RuleClipboardDetector.instance.beginSuppress();
    try {
      PreImportGroupChoice? groupChoice;
      final previewRules = await _tryPreviewPackageRules(path);
      if (!context.mounted) return null;
      if (previewRules != null && previewRules.isNotEmpty) {
        groupChoice = await RuleImportGroupSelector.showPreImportGroupDialog(
          context: context,
          title: previewRules.first.title,
          previewRules: previewRules,
          badgeLabel: previewRules.length > 1 ? '小程序合集' : '小程序包',
        );
        if (groupChoice == null) return null;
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
                Expanded(child: Text('正在解析并导入文件包，请稍候...', style: TextStyle(fontSize: 14))),
              ],
            ),
          );
        },
      );

      await Future<void>.delayed(const Duration(milliseconds: 30));

      HikerArchiveImportResult result;
      try {
        result = await HikerArchiveImportService.instance.importFile(
          path,
          targetGroup: groupChoice?.targetGroup,
          useAutoGroupRecommendation: groupChoice?.useAutoRecommendation ?? false,
          activateImported: false,
        );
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
        await _presentImportOutcome(resultCtx, result, onOpenRule: onOpenRule);
      }
      return result;
    } finally {
      RuleClipboardDetector.instance.endSuppress();
    }
  }

  /// 对非全量数据库备份的小程序文件进行轻量规则预览，供导入前算法推荐与分组选择
  static Future<List<HikerRule>?> _tryPreviewPackageRules(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) return null;
      final lower = p.basename(filePath).toLowerCase();
      if (lower.endsWith('.py')) return null;
      final sig = await HikerArchiveExtractUtils.detectFileSignature(filePath);
      if (sig == HikerFileSignature.sqlite || lower.endsWith('.db') || lower.endsWith('.dcbackup')) {
        return null;
      }

      final size = await file.length();
      if (size > 2 * 1024 * 1024) return null;

      if (sig == HikerFileSignature.zip ||
          lower.endsWith('.zip') ||
          lower.endsWith('.hkzip') ||
          lower.endsWith('.hkpkg')) {
        final archive = ZipDecoder().decodeBytes(await file.readAsBytes());
        final names = archive.files.map((f) => p.basename(f.name).toLowerCase()).toSet();
        if (names.any((n) => n.endsWith('.db') || n == 'deepcloud_manifest.json' || n == 'payload.dcsnap')) {
          return null;
        }
        if (names.contains('rules.json') && names.contains('user_data.json')) {
          return null;
        }
        final preview = <HikerRule>[];
        for (final entry in archive.files) {
          if (!entry.isFile) continue;
          final base = p.basename(entry.name).toLowerCase();
          if (base == 'rule.json' || base.endsWith('.hiker')) {
            final text = utf8.decode(entry.content as List<int>, allowMalformed: true).trim();
            preview.addAll(RuleGroupRecommender.tryExtractOfflineRules(text));
          }
        }
        return preview.isNotEmpty ? preview : null;
      }

      final raw = (await file.readAsString()).replaceFirst('\uFEFF', '').trim();
      final offline = RuleGroupRecommender.tryExtractOfflineRules(raw);
      if (offline.isNotEmpty) return offline;
      return await RuleImportService.instance.resolveRulesFromText(raw);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _presentImportOutcome(
    BuildContext context,
    HikerArchiveImportResult result, {
    ValueChanged<HikerRule>? onOpenRule,
  }) async {
    final isMiniProgramKind = result.kind == HikerArchiveKind.hkZipPackage ||
        result.kind == HikerArchiveKind.hkCollectionPackage ||
        result.kind == HikerArchiveKind.ruleTextFile;

    final deepRules = result.importedRules.where((r) => r.isDeepApp).toList();
    if (result.success && isMiniProgramKind && deepRules.isNotEmpty) {
      final stats = <String>[
        '程序：${deepRules.length} 个',
        if (result.assetFileCount > 0) '依赖与数据文件：${result.assetFileCount} 个',
      ];
      await RuleImportPostPrompt.showAndMaybeOpen(
        context: context,
        importedRules: deepRules,
        message: result.message,
        statLines: stats,
        warnings: result.warnings,
        onOpenRule: onOpenRule,
      );
      return;
    }
    await _showBackupOrErrorDialog(context, result);
  }

  static Future<void> _showBackupOrErrorDialog(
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
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: theme.colorScheme.primary),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              Text(result.message, style: const TextStyle(fontSize: 14)),
              if (result.success) ...[
                const SizedBox(height: 10),
                if (result.kind == HikerArchiveKind.pythonSource)
                  _buildStatLine('扩展资源源', '${result.assetFileCount} 个')
                else ...[
                  if (result.importedRules.any((r) => r.isDeepApp))
                    _buildStatLine('程序', '${result.importedRules.where((r) => r.isDeepApp).length} 个'),
                  if (result.ruleCount > 0)
                    _buildStatLine('扩展规则', '${result.ruleCount} 个'),
                  if (result.assetFileCount > 0)
                    _buildStatLine('依赖与数据文件', '${result.assetFileCount} 个'),
                ],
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
          FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('知道了')),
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
