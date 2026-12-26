import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../database/app_database.dart';
import '../../dsl/dsl_isolate_executor.dart';
import '../../kernel/contribution_models.dart';
import '../../kernel/contribution_registry.dart';
import '../../toolkits/danmaku_source_bridge.dart';
import '../danmaku_plugin_provider.dart';
import 'danmaku_plugin_payload_normalizer.dart';
import 'hiker_danmaku_plugin_resolver.dart';

/// 已注入播放器微内核的弹幕小程序元信息（聚合自 DSL DeepApp 与海阔投影插件）
class DanmakuInjectedPluginInfo {
  final String providerId;
  final String primaryUniqueKey;
  final String displayName;
  final String description;
  final bool isHikerPlugin;
  final bool isEnabled;
  final bool isPreferred;
  final List<ContributedProviderDescriptor> descriptors;

  const DanmakuInjectedPluginInfo({
    required this.providerId,
    required this.primaryUniqueKey,
    required this.displayName,
    required this.description,
    required this.isHikerPlugin,
    required this.isEnabled,
    required this.isPreferred,
    required this.descriptors,
  });
}

/// 来自动态弹幕小程序的候选条目（支持「剧目 -> 展开分集 -> 装载弹幕」或一步直装）
class DanmakuPluginSearchCandidate {
  final String providerId;
  final String sourceLabel;
  final String title;
  final String episodeTitle;
  final String subtitle;
  final String channel;
  final String actionUrl;
  final bool expandable;
  final Map<String, dynamic> rawPayload;

  const DanmakuPluginSearchCandidate({
    required this.providerId,
    required this.sourceLabel,
    required this.title,
    this.episodeTitle = '',
    this.subtitle = '',
    this.channel = '',
    this.actionUrl = '',
    this.expandable = false,
    this.rawPayload = const {},
  });
}

/// 动态 `danmaku-provider` 协调器：统一调度 DeepApp DSL 插件与海阔投影插件（如《dm盒子》）
class DynamicDanmakuPluginCoordinator {
  DynamicDanmakuPluginCoordinator._();

  static const String _preferredVarKey = 'preferred_danmaku_provider_id';
  static String? _cachedPreferredId;
  static bool _preferredLoaded = false;
  static final Map<String, String> _appNameCache = {};

  @visibleForTesting
  static Future<dynamic> Function(
    String providerId,
    String pipeline,
    Map<String, dynamic> params,
  )? debugDeepAppInvokerOverride;

  @visibleForTesting
  static void resetForTest({bool preferredLoaded = true}) {
    _cachedPreferredId = null;
    _preferredLoaded = preferredLoaded;
    _appNameCache.clear();
    debugDeepAppInvokerOverride = null;
  }

  static Future<String?> getPreferredProviderId() async {
    if (_preferredLoaded) return _cachedPreferredId;
    _preferredLoaded = true;
    try {
      final saved =
          (await AppDatabase.instance.getVar(_preferredVarKey))?.trim();
      _cachedPreferredId = (saved != null && saved.isNotEmpty) ? saved : null;
    } catch (_) {}
    return _cachedPreferredId;
  }

  static Future<void> setPreferredProviderId(String? providerId) async {
    applyPreferredProviderSync(providerId);
    try {
      await AppDatabase.instance
          .putVar(_preferredVarKey, _cachedPreferredId ?? '');
      if (_cachedPreferredId != null) {
        await ContributionRegistry.instance.savePersistedPreferences();
      }
    } catch (_) {}
  }

  /// 同步更新首选插件内存态与注册表排序，供 UI 零阻塞即时响应
  static void applyPreferredProviderSync(String? providerId) {
    final clean = providerId?.trim();
    _cachedPreferredId = (clean != null && clean.isNotEmpty) ? clean : null;
    _preferredLoaded = true;
    if (_cachedPreferredId != null) {
      final all = ContributionRegistry.instance.providers
          .listByRole('danmaku-provider', onlyEnabled: false);
      final preferredKeys = all
          .where((p) => p.providerId == _cachedPreferredId)
          .map((p) => p.uniqueKey);
      final others = all
          .where((p) => p.providerId != _cachedPreferredId)
          .map((p) => p.uniqueKey);
      ContributionRegistry.instance.providers
          .setOrder([...preferredKeys, ...others]);
    }
  }

  static Future<void> setPluginEnabled(
      DanmakuInjectedPluginInfo plugin, bool enabled) async {
    applyPluginEnabledSync(plugin, enabled);
    try {
      await ContributionRegistry.instance.savePersistedPreferences();
    } catch (_) {}
  }

