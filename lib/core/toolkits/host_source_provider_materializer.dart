import 'dart:convert';
import 'package:dio/dio.dart';
import '../dsl/dsl_expression_and_extractors.dart';
import '../engine/audio_script_source_runner.dart';
import '../engine/neutral_source_injection_bridge.dart';
import '../kernel/contribution_models.dart';
import '../kernel/contribution_registry.dart';
import 'dsl_resource_source_store.dart';
import 'toolkit_models.dart';
import 'unified_source_domain.dart';

/// 墨海本体统一源插槽物化器：将用户导入的外部音频/脚本源实时注册为标准微内核角色提供方
class HostSourceProviderMaterializer {
  HostSourceProviderMaterializer._();

  static const String prefix = 'hostsrc:';
  static bool _attachedListener = false;
  static final Dio _defaultDio = Dio();

  static void ensureAttached() {
    if (_attachedListener) return;
    _attachedListener = true;
    DslResourceSourceStore.changeEpoch.addListener(() {
      refresh();
    });
  }

  /// 同步刷新全部外部导入的宿主源条目到 `ContributionRegistry.providers`
  static Future<int> refresh({Dio? dio}) async {
    ensureAttached();
    final reg = ContributionRegistry.instance.providers;
    final existing = reg.listAll().where((p) => p.providerId.startsWith(prefix)).map((p) => p.providerId).toSet();
    for (final pid in existing) {
      reg.unregisterByProvider(pid);
    }

    final enabledEntries = await DslResourceSourceStore.loadAll(onlyEnabled: true);
    await NeutralSourceInjectionBridge.warmCache();
    final httpClient = dio ?? _defaultDio;
    var count = 0;

    for (final entry in enabledEntries) {
      if (entry.originType != UnifiedSourceDomain.originUserImported) continue;
      if (!entry.isAudioDomain) continue;
      final roles = entry.effectiveRoles;
      if (roles.isEmpty) continue;

      final pid = '$prefix${entry.id}';
      final priority = 10000 - entry.sortOrder;

      for (final role in roles) {
        reg.register(
          ContributedProviderDescriptor(
            id: role,
            providerId: pid,
            role: role,
            pipeline: _defaultPipelineFor(role),
            description: '宿主托管音源: ${entry.title}',
            priority: priority,
            customInvoker: (params) => _invokeHostEntry(entry, role, params, httpClient),
          ),
        );
        count++;
      }
    }
    return count;
  }

  static String _defaultPipelineFor(String role) => switch (role) {
        'audio-resolver' => 'resolveSongUrl',
        'audio-search' => 'searchMusic',
        'audio-discover' => 'fetchHomePlaylists',
        'audiobook-source' => 'fetchCategories',
        _ => role,
      };

  static Future<dynamic> _invokeHostEntry(
    ToolkitResourceEntry entry,
    String role,
    Map<String, dynamic> params,
    Dio dio,
  ) async {
    if (entry.kind == 'audio_custom_script' && role == 'audio-resolver') {
      return AudioScriptSourceRunner.resolveAudio(entry, params, dio);
    }

    final rawUrl = entry.baseUrl.trim();
    if (rawUrl.isEmpty) return null;
    final evaluated = DslExpressionAndExtractors.evaluate(rawUrl, {
      'params': params,
      'state': params,
      'route': params,
      'keyword': params['keyword'] ?? params['title'] ?? '',
    }).toString();

    final resp = await dio
        .get<String>(evaluated, options: Options(responseType: ResponseType.plain, validateStatus: (_) => true))
        .timeout(const Duration(seconds: 6));
    if (resp.statusCode == null || resp.statusCode! < 200 || resp.statusCode! >= 400) return null;
    final body = resp.data?.trim() ?? '';
    if (body.isEmpty) return null;

    try {
      final decoded = jsonDecode(body);
      if (role == 'audio-resolver') {
        if (decoded is Map) {
          final resolved = '${decoded['url'] ?? (decoded['data'] is Map ? (decoded['data'] as Map)['url'] : '') ?? ''}'.trim();
          if (resolved.startsWith('http://') || resolved.startsWith('https://')) {
            return {'url': resolved, 'sourceId': entry.id, 'sourceTitle': entry.title};
          }
        }
        return null;
      }
      if (decoded is List) return decoded;
      if (decoded is Map && decoded['data'] is List) return decoded['data'];
      if (decoded is Map && decoded['items'] is List) return decoded['items'];
      return decoded;
    } catch (_) {
      return null;
    }
  }
}
