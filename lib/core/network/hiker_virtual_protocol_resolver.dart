import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import '../../domain/models/hiker_rule_export_serializer.dart';
import '../../domain/models/rule.dart';
import '../database/app_database.dart';
import '../engine/bridge/engine_filesystem_bridge.dart';
import '../engine/vfs/hiker_vfs.dart';

typedef HikerDataListProvider = Future<List<Map<String, dynamic>>> Function();

/// 海阔视界端侧轻量内置虚拟协议解析器 (HikerVirtualProtocolResolver)
///
/// 统一解析 `hiker://`、`rule://` 与 `file://` 虚拟协议族，避免落入 curl/网络请求：
/// 1. `hiker://empty`：0ms 空响应；
/// 2. `hiker://home` / `hiker://home@<rule>` / `rule://<rule>`：标准化规则清单与详情反射；
/// 3. `hiker://history` / `hiker://collection` / `hiker://download` / `hiker://bookmark`：本地足迹/收藏/下载数据只读导出（支持 `?rule=` 过滤）；
/// 4. `hiker://assets/*`：内置公共工具脚本资产（严禁预置三方业务/管理脚本以遵守零内置代码红线）；
/// 5. `hiker://files/*`：沙箱文件与 SQLite 镜像直读。
class HikerVirtualProtocolResolver {
  HikerVirtualProtocolResolver._();

  static const String _cryptoJavaStub = '/* builtin crypto-java stub */';

  static final Map<String, String> _builtinAssets = {
    'beautify.js': 'window.js_beautify = function(s){return String(s);};',
    'crypto-java.js': _cryptoJavaStub,
    'md5.js': '/* builtin md5 stub */',
  };

  static String? _cachedBeautifyJs;
  static String? _cachedCryptoJavaJs;

  static const String _cryptoJavaQuickJsHook =
      '\nif (typeof globalThis !== "undefined" && typeof globalThis.__attachCryptoJavaRhinoProxy === "function" && typeof \$ !== "undefined" && \$ && \$.exports) { globalThis.__attachCryptoJavaRhinoProxy(\$.exports); }';

  static String _withCryptoJavaMode(String raw, {required bool forRhino}) =>
      forRhino ? raw : '$raw$_cryptoJavaQuickJsHook';

  /// 同步读取内存或磁盘中的 `assets/shims/crypto-java.js`（单一事实源，未就绪时返回 null）
  static String? resolveCryptoJavaSyncIfCachedOrDisk({bool forRhino = false}) {
    if (_cachedCryptoJavaJs != null && _cachedCryptoJavaJs!.isNotEmpty) {
      return _withCryptoJavaMode(_cachedCryptoJavaJs!, forRhino: forRhino);
    }
    for (final candidate in const [
      'assets/shims/crypto-java.js',
      'deepcloud-client/assets/shims/crypto-java.js',
    ]) {
      try {
        final f = File(candidate);
        if (f.existsSync()) {
          _cachedCryptoJavaJs = f.readAsStringSync();
          return _withCryptoJavaMode(_cachedCryptoJavaJs!, forRhino: forRhino);
        }
      } catch (_) {}
    }
    return null;
  }

  /// 由资源加载方（根 Isolate / 沙箱初始化）注入真实 crypto-java.js 源码，
  /// 使隔离 Worker 内 `$.require('hiker://assets/crypto-java.js')` 的同步通道可用。
  static void registerCryptoJavaSource(String source) {
    if (source.trim().isEmpty) return;
    _cachedCryptoJavaJs = source;
  }

  static Future<String> _resolveCryptoJavaAsync({required bool forRhino}) async {
    final cachedOrDisk = resolveCryptoJavaSyncIfCachedOrDisk(forRhino: forRhino);
    if (cachedOrDisk != null) return cachedOrDisk;
    try {
      final bundled = await rootBundle.loadString('assets/shims/crypto-java.js');
      if (bundled.isNotEmpty) {
        _cachedCryptoJavaJs = bundled;
        return _withCryptoJavaMode(bundled, forRhino: forRhino);
      }
    } catch (_) {}
    return _builtinAssets['crypto-java.js']!;
  }