  static void applyPluginEnabledSync(
      DanmakuInjectedPluginInfo plugin, bool enabled) {
    for (final d in plugin.descriptors) {
      ContributionRegistry.instance.providers.setEnabled(d.uniqueKey, enabled);
    }
  }

  /// 基于内存缓存与微内核注册表同步构建当前已注入插件清单（用于 UI 首帧零阻塞渲染）
  static List<DanmakuInjectedPluginInfo> listInjectedProvidersSync() {
    return _buildProviderList(preferredId: _cachedPreferredId);
  }

  static Future<List<DanmakuInjectedPluginInfo>> listInjectedProviders() async {
    final preferredId = await getPreferredProviderId();
    final all = ContributionRegistry.instance.providers
        .listByRole('danmaku-provider', onlyEnabled: false);
    for (final d in all) {
      if (!d.providerId.startsWith('hiker:') &&
          !_appNameCache.containsKey(d.providerId)) {
        try {
          final pkg = await DslAppRepository.resolveAppById(d.providerId);
          if (pkg != null && pkg.name.trim().isNotEmpty) {
            _appNameCache[d.providerId] = pkg.name.trim();
          }
        } catch (_) {}
      }
    }
    final list = _buildProviderList(preferredId: preferredId);
    if (list.isNotEmpty) unawaited(DanmakuSourceBridge.projectInjectedRulePlugins(list));
    return list;
  }

  static List<DanmakuInjectedPluginInfo> _buildProviderList(
      {String? preferredId}) {
    final all = ContributionRegistry.instance.providers
        .listByRole('danmaku-provider', onlyEnabled: false);
    final grouped = <String, List<ContributedProviderDescriptor>>{};
    for (final d in all) {
      if (d.providerId.startsWith('hostsrc:danmaku_rule_') ||
          d.providerId.startsWith('hostsrc:builtin_danmaku_fallback_')) {
        continue;
      }
      grouped.putIfAbsent(d.providerId, () => []).add(d);
    }
    final out = <DanmakuInjectedPluginInfo>[];
    for (final entry in grouped.entries) {
      final list = entry.value;
      final first = list.first;
      final enabled = list.any((d) =>
          ContributionRegistry.instance.providers.isEnabled(d.uniqueKey));
      out.add(DanmakuInjectedPluginInfo(
        providerId: entry.key,
        primaryUniqueKey: first.uniqueKey,
        displayName: _resolveSyncDisplayName(entry.key, list),
        description: first.description.trim(),
        isHikerPlugin: entry.key.startsWith('hiker:'),
        isEnabled: enabled,
        isPreferred: preferredId != null && preferredId == entry.key,
        descriptors: List.unmodifiable(list),
      ));
    }
    if (preferredId != null) {
      out.sort((a, b) =>
          a.isPreferred == b.isPreferred ? 0 : (a.isPreferred ? -1 : 1));
    }
    return out;
  }

  static Future<DanmakuMatchResult?> tryAutoMatch({
    required String videoUrl,
    required String seriesTitle,
    required String episodeTitle,
    required DanmakuPathLoader loadTarget,
    Map<String, dynamic>? extra,
  }) async {
    final plugins = await listInjectedProviders();
    for (final plugin in plugins) {
      if (!plugin.isEnabled) continue;
      final d = _pickAutoDescriptor(plugin.descriptors);
      final params = <String, dynamic>{
        'action': 'fetch',
        'videoUrl': videoUrl,
        'seriesTitle': seriesTitle,
        'episodeTitle': episodeTitle,
        if (extra != null) 'extra': extra,
      };
      try {
        final raw = d.customInvoker != null
            ? await d.customInvoker!(params)
                .timeout(const Duration(seconds: 12))
            : await _invokeDeepApp(
                plugin.providerId,
                d.pipeline.isNotEmpty ? d.pipeline : 'fetchDanmaku',
                params,
              ).timeout(const Duration(seconds: 12));
        final normalized =
            await DanmakuPluginPayloadNormalizer.normalizeDanmakuPayload(
          raw,
          defaultLabel: plugin.displayName,
          loadTarget: loadTarget,
        );
        if (normalized != null && normalized.items.isNotEmpty) {
          return normalized;
        }
      } catch (e) {
        debugPrint(
            '[DynamicDanmakuCoordinator] 插件 ${plugin.displayName} 自动匹配异常: $e');
      }
    }

    // 仅在微内核尚未注册任何 hiker:* 提供方时，兜底直扫数据库存量规则（不绕过手动禁用的规则）
    if (!plugins.any((p) => p.isHikerPlugin)) {
      try {
        final rules = await AppDatabase.instance.getAllRules();
        final dmRule =
            HikerDanmakuPluginResolver.findInstalledDanmakuPlugin(rules);
        if (dmRule != null && !DanmakuSourceBridge.isRulePluginDisabled(title: dmRule.title)) {
          return await HikerDanmakuPluginResolver.resolve(
            dmRule: dmRule,
            videoUrl: videoUrl,
            seriesTitle: seriesTitle,
            episodeTitle: episodeTitle,
            loadDanmaku: loadTarget,
          );
        }
      } catch (_) {}
    }
    return null;
  }

