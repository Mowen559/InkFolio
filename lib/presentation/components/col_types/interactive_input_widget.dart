import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/device/device_profile.dart';
import '../../../domain/models/rule_item.dart';
import '../tv_focusable_card.dart';
import '../tv_remote_input_host.dart';
import 'interactive_input_tile.dart';

/// 交互式输入框与 TV 遥控器焦距导航组件 (InteractiveInputWidget)
class InteractiveInputWidget extends StatefulWidget {
  final RuleItem item;
  final void Function(RuleItem item) onSubmit;
  final String? ruleTitle;

  const InteractiveInputWidget({
    super.key,
    required this.item,
    required this.onSubmit,
    this.ruleTitle,
  });

  @override
  State<InteractiveInputWidget> createState() => _InteractiveInputWidgetState();
}

class _InteractiveInputWidgetState extends State<InteractiveInputWidget> {
  late TextEditingController _controller;
  late final FocusNode _focusNode;
  late final FocusNode _submitFocusNode;
  Timer? _onChangeDebounce;
  bool get _hasSubmit => widget.item.extra['titleVisible'] != false && widget.item.extra['title_visible'] != false;

  @override
  void initState() {
    super.initState();
    final defaultVal = widget.item.extra['defaultValue']?.toString() ?? widget.item.input ?? '';
    _controller = TextEditingController(text: defaultVal);
    _focusNode = FocusNode(onKeyEvent: _handleInputKeyEvent)..addListener(_onFocusChange);
    _submitFocusNode = FocusNode()..addListener(_onFocusChange);
  }

  void _onFocusChange() {
    if (mounted) setState(() {});
  }

