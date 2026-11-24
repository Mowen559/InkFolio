import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import '../../domain/models/col_type.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../database/app_database.dart';
import '../market/rule_key_vault_service.dart';
import '../network/http_client.dart';
import '../network/hybrid_cookie_bridge.dart';
import '../util/hiker_url_resolver.dart';
import 'bridge/engine_filesystem_bridge.dart';
import 'bridge/engine_network_bridge.dart';
import 'bridge/engine_rule_lookup_bridge.dart';
import 'bridge/engine_system_bridge.dart';
import 'bridge/js_code_sanitizer.dart';
import 'builtin_meta_templates.dart';
import 'hiker_ui_actions.dart';
import 'python/hiker_python_runner.dart';
import 'sandbox/hiker_crypto_bridge.dart';
import 'sandbox/hiker_dom_bridge.dart';
import 'sandbox/hiker_module_loader.dart';
import 'sandbox/hiker_sandbox_kernel.dart';
import 'sandbox/hiker_selector_executor.dart';
import 'sandbox/hiker_shim_bridge.dart';
import 'sandbox/hiker_storage_bridge.dart';

/// 跨平台 JavaScript 执行引擎与规则沙箱门面
///
/// 遵循极简外观模式 (Facade Pattern)，统筹调度 DOM 解析、加解密、网络代理、
/// 文件系统与本地变量管道，对外提供统一的高内聚低耦合沙箱运行接口。
class HikerJsEngine {
  final HikerRule rule;
  late final JavascriptRuntime jsRuntime;

  final Map<String, dynamic> _rawPages = {};
  final Map<String, String> _subPages = {};
  final List<Map<String, String>> _parsedPageList = [];
  Map<String, dynamic> pageParams = {};

  final HikerDomBridge _domBridge = HikerDomBridge();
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

  Map<String, String> _preloadedVars = {};
  String? _detectedCaptchaUrl;
  String? _detectedCaptchaHost;
  String? get detectedCaptchaUrl => _detectedCaptchaUrl;
  String? get detectedCaptchaHost => _detectedCaptchaHost;

  bool _isDisposed = false;
  bool _preRuleExecuted = false;

  final HikerRule? Function(String title)? findInstalledRule;
  final Future<void> Function(String key, String? value)? persistVariable;
  final String Function(String url, Map<String, dynamic> options)? webViewFetch;
  final String Function(Map<String, dynamic> request)? httpFetchSync;

  final String Function(String url, String cleanedContent)? cacheM3u8Handler;
  final String Function(String content, String? preferred)? sharePasteHandler;
  final Object? Function(String op, int count)? rulesMetaHandler;
  final String Function(Map<String, dynamic> spec)? httpFetchHandler;
  final List<String> Function(List<Map<String, dynamic>> tasks)? batchFetchHandler;
  final String Function(String url)? cookieLookupHandler;
  final void Function(String url, String cookie)? cookieSaveHandler;
  final String Function(String op, String key, String? value)? publicItemHandler;
  final String Function(String op, String id, dynamic config)? webProxyHandler;
  final dynamic Function(Map<String, dynamic> payload)? pythonRpcHandler;
  final Map<String, dynamic>? initialRuleConfig;
  final void Function(Map<String, dynamic> config)? onRuleConfigUpdated;

