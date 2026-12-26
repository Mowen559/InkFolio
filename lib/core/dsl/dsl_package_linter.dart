import 'dart:convert';

import 'dsl_package_lint_rules.dart';

enum DslLintSeverity { error, warning }

class DslLintIssue {
  final DslLintSeverity severity;
  final String code;
  final String path;
  final String message;
  final String suggestion;

  const DslLintIssue({
    required this.severity,
    required this.code,
    required this.path,
    required this.message,
    this.suggestion = '',
  });

  bool get isError => severity == DslLintSeverity.error;
}

class DslLintReport {
  final List<DslLintIssue> issues;

  const DslLintReport(this.issues);

  int get errorCount => issues.where((e) => e.isError).length;
  int get warningCount => issues.where((e) => !e.isError).length;
  bool get isValid => errorCount == 0;
  List<DslLintIssue> get errors => issues.where((e) => e.isError).toList();
  List<DslLintIssue> get warnings => issues.where((e) => !e.isError).toList();
}

/// Pure-Dart lightweight static linter for DeepPage DSL packages (v1/v2/v3).
/// Error codes stay aligned with `@deepcloud/deep-page-dsl`.
class DslPackageLinter {
  DslPackageLinter._();

  static const int maxStaticNodes = 2000;
  static const int maxComponentDepth = 6;
  static const int maxInlineTextBytes = 512 * 1024;