  static String _withBeautifyExports(String raw) =>
      '$raw\nif (typeof \$ !== "undefined" && \$ && (window.js_beautify || global.js_beautify)) { \$.exports = window.js_beautify || global.js_beautify; }';

  /// 同步读取内存或磁盘中的 `beautify.js`（未就绪时返回 null，交由根 Isolate 异步加载 rootBundle）
  static String? resolveBeautifySyncIfCachedOrDisk() {
    if (_cachedBeautifyJs != null && _cachedBeautifyJs!.isNotEmpty) {
      return _cachedBeautifyJs;
    }
    for (final candidate in const [
      'assets/shims/beautify.js',
      'deepcloud-client/assets/shims/beautify.js',
    ]) {
      try {
        final f = File(candidate);
        if (f.existsSync()) {
          _cachedBeautifyJs = _withBeautifyExports(f.readAsStringSync());
          return _cachedBeautifyJs;
        }
      } catch (_) {}
    }
    return null;
  }

  /// 同步查询内置静态工具脚本或测试注册资产
  static String? resolveBuiltinAssetSync(String assetName, {bool fallbackToStub = false}) {
    final clean = assetName.trim();
    if (clean == 'home.js' || clean == 'localmanager.txt') return '';
    if (clean == 'crypto-java.js' || clean == 'crypto-java') {
      return resolveCryptoJavaSyncIfCachedOrDisk() ??
          (fallbackToStub ? _builtinAssets['crypto-java.js'] : null);
    }
    if (clean == 'beautify.js' || clean == 'beautify') {
      return resolveBeautifySyncIfCachedOrDisk() ??
          (fallbackToStub ? _builtinAssets['beautify.js'] : null);
    }
    return _builtinAssets[clean] ?? _builtinAssets['$clean.js'];
  }

  static Future<String> _resolveAssetAsync(
    String assetName, {
    bool forRhino = false,
  }) async {
    final clean = assetName.trim();
    if (clean.isEmpty || clean == 'home.js' || clean == 'localmanager.txt') {
      return '';
    }
    if (clean == 'crypto-java.js' || clean == 'crypto-java') {
      return _resolveCryptoJavaAsync(forRhino: forRhino);
    }
    if (clean == 'beautify.js' || clean == 'beautify') {
      final cachedOrDisk = resolveBeautifySyncIfCachedOrDisk();
      if (cachedOrDisk != null) return cachedOrDisk;
      try {
        final bundled = await rootBundle.loadString('assets/shims/beautify.js');
        if (bundled.isNotEmpty) {
          _cachedBeautifyJs = _withBeautifyExports(bundled);
          return _cachedBeautifyJs!;
        }
      } catch (_) {}
      return _builtinAssets['beautify.js']!;
    }
    if (clean.startsWith('translate/')) {
      final localFile = EngineFileSystemBridge.resolveHikerFile(clean);
      if (localFile != null && localFile.existsSync()) {
        try {
          return localFile.readAsStringSync();
        } catch (_) {}
      }
      for (final assetPath in ['assets/$clean', 'assets/shims/$clean']) {
        try {
          final loaded = await rootBundle.loadString(assetPath);
          if (loaded.isNotEmpty) return loaded;
        } catch (_) {}
      }
      return '';
    }
    return _builtinAssets[clean] ?? _builtinAssets['$clean.js'] ?? '';
  }

  @visibleForTesting
  static Future<List<HikerRule>> Function()? rulesProviderOverride;
  @visibleForTesting
  static Future<HikerRule?> Function(String title)? ruleByTitleProviderOverride;
  @visibleForTesting
  static HikerDataListProvider? historyProviderOverride;
  @visibleForTesting
  static HikerDataListProvider? favoritesProviderOverride;
  @visibleForTesting
  static HikerDataListProvider? downloadsProviderOverride;
  @visibleForTesting
  static HikerDataListProvider? bookmarksProviderOverride;

