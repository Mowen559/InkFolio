import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/device/device_profile.dart';
import '../../components/desktop_window_controls.dart';
import '../../../domain/models/rule_item.dart';
import '../../components/col_type_sliver_builder.dart';
import '../../components/tv_focusable_card.dart';
import '../../components/tv_remote_input_host.dart';
import 'search_scope.dart';

/// 搜索页顶栏（圆角输入框 + 整合式「搜索 | 范围切换」双段胶囊）
class SearchTopAppBar extends StatelessWidget implements PreferredSizeWidget {
  final Object tapGroupId;
  final TextEditingController controller;
  final FocusNode focusNode;
  final FocusNode? actionFocusNode;
  final String hintText;
  final SearchScope currentScope;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;
  final VoidCallback onSearchPressed;
  final VoidCallback onScopeTap;

  const SearchTopAppBar({
    super.key,
    required this.tapGroupId,
    required this.controller,
    required this.focusNode,
    this.actionFocusNode,
    required this.hintText,
    required this.currentScope,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClear,
    required this.onSearchPressed,
    required this.onScopeTap,
  });

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  static KeyEventResult _moveFocusVertically(BuildContext context, FocusNode node, LogicalKeyboardKey key) {
    final direction = key == LogicalKeyboardKey.arrowDown ? TraversalDirection.down : TraversalDirection.up;
    if (!node.focusInDirection(direction)) {
      if (key == LogicalKeyboardKey.arrowDown) {
        FocusScope.of(context).nextFocus();
      } else {
        FocusScope.of(context).previousFocus();
      }
    }
    return KeyEventResult.handled;
  }

