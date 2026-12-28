import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import 'bridge/js_code_sanitizer.dart';
import 'bridge/engine_filesystem_bridge.dart';
import 'bridge/quickjs_raw_fetch_ffi_bridge.dart';
import 'bridge/shield_webview_fallback.dart';
import 'hiker_ui_actions.dart';
import 'js_engine/js_engine_channel_registrar.dart';
import 'js_engine/js_engine_code_executor.dart';
import 'js_engine/js_engine_runtime_factory.dart';
import 'js_engine/js_engine_sandbox_initializer.dart';
import 'js_engine/js_engine_subpages.dart';
import '../util/hiker_url_resolver.dart';
import 'sandbox/hiker_dom_bridge.dart';
import 'sandbox/hiker_storage_bridge.dart';

/// 跨平台 JavaScript 执行引擎与规则沙箱门面
///
/// 遵循极简外观模式 (Facade Pattern)，统筹调度 DOM 解析、加解密、网络代理、
/// 文件系统与本地变量管道，对外提供统一的高内聚低耦合沙箱运行接口。
class HikerJsEngine {
  final HikerRule rule;
  late final JavascriptRuntime jsRuntime;

  final JsEngineSubpageRegistry _subpageRegistry = JsEngineSubpageRegistry();
  Map<String, dynamic> pageParams = {};

  final HikerDomBridge _domBridge = HikerDomBridge();
  final List<RuleItem> _preResultItems = [];
  final List<RuleItem> _resultItems = [];
  Completer<List<RuleItem>> _resultCompleter = Completer<List<RuleItem>>();

  final List<HikerUiAction> collectedUiActions = [];
  void Function(HikerUiAction)? onUiAction;
  VoidCallback? onRefresh;
  void Function(bool refresh)? onBack;
  void Function(String title)? onPageTitleChanged;
  void Function(String picUrl)? onPagePicUrlChanged;
  void Function(String key, String value)? onVarChanged;
  void Function(List<RuleItem> items)? onInitialResult;
  void Function(String msg, bool isError)? onDiagnosticLog;
  void Function(String action, String payload)? onX5Action;
  void Function(String message)? onLog;

  final Map<String, String> _preloadedVars = {};
  String? _detectedCaptchaUrl;
  String? _detectedCaptchaHost;
  String? get detectedCaptchaUrl => _detectedCaptchaUrl;
  String? get detectedCaptchaHost => _detectedCaptchaHost;

  bool _isDisposed = false;
  bool _preRuleExecuted = false;
  bool _sandboxBootstrapped = false;
  bool _channelsRegistered = false;

  final HikerRule? Function(String title)? findInstalledRule;
  final Future<void> Function(String key, String? value)? persistVariable;
  final void Function(String key, String? value)? memoryVariableHandler;
  final String Function(String url, Map<String, dynamic> options)? webViewFetch;
  final String Function(Map<String, dynamic> request)? httpFetchSync;

  final String Function(String url, String cleanedContent)? cacheM3u8Handler;
  final String Function(String proxyJs)? startProxyServerHandler;
  final String Function(String content, String? preferred)? sharePasteHandler;
  final Object? Function(String op, int count)? rulesMetaHandler;
  final String Function(Map<String, dynamic> spec)? httpFetchHandler;
  final HikerRawHttpFetchSyncFn? httpFetchRawHandler;
  final bool Function(String url, String targetPath, Map<String, String> headers)? downloadFileHandler;
  final List<String> Function(List<Map<String, dynamic>> tasks)? batchFetchHandler;
  final String Function(String url)? cookieLookupHandler;
  final void Function(String url, String cookie)? cookieSaveHandler;
  final String Function(String op, String key, String? value)? publicItemHandler;
  final String Function(String op, String id, dynamic config)? webProxyHandler;
  final dynamic Function(Map<String, dynamic> payload)? pythonRpcHandler;
  final Object? Function(Map<String, dynamic> payload)? javaRpcHandler;
  final List<Map<String, dynamic>> Function(String uri)? mediaStoreAudioHandler;
  final String Function()? clipboardGetHandler;
  final void Function(String text)? clipboardSetHandler;
  final Map<String, dynamic>? initialRuleConfig;
  final void Function(Map<String, dynamic> config)? onRuleConfigUpdated;

