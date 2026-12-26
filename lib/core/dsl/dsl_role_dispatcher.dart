import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../kernel/contribution_registry.dart';
import '../toolkits/dsl_app_capability_binding_store.dart';
import '../toolkits/netdisk_account_store.dart';
import 'dsl_isolate_executor.dart';
import 'missing_capability_coordinator.dart';

/// 基于微内核 ProviderRegistry 的跨应用角色分发与提供方查询桥接
class DslRoleDispatcher {
  DslRoleDispatcher._();

  static String? _lastMissingRole;
  static final Set<String> _promptedMissingRoles = <String>{};

  static void resetMissingRolePromptsForTest() {
    _lastMissingRole = null;
    _promptedMissingRoles.clear();
  }

  static String? consumeMissingRole() {
    final r = _lastMissingRole;
    _lastMissingRole = null;
    return r;
  }

  static bool markRolePrompted(String role) => _promptedMissingRoles.add(role);

  static void maybeNotifyMissingRole(
    BuildContext? context,
    String pipelineName, {
    required VoidCallback onOpenMarket,
  }) {
    final missingRole = consumeMissingRole();
    // netdisk-provider 当前允许静默降级至原版 Quark.简/内置网盘解析，暂不弹缺失提示
    if (missingRole == null ||
        missingRole == 'netdisk-provider' ||
        pipelineName.startsWith('load') ||
        context == null ||
        !context.mounted) return;
    if (!markRolePrompted(missingRole)) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text('尚未安装「${roleDisplayName(missingRole)}」，部分功能已降级'),
        action: SnackBarAction(label: '前往市场安装', onPressed: onOpenMarket),
      ),
    );
  }

  static const Map<String, String> knownRoleNames = {
    'stream-resolver': '网盘与直链解析服务',
    'pan-search-source': '网盘资源检索源',
    'netdisk-provider': '网盘浏览与剧集解析服务',
    'magnet-provider': '磁力解析与选集服务',
    'tracker-provider': '剧集追更服务',
    'metadata-provider': '影视元数据刮削',
    'icon-provider': '应用图标服务',
    'widget-provider': '通用组件与扩展服务',
    'catalog-provider': '媒体目录与源解析服务',
    'searchable-source': '影视资源检索源',
    'search-discovery': '搜索发现与热榜',
    'trending-provider': '热搜榜单提供服务',
    'danmaku-provider': '弹幕服务',
    'lyrics-provider': '歌词服务',
    'subtitle-provider': '字幕服务',
    'audio-discover': '音乐歌单与榜单发现源',
    'audio-search': '音乐搜索源',
    'audio-resolver': '音质与直链解析源',
    'audiobook-source': '有声听书源',
    'system-utility': '系统环境与画面工具',
    'browser-provider': '内置浏览器服务',
  };

  static String roleDisplayName(String role) => knownRoleNames[role] ?? role;

  static bool _exportsPipeline(DeepAppPackage pkg, String targetPipe) {
    if (targetPipe.isEmpty || !pkg.pipelines.containsKey(targetPipe)) return false;
    final exported = pkg.exports['pipelines'];
    return exported is Map && exported.containsKey(targetPipe);
  }

  static List<Map<String, dynamic>> listProvidersForHost(Map<String, dynamic> step) {
    final role = '${step['role'] ?? ''}'.trim();
    final onlyEnabled = step['onlyEnabled'] != false;
    final reg = ContributionRegistry.instance.providers;
    final descriptors = role.isNotEmpty
        ? reg.listByRole(role, onlyEnabled: onlyEnabled)
        : reg.listAll().where((p) => !onlyEnabled || reg.isEnabled(p.uniqueKey)).toList();
    return descriptors
        .map((p) => {
              'id': p.id,
              'uniqueKey': p.uniqueKey,
              'providerId': p.providerId,
              'appId': p.providerId,
              'role': p.role,
              'pipeline': p.pipeline,
              'description': p.description,
              'priority': p.priority,
              'enabled': reg.isEnabled(p.uniqueKey),
            })
        .toList();
  }

  static Future<dynamic> executeCallRole(
    Map<String, dynamic> step,
    DslIsolateExecutor executor, {
    String hostAppId = '',
    Future<DeepAppPackage?> Function(String appId)? appResolver,
    Future<List<DeepAppPackage>> Function(String role, String mode)? roleResolver,
    CancelToken? cancelToken,
    bool bypassCache = false,
    int callDepth = 0,
    Future<({int status, String body, String finalUrl})> Function(Map<String, dynamic> req)? customHttpAdapter,
  }) async {
    final role = '${step['role'] ?? ''}'.trim();
    final targetPipe = '${step['pipeline'] ?? ''}'.trim();
    final protocol = '${step['protocol'] ?? ''}'.trim().toLowerCase();
    final mode = '${step['mode'] ?? 'first-success'}'.trim();
    final params = step['params'] is Map ? Map<String, dynamic>.from(step['params'] as Map) : const <String, dynamic>{};
    final hasFallback = step.containsKey('fallback');

    final candidates = await _resolveCandidates(
      role: role,
      targetPipe: targetPipe,
      protocol: protocol,
      mode: mode,
      hostAppId: hostAppId,
      appResolver: appResolver,
      roleResolver: roleResolver,
    );

    if (candidates.isEmpty) {
      if (step['silentIfMissing'] != true) {
        _lastMissingRole = role;
        MissingCapabilityCoordinator.instance.reportMissingRole(role, callerAppId: hostAppId);
      }
      if (hasFallback) return step['fallback'];
      throw StateError('CALL_ROLE_NOT_FOUND: 未找到为角色 "$role"${protocol.isNotEmpty ? ' (protocol=$protocol)' : ''} 导出 "$targetPipe" 的已启用工具包');
    }

    final aggregateResults = <dynamic>[];
    Object? lastError;

    dynamic stampProvenance(dynamic item, DeepAppPackage? providerPkg) {
      if (providerPkg != null && item is Map) {
        final copy = Map<String, dynamic>.from(item);
        copy.putIfAbsent('_providerAppId', () => providerPkg.id);
        copy.putIfAbsent('_providerName', () => providerPkg.name);
        return copy;
      }
      return item;
    }

    for (final cand in candidates) {
      try {
        final invokeParams = hostAppId.trim().isNotEmpty
            ? <String, dynamic>{...params, 'callerAppId': hostAppId.trim()}
            : params;
        final data = cand.customInvoker != null
            ? await cand.customInvoker!(invokeParams)
            : (await executor.execute(
                cand.pkg!,
                targetPipe,
                {'params': invokeParams, 'state': const {}, 'route': invokeParams},
                cancelToken: cancelToken,
                bypassCache: bypassCache,
                callDepth: callDepth + 1,
                customHttpAdapter: customHttpAdapter,
              ))
                .data;

        if (mode == 'aggregate') {
          if (data is List) {
            aggregateResults.addAll(data.map((it) => stampProvenance(it, cand.pkg)));
          } else if (data != null) {
            aggregateResults.add(stampProvenance(data, cand.pkg));
          }
          continue;
        }

        final isEmptyObj = data is Map && data.isEmpty;
        if (mode == 'primary' || (data != null && data != '' && !isEmptyObj && (step['allowEmpty'] == true || data is! List || data.isNotEmpty))) {
          return data;
        }
      } catch (err) {
        lastError = err;
        if (mode == 'primary') break;
      }
    }

    if (mode == 'aggregate') return aggregateResults;
    if (hasFallback) return step['fallback'];
    if (lastError != null) throw lastError;
    return null;
  }

  static String _normalizeProtocolToken(String raw) {
    final clean = raw.trim().toLowerCase();
    if (clean.isEmpty) return '';
    for (final meta in kNetdiskProviderCatalog.values) {
      if (meta.provider == clean || meta.aliases.any((a) => a.trim().toLowerCase() == clean)) {
        return meta.provider;
      }
    }
    return clean;
  }

  static bool matchesProtocol(DeepAppPackage pkg, String protocol) {
    final target = _normalizeProtocolToken(protocol);
    if (target.isEmpty) return true;
    final declared = <String>{
      ...pkg.protocols.map(_normalizeProtocolToken).where((p) => p.isNotEmpty),
    };
    final contribProviders = pkg.contributes['providers'];
    if (contribProviders is List) {
      for (final p in contribProviders.whereType<Map>()) {
        final list = p['protocols'];
        if (list is List) {
          declared.addAll(list.map((e) => _normalizeProtocolToken(e.toString())).where((p) => p.isNotEmpty));
        }
      }
    }
    return declared.contains(target);
  }

  static Future<List<_RoleCandidate>> _resolveCandidates({
    required String role,
    required String targetPipe,
    String protocol = '',
    required String mode,
    String hostAppId = '',
    Future<DeepAppPackage?> Function(String appId)? appResolver,
    Future<List<DeepAppPackage>> Function(String role, String mode)? roleResolver,
  }) async {
    final out = <_RoleCandidate>[];
    if (roleResolver != null) {
      final list = await roleResolver(role, mode);
      for (final pkg in list) {
        if (hostAppId.isNotEmpty && DslAppCapabilityBindingStore.isDisabledSync(hostAppId, pkg.id)) continue;
        if (_exportsPipeline(pkg, targetPipe) && matchesProtocol(pkg, protocol)) {
          out.add(_RoleCandidate(pkg: pkg));
        }
      }
      return out;
    }

    final descriptors = ContributionRegistry.instance.providers.listByRole(role, onlyEnabled: true);
    final seenProviders = <String>{};
    final resolver = appResolver ?? DslAppRepository.resolveAppById;
    for (final desc in descriptors) {
      if (hostAppId.isNotEmpty && DslAppCapabilityBindingStore.isDisabledSync(hostAppId, desc.providerId)) {
        continue;
      }
      final allowProjectedPipe = desc.role == 'icon-provider' ||
          desc.providerId.startsWith('hostsrc:') ||
          targetPipe.isEmpty ||
          desc.pipeline == targetPipe;
      if (protocol.isEmpty && desc.customInvoker != null && allowProjectedPipe) {
        if (seenProviders.add('${desc.providerId}::custom::${desc.pipeline}')) {
          out.add(_RoleCandidate(customInvoker: desc.customInvoker));
        }
        continue;
      }
      if (!seenProviders.add(desc.providerId)) continue;
      final pkg = await resolver(desc.providerId);
      if (pkg != null && _exportsPipeline(pkg, targetPipe) && matchesProtocol(pkg, protocol)) {
        out.add(_RoleCandidate(pkg: pkg));
      }
    }
    return out;
  }
}

class _RoleCandidate {
  final DeepAppPackage? pkg;
  final Future<dynamic> Function(Map<String, dynamic> params)? customInvoker;
  const _RoleCandidate({this.pkg, this.customInvoker});
}
