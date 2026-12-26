import 'dart:async';
import 'dart:convert';
import 'dart:io' show sleep;
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../database/app_database.dart';
import '../../network/hybrid_cookie_bridge.dart';
import '../bridge/engine_filesystem_bridge.dart';
import '../bridge/engine_network_bridge.dart';
import '../bridge/engine_rule_lookup_bridge.dart';
import '../bridge/engine_system_bridge.dart';
import '../bridge/js_code_sanitizer.dart';
import '../bridge/quickjs_raw_fetch_ffi_bridge.dart';
import '../hiker_ui_actions.dart';
import '../python/hiker_python_runner.dart';
import '../sandbox/hiker_crypto_bridge.dart';
import '../sandbox/hiker_dom_bridge.dart';
import '../sandbox/hiker_storage_bridge.dart';

/// QuickJS 运行时原生桥接通道注册器
class JsEngineChannelRegistrar {
  JsEngineChannelRegistrar._();

  static void registerAll({
    required JavascriptRuntime jsRuntime,
    required HikerRule rule,
    required HikerDomBridge domBridge,
    required List<Map<String, String>> parsedPageList,
    required String? ruleFilesDirectory,
    required Map<String, String> preloadedVars,
    required bool Function()? isCancelled,
    required bool Function() isDisposed,
    required HikerRule? Function(String title)? findInstalledRule,
    required Future<void> Function(String key, String? value)? persistVariable,
    required String Function(String url, Map<String, dynamic> options)? webViewFetch,
    required String Function(Map<String, dynamic> request)? httpFetchSync,
    HikerRawHttpFetchSyncFn? httpFetchRawHandler,
    required List<String> Function(List<Map<String, dynamic>> tasks)? batchFetchHandler,
    required String Function(String url, String cleanedContent)? cacheM3u8Handler,
    String Function(String proxyJs)? startProxyServerHandler,
    required String Function(String content, String? preferred)? sharePasteHandler,
    required Object? Function(String op, int count)? rulesMetaHandler,
    required String Function(String url)? cookieLookupHandler,
    required void Function(String url, String cookie)? cookieSaveHandler,
    required String Function(String op, String key, String? value)? publicItemHandler,
    required String Function(String op, String id, dynamic config)? webProxyHandler,
    required dynamic Function(Map<String, dynamic> payload)? pythonRpcHandler,
    required Object? Function(Map<String, dynamic> payload)? javaRpcHandler,
    required List<Map<String, dynamic>> Function(String uri)? mediaStoreAudioHandler,
    bool Function(String url, String targetPath, Map<String, String> headers)? downloadFileHandler,
    required void Function(Map<String, dynamic> config)? onRuleConfigUpdated,
    required List<HikerUiAction> collectedUiActions,
    required void Function(HikerUiAction)? onUiAction,
    required VoidCallback? onRefresh,
    required void Function(bool refresh)? onBack,
    required void Function(Map<String, dynamic> params) onPageParamsChanged,
    required void Function(String title)? onPageTitleChanged,
    required void Function(String picUrl)? onPagePicUrlChanged,
    required void Function(String key, String value)? onVarChanged,
    required void Function(String msg, bool isError)? onDiagnosticLog,
    required void Function(String action, String payload)? onX5Action,
    required void Function(String host, String url) onCaptchaDetected,
    required void Function(dynamic data) onPostResult,
    String Function()? clipboardGetHandler,
    void Function(String text)? clipboardSetHandler,
  }) {
    jsRuntime.onMessage('__native_java', (dynamic args) {
      if (isDisposed()) return jsonEncode({'ok': false, 'error': 'Rule engine disposed'});
      final payload = JsCodeSanitizer.safeMap(args);
      if (payload == null || javaRpcHandler == null) {
        return jsonEncode({'ok': false, 'error': 'Native Java host is unavailable'});
      }
      try { return jsonEncode(javaRpcHandler(payload)); }
      catch (error) { return jsonEncode({'ok': false, 'error': error.toString()}); }
    });
    domBridge.registerChannels(jsRuntime);
    HikerCryptoBridge.registerChannels(jsRuntime);
    HikerStorageBridge.registerChannels(
      jsRuntime,
      ruleTitle: rule.title,
      isDisposed: isDisposed,
      persistVariable: persistVariable,
      onVarChanged: onVarChanged,
    );

    EngineFileSystemBridge.registerChannels(
      jsRuntime,
      ruleFilesDirectory: ruleFilesDirectory,
      isDisposed: isDisposed,
      mediaStoreAudioHandler: mediaStoreAudioHandler,
      downloadFileHandler: downloadFileHandler,
    );

    EngineRuleLookupBridge.registerChannels(
      jsRuntime,
      currentRule: rule,
      findInstalledRule: findInstalledRule,
      isDisposed: isDisposed,
    );

    EngineNetworkBridge.registerChannels(
      jsRuntime,
      currentRule: rule,
      parsedPageList: parsedPageList,
      ruleFilesDirectory: ruleFilesDirectory,
      preloadedVars: preloadedVars,
      isCancelled: isCancelled,
      isDisposed: isDisposed,
      webViewFetch: webViewFetch,
      httpFetchSync: httpFetchSync,
      httpFetchRawHandler: httpFetchRawHandler,
      batchFetchHandler: batchFetchHandler,
      onCaptchaDetected: onCaptchaDetected,
    );

    EngineSystemBridge.registerChannels(
      jsRuntime,
      currentRule: rule,
      isDisposed: isDisposed,
      collectedUiActions: collectedUiActions,
      onUiAction: onUiAction,
      onRefresh: onRefresh,
      onBack: onBack,
      onPageParamsChanged: onPageParamsChanged,
      onPageTitleChanged: onPageTitleChanged,
      onPagePicUrlChanged: onPagePicUrlChanged,
      onDiagnosticLog: onDiagnosticLog,
      onX5Action: onX5Action,
      cacheM3u8Handler: cacheM3u8Handler,
      startProxyServerHandler: startProxyServerHandler,
      sharePasteHandler: sharePasteHandler,
      rulesMetaHandler: rulesMetaHandler,
      persistVariable: persistVariable,
      preloadedVars: preloadedVars,
      clipboardGetHandler: clipboardGetHandler,
      clipboardSetHandler: clipboardSetHandler,
    );

    _registerCookieChannels(
      jsRuntime,
      cookieLookupHandler: cookieLookupHandler,
      cookieSaveHandler: cookieSaveHandler,
    );

    final effectivePublicHandler =
        publicItemHandler ?? HikerStorageBridge.defaultPublicItemHandler;
    jsRuntime.onMessage('__native_publicItem', (dynamic args) {
      if (isDisposed()) return '';
      final map = JsCodeSanitizer.safeMap(args);
      final op = map?['op']?.toString() ?? '';
      final key = map?['key']?.toString() ?? '';
      final val = (map?['value'] ?? map?['val'] ?? map?['def'])?.toString();
      return effectivePublicHandler(op, key, val);
    });

    jsRuntime.onMessage('__native_initConfig', (dynamic args) {
      if (isDisposed()) return null;
      try {
        final map = JsCodeSanitizer.safeMap(args);
        if (map != null && rule.title.isNotEmpty) {
          if (onRuleConfigUpdated != null) {
            onRuleConfigUpdated(map);
          } else {
            unawaited(AppDatabase.instance.saveRuleConfig(rule.title, map));
          }
        }
      } catch (_) {}
      return null;
    });

    if (webProxyHandler != null) {
      jsRuntime.onMessage('__native_webProxy', (dynamic args) {
        final map = JsCodeSanitizer.safeMap(args);
        final op = map?['op']?.toString() ?? '';
        final id = map?['id']?.toString() ?? '';
        return webProxyHandler(op, id, map?['config']);
      });
    }

    jsRuntime.onMessage('__native_py_rpc', (dynamic args) {
      if (isDisposed()) return null;
      try {
        final map = JsCodeSanitizer.safeMap(args);
        if (map == null) return null;
        final res = pythonRpcHandler != null
            ? pythonRpcHandler(map)
            : HikerPythonRunner.dispatchSync(
                map,
                ruleFilesDirectory: ruleFilesDirectory,
              );
        return jsonEncode(res);
      } catch (e) {
        debugPrint('[HikerJsEngine] __native_py_rpc error: $e');
        return null;
      }
    });

    jsRuntime.onMessage('__native_sleep', (dynamic args) {
      if (isDisposed()) return '';
      final map = JsCodeSanitizer.safeMap(args);
      final rawMs = int.tryParse('${map?['ms'] ?? args ?? 0}') ?? 0;
      final clampedMs = rawMs.clamp(0, 5000);
      if (clampedMs > 0) sleep(Duration(milliseconds: clampedMs));
      return '';
    });

    jsRuntime.onMessage('__postResult', (dynamic args) {
      onPostResult(args);
      return null;
    });
  }

