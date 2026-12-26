import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../engine/bridge/engine_filesystem_bridge.dart';
import '../engine/drpy/drpy_local_runner.dart';
import 'dsl_resource_source_store.dart';
import 'subscription_url_classifier.dart';
import 'toolkit_models.dart';

/// 自有底座 `drpy2` / FongMi JS 源原语编排助手（`drpyLocal`）
class NeutralDrpyLocalHelper {
  NeutralDrpyLocalHelper._();

  static const int _maxJsBytes = 5 * 1024 * 1024;
  static const Duration _cacheTtl = Duration(hours: 24);

  /// 拉取并原子缓存远程 JS 源（拒存 HTML 错误页、限 5MB、24h TTL 与旧缓存回退）
  static Future<({String? code, String? filePath, String? error})> fetchAndCacheRemoteJs(
    String rawUrl, {
    Dio? dio,
    String? sandboxRootOverride,
  }) async {
    final url = rawUrl.trim();
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      return (code: null, filePath: null, error: '非有效 HTTP JS 地址');
    }
    final digest = sha256.convert(utf8.encode(url)).toString().substring(0, 12);
    final rawName = p.basename(url.split('?').first).trim();
    final safeName = rawName.toLowerCase().endsWith('.js') ? rawName : 'rule.js';
    final rootFallback = sandboxRootOverride?.trim().isNotEmpty == true
        ? sandboxRootOverride!.trim()
        : (EngineFileSystemBridge.persistentRootDirectory ?? Directory.systemTemp.path);
    final cacheFile = File(p.join(rootFallback, 'rules', 'DrpyHub', 'js', 'remote_${digest}_$safeName'));
    final hasCache = cacheFile.existsSync() && cacheFile.lengthSync() > 0;
    if (hasCache && DateTime.now().difference(cacheFile.lastModifiedSync()) < _cacheTtl) {
      return (code: await cacheFile.readAsString(), filePath: cacheFile.path, error: null);
    }
    final client = dio ?? Dio();
    try {
      final resp = await client.get<List<int>>(
        url,
        options: Options(
          responseType: ResponseType.bytes,
          headers: const {'User-Agent': SubscriptionUrlClassifier.defaultUserAgent},
          sendTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 15),
          validateStatus: (s) => s != null && s >= 200 && s < 400,
        ),
      );
      final bytes = resp.data ?? const <int>[];
      if (bytes.isEmpty) {
        return hasCache
            ? (code: await cacheFile.readAsString(), filePath: cacheFile.path, error: null)
            : (code: null, filePath: null, error: '远程 JS 脚本为空: $safeName');
      }
      if (bytes.length > _maxJsBytes) {
        return hasCache
            ? (code: await cacheFile.readAsString(), filePath: cacheFile.path, error: null)
            : (code: null, filePath: null, error: '远程 JS 脚本超过 5MB 上限: $safeName');
      }
      final text = utf8.decode(bytes, allowMalformed: true);
      if (SubscriptionUrlClassifier.looksLikeHtmlErrorPage(text)) {
        return hasCache
            ? (code: await cacheFile.readAsString(), filePath: cacheFile.path, error: null)
            : (code: null, filePath: null, error: '远程 JS 地址返回了 HTML 错误页: $safeName');
      }
      await cacheFile.parent.create(recursive: true);
      final tmp = File('${cacheFile.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      if (cacheFile.existsSync()) await cacheFile.delete();
      await tmp.rename(cacheFile.path);
      return (code: text, filePath: cacheFile.path, error: null);
    } catch (e) {
      if (hasCache) {
        return (code: await cacheFile.readAsString(), filePath: cacheFile.path, error: null);
      }
      return (code: null, filePath: null, error: '远程 JS 拉取失败 ($safeName): $e');
    } finally {
      if (dio == null) client.close(force: true);
    }
  }

  /// 若 `tvbox_js` 条目自带 `scriptCode`、本地存在源文件或为远程 HTTP `.js` 地址，则用自有底座执行
  static Future<({bool handled, dynamic data})> tryRunCatalogStage(
    ToolkitResourceEntry entry, {
    required String stage,
    required Map<String, dynamic> step,
    Dio? dio,
  }) async {
    if (entry.kind != 'tvbox_js') return (handled: false, data: null);
    var inlineCode = entry.scriptCode.trim();
    final cleanPath = entry.baseUrl.split('?').first.trim();
    var localFile = cleanPath.isNotEmpty &&
        !cleanPath.startsWith('http://') &&
        !cleanPath.startsWith('https://') &&
        File(cleanPath).existsSync();
    var effectivePath = localFile ? cleanPath : '';

    if (inlineCode.isEmpty && !localFile && (cleanPath.startsWith('http://') || cleanPath.startsWith('https://'))) {
      final fetched = await fetchAndCacheRemoteJs(entry.baseUrl, dio: dio);
      if (fetched.code != null && fetched.code!.isNotEmpty) {
        inlineCode = fetched.code!;
        effectivePath = fetched.filePath ?? '';
        localFile = effectivePath.isNotEmpty;
      } else {
        return (handled: false, data: null);
      }
    }
    if (inlineCode.isEmpty && !localFile) return (handled: false, data: null);

    final loaded = await DrpyLocalRunner.instance.loadSource(
      sourceId: entry.id,
      filePath: localFile ? effectivePath : '',
      sourceCodeOverride: inlineCode.isNotEmpty ? inlineCode : null,
      initExt: entry.ext,
    );
    if (loaded['ok'] != true) {
      return (handled: false, data: null);
    }

    final method = switch (stage) {
      'home' || 'categories' => 'home',
      'list' || 'category' => 'category',
      'search' => 'search',
      'detail' => 'detail',
      'play' => 'player',
      _ => stage,
    };
    final args = switch (method) {
      'home' => const <dynamic>[true],
      'category' => <dynamic>[
          '${step['category'] ?? step['tid'] ?? ''}',
          '${step['page'] ?? 1}',
          true,
          step['ext'] is Map ? step['ext'] : const <String, dynamic>{},
        ],
      'search' => <dynamic>['${step['keyword'] ?? ''}', false, '${step['page'] ?? 1}'],
      'detail' => <dynamic>['${step['id'] ?? step['detailUrl'] ?? ''}'],
      'player' => <dynamic>[
          '${step['flag'] ?? ''}',
          '${step['id'] ?? step['playUrl'] ?? ''}',
          const <dynamic>[],
        ],
      _ => const <dynamic>[],
    };
    final res = await DrpyLocalRunner.instance.callMethod(
      sourceId: entry.id,
      method: method,
      args: args,
    );
    if (res['ok'] != true) return (handled: false, data: null);
    return (handled: true, data: res['data']);
  }

  static Future<dynamic> execute(Map<String, dynamic> step) async {
    final action = '${step['action'] ?? 'call'}'.trim();
    final sourceId = '${step['sourceId'] ?? ''}'.trim();
    var filePath = '${step['filePath'] ?? step['path'] ?? step['baseUrl'] ?? ''}'.trim();
    if (filePath.isEmpty && sourceId.isNotEmpty) {
      filePath = (await DslResourceSourceStore.findById(sourceId))?.baseUrl ?? '';
    }
    final effId = sourceId.isNotEmpty ? sourceId : 'drpy_${filePath.hashCode}';

    switch (action) {
      case 'checkSupport':
        return {
          'supported': DrpyLocalRunner.instance.isSupportedPlatform,
          'platform': kIsWeb ? 'web' : defaultTargetPlatform.name,
          'engine': defaultTargetPlatform == TargetPlatform.iOS ? 'JavaScriptCore' : 'QuickJS',
        };
      case 'load':
        return DrpyLocalRunner.instance.loadSource(
          sourceId: effId,
          filePath: filePath,
          sourceCodeOverride: step['code']?.toString(),
          initExt: step['ext'] ?? '',
          timeoutMs: int.tryParse('${step['timeoutMs'] ?? 15000}') ?? 15000,
        );
      case 'unload':
        await DrpyLocalRunner.instance.unloadSource(effId);
        return const {'ok': true};
      case 'dispose':
        await DrpyLocalRunner.instance.dispose();
        return const {'disposed': true};
      case 'call':
      default:
        final args = step['args'] is List ? step['args'] as List : const <dynamic>[];
        return DrpyLocalRunner.instance.callMethod(
          sourceId: effId,
          method: '${step['method'] ?? 'home'}'.trim(),
          args: args,
          normalize: step['normalize'] != false,
          timeoutMs: int.tryParse('${step['timeoutMs'] ?? 20000}') ?? 20000,
        );
    }
  }
}