  /// 重置测试注入数据源
  @visibleForTesting
  static void resetTestOverrides() {
    rulesProviderOverride = null;
    ruleByTitleProviderOverride = null;
    historyProviderOverride = null;
    favoritesProviderOverride = null;
    downloadsProviderOverride = null;
    bookmarksProviderOverride = null;
  }

  /// 注册动态内置资产（可供插件或扩展注入）
  static void registerAsset(String name, String content) {
    _builtinAssets[name.trim()] = content;
  }

  /// 检查目标 URL 是否属于海阔虚拟协议族
  static bool isVirtualProtocol(String url) {
    final trimmed = url.trim();
    return trimmed.startsWith('hiker://') ||
        trimmed.startsWith('rule://') ||
        trimmed.startsWith('file://');
  }

  static bool _matchesRoute(String trimmed, String prefix) =>
      trimmed == prefix ||
      trimmed.startsWith('$prefix?') ||
      trimmed.startsWith('$prefix#') ||
      trimmed.startsWith('$prefix/');

  static String? _extractRuleQueryParam(String trimmed) {
    final qIdx = trimmed.indexOf('?');
    if (qIdx == -1) return null;
    final queryPart = trimmed.substring(qIdx + 1).split('#')[0];
    for (final pair in queryPart.split('&')) {
      final eqIdx = pair.indexOf('=');
      if (eqIdx <= 0) continue;
      final key = pair.substring(0, eqIdx).trim();
      if (key == 'rule' || key == 'ruleTitle') {
        try {
          final decoded = Uri.decodeComponent(pair.substring(eqIdx + 1)).trim();
          return decoded.isEmpty ? null : decoded;
        } catch (_) {
          final raw = pair.substring(eqIdx + 1).trim();
          return raw.isEmpty ? null : raw;
        }
      }
    }
    return null;
  }

  static List<Map<String, dynamic>> _filterByRule(
    List<Map<String, dynamic>> rows,
    String? filterRule,
  ) {
    if (filterRule == null || filterRule.isEmpty) return rows;
    return rows.where((row) {
      final rt = (row['rule_title'] ?? row['ruleTitle'] ?? '').toString().trim();
      if (rt == filterRule) return true;
      final url = (row['url'] ?? row['detail_url'] ?? '').toString();
      return url.contains('@rule=$filterRule');
    }).toList();
  }

  static Map<String, dynamic> _normalizeHistoryRow(Map<String, dynamic> row) {
    final ruleTitle = (row['rule_title'] ?? row['ruleTitle'] ?? '').toString();
    final seriesTitle = (row['series_title'] ?? row['title'] ?? '').toString();
    final episodeTitle = (row['episode_title'] ?? '').toString();
    final detailUrl = (row['detail_url'] ?? row['url'] ?? '').toString();
    final videoUrl = (row['video_url'] ?? '').toString();
    final picUrl = (row['pic_url'] ?? row['picUrl'] ?? '').toString();
    final mediaType = (row['media_type'] ?? row['type'] ?? '').toString();
    final title = seriesTitle.isNotEmpty
        ? seriesTitle
        : (episodeTitle.isNotEmpty ? episodeTitle : detailUrl);
    final resolvedUrl = detailUrl.isNotEmpty
        ? (ruleTitle.isNotEmpty && !detailUrl.contains('@')
            ? '$detailUrl@$ruleTitle'
            : detailUrl)
        : videoUrl;
    return {
      ...row,
      'title': title,
      'url': resolvedUrl,
      'ruleBaseUrl': detailUrl.isNotEmpty ? detailUrl : videoUrl,
      'picUrl': picUrl,
      'type': mediaType.isNotEmpty ? mediaType : '二级列表',
      'time': row['update_time'] ?? row['create_time'] ?? 0,
      'lastClick': episodeTitle,
    };
  }

