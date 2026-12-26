import 'package:flutter/material.dart';
import '../../../core/browser/browser_dsl_store.dart';
import '../../theme/deep_ui_tokens.dart';
import 'quark_browser_models.dart';

/// 夸克风标签网格切换弹窗（`[N]` 角标点击打开）。
Future<void> showQuarkTabSwitcherSheet(
  BuildContext context, {
  required List<QuarkTabEntry> tabs,
  required String activeTabId,
  required ValueChanged<String> onSelectTab,
  required ValueChanged<String> onCloseTab,
  required VoidCallback onNewTab,
  required VoidCallback onCloseAll,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) {
      final t = DeepUiTokens.of(ctx);
      final cs = Theme.of(ctx).colorScheme;
      final isMobile = MediaQuery.sizeOf(ctx).width < 600;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text('标签页 (${tabs.length})', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: t.textPrimary)),
                  const Spacer(),
                  TextButton(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      onCloseAll();
                    },
                    child: const Text('关闭全部'),
                  ),
                  FilledButton.icon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      onNewTab();
                    },
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: const Text('新建'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.56),
                child: GridView.builder(
                  shrinkWrap: true,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: isMobile ? 2 : 3,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                    childAspectRatio: 1.25,
                  ),
                  itemCount: tabs.length,
                  itemBuilder: (_, i) {
                    final tab = tabs[i];
                    final active = tab.id == activeTabId;
                    return InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        onSelectTab(tab.id);
                      },
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: active ? t.accentSoft : t.surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: active ? t.accent : t.borderSubtle, width: active ? 1.4 : 0.9),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  tab.isStartPage ? Icons.home_rounded : Icons.public_rounded,
                                  size: 14,
                                  color: active ? t.accent : t.textSecondary,
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    tab.displayTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: t.textPrimary),
                                  ),
                                ),
                                InkWell(
                                  borderRadius: BorderRadius.circular(99),
                                  onTap: () {
                                    Navigator.of(ctx).pop();
                                    onCloseTab(tab.id);
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.all(2),
                                    child: Icon(Icons.close_rounded, size: 15, color: t.textSecondary),
                                  ),
                                ),
                              ],
                            ),
                            const Spacer(),
                            Text(
                              tab.displayHost,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11, color: active ? cs.primary : t.textSecondary),
                            ),
                            if (tab.pinnedAudio) ...[
                              const SizedBox(height: 4),
                              Text('后台音频播放中', style: TextStyle(fontSize: 10, color: t.accent, fontWeight: FontWeight.w600)),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// 书签抽屉（展示用户 `BrowserDslStore` 保存的真实书签）。
Future<void> showQuarkBookmarksSheet(
  BuildContext context, {
  required List<BrowserBookmark> bookmarks,
  required ValueChanged<String> onOpenUrl,
  required ValueChanged<String> onDeleteBookmark,
  required VoidCallback onAddBookmark,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) {
      final t = DeepUiTokens.of(ctx);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Text('书签 (${bookmarks.length})', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: t.textPrimary)),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      onAddBookmark();
                    },
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: const Text('添加'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              if (bookmarks.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Text('暂无收藏书签', style: TextStyle(fontSize: 13, color: t.textSecondary)),
                )
              else
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.5),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: bookmarks.length,
                    separatorBuilder: (_, __) => Divider(height: 1, color: t.borderSubtle),
                    itemBuilder: (_, i) {
                      final bm = bookmarks[i];
                      return ListTile(
                        dense: true,
                        leading: const Icon(Icons.bookmark_rounded, size: 18),
                        title: Text(bm.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(bm.url, maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline_rounded, size: 18),
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            onDeleteBookmark(bm.id);
                          },
                        ),
                        onTap: () {
                          Navigator.of(ctx).pop();
                          onOpenUrl(bm.url);
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

/// 浏览历史抽屉（支持点击直达、单条删除与清空历史）。
Future<void> showQuarkHistorySheet(
  BuildContext context, {
  required List<BrowserHistoryEntry> history,
  required ValueChanged<String> onOpenUrl,
  required ValueChanged<String> onDeleteItem,
  required VoidCallback onClearAll,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) {
      final t = DeepUiTokens.of(ctx);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Text('历史记录 (${history.length})', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: t.textPrimary)),
                  const Spacer(),
                  if (history.isNotEmpty)
                    TextButton(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        onClearAll();
                      },
                      child: const Text('清空'),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              if (history.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Text('暂无浏览历史（无痕模式不记录）', style: TextStyle(fontSize: 13, color: t.textSecondary)),
                )
              else
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.5),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: history.length,
                    separatorBuilder: (_, __) => Divider(height: 1, color: t.borderSubtle),
                    itemBuilder: (_, i) {
                      final h = history[i];
                      return ListTile(
                        dense: true,
                        leading: const Icon(Icons.history_rounded, size: 18),
                        title: Text(h.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(h.url, maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: IconButton(
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            onDeleteItem(h.id);
                          },
                        ),
                        onTap: () {
                          Navigator.of(ctx).pop();
                          onOpenUrl(h.url);
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

/// 添加快捷方式 / 书签弹窗。
Future<({String title, String url})?> showQuarkAddShortcutDialog(BuildContext context) {
  final titleCtrl = TextEditingController();
  final urlCtrl = TextEditingController();
  return showDialog<({String title, String url})>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('添加快捷方式'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: '名称', hintText: '例如：文档')),
          const SizedBox(height: 10),
          TextField(controller: urlCtrl, decoration: const InputDecoration(labelText: '网址', hintText: 'https://')),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
        FilledButton(
          onPressed: () {
            final url = urlCtrl.text.trim();
            if (url.isEmpty) return;
            Navigator.of(ctx).pop((
              title: titleCtrl.text.trim().isEmpty ? url : titleCtrl.text.trim(),
              url: url,
            ));
          },
          child: const Text('保存'),
        ),
      ],
    ),
  );
}
