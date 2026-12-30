import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:html/dom.dart' as dom;
import 'dsl_action_condition_helper.dart';
import 'dsl_unified_expr_engine.dart';

typedef DslSubStepsRunner = Future<dynamic> Function(
  List<Map<String, dynamic>> subSteps,
  dynamic initialData,
  Map<String, dynamic> subCtx,
);

/// 统一 DSL v4 管道控制流算子（`regexExtract` / `branch` / `tryCatch` / `forEach` / `mapSteps`）
/// 与深度 JSON/HTML 嵌套提取器辅助（与 JS `unified-control-flow.js` 1:1 契约对齐）
class DslUnifiedControlFlow {
  DslUnifiedControlFlow._();

  static const Set<String> controlFlowOps = {'branch', 'tryCatch', 'forEach', 'mapSteps'};
  static const int maxForEachItems = 200;
  static const int maxForEachConcurrency = 8;
  static const int maxTryRetries = 5;

  static dynamic runRegexExtract(dynamic inputData, Map<String, dynamic> step) {
    final sourceText = inputData is String ? inputData : jsonEncode(inputData ?? '');
    final pattern = '${step['pattern'] ?? ''}';
    final flags = '${step['flags'] ?? ''}';
    final isAll = step['all'] == true;
    final re = DslUnifiedExprEngine.compileSafeRegex(
      pattern,
      caseSensitive: !flags.contains('i'),
    );
    if (re == null) return isAll ? const [] : (step['fallback'] ?? '');

    dynamic mapMatch(RegExpMatch m) {
      if (step['fields'] is Map) {
        final out = <String, dynamic>{};
        (step['fields'] as Map).forEach((k, grp) {
          final key = '$k';
          if (DslUnifiedExprEngine.isForbiddenProtoKey(key)) return;
          if (grp is int) {
            out[key] = grp <= m.groupCount ? (m.group(grp) ?? '') : '';
          } else {
            final gs = '$grp';
            final idx = int.tryParse(gs);
            if (idx != null) {
              out[key] = idx <= m.groupCount ? (m.group(idx) ?? '') : '';
            } else {
              try {
                out[key] = m.namedGroup(gs) ?? '';
              } catch (_) {
                out[key] = '';
              }
            }
          }
        });
        return out;
      }
      final grp = int.tryParse('${step['group'] ?? 1}') ?? 1;
      final raw = grp <= m.groupCount ? (m.group(grp) ?? '') : (m.group(0) ?? '');
      if (step['parseJson'] == true) {
        try { return jsonDecode(raw); } catch (_) { return step['fallback']; }
      }
      return raw;
    }

    if (isAll) {
      final out = <dynamic>[];
      for (final m in re.allMatches(sourceText)) {
        out.add(mapMatch(m));
        if (out.length >= 2000) break;
      }
      return out;
    }
    final hit = re.firstMatch(sourceText);
    if (hit == null) return step['fallback'] ?? (step['fields'] is Map ? <String, dynamic>{} : '');
    return mapMatch(hit);
  }

  /// 递归查找 JSON 键（支撑 `$..key`）
  static List<dynamic> deepFindJsonKey(dynamic data, String targetKey, {int maxNodes = 5000}) {
    if (targetKey.isEmpty || DslUnifiedExprEngine.isForbiddenProtoKey(targetKey)) return const [];
    final results = <dynamic>[];
    var visited = 0;
    void walk(dynamic node) {
      if (visited >= maxNodes || node == null) return;
      visited++;
      if (node is List) {
        for (final el in node) { walk(el); }
        return;
      }
      if (node is Map) {
        if (node.containsKey(targetKey)) {
          final found = node[targetKey];
          if (found is List) { results.addAll(found); } else { results.add(found); }
        }
        for (final v in node.values) { walk(v); }
      }
    }
    walk(data);
    return results;
  }