  static DslLintReport lintJson(String rawJson) {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) {
      return const DslLintReport([
        DslLintIssue(
          severity: DslLintSeverity.error,
          code: 'INVALID_JSON_SYNTAX',
          path: r'$',
          message: 'DSL JSON 内容为空',
          suggestion: '请输入有效的 DeepApp JSON 对象。',
        ),
      ]);
    }
    if (utf8.encode(trimmed).length > maxInlineTextBytes) {
      return const DslLintReport([
        DslLintIssue(
          severity: DslLintSeverity.warning,
          code: 'DSL_PAYLOAD_TOO_LARGE',
          path: r'$',
          message: '文本超过 512KB，端内实时诊断已跳过',
          suggestion: '大型规则包建议使用桌面工作台或 deep-dsl CLI 校验。',
        ),
      ]);
    }
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! Map) {
        return const DslLintReport([
          DslLintIssue(
            severity: DslLintSeverity.error,
            code: 'INVALID_PACKAGE',
            path: r'$',
            message: '规则包根节点必须是 JSON 对象',
            suggestion: '确认顶层以 { ... } 包裹。',
          ),
        ]);
      }
      return lintMap(Map<String, dynamic>.from(decoded));
    } catch (e) {
      return DslLintReport([
        DslLintIssue(
          severity: DslLintSeverity.error,
          code: 'INVALID_JSON_SYNTAX',
          path: r'$',
          message: 'JSON 解析失败：$e',
          suggestion: '检查多余逗号、未闭合引号或括号。',
        ),
      ]);
    }
  }

  static DslLintReport lintMap(Map<String, dynamic> root) {
    final issues = <DslLintIssue>[];
    _checkTopLevelMeta(root, issues);

    final isV3 = root['dslContract'] == 'v3';
    final pages = root['pages'] is Map ? Map<String, dynamic>.from(root['pages'] as Map) : <String, dynamic>{};
    final pipelines = root['pipelines'] is Map ? Map<String, dynamic>.from(root['pipelines'] as Map) : <String, dynamic>{};
    final components = root['components'] is Map ? Map<String, dynamic>.from(root['components'] as Map) : <String, dynamic>{};
    final app = root['app'] is Map ? Map<String, dynamic>.from(root['app'] as Map) : null;

    if (root['styleRecipe'] is Map) {
      DslPackageLintRules.checkBrandAccent(root['styleRecipe'] as Map, isV3, issues);
    }

    if (pages.isEmpty) {
      issues.add(const DslLintIssue(
        severity: DslLintSeverity.error,
        code: 'EMPTY_PAGES',
        path: r'$.pages',
        message: '至少需要定义一个页面',
        suggestion: '在顶层 pages 下新增页面（如 home）。',
      ));
    } else if (app != null && app['entryPage'] is String && !pages.containsKey(app['entryPage'])) {
      issues.add(DslLintIssue(
        severity: DslLintSeverity.error,
        code: 'MISSING_ENTRY_PAGE',
        path: r'$.app.entryPage',
        message: '入口页面 "${app['entryPage']}" 未在 pages 中定义',
        suggestion: '修正 app.entryPage 拼写，或在 pages 中补齐同名页面。',
      ));
    }

    DslPackageLintRules.checkComponentCyclesAndDepth(components, issues);

    final ctx = DslLintContext(
      pages: pages,
      pipelines: pipelines,
      components: components,
      isV3: isV3,
      issues: issues,
    );

    for (final entry in pages.entries) {
      final pPath = '\$.pages.${entry.key}';
      final pageDef = entry.value is Map ? Map<String, dynamic>.from(entry.value as Map) : null;
      if (pageDef == null) continue;
      DslPackageLintRules.checkActions(pageDef['onLoad'], '$pPath.onLoad', ctx);
      DslPackageLintRules.checkActions(pageDef['onReachBottom'], '$pPath.onReachBottom', ctx);
      final nodeCount = DslPackageLintRules.checkNode(pageDef['root'], '$pPath.root', ctx, 0);
      if (nodeCount > maxStaticNodes) {
        issues.add(DslLintIssue(
          severity: DslLintSeverity.error,
          code: 'PAGE_NODE_BUDGET_EXCEEDED',
          path: '$pPath.root',
          message: '静态节点数 ($nodeCount) 超过上限 $maxStaticNodes',
          suggestion: '改用 Repeat 动态渲染列表，或拆分页面。',
        ));
      }
    }

    return DslLintReport(issues);
  }

  static void _checkTopLevelMeta(Map<String, dynamic> root, List<DslLintIssue> issues) {
    if (root['kind'] != 'DeepApp') {
      issues.add(const DslLintIssue(
        severity: DslLintSeverity.error,
        code: 'INVALID_KIND',
        path: r'$.kind',
        message: '顶层 kind 必须为 "DeepApp"',
        suggestion: '补充 "kind": "DeepApp"。',
      ));
    }
    if (root['schemaVersion'] != '1.0') {
      issues.add(const DslLintIssue(
        severity: DslLintSeverity.error,
        code: 'INVALID_SCHEMA_VERSION',
        path: r'$.schemaVersion',
        message: 'schemaVersion 必须为 "1.0"',
        suggestion: '补充 "schemaVersion": "1.0"。',
      ));
    }
    final contract = root['dslContract'];
    if (contract != null && contract != 'v1' && contract != 'v2' && contract != 'v3') {
      issues.add(DslLintIssue(
        severity: DslLintSeverity.error,
        code: 'CONTRACT_VERSION_UNSUPPORTED',
        path: r'$.dslContract',
        message: '不支持的 dslContract: "$contract"',
        suggestion: '可选值：v2 / v3（新规则推荐 v3）。',
      ));
    }
    final app = root['app'];
    if (app is! Map) {
      issues.add(const DslLintIssue(
        severity: DslLintSeverity.error,
        code: 'MISSING_APP_META',
        path: r'$.app',
        message: '缺少 app 元信息对象',
        suggestion: '添加 app: { id, name, version, entryPage }。',
      ));
      return;
    }
    final id = app['id']?.toString() ?? '';
    if (!RegExp(r'^[a-z0-9][a-z0-9._-]{1,63}$').hasMatch(id)) {
      issues.add(DslLintIssue(
        severity: DslLintSeverity.error,
        code: 'INVALID_APP_ID',
        path: r'$.app.id',
        message: 'app.id 格式不合法："$id"',
        suggestion: '使用 2~64 位小写字母、数字、点、下划线或连字符。',
      ));
    }
    if ((app['name']?.toString().trim() ?? '').isEmpty) {
      issues.add(const DslLintIssue(
        severity: DslLintSeverity.error,
        code: 'INVALID_APP_NAME',
        path: r'$.app.name',
        message: 'app.name 不能为空',
        suggestion: '填写可读的应用名称。',
      ));
    }
  }
}
