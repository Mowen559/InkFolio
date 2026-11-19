import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/browser/hiker_browser_service.dart';
import '../../core/database/app_database.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import 'hiker_file_editor_dialog.dart';
import 'hiker_rich_text.dart';

/// 解析出的规则自定义长按菜单项 (extra.longClick)
class HikerLongClickAction {
  final String title;
  final String js;

  const HikerLongClickAction({required this.title, required this.js});
}

/// 海阔视界通用条目长按菜单 (支持规则 extra.longClick 自定义动作 + 原生通用操作)
class HikerItemContextMenu {
  /// 从 RuleItem.extra['longClick'] 中提取合法自定义长按动作列表
  static List<HikerLongClickAction> parseLongClickActions(RuleItem item) {
    final raw = item.extra['longClick'];
    if (raw is! List) return const [];
    final result = <HikerLongClickAction>[];
    for (final entry in raw) {
      if (entry is Map) {
        final title = (entry['title'] ?? entry['name'] ?? '').toString().trim();
        final js = (entry['js'] ?? entry['url'] ?? '').toString().trim();
        if (title.isNotEmpty && js.isNotEmpty) {
          result.add(HikerLongClickAction(title: title, js: js));
        }
      }
    }
    return result;
  }

  /// 弹出统一长按菜单（优先置顶规则自定义 longClick 动作）
  static void show({
    required BuildContext context,
    required RuleItem item,
    required HikerRule? rule,
    required void Function(RuleItem syntheticItem) onExecuteAction,
  }) {
    final theme = Theme.of(context);
    final customActions = parseLongClickActions(item);

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => Container(
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
        child: SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: Colors.grey.withOpacity(0.3),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 12, left: 4),
                  child: HikerRichText(
                    text: item.title,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (customActions.isNotEmpty) ...[
                  for (final act in customActions)
                    ListTile(
                      leading: Icon(Icons.bolt_rounded, color: theme.colorScheme.primary),
                      title: HikerRichText(text: act.title, style: const TextStyle(fontSize: 14.5)),
                      onTap: () {
                        Navigator.pop(ctx);
                        final normalizedUrl = _normalizeLongClickUrl(act.js);
                        onExecuteAction(item.copyWith(url: normalizedUrl));
                      },
                    ),
                  const Divider(height: 12),
                ],
                if (item.url != null && item.url!.isNotEmpty)
                  ListTile(
                    leading: const Icon(Icons.copy_rounded),
                    title: const Text('复制链接'),
                    subtitle: Text(item.url!, maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: item.url!));
                      Navigator.pop(ctx);
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('链接已复制到剪贴板')),
                      );
                    },
                  ),
                ListTile(
                  leading: const Icon(Icons.title_rounded),
                  title: const Text('复制标题'),
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: HikerRichText.getPlainText(item.title)));
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('标题已复制到剪贴板')),
                    );
                  },
                ),
                if (item.url != null &&
                    (item.url!.startsWith('http://') || item.url!.startsWith('https://')))
                  ListTile(
                    leading: const Icon(Icons.open_in_browser_rounded),
                    title: const Text('打开网页'),
                    onTap: () {
                      Navigator.pop(ctx);
                      HikerBrowserService.instance.openInAppBrowser(
                        context,
                        url: item.url!,
                        title: HikerRichText.getPlainText(item.title),
                      );
                    },
                  ),
                ListTile(
                  leading: const Icon(Icons.star_outline_rounded),
                  title: const Text('收藏此条目'),
                  onTap: () async {
                    Navigator.pop(ctx);
                    try {
                      await AppDatabase.instance.addFavorite(
                        id: '${rule?.id ?? '0'}_${item.url.hashCode}',
                        ruleTitle: rule?.title ?? '未知规则',
                        title: HikerRichText.getPlainText(item.title),
                        detailUrl: item.url ?? '',
                        picUrl: item.img,
                      );
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('已加入我的收藏')),
                        );
                      }
                    } catch (_) {}
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.terminal_rounded),
                  title: const Text('查看规则调试日志'),
                  onTap: () {
                    Navigator.pop(ctx);
                    HikerFileEditorDialog.showDebugLogs(context, ruleTitle: rule?.title);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _normalizeLongClickUrl(String rawJs) {
    final trimmed = rawJs.trim();
    if (trimmed.contains('@lazyRule=') ||
        trimmed.contains('@rule=') ||
        trimmed.startsWith('js:') ||
        trimmed.startsWith('.js:') ||
        trimmed.startsWith('hiker://') ||
        trimmed.startsWith('toast://') ||
        trimmed.startsWith('copy://') ||
        trimmed.startsWith('input://') ||
        trimmed.startsWith('select://') ||
        trimmed.startsWith('confirm://') ||
        trimmed.startsWith('editFile://') ||
        trimmed.startsWith('openFile://') ||
        trimmed.startsWith('download://') ||
        trimmed.startsWith('http://') ||
        trimmed.startsWith('https://')) {
      return trimmed;
    }
    return 'hiker://empty@lazyRule=.js:$trimmed';
  }
}