  static Map<String, dynamic> _normalizeFavoriteRow(Map<String, dynamic> row) {
    final ruleTitle = (row['rule_title'] ?? row['ruleTitle'] ?? '').toString();
    final title = (row['title'] ?? row['mTitle'] ?? row['series_title'] ?? '').toString();
    final detailUrl = (row['detail_url'] ?? row['url'] ?? '').toString();
    final picUrl = (row['pic_url'] ?? row['picUrl'] ?? '').toString();
    final paramsJson = (row['params'] is String)
        ? row['params'] as String
        : jsonEncode({
            'title': ruleTitle,
            'url': detailUrl,
            'find_rule': '',
            'params': row['extra_json'] ?? '{}',
          });
    return {
      ...row,
      'title': title,
      'mTitle': title,
      'mITitle': (row['mITitle'] ?? ruleTitle).toString(),
      'url': detailUrl,
      'picUrl': picUrl,
      'group': (row['group'] ?? '').toString(),
      'lastClick': (row['lastClick'] ?? '').toString(),
      'params': paramsJson,
      'extraData': (row['extraData'] ?? row['extra_json'] ?? '{}').toString(),
    };
  }

  static Map<String, dynamic> _normalizeDownloadRow(Map<String, dynamic> row) {
    return {
      ...row,
      'title': (row['title'] ?? row['series_title'] ?? row['episode_title'] ?? '').toString(),
      'url': (row['video_url'] ?? row['url'] ?? '').toString(),
      'localPath': (row['local_path'] ?? row['localPath'] ?? '').toString(),
    };
  }

  /// 供 HTTP 执行器直接调用，返回正文或标准响应信封（未命中协议返回 null）
  static Future<String?> resolveForFetch(
    String rawUrl, {
    String? ruleTitle,
    bool withHeaders = false,
    bool withStatusCode = false,
    bool onlyHeaders = false,
    bool forRhino = false,
  }) async {
    if (!isVirtualProtocol(rawUrl)) return null;
    final res = await resolve(rawUrl, ruleTitle: ruleTitle, forRhino: forRhino);
    if (!res.handled) return null;
    if (withHeaders || withStatusCode || onlyHeaders) {
      return jsonEncode({
        'statusCode': res.statusCode,
        'code': res.statusCode,
        'headers': <String, String>{'content-type': 'application/json; charset=utf-8'},
        'body': onlyHeaders ? '' : res.body,
        'url': rawUrl,
      });
    }
    return res.body;
  }

