import '../agent/generated_oss_widgets.g.dart';
import '../dsl/dsl_unified_expr_engine.dart';
import '../ui_assets/ui_asset_data.dart';
import '../ui_assets/ui_asset_providers.dart';
import 'dart:convert';
import '../../domain/dsl/deep_page_models.dart';
import 'deep_app_dev_guide.dart';
import 'hiker_rule_validator.dart';

/// 墨海原生统一 DeepPage DSL 静态结构与跨端安全性校验器
///
/// 对标 packages/deep-page-dsl/src/validator.js，覆盖协议版本、app 元信息、
/// 管道算子、AST ${...} 表达式作用域根、页面引用、复合组件循环依赖及移动端降级提醒。
class DeepAppRuleValidator {
  DeepAppRuleValidator._();

  static final RegExp _appIdRegex = RegExp(r'^[a-z0-9][a-z0-9._-]{1,63}$');
  static const Set<String> _exprKeywords = {'true', 'false', 'null', r'$'};
  static final RegExp _forbiddenExprSyntax = RegExp(
      r'(?:;\s*\S|(?<![=!<>])=(?!=)|\b(?:new|function|eval|return|this|window|globalThis|process)\b)');

  static HikerRuleValidationResult validateRawJson(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) {
        return const HikerRuleValidationResult(
          valid: false,
          errors: [
            HikerValidationIssue(
                field: r'$',
                severity: 'error',
                message: 'DeepApp 规则必须为 JSON 对象')
          ],
          warnings: [],
        );
      }
      return validatePackageMap(Map<String, dynamic>.from(decoded));
    } catch (e) {
      return HikerRuleValidationResult(
        valid: false,
        errors: [
          HikerValidationIssue(
              field: r'$', severity: 'error', message: 'JSON 解析失败: $e')
        ],
        warnings: const [],
      );
    }
  }

  static HikerRuleValidationResult validatePackageMap(
      Map<String, dynamic> input) {
    final errors = <HikerValidationIssue>[];
    final warnings = <HikerValidationIssue>[];
    final contributes = input['contributes'];
    final hasExports =
        contributes is Map && contributes.containsKey('uiAssets');
    final contributed = UiAssetProviders.collect(hasExports ? [input] : [],
        hasExports ? UiAssetData.builtins() : const []);
    for (final issue in contributed.diagnostics) {
      errors.add(HikerValidationIssue(
          field: 'contributes.uiAssets',
          severity: 'error',
          message: '${issue['code']}: ${issue['message']}'));
    }

    if (input['kind'] != 'DeepApp') {
      errors.add(const HikerValidationIssue(field: 'kind', severity: 'error', message: '顶层 kind 必须为 "DeepApp"'));
    }
    if (input['schemaVersion'] != '1.0') {
      errors.add(const HikerValidationIssue(field: 'schemaVersion', severity: 'error', message: 'schemaVersion 必须为 "1.0"'));
    }
    if (input['dslContract'] != null && !const {'v1', 'v2', 'v3', 'v4'}.contains(input['dslContract'].toString())) {
      errors.add(HikerValidationIssue(field: 'dslContract', severity: 'error', message: '不支持的 DSL 契约版本 "${input['dslContract']}"'));
    }

    _validateAppMeta(input['app'], errors);

    final extendsData = input['extendsData'];
    if (extendsData != null) {
      if (extendsData is! Map) {
        errors.add(const HikerValidationIssue(field: 'extendsData', severity: 'error', message: 'extendsData 必须为对象'));
      } else {
        final tpl = extendsData['template']?.toString() ?? '';
        if (!DeepAppDevGuide.dataConnectorTemplates.contains(tpl)) {
          errors.add(HikerValidationIssue(field: 'extendsData.template', severity: 'error', message: '未知的数据连接器模板 "$tpl"'));
        }
      }
    }

    final rawPages = input['pages'];
    if (rawPages is! Map || rawPages.isEmpty) {
      errors.add(const HikerValidationIssue(field: 'pages', severity: 'error', message: 'pages 必须包含至少一个页面定义'));
    }

    final expanded = DeepAppPackage.fromJson(input);
    final rawComps = input['components'] is Map
        ? Map<String, dynamic>.from(input['components'] as Map)
        : const <String, dynamic>{};
    _detectComponentCycles(rawComps, errors);

    for (final entry in expanded.pipelines.entries) {
      final pName = entry.key;
      final steps = entry.value;
      if (steps.isEmpty) {
        errors.add(HikerValidationIssue(
          field: 'pipelines.$pName',
          severity: 'error',
          message: '数据管道 "$pName" 的 steps 不能为空',
        ));
        continue;
      }
      for (var i = 0; i < steps.length; i++) {
        final step = steps[i];
        final sPath = 'pipelines.$pName.steps[$i]';
        final op = step['op']?.toString() ?? '';
        if (!DeepAppDevGuide.pipelineOperators.contains(op)) {
          errors.add(HikerValidationIssue(
            field: sPath,
            severity: 'error',
            message: '未知的管道算子 "$op"',
          ));
          continue;
        }
        _checkExpressions(step, sPath, errors);
        if (op == 'federate' &&
            (step['sources'] is! List || (step['sources'] as List).isEmpty)) {
          errors.add(HikerValidationIssue(
            field: '$sPath.sources',
            severity: 'error',
            message: 'federate 算子缺少非空 sources 列表',
          ));
        }
      }
    }

    if (rawPages is Map) {
      final pageKeys = rawPages.keys.map((e) => e.toString()).toSet();
      if (!pageKeys.contains(expanded.entryPage)) {
        errors.add(HikerValidationIssue(
          field: 'app.entryPage',
          severity: 'error',
          message: '入口页 entryPage="${expanded.entryPage}" 未在 pages 中注册',
        ));
      }
      for (final entry in rawPages.entries) {
        final pKey = entry.key.toString();
        final pVal = entry.value;
        if (pVal is! Map) continue;
        final pMap = Map<String, dynamic>.from(pVal);
        final targets = pMap['targets'] is List
            ? (pMap['targets'] as List).map((e) => e.toString()).toList()
            : const ['desktop', 'mobile'];
        final supportsMobile = targets.contains('mobile');
        if (pMap['computed'] is Map) {
          _checkExpressions(pMap['computed'], 'pages.$pKey.computed', errors);
        }
        final root = pMap['root'];
        if (root is Map) {
          _validateNode(
            Map<String, dynamic>.from(root),
            'pages.$pKey.root',
            pageKeys: pageKeys,
            pipelineKeys: expanded.pipelines.keys.toSet(),
            components: rawComps,
            supportsMobile: supportsMobile,
            errors: errors,
            warnings: warnings,
          );
        } else {
          errors.add(HikerValidationIssue(
            field: 'pages.$pKey.root',
            severity: 'error',
            message: '页面 "$pKey" 缺少 root 根节点对象',
          ));
        }
      }
    }

    return HikerRuleValidationResult(
      valid: errors.isEmpty,
      errors: errors,
      warnings: warnings,
    );
  }

  static void _validateAppMeta(dynamic app, List<HikerValidationIssue> errors) {
    if (app is! Map) {
      errors.add(const HikerValidationIssue(field: 'app', severity: 'error', message: '缺少 app 元信息对象'));
      return;
    }
    if (!_appIdRegex.hasMatch(app['id']?.toString() ?? '')) {
      errors.add(const HikerValidationIssue(field: 'app.id', severity: 'error', message: 'app.id 必须为 2~64 位小写字母、数字、点、下划线或连字符'));
    }
    if ((app['name']?.toString().trim() ?? '').isEmpty) {
      errors.add(const HikerValidationIssue(field: 'app.name', severity: 'error', message: 'app.name 不能为空'));
    }
    final rawVer = app['version'];
    final ver = rawVer is int ? rawVer : int.tryParse(rawVer?.toString() ?? '');
    if (ver == null || ver < 1) {
      errors.add(const HikerValidationIssue(field: 'app.version', severity: 'error', message: 'app.version 必须为正整数（如 1, 2）'));
    }
  }

  static String _stripStringLiterals(String expr) {
    final sb = StringBuffer();
    String? quote;
    for (var i = 0; i < expr.length; i++) {
      final ch = expr[i];
      if (quote != null) {
        if (ch == r'\' && i + 1 < expr.length) { i++; continue; }
        if (ch == quote) { quote = null; sb.write(' '); }
        continue;
      }
      if (ch == "'" || ch == '"') { quote = ch; sb.write(' '); continue; }
      sb.write(ch);
    }
    return sb.toString();
  }

  static void _checkExpressions(
      dynamic value, String path, List<HikerValidationIssue> errors) {
    if (value is String) {
      if (!value.contains(r'${')) return;
      final spans = DslUnifiedExprEngine.findTemplateExpressions(value);
      final tailOffset = spans.isNotEmpty ? spans.last.end : 0;
      if (spans.isEmpty || value.substring(tailOffset).contains(r'${')) {
        errors.add(HikerValidationIssue(field: path, severity: 'error', message: '未闭合或语法非法的绑定表达式: "$value"'));
        return;
      }
      for (final span in spans) {
        final parts = DslUnifiedExprEngine.splitTopLevelPipes(span.expr.trim());
        final head = parts.isEmpty ? '' : parts.first.trim();
        if (head.isEmpty || _forbiddenExprSyntax.hasMatch(_stripStringLiterals(head))) {
          errors.add(HikerValidationIssue(field: path, severity: 'error', message: '非法表达式路径 "\${${span.expr}}"'));
          continue;
        }
        final stripped = _stripStringLiterals(head);
        for (final m in RegExp(r'\.\s*([a-zA-Z_$][a-zA-Z0-9_$]*)').allMatches(stripped)) {
          if (DslUnifiedExprEngine.isForbiddenProtoKey(m.group(1)!)) {
            errors.add(HikerValidationIssue(field: path, severity: 'error', message: '表达式禁止访问原型属性 "\${${span.expr}}"'));
          }
        }
        for (final m in RegExp(r'(?<![.\w$])([a-zA-Z_$][a-zA-Z0-9_$]*)(?![\w$])').allMatches(stripped)) {
          final id = m.group(1)!;
          if (_exprKeywords.contains(id)) continue;
          if (DslUnifiedExprEngine.isForbiddenProtoKey(id)) {
            errors.add(HikerValidationIssue(field: path, severity: 'error', message: '表达式禁止访问原型属性 "\${${span.expr}}"'));
            continue;
          }
          if (!DeepAppDevGuide.expressionRoots.contains(id) && id != 'input' && id != 'error') {
            errors.add(HikerValidationIssue(field: path, severity: 'error', message: '未知表达式作用域根 "$id"（在 "\${${span.expr}}" 中）'));
          }
        }
      }
      return;
    }
    if (value is List) {
      for (var i = 0; i < value.length; i++) {
        _checkExpressions(value[i], '$path[$i]', errors);
      }
    } else if (value is Map) {
      for (final e in value.entries) {
        _checkExpressions(e.value, '$path.${e.key}', errors);
      }
    }
  }

  static void _validateNode(
    Map<String, dynamic> node,
    String path, {
    required Set<String> pageKeys,
    Set<String> pipelineKeys = const {},
    required Map<String, dynamic> components,
    required bool supportsMobile,
    required List<HikerValidationIssue> errors,
    required List<HikerValidationIssue> warnings,
  }) {
    final type = node['type']?.toString() ?? '';
    if (type.startsWith('custom:')) {
      final compKey = type.substring('custom:'.length);
      if (!components.containsKey(compKey)) {
        errors.add(HikerValidationIssue(
          field: '$path.type',
          severity: 'error',
          message: '引用了未在 components 中定义的自定义复合组件 "$type"',
        ));
      }
    } else if (type.startsWith('oss:')) {
      if (!kGeneratedOssWidgetIds.contains(type)) {
        errors.add(HikerValidationIssue(
          field: '$path.type',
          severity: 'error',
          message: '未知的开源直通组件类型 "$type"',
        ));
      }
    } else if (type == 'Slot') {
      // 复合组件命名插槽占位符
    } else if (!DeepAppDevGuide.allBuiltinComponents.contains(type)) {
      errors.add(HikerValidationIssue(
        field: '$path.type',
        severity: 'error',
        message: '未知组件类型 "$type"',
      ));
    }

    if (type == 'BlockRef') {
      final props = node['props'] is Map ? node['props'] as Map : const {};
      final blockId = props['block']?.toString().trim() ?? '';
      if (blockId.isEmpty) {
        errors.add(HikerValidationIssue(
          field: '$path.props.block',
          severity: 'error',
          message: 'BlockRef 必须指定非空的 props.block（内置积木 ID 或 provider:<appId>:<kind>:<localId>）',
        ));
      } else if (blockId.startsWith('provider:')) {
        if (!RegExp(r'^provider:[a-zA-Z0-9_.-]+:(block|component):[a-zA-Z0-9_.-]+$').hasMatch(blockId)) {
          errors.add(HikerValidationIssue(
            field: '$path.props.block',
            severity: 'error',
            message: '跨包小组件引用格式非法: "$blockId"，应为 provider:<appId>:<block|component>:<localId>',
          ));
        } else {
          warnings.add(HikerValidationIssue(
            field: '$path.props.block',
            severity: 'warning',
            message: '跨包引用外部小组件 "$blockId"，运行期需对应提供方已安装并启用（缺失时将展示降级占位提示）',
          ));
        }
      }
      final navPage = props['navigatePage']?.toString().trim() ?? '';
      if (navPage.isNotEmpty && !pageKeys.contains(navPage)) {
        errors.add(HikerValidationIssue(
          field: '$path.props.navigatePage',
          severity: 'error',
          message: 'BlockRef.props.navigatePage 引用了不存在的页面 "$navPage"',
        ));
      }
      final targetPipe = props['pipeline']?.toString().trim() ?? '';
      if (targetPipe.isNotEmpty && !pipelineKeys.contains(targetPipe)) {
        errors.add(HikerValidationIssue(
          field: '$path.props.pipeline',
          severity: 'error',
          message: 'BlockRef.props.pipeline 引用了不存在的数据管道 "$targetPipe"',
        ));
      }
    }

    if (supportsMobile &&
        DeepAppDevGuide.desktopSupersetComponents.contains(type) &&
        node['mobileFallback'] == null) {
      warnings.add(HikerValidationIssue(
        field: path,
        severity: 'warning',
        message: '桌面高阶组件 "$type" 未显式声明 mobileFallback，Flutter 端将使用系统默认降级',
      ));
    }

    if (node['props'] != null) {
      _checkExpressions(node['props'], '$path.props', errors);
    }
    if (node['bind'] != null) {
      _checkExpressions(node['bind'], '$path.bind', errors);
    }

    for (final actKey in const ['onClick', 'onChange', 'onChangeEnd', 'onSubmit']) {
      final actions = node[actKey];
      if (actions is! List) continue;
      for (var i = 0; i < actions.length; i++) {
        final act = actions[i];
        if (act is! Map) continue;
        final aType = act['type']?.toString() ?? '';
        if (!DeepAppDevGuide.actionTypes.contains(aType)) {
          errors.add(HikerValidationIssue(
            field: '$path.$actKey[$i]',
            severity: 'error',
            message: '未知动作类型 "$aType"',
          ));
          continue;
        }
        _checkExpressions(act, '$path.$actKey[$i]', errors);
        if (aType == 'navigate' && act['app'] == null) {
          final targetPage = act['page']?.toString() ?? '';
          if (targetPage.isNotEmpty &&
              !targetPage.contains(r'${') &&
              !pageKeys.contains(targetPage)) {
            errors.add(HikerValidationIssue(
              field: '$path.$actKey[$i].page',
              severity: 'error',
              message: '导航引用了未注册的页面 "$targetPage"',
            ));
          }
        }
      }
    }

    final branchList = <MapEntry<String, dynamic>>[
      if (node['thenChild'] is Map) MapEntry('thenChild', node['thenChild']),
      if (node['elseChild'] is Map) MapEntry('elseChild', node['elseChild']),
      if (node['defaultCase'] is Map) MapEntry('defaultCase', node['defaultCase']),
      if (node['itemTemplate'] is Map) MapEntry('itemTemplate', node['itemTemplate']),
      if (node['mobileFallback'] is Map) MapEntry('mobileFallback', node['mobileFallback']),
    ];
    if (node['cases'] is Map) {
      (node['cases'] as Map).forEach((k, v) { if (v is Map) branchList.add(MapEntry('cases.$k', v)); });
    }
    for (final b in branchList) {
      _validateNode(Map<String, dynamic>.from(b.value as Map), '$path.${b.key}',
        pageKeys: pageKeys, pipelineKeys: pipelineKeys, components: components, supportsMobile: supportsMobile, errors: errors, warnings: warnings);
    }
    if (node['children'] is List) {
      final list = node['children'] as List;
      for (var i = 0; i < list.length; i++) {
        if (list[i] is Map) {
          _validateNode(
            Map<String, dynamic>.from(list[i] as Map),
            '$path.children[$i]',
            pageKeys: pageKeys,
            pipelineKeys: pipelineKeys,
            components: components,
            supportsMobile: supportsMobile,
            errors: errors,
            warnings: warnings,
          );
        }
      }
    }
  }

  static void _detectComponentCycles(
    Map<String, dynamic> components,
    List<HikerValidationIssue> errors,
  ) {
    void visit(String key, List<String> stack) {
      if (stack.contains(key)) {
        errors.add(HikerValidationIssue(
          field: 'components.$key',
          severity: 'error',
          message: '复合组件存在循环嵌套引用: ${[...stack, key].join(' -> ')}',
        ));
        return;
      }
      final comp = components[key];
      if (comp is! Map || comp['root'] is! Map) return;
      void walk(dynamic node) {
        if (node is! Map) return;
        final t = node['type']?.toString() ?? '';
        if (t.startsWith('custom:')) {
          visit(t.substring('custom:'.length), [...stack, key]);
        }
        if (node['children'] is List) {
          for (final c in node['children'] as List) {
            walk(c);
          }
        }
        for (final k in const ['itemTemplate', 'thenChild', 'elseChild', 'defaultCase', 'mobileFallback']) {
          if (node[k] is Map) walk(node[k]);
        }
        if (node['cases'] is Map) {
          for (final v in (node['cases'] as Map).values) {
            walk(v);
          }
        }
      }

      walk(comp['root']);
    }

    for (final key in components.keys) {
      visit(key, const []);
    }
  }
}
