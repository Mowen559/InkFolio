import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/device/device_profile.dart';
import '../components/tv_focusable_card.dart';

/// 胶囊搜索框悬浮联想与历史/热搜面板内容（支持鼠标点击与遥控器 D-Pad 焦点穿梭）
class DslSearchPopoverPanel extends StatelessWidget {
  final String query;
  final bool showHistory;
  final bool loadingHot;
  final bool loadingSuggest;
  final List<String> history;
  final List<Map<String, String>> hotItems;
  final List<Map<String, String>> suggestItems;
  final ValueChanged<String> onSelectKeyword;
  final VoidCallback onClearHistory;
  final FocusScopeNode? popoverFocusScope;
  final FocusNode? firstKeywordFocus;
  final VoidCallback? onExitUp;
  final VoidCallback? onDismiss;

  const DslSearchPopoverPanel({
    super.key,
    required this.query,
    required this.showHistory,
    required this.loadingHot,
    required this.loadingSuggest,
    required this.history,
    required this.hotItems,
    required this.suggestItems,
    required this.onSelectKeyword,
    required this.onClearHistory,
    this.popoverFocusScope,
    this.firstKeywordFocus,
    this.onExitUp,
    this.onDismiss,
  });

  KeyEventResult _handleItemKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || !node.hasPrimaryFocus) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape ||
        event.logicalKey == LogicalKeyboardKey.goBack) {
      onDismiss?.call();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      final moved = node.focusInDirection(TraversalDirection.up);
      if (!moved ||
          (popoverFocusScope != null &&
              FocusManager.instance.primaryFocus != null &&
              !popoverFocusScope!.descendants.contains(FocusManager.instance.primaryFocus))) {
        onExitUp?.call();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return FocusScope(
      node: popoverFocusScope,
      child: FocusTraversalGroup(
        policy: ReadingOrderTraversalPolicy(),
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
          child: query.isEmpty ? _buildEmptyPanel(context, theme, isDark) : _buildSuggestPanel(context, theme, isDark),
        ),
      ),
    );
  }

  Widget _buildEmptyPanel(BuildContext context, ThemeData theme, bool isDark) {
    final accent = theme.colorScheme.primary;
    final hasHist = showHistory && history.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hasHist) ...[
          Row(
            children: [
              Text('历史搜索', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface)),
              const Spacer(),
              _PopoverFocusTile(
                borderRadius: BorderRadius.circular(12),
                onTap: onClearHistory,
                onKeyEvent: _handleItemKey,
                builder: (_, focused) => AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: focused ? accent.withOpacity(isDark ? 0.22 : 0.10) : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                    border: focused ? Border.all(color: accent, width: 1.2) : null,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.delete_outline_rounded, size: 14, color: focused ? accent : theme.hintColor),
                      const SizedBox(width: 3),
                      Text('清空', style: TextStyle(fontSize: 11.5, color: focused ? accent : theme.hintColor)),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < history.length; i++)
                _PopoverFocusTile(
                  focusNode: i == 0 ? firstKeywordFocus : null,
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => onSelectKeyword(history[i]),
                  onKeyEvent: _handleItemKey,
                  builder: (_, focused) => AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: focused
                          ? accent.withOpacity(isDark ? 0.24 : 0.12)
                          : (isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9)),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: focused ? accent : Colors.transparent,
                        width: 1.3,
                      ),
                    ),
                    child: Text(
                      history[i],
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: focused ? FontWeight.w600 : FontWeight.w400,
                        color: focused ? accent : theme.colorScheme.onSurface.withAlpha(220),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (hotItems.isNotEmpty || loadingHot) const SizedBox(height: 14),
        ],
        if (loadingHot && hotItems.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 8),
                Text('正在获取热搜推荐...', style: TextStyle(fontSize: 12, color: theme.hintColor)),
              ],
            ),
          ),
        if (hotItems.isNotEmpty) ...[
          Text('热搜推荐', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface)),
          const SizedBox(height: 6),
          for (var i = 0; i < hotItems.length; i++)
            _PopoverFocusTile(
              focusNode: (!hasHist && i == 0) ? firstKeywordFocus : null,
              borderRadius: BorderRadius.circular(10),
              onTap: () => onSelectKeyword(hotItems[i]['title']!),
              onKeyEvent: _handleItemKey,
              builder: (_, focused) => AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 8),
                decoration: BoxDecoration(
                  color: focused ? accent.withOpacity(isDark ? 0.20 : 0.08) : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: focused ? accent : Colors.transparent, width: 1.2),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 20,
                      height: 20,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: i < 3
                            ? accent.withOpacity(isDark ? 0.25 : 0.12)
                            : (isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9)),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '${i + 1}',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: i < 3 ? accent : theme.hintColor,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        hotItems[i]['title']!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: focused ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildSuggestPanel(BuildContext context, ThemeData theme, bool isDark) {
    final accent = theme.colorScheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (loadingSuggest && suggestItems.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 8),
                Text('正在联想匹配...', style: TextStyle(fontSize: 12, color: theme.hintColor)),
              ],
            ),
          ),
        for (var i = 0; i < suggestItems.length; i++) ...[
          _PopoverFocusTile(
            focusNode: i == 0 ? firstKeywordFocus : null,
            borderRadius: BorderRadius.circular(10),
            onTap: () => onSelectKeyword(suggestItems[i]['title'] ?? ''),
            onKeyEvent: _handleItemKey,
            builder: (_, focused) {
              final item = suggestItems[i];
              final badge = (item['badge'] ?? '').trim();
              final sub = (item['subtitle'] ?? '').trim();
              return AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                decoration: BoxDecoration(
                  color: focused ? accent.withOpacity(isDark ? 0.20 : 0.08) : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: focused ? accent : Colors.transparent, width: 1.2),
                ),
                child: Row(
                  children: [
                    if (badge.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: focused
                              ? accent.withOpacity(isDark ? 0.28 : 0.14)
                              : (isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9)),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          badge,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: focused ? accent : theme.hintColor,
                          ),
                        ),
                      )
                    else
                      Icon(Icons.search_rounded, size: 14, color: focused ? accent : theme.hintColor),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _buildHighlightedText(
                        item['title'] ?? '',
                        query,
                        accent,
                        theme.colorScheme.onSurface,
                      ),
                    ),
                    if (sub.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Text(
                          sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ],
      ],
    );
  }

  Widget _buildHighlightedText(String text, String query, Color highlightColor, Color normalColor) {
    final lowerText = text.toLowerCase();
    final lowerQuery = query.toLowerCase();
    final idx = lowerText.indexOf(lowerQuery);
    if (idx < 0 || query.isEmpty) {
      return Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: normalColor));
    }
    return RichText(
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      text: TextSpan(
        style: TextStyle(fontSize: 12.5, color: normalColor),
        children: [
          if (idx > 0) TextSpan(text: text.substring(0, idx)),
          TextSpan(
            text: text.substring(idx, idx + query.length),
            style: TextStyle(color: highlightColor, fontWeight: FontWeight.w600),
          ),
          if (idx + query.length < text.length) TextSpan(text: text.substring(idx + query.length)),
        ],
      ),
    );
  }
}

class _PopoverFocusTile extends StatelessWidget {
  final FocusNode? focusNode;
  final BorderRadius borderRadius;
  final VoidCallback onTap;
  final KeyEventResult Function(FocusNode node, KeyEvent event) onKeyEvent;
  final Widget Function(BuildContext context, bool focused) builder;

  const _PopoverFocusTile({
    this.focusNode,
    required this.borderRadius,
    required this.onTap,
    required this.onKeyEvent,
    required this.builder,
  });

  @override
  Widget build(BuildContext context) {
    final isTv = DeviceProfile.isTv(context);
    return TvFocusable(
      focusNode: focusNode,
      borderRadius: borderRadius,
      scaleMultiplier: isTv ? 1.03 : 1.0,
      showFocusBorder: false,
      showFocusShadow: isTv,
      onTap: onTap,
      onCustomKeyEvent: onKeyEvent,
      builder: builder,
    );
  }
}