  KeyEventResult? _handleVerticalNav(FocusNode node, LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.arrowDown) {
      if (!node.focusInDirection(TraversalDirection.down)) FocusScope.of(context).nextFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (!node.focusInDirection(TraversalDirection.up)) FocusScope.of(context).previousFocus();
      return KeyEventResult.handled;
    }
    return null;
  }

  KeyEventResult _handleInputKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (DeviceProfile.isTv(context) && TvRemoteInputHost.hasActiveIme(context, _controller)) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final vertical = _handleVerticalNav(node, key);
    if (vertical != null) return vertical;

    if (key == LogicalKeyboardKey.arrowRight) {
      final textLen = _controller.text.length;
      final sel = _controller.selection;
      if (_hasSubmit && (textLen == 0 || (sel.isValid && sel.isCollapsed && sel.extentOffset >= textLen))) {
        _submitFocusNode.requestFocus();
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.escape && !DeviceProfile.isTv(context)) {
      _focusNode.unfocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleSubmitKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _focusNode.requestFocus();
      return KeyEventResult.handled;
    }
    final vertical = _handleVerticalNav(node, key);
    if (vertical != null) return vertical;

    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.numpadEnter) {
      _triggerSubmit();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void didUpdateWidget(covariant InteractiveInputWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldDefaultVal = oldWidget.item.extra['defaultValue']?.toString() ?? oldWidget.item.input ?? '';
    final newDefaultVal = widget.item.extra['defaultValue']?.toString() ?? widget.item.input ?? '';
    if (newDefaultVal != oldDefaultVal &&
        !_focusNode.hasFocus &&
        newDefaultVal != _controller.text &&
        newDefaultVal.isNotEmpty) {
      _controller.value = TextEditingValue(
        text: newDefaultVal,
        selection: TextSelection.collapsed(offset: newDefaultVal.length),
      );
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _submitFocusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    _submitFocusNode.dispose();
    _onChangeDebounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _handleOnChange(String val, {bool immediate = false}) {
    final code = widget.item.extra['onChange']?.toString().trim() ?? '';
    if (code.isEmpty) return;

    final syncRes = InteractiveInputTile.syncOnChange(code, val, ruleTitle: widget.ruleTitle);
    if (syncRes.handled) return;

    final fallbackVar = InteractiveInputTile.fallbackVarRegex.firstMatch(code);
    if (fallbackVar != null) {
      final key = fallbackVar.group(1)!;
      final effectiveVal = fallbackVar.group(2)!.contains('trim') ? val.trim() : val;
      InteractiveInputTile.enqueueVarWithNamespace(<Future<void>>[], key, effectiveVal, widget.ruleTitle);
    }

    _onChangeDebounce?.cancel();
    void dispatchJs() {
      if (!mounted) return;
      final normalized = code.startsWith('js:') || code.startsWith('.js:')
          ? '#noLoading#@lazyRule=$code'
          : '#noLoading#@lazyRule=.js:$code';
      widget.onSubmit(widget.item.copyWith(url: normalized, input: val));
    }

    if (immediate) {
      dispatchJs();
    } else {
      _onChangeDebounce = Timer(const Duration(milliseconds: 260), dispatchJs);
    }
  }

  void _triggerSubmit() {
    final query = _controller.text.trim();
    _onChangeDebounce?.cancel();
    _handleOnChange(query, immediate: false);
    widget.onSubmit(widget.item.copyWith(input: query));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);

    final onChangeStr = widget.item.extra['onChange']?.toString() ?? '';
    final isCaptcha = onChangeStr.contains('cap') ||
        onChangeStr.contains('code') ||
        onChangeStr.contains('verify') ||
        widget.item.extra['titleVisible'] == false ||
        (widget.item.desc != null && (widget.item.desc!.contains('验证') || widget.item.desc!.contains('盾')));

    final isExplicitSearch = widget.item.title == '搜索' || (widget.item.desc?.contains('搜') == true);
    final defaultHint = isCaptcha ? '请输入验证码...' : (isExplicitSearch ? '输入关键词搜索全网资源...' : '请输入内容...');
    final hintText = widget.item.desc?.isNotEmpty == true
        ? widget.item.desc!
        : (widget.item.title.isNotEmpty && widget.item.title != '搜索' ? widget.item.title : defaultHint);
    final actionText = widget.item.title.isNotEmpty && widget.item.title != '搜索'
        ? widget.item.title
        : (isCaptcha ? '提交' : (isExplicitSearch ? '搜索' : '确认'));
    final inputIcon =
        isCaptcha ? Icons.verified_user_rounded : (isExplicitSearch ? Icons.search_rounded : Icons.edit_note_rounded);
    final isFocused = _focusNode.hasFocus;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
      decoration: BoxDecoration(
        color: isDark
            ? theme.colorScheme.surfaceContainerHighest.withOpacity(0.35)
            : (isCaptcha
                ? theme.colorScheme.primaryContainer.withOpacity(0.18)
                : theme.colorScheme.surfaceContainerHighest.withOpacity(0.4)),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isFocused ? theme.colorScheme.primary : theme.colorScheme.primary.withOpacity(isCaptcha ? 0.45 : 0.25),
          width: isFocused ? 2.0 : 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color:
                isFocused ? theme.colorScheme.primary.withOpacity(0.35) : theme.colorScheme.primary.withOpacity(0.06),
            blurRadius: isFocused ? 12 : 10,
            spreadRadius: isFocused ? 1.0 : 0.0,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        children: [
          const SizedBox(width: 12),
          Icon(inputIcon, size: 20, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _controller,
              focusNode: _focusNode,
              textInputAction: TextInputAction.done,
              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
              decoration: InputDecoration(
                hintText: hintText,
                hintStyle: TextStyle(color: theme.hintColor.withOpacity(0.6), fontSize: 13),
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 9),
              ),
              onChanged: (val) {
                _handleOnChange(val);
                setState(() {});
              },
              onSubmitted: (_) => _triggerSubmit(),
            ),
          ),
          if (_controller.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.clear_rounded, size: 17),
              onPressed: () {
                _onChangeDebounce?.cancel();
                setState(() => _controller.clear());
                _handleOnChange('', immediate: true);
              },
              tooltip: '清空',
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              padding: EdgeInsets.zero,
              splashRadius: 16,
            ),
          if (_hasSubmit)
            Padding(
              padding: const EdgeInsets.only(right: 5),
              child: TvFocusable(
                focusNode: _submitFocusNode,
                onCustomKeyEvent: _handleSubmitKeyEvent,
                onTap: _triggerSubmit,
                borderRadius: BorderRadius.circular(10),
                scaleMultiplier: isTv ? 1.08 : 1.02,
                showFocusBorder: isTv,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7.5),
                  decoration: BoxDecoration(color: theme.colorScheme.primary, borderRadius: BorderRadius.circular(10)),
                  child: Text(
                    actionText,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: theme.colorScheme.onPrimary),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