  static KeyEventResult handleInputKeyEvent({
    required BuildContext context,
    required FocusNode node,
    required KeyEvent event,
    required TextEditingController controller,
    required FocusNode actionFocusNode,
  }) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (DeviceProfile.isTv(context) && TvRemoteInputHost.hasActiveIme(context, controller)) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp) {
      return _moveFocusVertically(context, node, key);
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      final textLen = controller.text.length;
      final sel = controller.selection;
      if (textLen == 0 || (sel.isValid && sel.isCollapsed && sel.extentOffset >= textLen)) {
        actionFocusNode.requestFocus();
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.escape && !DeviceProfile.isTv(context)) {
      node.unfocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  static KeyEventResult handleActionKeyEvent({
    required BuildContext context,
    required FocusNode node,
    required KeyEvent event,
    required FocusNode searchFocusNode,
    required VoidCallback onSubmit,
  }) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      searchFocusNode.requestFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp) {
      return _moveFocusVertically(context, node, key);
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.numpadEnter) {
      onSubmit();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);
    final canPop = Navigator.of(context).canPop();

    return AppBar(
      titleSpacing: 0,
      leading: canPop
          ? Padding(
              padding: const EdgeInsets.all(6),
              child: TvFocusable(
                borderRadius: BorderRadius.circular(20),
                scaleMultiplier: isTv ? 1.15 : 1.05,
                showFocusBorder: isTv,
                onTap: () => Navigator.of(context).pop(),
                child: const Center(
                  child: Icon(Icons.arrow_back_ios_new_rounded, size: 18),
                ),
              ),
            )
          : null,
      title: TapRegion(
        groupId: tapGroupId,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (!focusNode.hasFocus) focusNode.requestFocus();
            SystemChannels.textInput.invokeMethod<void>('TextInput.show');
          },
          child: Container(
            height: 40,
            margin: EdgeInsets.only(left: canPop ? 0 : 14, right: 8),
            decoration: BoxDecoration(
              color: isDark
                  ? theme.colorScheme.surfaceContainerHighest.withOpacity(0.35)
                  : theme.colorScheme.surfaceContainerHighest.withOpacity(0.65),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: focusNode.hasFocus
                    ? theme.colorScheme.primary
                    : (isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06)),
                width: focusNode.hasFocus ? 1.8 : 1.0,
              ),
            ),
            child: Row(
              children: [
                const SizedBox(width: 12),
                Icon(Icons.search_rounded, size: 19, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Semantics(
                    label: '搜索输入框',
                    textField: true,
                    child: TextField(
                      controller: controller,
                      focusNode: focusNode,
                      autofocus: false,
                      textAlignVertical: TextAlignVertical.center,
                      style: const TextStyle(fontSize: 13.5),
                      decoration: InputDecoration(
                        filled: false,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(vertical: 10),
                        hintText: hintText,
                        hintStyle: TextStyle(fontSize: 13, color: theme.hintColor.withOpacity(0.7)),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                      ),
                      onTap: () => SystemChannels.textInput.invokeMethod<void>('TextInput.show'),
                      onChanged: onChanged,
                      onSubmitted: onSubmitted,
                    ),
                  ),
                ),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: controller,
                  builder: (_, val, __) => val.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close_rounded, size: 18),
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                          padding: EdgeInsets.zero,
                          onPressed: onClear,
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: Container(
            height: 36,
            decoration: BoxDecoration(
              color: theme.colorScheme.primary,
              borderRadius: BorderRadius.circular(18),
              boxShadow: [
                BoxShadow(
                  color: theme.colorScheme.primary.withOpacity(0.22),
                  blurRadius: 5,
                  offset: const Offset(0, 1.5),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TvFocusable(
                  focusNode: actionFocusNode,
                  onTap: onSearchPressed,
                  onCustomKeyEvent: (node, event) => handleActionKeyEvent(
                    context: context,
                    node: node,
                    event: event,
                    searchFocusNode: focusNode,
                    onSubmit: onSearchPressed,
                  ),
                  borderRadius: const BorderRadius.horizontal(left: Radius.circular(18)),
                  showFocusBorder: isTv,
                  child: ExcludeFocus(
                    child: Semantics(
                      label: '执行搜索',
                      button: true,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 11),
                          shape: const RoundedRectangleBorder(
                            borderRadius: BorderRadius.horizontal(left: Radius.circular(18)),
                          ),
                          minimumSize: const Size(0, 36),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: onSearchPressed,
                        child: Text(
                          '搜索',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: theme.colorScheme.onPrimary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Container(
                  width: 1,
                  height: 16,
                  color: theme.colorScheme.onPrimary.withOpacity(0.28),
                ),
                TvFocusable(
                  onTap: onScopeTap,
                  borderRadius: const BorderRadius.horizontal(right: Radius.circular(18)),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(7, 0, 8, 0),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          currentScope.icon,
                          size: 13,
                          color: theme.colorScheme.onPrimary.withOpacity(0.9),
                        ),
                        const SizedBox(width: 3),
                        Text(
                          currentScope.shortLabel,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.onPrimary,
                          ),
                        ),
                        const SizedBox(width: 1),
                        Icon(
                          Icons.arrow_drop_down_rounded,
                          size: 18,
                          color: theme.colorScheme.onPrimary,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const DesktopWindowControls(),
        const SizedBox(width: 6),
      ],
    );
  }
}

/// 实时搜索联想词下拉浮层
class SearchSuggestionsOverlay extends StatelessWidget {
  final Object tapGroupId;
  final List<String> suggestions;
  final VoidCallback onTapOutside;
  final ValueChanged<String> onSelectSuggestion;

  const SearchSuggestionsOverlay({
    super.key,
    required this.tapGroupId,
    required this.suggestions,
    required this.onTapOutside,
    required this.onSelectSuggestion,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Positioned(
      top: 0,
      left: 14,
      right: 14,
      child: TapRegion(
        groupId: tapGroupId,
        onTapOutside: (_) => onTapOutside(),
        child: Material(
          elevation: 8,
          borderRadius: BorderRadius.circular(16),
          color: isDark ? theme.colorScheme.surface : theme.cardColor,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isDark ? Colors.white.withOpacity(0.1) : Colors.black.withOpacity(0.08),
              ),
            ),
            child: ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 4),
              itemCount: suggestions.length,
              separatorBuilder: (_, __) => Divider(height: 1, color: theme.dividerColor.withOpacity(0.2)),
              itemBuilder: (ctx, i) {
                final s = suggestions[i];
                return ListTile(
                  dense: true,
                  leading: Icon(Icons.search_rounded, size: 18, color: theme.hintColor),
                  title: Text(s, style: const TextStyle(fontSize: 13.5)),
                  trailing: const Icon(Icons.north_west_rounded, size: 14, color: Colors.grey),
                  onTap: () => onSelectSuggestion(s),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// 搜索结果自适应 60 栅格网格列表
class SearchResultsGrid extends StatelessWidget {
  final List<RuleItem> items;
  final bool isTv;
  final bool isExpanded;
  final ValueChanged<RuleItem> onItemTap;

  const SearchResultsGrid({
    super.key,
    required this.items,
    required this.isTv,
    required this.isExpanded,
    required this.onItemTap,
  });

  @override
  Widget build(BuildContext context) {
    return ColTypeSliverBuilder.buildPortalScrollView(
      horizontalPadding: isTv ? 24.0 : (isExpanded ? 20.0 : 12.0),
      verticalPadding: 8,
      maxWidth: isTv ? 1680.0 : double.infinity,
      mainAxisSpacing: isTv ? 14 : 8,
      crossAxisSpacing: isTv ? 14 : 8,
      items: items,
      onItemTap: onItemTap,
    );
  }
}
