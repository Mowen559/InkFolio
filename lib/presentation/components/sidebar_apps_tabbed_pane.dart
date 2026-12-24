import 'package:flutter/material.dart';
import '../../domain/models/rule.dart';
import '../pages/market_page.dart';
import '../theme/deep_ui_tokens.dart';
import 'unified_import_sheet.dart';

/// 侧边栏「我的程序」顶部胶囊切换条 + 统一导入快捷入口：`已安装` ｜ `获取更多`  `[+]`
/// 将原本独立的「规则仓库（非能力底座规则）」内聚到此处。
class SidebarAppsTabbedPane extends StatefulWidget {
  final Widget installedChild;
  final VoidCallback onRefreshRules;
  final ValueChanged<HikerRule>? onOpenRule;

  const SidebarAppsTabbedPane({
    super.key,
    required this.installedChild,
    required this.onRefreshRules,
    this.onOpenRule,
  });

  @override
  State<SidebarAppsTabbedPane> createState() => _SidebarAppsTabbedPaneState();
}

class _SidebarAppsTabbedPaneState extends State<SidebarAppsTabbedPane> {
  int _tab = 0; // 0: 已安装 | 1: 获取更多

  void _openImport() {
    UnifiedImportSheet.show(
      context,
      onReloadRules: () async => widget.onRefreshRules(),
      onOpenRule: widget.onOpenRule,
    );
  }

  Widget _buildSegment({
    required int index,
    required String label,
    required ThemeData theme,
    required bool isDark,
  }) {
    final selected = _tab == index;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () {
          if (_tab != index) setState(() => _tab = index);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected
                ? (isDark
                    ? theme.colorScheme.surfaceContainerHigh
                    : theme.colorScheme.surface)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: Colors.black.withOpacity(isDark ? 0.24 : 0.06),
                      blurRadius: 6,
                      offset: const Offset(0, 1.5),
                    ),
                  ]
                : null,
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected
                  ? theme.colorScheme.primary
                  : theme.textTheme.bodyMedium?.color?.withOpacity(0.72),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final t = DeepUiTokens.of(context);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 8, 2),
          child: Row(
            children: [
              Expanded(
                child: Container(
                  key: const ValueKey('apps_mode_tabs'),
                  height: 34,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest
                        .withOpacity(isDark ? 0.42 : 0.65),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      _buildSegment(
                        index: 0,
                        label: '已安装',
                        theme: theme,
                        isDark: isDark,
                      ),
                      const SizedBox(width: 2),
                      _buildSegment(
                        index: 1,
                        label: '获取更多',
                        theme: theme,
                        isDark: isDark,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Tooltip(
                message: '导入',
                child: InkWell(
                  key: const ValueKey('apps_header_import_btn'),
                  borderRadius: BorderRadius.circular(10),
                  onTap: _openImport,
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: t.accentSoft,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: t.accent.withOpacity(0.28),
                        width: 0.8,
                      ),
                    ),
                    child: Icon(Icons.add_rounded, size: 19, color: t.accent),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: _tab == 0
              ? widget.installedChild
              : MarketPage(
                  embedded: true,
                  scope: MarketRuleScope.apps,
                  hidePlazaTab: true,
                  hideSourceConfigButton: true,
                  embeddedTitle: '',
                  onOpenRule: (rule) {
                    widget.onRefreshRules();
                    widget.onOpenRule?.call(rule);
                  },
                ),
        ),
      ],
    );
  }
}