  final ({String crypto, String shims, String template})? assets;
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
    this.webViewFetch,
    this.httpFetchSync,
    this.assets,
    this.ruleFilesDirectory,
    this.isCancelled,
    this.cacheM3u8Handler,
    this.sharePasteHandler,
    this.rulesMetaHandler,
    this.httpFetchHandler,
    this.batchFetchHandler,
    this.cookieLookupHandler,
    this.cookieSaveHandler,
    this.publicItemHandler,
    this.webProxyHandler,
    this.pythonRpcHandler,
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
    jsRuntime = _createSafeJsRuntime();
    _initSubPages();
  }

  /// 创建带安全 C 栈上限的 JS 运行时
  ///
  /// 关键修复：flutter_js 在 Android 上默认将 QuickJS stackSize 设为 1MB，
  /// 大于 DartWorker 后台线程实际剩余可用 pthread 栈 (~400~512KB)，导致 JS 递归错误时
  /// 还没触发 QuickJS 软栈保护就直接撞穿线程栈 Guard Page 触发 SIGSEGV 闪退。
  /// 注意：flutter_js 预编译原生库未导出 jsSetMemoryLimit 符号，切勿传 memoryLimit。
  static JavascriptRuntime _createSafeJsRuntime() {
    if (Platform.isAndroid) {
      final rt = QuickJsRuntime2(stackSize: 160 * 1024);
      rt.enableHandlePromises();
      return rt;
    }
    if (Platform.isWindows || Platform.isLinux) {
      final rt = QuickJsRuntime2(stackSize: 256 * 1024);
      rt.enableHandlePromises();
      return rt;
    }
    return getJavascriptRuntime(xhr: false);
  }

  void _initSubPages() {
    _parsedPageList.clear();
    if (rule.pages == null || rule.pages!.isEmpty) return;

    try {
      final dynamic parsed = jsonDecode(rule.pages!);
      if (parsed is List) {
        for (final item in parsed) {
          if (item is Map) _registerSingleSubPage(item);
        }
      } else if (parsed is Map) {
        parsed.forEach((k, v) {
          if (v is Map) _registerSingleSubPage(v, fallbackKey: k.toString());
        });
      }
    } catch (_) {}
  }

  void _registerSingleSubPage(Map item, {String? fallbackKey}) {
    final name = item['name']?.toString() ?? fallbackKey ?? '';
    final path = item['path']?.toString() ?? fallbackKey ?? '';
    final ruleCode = item['rule']?.toString();

    _parsedPageList.add({
      'name': name,
      'path': path,
      'url': item['url']?.toString() ?? '',
      'col_type': item['col_type']?.toString() ?? '',
      'rule': ruleCode ?? '',
    });

    String? safeCode = ruleCode != null
        ? JsCodeSanitizer.transformSubPageRule(path, name, ruleCode)
        : null;
    if (safeCode != null) {
      safeCode = JsCodeSanitizer.healDestructuringArrowFunctions(
        JsCodeSanitizer.safeNormalizeDeclarations(safeCode),
      );
    }
    final safeItem = Map<String, dynamic>.from(item);
    if (safeCode != null) safeItem['rule'] = safeCode;

    if (path.isNotEmpty) {
      _rawPages[path] = safeItem;
      if (safeCode != null) _subPages[path] = safeCode;
    }
    if (name.isNotEmpty) {
      _rawPages[name] = safeItem;
      if (safeCode != null) _subPages[name] = safeCode;
    }
  }

  String? getSubPageRule(String path) => _subPages[path];

  Map<String, dynamic>? getSubPage(String path) {
    final raw = _rawPages[path];
    return raw is Map ? Map<String, dynamic>.from(raw) : null;
  }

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
  }) async {
    if (initialVariables == null) {
      unawaited(RuleKeyVaultService.instance.syncVault());
    }

    await BuiltinMetaTemplateRegistry.instance.ensureInitialized(
      assetContent: assets?.template,
    );

    try {
      if (initialVariables != null) HikerStorageBridge.clearMemoryCache();
      Map<String, String> allStorage = initialVariables ?? const {};
      if (initialVariables == null && persistVariable == null) {
        try {
          allStorage = await AppDatabase.instance.getAllVars();
        } catch (_) {}
      }
      for (final entry in allStorage.entries) {
        HikerStorageBridge.updateVarMemoryCache(entry.key, entry.value, rule.title);
      }
    } catch (_) {}

    _preloadedVars = Map<String, String>.from(HikerStorageBridge.snapshot);

    if (initialPageParams != null) {
      pageParams = Map<String, dynamic>.from(initialPageParams);
    }

    String defaultCate = '';
    if (rule.classUrl != null && rule.classUrl!.isNotEmpty) {
      final parts = rule.classUrl!.split('@@')[0].split('&');
      if (parts.isNotEmpty) {
        defaultCate = parts[0].trim();
      }
    }
    final effectiveCategory = myCate.isNotEmpty ? myCate : defaultCate;

    String fetchUrl = HikerUrlResolver.resolveHikerUrl(
      currentUrl,
      page: page,
      category: effectiveCategory,
      defaultCategory: defaultCate,
    );

    // 如果当前 URL 是 hiker://page/xxx 子页面，自动从子页面定义或主规则继承真实 HTTP 地址预取网页 HTML
    if (fetchUrl.startsWith('hiker://page/')) {
      final subPath = fetchUrl.replaceFirst(RegExp(r'^hiker:\/\/page\/'), '').split('?')[0].split('#')[0].trim();
      final subPageInfo = getSubPage(subPath);
      String inheritedUrl = '';
      if (subPageInfo != null && subPageInfo['url'] != null && subPageInfo['url'].toString().startsWith('http')) {
        inheritedUrl = subPageInfo['url'].toString();
      } else {
        inheritedUrl = rule.url;
      }
      if (inheritedUrl.contains('##')) {
        for (final p in inheritedUrl.split('##')) {
          if (p.startsWith('http://') || p.startsWith('https://')) {
            inheritedUrl = p;
            break;
          }
        }
      }
      if (inheritedUrl.startsWith('http://') || inheritedUrl.startsWith('https://')) {
        fetchUrl = inheritedUrl;
      }
    }

    _preloadedUrl = fetchUrl;

    if (initialHtml != null && initialHtml.isNotEmpty) {
      _preloadedHtml = initialHtml;
    } else {
      _preloadedHtml = '';
      if (fetchUrl.startsWith('http://') || fetchUrl.startsWith('https://')) {
        try {
          _preloadedHtml = await AppHttpClient.instance.fetchText(
            fetchUrl,
            headers: rule.ua != null && rule.ua!.isNotEmpty ? {'User-Agent': rule.ua!} : null,
            timeoutMs: 12000,
          );
        } catch (e) {
          debugPrint('[HikerJsEngine] 预取网页失败或脱网: $e');
        }
      }
    }

    // Step 0: 微内核注入
    final microKernelScript = HikerSandboxKernel.buildMicroKernelScript();
    jsRuntime.evaluate(microKernelScript);

    // 注册桥接通信管道
    _registerCommunicationChannels();

    // 组装环境变量参数
    final paramsMap = <String, dynamic>{};
    try {
      final uri = Uri.tryParse(currentUrl);
      if (uri != null && uri.hasQuery) {
        paramsMap.addAll(uri.queryParameters);
      }
    } catch (_) {}
    paramsMap.addAll(pageParams);

    final safeRuleMap = {
      'id': rule.id,
      'title': rule.title,
      'author': rule.author,
      'version': rule.version,
      'url': rule.url,
      'col_type': rule.colType,
      'type': rule.type,
      'group': rule.group,
      'class_name': rule.className,
      'class_url': rule.classUrl,
      'find_rule': rule.findRule,
      'detail_find_rule': rule.detailFindRule,
      'search_url': rule.searchUrl,
      'search_find': rule.searchFind,
      'searchFind': rule.searchFind,
      'searchfind': rule.searchFind,
      'detail_find': rule.detailFindRule,
      'sdetail_find_rule': rule.sdetailFindRule,
      'sdetail_find': rule.sdetailFindRule,
      'prerule': rule.preRule,
      'preRule': rule.preRule,
      'ua': rule.ua,
      'icon': rule.icon,
      'source_json': rule.sourceJson,
      'sourceJson': rule.sourceJson,
    };

    final effectiveMyType = (myType.trim().isNotEmpty)
        ? myType.trim()
        : (currentUrl.contains('search') ? 'search' : 'home');

    // Step 1: 组装全局环境变量与基础 API 脚本
    final envScript = HikerSandboxKernel.buildEnvironmentScript(
      ruleJson: JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(safeRuleMap)),
      pageListJson: JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(jsonEncode(_parsedPageList))),
      currentUrlJson: JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(currentUrl)),
      page: page,
      myCateJson: JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(myCate)),
      inputJson: JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(input)),
      keywordJson: JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(keyword)),
      myTypeJson: JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(effectiveMyType)),
      myIndex: myIndex,
      ruleUrlJson: JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(rule.url)),
      defaultUaJson: JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(AppHttpClient.defaultUa)),
      myParamsJson: JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(paramsMap)),
      htmlJson: JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(_preloadedHtml)),
      varCacheJson: JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(_preloadedVars)),
      preloadedUrlJson: JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(_preloadedUrl)),
    );

    final initEvalRet = jsRuntime.evaluate(envScript);
    if (initEvalRet.isError) {
      debugPrint('[HikerJsEngine] envScript ERROR: ${initEvalRet.stringResult}');
    }

    // Step 2: 注入通用核心垫片
    await HikerShimBridge.injectUniversalShims(jsRuntime, assets: assets);

    // 预载小程序持久化配置字典至 global.config
    try {
      final persistedConfig = initialRuleConfig ??
          this.initialRuleConfig ??
          (persistVariable == null && rule.title.isNotEmpty
              ? await AppDatabase.instance.getRuleConfig(rule.title)
              : null);
      if (persistedConfig != null && persistedConfig.isNotEmpty) {
        final cfgObj = jsonEncode(persistedConfig);
        jsRuntime.evaluate('''
          global.config = Object.assign({}, $cfgObj, global.config || {});
          window.config = global.config;
        ''');
      }
    } catch (_) {}

    // Step 3: 必须在 preRule 之前注入模块加载器，确保 preRule 内可直接正常调用 require / $.require / evalPrivateJS
    HikerModuleLoader.inject(
      jsRuntime,
      subPages: _subPages,
      rawPages: _rawPages,
      evalPrivateKeys: RuleKeyVaultService.instance.evalPrivateKeys,
    );

    // Step 4: 执行 preRule
    await executePreRule();

    // Step 5: 若存在外部传入的初始页面条目上下文，注入 global.__HK_ITEMS__ 与 global.d
    if (initialItems != null && initialItems.isNotEmpty) {
      try {
        final itemsJson = JsCodeSanitizer.sanitizeJsonForJs(
          jsonEncode(initialItems.map((e) => e.toJson()).toList()),
        );
        jsRuntime.evaluate('''
          try {
            var __injectedItems = $itemsJson;
            global.__HK_ITEMS__ = __injectedItems;
            if (!Array.isArray(global.d) || global.d.length === 0) {
              global.d = __injectedItems.slice();
            }
          } catch (_) {}
        ''');
      } catch (e) {
        debugPrint('[HikerJsEngine] 注入初始条目上下文失败: $e');
      }
    }
  }

  void _registerCommunicationChannels() {
    _domBridge.registerChannels(jsRuntime);
    HikerCryptoBridge.registerChannels(jsRuntime);
    HikerStorageBridge.registerChannels(
      jsRuntime,
      ruleTitle: rule.title,
      isDisposed: () => _isDisposed,
      persistVariable: persistVariable,
      onVarChanged: onVarChanged,
    );

    EngineFileSystemBridge.registerChannels(
      jsRuntime,
      ruleFilesDirectory: ruleFilesDirectory,
      isDisposed: () => _isDisposed,
    );

    EngineRuleLookupBridge.registerChannels(
      jsRuntime,
      currentRule: rule,
      findInstalledRule: findInstalledRule,
      isDisposed: () => _isDisposed,
    );

    EngineNetworkBridge.registerChannels(
      jsRuntime,
      currentRule: rule,
      parsedPageList: _parsedPageList,
      ruleFilesDirectory: ruleFilesDirectory,
      preloadedVars: _preloadedVars,
      isCancelled: isCancelled,
      isDisposed: () => _isDisposed,
      webViewFetch: webViewFetch,
      httpFetchSync: httpFetchSync ?? httpFetchHandler,
      batchFetchHandler: batchFetchHandler,
      onCaptchaDetected: (host, url) {
        _detectedCaptchaHost = host;
        _detectedCaptchaUrl = url;
      },
    );

    EngineSystemBridge.registerChannels(
      jsRuntime,
      currentRule: rule,
      isDisposed: () => _isDisposed,
      collectedUiActions: collectedUiActions,
      onUiAction: onUiAction,
      onRefresh: onRefresh,
      onBack: onBack,
      onPageParamsChanged: (params) => pageParams = params,
      onPageTitleChanged: onPageTitleChanged,
      onPagePicUrlChanged: onPagePicUrlChanged,
      onDiagnosticLog: onDiagnosticLog,
      onX5Action: onX5Action,
      cacheM3u8Handler: cacheM3u8Handler,
      sharePasteHandler: sharePasteHandler,
      rulesMetaHandler: rulesMetaHandler,
      persistVariable: persistVariable,
      preloadedVars: _preloadedVars,
    );

    jsRuntime.onMessage('__native_getCookie', (dynamic args) {
      final map = JsCodeSanitizer.safeMap(args);
      final url = map?['url']?.toString() ?? '';
      if (cookieLookupHandler != null) {
        return cookieLookupHandler!(url);
      }
      return HybridCookieBridge.instance.getCookie(url);
    });
    jsRuntime.onMessage('__native_lookupCookie', (dynamic args) {
      final map = JsCodeSanitizer.safeMap(args);
      final url = map?['url']?.toString() ?? '';
      if (cookieLookupHandler != null) {
        return cookieLookupHandler!(url);
      }
      return HybridCookieBridge.instance.getCookie(url);
    });

    jsRuntime.onMessage('__native_setCookie', (dynamic args) {
      final map = JsCodeSanitizer.safeMap(args);
      final url = map?['url']?.toString() ?? '';
      final cookie = map?['cookie']?.toString() ?? '';
      if (cookieSaveHandler != null) {
        cookieSaveHandler!(url, cookie);
      } else {
        HybridCookieBridge.instance.saveCookie(url, cookie);
      }
      return '';
    });
    jsRuntime.onMessage('__native_saveCookie', (dynamic args) {
      final map = JsCodeSanitizer.safeMap(args);
      final url = map?['url']?.toString() ?? '';
      final cookie = map?['cookie']?.toString() ?? '';
      if (cookieSaveHandler != null) {
        cookieSaveHandler!(url, cookie);
      } else {
        HybridCookieBridge.instance.saveCookie(url, cookie);
      }
      return '';
    });

    final effectivePublicHandler = publicItemHandler ?? HikerStorageBridge.defaultPublicItemHandler;
    jsRuntime.onMessage('__native_publicItem', (dynamic args) {
      if (_isDisposed) return '';
      final map = JsCodeSanitizer.safeMap(args);
      final op = map?['op']?.toString() ?? '';
      final key = map?['key']?.toString() ?? '';
      final val = (map?['value'] ?? map?['val'] ?? map?['def'])?.toString();
      return effectivePublicHandler(op, key, val);
    });

    jsRuntime.onMessage('__native_initConfig', (dynamic args) {
      if (_isDisposed) return null;
      try {
        final map = JsCodeSanitizer.safeMap(args);
        if (map != null && rule.title.isNotEmpty) {
          if (onRuleConfigUpdated != null) {
            onRuleConfigUpdated!(map);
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
        final cfg = map?['config'];
        return webProxyHandler!(op, id, cfg);
      });
    }

    jsRuntime.onMessage('__native_py_rpc', (dynamic args) {
      if (_isDisposed) return null;
      try {
        final map = JsCodeSanitizer.safeMap(args);
        if (map == null) return null;
        final res = pythonRpcHandler != null
            ? pythonRpcHandler!(map)
            : HikerPythonRunner.dispatchSync(map);
        return jsonEncode(res);
      } catch (e) {
        debugPrint('[HikerJsEngine] __native_py_rpc error: $e');
        return null;
      }
    });

    _registerPostResultChannel();
  }

  void _registerPostResultChannel() {
    jsRuntime.onMessage('__postResult', (dynamic args) {
      try {
        dynamic data = args;
        if (data is String && data.trim().isNotEmpty) {
          try {
            data = jsonDecode(data);
          } catch (_) {}
        }
        if (data is List) {
          if (data.isNotEmpty || _resultItems.isEmpty) {
            _resultItems.clear();
            for (final item in data) {
              if (item is Map) {
                _resultItems.add(RuleItem.fromJson(Map<String, dynamic>.from(item)));
              }
            }
          }

          if (_detectedCaptchaUrl != null) {
            _checkAndInjectCaptchaShield();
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
      return null;
    });
  }

  void _checkAndInjectCaptchaShield() {
    final hasShieldItem = _resultItems.any((it) => RegExp(
          r'(?:盾|Cookie失效|安全验证|重新验证|首次使用.*验证|拖动滑块|人机验证)',
          caseSensitive: false,
        ).hasMatch(it.title));
    final hasMediaItems = _resultItems.any((it) =>
        it.colType != ArticleColType.input &&
        it.colType != ArticleColType.blankBlock &&
        it.colType != ArticleColType.line &&
        it.colType != ArticleColType.lineBlank);

    if (!hasShieldItem && !hasMediaItems) {
      final shieldItem = RuleItem(
        title: '⚠️ 目标站点触发安全验证（点击过盾）',
        desc: '目标站点开启了安全验证，点击前往内置浏览器完成验证后将自动加载影视内容',
        url: _detectedCaptchaUrl!,
        colType: ArticleColType.richText,
        extra: {
          'isCaptchaShield': true,
          'captchaUrl': _detectedCaptchaUrl!,
          'ruleTitle': rule.title,
        },
      );
      if (_resultItems.isNotEmpty && _resultItems.first.colType == ArticleColType.input) {
        _resultItems.insert(1, shieldItem);
      } else {
        _resultItems.insert(0, shieldItem);
      }
    }
  }

  Future<void> executePreRule({bool force = false}) async {
    if (_preRuleExecuted && !force) return;
    if (rule.preRule == null || rule.preRule!.trim().isEmpty) {
      _preRuleExecuted = true;
      return;
    }

    final preCode = JsCodeSanitizer.cleanJsCodePrefix(rule.preRule!);
    if (preCode.isEmpty) {
      _preRuleExecuted = true;
      return;
    }

    try {
      final sanitized = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(preCode));
      jsRuntime.evaluate('''
        global.__preRuleSource = $sanitized;
        try {
          (0, eval)($sanitized);
        } catch(e) {
          try {
            var errMsg = (e && (e.stack || e.message)) ? (e.stack || e.message) : String(e);
            sendMessage('__native_log', 'preRule 执行异常: ' + errMsg);
          } catch(_) {}
        }
        null;
      ''');
      _preRuleExecuted = true;
    } catch (e) {
      debugPrint('[HikerJsEngine] preRule 执行异常: $e');
    }
  }

  Future<String?> evaluateRaw(String rawCode) async {
    final code = JsCodeSanitizer.cleanJsCodePrefix(rawCode);
    final evalRes = jsRuntime.evaluate(code);
    return evalRes.stringResult;
  }

  Future<List<RuleItem>> executeHome() async => executeCode(rule.findRule ?? '');

  Future<List<RuleItem>> executeCode(String rawCode, {bool fromAction = false}) async {
    if (!_preRuleExecuted) await executePreRule();

    final codeStr = rawCode.trim();
    if (HikerSelectorExecutor.isSelectorRule(codeStr)) {
      return await HikerSelectorExecutor(
        rule: rule,
        preloadedHtml: _preloadedHtml,
        preloadedUrl: _preloadedUrl,
        jsRuntime: jsRuntime,
      ).execute(codeStr);
    }

    var code = JsCodeSanitizer.cleanJsCodePrefix(codeStr);
    if (code.isEmpty) return [];

    _resultItems.clear();
    collectedUiActions.clear();
    if (_resultCompleter.isCompleted) {
      _resultCompleter = Completer<List<RuleItem>>();
    }

    _clearModuleCaches();
    code = JsCodeSanitizer.healParameterRedefinitions(code);
    code = JsCodeSanitizer.sanitizeCodeBeforeEval(code);
    if (code.isEmpty) return [];

    final bool hasTopReturn = JsCodeSanitizer.hasTopLevelReturn(code);
    final String evalExpr = hasTopReturn
        ? '(function() {\n$code\n})()'
        : 'eval.call(global, ${JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(code))})';

    final fallbackPageListJson =
        JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(jsonEncode(_parsedPageList)));

    try {
      final evalRet = jsRuntime.evaluate('''
        (function(global) {
          if (typeof global.setResult !== 'function') {
            global.setResult = function(data) {
              global.d = Array.isArray(data) ? data : [data];
              sendMessage('__postResult', JSON.stringify(global.d));
            };
          }
          if (typeof global.setPreResult !== 'function') {
            global.setPreResult = function(data) {
              global.d_ = Array.isArray(data) ? data : [data];
              sendMessage('__postResult', JSON.stringify(global.d_));
            };
          }
          if (typeof global.setHomeResult !== 'function') global.setHomeResult = global.setResult;
          var setResult = global.setResult;
          var setPreResult = global.setPreResult;
          var setHomeResult = global.setHomeResult;
          if (typeof window !== 'undefined') {
            window.setResult = global.setResult;
            window.setPreResult = global.setPreResult;
            window.setHomeResult = global.setHomeResult;
          }
          var setPageParams = global.setPageParams || function() {};
          var getPageParams = global.getPageParams || function(k, d) { return d; };
          var setPageTitle = global.setPageTitle || function() {};
          var setPagePicUrl = global.setPagePicUrl || function() {};
          var back = global.back || function(refresh) {
            sendMessage('__native_back', JSON.stringify({ refresh: !!refresh }));
          };
          var refreshPage = global.refreshPage || function(isEmpty) {
            sendMessage('__native_refreshPage', JSON.stringify({ isEmpty: !!isEmpty }));
          };

          try {
            var g = (typeof globalThis !== 'undefined') ? globalThis : (typeof global !== 'undefined' ? global : this);
            if (!g.MY_RULE || typeof g.MY_RULE !== 'object') g.MY_RULE = {};
            if (!Array.isArray(g.MY_RULE.pageList) || g.MY_RULE.pageList.length === 0) {
              try {
                var __fbList = JSON.parse($fallbackPageListJson);
                g.MY_RULE.pageList = Array.isArray(__fbList) ? __fbList : [];
              } catch (_) {
                if (!Array.isArray(g.MY_RULE.pageList)) g.MY_RULE.pageList = [];
              }
            }
            if (!Array.isArray(g.MY_RULE.pages)) g.MY_RULE.pages = g.MY_RULE.pageList;
            global.MY_RULE = g.MY_RULE;

            if (!g.MY_TYPE) g.MY_TYPE = 'home';
            var MY_TYPE = g.MY_TYPE;
            var KEY = (typeof g.KEY !== 'undefined') ? g.KEY : (typeof g.input !== 'undefined' ? g.input : '');
            var MY_URL = (typeof g.MY_URL !== 'undefined') ? g.MY_URL : '';
            var MY_PAGE = (typeof g.MY_PAGE !== 'undefined') ? g.MY_PAGE : 1;
            var MY_HOME = (typeof g.MY_HOME !== 'undefined') ? g.MY_HOME : '';
            var input = (typeof g.input !== 'undefined') ? g.input : '';
            var params = (typeof g.MY_PARAMS !== 'undefined') ? g.MY_PARAMS : {};

            global.__hasSetResult = false;
            global.__uiActions = [];
            d = [];

            var __ret = $evalExpr;
            if (typeof __ret === 'function') {
              try { __ret = __ret(); } catch (_) {}
            }
            sendMessage('__native_log', '__ret 求值完成: 类型=' + typeof __ret + ', 值=' + String(__ret));

            if (global.__hasSetResult) {
              if (global.__uiActions && global.__uiActions.length > 0 && Array.isArray(global.d) && global.d.length > 0) {
                sendMessage('__postResult', JSON.stringify(global.d));
              }
              return;
            }

            // 核心对齐：如果 __ret 为 HikerUrlBuilder（具有 __hikerUrl 或 actions 链），自动解包为其 DSL 序列化字符串
            if (__ret && typeof __ret === 'object' && (__ret.__hikerUrl || (Array.isArray(__ret.actions) && typeof __ret.url === 'string')) && typeof __ret.toString === 'function') {
              try {
                __ret = String(__ret.toString());
              } catch (_) {}
            }

            var usePageItems = !$fromAction || global.__uiActions.length === 0;
            if (Array.isArray(__ret) && __ret.length > 0) {
              setResult(__ret);
            } else if (usePageItems && Array.isArray(d) && d.length > 0) {
              setResult(d);
            } else if (usePageItems && Array.isArray(global.d) && global.d.length > 0) {
              setResult(global.d);
            } else if (__ret && typeof __ret === 'object' && ((Array.isArray(__ret.urls) && __ret.urls.length > 0) ||
                ($fromAction && typeof __ret.url === 'string' && __ret.headers))) {
              var __payloadStr = JSON.stringify(__ret);
              setResult([{ title: __payloadStr, url: __payloadStr, col_type: 'text_1' }]);
            } else if (__ret && typeof __ret === 'object' && (Array.isArray(__ret.data) || Array.isArray(__ret.list) || __ret.title || __ret.url)) {
              setResult(__ret);
            } else if (typeof __ret === 'string' && __ret.length > 0 && __ret.trim() !== 'hiker://empty') {
              setResult([{ title: __ret, url: __ret, col_type: 'text_1' }]);
            } else {
              sendMessage('__postResult', '[]');
            }
          } catch(e) {
            try {
              var errMsg = (e && (e.message || (typeof e === 'string' ? e : ''))) || String(e || '脚本执行异常');
              var errStack = (e && e.stack) ? ('\\n' + String(e.stack).slice(0, 600)) : '';
              var errDesc = (e && e.lineNumber) ? ('位置: 第 ' + e.lineNumber + ' 行') : '请检查网络连接或规则脚本';
              sendMessage('__native_log', '执行报错: ' + errMsg + errStack);
              setResult([{
                title: '⚠️ 规则执行异常: ' + errMsg,
                col_type: 'long_text',
                desc: errDesc + errStack
              }]);
            } catch(_) {}
          }
        })(typeof globalThis !== 'undefined' ? globalThis : (typeof window !== 'undefined' ? window : this));
      ''');

      if (evalRet.isError) {
        final errText = evalRet.stringResult.trim().isNotEmpty
            ? evalRet.stringResult.trim()
            : '脚本编译或执行异常';
        debugPrint('[HikerJsEngine][${rule.title}] EVAL ERROR: $errText');
        if (_resultItems.isEmpty) {
          _resultItems.add(RuleItem(
            title: '⚠️ 规则执行异常',
            colType: ArticleColType.longText,
            desc: errText.length > 600 ? '${errText.substring(0, 600)}...' : errText,
            url: 'hiker://empty',
          ));
        }
        if (!_resultCompleter.isCompleted) {
          _resultCompleter.complete(_resultItems);
        }
      }

      if (isCancelled?.call() ?? false) return [];
      await _resultCompleter.future.timeout(
        const Duration(seconds: 12),
        onTimeout: () => _resultItems,
      );

      await Future.delayed(const Duration(milliseconds: 30));
      return List<RuleItem>.from(_resultItems);
    } catch (e) {
      debugPrint('[HikerJsEngine][${rule.title}] executeCode 捕获顶层异常: $e');
      return _resultItems;
    }
  }

  void _clearModuleCaches() {
    try {
      jsRuntime.evaluate('''
        (function() {
          var g = (typeof globalThis !== 'undefined') ? globalThis : (typeof global !== 'undefined' ? global : this);
          if (g && g.__moduleCache) {
            delete g.__moduleCache["Main"];
            delete g.__moduleCache["main"];
            delete g.__moduleCache["sou"];
            delete g.__moduleCache["search"];
            delete g.__moduleCache["home"];
          }
        })();
      ''');
    } catch (_) {}
  }

  void dispose() => unawaited(close());

  Future<void> close() {
    final existing = _disposal;
    if (existing != null) return existing;
    _isDisposed = true;
    _domBridge.htmlParser.clear();
    return _disposal = Future<void>.delayed(const Duration(milliseconds: 150), () {
      try {
        jsRuntime.dispose();
      } catch (_) {}
    });
  }

  /// 分发生命周期事件通知沙箱
  void dispatchLifecycleEvent(String event) {
    if (_isDisposed) return;
    try {
      final safeEvent = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(event));
      jsRuntime.evaluate('''
        (function() {
          try {
            var g = typeof globalThis !== 'undefined' ? globalThis : (typeof window !== 'undefined' ? window : this);
            if (g && typeof g.__dispatchLifecycleEvent === 'function') {
              g.__dispatchLifecycleEvent($safeEvent);
            }
          } catch (_) {}
        })();
      ''');
    } catch (_) {}
  }

  /// 静态代理：移除代码前缀的 `js:` 标识
  static String cleanJsCodePrefix(String code) => JsCodeSanitizer.cleanJsCodePrefix(code);

  /// 静态代理：更新变量内存首存缓存
  static void updateVarMemoryCache(String key, String value, [String? ruleTitle]) =>
      HikerStorageBridge.updateVarMemoryCache(key, value, ruleTitle);

  /// 静态代理：读取变量内存首存缓存
  static String getMyVar(String key, [String defaultVal = '', String? ruleTitle]) =>
      HikerStorageBridge.getMyVar(key, defaultVal, ruleTitle);
}

/// 通用中立别名，支持未来去 Hiker 特异化改造
typedef JsEngine = HikerJsEngine;
typedef RuleEngine = HikerJsEngine;
