import 'dart:convert';
import '../../domain/models/rule.dart';
import '../engine/bridge/js_code_sanitizer.dart';
import '../engine/sandbox/hiker_selector_executor.dart';
import 'hiker_js_lexical_checker.dart';
import 'hiker_rule_normalizer.dart';

/// 规则静态校验单条问题记录
class HikerValidationIssue {
  final String field;
  final String severity; // 'error' | 'warning'
  final String message;

  const HikerValidationIssue({
    required this.field,
    required this.severity,
    required this.message,
  });

  Map<String, dynamic> toJson() => {
        'field': field,
        'severity': severity,
        'message': message,
      };
}

/// 规则静态校验总结果
class HikerRuleValidationResult {
  final bool valid;
  final List<HikerValidationIssue> errors;
  final List<HikerValidationIssue> warnings;

  const HikerRuleValidationResult({
    required this.valid,
    required this.errors,
    required this.warnings,
  });

  Map<String, dynamic> toJson() => {
        'valid': valid,
        'errors': errors.map((e) => e.toJson()).toList(),
        'warnings': warnings.map((e) => e.toJson()).toList(),
      };
}

/// 规则结构与海阔 JS 脚本轻量静态校验器
///
/// 在纯 Dart 环境下即可完成基础结构校验、括号/引号/模板字符串词法平衡检查、`pages` 结构核查
/// 与 `setResult` / `$.require` 提示，不依赖原生动态库，编辑器与 MCP 共享同一规则。
class HikerRuleValidator {
  HikerRuleValidator._();

  static HikerRuleValidationResult validateRule(HikerRule rule) {
    return validateMap(HikerRuleNormalizer.toEditableJsonMap(rule, includeId: true));
  }

  static HikerRuleValidationResult validateMap(Map<String, dynamic> input) {
    final errors = <HikerValidationIssue>[];
    final warnings = <HikerValidationIssue>[];

    final title = (input['title'] ?? input['rule_name'] ?? input['name'] ?? '').toString().trim();
    if (title.isEmpty) {
      errors.add(const HikerValidationIssue(
        field: 'title',
        severity: 'error',
        message: '规则标题 (title) 不能为空',
      ));
    }

    final url = (input['url'] ?? input['rule_url'] ?? '').toString().trim();
    if (url.isEmpty) {
      errors.add(const HikerValidationIssue(
        field: 'url',
        severity: 'error',
        message: '首页链接 (url) 不能为空（空规则可使用 hiker://empty）',
      ));
    }

    final className = (input['class_name'] ?? '').toString().trim();
    final classUrl = (input['class_url'] ?? '').toString().trim();
    if (className.isNotEmpty && classUrl.isEmpty) {
      warnings.add(const HikerValidationIssue(
        field: 'class_url',
        severity: 'warning',
        message: '已配置 class_name 但缺少对应的 class_url 占位模板',
      ));
    }

    final scriptChecks = [
      (field: 'preRule', raw: (input['preRule'] ?? input['prerule'] ?? input['pre_rule'] ?? '').toString(), warn: false),
      (field: 'find_rule', raw: (input['find_rule'] ?? input['findRule'] ?? '').toString(), warn: true),
      (field: 'searchFind', raw: (input['searchFind'] ?? input['search_find'] ?? '').toString(), warn: true),
      (field: 'detail_find_rule', raw: (input['detail_find_rule'] ?? input['detail_find'] ?? '').toString(), warn: true),
      (field: 'sdetail_find_rule', raw: (input['sdetail_find_rule'] ?? input['sdetail_find'] ?? '').toString(), warn: true),
    ];
    for (final s in scriptChecks) {
      _validateScriptField(
        field: s.field,
        raw: s.raw,
        warnMissingResult: s.warn,
        errors: errors,
        warnings: warnings,
      );
    }

    _validatePagesField(input['pages'], errors: errors, warnings: warnings);

    return HikerRuleValidationResult(
      valid: errors.isEmpty,
      errors: errors,
      warnings: warnings,
    );
  }