  static void _registerCookieChannels(
    JavascriptRuntime jsRuntime, {
    required String Function(String url)? cookieLookupHandler,
    required void Function(String url, String cookie)? cookieSaveHandler,
  }) {
    String lookup(dynamic args) {
      final map = JsCodeSanitizer.safeMap(args);
      final url = map?['url']?.toString() ?? '';
      return cookieLookupHandler != null
          ? cookieLookupHandler(url)
          : HybridCookieBridge.instance.getCookie(url);
    }

    String save(dynamic args) {
      final map = JsCodeSanitizer.safeMap(args);
      final url = map?['url']?.toString() ?? '';
      final cookie = map?['cookie']?.toString() ?? '';
      if (cookieSaveHandler != null) {
        cookieSaveHandler(url, cookie);
      } else {
        HybridCookieBridge.instance.saveCookie(url, cookie);
      }
      return '';
    }

    jsRuntime.onMessage('__native_getCookie', lookup);
    jsRuntime.onMessage('__native_lookupCookie', lookup);
    jsRuntime.onMessage('__native_setCookie', save);
    jsRuntime.onMessage('__native_saveCookie', save);
  }

  static void checkAndInjectCaptchaShield({
    required List<RuleItem> resultItems,
    required String detectedCaptchaUrl,
    required String ruleTitle,
  }) {
    final hasShieldItem = resultItems.any((it) => RegExp(
          r'(?:盾|Cookie失效|安全验证|重新验证|首次使用.*验证|拖动滑块|人机验证)',
          caseSensitive: false,
        ).hasMatch(it.title));
    final hasMediaItems = resultItems.any((it) =>
        it.colType != ArticleColType.input &&
        it.colType != ArticleColType.blankBlock &&
        it.colType != ArticleColType.line &&
        it.colType != ArticleColType.lineBlank);

    if (!hasShieldItem && !hasMediaItems) {
      final shieldItem = RuleItem(
        title: '⚠️ 目标站点触发安全验证（点击过盾）',
        desc: '目标站点开启了安全验证，点击前往内置浏览器完成验证后将自动加载影视内容',
        url: detectedCaptchaUrl,
        colType: ArticleColType.richText,
        extra: {
          'isCaptchaShield': true,
          'captchaUrl': detectedCaptchaUrl,
          'ruleTitle': ruleTitle,
        },
      );
      if (resultItems.isNotEmpty &&
          resultItems.first.colType == ArticleColType.input) {
        resultItems.insert(1, shieldItem);
      } else {
        resultItems.insert(0, shieldItem);
      }
    }
  }
}
