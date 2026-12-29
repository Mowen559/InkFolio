import 'dart:io';
import 'package:flutter/material.dart';
import '../../../core/kernel/contribution_registry.dart';
import '../../../core/kernel/slot_shortcut_codec.dart';
import '../../theme/deep_ui_tokens.dart';
import 'quark_browser_models.dart';

/// 极简夸克风桌面顶栏：仅保留高频按键，零冗余零溢出。
class QuarkBrowserDesktopBar extends StatelessWidget {
  final QuarkTabEntry tab;
  final TextEditingController addressController;
  final FocusNode addressFocus;
  final bool showStart;
  final bool isBookmarked;
  final int tabCount;
  final VoidCallback onBack;
  final VoidCallback onForward;
  final VoidCallback onReload;
  final VoidCallback onHome;
  final ValueChanged<String> onSubmit;
  final VoidCallback onToggleBookmark;
  final VoidCallback onOpenTabSwitcher;
  final ValueChanged<String> onMenuAction;
  final int mediaCount;
  final VoidCallback? onOpenMedia;
  final Widget? trailingSlot;

  const QuarkBrowserDesktopBar({
    super.key,
    required this.tab,
    required this.addressController,
    required this.addressFocus,
    required this.showStart,
    required this.isBookmarked,
    required this.tabCount,
    required this.onBack,
    required this.onForward,
    required this.onReload,
    required this.onHome,
    required this.onSubmit,
    required this.onToggleBookmark,
    required this.onOpenTabSwitcher,
    required this.onMenuAction,
    this.mediaCount = 0,
    this.onOpenMedia,
    this.trailingSlot,
  });

  @override
  Widget build(BuildContext context) {
    final t = DeepUiTokens.of(context);
    final isDark = t.brightness == Brightness.dark;
    final onWeb = !showStart && !tab.isStartPage;
    return LayoutBuilder(builder: (context, constraints) {
      final narrow = constraints.maxWidth < 560;
      final rightClearance = (!narrow && (Platform.isWindows || Platform.isLinux || Platform.isMacOS))
          ? 164.0
          : 8.0;
      final iconPad = narrow ? const BoxConstraints(minWidth: 32, minHeight: 32) : null;
      return Container(
      height: 50,
      padding: EdgeInsets.fromLTRB(narrow ? 6 : 10, 0, rightClearance, 0),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withOpacity(0.03) : Colors.white.withOpacity(0.88),
        border: Border(bottom: BorderSide(color: t.borderSubtle, width: 0.7)),
      ),
      child: Row(
        children: [
          IconButton(icon: const Icon(Icons.arrow_back_rounded, size: 19), padding: narrow ? EdgeInsets.zero : const EdgeInsets.all(8), constraints: iconPad, tooltip: '后退', onPressed: onWeb ? onBack : null),
          IconButton(icon: const Icon(Icons.arrow_forward_rounded, size: 19), padding: narrow ? EdgeInsets.zero : const EdgeInsets.all(8), constraints: iconPad, tooltip: '前进', onPressed: onWeb ? onForward : null),
          IconButton(icon: Icon(onWeb ? Icons.refresh_rounded : Icons.home_rounded, size: 19), padding: narrow ? EdgeInsets.zero : const EdgeInsets.all(8), constraints: iconPad, tooltip: onWeb ? '刷新' : '起始页', onPressed: onWeb ? onReload : onHome),
          SizedBox(width: narrow ? 4 : 6),
          Expanded(
            child: Container(
              height: 34,
              padding: EdgeInsets.symmetric(horizontal: narrow ? 10 : 14),
              decoration: BoxDecoration(
                color: isDark ? Colors.white.withOpacity(0.07) : const Color(0xFFF3F4F8),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: addressController,
                      focusNode: addressFocus,
                      onSubmitted: onSubmit,
                      style: TextStyle(fontSize: 13, color: t.textPrimary),
                      decoration: InputDecoration(
                        hintText: '搜索或输入网址',
                        hintStyle: TextStyle(fontSize: 12.5, color: t.textSecondary),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                  if (onWeb)
                    InkWell(
                      onTap: onToggleBookmark,
                      child: Icon(
                        isBookmarked ? Icons.star_rounded : Icons.star_border_rounded,
                        size: 18,
                        color: isBookmarked ? Colors.amber.shade600 : t.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
          ),
          SizedBox(width: narrow ? 4 : 8),
          if (onWeb && !narrow)
            IconButton(icon: const Icon(Icons.home_outlined, size: 19), tooltip: '起始页', onPressed: onHome),
          if (onWeb && mediaCount > 0 && onOpenMedia != null)
            QuarkMediaCountBadge(count: mediaCount, onTap: onOpenMedia!),
          if (trailingSlot != null) trailingSlot!,
          QuarkTabCountBadge(count: tabCount, onTap: onOpenTabSwitcher),
          QuarkMoreMenuButton(ua: tab.ua, onSelected: onMenuAction),
        ],
      ),
      );
    });
  }
}

/// 夸克风移动端极简 5 键底栏。
class QuarkBrowserMobileBar extends StatelessWidget {
  final QuarkTabEntry tab;
  final bool showStart;
  final int tabCount;
  final VoidCallback onBack;
  final VoidCallback onForward;
  final VoidCallback onHome;
  final VoidCallback onOpenTabSwitcher;
  final ValueChanged<String> onMenuAction;
  final int mediaCount;
  final VoidCallback? onOpenMedia;
  final Widget? trailingSlot;

  const QuarkBrowserMobileBar({
    super.key,
    required this.tab,
    required this.showStart,
    required this.tabCount,
    required this.onBack,
    required this.onForward,
    required this.onHome,
    required this.onOpenTabSwitcher,
    required this.onMenuAction,
    this.mediaCount = 0,
    this.onOpenMedia,
    this.trailingSlot,
  });

  @override
  Widget build(BuildContext context) {
    final t = DeepUiTokens.of(context);
    final isDark = t.brightness == Brightness.dark;
    final onWeb = !showStart && !tab.isStartPage;
    return Container(
      height: 54,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF171920) : Colors.white.withOpacity(0.96),
        border: Border(top: BorderSide(color: t.borderSubtle, width: 0.7)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          IconButton(icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18), onPressed: onWeb ? onBack : null),
          IconButton(icon: const Icon(Icons.arrow_forward_ios_rounded, size: 18), onPressed: onWeb ? onForward : null),
          IconButton(icon: Icon(onWeb ? Icons.home_rounded : Icons.search_rounded, size: 22), onPressed: onHome),
          if (onWeb && mediaCount > 0 && onOpenMedia != null)
            QuarkMediaCountBadge(count: mediaCount, onTap: onOpenMedia!),
          if (trailingSlot != null) trailingSlot!,
          QuarkTabCountBadge(count: tabCount, onTap: onOpenTabSwitcher),
          QuarkMoreMenuButton(ua: tab.ua, onSelected: onMenuAction),
        ],
      ),
    );
  }
}

class QuarkMediaCountBadge extends StatelessWidget {
  final int count;
  final VoidCallback onTap;