  final ({
    String crypto,
    String shims,
    String template,
    String cryptoJava
  })? assets;
  final String? ruleFilesDirectory;
  final bool Function()? isCancelled;
  Future<void>? _disposal;

  String _preloadedHtml = '';
  String _preloadedUrl = '';
  String get preloadedHtml => _preloadedHtml;
  String get preloadedUrl => _preloadedUrl;

  HikerJsEngine({
    required this.rule,
    this.findInstalledRule,
    this.persistVariable,
    this.memoryVariableHandler,
    this.webViewFetch,
    this.httpFetchSync,
    this.assets,
    this.ruleFilesDirectory,
    this.isCancelled,
    this.cacheM3u8Handler,
    this.startProxyServerHandler,
    this.sharePasteHandler,
    this.rulesMetaHandler,
    this.httpFetchHandler,
    this.httpFetchRawHandler,
    this.downloadFileHandler,
    this.batchFetchHandler,
    this.cookieLookupHandler,
    this.cookieSaveHandler,
    this.publicItemHandler,
    this.webProxyHandler,
    this.pythonRpcHandler,
    this.javaRpcHandler,
    this.mediaStoreAudioHandler,
    this.clipboardGetHandler,
    this.clipboardSetHandler,
    this.initialRuleConfig,
    this.onRuleConfigUpdated,
    this.onPageTitleChanged,
    this.onPagePicUrlChanged,
    this.onUiAction,
    this.onRefresh,
    this.onBack,
    this.onVarChanged,
    this.onLog,
  }) {
    jsRuntime = JsEngineRuntimeFactory.createSafeJsRuntime();
    _subpageRegistry.loadFromJson(rule.pages);
  }

  String? getSubPageRule(String path) => _subpageRegistry.getSubPageRule(path);

  Map<String, dynamic>? getSubPage(String path) =>
      _subpageRegistry.getSubPage(path);

  Future<void> initSandbox({
    required String currentUrl,
    int page = 1,
    String keyword = '',
    String input = '',
    String myCate = '',
    int? myIndex,
    String? initialHtml,
    Map<String, dynamic>? initialPageParams,
    String myType = 'home',
    Map<String, String>? initialVariables,
    List<RuleItem>? initialItems,
    Map<String, dynamic>? initialRuleConfig,
    bool warmReuse = false,
    List<String> removedVarKeys = const <String>[],
    bool prefetchUrl = true,
  }) async {
    final useWarmFastPath = warmReuse && _sandboxBootstrapped;
    _detectedCaptchaUrl = null;
    _detectedCaptchaHost = null;
    collectedUiActions.clear();
    // 子页 `?page=fypage@rule=...` 里的 fypage 占位符按真实页码替换，避免 getParam('page') 读回字面量 "fypage"
    final normalizedCurrentUrl = HikerUrlResolver.replaceFypagePlaceholder(currentUrl, page);
    final snapshot = await JsEngineSandboxInitializer.initialize(
      jsRuntime: jsRuntime,
      rule: rule,
      subpageRegistry: _subpageRegistry,
      currentPageParams: useWarmFastPath ? const <String, dynamic>{} : pageParams,
      currentUrl: normalizedCurrentUrl,
      page: page,
      keyword: keyword,
      input: input,
      myCate: myCate,
      myIndex: myIndex,
      initialHtml: initialHtml,
      initialPageParams: initialPageParams,
      myType: myType,
      initialVariables: initialVariables,
      initialItems: initialItems,
      initialRuleConfig: initialRuleConfig,
      engineRuleConfig: this.initialRuleConfig,
      persistVariable: persistVariable,
      assets: assets,
      isWarmReuse: useWarmFastPath,
      removedVarKeys: removedVarKeys,
      prefetchUrl: prefetchUrl,
      webViewFallback: webViewFetch != null
          ? (url, options) async => webViewFetch!(url, options)
          : ShieldWebViewFallback.defaultAsyncFallback(
              isCancelled: isCancelled,
              fallbackUa: rule.ua,
            ),
      registerChannels: (vars) {
        _preloadedVars
          ..clear()
          ..addAll(vars);
        if (!_channelsRegistered) {
          _channelsRegistered = true;
          _registerCommunicationChannels();
        }
      },
      executePreRule: executePreRule,
    );
    _sandboxBootstrapped = true;
    _preloadedHtml = snapshot.preloadedHtml;
    _preloadedUrl = snapshot.preloadedUrl;
    _preloadedVars
      ..clear()
      ..addAll(snapshot.preloadedVars);
    pageParams = snapshot.pageParams;
  }

