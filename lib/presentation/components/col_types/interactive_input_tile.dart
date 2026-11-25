import 'package:flutter/material.dart';
import '../../../core/engine/hiker_isolate_runner.dart';
import '../../../core/engine/sandbox/hiker_storage_bridge.dart';
import '../../../domain/models/rule_item.dart';
import 'interactive_input_widget.dart';

export 'interactive_input_widget.dart';

/// 交互式输入卡片组件 (InteractiveInputTile)
///
/// 专职负责无副作用 `onChange` 的静态快捷变量同步 (`syncOnChange`)，并委派 `InteractiveInputWidget` 渲染输入框。
class InteractiveInputTile {
  static final RegExp _simpleAssignRegex = RegExp(
    r"""(?:(?:storage0|storage)\.)?(?:putMyVar|putVar|setVar|setItem)\(\s*['"]([^'"]+)['"]\s*,\s*((?:[^()]+|\([^()]*\))+?)\s*\)""",
  );

  static final RegExp fallbackVarRegex = RegExp(
    r"""(?:storage0\.)?(?:putMyVar|putVar|setItem)\(\s*['"]([^'"]+)['"]\s*,\s*(input(?:\.trim\(\))?)""",
  );

  static void enqueueVarWithNamespace(
    List<Future<void>> futures,
    String key,
    String value,
    String? ruleTitle,
  ) {
    futures.add(HikerIsolateRunner.enqueueVarWrite(key, value, ruleTitle));
    if (!key.contains('@')) {
      final suffix = '@$key';
      for (final k in HikerStorageBridge.snapshot.keys) {
        if (k.endsWith(suffix)) {
          futures.add(HikerIsolateRunner.enqueueVarWrite(k, value, ruleTitle));
        }
      }
    }
  }

  /// 尝试同步解析并持久化无副作用的简单变量赋值型 `onChange` 脚本。
  /// 当返回 `handled == true` 时，表示无须拉起独立 JS Isolate。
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
        enqueueVarWithNamespace(futures, key, resolved, ruleTitle);
      } else {
        allRhsResolved = false;
      }
    }
    final residual = code.replaceAll(_simpleAssignRegex, '').replaceAll(RegExp(r'[\s;]+'), '');
    final writeFuture = futures.isEmpty ? Future<void>.value() : Future.wait(futures).then((_) {});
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
    if (normalized == 'input.trim().toLowerCase()') return input.trim().toLowerCase();
    if (normalized == 'input.trim().toUpperCase()') return input.trim().toUpperCase();
    return null;
  }

  /// 构建交互式输入框组件
  static Widget buildItem({
    required BuildContext context,
    required RuleItem item,
    required void Function(RuleItem item) onSubmit,
    String? ruleTitle,
  }) {
    return InteractiveInputWidget(item: item, onSubmit: onSubmit, ruleTitle: ruleTitle);
  }
}
