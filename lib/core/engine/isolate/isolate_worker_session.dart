import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../browser/hiker_browser_service.dart';
import '../../database/app_database.dart';
import '../../market/rule_key_vault_service.dart';
import '../../network/hybrid_cookie_bridge.dart';
import '../../player/m3u8_cleaner_service.dart';
import '../bridge/engine_filesystem_bridge.dart';
import '../hiker_network_bridge.dart';
import '../js_engine.dart';
import 'isolate_assets_and_storage.dart';
import 'isolate_sync_rpc_bridge.dart';
typedef WorkerSpawnContext = (
  SendPort,
  HikerRule,
  HikerBundleAssets,
  String,
  RuleVaultSnapshot,
  String?,
  int,
  bool,
);
bool _isReplySessionClosed(String replyPath) =>
    !Directory(replyPath).existsSync() ||
    File(path.join(replyPath, '__cancelled__')).existsSync();
/// Worker Isolate 入口点：初始化 HikerJsEngine 并在独立 Isolate 中处理命令循环
void runHikerWorkerSession(WorkerSpawnContext context) async {
  AppDatabase.markWorkerIsolate();
  HybridCookieBridge.enableWorkerIsolateMode();
  final (output, rule, assets, replyPath, vault, filesDirectory, syncRpcPort, nativeJavaEnhanced) = context;
  if (filesDirectory != null && filesDirectory.isNotEmpty) {
    EngineFileSystemBridge.setPersistentRootDirectory(filesDirectory);
  }
  RuleKeyVaultService.instance.loadSnapshot(vault);
  final commands = ReceivePort();
  var hostId = 0;
  Object? toJsonSafePayload(Object payload) {
    if (payload is (String, String)) return [payload.$1, payload.$2];
    if (payload is (String, String?)) return [payload.$1, payload.$2];
    if (payload is (String, int)) return [payload.$1, payload.$2];
    if (payload is (String, Map<String, dynamic>)) return [payload.$1, payload.$2];
    if (payload is (String, String, Object?)) return [payload.$1, payload.$2, payload.$3];
    if (payload is (List<Map<String, dynamic>>, String?, String?, String?)) {
      return [payload.$1, payload.$2, payload.$3, payload.$4];
    }
    return payload;
  }

  Object? askHost(String operation, Object payload, Duration timeout) {
    if (_isReplySessionClosed(replyPath)) {
      throw StateError('HikerIsolateRunner session cancelled');
    }
    String? fallbackReason;
    if (syncRpcPort > 0) {
      final syncRes = IsolateSyncRpcBridge.callSync(
        port: syncRpcPort,
        token: replyPath,
        op: operation,
        payload: toJsonSafePayload(payload),
      );
      if (_isReplySessionClosed(replyPath)) {
        throw StateError('HikerIsolateRunner session cancelled');
      }
      if (syncRes.handled) return syncRes.data;
      fallbackReason = IsolateSyncRpcBridge.lastFailureReason;
      if (fallbackReason == 'SESSION_CLOSED') {
        throw StateError('HikerIsolateRunner session cancelled');
      }
      if (fallbackReason != null && fallbackReason.startsWith('OVERSIZED_FRAME')) {
        debugPrint('[HikerIsolateRunner] syncRpc 响应超限中止回退轮询: op=$operation, reason=$fallbackReason');
        return null;
      }
      if (operation == 'native_java' && nativeJavaEnhanced) return {'ok': false, 'error': 'Java RPC interrupted; not retried'};
    }
    final id = ++hostId;
    final file = File(path.join(replyPath, '$id.json'));
    output.send(('host', (id, operation, payload)));
    final watch = Stopwatch()..start();
    var waitStep = 0;
    while (watch.elapsed < timeout && !_isReplySessionClosed(replyPath)) {
      if (file.existsSync()) {
        try {
          final content = file.readAsStringSync().trim();
          if (content.isNotEmpty) {
            try {
              file.deleteSync();
            } on FileSystemException {
              // cancelled
            }
            return jsonDecode(content);
          }
        } on FileSystemException {
          // 正在写入或被系统锁占用，稍后重试
        } on FormatException {
          // 尚未完全写入完成，稍后重试
        }
      }
      final delayMs = waitStep == 0 ? 0 : (waitStep < 25 ? 1 : (waitStep < 50 ? 3 : 8));
      sleep(Duration(milliseconds: delayMs));
      waitStep++;
    }
    if (_isReplySessionClosed(replyPath)) {
      throw StateError('HikerIsolateRunner session cancelled');
    }
    final rawUrl = payload is Map ? '${payload['url'] ?? payload['rawUrl'] ?? ''}' : '';
    final hostHint = rawUrl.isNotEmpty ? (Uri.tryParse(rawUrl)?.host ?? '') : '';
    final target = hostHint.isNotEmpty ? ', host=$hostHint' : '';
    final via = fallbackReason != null ? ', fallback=$fallbackReason' : ', fallback=no_sync_rpc';
    debugPrint(
      '[HikerIsolateRunner] askHost 等待宿主响应超时: op=$operation, id=$id$target$via, 耗时: ${watch.elapsedMilliseconds}ms',
    );
    return null;
  }

  final lookedUpRules = <String, HikerRule?>{};
  final publicItemSessionCache = <String, String>{};
  final cookieSessionCache = <String, String>{};
  Set<String>? knownInstalledRuleTitles;
  int? knownRuleEpoch;
  final engine = _buildWorkerEngine(
    output: output,
    rule: rule,
    assets: assets,
    replyPath: replyPath,
    filesDirectory: filesDirectory,
    lookedUpRules: lookedUpRules,
    publicItemSessionCache: publicItemSessionCache,
    cookieSessionCache: cookieSessionCache,
    getKnownRuleTitles: () => knownInstalledRuleTitles,
    askHost: askHost,
    syncRpcPort: syncRpcPort,
  );

  engine.jsRuntime.evaluate('Object.defineProperty(globalThis, "__hikerJavaEnhanced", {value: $nativeJavaEnhanced}); null;');
  output.send(('ready', commands.sendPort));
  String publishedHtml = '';
  var publishedCookies = <String, String>{};
  try {
    await for (final message in commands) {
      final (kind, args) = message as (String, List<Object?>);
      if (kind == 'dispose') break;
      try {
        Object? result;
        switch (kind) {
          case 'init':
            publicItemSessionCache.clear();
            cookieSessionCache.clear();
            publishedCookies = _parseCookiesMap(args.length > 10 ? args[10] : null);
            HikerNetworkBridge.restoreCookies(publishedCookies);
            final rawItems = (args.length > 11 && args[11] != null) ? args[11] as List : null;
            final parsedItems = rawItems
                ?.map((m) => RuleItem.fromJson(Map<String, dynamic>.from(m as Map)))
                .toList();
            final initialConfig = (args.length > 12 && args[12] is Map)
                ? Map<String, dynamic>.from(args[12] as Map)
                : null;
            final warmReuse = args.length > 13 && args[13] == true;
            final removedKeys = (args.length > 14 && args[14] is List)
                ? (args[14] as List).map((e) => e.toString()).toList()
                : const <String>[];
            final prefetchUrl = (args.length > 15 && args[15] is bool) ? (args[15] as bool) : true;
            knownInstalledRuleTitles = (args.length > 16 && args[16] is List)
                ? (args[16] as List).map((e) => e.toString()).toSet()
                : null;
            final nextRuleEpoch = (args.length > 17 && args[17] is int) ? args[17] as int : null;
            if (nextRuleEpoch != null && knownRuleEpoch != nextRuleEpoch) {
              knownRuleEpoch = nextRuleEpoch;
              lookedUpRules.clear();
            }
            if (args.length > 18 && args[18] is List) {
              RuleKeyVaultService.instance.updateEvalPrivateKeys(
                (args[18] as List).map((e) => e.toString()).toList(),
              );
            }
            await engine.initSandbox(
              currentUrl: args.isNotEmpty && args[0] != null ? args[0].toString() : '',
              page: (args.length > 1 && args[1] is int) ? (args[1] as int) : 1,
              keyword: (args.length > 2 && args[2] != null) ? args[2].toString() : '',
              input: (args.length > 3 && args[3] != null) ? args[3].toString() : '',
              myCate: (args.length > 4 && args[4] != null) ? args[4].toString() : '',
              myIndex: (args.length > 5 && args[5] is int) ? (args[5] as int) : null,
              initialHtml: (args.length > 6 && args[6] != null) ? args[6].toString() : null,
              initialPageParams: (args.length > 7 && args[7] is Map)
                  ? Map<String, dynamic>.from(args[7] as Map)
                  : null,
              myType: (args.length > 8 && args[8] != null) ? args[8].toString() : 'home',
              initialVariables: (args.length > 9 && args[9] is Map)
                  ? (args[9] as Map).map((k, v) => MapEntry(k?.toString() ?? '', v?.toString() ?? ''))
                  : <String, String>{},
              initialItems: parsedItems,
              initialRuleConfig: initialConfig,
              warmReuse: warmReuse,
              removedVarKeys: removedKeys,
              prefetchUrl: prefetchUrl,
            );
          case 'home':
            result = await engine.executeHome();
          case 'code':
            result = await engine.executeCode(
              args.isNotEmpty && args[0] != null ? args[0].toString() : '',
              fromAction: (args.length > 1 && args[1] is bool) ? (args[1] as bool) : false,
            );
          case 'page':
            result = engine.getSubPage(args.isNotEmpty && args.first != null ? args.first.toString() : '');
          case 'pageCode':
            result = engine.getSubPageRule(args.isNotEmpty && args.first != null ? args.first.toString() : '');
          case 'lifecycle':
            engine.dispatchLifecycleEvent(args.isNotEmpty && args.first != null ? args.first.toString() : '');
            continue;
        }
        if (kind == 'init' || kind == 'home' || kind == 'code') {
          publishedCookies = _publishStateChanges(
            output: output,
            engine: engine,
            publishedCookies: publishedCookies,
            publishedHtml: publishedHtml,
          );
          publishedHtml = engine.preloadedHtml;
        }
        output.send(('done', result));
      } catch (error) {
        output.send(('error', error.toString()));
      }
    }
  } finally {
    commands.close();
    await engine.close();
    Isolate.exit();
  }
}

