import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../market/market_mirror_fetcher.dart';
import '../market/market_service.dart';
import 'data_bootstrap_models.dart';

/// 从用户配置的外部规则仓库动态拉取五域初始化清单（遵循零内置第三方资源原则）
class DataBootstrapManifestClient {
  DataBootstrapManifestClient._();

  static final Dio _fastDio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: const Duration(seconds: 6),
      responseType: ResponseType.plain,
    ),
  );

  static BootstrapCatalogBundle? _cachedBundle;
  static String _cachedRepoUrl = '';
  static String _cachedPlatform = '';
  static int _cachedAtMs = 0;
  static const int _cacheTtlMs = 300000;

  static String currentPlatformTag([String? override]) {
    if (override != null && override.trim().isNotEmpty) return override.trim();
    if (kIsWeb) return 'web';
    if (Platform.isWindows) return 'windows-x64';
    if (Platform.isMacOS) return 'macos-arm64';
    if (Platform.isAndroid) return 'android-arm64';
    if (Platform.isLinux) return 'linux-x64';
    return 'unknown';
  }

  /// 将规则仓库索引 URL（如 `.../rules-index.json` 或仓库根 URL）推导为 `bootstrap/` 根目录 URL
  static String deriveBootstrapRootUrl(String repoUrl) {
    final trimmed = repoUrl.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.endsWith('/bootstrap/') || trimmed.endsWith('/bootstrap')) {
      return trimmed.endsWith('/') ? trimmed : '$trimmed/';
    }
    if (trimmed.endsWith('/bootstrap/manifest.json')) {
      return trimmed.substring(0, trimmed.length - 'manifest.json'.length);
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return '';
    final segments =
        List<String>.from(uri.pathSegments.where((s) => s.isNotEmpty));
    if (segments.isNotEmpty && segments.last.endsWith('.json')) {
      segments.removeLast();
    }
    if (segments.isNotEmpty && segments.last == 'indexes') {
      segments.removeLast();
    }
    final basePath =
        segments.isEmpty ? '/bootstrap/' : '/${segments.join('/')}/bootstrap/';
    return uri
        .replace(path: basePath, queryParameters: null, fragment: null)
        .toString();
  }

  static Future<String> resolveConfiguredRepoUrl() async {
    final sub = await MarketService.instance.getSubscriptionUrl();
    if (sub != null && sub.trim().isNotEmpty) return sub.trim();
    try {
      final sources = await AppDatabase.instance.getRuleSources();
      for (final s in sources) {
        if (s.url.trim().isNotEmpty) return s.url.trim();
      }
    } catch (_) {}
    return '';
  }

  static Future<BootstrapCatalogBundle> fetchCatalog({
    String? repoUrlOverride,
    Dio? dio,
    String? platformOverride,
    bool forceRefresh = false,
  }) async {
    final repoUrl = (repoUrlOverride?.trim().isNotEmpty ?? false)
        ? repoUrlOverride!.trim()
        : await resolveConfiguredRepoUrl();
    if (repoUrl.isEmpty) {
      throw StateError('尚未配置外部规则仓库地址，请先在插件市场绑定规则源');
    }
    final platformTag = currentPlatformTag(platformOverride);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (dio == null &&
        !forceRefresh &&
        _cachedBundle != null &&
        _cachedRepoUrl == repoUrl &&
        _cachedPlatform == platformTag &&
        nowMs - _cachedAtMs < _cacheTtlMs) {
      return _cachedBundle!;
    }
    final bootstrapRoot = deriveBootstrapRootUrl(repoUrl);
    if (bootstrapRoot.isEmpty) {
      throw StateError('无法解析规则仓库初始化清单位址: $repoUrl');
    }
    final client = dio ?? _fastDio;
    final manifestJson =
        await _getJsonMap(client, '${bootstrapRoot}manifest.json');

    final sections = <BootstrapSectionMeta>[];
    if (manifestJson['sections'] is List) {
      for (final rawSec in manifestJson['sections'] as List) {
        if (rawSec is Map) {
          sections.add(
              BootstrapSectionMeta.fromJson(Map<String, dynamic>.from(rawSec)));
        }
      }
    }
    sections.sort((a, b) => a.order.compareTo(b.order));

    final subEntries = await Future.wait(sections.map((sec) async {
      if (sec.manifestPath.isEmpty) {
        return MapEntry(sec.domain, const <BootstrapCatalogItem>[]);
      }
      final subMap =
          await _getJsonMap(client, '$bootstrapRoot${sec.manifestPath}');
      final items = <BootstrapCatalogItem>[];
      if (subMap['items'] is List) {
        for (final raw in subMap['items'] as List) {
          if (raw is! Map) continue;
          final parsed = BootstrapCatalogItem.fromJson(
              sec.domain, Map<String, dynamic>.from(raw));
          if (parsed.id.isEmpty || parsed.title.isEmpty) continue;
          if (sec.domain == BootstrapDomain.runtimeEnv &&
              !parsed.matchesPlatform(platformTag)) continue;
          items.add(parsed);
        }
      }
      return MapEntry(sec.domain, items);
    }));
    final itemsByDomain = <BootstrapDomain, List<BootstrapCatalogItem>>{
      for (final e in subEntries) e.key: e.value,
    };

    final bundle = BootstrapCatalogBundle(
      repoUrl: repoUrl,
      bootstrapRootUrl: bootstrapRoot,
      title: '${manifestJson['title'] ?? '初始化数据清单'}',
      updatedAt: '${manifestJson['updatedAt'] ?? ''}',
      sections: sections,
      itemsByDomain: itemsByDomain,
    );
    if (dio == null) {
      _cachedBundle = bundle;
      _cachedRepoUrl = repoUrl;
      _cachedPlatform = platformTag;
      _cachedAtMs = DateTime.now().millisecondsSinceEpoch;
    }
    return bundle;
  }

  static Future<Map<String, dynamic>> _getJsonMap(Dio dio, String url) async {
    final candidates =
        MarketService.buildMirrorUrls(url, preferFreshOrigin: true)
            .where((candidate) =>
                Uri.tryParse(candidate)?.host.toLowerCase() !=
                'testingcf.jsdelivr.net')
            .toList();
    if (candidates.isEmpty) candidates.add(url);
    int? lastStatus;
    final parsed = await MarketMirrorFetcher.fetchJsonWithPreferredSource(
      dio,
      candidates,
      hedgeDelay: const Duration(milliseconds: 220),
      preferredTimeout: const Duration(seconds: 3),
      onStatus: (code) => lastStatus = code,
    );
    if (parsed is Map) return Map<String, dynamic>.from(parsed);
    if (lastStatus == 404) {
      throw StateError('当前规则仓库尚未包含或暂未同步初始化清单（HTTP 404），请稍后重试或检查仓库配置');
    }
    final code = lastStatus != null ? 'HTTP $lastStatus' : '网络请求超时或不可达';
    throw StateError('拉取初始化清单失败（$code）：请检查网络连接或仓库地址是否正确');
  }
}
