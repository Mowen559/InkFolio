import 'package:flutter/material.dart';
import '../../../core/engine/hiker_isolate_runner.dart';
import '../../../domain/models/rule_item.dart';

/// 交互式输入卡片组件 (InteractiveInputTile)
///
/// 专职负责：
/// 1. input 条目渲染（遵循 extra.titleVisible 原生显隐契约）；
/// 2. 验证码、人机过盾表单实时识别与 onChange 跨作用域同步双写变量；
/// 3. 全局搜索框与提交响应。
class InteractiveInputTile {
  static final RegExp _simpleAssignRegex = RegExp(
    r"""(?:(?:storage0|storage)\.)?(?:putMyVar|putVar|setVar|setItem)\(\s*['"]([^'"]+)['"]\s*,\s*((?:[^()]+|\([^()]*\))+?)\s*\)""",
  );

  /// 解析并即时同步 extra.onChange 中的常见变量赋值语句。
  /// 返回 [handled] 表示是否已全部由快速通道消化；若包含自定义复杂 JS，返回 `handled: false` 供提交时补执行。
  static ({bool handled, Future<void> writeFuture}) syncOnChange(
    String? rawOnChange,
    String value, {
    String? ruleTitle,
  }) {
    final code = rawOnChange?.trim() ?? '';
    if (code.isEmpty) {
      return (handled: true, writeFuture: Future.value());
    }

    final matches = _simpleAssignRegex.allMatches(code).toList();
    if (matches.isEmpty) {
      return (handled: false, writeFuture: Future.value());
    }

    final futures = <Future<void>>[];
    bool allRhsResolved = true;
    for (final m in matches) {
      final key = m.group(1)?.trim() ?? '';
      final rhs = m.group(2)?.trim() ?? '';
      final resolved = _evaluateSimpleInputExpr(rhs, value);
      if (key.isNotEmpty && resolved != null) {
        futures.add(HikerIsolateRunner.enqueueVarWrite(key, resolved, ruleTitle));
      } else {
        allRhsResolved = false;
      }
    }

    final residual = code
        .replaceAll(_simpleAssignRegex, '')
        .replaceAll(RegExp(r'[\s;]+'), '');
    final writeFuture =
        futures.isEmpty ? Future<void>.value() : Future.wait(futures).then((_) {});
    return (handled: allRhsResolved && residual.isEmpty, writeFuture: writeFuture);
  }

  static String? _evaluateSimpleInputExpr(String expr, String input) {
    final normalized = expr.replaceAll(RegExp(r'\s+'), '');
    if (normalized == 'input' ||
        normalized == 'String(input)' ||
        normalized == "''+input" ||
        normalized == '""+input' ||
        normalized == "input+''" ||
        normalized == 'input+""') {
      return input;
    }
    if (normalized == 'input.trim()') return input.trim();
    if (normalized == 'input.toLowerCase()') return input.toLowerCase();
    if (normalized == 'input.toUpperCase()') return input.toUpperCase();
    if (normalized == 'input.trim().toLowerCase()') {
      return input.trim().toLowerCase();
    }
    if (normalized == 'input.trim().toUpperCase()') {
      return input.trim().toUpperCase();
    }
    return null;
  }

  static Widget buildItem({
    required BuildContext context,
    required RuleItem item,
    required void Function(RuleItem item) onSubmit,
    String? ruleTitle,
  }) {
    return InteractiveInputWidget(
      item: item,
      onSubmit: onSubmit,
      ruleTitle: ruleTitle,
    );
  }
}

/// 真实可交互可输入的表单与验证码输入组件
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

  @override
  void initState() {
    super.initState();
    final defaultVal = widget.item.extra['defaultValue']?.toString() ??
        widget.item.input ??
        '';
    _controller = TextEditingController(text: defaultVal);
  }

  @override
  void didUpdateWidget(covariant InteractiveInputWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    final newDefaultVal = widget.item.extra['defaultValue']?.toString() ??
        widget.item.input ??
        '';
    if (newDefaultVal != _controller.text && newDefaultVal.isNotEmpty) {
      _controller.text = newDefaultVal;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _handleOnChange(String val) {
    InteractiveInputTile.syncOnChange(
      widget.item.extra['onChange']?.toString(),
      val,
      ruleTitle: widget.ruleTitle,
    );
  }

  void _triggerSubmit() {
    final query = _controller.text.trim();
    _handleOnChange(query);
    final updatedItem = widget.item.copyWith(input: query);
    widget.onSubmit(updatedItem);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final onChangeStr = widget.item.extra['onChange']?.toString() ?? '';
    final bool isCaptcha = onChangeStr.contains('cap') ||
        onChangeStr.contains('code') ||
        onChangeStr.contains('verify') ||
        widget.item.extra['titleVisible'] == false ||
        (widget.item.desc != null && (widget.item.desc!.contains('验证') || widget.item.desc!.contains('盾')));

    final bool isExplicitSearch = widget.item.title == '搜索' || (widget.item.desc?.contains('搜') == true);
    final String defaultHint = isCaptcha
        ? '请输入验证码...'
        : (isExplicitSearch ? '输入关键词搜索全网资源...' : '请输入内容...');
    final hintText = widget.item.desc?.isNotEmpty == true
        ? widget.item.desc!
        : (widget.item.title.isNotEmpty && widget.item.title != '搜索'
            ? widget.item.title
            : defaultHint);

    final String actionText = widget.item.title.isNotEmpty && widget.item.title != '搜索'
        ? widget.item.title
        : (isCaptcha ? '提交' : (isExplicitSearch ? '搜索' : '确认'));

    final IconData inputIcon = isCaptcha
        ? Icons.verified_user_rounded
        : (isExplicitSearch ? Icons.search_rounded : Icons.edit_note_rounded);

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
      decoration: BoxDecoration(
        color: isDark
            ? theme.colorScheme.surfaceContainerHighest.withOpacity(0.35)
            : (isCaptcha
                ? theme.colorScheme.primaryContainer.withOpacity(0.18)
                : theme.colorScheme.surfaceContainerHighest.withOpacity(0.4)),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: theme.colorScheme.primary.withOpacity(isCaptcha ? 0.45 : 0.25),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: theme.colorScheme.primary.withOpacity(0.06),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        children: [
          const SizedBox(width: 14),
          Icon(
            inputIcon,
            size: 22,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: _controller,
              textInputAction: TextInputAction.done,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
              decoration: InputDecoration(
                hintText: hintText,
                hintStyle: TextStyle(
                  color: theme.hintColor.withOpacity(0.6),
                  fontSize: 13.5,
                ),
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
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
              icon: const Icon(Icons.clear_rounded, size: 18),
              onPressed: () {
                setState(() {
                  _controller.clear();
                });
                _handleOnChange('');
              },
              tooltip: '清空',
              splashRadius: 18,
            ),
          if (widget.item.extra['titleVisible'] != false)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: FilledButton(
                onPressed: _triggerSubmit,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  actionText,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                ),
              ),
            )
          else
            const SizedBox(width: 10),
        ],
      ),
    );
  }
}