  const QuarkMediaCountBadge({super.key, required this.count, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = DeepUiTokens.of(context);
    return InkWell(
      key: const ValueKey('quark_media_count_btn'),
      borderRadius: BorderRadius.circular(99),
      onTap: onTap,
      child: Tooltip(
        message: '查看嗅探到的 $count 个媒体资源',
        child: Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 7),
          margin: const EdgeInsets.symmetric(horizontal: 3),
          decoration: BoxDecoration(
            color: t.accentSoft,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: t.accent.withOpacity(0.45), width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.play_arrow_rounded, size: 15, color: t.accent),
              Text(
                '$count',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: t.accent),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class QuarkTabCountBadge extends StatelessWidget {
  final int count;
  final VoidCallback onTap;

  const QuarkTabCountBadge({super.key, required this.count, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = DeepUiTokens.of(context);
    return InkWell(
      key: const ValueKey('quark_tab_count_btn'),
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        width: 24,
        height: 24,
        margin: const EdgeInsets.symmetric(horizontal: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: t.textPrimary.withOpacity(0.72), width: 1.5),
        ),
        child: Text(
          '$count',
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: t.textPrimary),
        ),
      ),
    );
  }
}

class QuarkMoreMenuButton extends StatelessWidget {
  final String ua;
  final ValueChanged<String> onSelected;

  const QuarkMoreMenuButton({super.key, required this.ua, required this.onSelected});

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_horiz_rounded, size: 21),
      tooltip: '更多',
      onSelected: onSelected,
      itemBuilder: (_) {
        final devSc = ContributionRegistry.instance.extensions.effectiveBrowserDevToolsShortcut();
        return [
          const PopupMenuItem(value: 'bookmarks', child: Text('书签')),
          const PopupMenuItem(value: 'history', child: Text('历史记录')),
          const PopupMenuDivider(),
          PopupMenuItem(value: 'ua', child: Text(ua == 'desktop' ? '切换手机版' : '切换电脑版')),
          PopupMenuItem(
            value: 'devtools',
            child: Text(SlotShortcutCodec.formatWithShortcut('开发者工具 / 扩展', devSc)),
          ),
          const PopupMenuItem(value: 'clear', child: Text('清理站点缓存')),
        ];
      },
    );
  }
}