  /// HTML 嵌套提取器（支持 `[]` 数组后缀与递归 `children` 子列表）
  static Map<String, dynamic> extractHtmlScope(
    dom.Element scope,
    Map<String, dynamic> cfg, {
    required String baseUrl,
  }) {
    final fields = cfg['fields'] is Map ? Map<String, dynamic>.from(cfg['fields'] as Map) : const <String, dynamic>{};
    final item = <String, dynamic>{};

    String readAttr(dom.Element? el, String attr) {
      if (el == null) return '';
      if (attr == 'text' || attr == 'Text') return el.text;
      if (attr == 'html' || attr == 'Html') return el.innerHtml;
      return el.attributes[attr] ?? '';
    }

    fields.forEach((slot, rawRule) {
      if (DslUnifiedExprEngine.isForbiddenProtoKey(slot)) return;
      final pipeParts = DslUnifiedExprEngine.splitTopLevelPipes('$rawRule');
      final cands = pipeParts.isEmpty ? const <String>[] : DslUnifiedExprEngine.splitTopLevelOr(pipeParts.first);
      final pipes = pipeParts.length > 1 ? pipeParts.sublist(1) : const <String>[];
      dynamic val = '';
      for (final rawCand in cands) {
        var cand = rawCand.trim();
        final isArray = cand.endsWith('[]');
        if (isArray) cand = cand.substring(0, cand.length - 2).trim();
        final at = cand.lastIndexOf('@');
        final sel = at != -1 ? cand.substring(0, at).trim() : cand;
        final attr = at != -1 ? cand.substring(at + 1).trim() : 'text';
        if (isArray) {
          final els = sel.isEmpty ? <dom.Element>[scope] : scope.querySelectorAll(sel);
          final arr = els.map((e) => readAttr(e, attr).trim()).where((s) => s.isNotEmpty).toList();
          if (arr.isNotEmpty) { val = arr; break; }
          continue;
        }
        final el = sel.isEmpty ? scope : scope.querySelector(sel);
        final extracted = readAttr(el, attr);
        if (extracted.trim().isNotEmpty) { val = extracted; break; }
      }
      for (final p in pipes) {
        val = DslUnifiedExprEngine.applyExtendedPipe(val, p, baseUrl: baseUrl);
      }
      item[slot] = val;
    });

    if (cfg['children'] is Map) {
      (cfg['children'] as Map).forEach((childKey, rawChildCfg) {
        final key = '$childKey';
        if (DslUnifiedExprEngine.isForbiddenProtoKey(key) || rawChildCfg is! Map) return;
        final childCfg = Map<String, dynamic>.from(rawChildCfg);
        final subListSel = childCfg['list']?.toString() ?? '';
        if (childCfg['single'] == true || subListSel.isEmpty) {
          final subScopeSel = childCfg['scope']?.toString() ?? '';
          final subEl = subScopeSel.isEmpty ? scope : scope.querySelector(subScopeSel);
          item[key] = subEl != null ? extractHtmlScope(subEl, childCfg, baseUrl: baseUrl) : <String, dynamic>{};
        } else {
          item[key] = scope
              .querySelectorAll(subListSel)
              .map((el) => extractHtmlScope(el, childCfg, baseUrl: baseUrl))
              .toList();
        }
      });
    }
    return item;
  }

  static List<Map<String, dynamic>> _coerceSteps(dynamic raw) =>
      raw is List ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : const [];

  static Future<dynamic> runBranchStep(
    Map<String, dynamic> rawStep,
    dynamic currentData,
    Map<String, dynamic> stepCtx,
    DslSubStepsRunner runSubSteps,
  ) async {
    final matched = DslActionConditionHelper.matches(rawStep['when'], stepCtx);
    final sub = _coerceSteps(matched ? rawStep['thenSteps'] : rawStep['elseSteps']);
    if (sub.isEmpty) return currentData;
    return runSubSteps(sub, currentData, stepCtx);
  }