  /// 对单段脚本文本（可带 js:/@rule=/@lazyRule= 前缀）执行快速词法校验
  static List<HikerValidationIssue> validateScriptSnippet(
    String field,
    String rawCode, {
    bool warnMissingResult = false,
  }) {
    final errors = <HikerValidationIssue>[];
    final warnings = <HikerValidationIssue>[];
    _validateScriptField(
      field: field,
      raw: rawCode,
      warnMissingResult: warnMissingResult,
      errors: errors,
      warnings: warnings,
    );
    return [...errors, ...warnings];
  }

  static void _validateScriptField({
    required String field,
    required String raw,
    required bool warnMissingResult,
    required List<HikerValidationIssue> errors,
    required List<HikerValidationIssue> warnings,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return;

    final isSelector = !trimmed.startsWith('js:') &&
        !trimmed.startsWith('.js:') &&
        HikerSelectorExecutor.isSelectorRule(trimmed);
    if (isSelector) return;

    final clean = JsCodeSanitizer.cleanJsCodePrefix(trimmed);
    if (clean.isEmpty) {
      warnings.add(HikerValidationIssue(
        field: field,
        severity: 'warning',
        message: '$field 仅包含前缀且脚本正文为空',
      ));
      return;
    }

    final syntaxIssue = HikerJsLexicalChecker.checkBalance(clean);
    if (syntaxIssue != null) {
      errors.add(HikerValidationIssue(
        field: field,
        severity: 'error',
        message: syntaxIssue,
      ));
    }

    if (warnMissingResult &&
        !clean.contains('setResult') &&
        !clean.contains('return ') &&
        !clean.contains(r'$.require') &&
        !clean.contains('require(')) {
      warnings.add(HikerValidationIssue(
        field: field,
        severity: 'warning',
        message: '$field 未检测到 setResult(...) 或 return 语句，可能导致页面结果为空',
      ));
    }

    if (clean.contains(r'$.exports') && !clean.contains(r'$.require')) {
      warnings.add(HikerValidationIssue(
        field: field,
        severity: 'warning',
        message: '$field 包含 \$.exports 导出，请确认调用方通过 \$.require("...") 引用',
      ));
    }
  }

  static void _validatePagesField(
    dynamic rawPages, {
    required List<HikerValidationIssue> errors,
    required List<HikerValidationIssue> warnings,
  }) {
    if (rawPages == null) return;
    dynamic decoded = rawPages;
    if (rawPages is String) {
      final str = rawPages.trim();
      if (str.isEmpty) return;
      try {
        decoded = jsonDecode(str);
      } catch (e) {
        errors.add(HikerValidationIssue(
          field: 'pages',
          severity: 'error',
          message: 'pages JSON 解析失败: $e',
        ));
        return;
      }
    }
    if (decoded is! List) {
      errors.add(const HikerValidationIssue(
        field: 'pages',
        severity: 'error',
        message: 'pages 必须为 JSON 数组',
      ));
      return;
    }

    final seenPaths = <String>{};
    for (var i = 0; i < decoded.length; i++) {
      final entry = decoded[i];
      if (entry is! Map) {
        errors.add(HikerValidationIssue(
          field: 'pages[$i]',
          severity: 'error',
          message: '子页面第 ${i + 1} 项必须是对象',
        ));
        continue;
      }
      final path = (entry['path'] ?? '').toString().trim();
      final name = (entry['name'] ?? '').toString().trim();
      if (path.isEmpty) {
        errors.add(HikerValidationIssue(
          field: 'pages[$i].path',
          severity: 'error',
          message: '子页面第 ${i + 1} 项 (${name.isEmpty ? '未命名' : name}) 缺少 path 标识',
        ));
      } else if (!seenPaths.add(path)) {
        warnings.add(HikerValidationIssue(
          field: 'pages[$i].path',
          severity: 'warning',
          message: '存在重复的子页面 path: $path',
        ));
      }
      final ruleBody = (entry['rule'] ?? '').toString();
      if (ruleBody.trim().isNotEmpty) {
        _validateScriptField(
          field: 'pages[$path].rule',
          raw: ruleBody,
          warnMissingResult: false,
          errors: errors,
          warnings: warnings,
        );
      }
    }
  }
}
