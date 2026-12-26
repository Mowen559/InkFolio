import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_js/flutter_js.dart';
import '../dsl/dsl_isolate_executor.dart';
import '../dsl/dsl_role_dispatcher.dart';
import '../toolkits/dsl_resource_source_store.dart';
import '../toolkits/host_source_provider_materializer.dart';
import '../toolkits/toolkit_models.dart';
import '../toolkits/unified_source_domain.dart';
import 'audio_script_source_runner.dart';

/// 面向兼容外壳规则的受控只读宿主源注入桥（严格脱敏，绝不泄漏私有凭证或脚本源码）
class NeutralSourceInjectionBridge {
  NeutralSourceInjectionBridge._();

  static final Dio _dio = Dio();
  static List<Map<String, dynamic>> _cachedRedacted = const [];

  static Future<void> warmCache() async {
    _cachedRedacted = await listRedactedSources();
  }

  /// 向 compat JS 运行时挂载只读 `hostSources` 原生消息通道（同步快照安全返回）
  static void register(JavascriptRuntime jsRuntime, {required bool Function() isDisposed}) {
    jsRuntime.onMessage('__native_hostSources_list', (dynamic args) {
      if (isDisposed()) return '[]';
      final filter = _parseArgs(args);
      final dom = '${filter['domain'] ?? ''}'.trim().toLowerCase();
      final role = '${filter['role'] ?? ''}'.trim();
      final items = _cachedRedacted.where((e) {
        if (dom.isNotEmpty && '${e['domain'] ?? ''}' != dom) return false;
        if (role.isNotEmpty && (e['roles'] is! List || !(e['roles'] as List).contains(role))) return false;
        return true;
      }).toList();
      return jsonEncode(items);
    });

    jsRuntime.onMessage('__native_hostSources_invoke', (dynamic args) {
      if (isDisposed()) return jsonEncode({'ok': false, 'error': 'DISPOSED'});
      return jsonEncode({'ok': false, 'error': 'USE_ASYNC_SLOT_BRIDGE'});
    });
  }

  static Map<String, dynamic> _parseArgs(dynamic args) {
    if (args is Map) return Map<String, dynamic>.from(args);
    if (args is String && args.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(args);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return const <String, dynamic>{};
  }

  /// 枚举当前启用的脱敏宿主源清单（仅返回 id/title/domain/badge/roles，严禁暴露 secret/username/scriptCode）
  static Future<List<Map<String, dynamic>>> listRedactedSources({
    String domain = '',
    String role = '',
  }) async {
    final entries = await DslResourceSourceStore.loadAll(
      domainFilter: domain.trim().isEmpty ? null : domain,
      onlyEnabled: true,
    );
    final cleanRole = role.trim();
    return entries
        .where((e) => cleanRole.isEmpty || e.effectiveRoles.contains(cleanRole))
        .map((e) => {
              'id': e.id,
              'title': e.title,
              'domain': e.effectiveDomain,
              'kind': e.kind,
              'badge': e.badgeLabel,
              'roles': e.effectiveRoles,
              'originType': e.originType,
              if (e.ownerAppId.isNotEmpty) 'ownerAppId': e.ownerAppId,
              'sortOrder': e.sortOrder,
            })
        .toList();
  }

  /// 代兼容规则执行指定源条目或角色槽位，返回标准化结果
  static Future<Map<String, dynamic>> invokeSourceSlot(
    Map<String, dynamic> req, {
    Dio? dio,
  }) async {
    final http = dio ?? _dio;
    final sourceId = '${req['sourceId'] ?? ''}'.trim();
    final role = '${req['role'] ?? ''}'.trim();
    final params = req['params'] is Map ? Map<String, dynamic>.from(req['params'] as Map) : const <String, dynamic>{};

    if (sourceId.isNotEmpty) {
      final entry = await DslResourceSourceStore.findById(sourceId);
      if (entry == null || !entry.enabled) {
        return {'ok': false, 'error': 'SOURCE_UNAVAILABLE'};
      }
      if (entry.kind == 'audio_custom_script') {
        final rawAction = '${params['action'] ?? 'musicUrl'}'.trim();
        final action = (rawAction == 'lyric' || rawAction == 'pic') ? rawAction : 'musicUrl';
        final out = await AudioScriptSourceRunner.resolveAction(entry, action, params, http);
        return out != null ? {'ok': true, 'data': out} : {'ok': false, 'error': 'RESOLVE_EMPTY'};
      }
      return _invokeRoleSafe(role.isNotEmpty ? role : _firstRoleOf(entry), params);
    }

    if (role.isNotEmpty) {
      return _invokeRoleSafe(role, params);
    }
    return {'ok': false, 'error': 'MISSING_SOURCE_OR_ROLE'};
  }

  static String _firstRoleOf(ToolkitResourceEntry entry) =>
      entry.effectiveRoles.isNotEmpty ? entry.effectiveRoles.first : '${UnifiedSourceDomain.audio}-search';

  static Future<Map<String, dynamic>> _invokeRoleSafe(String role, Map<String, dynamic> params) async {
    await HostSourceProviderMaterializer.refresh();
    try {
      final res = await DslRoleDispatcher.executeCallRole(
        {'op': 'callRole', 'role': role, 'mode': 'first-success', 'params': params, 'fallback': null},
        DslIsolateExecutor(),
      );
      if (res == null) return {'ok': false, 'error': 'NO_PROVIDER_RESULT'};
      return {'ok': true, 'data': res};
    } catch (e) {
      return {'ok': false, 'error': '$e'};
    }
  }
}