Map<String, String> _parseCookiesMap(Object? raw) {
  if (raw is Map) {
    return raw.map((k, v) => MapEntry(k?.toString() ?? '', v?.toString() ?? ''));
  }
  return <String, String>{};
}

Map<String, String> _publishStateChanges({
  required SendPort output,
  required HikerJsEngine engine,
  required Map<String, String> publishedCookies,
  required String publishedHtml,
}) {
  final currentCookies = HikerNetworkBridge.cookieSnapshot;
  final updatedCookies = {
    for (final cookie in currentCookies.entries)
      if (publishedCookies[cookie.key] != cookie.value) cookie.key: cookie.value,
  };
  if (updatedCookies.isNotEmpty) {
    output.send(('cookies', updatedCookies));
  }
  final html = engine.preloadedHtml;
  output.send((
    'state',
    (html == publishedHtml ? null : html, engine.detectedCaptchaUrl, engine.pageParams),
  ));
  return currentCookies;
}

HikerJsEngine _buildWorkerEngine({
  required SendPort output,
  required HikerRule rule,
  required HikerBundleAssets assets,
  required String replyPath,
  required String? filesDirectory,
  required Map<String, HikerRule?> lookedUpRules,
  required Map<String, String> publicItemSessionCache,
  required Map<String, String> cookieSessionCache,
  required Set<String>? Function() getKnownRuleTitles,
  required Object? Function(String operation, Object payload, Duration timeout) askHost,
  required int syncRpcPort,
}) {
  return HikerJsEngine(
    rule: rule,
    assets: assets,
    isCancelled: () => _isReplySessionClosed(replyPath),
    ruleFilesDirectory: filesDirectory,
    findInstalledRule: (title) => lookedUpRules.putIfAbsent(title, () {
      final known = getKnownRuleTitles();
      if (known != null && !known.contains(title)) return null;
      final response = askHost('rule', title, const Duration(seconds: 5));
      return response is Map<String, dynamic> ? HikerRule.fromMap(response) : null;
    }),
    persistVariable: (key, value) async => output.send(('variable', (key, value))),
    cacheM3u8Handler: (url, cleaned) {
      final res = askHost('m3u8_cache', (url, cleaned), const Duration(seconds: 5));
      return res?.toString() ?? M3u8CleanerService.instance.registerPlaylist(url, cleaned);
    },
    startProxyServerHandler: (proxyJs) {
      final res = askHost('start_proxy_server', (rule.title, proxyJs), const Duration(seconds: 5));
      return res?.toString() ?? '';
    },
    sharePasteHandler: (content, preferred) {
      final res = askHost('share_paste', (content, preferred), const Duration(seconds: 15));
      return res?.toString() ?? '';
    },
    rulesMetaHandler: (op, count) =>
        askHost('rules_meta', (op, count), const Duration(seconds: 5)),
    httpFetchHandler: (spec) {
      final timeoutMs = spec['timeout'] is num ? (spec['timeout'] as num).toInt() : 12000;
      final res = askHost(
        'http_fetch',
        spec,
        Duration(milliseconds: timeoutMs.clamp(2000, 35000) + 3000),
      );
      return res?.toString() ?? '';
    },
    httpFetchRawHandler: syncRpcPort > 0
        ? (spec) {
            if (_isReplySessionClosed(replyPath)) {
              throw StateError('HikerIsolateRunner session cancelled');
            }
            final res = IsolateSyncRpcBridge.callSyncBinary(
              port: syncRpcPort,
              token: replyPath,
              op: 'http_fetch_raw',
              payload: spec,
            );
            if (_isReplySessionClosed(replyPath)) {
              throw StateError('HikerIsolateRunner session cancelled');
            }
            if (!res.handled || res.data == null) return null;
            final meta = res.data!.meta;
            final hdrs = <String, String>{};
            if (meta['headers'] is Map) {
              (meta['headers'] as Map).forEach((k, v) {
                if (k != null && v != null) hdrs[k.toString()] = v.toString();
              });
            }
            return (
              statusCode: (meta['statusCode'] is num) ? (meta['statusCode'] as num).toInt() : 200,
              headers: hdrs,
              url: meta['url']?.toString() ?? (spec['url']?.toString() ?? ''),
              bytes: res.data!.bytes,
            );
          }
        : null,
    downloadFileHandler: (url, targetPath, headers) =>
        askHost('http_download_file', {'url': url, 'targetPath': targetPath, 'headers': headers}, const Duration(seconds: 30)) == true,
    batchFetchHandler: (tasks) {
      final res = askHost('batch_fetch', (tasks, rule.ua, rule.title, null), const Duration(seconds: 35));
      if (res is List) return res.map((e) => e?.toString() ?? '').toList();
      return List<String>.filled(tasks.length, '');
    },
    cookieLookupHandler: (url) {
      if (cookieSessionCache.containsKey(url)) return cookieSessionCache[url]!;
      final val = askHost('get_cookie', url, const Duration(seconds: 3))?.toString() ?? '';
      cookieSessionCache[url] = val;
      return val;
    },
    cookieSaveHandler: (url, cookie) {
      cookieSessionCache[url] = cookie;
      askHost('set_cookie', (url, cookie), const Duration(seconds: 3));
    },
    publicItemHandler: (op, key, value) {
      if (op == 'get') {
        if (publicItemSessionCache.containsKey(key)) return publicItemSessionCache[key]!;
        final val = askHost('public_item', (op, key, value), const Duration(seconds: 10))?.toString() ?? '';
        if (val.isNotEmpty) publicItemSessionCache[key] = val;
        return val;
      }
      if (op == 'set') {
        publicItemSessionCache[key] = value?.toString() ?? '';
      } else if (op == 'clear') {
        if (key.isEmpty) {
          publicItemSessionCache.clear();
        } else {
          publicItemSessionCache.remove(key);
        }
      }
      return askHost('public_item', (op, key, value), const Duration(seconds: 10))?.toString() ?? '';
    },
    onRuleConfigUpdated: (config) => output.send(('rule_config', config)),
    webProxyHandler: (op, id, config) =>
        askHost('web_proxy', (op, id, config), const Duration(seconds: 3))?.toString() ?? '',
    pythonRpcHandler: (payload) => askHost(
      'python_rpc',
      payload,
      payload['action'] == 'batch'
          ? const Duration(seconds: 25)
          : const Duration(seconds: 12),
    ),
    javaRpcHandler: (payload) => askHost('native_java', payload, const Duration(seconds: 20)),
    mediaStoreAudioHandler: (uri) {
      final res = askHost('media_store_audio', uri, const Duration(seconds: 45));
      if (res is List) {
        return res
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
      return const <Map<String, dynamic>>[];
    },
    clipboardGetHandler: () =>
        askHost('get_clipboard', '', const Duration(seconds: 3))?.toString() ?? '',
    clipboardSetHandler: (text) =>
        askHost('set_clipboard', text, const Duration(seconds: 3)),
    webViewFetch: (url, options) {
      final response = askHost(
        'webview',
        (url, options),
        HikerBrowserService.ruleWebViewTimeout(options) + const Duration(seconds: 3),
      );
      if (response is! Map) return '';
      final domain = Uri.tryParse(response['url']?.toString() ?? '')?.host;
      final cookie = response['cookie']?.toString() ?? '';
      if (domain != null && domain.isNotEmpty && cookie.isNotEmpty) {
        HikerNetworkBridge.setCookieForDomain(domain, cookie);
      }
      return response['html']?.toString() ?? '';
    },
  )
    ..onInitialResult = ((items) => output.send(('items', items)))
    ..onUiAction = ((action) => output.send(('action', action)))
    ..onRefresh = (() => output.send(('refresh', null)))
    ..onBack = ((value) => output.send(('back', value)))
    ..onPageTitleChanged = ((value) => output.send(('title', value)))
    ..onPagePicUrlChanged = ((value) => output.send(('picture', value)))
    ..onX5Action = ((action, payload) => output.send(('x5', (action, payload))))
    ..onLog = ((msg) => output.send(('log', msg)));
}
