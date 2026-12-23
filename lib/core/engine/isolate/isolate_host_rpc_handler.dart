import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import '../../../domain/models/rule.dart';
import '../../browser/hiker_browser_service.dart';
import '../../database/app_database.dart';
import '../../database/rule_dao.dart';
import '../../market/rule_share_service.dart';
import '../../network/http_body_coercer.dart';
import '../../network/http_file_downloader.dart';
import '../../network/hybrid_cookie_bridge.dart';
import '../../player/hiker_web_proxy_service.dart';
import '../../player/local_media_proxy_service.dart';
import '../../player/m3u8_cleaner_service.dart';
import '../../player/streaming/rule_dynamic_proxy_registry.dart';
import '../bridge/engine_system_bridge.dart';
import '../bridge/native_java_host.dart';
import '../hiker_http_executor.dart';
import '../python/hiker_python_runner.dart';
import 'isolate_assets_and_storage.dart';
import 'isolate_binary_rpc_codec.dart';
import 'isolate_sync_rpc_bridge.dart';
typedef IsolateWebViewFetcher = Future<String> Function(
  String url,
  Map<String, dynamic> options,
);
/// 宿主 Isolate RPC 请求处理器（处理 WebView 抓取、HTTP、Cookie、Proxy 等宿主能力）
class IsolateHostRpcHandler {
  IsolateHostRpcHandler._();
  static const MethodChannel _mediaStoreChannel =
      MethodChannel('deepcloud/media_store');
  static const int _missingRuleCacheTtlMs = 5000;
  static final Map<String, Future<HikerRule?>> _inFlightRuleLookups = {};
  static final Map<String, ({int epoch, int expiryMs})> _missingRuleCache = {};

  @visibleForTesting
  static void clearRuleLookupCache() {
    _inFlightRuleLookups.clear();
    _missingRuleCache.clear();
  }

  static Future<Map<String, dynamic>?> _lookupRuleMap(String title) async {
    final cached = AppDatabase.getCachedRuleByTitle(title);
    if (cached != null) {
      _missingRuleCache.remove(title);
      return cached.toMap();
    }
    final epoch = RuleDao.ruleCacheEpoch;
    final now = DateTime.now().millisecondsSinceEpoch;
    final miss = _missingRuleCache[title];
    if (miss != null && miss.epoch == epoch && now < miss.expiryMs) {
      return null;
    }
    _missingRuleCache.remove(title);
    var future = _inFlightRuleLookups[title];
    if (future == null) {
      future = AppDatabase.instance.getRuleByTitle(title);
      _inFlightRuleLookups[title] = future;
      unawaited(future.whenComplete(() {
        if (identical(_inFlightRuleLookups[title], future)) {
          _inFlightRuleLookups.remove(title);
        }
      }));
    }
    final found = await future;
    if (found == null) {
      _missingRuleCache[title] = (
        epoch: epoch,
        expiryMs: DateTime.now().millisecondsSinceEpoch + _missingRuleCacheTtlMs,
      );
      return null;
    }
    _missingRuleCache.remove(title);
    return found.toMap();
  }

  static Future<int> registerSyncSession({
    required String token,
    required HikerRule rule,
    required IsolateWebViewFetcher? webViewFetcher,
    required Future<void> cancelled,
    required bool Function() isDisposed,
    required void Function() onWebViewRequest,
    required void Function() onWebViewFailure,
    required void Function(Future<void> write) trackWrite,
    String? filesDirectory,
    bool ephemeralStorage = false, bool javaEnhanced = false,
  }) =>
      IsolateSyncRpcBridge.registerSession(token, (op, payload) async {
        try {
          return await _dispatchOperation(
            kind: op,
            payload: payload ?? '',
            rule: rule,
            webViewFetcher: webViewFetcher,
            cancelled: cancelled,
            onWebViewRequest: onWebViewRequest,
            onWebViewFailure: onWebViewFailure,
            trackWrite: trackWrite,
            filesDirectory: filesDirectory,
            javaSession: token,
            ephemeralStorage: ephemeralStorage, javaEnhanced: javaEnhanced,
          );
        } catch (error) {
          if (op == 'webview') onWebViewFailure();
          debugPrint('[HikerIsolateRunner] syncRpc($op): $error');
          return null;
        }
      });

  static void unregisterSyncSession(String? token) {
    unawaited(NativeJavaHost.close(token));
    IsolateSyncRpcBridge.unregisterSession(token);
  }

