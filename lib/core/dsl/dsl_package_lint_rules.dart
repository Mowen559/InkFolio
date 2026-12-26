import 'dsl_package_linter.dart';

class DslLintContext {
  final Map<String, dynamic> pages;
  final Map<String, dynamic> pipelines;
  final Map<String, dynamic> components;
  final bool isV3;
  final List<DslLintIssue> issues;

  DslLintContext({
    required this.pages,
    required this.pipelines,
    required this.components,
    required this.isV3,
    required this.issues,
  });
}

class DslPackageLintRules {
  DslPackageLintRules._();

  static const Set<String> _validRoots = {
    'state', 'appState', 'route', 'form', 'item', 'event', 'env',
    'props', 'slot', 'index', 'response', 'params', 'source', 'vars',
    'context', 'viewer', 'vault', 'room',
  };

  static const Set<String> _validBrandAccents = {
    'neutral', 'rose', 'crimson', 'indigo', 'ocean', 'emerald', 'amber', 'violet',
  };

  static const Set<String> _forbiddenStyleKeys = {
    'x', 'y', 'left', 'top', 'right', 'bottom', 'zIndex', 'position',
    'css', 'style', 'color', 'backgroundColor', 'background', 'borderColor', 'scrollable',
  };

  static const Set<String> _scaleEnums = {'none', 'xs', 'sm', 'md', 'lg', 'xl'};