  static Future<List<DanmakuPluginSearchCandidate>> searchCandidates({
    required String keyword,
    String? providerIdFilter,
    String? seriesTitle,
    String? episodeTitle,
    String? videoUrl,
  }) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const [];
    final plugins = await listInjectedProviders();
    final targets = plugins.where((p) {
      if (providerIdFilter != null && providerIdFilter.isNotEmpty) {
        return p.providerId == providerIdFilter;
      }
      return p.isEnabled;
    }).toList();
    if (targets.isEmpty) return const [];

    final batches = await Future.wait(
      targets.map((plugin) async {
        try {
          final d = _pickSearchDescriptor(plugin.descriptors);
          final params = {
            'action': 'search',
            'keyword': kw,
            'seriesTitle': seriesTitle ?? kw,
            'episodeTitle': episodeTitle ?? '',
            'videoUrl': videoUrl ?? '',
          };
          final raw = d.customInvoker != null
              ? await d.customInvoker!(params)
                  .timeout(const Duration(seconds: 15))
              : await _invokeDeepAppSearch(plugin, d, params)
                  .timeout(const Duration(seconds: 15));
          return DanmakuPluginPayloadNormalizer.normalizeCandidateList(
            raw,
            defaultProviderId: plugin.providerId,
            defaultLabel: plugin.displayName,
          );
        } catch (e) {
          debugPrint(
              '[DynamicDanmakuCoordinator] 插件 ${plugin.displayName} 搜索异常: $e');
          return const <DanmakuPluginSearchCandidate>[];
        }
      }),
    );
    return [for (final b in batches) ...b];
  }

  static Future<List<DanmakuPluginSearchCandidate>> expandCandidate(
    DanmakuPluginSearchCandidate candidate,
  ) async {
    final plugins = await listInjectedProviders();
    final plugin =
        plugins.where((p) => p.providerId == candidate.providerId).firstOrNull;
    if (plugin == null) return const [];
    final d = _pickSearchDescriptor(plugin.descriptors);
    final params = {
      'action': 'expand',
      'actionUrl': candidate.actionUrl,
      'url': candidate.actionUrl,
      'channel': candidate.channel,
      'title': candidate.title,
      'showTitle': candidate.title,
      'candidate': candidate.rawPayload,
    };
    try {
      final raw = d.customInvoker != null
          ? await d.customInvoker!(params).timeout(const Duration(seconds: 15))
          : await _invokeDeepAppSearch(plugin, d, params)
              .timeout(const Duration(seconds: 15));
      return DanmakuPluginPayloadNormalizer.normalizeCandidateList(
        raw,
        defaultProviderId: plugin.providerId,
        defaultLabel: candidate.sourceLabel,
      );
    } catch (e) {
      debugPrint(
          '[DynamicDanmakuCoordinator] 展开候选集失败 (${candidate.title}): $e');
      return const [];
    }
  }

  static Future<DanmakuMatchResult?> loadPluginCandidate(
    DanmakuPluginSearchCandidate candidate, {
    required DanmakuPathLoader loadTarget,
  }) async {
    final inline = await DanmakuPluginPayloadNormalizer.normalizeDanmakuPayload(
      candidate.rawPayload,
      defaultLabel: candidate.sourceLabel,
      matchedTitle: '${candidate.title} ${candidate.episodeTitle}'.trim(),
      loadTarget: loadTarget,
    );
    if (inline != null && inline.items.isNotEmpty) return inline;

    final plugins = await listInjectedProviders();
    final plugin =
        plugins.where((p) => p.providerId == candidate.providerId).firstOrNull;
    if (plugin == null) {
      if (candidate.actionUrl.isNotEmpty &&
          !candidate.actionUrl.contains('lazyRule=')) {
        return loadTarget(candidate.actionUrl, candidate.sourceLabel);
      }
      return null;
    }

    final d = _pickSearchDescriptor(plugin.descriptors);
    final params = {
      'action': 'load',
      'actionUrl': candidate.actionUrl,
      'url': candidate.actionUrl,
      'channel': candidate.channel,
      'title': candidate.title,
      'episodeTitle': candidate.episodeTitle,
      'matchedTitle': '${candidate.title} ${candidate.episodeTitle}'.trim(),
      'candidate': candidate.rawPayload,
    };
    final raw = d.customInvoker != null
        ? await d.customInvoker!(params).timeout(const Duration(seconds: 40))
        : await _invokeDeepApp(
            plugin.providerId,
            await _pickDeepAppLoadPipeline(plugin, d),
            params,
          ).timeout(const Duration(seconds: 40));

    return DanmakuPluginPayloadNormalizer.normalizeDanmakuPayload(
      raw,
      defaultLabel: candidate.sourceLabel,
      matchedTitle: '${candidate.title} ${candidate.episodeTitle}'.trim(),
      loadTarget: loadTarget,
    );
  }

  static ContributedProviderDescriptor _pickAutoDescriptor(
          List<ContributedProviderDescriptor> list) =>
      list
          .where((d) =>
              d.pipeline == 'fetchDanmaku' || d.pipeline == 'hiker:danmaku')
          .firstOrNull ??
      list.first;

  static ContributedProviderDescriptor _pickSearchDescriptor(
          List<ContributedProviderDescriptor> list) =>
      list
          .where((d) =>
              d.pipeline == 'searchDanmaku' || d.pipeline == 'hiker:danmaku')
          .firstOrNull ??
      list.first;

  static Future<dynamic> _invokeDeepAppSearch(
    DanmakuInjectedPluginInfo plugin,
    ContributedProviderDescriptor fallback,
    Map<String, dynamic> params,
  ) async {
    if (debugDeepAppInvokerOverride != null) {
      final pipe = plugin.descriptors.any((d) => d.pipeline == 'searchDanmaku')
          ? 'searchDanmaku'
          : fallback.pipeline;
      return debugDeepAppInvokerOverride!(plugin.providerId, pipe, params);
    }
    final pkg = await DslAppRepository.resolveAppById(plugin.providerId);
    if (pkg == null) return null;
    final pipe = pkg.pipelines.containsKey('searchDanmaku')
        ? 'searchDanmaku'
        : fallback.pipeline;
    if (!pkg.pipelines.containsKey(pipe)) return null;
    return (await DslIsolateExecutor().execute(
            pkg, pipe, {'params': params, 'state': const {}, 'route': params},
            bypassCache: true))
        .data;
  }

  static Future<String> _pickDeepAppLoadPipeline(
      DanmakuInjectedPluginInfo plugin, ContributedProviderDescriptor d) async {
    if (debugDeepAppInvokerOverride != null) {
      return plugin.descriptors.any((x) => x.pipeline == 'fetchDanmaku')
          ? 'fetchDanmaku'
          : d.pipeline;
    }
    final pkg = await DslAppRepository.resolveAppById(plugin.providerId);
    if (pkg != null) {
      if (pkg.pipelines.containsKey('loadDanmaku')) return 'loadDanmaku';
      if (pkg.pipelines.containsKey('fetchDanmaku')) return 'fetchDanmaku';
    }
    return d.pipeline;
  }

  static Future<dynamic> _invokeDeepApp(
      String providerId, String pipeline, Map<String, dynamic> params) async {
    if (debugDeepAppInvokerOverride != null) {
      return debugDeepAppInvokerOverride!(providerId, pipeline, params);
    }
    final pkg = await DslAppRepository.resolveAppById(providerId);
    if (pkg == null || !pkg.pipelines.containsKey(pipeline)) return null;
    return (await DslIsolateExecutor().execute(pkg, pipeline,
            {'params': params, 'state': const {}, 'route': params}))
        .data;
  }

  static String _resolveSyncDisplayName(
      String providerId, List<ContributedProviderDescriptor> list) {
    final cached = _appNameCache[providerId];
    if (cached != null && cached.isNotEmpty) return cached;
    for (final d in list) {
      final desc = d.description.trim();
      if (desc.isNotEmpty) {
        var cleaned = desc;
        final prefixRe = RegExp(r'^(?:宿主托管音源|海阔弹幕插件|扩展弹幕插件|弹幕源)[:：]\s*');
        while (prefixRe.hasMatch(cleaned)) {
          cleaned = cleaned.replaceFirst(prefixRe, '').trim();
        }
        return cleaned;
      }
    }
    return providerId.replaceFirst(RegExp(r'^hiker:'), '').trim();
  }
}
