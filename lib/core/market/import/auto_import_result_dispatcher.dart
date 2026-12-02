import 'dart:convert';
import '../../../domain/models/rule_item.dart';
import '../../engine/hiker_ui_actions.dart';

/// `@import=` 返回值解析快照（对齐原生海阔 `AutoImportHelper` 动作协议）
class AutoImportExecOutcome {
  final String? errorMessage;
  final String? toastMessage;
  final String? targetPageUrl;
  final String? returnedText;
  final bool isToastOnly;

  const AutoImportExecOutcome({
    this.errorMessage,
    this.toastMessage,
    this.targetPageUrl,
    this.returnedText,
    this.isToastOnly = false,
  });
}

/// `@import=js:` 前置输入提取、代码构建与返回值分发工具
class AutoImportResultDispatcher {
  AutoImportResultDispatcher._();

  /// 对齐海阔 `AutoImportHelper`：多行前缀取最后一行非空文本作为 `input`
  static String extractEffectiveInput(String rawPrefix) {
    final trimmed = rawPrefix.trim();
    if (!trimmed.contains('\n')) return trimmed;
    final lines = trimmed
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    return lines.isNotEmpty ? lines.last : trimmed;
  }

  /// 优先执行口令显式 `importCode`，并保留隐式尾表达式求值结果
  static String buildExecutionCode({
    required String importCode,
    required String? importPageRule,
    required String inputText,
  }) {
    final code = importCode.trim();
    if (code.isNotEmpty) {
      return 'js:var MY_INPUT = input;\n$code';
    }
    final pageCode = importPageRule?.trim() ?? '';
    if (pageCode.isEmpty) return '';
    final safePass = jsonEncode(inputText);
    return '''js:(function(input){
      var MY_INPUT = input;
      var exported = (function(){ $pageCode\n; return typeof \$.exports !== 'undefined' ? \$.exports : null; })();
      if (typeof exported === 'function') return exported(input);
      if (exported && typeof exported.import === 'function') return exported.import(input);
      if (exported && typeof exported.add === 'function') return exported.add(input);
    })($safePass);''';
  }

  /// 解析沙箱求值结果与 UI 动作中的 toast / 路由 / 错误
  static AutoImportExecOutcome inspectOutcome({
    required List<RuleItem> resultItems,
    required List<HikerUiAction> uiActions,
  }) {
    String? toastMsg;
    for (final act in uiActions) {
      if (act.action == 'toast') {
        final msg = act.payload?.toString().trim() ?? '';
        if (msg.isNotEmpty) toastMsg = msg;
      }
    }

    if (resultItems.isEmpty) {
      return AutoImportExecOutcome(toastMessage: toastMsg);
    }

    final first = resultItems.first;
    final title = first.title.trim();
    final url = (first.url ?? '').trim();
    final candidate = url.isNotEmpty ? url : title;

    if (title.startsWith('⚠️') && url == 'hiker://empty') {
      final desc = (first.desc ?? '').trim();
      return AutoImportExecOutcome(
        errorMessage: desc.isNotEmpty ? '$title: $desc' : title,
      );
    }

    if (candidate.startsWith('error:')) {
      final detail = candidate.substring(6).trim();
      return AutoImportExecOutcome(
        errorMessage: detail.isNotEmpty ? '云口令导入失败: $detail' : '云口令导入失败',
      );
    }

    if (candidate.startsWith('toast://')) {
      final rawToast = candidate.substring(8).trim();
      String decoded = rawToast;
      try {
        decoded = Uri.decodeComponent(rawToast);
      } catch (_) {}
      return AutoImportExecOutcome(
        toastMessage: decoded.isNotEmpty ? decoded : (toastMsg ?? '云口令导入成功'),
        isToastOnly: true,
      );
    }

    if (candidate.startsWith('hiker://page/') ||
        candidate.startsWith('web://') ||
        candidate.startsWith('x5://')) {
      return AutoImportExecOutcome(
        toastMessage: toastMsg,
        targetPageUrl: candidate,
      );
    }

    if (candidate.isNotEmpty &&
        candidate != 'hiker://empty' &&
        candidate.toLowerCase() != 'undefined') {
      return AutoImportExecOutcome(
        toastMessage: toastMsg,
        returnedText: candidate,
      );
    }

    return AutoImportExecOutcome(toastMessage: toastMsg);
  }
}