  static Future<void> handle({
    required (int, String, Object) request,
    required HikerRule rule,
    required IsolateWebViewFetcher? webViewFetcher,
    required Future<void> cancelled,
    required Directory? Function() getRepliesDir,
    required bool Function() isDisposed,
    required void Function() onWebViewRequest,
    required void Function() onWebViewFailure,
    required void Function(Future<void> write) trackWrite,
    String? filesDirectory,
    bool ephemeralStorage = false, bool javaEnhanced = false,
  }) async {
    final (id, kind, payload) = request;
    Object? response;
    try {
      response = await _dispatchOperation(
        kind: kind,
        payload: payload,
        rule: rule,
        webViewFetcher: webViewFetcher,
        cancelled: cancelled,
        onWebViewRequest: onWebViewRequest,
        onWebViewFailure: onWebViewFailure,
        trackWrite: trackWrite,
        filesDirectory: filesDirectory,
        javaSession: getRepliesDir()?.path,
        ephemeralStorage: ephemeralStorage, javaEnhanced: javaEnhanced,
      );
    } catch (error) {
      if (kind == 'webview') onWebViewFailure();
      debugPrint('[HikerIsolateRunner] $kind: $error');
    }

    final directory = getRepliesDir();
    if (isDisposed() || directory == null) return;
    await _writeReplyAtomically(directory, id, response);
  }

