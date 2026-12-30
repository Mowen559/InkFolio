import '../kernel/host_slot_context_hub.dart';
import 'dsl_expression_and_extractors.dart';
import 'dsl_state_helpers.dart';
import 'dsl_unified_expr_engine.dart';

/// 统一 DSL v4 状态集合算子、`page.computed` 派生求值与 `slotInvoke` 双向插件调用辅助
class DslStateOpsHelper {
  DslStateOpsHelper._();

  static String _readRecordKey(dynamic entry, String keyField) {
    if (entry is Map) return '${entry[keyField] ?? ''}';
    return '${entry ?? ''}';
  }

  /// 不可变集合状态算子（append / prepend / removeByKey / upsertByKey / toggleInList / increment）
  static Map<String, dynamic> applyStateOps(
    Map<String, dynamic> prevState,
    dynamic rawOps,
  ) {
    if (rawOps is! List || rawOps.isEmpty) return prevState;
    var next = Map<String, dynamic>.from(prevState);

    for (final entry in rawOps) {
      if (entry is! Map) continue;
      final op = '${entry['op'] ?? ''}'.trim();
      final cleanPath = '${entry['path'] ?? ''}'.replaceFirst(RegExp(r'^state\.'), '').trim();
      if (cleanPath.isEmpty || cleanPath.split('.').any(DslUnifiedExprEngine.isForbiddenProtoKey)) {
        continue;
      }

      final current = DslExpressionAndExtractors.readPath(next, cleanPath);
      if (op == 'increment') {
        final base = current is num ? current : (num.tryParse('${current ?? 0}') ?? 0);
        final rawDelta = entry.containsKey('delta') ? entry['delta'] : (entry['value'] ?? 1);
        final delta = rawDelta is num ? rawDelta : (num.tryParse('$rawDelta') ?? 1);
        next = DslStateHelpers.writeStatePath(next, cleanPath, base + delta);
        continue;
      }

      final list = current is List ? List<dynamic>.from(current) : <dynamic>[];
      final keyField = '${entry['keyField'] ?? 'id'}';

      if (op == 'append') {
        final toAdd = entry['items'] is List
            ? List<dynamic>.from(entry['items'] as List)
            : entry.containsKey('item')
                ? [entry['item']]
                : entry.containsKey('value')
                    ? [entry['value']]
                    : const <dynamic>[];
        next = DslStateHelpers.writeStatePath(next, cleanPath, [...list, ...toAdd]);
      } else if (op == 'prepend') {
        final toAdd = entry['items'] is List
            ? List<dynamic>.from(entry['items'] as List)
            : entry.containsKey('item')
                ? [entry['item']]
                : entry.containsKey('value')
                    ? [entry['value']]
                    : const <dynamic>[];
        next = DslStateHelpers.writeStatePath(next, cleanPath, [...toAdd, ...list]);
      } else if (op == 'removeByKey') {
        final targetKey = '${entry['key'] ?? entry['value'] ?? ''}';
        next = DslStateHelpers.writeStatePath(
          next,
          cleanPath,
          list.where((it) => _readRecordKey(it, keyField) != targetKey).toList(),
        );
      } else if (op == 'upsertByKey') {
        final incoming = entry.containsKey('item') ? entry['item'] : entry['value'];
        if (incoming == null && !entry.containsKey('item') && !entry.containsKey('value')) continue;
        final targetKey = entry.containsKey('key') ? '${entry['key']}' : _readRecordKey(incoming, keyField);
        final idx = targetKey.isEmpty ? -1 : list.indexWhere((it) => _readRecordKey(it, keyField) == targetKey);
        if (idx >= 0) {
          list[idx] = incoming;
        } else {
          list.add(incoming);
        }
        next = DslStateHelpers.writeStatePath(next, cleanPath, list);
      } else if (op == 'toggleInList') {
        final val = entry.containsKey('item') ? entry['item'] : entry['value'];
        if (val == null && !entry.containsKey('item') && !entry.containsKey('value')) continue;
        final targetKey = entry.containsKey('key') ? '${entry['key']}' : _readRecordKey(val, keyField);
        final idx = list.indexWhere((it) => _readRecordKey(it, keyField) == targetKey);
        if (idx >= 0) {
          list.removeAt(idx);
        } else {
          list.add(val);
        }
        next = DslStateHelpers.writeStatePath(next, cleanPath, list);
      }
    }
    return next;
  }

  /// 顺序求值页面声明的 `computed` 派生属性（支持后续属性引用前序 `computed`）
  static Map<String, dynamic> evaluatePageComputed(
    Map<String, dynamic>? computedDefs,
    Map<String, dynamic> baseScope,
  ) {
    if (computedDefs == null || computedDefs.isEmpty) return const {};
    final computed = <String, dynamic>{};
    computedDefs.forEach((key, expr) {
      if (DslUnifiedExprEngine.isForbiddenProtoKey(key)) return;
      computed[key] = DslExpressionAndExtractors.evaluate(expr, {...baseScope, 'computed': computed});
    });
    return computed;
  }

  /// 向宿主插槽或已注册的高交互插件发起双向 RPC 调用
  static Future<({bool ok, dynamic data, String? error, bool timedOut})> invokeSlotPlugin({
    required String slotId,
    required String pluginId,
    required String method,
    required Map<String, dynamic> params,
    int timeoutMs = 8000,
  }) {
    return HostSlotContextHub.instance.invokeSlotMethod(
      slotId: slotId,
      pluginId: pluginId,
      method: method,
      params: params,
      timeout: Duration(milliseconds: timeoutMs.clamp(200, 30000)),
    );
  }
}
