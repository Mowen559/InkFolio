import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/device/device_profile.dart';
import '../components/tv_focusable_card.dart';
export 'deep_app_host_page.dart';

/// 精致高定胶囊筛选条（对齐客户端 FilterBar 深浅双色板与 0.8px 极细描边，支持 TV 遥控器横向跟焦）
class DslModernFilterStrip extends StatelessWidget {
  final List<Map<dynamic, dynamic>> options;
  final String activeValue;
  final String variant;
  final void Function(String val, dynamic label) onSelect;

  const DslModernFilterStrip({
    super.key,
    required this.options,
    required this.activeValue,
    required this.variant,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: options.map((opt) {
          final val = opt['value']?.toString() ?? '';
          final label = opt['label']?.toString() ?? val;
          final active = val == activeValue;
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TvFocusable(
              scaleMultiplier: isTv ? 1.07 : 1.04,
              borderRadius: BorderRadius.circular(20),
              onTap: () => onSelect(val, opt['label']),
              builder: (_, isFocused) {
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: EdgeInsets.symmetric(horizontal: isTv ? 18 : 15, vertical: isTv ? 8 : 6.5),
                  decoration: BoxDecoration(
                    gradient: active
                        ? LinearGradient(
                            colors: [theme.colorScheme.primary, theme.colorScheme.primary.withOpacity(0.86)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          )
                        : null,
                    color: active
                        ? null
                        : (isFocused
                            ? theme.colorScheme.primary.withOpacity(isDark ? 0.24 : 0.12)
                            : (isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9))),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: isFocused
                          ? (active ? Colors.white : theme.colorScheme.primary)
                          : (active ? Colors.transparent : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0))),
                      width: isFocused ? 1.8 : 0.8,
                    ),
                    boxShadow: (active || isFocused)
                        ? [
                            BoxShadow(
                              color: theme.colorScheme.primary.withOpacity(isFocused ? 0.36 : 0.22),
                              blurRadius: 10,
                              offset: const Offset(0, 3),
                            ),
                          ]
                        : null,
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: isTv ? 13.5 : 12.5,
                      fontWeight: (active || isFocused) ? FontWeight.w700 : FontWeight.w500,
                      color: active
                          ? Colors.white
                          : (isFocused
                              ? (isDark ? Colors.white : theme.colorScheme.primary)
                              : (isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155))),
                    ),
                  ),
                );
              },
            ),
          );
        }).toList(),
      ),
    );
  }
}

/// 极简高定胶囊快搜框（防 TV 方向键死锁，浅色/深色细腻石板质感）
class DslModernSearchBox extends StatefulWidget {
  final String initialText;
  final String placeholder;
  final ValueChanged<String> onSubmit;

  const DslModernSearchBox({
    super.key,
    required this.initialText,
    required this.placeholder,
    required this.onSubmit,
  });

  @override
  State<DslModernSearchBox> createState() => _DslModernSearchBoxState();
}

class _DslModernSearchBoxState extends State<DslModernSearchBox> {
  late final TextEditingController _ctrl = TextEditingController(text: widget.initialText);
  final FocusNode _outerFocus = FocusNode();
  final FocusNode _inputFocus = FocusNode();
  final FocusNode _submitFocus = FocusNode();
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _inputFocus.addListener(() {
      if (!_inputFocus.hasFocus && mounted && _editing) setState(() => _editing = false);
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _outerFocus.dispose();
    _inputFocus.dispose();
    _submitFocus.dispose();
    super.dispose();
  }

  void _enterEditMode() {
    setState(() => _editing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _inputFocus.requestFocus();
    });
  }

  void _exitEditModeToOuter() {
    _inputFocus.unfocus();
    setState(() => _editing = false);
    _outerFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);

    return Row(
      children: [
        Expanded(
          child: TvFocusable(
            focusNode: _outerFocus,
            scaleMultiplier: 1.02,
            borderRadius: BorderRadius.circular(20),
            onTap: _enterEditMode,
            onCustomKeyEvent: (node, event) {
              if (event is! KeyDownEvent || !node.hasPrimaryFocus) return KeyEventResult.ignored;
              if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                _submitFocus.requestFocus();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            builder: (_, isOuterFocused) {
              return Focus(
                onKeyEvent: (_, event) {
                  if (!_editing || event is! KeyDownEvent) return KeyEventResult.ignored;
                  if (event.logicalKey == LogicalKeyboardKey.escape ||
                      event.logicalKey == LogicalKeyboardKey.goBack ||
                      event.logicalKey == LogicalKeyboardKey.arrowDown ||
                      event.logicalKey == LogicalKeyboardKey.arrowUp) {
                    final dir = event.logicalKey == LogicalKeyboardKey.arrowUp
                        ? TraversalDirection.up
                        : TraversalDirection.down;
                    _exitEditModeToOuter();
                    if (event.logicalKey == LogicalKeyboardKey.arrowDown ||
                        event.logicalKey == LogicalKeyboardKey.arrowUp) {
                      _outerFocus.focusInDirection(dir);
                    }
                    return KeyEventResult.handled;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                    final sel = _ctrl.selection;
                    if (_ctrl.text.isEmpty || (sel.isValid && sel.baseOffset >= _ctrl.text.length)) {
                      _inputFocus.unfocus();
                      setState(() => _editing = false);
                      _submitFocus.requestFocus();
                      return KeyEventResult.handled;
                    }
                  }
                  return KeyEventResult.ignored;
                },
                child: Container(
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: (_editing || isOuterFocused)
                          ? theme.colorScheme.primary
                          : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                      width: (_editing || isOuterFocused) ? 1.5 : 0.8,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.search_rounded, size: 16, color: theme.hintColor),
                      const SizedBox(width: 6),
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _enterEditMode,
                          child: AbsorbPointer(
                            absorbing: isTv && !_editing,
                            child: TextField(
                              controller: _ctrl,
                              focusNode: _inputFocus,
                              canRequestFocus: !isTv || _editing,
                              style: const TextStyle(fontSize: 12.5),
                              decoration: InputDecoration(
                                hintText: widget.placeholder.isNotEmpty ? widget.placeholder : '搜索影片、剧集、演员...',
                                hintStyle: TextStyle(fontSize: 12, color: theme.hintColor),
                                border: InputBorder.none,
                                isDense: true,
                                contentPadding: EdgeInsets.zero,
                              ),
                              onChanged: (_) => setState(() {}),
                              onTap: () {
                                if (!_editing) setState(() => _editing = true);
                              },
                              onSubmitted: (kw) {
                                widget.onSubmit(kw.trim());
                                if (isTv) _exitEditModeToOuter();
                              },
                            ),
                          ),
                        ),
                      ),
                      if (_ctrl.text.isNotEmpty)
                        GestureDetector(
                          onTap: () {
                            _ctrl.clear();
                            setState(() {});
                            widget.onSubmit('');
                          },
                          child: Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child: Icon(Icons.close_rounded, size: 14, color: theme.hintColor),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(width: 6),
        TvFocusable(
          focusNode: _submitFocus,
          scaleMultiplier: 1.06,
          borderRadius: BorderRadius.circular(20),
          onTap: () => widget.onSubmit(_ctrl.text.trim()),
          onCustomKeyEvent: (node, event) {
            if (event is! KeyDownEvent || !node.hasPrimaryFocus) return KeyEventResult.ignored;
            if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
              _outerFocus.requestFocus();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: theme.colorScheme.primary,
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Text('搜索', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
          ),
        ),
      ],
    );
  }
}
