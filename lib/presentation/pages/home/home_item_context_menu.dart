import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/database/app_database.dart';
import '../../../core/browser/hiker_browser_service.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../components/hiker_rich_text.dart';

/// 首页长按条目弹出海阔标准操作菜单 (复制链接/标题/收藏/浏览器打开)
class HomeItemContextMenu extends StatelessWidget {
  final RuleItem item;
  final HikerRule? currentRule;

  const HomeItemContextMenu({
    super.key,
    required this.item,
    required this.currentRule,
  });

  /// 静态调起上下文菜单弹窗便捷方法
  static Future<void> show(
    BuildContext context, {
    required RuleItem item,
    required HikerRule? currentRule,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => HomeItemContextMenu(
        item: item,
        currentRule: currentRule,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final url = item.url;
    final hasUrl = url != null && url.isNotEmpty;
    final isHttpUrl = hasUrl && (url.startsWith('http://') || url.startsWith('https://'));

    return Container(
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
      child: SafeArea(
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
            if (hasUrl)
              ListTile(
                leading: const Icon(Icons.copy_rounded),
                title: const Text('复制链接'),
                subtitle: Text(url, maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: url));
                  Navigator.pop(context);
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
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('标题已复制到剪贴板')),
                );
              },
            ),
            if (isHttpUrl)
              ListTile(
                leading: const Icon(Icons.open_in_browser_rounded),
                title: const Text('打开网页'),
                onTap: () {
                  Navigator.pop(context);
                  HikerBrowserService.instance.openInAppBrowser(
                    context,
                    url: url,
                    title: HikerRichText.getPlainText(item.title),
                  );
                },
              ),
            ListTile(
              leading: const Icon(Icons.star_outline_rounded),
              title: const Text('收藏此条目'),
              onTap: () => _handleAddToFavorite(context),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _handleAddToFavorite(BuildContext context) async {
    Navigator.pop(context);
    try {
      await AppDatabase.instance.addFavorite(
        id: '${currentRule?.id ?? '0'}_${item.url.hashCode}',
        ruleTitle: currentRule?.title ?? '海阔视界',
        title: HikerRichText.getPlainText(item.title),
        detailUrl: item.url ?? '',
        picUrl: item.img,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已加入收藏')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('收藏失败: $e')),
        );
      }
    }
  }
}