  void _registerCommunicationChannels() {
    JsEngineChannelRegistrar.registerAll(
      jsRuntime: jsRuntime,
      rule: rule,
      domBridge: _domBridge,
      parsedPageList: _subpageRegistry.parsedPageList,
      ruleFilesDirectory: ruleFilesDirectory,
      preloadedVars: _preloadedVars,
      isCancelled: isCancelled,
      isDisposed: () => _isDisposed,
      findInstalledRule: findInstalledRule,
      persistVariable: persistVariable,
      memoryVariableHandler: memoryVariableHandler,
      webViewFetch: webViewFetch,
      httpFetchSync: httpFetchSync ?? httpFetchHandler,
      httpFetchRawHandler: httpFetchRawHandler,
      batchFetchHandler: batchFetchHandler,
      cacheM3u8Handler: cacheM3u8Handler,
      startProxyServerHandler: startProxyServerHandler,
      sharePasteHandler: sharePasteHandler,
      rulesMetaHandler: rulesMetaHandler,
      cookieLookupHandler: cookieLookupHandler,
      cookieSaveHandler: cookieSaveHandler,
      publicItemHandler: publicItemHandler,
      webProxyHandler: webProxyHandler,
      pythonRpcHandler: pythonRpcHandler,
      javaRpcHandler: javaRpcHandler,
      mediaStoreAudioHandler: mediaStoreAudioHandler,
      downloadFileHandler: downloadFileHandler,
      onRuleConfigUpdated: onRuleConfigUpdated,
      collectedUiActions: collectedUiActions,
      onUiAction: onUiAction,
      onRefresh: onRefresh,
      onBack: onBack,
      onPageParamsChanged: (params) => pageParams = params,
      onPageTitleChanged: onPageTitleChanged,
      onPagePicUrlChanged: onPagePicUrlChanged,
      onVarChanged: onVarChanged,
      onDiagnosticLog: (onDiagnosticLog != null || onLog != null)
          ? (msg, isError) {
              onDiagnosticLog?.call(msg, isError);
              onLog?.call(msg);
            }
          : null,
      onX5Action: onX5Action,
      onCaptchaDetected: (host, url) {
        _detectedCaptchaHost = host;
        _detectedCaptchaUrl = url;
      },
      onPostResult: _handlePostResult,
      clipboardGetHandler: clipboardGetHandler,
      clipboardSetHandler: clipboardSetHandler,
    );
  }

  void _handlePostResult(dynamic args) {
    try {
      dynamic data = args;
      if (data is String && data.trim().isNotEmpty) {
        try {
          data = jsonDecode(data);
        } catch (_) {}
      }
      bool isPreResult = false;
      bool isAfterPreResult = false;
      bool isClearResult = false;
      List<dynamic>? rawList;
      if (data is Map) {
        isPreResult = data['__preResult'] == true;
        isAfterPreResult = data['__afterPreResult'] == true;
        isClearResult = data['__clearResult'] == true;
        if (data['items'] is List) rawList = data['items'] as List;
      } else if (data is List) {
        rawList = data;
      }
      if (isClearResult) {
        _preResultItems.clear();
        _resultItems.clear();
        onInitialResult?.call(const []);
      } else if (rawList != null) {
        final parsed = rawList.whereType<Map>().map((item) => RuleItem.fromJson(Map<String, dynamic>.from(item))).toList();
        if (isPreResult) {
          _preResultItems
            ..clear()
            ..addAll(parsed);
          _resultItems
            ..clear()
            ..addAll(HikerUiActions.applyActions(_preResultItems, collectedUiActions));
        } else if (isAfterPreResult || _preResultItems.isNotEmpty) {
          final merged = <RuleItem>[..._preResultItems, ...parsed];
          _resultItems
            ..clear()
            ..addAll(HikerUiActions.applyActions(merged, collectedUiActions));
        } else if (parsed.isNotEmpty || _resultItems.isEmpty) {
          _resultItems
            ..clear()
            ..addAll(HikerUiActions.applyActions(parsed, collectedUiActions));
        }
        if (_detectedCaptchaUrl != null) {
          JsEngineChannelRegistrar.checkAndInjectCaptchaShield(
            resultItems: _resultItems,
            detectedCaptchaUrl: _detectedCaptchaUrl!,
            ruleTitle: rule.title,
          );
        }
        if (_resultItems.isNotEmpty) {
          onInitialResult?.call(List<RuleItem>.from(_resultItems));
        }
      }
    } catch (e) {
      debugPrint('[HikerJsEngine] parse __postResult error: $e');
    } finally {
      if (!_resultCompleter.isCompleted) {
        _resultCompleter.complete(_resultItems);
      }
    }
  }