  static Future<Object?> _dispatchOperation({
    String? javaSession,
    required String kind,
    required Object payload,
    required HikerRule rule,
    required IsolateWebViewFetcher? webViewFetcher,
    required Future<void> cancelled,
    required void Function() onWebViewRequest,
    required void Function() onWebViewFailure,
    required void Function(Future<void> write) trackWrite,
    String? filesDirectory,
    bool ephemeralStorage = false, bool javaEnhanced = false,
  }) async {
    switch (kind) {
      case 'native_java':
        return NativeJavaHost.invoke(Map<String, dynamic>.from(payload as Map),
            session: javaSession ?? '', filesDirectory: filesDirectory, enhanced: javaEnhanced);
      case 'rule':
        return _lookupRuleMap(payload as String);

      case 'webview':
        onWebViewRequest();
        final String url;
        final Map<String, dynamic> options;
        if (payload is (String, Map<String, dynamic>)) {
          (url, options) = payload;
        } else {
          final pair = payload as List;
          url = pair[0]?.toString() ?? '';
          options = pair[1] is Map ? Map<String, dynamic>.from(pair[1] as Map) : const {};
        }
        final content = webViewFetcher != null
            ? (html: await webViewFetcher(url, options), url: '', cookie: '')
            : await HikerBrowserService.instance.fetchCodeByWebView(
                url,
                options,
                cancelled: cancelled,
                fallbackUa: rule.ua,
              );
        if (content.html.isEmpty) onWebViewFailure();
        return {
          'html': content.html,
          'url': content.url,
          'cookie': content.cookie,
        };

      case 'm3u8_cache':
        final String url;
        final String cleaned;
        if (payload is (String, String)) {
          (url, cleaned) = payload;
        } else {
          final pair = payload as List;
          url = pair[0]?.toString() ?? '';
          cleaned = pair[1]?.toString() ?? '';
        }
        if (!LocalMediaProxyService.instance.isRunning) {
          try {
            await LocalMediaProxyService.instance.start();
          } catch (_) {}
        }
        return M3u8CleanerService.instance.registerPlaylist(url, cleaned);

      case 'start_proxy_server':
        final (String pTitle, String pJs) = payload is (String, String) ? payload : ('', payload.toString());
        if (!LocalMediaProxyService.instance.isRunning) { try { await LocalMediaProxyService.instance.start(); } catch (_) {} }
        final pPort = LocalMediaProxyService.instance.port;
        if (pJs.trim().isEmpty) return RuleDynamicProxyRegistry.buildUrl(port: pPort, token: '');
        final pRuleMap = pTitle.isNotEmpty ? await _lookupRuleMap(pTitle) : null;
        final pToken = RuleDynamicProxyRegistry.instance.register(pJs, ruleTitle: pTitle, rule: pRuleMap != null ? HikerRule.fromMap(pRuleMap) : null);
        return RuleDynamicProxyRegistry.buildUrl(port: pPort, token: pToken);

      case 'share_paste':
        final String content;
        final String? preferred;
        if (payload is (String, String?)) {
          (content, preferred) = payload;
        } else {
          final pair = payload as List;
          content = pair[0]?.toString() ?? '';
          preferred = pair[1]?.toString();
        }
        return RuleShareService.instance
            .uploadTextPaste(content, preferred: preferred);

      case 'http_fetch':
        final spec = Map<String, dynamic>.from(payload as Map);
        return HikerHttpExecutor.instance.executeFetch(
          rawUrl: spec['url']?.toString() ?? spec['rawUrl']?.toString() ?? '',
          method: spec['method']?.toString(),
          headers: spec['headers'] is Map
              ? Map<String, dynamic>.from(spec['headers'] as Map)
              : null,
          body: HttpBodyCoercer.coerce(spec['body'], bodyBase64: spec['bodyBase64']?.toString()) ?? spec['body'],
          timeoutMs: spec['timeout'] is num
              ? (spec['timeout'] as num).toInt()
              : (spec['timeoutMs'] is num
                  ? (spec['timeoutMs'] as num).toInt()
                  : null),
          withHeaders: spec['withHeaders'] == true,
          withStatusCode: spec['withStatusCode'] == true,
          onlyHeaders: spec['onlyHeaders'] == true,
          redirect:
              spec['redirect'] != false && spec['followRedirects'] != false,
          toHex: spec['toHex'] == true,
          toBase64: spec['toBase64'] == true,
          http2: spec['http2'] == true,
          protocols: spec['protocols'] is List
              ? (spec['protocols'] as List).map((e) => e.toString()).toList()
              : null,
          fallbackUa: spec['fallbackUa']?.toString(),
          ruleTitle: spec['ruleTitle']?.toString(),
          preloadedCookie: spec['preloadedCookie']?.toString(),
        );

      case 'http_fetch_raw':
        final spec = Map<String, dynamic>.from(payload as Map);
        final res = await HikerHttpExecutor.instance.executeFetchRaw(
          rawUrl: spec['url']?.toString() ?? spec['rawUrl']?.toString() ?? '',
          method: spec['method']?.toString(),
          headers: spec['headers'] is Map
              ? Map<String, dynamic>.from(spec['headers'] as Map)
              : null,
          body: HttpBodyCoercer.coerce(spec['body'], bodyBase64: spec['bodyBase64']?.toString()) ?? spec['body'],
          timeoutMs: spec['timeout'] is num
              ? (spec['timeout'] as num).toInt()
              : (spec['timeoutMs'] is num
                  ? (spec['timeoutMs'] as num).toInt()
                  : null),
          onlyHeaders: spec['onlyHeaders'] == true,
          redirect:
              spec['redirect'] != false && spec['followRedirects'] != false,
          http2: spec['http2'] == true,
          protocols: spec['protocols'] is List
              ? (spec['protocols'] as List).map((e) => e.toString()).toList()
              : null,
          fallbackUa: spec['fallbackUa']?.toString(),
          ruleTitle: spec['ruleTitle']?.toString(),
          preloadedCookie: spec['preloadedCookie']?.toString(),
        );
        return IsolateBinaryPayload(
          meta: {
            'statusCode': res.statusCode,
            'code': res.statusCode,
            'headers': res.headers,
            'url': res.url,
          },
          bytes: res.bytes,
        );

      case 'http_download_file':
        final spec = Map<String, dynamic>.from(payload as Map);
        final headers = <String, String>{};
        if (spec['headers'] is Map) {
          (spec['headers'] as Map).forEach((k, v) {
            if (k != null && v != null) headers[k.toString()] = v.toString();
          });
        }
        return HttpFileDownloader.downloadToFile(
          url: spec['url']?.toString() ?? '',
          targetPath: spec['targetPath']?.toString() ?? '',
          headers: headers,
        );

      case 'batch_fetch':
        final List<Map<String, dynamic>> tasks;
        final String? ua;
        final String? title;
        final String? cookie;
        if (payload is (List<Map<String, dynamic>>, String?, String?, String?)) {
          (tasks, ua, title, cookie) = payload;
        } else {
          final tuple = payload as List;
          tasks = (tuple[0] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
          ua = tuple[1]?.toString();
          title = tuple[2]?.toString();
          cookie = tuple[3]?.toString();
        }
        return HikerHttpExecutor.instance.executeBatch(
          tasks,
          fallbackUa: ua,
          ruleTitle: title,
          preloadedCookie: cookie,
        );

      case 'get_cookie':
        final host = Uri.tryParse(payload.toString())?.host.toLowerCase() ?? '';
        return host.isNotEmpty
            ? HybridCookieBridge.instance
                .getMergedCookieForHost(host, ruleTitle: rule.title)
            : '';

      case 'set_cookie':
        if (ephemeralStorage) return true;
        final (targetUrl, cookie) = _extractCookiePair(payload);
        final host = Uri.tryParse(targetUrl)?.host.toLowerCase() ?? '';
        if (host.isNotEmpty && cookie.isNotEmpty) {
          HybridCookieBridge.instance
              .saveCookie(host, cookie, ruleTitle: rule.title);
        }
        return true;

      case 'public_item':
        if (ephemeralStorage) return '';
        final (op, key, value) = _asStringTriple(payload);
        return IsolateAssetsAndStorage.handlePublicItem(
          op: op,
          key: key,
          value: value,
          trackWrite: trackWrite,
        );

      case 'web_proxy':
        final (op, id, config) = _asObjectTriple(payload);
        if (op == 'add') return HikerWebProxyService.instance.addRule(id, config);
        if (op == 'refresh') {
          return HikerWebProxyService.instance.refreshRule(id, config);
        }
        if (op == 'remove') {
          return HikerWebProxyService.instance.removeRule(id).toString();
        }
        if (op == 'clearM3u8') {
          HikerWebProxyService.instance.clearM3u8Cache();
          return 'true';
        }
        return '';

      case 'rules_meta':
        final (op, count) = _asRulesMetaArgs(payload);
        final all = await AppDatabase.instance.getAllRules();
        if (op == 'count') return all.length.toString();
        final slice = all.take(count > 0 ? count : 10);
        return jsonEncode(slice
            .map((r) => {'title': r.title, 'author': r.author, 'url': r.url})
            .toList());

      case 'python_rpc':
        return HikerPythonRunner.dispatch(
          Map<String, dynamic>.from(payload as Map),
          ruleFilesDirectory: filesDirectory,
        );

      case 'media_store_audio':
        return _queryAndroidMediaStoreAudio();

      case 'get_clipboard':
        try {
          final data = await Clipboard.getData(Clipboard.kTextPlain);
          final text = data?.text;
          if (text != null) {
            EngineSystemBridge.setClipboardCache(text);
            return text;
          }
        } catch (_) {}
        return EngineSystemBridge.clipboardCache;

      case 'set_clipboard':
        final clipText = payload.toString();
        EngineSystemBridge.setClipboardCache(clipText);
        try {
          await Clipboard.setData(ClipboardData(text: clipText));
        } catch (_) {}
        return true;

      default:
        return null;
    }
  }

  static Future<List<Map<String, dynamic>>> _queryAndroidMediaStoreAudio() async {
    if (kIsWeb || !Platform.isAndroid) return const <Map<String, dynamic>>[];
    try {
      final raw = await _mediaStoreChannel.invokeMethod<List<dynamic>>('queryAudioFiles');
      if (raw == null) return const <Map<String, dynamic>>[];
      return raw
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    } catch (e) {
      debugPrint('[IsolateHostRpcHandler] queryAudioFiles error: $e');
      return const <Map<String, dynamic>>[];
    }
  }

  static (String, String, String?) _asStringTriple(Object payload) {
    if (payload is (String, String, String?)) return payload;
    final list = payload as List;
    return (list[0]?.toString() ?? '', list[1]?.toString() ?? '', list[2]?.toString());
  }

  static (String, String, Object?) _asObjectTriple(Object payload) {
    if (payload is (String, String, Object?)) return payload;
    final list = payload as List;
    return (list[0]?.toString() ?? '', list[1]?.toString() ?? '', list[2]);
  }

  static (String, int) _asRulesMetaArgs(Object payload) {
    if (payload is (String, int)) return payload;
    final list = payload as List;
    return (list[0]?.toString() ?? '', (list[1] as num?)?.toInt() ?? 10);
  }

  static (String, String) _extractCookiePair(Object payload) {
    if (payload is (String, String)) return payload;
    if (payload is List && payload.length >= 2) {
      return (payload[0]?.toString() ?? '', payload[1]?.toString() ?? '');
    }
    return ('', '');
  }

  static Future<void> _writeReplyAtomically(
    Directory directory,
    int id,
    Object? response,
  ) async {
    final staging = File(path.join(directory.path, '$id.tmp'));
    final target = File(path.join(directory.path, '$id.json'));
    try {
      try {
        await staging.writeAsString(jsonEncode(response), flush: true);
        if (target.existsSync()) {
          try {
            target.deleteSync();
          } catch (_) {}
        }
        await staging.rename(target.path);
      } catch (_) {
        await target.writeAsString(jsonEncode(response), flush: true);
        try {
          if (staging.existsSync()) staging.deleteSync();
        } catch (_) {}
      }
    } on FileSystemException {
      // Cancellation may remove the reply directory while a reply is written.
    }
  }
}
