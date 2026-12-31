import 'dart:convert';
import 'package:dio/dio.dart';
import '../dsl/dsl_expression_and_extractors.dart';
import '../engine/audio_script_source_runner.dart';
import '../engine/musicfree_plugin_runner.dart';
import '../engine/neutral_source_injection_bridge.dart';
import '../kernel/contribution_models.dart';
import '../kernel/contribution_registry.dart';
import '../kernel/role_contract_registry.dart';
import '../player/danmaku/danmaku_matcher_utils.dart';
import '../player/danmaku/dynamic_danmaku_plugin_coordinator.dart';
import '../player/danmaku_plugin_provider.dart';
import '../player/danmaku_service.dart';
import 'danmaku_source_bridge.dart';
import 'dsl_resource_source_store.dart';
import 'source_circuit_breaker.dart';
import 'source_grant_store.dart';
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
      // 防止规则弹幕投影与内置兜底通道回环物化成重复「宿主托管音源」节点
      if (entry.kind == DanmakuSourceBridge.kindRule) continue;
      if (entry.id == DanmakuSourceBridge.fallbackAId || entry.id == DanmakuSourceBridge.fallbackBId) continue;
      if (entry.id.startsWith('danmaku_rule_hostsrc:')) continue;
      final isShareable = entry.originType == UnifiedSourceDomain.originUserImported ||
          (entry.isAppContributed && entry.sharedToPool);
      if (!isShareable) continue;
      final roles = entry.effectiveRoles;
      if (roles.isEmpty) continue;

      final pid = '$prefix${entry.id}';
      final priority = 10000 - entry.sortOrder;

      for (final role in roles) {
        final desc = role == DanmakuSourceBridge.roleDanmaku ? '弹幕源: ${entry.title}' : '宿主托管音源: ${entry.title}';
        reg.register(
          ContributedProviderDescriptor(
            id: role,
            providerId: pid,
            role: role,
            pipeline: _defaultPipelineFor(role),
            description: desc,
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

  /// 解析某宿主通道的候选请求地址列表（优先宿主覆写 `effectiveUrl`，其后按序降级 `backupUrls`）
  static List<String> resolveCandidateUrls(ToolkitResourceEntry entry) => <String>{
        if (entry.effectiveUrl.trim().isNotEmpty) entry.effectiveUrl.trim(),
        for (final b in entry.backupUrls)
          if (b.trim().isNotEmpty) b.trim(),
      }.toList(growable: false);

  static Map<String, String> _extractCustomHeaders(ToolkitResourceEntry entry) {
    final raw = entry.ext.trim();
    if (!raw.startsWith('{')) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['headers'] is Map) {
        return {
          for (final e in (decoded['headers'] as Map).entries)
            if ('${e.key}'.trim().isNotEmpty && '${e.value}'.trim().isNotEmpty)
              '${e.key}'.trim(): '${e.value}'.trim(),
        };
      }
    } catch (_) {}
    return const {};
  }

  static Future<dynamic> _invokeHostEntry(
    ToolkitResourceEntry entry,
    String role,
    Map<String, dynamic> params,
    Dio dio,
  ) async {
      final callerAppId = '${params['callerAppId'] ?? params['appId'] ?? ''}'.trim();
      if (callerAppId.isNotEmpty) {
        final policy = await SourceGrantStore.loadForApp(callerAppId, declaredDomains: {entry.effectiveDomain});
        if (!SourceGrantStore.isEntryAllowedForApp(policy, entry)) return null;
      }
      if (role == DanmakuSourceBridge.roleDanmaku && entry.kind == DanmakuSourceBridge.kindApi) {
        return _invokeDanmakuApiEntry(entry, params);
      }
      if (entry.kind == 'musicfree_plugin') {
        if (SourceCircuitBreaker.instance.isOpen(entry.id)) return null;
        final out = await _invokeMusicFreeEntry(entry, role, params, dio);
        if (out != null) {
          SourceCircuitBreaker.instance.recordSuccess(entry.id);
        } else {
          SourceCircuitBreaker.instance.recordFailure(entry.id);
        }
        return out;
      }
      if (entry.kind == 'audio_custom_script' && role == 'audio-resolver') {
        final rawAction = '${params['action'] ?? 'musicUrl'}'.trim();
        final action = (rawAction == 'lyric' || rawAction == 'pic') ? rawAction : 'musicUrl';
        final targets = AudioScriptSourceRunner.buildCandidateTargets(params);
        final canRoute = targets.isEmpty
            ? entry.supportsAudioRoute(action: action)
            : targets.any((t) => entry.supportsAudioRoute(sourceTag: t.sourceTag, action: action));
        if (!canRoute) return null;
        if (SourceCircuitBreaker.instance.isOpen(entry.id)) return null;
        final out = action == 'musicUrl'
            ? await AudioScriptSourceRunner.resolveAudio(
                entry,
                params,
                dio,
                timeout: const Duration(seconds: 6),
              )
            : await AudioScriptSourceRunner.resolveAction(
                entry,
                action,
                params,
                dio,
                timeout: const Duration(seconds: 5),
              );
        if (out != null) {
          SourceCircuitBreaker.instance.recordSuccess(entry.id);
        } else if (AudioScriptSourceRunner.lastFailureKind == AudioScriptFailureKind.sourceError) {
          SourceCircuitBreaker.instance.recordFailure(entry.id);
        }
        return out;
      }

    final candidates = resolveCandidateUrls(entry);
    if (candidates.isEmpty) return null;
    final ctx = {
      'params': params,
      'state': params,
      'route': params,
      'keyword': params['keyword'] ?? params['title'] ?? '',
    };
    final customHeaders = _extractCustomHeaders(entry);
    String body = '';
    for (final rawUrl in candidates) {
      final evaluated = DslExpressionAndExtractors.evaluate(rawUrl, ctx).toString();
      try {
        final resp = await dio
            .get<String>(
              evaluated,
              options: Options(
                responseType: ResponseType.plain,
                headers: customHeaders.isEmpty ? null : customHeaders,
                validateStatus: (_) => true,
              ),
            )
            .timeout(const Duration(seconds: 6));
        if (resp.statusCode != null && resp.statusCode! >= 200 && resp.statusCode! < 400) {
          final text = resp.data?.trim() ?? '';
          if (text.isNotEmpty) {
            body = text;
            break;
          }
        }
      } catch (_) {}
    }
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
      if (decoded is List) return RoleContractRegistry.instance.normalize(role, decoded);
      if (decoded is Map && decoded['data'] is List) return RoleContractRegistry.instance.normalize(role, decoded['data']);
      if (decoded is Map && decoded['items'] is List) return RoleContractRegistry.instance.normalize(role, decoded['items']);
      return decoded;
    } catch (_) {
      return null;
    }
  }

  static Future<dynamic> _invokeDanmakuApiEntry(ToolkitResourceEntry entry, Map<String, dynamic> params) async {
    final action = '${params['action'] ?? 'fetch'}'.trim().toLowerCase();
    final candidates = resolveCandidateUrls(entry);
    if (candidates.isEmpty) return null;
    if (action == 'search') {
      final kw = '${params['keyword'] ?? params['query'] ?? params['seriesTitle'] ?? ''}'.trim();
      final epNum = DanmakuMatcherUtils.extractEpisodeNumber('${params['episodeTitle'] ?? ''}');
      for (final base in candidates) {
        final list = await DanmakuService.instance.searchCandidatesForUi(kw, episode: epNum, baseUrlOverride: base, sourceLabel: entry.title);
        if (list.isNotEmpty) {
          return list
              .take(24)
              .map((c) => DanmakuPluginSearchCandidate(
                    providerId: '$prefix${entry.id}',
                    sourceLabel: entry.title,
                    title: c.animeTitle,
                    episodeTitle: c.episodeTitle,
                    subtitle: c.animeTitle,
                    rawPayload: {'__customBaseUrl': base, '__episodeId': c.episodeId, '__animeTitle': c.animeTitle, '__episodeTitle': c.episodeTitle},
                  ))
              .toList(growable: false);
        }
      }
      return const <DanmakuPluginSearchCandidate>[];
    }
    if (action == 'load') {
      final raw = params['candidate'] is Map ? Map<String, dynamic>.from(params['candidate'] as Map) : const <String, dynamic>{};
      final epId = (raw['__episodeId'] is num) ? (raw['__episodeId'] as num).toInt() : 0;
      final base = '${raw['__customBaseUrl'] ?? candidates.first}'.trim();
      if (epId <= 0 || base.isEmpty) return null;
      final items = await DanmakuService.instance.fetchCommentsByEpisodeId(epId, baseUrlOverride: base);
      return items.isEmpty ? null : DanmakuMatchResult(items: items, sourceLabel: entry.title, matchedTitle: '${params['matchedTitle'] ?? ''}'.trim());
    }
    for (final base in candidates) {
      final hit = await DanmakuService.instance.fetchDanmakuWithInfo(seriesTitle: '${params['seriesTitle'] ?? ''}', episodeTitle: '${params['episodeTitle'] ?? ''}', baseUrlOverride: base);
      if (hit != null && hit.items.isNotEmpty) {
        return DanmakuMatchResult(items: hit.items, sourceLabel: entry.title, matchedTitle: '${hit.candidate.animeTitle} ${hit.candidate.episodeTitle}'.trim());
      }
    }
    return null;
  }

  static Future<dynamic> _invokeMusicFreeEntry(
    ToolkitResourceEntry entry,
    String role,
    Map<String, dynamic> params,
    Dio dio,
  ) async {
    final action = '${params['action'] ?? ''}'.trim();
    if (role == 'audio-search') {
      final kw = '${params['keyword'] ?? params['title'] ?? params['query'] ?? ''}'.trim();
      final page = int.tryParse('${params['page'] ?? 1}') ?? 1;
      final type = '${params['type'] ?? 'music'}'.trim();
      return MusicFreePluginRunner.search(entry, kw, dio, page: page, type: type);
    }
    if (role == 'audio-discover') {
      if (params['topListItem'] is Map) {
        return MusicFreePluginRunner.getTopListDetail(
          entry,
          Map<String, dynamic>.from(params['topListItem'] as Map),
          dio,
          page: int.tryParse('${params['page'] ?? 1}') ?? 1,
        );
      }
      return MusicFreePluginRunner.getTopLists(entry, dio);
    }
    final musicItem = params['musicItem'] is Map
        ? Map<String, dynamic>.from(params['musicItem'] as Map)
        : <String, dynamic>{
            'id': '${params['songId'] ?? params['id'] ?? ''}'.trim(),
            'title': '${params['title'] ?? params['name'] ?? ''}'.trim(),
            'artist': '${params['artist'] ?? params['singer'] ?? ''}'.trim(),
          };
    if (role == 'lyrics-provider' || action == 'lyric') {
      return MusicFreePluginRunner.getLyric(entry, musicItem, dio);
    }
    final quality = '${params['quality'] ?? 'standard'}'.trim();
    return MusicFreePluginRunner.getMediaSource(entry, musicItem, quality, dio);
  }
}
