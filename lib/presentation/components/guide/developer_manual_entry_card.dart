import 'package:flutter/material.dart';
import '../../../core/rules/manual/developer_manual_models.dart';
import '../tv_focusable_card.dart';
import 'developer_manual_page.dart';

/// 侧边栏「教程引导」中的紧凑型开发者手册入口栏（保留首屏视频可见空间）
class DeveloperManualEntryCard extends StatelessWidget {
  final VoidCallback? onCloseSidebar;

  const DeveloperManualEntryCard({super.key, this.onCloseSidebar});

  void _open(BuildContext context, [ManualTabId initialTab = ManualTabId.overview]) {
    onCloseSidebar?.call();
    DeveloperManualPage.open(context, initialTab: initialTab);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return TvFocusable(
      key: const ValueKey('tutorial_open_dev_manual_btn'),
      borderRadius: BorderRadius.circular(10),
      onTap: () => _open(context),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: colors.secondaryContainer.withOpacity(0.28),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colors.secondary.withOpacity(0.24)),
        ),
        child: Row(
          children: [
            Icon(Icons.menu_book_rounded, size: 17, color: colors.secondary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '开发者手册（海阔规则 · DSL v1/v2/v3）',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: theme.textTheme.bodyMedium?.color,
                ),
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 18, color: colors.secondary),
          ],
        ),
      ),
    );
  }
}