  /// 纯本地解析虚拟协议请求，返回数据载荷与状态码
  static Future<({bool handled, String body, int statusCode})> resolve(
    String url, {
    String? ruleTitle,
    bool forRhino = false,
  }) async {
    final trimmed = url.trim();
    if (!isVirtualProtocol(trimmed)) {
      return (handled: false, body: '', statusCode: 404);
    }

    // 1. hiker://empty (空操作占位协议)
    if (_matchesRoute(trimmed, 'hiker://empty')) {
      return (handled: true, body: '', statusCode: 200);
    }

    // 2. hiker://home & hiker://home@<title> / rule://<title>
    if (trimmed == 'hiker://home' || trimmed.startsWith('hiker://home?') || trimmed.startsWith('hiker://home#')) {
      final rules = rulesProviderOverride != null
          ? await rulesProviderOverride!()
          : await AppDatabase.instance.getAllRules();
      final list = rules.map(HikerRuleExportSerializer.sanitize).toList();
      return (handled: true, body: jsonEncode(list), statusCode: 200);
    }
    if (trimmed.startsWith('hiker://home@') || trimmed.startsWith('rule://')) {
      final prefixLen = trimmed.startsWith('rule://') ? 7 : 13;
      final rawName = trimmed.substring(prefixLen).split('?')[0].split('#')[0];
      final name = Uri.decodeComponent(rawName).trim();
      if (name.isEmpty) return (handled: true, body: '', statusCode: 404);
      final rule = ruleByTitleProviderOverride != null
          ? await ruleByTitleProviderOverride!(name)
          : await AppDatabase.instance.getRuleByTitle(name);
      if (rule == null) {
        return (handled: true, body: '', statusCode: 404);
      }
      return (handled: true, body: HikerRuleExportSerializer.encode(rule), statusCode: 200);
    }

    // 3. hiker://history / hiker://collection / hiker://download / hiker://bookmark
    if (_matchesRoute(trimmed, 'hiker://history')) {
      final filterRule = _extractRuleQueryParam(trimmed);
      final rows = historyProviderOverride != null
          ? await historyProviderOverride!()
          : await AppDatabase.instance.getHistoryList(limit: 500);
      final mapped = _filterByRule(rows, filterRule).map(_normalizeHistoryRow).toList();
      return (handled: true, body: jsonEncode(mapped), statusCode: 200);
    }
    if (_matchesRoute(trimmed, 'hiker://collection')) {
      final filterRule = _extractRuleQueryParam(trimmed);
      final rows = favoritesProviderOverride != null
          ? await favoritesProviderOverride!()
          : await AppDatabase.instance.getAllFavorites();
      final mapped = _filterByRule(rows, filterRule).map(_normalizeFavoriteRow).toList();
      return (handled: true, body: jsonEncode(mapped), statusCode: 200);
    }
    if (_matchesRoute(trimmed, 'hiker://download')) {
      final filterRule = _extractRuleQueryParam(trimmed);
      final rows = downloadsProviderOverride != null
          ? await downloadsProviderOverride!()
          : await AppDatabase.instance.getAllDownloads();
      final mapped = _filterByRule(rows, filterRule).map(_normalizeDownloadRow).toList();
      return (handled: true, body: jsonEncode(mapped), statusCode: 200);
    }
    if (_matchesRoute(trimmed, 'hiker://bookmark')) {
      final rows = bookmarksProviderOverride != null
          ? await bookmarksProviderOverride!()
          : const <Map<String, dynamic>>[];
      return (handled: true, body: jsonEncode(rows), statusCode: 200);
    }

    // 4. hiker://assets/* (严禁预置 home.js / localmanager.txt 等三方业务脚本)
    if (trimmed.startsWith('hiker://assets/')) {
      final assetName = trimmed.substring(15).split('?')[0].split('#')[0];
      final content = await _resolveAssetAsync(assetName, forRhino: forRhino);
      return (handled: true, body: content, statusCode: 200);
    }

    // 5. hiker://files/*
    if (trimmed.startsWith('hiker://files/')) {
      final filePath = trimmed.substring(14).split('?')[0].split('#')[0];
      final title = ruleTitle?.trim();
      if (title != null && title.isNotEmpty) {
        final scoped = await AppDatabase.instance.getVar('$title@$filePath');
        if (scoped != null && scoped.isNotEmpty) {
          return (handled: true, body: scoped, statusCode: 200);
        }
      }
      final globalVar = await AppDatabase.instance.getVar(filePath);
      if (globalVar != null && globalVar.isNotEmpty) {
        return (handled: true, body: globalVar, statusCode: 200);
      }
      final direct = HikerVfs.resolveReadableFile(filePath);
      if (direct != null && direct.existsSync()) {
        try {
          return (handled: true, body: direct.readAsStringSync(), statusCode: 200);
        } catch (_) {}
      }
      final scopedFile = HikerVfs.resolveReadableFile('rules/$filePath');
      if (scopedFile != null && scopedFile.existsSync()) {
        try {
          return (handled: true, body: scopedFile.readAsStringSync(), statusCode: 200);
        } catch (_) {}
      }
      return (handled: true, body: '', statusCode: 200);
    }

    return (handled: false, body: '', statusCode: 404);
  }
}