  static Future<dynamic> runTryCatchStep(
    Map<String, dynamic> rawStep,
    Map<String, dynamic> evaluatedStep,
    dynamic currentData,
    Map<String, dynamic> stepCtx,
    DslSubStepsRunner runSubSteps,
    CancelToken? cancelToken,
  ) async {
    final trySteps = _coerceSteps(rawStep['trySteps']);
    final catchSteps = _coerceSteps(rawStep['catchSteps']);
    final retries = (int.tryParse('${evaluatedStep['retries'] ?? 0}') ?? 0).clamp(0, maxTryRetries);
    final delayMs = (int.tryParse('${evaluatedStep['retryDelayMs'] ?? 0}') ?? 0).clamp(0, 5000);

    Object? lastErr;
    for (var attempt = 0; attempt <= retries; attempt++) {
      if (cancelToken?.isCancelled == true) throw StateError('ABORT_ERR');
      try {
        return await runSubSteps(trySteps, currentData, stepCtx);
      } catch (err) {
        if (cancelToken?.isCancelled == true || '$err'.contains('ABORT_ERR')) rethrow;
        lastErr = err;
        if (attempt < retries && delayMs > 0) {
          await Future<void>.delayed(Duration(milliseconds: delayMs));
        }
      }
    }
    if (catchSteps.isNotEmpty) {
      final errInfo = {'code': 'STEP_FAILED', 'message': '$lastErr'};
      final prevVars = stepCtx['vars'] is Map ? Map<String, dynamic>.from(stepCtx['vars'] as Map) : <String, dynamic>{};
      final catchCtx = {...stepCtx, 'vars': {...prevVars, r'$error': errInfo}, 'error': errInfo};
      return runSubSteps(catchSteps, currentData, catchCtx);
    }
    if (evaluatedStep.containsKey('fallback')) return evaluatedStep['fallback'];
    throw lastErr ?? StateError('TRY_CATCH_FAILED');
  }

  static Future<dynamic> runForEachStep(
    Map<String, dynamic> rawStep,
    Map<String, dynamic> evaluatedStep,
    dynamic currentData,
    Map<String, dynamic> stepCtx,
    DslSubStepsRunner runSubSteps,
    CancelToken? cancelToken,
  ) async {
    final subSteps = _coerceSteps(rawStep['steps']);
    final rawList = evaluatedStep.containsKey('items') ? evaluatedStep['items'] : currentData;
    final list = rawList is List ? rawList : const [];
    if (list.isEmpty || subSteps.isEmpty) return const [];

    final maxItems = (int.tryParse('${evaluatedStep['maxItems'] ?? 50}') ?? 50).clamp(1, maxForEachItems);
    final concurrency = (int.tryParse('${evaluatedStep['concurrency'] ?? 1}') ?? 1).clamp(1, maxForEachConcurrency);
    final slice = list.take(maxItems).toList();
    final results = List<dynamic>.filled(slice.length, null);
    var cursor = 0;

    Future<void> worker() async {
      while (cursor < slice.length) {
        if (cancelToken?.isCancelled == true) throw StateError('ABORT_ERR');
        final idx = cursor++;
        final item = slice[idx];
        final prevVars = stepCtx['vars'] is Map ? Map<String, dynamic>.from(stepCtx['vars'] as Map) : <String, dynamic>{};
        final itemCtx = {
          ...stepCtx,
          'item': item,
          'index': idx,
          'vars': {...prevVars, r'$item': item, r'$index': idx},
        };
        results[idx] = await runSubSteps(subSteps, item, itemCtx);
      }
    }

    final workerCount = concurrency < slice.length ? concurrency : slice.length;
    await Future.wait(List.generate(workerCount, (_) => worker()));
    if (evaluatedStep['flatten'] == true) {
      return results.expand((e) => e is List ? e : [e]).toList();
    }
    return results;
  }
}
