import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/device/device_profile.dart';
import '../components/tv_focusable_card.dart';
import 'dsl_search_popover_panel.dart';

/// 规范化搜索热搜/联想返回条目
List<Map<String, String>> normalizeDslSearchItems(dynamic raw, {String defaultBadge = ''}) {
  if (raw is! List) return const [];
  final out = <Map<String, String>>[];
  for (final e in raw) {
    if (e is String && e.trim().isNotEmpty) {
      out.add({'title': e.trim(), 'subtitle': '', 'badge': defaultBadge});
    } else if (e is Map) {
      final title = '${e['keyword'] ?? e['title'] ?? e['name'] ?? ''}'.trim();
      if (title.isEmpty) continue;
      final subtitle = '${e['subtitle'] ?? e['artist'] ?? ''}'.trim();
      final badge = '${e['badge'] ?? e['type'] ?? e['category'] ?? defaultBadge}'.trim();
      out.add({'title': title, 'subtitle': subtitle, 'badge': badge});
    }
  }
  return out;
}

/// 胶囊搜索框悬浮联想与历史面板定位容器
class DslSearchPopoverOverlay extends StatelessWidget {
  final LayerLink layerLink;
  final Object tapGroupId;
  final double overlayWidth;
  final String query;
  final bool showHistory;
  final bool loadingHot;
  final bool loadingSuggest;
  final List<String> history;
  final List<Map<String, String>> hotItems;
  final List<Map<String, String>> suggestItems;
  final ValueChanged<String> onSelectKeyword;
  final VoidCallback onClearHistory;
  final FocusScopeNode popoverFocusScope;
  final FocusNode firstKeywordFocus;
  final VoidCallback onExitUp;
  final VoidCallback onDismiss;

  const DslSearchPopoverOverlay({
    super.key,
    required this.layerLink,
    required this.tapGroupId,
    required this.overlayWidth,
    required this.query,
    required this.showHistory,
    required this.loadingHot,
    required this.loadingSuggest,
    required this.history,
    required this.hotItems,
    required this.suggestItems,
    required this.onSelectKeyword,
    required this.onClearHistory,
    required this.popoverFocusScope,
    required this.firstKeywordFocus,
    required this.onExitUp,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final hasEmptyContent = history.isNotEmpty || hotItems.isNotEmpty || loadingHot;
    if (query.isEmpty && !hasEmptyContent) return const SizedBox.shrink();
    if (query.isNotEmpty && suggestItems.isEmpty && !loadingSuggest) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final screenW = MediaQuery.sizeOf(context).width;
    final cardW = math.min(overlayWidth, screenW - 24);

    return Positioned(
      left: 0,
      top: 0,
      child: CompositedTransformFollower(
        link: layerLink,
        showWhenUnlinked: false,
        offset: const Offset(0, 46),
        child: TextFieldTapRegion(
          child: TapRegion(
            groupId: tapGroupId,
            child: Material(
              elevation: 8,
              color: isDark ? const Color(0xFF1E293B) : Colors.white,
              borderRadius: BorderRadius.circular(14),
              clipBehavior: Clip.antiAlias,
              child: Container(
                width: cardW,
                constraints: const BoxConstraints(maxHeight: 360),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
                    width: 0.9,
                  ),
                ),
                child: DslSearchPopoverPanel(
                  query: query,
                  showHistory: showHistory,
                  loadingHot: loadingHot,
                  loadingSuggest: loadingSuggest,
                  history: history,
                  hotItems: hotItems,
                  suggestItems: suggestItems,
                  onSelectKeyword: onSelectKeyword,
                  onClearHistory: onClearHistory,
                  popoverFocusScope: popoverFocusScope,
                  firstKeywordFocus: firstKeywordFocus,
                  onExitUp: onExitUp,
                  onDismiss: onDismiss,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 胶囊搜索框内置清空按钮（支持鼠标点击与遥控器 D-Pad 焦点衔接）
class DslSearchClearButton extends StatelessWidget {
  final FocusNode focusNode;
  final VoidCallback onTap;
  final VoidCallback onLeft;
  final VoidCallback onRight;
  final bool Function() onDown;

  const DslSearchClearButton({
    super.key,
    required this.focusNode,
    required this.onTap,
    required this.onLeft,
    required this.onRight,
    required this.onDown,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);

    return TvFocusable(
      focusNode: focusNode,
      scaleMultiplier: isTv ? 1.08 : 1.0,
      borderRadius: BorderRadius.circular(14),
      showFocusBorder: false,
      showFocusShadow: false,
      onTap: onTap,
      onCustomKeyEvent: (node, event) {
        if (event is! KeyDownEvent || !node.hasPrimaryFocus) return KeyEventResult.ignored;
        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.arrowLeft) {
          onLeft();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowRight) {
          onRight();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowDown && onDown()) {
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      builder: (_, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        width: 26,
        height: 26,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: focused ? theme.colorScheme.primary.withOpacity(isDark ? 0.28 : 0.14) : Colors.transparent,
          shape: BoxShape.circle,
          border: focused ? Border.all(color: theme.colorScheme.primary, width: 1.3) : null,
        ),
        child: Icon(
          Icons.close_rounded,
          size: 15,
          color: focused ? theme.colorScheme.primary : theme.hintColor,
        ),
      ),
    );
  }
}

/// 胶囊搜索框右侧主搜索按钮（支持遥控器左退与下探联想）
class DslSearchSubmitButton extends StatelessWidget {
  final FocusNode focusNode;
  final VoidCallback onTap;
  final VoidCallback onLeft;
  final bool Function() onDown;

  const DslSearchSubmitButton({
    super.key,
    required this.focusNode,
    required this.onTap,
    required this.onLeft,
    required this.onDown,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isTv = DeviceProfile.isTv(context);

    return TvFocusable(
      focusNode: focusNode,
      scaleMultiplier: isTv ? 1.06 : 1.02,
      borderRadius: BorderRadius.circular(20),
      showFocusBorder: false,
      showFocusShadow: isTv,
      onTap: onTap,
      onCustomKeyEvent: (node, event) {
        if (event is! KeyDownEvent || !node.hasPrimaryFocus) return KeyEventResult.ignored;
        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.arrowLeft) {
          onLeft();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowDown && onDown()) {
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      builder: (_, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: theme.colorScheme.primary,
          borderRadius: BorderRadius.circular(20),
          border: focused ? Border.all(color: Colors.white.withOpacity(0.92), width: 1.8) : null,
          boxShadow: focused ? [BoxShadow(color: theme.colorScheme.primary.withOpacity(0.35), blurRadius: 10)] : null,
        ),
        child: const Text('搜索', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white)),
      ),
    );
  }
}