  static final RegExp _exprToken = RegExp(r'\$\{([^}]*)\}');
  static final RegExp _pathRe = RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]*(?:\.[a-zA-Z0-9_]+|\[\d+\])*$');
  static final RegExp _literalRe = RegExp(r'''^(?:-?\d+(?:\.\d+)?|true|false|null|"[^"\\]*"|'[^'\\]*')$''');
  static final RegExp _colorOrCssRe = RegExp(
    r'#[0-9a-fA-F]{3,8}\b|\b(?:rgb|rgba|hsl|hsla)\s*\(|javascript:|;\s*[a-z-]+\s*:',
    caseSensitive: false,
  );

  static void checkBrandAccent(Map styleRecipe, bool isV3, List<DslLintIssue> issues) {
    final accent = styleRecipe['brandAccent'];
    if (accent == null) return;
    if (!isV3) {
      issues.add(const DslLintIssue(
        severity: DslLintSeverity.error,
        code: 'V3_FEATURE_REQUIRES_DSL_V3',
        path: r'$.styleRecipe.brandAccent',
        message: 'styleRecipe.brandAccent 仅在 dslContract: "v3" 下可用',
        suggestion: '在包根节点补充 "dslContract": "v3"。',
      ));
      return;
    }
    if (!_validBrandAccents.contains(accent.toString())) {
      issues.add(DslLintIssue(
        severity: DslLintSeverity.error,
        code: 'INVALID_BRAND_ACCENT',
        path: r'$.styleRecipe.brandAccent',
        message: 'brandAccent "$accent" 不在安全色盘内',
        suggestion: '可选值：${_validBrandAccents.join(' / ')}。',
      ));
    }
  }

  static void checkActions(dynamic rawActions, String path, DslLintContext ctx) {
    if (rawActions is! List) return;
    for (var i = 0; i < rawActions.length; i++) {
      final act = rawActions[i];
      final aPath = '$path[$i]';
      if (act is! Map) {
        ctx.issues.add(DslLintIssue(
          severity: DslLintSeverity.error,
          code: 'UNKNOWN_ACTION_TYPE',
          path: aPath,
          message: '动作项必须是 JSON 对象',
          suggestion: '确保动作包含 type 字段（如 setState/fetchPipeline/navigate）。',
        ));
        continue;
      }
      final type = act['type']?.toString() ?? '';
      if (type.isEmpty) {
        ctx.issues.add(DslLintIssue(
          severity: DslLintSeverity.error,
          code: 'UNKNOWN_ACTION_TYPE',
          path: aPath,
          message: '动作缺少 type 字段',
          suggestion: '填写动作类型，例如 setState 或 fetchPipeline。',
        ));
      }
      _checkExpressions(act, aPath, ctx.issues);
      if (type == 'navigate' && act['app'] == null && act['role'] == null) {
        final target = act['page']?.toString() ?? '';
        if (target.isNotEmpty && !target.contains(r'${') && !ctx.pages.containsKey(target)) {
          ctx.issues.add(DslLintIssue(
            severity: DslLintSeverity.error,
            code: 'UNBOUND_PAGE_REFERENCE',
            path: '$aPath.page',
            message: '导航引用了未注册页面 "$target"',
            suggestion: '在顶层 pages 中注册 "$target" 或修正拼写。',
          ));
        }
      }
      if (type == 'fetchPipeline' || type == 'pollPipeline') {
        final pipe = act['pipeline']?.toString() ?? '';
        if (pipe.isNotEmpty && !ctx.pipelines.containsKey(pipe)) {
          ctx.issues.add(DslLintIssue(
            severity: DslLintSeverity.error,
            code: 'UNBOUND_PIPELINE_REFERENCE',
            path: '$aPath.pipeline',
            message: '引用了不存在的数据管道 "$pipe"',
            suggestion: '在顶层 pipelines 中注册 "$pipe"。',
          ));
        }
      }
      if (act['onComplete'] is List) checkActions(act['onComplete'], '$aPath.onComplete', ctx);
    }
  }

  static int checkNode(dynamic rawNode, String path, DslLintContext ctx, int depth) {
    if (rawNode is! Map) return 0;
    if (depth > 64) return 1;
    final type = rawNode['type']?.toString() ?? '';
    var count = 1;

    if (type == 'Switch' && (rawNode.containsKey('cases') || rawNode.containsKey('defaultCase'))) {
      ctx.issues.add(DslLintIssue(
        severity: DslLintSeverity.warning,
        code: 'SUSPECTED_SWITCH_AS_CONTROL_FLOW',
        path: path,
        message: 'Switch 是布尔开关控件，检测到 cases/defaultCase 字段',
        suggestion: '多分支条件渲染请将 type 改为 "Match"。',
      ));
    }

    if (rawNode['style'] is Map) {
      _checkStyle(rawNode['style'] as Map, '$path.style', ctx.isV3, ctx.issues);
    }
    _checkExpressions(rawNode['props'], '$path.props', ctx.issues);
    for (final key in const ['onTap', 'onClick', 'onChange', 'onChangeEnd', 'onSubmit', 'onLoad']) {
      if (rawNode[key] is List) checkActions(rawNode[key], '$path.$key', ctx);
    }

    if (rawNode['children'] is List) {
      final list = rawNode['children'] as List;
      for (var i = 0; i < list.length; i++) {
        count += checkNode(list[i], '$path.children[$i]', ctx, depth + 1);
      }
    }
    for (final branch in const ['child', 'thenChild', 'elseChild', 'defaultCase', 'itemTemplate', 'mobileFallback']) {
      if (rawNode[branch] is Map) {
        count += checkNode(rawNode[branch], '$path.$branch', ctx, depth + 1);
      }
    }
    if (rawNode['cases'] is Map) {
      for (final entry in (rawNode['cases'] as Map).entries) {
        count += checkNode(entry.value, '$path.cases.${entry.key}', ctx, depth + 1);
      }
    }
    return count;
  }

  static void checkComponentCyclesAndDepth(Map<String, dynamic> components, List<DslLintIssue> issues) {
    void visit(String key, List<String> stack) {
      if (stack.contains(key)) {
        issues.add(DslLintIssue(
          severity: DslLintSeverity.error,
          code: 'COMPONENT_DEPTH_EXCEEDED',
          path: 'components.$key',
          message: '自定义组件存在循环引用：${[...stack, key].join(' -> ')}',
          suggestion: '消除相互嵌套，保持嵌套深度 <= 6。',
        ));
        return;
      }
      if (stack.length >= DslPackageLinter.maxComponentDepth) {
        issues.add(DslLintIssue(
          severity: DslLintSeverity.error,
          code: 'COMPONENT_DEPTH_EXCEEDED',
          path: 'components.$key',
          message: '自定义组件嵌套深度超过上限 ${DslPackageLinter.maxComponentDepth}',
          suggestion: '拍平或拆分局部组件结构。',
        ));
        return;
      }
      final comp = components[key];
      if (comp is! Map || comp['root'] is! Map) return;
      _walkCustomRefs(comp['root'] as Map, (ref) => visit(ref, [...stack, key]));
    }

    for (final key in components.keys) {
      visit(key, const []);
    }
  }

  static void _walkCustomRefs(Map node, void Function(String name) onRef) {
    final type = node['type']?.toString() ?? '';
    if (type.startsWith('custom:')) onRef(type.substring('custom:'.length));
    if (node['children'] is List) {
      for (final c in node['children'] as List) {
        if (c is Map) _walkCustomRefs(c, onRef);
      }
    }
    for (final k in const ['child', 'thenChild', 'elseChild', 'defaultCase', 'itemTemplate']) {
      if (node[k] is Map) _walkCustomRefs(node[k] as Map, onRef);
    }
  }

  static void _checkStyle(Map style, String path, bool isV3, List<DslLintIssue> issues) {
    if (!isV3 && style.isNotEmpty) {
      issues.add(DslLintIssue(
        severity: DslLintSeverity.error,
        code: 'V3_FEATURE_REQUIRES_DSL_V3',
        path: path,
        message: '节点 style 令牌需要声明 dslContract: "v3"',
        suggestion: '在包根节点补充 "dslContract": "v3"。',
      ));
      return;
    }
    for (final entry in style.entries) {
      final k = entry.key.toString();
      final v = entry.value;
      final sPath = '$path.$k';
      if (_forbiddenStyleKeys.contains(k)) {
        issues.add(DslLintIssue(
          severity: DslLintSeverity.error,
          code: 'FORBIDDEN_STYLE_PROPERTY',
          path: sPath,
          message: 'style 禁止使用属性 "$k"',
          suggestion: '改用语义布局属性：flex、gap、padding、surface、radius、tone 或 anchor。',
        ));
        continue;
      }
      if (v is String && _colorOrCssRe.hasMatch(v)) {
        issues.add(DslLintIssue(
          severity: DslLintSeverity.error,
          code: 'FORBIDDEN_COLOR_OR_CSS_LITERAL',
          path: sPath,
          message: 'style 禁止硬编码颜色或 CSS 字面量 "$v"',
          suggestion: '改用 styleRecipe.brandAccent 或语义 tone/surface。',
        ));
      } else if (k == 'padding' || k == 'margin' || k == 'gap') {
        final ok = v is String ? _scaleEnums.contains(v) : (v is num && v.isFinite && v >= 0 && v <= 64);
        if (!ok) {
          issues.add(DslLintIssue(
            severity: DslLintSeverity.error,
            code: 'INVALID_STYLE_SCALE',
            path: sPath,
            message: '$k 仅支持尺度枚举 (none/xs/sm/md/lg/xl) 或 0~64 数值',
            suggestion: '例如 "md" 或 12。',
          ));
        }
      } else if (k == 'responsive' && v is Map) {
        for (final bp in v.entries) {
          if (bp.value is Map) _checkStyle(bp.value as Map, '$sPath.${bp.key}', isV3, issues);
        }
      }
    }
  }

  static void _checkExpressions(dynamic value, String path, List<DslLintIssue> issues) {
    if (value is String) {
      if (value.contains(r'${') && !_exprToken.hasMatch(value)) {
        issues.add(DslLintIssue(
          severity: DslLintSeverity.error,
          code: 'INVALID_EXPRESSION_SYNTAX',
          path: path,
          message: '表达式未闭合',
          suggestion: '检查是否遗漏闭合括号 }。',
        ));
        return;
      }
      for (final match in _exprToken.allMatches(value)) {
        final expr = (match.group(1) ?? '').trim();
        final branches = expr.replaceAll('||', '\u0000').split('|').first.split('\u0000');
        for (final raw in branches) {
          final branch = raw.trim();
          if (branch.isEmpty || _literalRe.hasMatch(branch)) continue;
          if (!_pathRe.hasMatch(branch)) {
            issues.add(DslLintIssue(
              severity: DslLintSeverity.error,
              code: 'INVALID_EXPRESSION_PATH',
              path: path,
              message: '非法表达式路径 "$branch"',
              suggestion: '仅使用标识符路径、|| 回退与 | 过滤器。',
            ));
            continue;
          }
          final segs = branch.split(RegExp(r'[.\[]'));
          if (segs.any((s) => s == '__proto__' || s == 'constructor' || s == 'prototype')) {
            issues.add(DslLintIssue(
              severity: DslLintSeverity.error,
              code: 'FORBIDDEN_PROTO_KEY',
              path: path,
              message: '表达式禁止访问原型属性 "$branch"',
              suggestion: '改用普通业务字段名。',
            ));
            continue;
          }
          if (!_validRoots.contains(segs.first)) {
            issues.add(DslLintIssue(
              severity: DslLintSeverity.error,
              code: 'UNKNOWN_EXPRESSION_ROOT',
              path: path,
              message: '未知表达式根 "${segs.first}"',
              suggestion: '改用 state / item / props / vars 等白名单根。',
            ));
          }
        }
      }
    } else if (value is List) {
      for (var i = 0; i < value.length; i++) {
        _checkExpressions(value[i], '$path[$i]', issues);
      }
    } else if (value is Map) {
      for (final entry in value.entries) {
        _checkExpressions(entry.value, '$path.${entry.key}', issues);
      }
    }
  }
}
