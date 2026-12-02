import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/browser/hiker_browser_service.dart';
import '../../../core/database/app_database.dart';
import '../../../core/market/rule_import_service.dart';
import '../../../domain/models/rule.dart';
import '../subpage_page.dart';

/// 小程序导入成功后的“打开 / 不打开”交互提示与显式唤醒协调器
class RuleImportPostPrompt {
  RuleImportPostPrompt._();

  /// 展示导入完成确认框；若为 `@import=` 返回子页面/网页路由则直接拉起目标页对齐海阔原生逻辑
  static Future<bool> showAndMaybeOpen({
    required BuildContext context,
    required List<HikerRule> importedRules,
    required String message,
    List<String> statLines = const [],
    List<String> warnings = const [],
    String? targetPageUrl,
    ValueChanged<HikerRule>? onOpenRule,
  }) async {
    if (!context.mounted) return false;
    final messenger = ScaffoldMessenger.of(context);
    messenger.removeCurrentSnackBar();

    final cleanTarget = targetPageUrl?.trim() ?? '';
    if (cleanTarget.isNotEmpty) {
      return await _openFollowUpTargetPage(
        context,
        cleanTarget: cleanTarget,
        importedRules: importedRules,
      );
    }

    if (importedRules.isEmpty) {
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: Colors.teal.shade700,
          behavior: SnackBarBehavior.floating,
          content: Text('🎉 $message'),
        ),
      );
      return false;
    }

    final primary = importedRules.first;
    final groupLabel = (primary.group ?? '').trim().isEmpty ? '默认' : primary.group!.trim();
    final isBatch = importedRules.length > 1;

    final shouldOpen = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Row(
            children: [
              Icon(Icons.check_circle_rounded, color: Colors.teal.shade600, size: 24),
              const SizedBox(width: 10),
              const Expanded(
                child: Text('小程序导入成功', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              ),
            ],
          ),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.4),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: theme.dividerColor.withOpacity(0.12)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isBatch ? '${primary.title} 等 ${importedRules.length} 个小程序' : primary.title,
                          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            _buildMetaTag(theme, Icons.folder_outlined, '分组：$groupLabel'),
                            if (primary.author.trim().isNotEmpty)
                              _buildMetaTag(theme, Icons.person_outline_rounded, primary.author.trim()),
                            if (primary.version.trim().isNotEmpty)
                              _buildMetaTag(theme, Icons.tag_rounded, 'v${primary.version.trim()}'),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (statLines.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    ...statLines.map((line) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 1.5),
                          child: Text(line, style: TextStyle(fontSize: 12.5, color: theme.hintColor)),
                        )),
                  ],
                  if (warnings.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    ...warnings.take(2).map((w) => Text(
                          '• $w',
                          style: TextStyle(fontSize: 11.5, color: Colors.orange.shade800),
                        )),
                  ],
                  const SizedBox(height: 12),
                  Text(
                    isBatch
                        ? '小程序已导入本地规则库，是否立即打开「${primary.title}」？'
                        : '小程序已导入本地规则库，是否立即打开？',
                    style: TextStyle(fontSize: 13, color: theme.hintColor),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('不打开'),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.teal,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              label: const Text('立即打开'),
            ),
          ],
        );
      },
    );

    if (shouldOpen == true) {
      if (context.mounted) {
        await openRule(context, primary, onOpenRule: onOpenRule);
      }
      return true;
    }

    if (context.mounted) {
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: Colors.teal.shade700,
          behavior: SnackBarBehavior.floating,
          content: Text('🎉 $message（分组：$groupLabel）'),
          action: SnackBarAction(
            label: '打开',
            textColor: Colors.white,
            onPressed: () => openRule(context, primary, onOpenRule: onOpenRule),
          ),
        ),
      );
    }
    return false;
  }

  static Future<bool> _openFollowUpTargetPage(
    BuildContext context, {
    required String cleanTarget,
    required List<HikerRule> importedRules,
  }) async {
    if (cleanTarget.startsWith('web://')) {
      final url = cleanTarget.substring(6).trim();
      if (url.isNotEmpty) {
        HikerBrowserService.instance.openInAppBrowser(
          context,
          url: url,
          title: '云口令',
        );
        return true;
      }
    } else if (cleanTarget.startsWith('x5://')) {
      final x5Url = cleanTarget.substring(5).trim();
      if (x5Url.isNotEmpty) {
        final hostRule = importedRules.isNotEmpty
            ? importedRules.first
            : HikerRule(id: '__x5_import__', title: '云口令', url: 'hiker://empty');
        await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => SubpagePage(
              rule: hostRule,
              subpagePath: 'x5_import',
              initialTitle: '云口令',
              targetUrl: 'hiker://empty',
              inlineRule:
                  'js:setResult([{url:${jsonEncode(x5Url)},desc:"100%&&float",col_type:"x5_webview_single",extra:{canBack:true}}]);',
            ),
          ),
        );
        return true;
      }
    } else if (cleanTarget.startsWith('hiker://page/') &&
        importedRules.isNotEmpty) {
      final primary = importedRules.first;
      final path = cleanTarget
          .replaceFirst(RegExp(r'^hiker:\/\/page\/'), '')
          .split('?')[0]
          .split('#')[0]
          .trim();
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => SubpagePage(
            rule: primary,
            subpagePath: path.isNotEmpty ? path : 'import',
            targetUrl: cleanTarget,
          ),
        ),
      );
      return true;
    }
    return false;
  }

  /// 显式激活并跳转打开目标小程序
  static Future<void> openRule(
    BuildContext context,
    HikerRule rule, {
    ValueChanged<HikerRule>? onOpenRule,
  }) async {
    await AppDatabase.instance.setActiveRuleId(rule.id);
    RuleImportService.changeNotifier.requestOpenRule(rule);
    if (!context.mounted) return;
    if (onOpenRule != null) {
      onOpenRule(rule);
      return;
    }
    final rootNav = Navigator.of(context, rootNavigator: true);
    if (rootNav.canPop()) {
      rootNav.popUntil((route) => route.isFirst);
    }
  }

  static Widget _buildMetaTag(ThemeData theme, IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withOpacity(0.08),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: theme.colorScheme.primary),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(fontSize: 11.5, color: theme.colorScheme.primary)),
        ],
      ),
    );
  }
}