  Future<void> executePreRule({bool force = false}) async {
    _preRuleExecuted = await JsEngineCodeExecutor.executePreRule(
      jsRuntime: jsRuntime,
      rule: rule,
      preRuleExecuted: _preRuleExecuted,
      force: force,
    );
  }

  Future<String?> evaluateRaw(String rawCode) async {
    final code = JsCodeSanitizer.cleanJsCodePrefix(rawCode);
    final evalRes = jsRuntime.evaluate(code);
    return evalRes.stringResult;
  }

  Future<List<RuleItem>> executeHome() async =>
      executeCode(rule.findRule ?? '');

  Future<List<RuleItem>> executeCode(String rawCode,
      {bool fromAction = false}) async {
    if (!_preRuleExecuted) await executePreRule();
    final items = await JsEngineCodeExecutor.executeCode(
      jsRuntime: jsRuntime,
      rule: rule,
      rawCode: rawCode,
      preloadedHtml: _preloadedHtml,
      preloadedUrl: _preloadedUrl,
      parsedPageList: _subpageRegistry.parsedPageList,
      resultItems: _resultItems,
      resetResultCompleter: () {
        if (_resultCompleter.isCompleted) {
          _resultCompleter = Completer<List<RuleItem>>();
        }
        return _resultCompleter;
      },
      clearCollectedUiActions: () {
        collectedUiActions.clear();
        _preResultItems.clear();
      },
      isCancelled: isCancelled,
      fromAction: fromAction,
    );
    return collectedUiActions.isEmpty ? items : HikerUiActions.applyActions(items, collectedUiActions);
  }

  void dispose() => unawaited(close());

  Future<void> close() {
    final existing = _disposal;
    if (existing != null) return existing;
    _isDisposed = true;
    EngineFileSystemBridge.closeRandomFiles(jsRuntime);
    _domBridge.htmlParser.clear();
    return _disposal =
        Future<void>.delayed(const Duration(milliseconds: 150), () {
      try {
        jsRuntime.dispose();
      } catch (_) {}
    });
  }

  /// 分发生命周期事件通知沙箱
  void dispatchLifecycleEvent(String event) {
    if (_isDisposed) return;
    JsEngineRuntimeFactory.dispatchLifecycleEvent(jsRuntime, event);
  }

  /// 静态代理：移除代码前缀的 `js:` 标识
  static String cleanJsCodePrefix(String code) =>
      JsCodeSanitizer.cleanJsCodePrefix(code);

  /// 静态代理：更新变量内存首存缓存
  static void updateVarMemoryCache(String key, String value,
          [String? ruleTitle]) =>
      HikerStorageBridge.updateVarMemoryCache(key, value, ruleTitle);

  /// 静态代理：读取变量内存首存缓存
  static String getMyVar(String key,
          [String defaultVal = '', String? ruleTitle]) =>
      HikerStorageBridge.getMyVar(key, defaultVal, ruleTitle);
}

/// 通用中立别名，支持未来去 Hiker 特异化改造
typedef JsEngine = HikerJsEngine;
typedef RuleEngine = HikerJsEngine;
