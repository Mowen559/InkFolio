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
import 'builtin_meta_templates.dart';
import 'hiker_network_bridge.dart';
import 'hiker_ui_actions.dart';
import 'sandbox/hiker_crypto_bridge.dart';
import 'sandbox/hiker_dom_bridge.dart';
import 'sandbox/hiker_dsl_builder.dart';
import 'sandbox/hiker_module_loader.dart';
import 'sandbox/hiker_sandbox_kernel.dart';
import 'sandbox/hiker_selector_executor.dart';
import 'sandbox/hiker_shim_bridge.dart';
import 'sandbox/hiker_storage_bridge.dart';

/// 海阔视界移动端跨平台 JavaScript 运行时沙箱门面 (HikerJsEngine Facade)
///
/// 门面中枢协调底层 QuickJS 运行时实例与各个专用 Bridge：
/// - HikerCryptoBridge: 加解密套件 (MD5, SHA, Base64, AES, RSA)
/// - HikerDomBridge: DOM 与 XPath 解析
/// - HikerStorageBridge: 内存与 SQLite 双写变量及状态缓存
/// - HikerDslBuilder: 规则 DSL 链式语法与 URL 构造
/// - HikerSelectorExecutor: 复合选择器规则执行
/// - HikerSandboxKernel: 基础运行时微内核环境
/// - HikerShimBridge: 通用垫片装载
/// - HikerModuleLoader: 模块化加载器
class HikerJsEngine {
  /// 实时更新常驻内存变量缓存 (对齐 PC 端 HostAdapter 内存变量单例)
  static void updateVarMemoryCache(String key, String value, [String? ruleTitle]) {
    HikerStorageBridge.updateVarMemoryCache(key, value, ruleTitle);
  }

  /// 清除海阔 JS 规则前缀标识 (.js:, js:, rule= 等)
  static String cleanJsCodePrefix(String raw) => HikerDslBuilder.cleanJsCodePrefix(raw);

  /// 检测响应体是否命中站点安全验证 (MacCMS / Cloudflare / cdndefend / WAF 验证码拦截盾)
  static bool _isCaptchaOrWafResponse(String body) {
    if (body.isEmpty) return false;
    final lower = body.toLowerCase();
    return lower.contains('系统安全验证') ||
        lower.contains('mac_verify') ||
        lower.contains('请输入5位验证码') ||
        lower.contains('请先验证是真人') ||
        lower.contains('captcha.php?type=') ||
        lower.contains('cf-browser-verification') ||
        lower.contains('cf_clearance') ||
        lower.contains('challenge-form') ||
        lower.contains('turnstile') ||
        lower.contains('ddos-guard') ||
        lower.contains('just a moment...') ||
        lower.contains('attention required! | cloudflare') ||
        lower.contains('5秒盾') ||
        lower.contains('安全身份防爬验证') ||
        lower.contains('cdndefend') ||
        lower.contains('verifying your browser') ||
        lower.contains('checking your browser');
  }

  late final JavascriptRuntime jsRuntime;
  final HikerRule rule;

  final _domBridge = HikerDomBridge();
  final List<RuleItem> _resultItems = [];
  final List<HikerUiAction> collectedUiActions = [];

  Completer<List<RuleItem>> _resultCompleter = Completer<List<RuleItem>>();

  Function(HikerUiAction action)? onUiAction;
  Function(List<RuleItem> items)? onInitialResult;
  VoidCallback? onRefresh;
  Function(bool refresh)? onBack;
  Function(String key, String value)? onVarChanged;
  Function(String title)? onPageTitleChanged;
  Function(String picUrl)? onPagePicUrlChanged;

  Map<String, dynamic> pageParams = {};
  final Map<String, String> _subPages = {};
  final Map<String, dynamic> _rawPages = {};
  final List<Map<String, dynamic>> _parsedPageList = [];

  Map<String, String> _preloadedVars = {};
  String _preloadedHtml = '';
  String _preloadedUrl = '';

  String get preloadedHtml => _preloadedHtml;
  String get preloadedUrl => _preloadedUrl;

  String? _detectedCaptchaUrl;
  String? _detectedCaptchaHost;
  String? get detectedCaptchaUrl => _detectedCaptchaUrl;
  String? get detectedCaptchaHost => _detectedCaptchaHost;

  bool _isDisposed = false;
  bool _preRuleExecuted = false;

  final HikerRule? Function(String title)? findInstalledRule;
  final Future<void> Function(String key, String? value)? persistVariable;
  final String Function(String url, Map<String, dynamic> options)? webViewFetch;

  final ({String crypto, String shims, String template})? assets;
  final String? ruleFilesDirectory;
  final bool Function()? isCancelled;
  Future<void>? _disposal;

  HikerJsEngine({
    required this.rule,
    this.findInstalledRule,
    this.persistVariable,
    this.webViewFetch,
    this.assets,
    this.ruleFilesDirectory,
    this.isCancelled,
  }) {
    jsRuntime = getJavascriptRuntime(xhr: false);
    _initSubPages();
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

    final safeCode = ruleCode != null ? _transformSubPageRule(path, name, ruleCode) : null;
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

  static String _transformSubPageRule(String path, String? name, String rawCode) {
    var code = rawCode;
    final isEng = path == 'eng' || name == 'eng' || name == '引擎';
    final isUi = path == 'ui' || name == 'ui' || name == '界面';
    final isSou = path == 'sou' || name == 'sou' || name == '搜索';

    if (isEng && !code.contains('playc: {}')) {
      try {
        code = 'var C = (typeof C !== "undefined" && C && typeof C === "object") ? C : { cats: [], type: "", playc: {} };\n$code';
        code = code.replaceAllMapped(
          RegExp(r'function\s+([a-zA-Z0-9_$]+)\s*\(\s*C\b([^)]*)\)\s*\{'),
          (m) => 'function ${m.group(1)}(C${m.group(2)}) { C = (typeof C !== "undefined" && C && typeof C === "object") ? C : { cats: [], type: "", playc: {} };',
        );
        code = code.replaceAllMapped(
          RegExp(r'\bC\.(cats|type|filters|host|render|drender|playc|ref|kind)\b'),
          (m) {
            final prop = m.group(1);
            if (prop == 'cats') return '((C && C.cats) || [])';
            if (prop == 'type') return '((C && C.type) || "")';
            if (prop == 'playc') return '((C && C.playc) || {})';
            return '((C && C.$prop) || undefined)';
          },
        );
      } catch (_) {}
    }

    if (isUi && !code.contains('__ui_home')) {
      try {
        code = code.replaceFirst('function home()', 'var __ui_home = function home()');
        code = code.replaceFirst(
          r'$.exports = { home: home,',
          r'$.exports = { home: (typeof __ui_home === "function" ? __ui_home : home),',
        );
      } catch (_) {}
    }

    if (isSou && code.contains('item.show[2]')) {
      code = code.replaceAll('item.show[2]', '((item.show && item.show[2]) || "")');
    }

    if (code.contains('marks.length') && code.contains('return out;')) {
      final duplicateBlockPattern = RegExp(
        r'return\s+out;\s*\}\s*for\s*\(\s*var\s+i\s*=\s*0;\s*i\s*<\s*marks\.length[\s\S]*?return\s+out;\s*\}',
      );
      if (duplicateBlockPattern.hasMatch(code)) {
        code = code.replaceFirstMapped(duplicateBlockPattern, (_) => 'return out;\n}');
      }
    }

    return code;
  }

  static String _sanitizeJsonForJs(String jsonStr) {
    return jsonStr
        .replaceAll('\u0000', '')
        .replaceAll('\u2028', r'\u2028')
        .replaceAll('\u2029', r'\u2029');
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

    _preloadedUrl = currentUrl;
    _preloadedHtml = initialHtml ?? '';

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
    };

    final effectiveMyType = (myType.trim().isNotEmpty)
        ? myType.trim()
        : (currentUrl.contains('search') ? 'search' : 'home');

    // Step 1: 组装全局环境变量与基础 API 脚本
    final envScript = HikerSandboxKernel.buildEnvironmentScript(
      ruleJson: _sanitizeJsonForJs(jsonEncode(safeRuleMap)),
      pageListJson: _sanitizeJsonForJs(jsonEncode(jsonEncode(_parsedPageList))),
      currentUrlJson: _sanitizeJsonForJs(jsonEncode(currentUrl)),
      page: page,
      myCateJson: _sanitizeJsonForJs(jsonEncode(myCate)),
      inputJson: _sanitizeJsonForJs(jsonEncode(input)),
      keywordJson: _sanitizeJsonForJs(jsonEncode(keyword)),
      myTypeJson: _sanitizeJsonForJs(jsonEncode(effectiveMyType)),
      myIndex: myIndex,
      ruleUrlJson: _sanitizeJsonForJs(jsonEncode(rule.url)),
      defaultUaJson: _sanitizeJsonForJs(jsonEncode(AppHttpClient.defaultUa)),
      myParamsJson: _sanitizeJsonForJs(jsonEncode(paramsMap)),
      htmlJson: _sanitizeJsonForJs(jsonEncode(_preloadedHtml)),
      varCacheJson: _sanitizeJsonForJs(jsonEncode(_preloadedVars)),
      preloadedUrlJson: _sanitizeJsonForJs(jsonEncode(_preloadedUrl)),
    );

    final initEvalRet = jsRuntime.evaluate(envScript);
    if (initEvalRet.isError) {
      debugPrint('[HikerJsEngine] envScript ERROR: ${initEvalRet.stringResult}');
    }

    // Step 2: 注入通用核心垫片
    await HikerShimBridge.injectUniversalShims(jsRuntime, assets: assets);

    // Step 3: 执行 preRule
    await executePreRule();

    // Step 4: 注入模块加载器
    HikerModuleLoader.inject(
      jsRuntime,
      subPages: _subPages,
      rawPages: _rawPages,
      evalPrivateKeys: RuleKeyVaultService.instance.evalPrivateKeys,
    );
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

    jsRuntime.onMessage('__native_fetchWebView', (dynamic args) {
      final map = _safeMap(args);
      final url = map?['url'];
      if (_isDisposed || url is! String || url.isEmpty) return '';
      final options = _safeMap(map?['options']) ?? {};
      return webViewFetch?.call(url, options) ?? '';
    });

    jsRuntime.onMessage('__native_uiAction', (dynamic args) {
      try {
        final map = _safeMap(args);
        if (map == null) return null;
        final act = HikerUiAction.fromJson(map);
        collectedUiActions.add(act);
        onUiAction?.call(act);
      } catch (e) {
        debugPrint('[HikerJsEngine] parse uiAction error: $e');
      }
      return null;
    });

    jsRuntime.onMessage('__native_refreshPage', (dynamic _) {
      onRefresh?.call();
      return null;
    });

    jsRuntime.onMessage('__native_back', (dynamic args) {
      bool refresh = false;
      try {
        if (args is String && args.isNotEmpty) {
          final m = jsonDecode(args);
          refresh = m['refresh'] == true;
        }
      } catch (_) {}
      onBack?.call(refresh);
      return null;
    });

    jsRuntime.onMessage('__native_setPageParams', (dynamic args) {
      if (_isDisposed) return null;
      final m = _safeMap(args);
      if (m != null) pageParams = m;
      return null;
    });

    jsRuntime.onMessage('__native_setPageTitle', (dynamic args) {
      if (_isDisposed) return null;
      final title = args?.toString() ?? '';
      if (title.isNotEmpty) onPageTitleChanged?.call(title);
      return null;
    });

    jsRuntime.onMessage('__native_setPagePicUrl', (dynamic args) {
      if (_isDisposed) return null;
      final pic = args?.toString() ?? '';
      if (pic.isNotEmpty) onPagePicUrlChanged?.call(pic);
      return null;
    });

    _registerRuleLookupChannels();
    _registerFileSystemChannels();
    _registerPostResultChannel();
    _registerNetworkChannels();
    _registerSystemChannels();
  }

  void _registerRuleLookupChannels() {
    jsRuntime.onMessage('__native_getRuleByTitle', (dynamic args) {
      if (_isDisposed) return '';
      final queryTitle = args?.toString().trim() ?? '';
      if (queryTitle.isEmpty) return '';
      if (queryTitle == rule.title) {
        return jsonEncode({'title': rule.title, 'url': rule.url, 'find_rule': rule.findRule ?? ''});
      }
      final cached = findInstalledRule?.call(queryTitle) ?? AppDatabase.getCachedRuleByTitle(queryTitle);
      if (cached != null) {
        return jsonEncode({'title': cached.title, 'url': cached.url, 'find_rule': cached.findRule ?? ''});
      }
      final builtin = BuiltinMetaTemplateRegistry.instance.findTemplate(queryTitle);
      if (builtin != null) {
        return jsonEncode({'title': builtin.title, 'url': builtin.url, 'find_rule': builtin.findRule ?? ''});
      }
      return '';
    });

    jsRuntime.onMessage('__native_getPageByRuleAndPath', (dynamic args) {
      if (_isDisposed) return '';
      final map = _safeMap(args);
      if (map == null) return '';
      final ruleTitle = map['rule']?.toString().trim() ?? '';
      final pagePath = map['path']?.toString().trim() ?? '';
      if (pagePath.isEmpty) return '';

      if (ruleTitle.isEmpty || ruleTitle == rule.title) {
        final localCode = _findPageCodeFromJson(rule.pages, pagePath);
        if (localCode.isNotEmpty) return localCode;
      }

      if (ruleTitle.isNotEmpty && ruleTitle != rule.title) {
        final cached = findInstalledRule?.call(ruleTitle) ?? AppDatabase.getCachedRuleByTitle(ruleTitle);
        if (cached != null) {
          final cachedCode = _findPageCodeFromJson(cached.pages, pagePath);
          if (cachedCode.isNotEmpty) return cachedCode;
        }
      }

      final effectiveRule = ruleTitle.isNotEmpty ? ruleTitle : '模板·Q';
      final builtinCode = BuiltinMetaTemplateRegistry.instance.findPageCode(effectiveRule, pagePath);
      if (builtinCode != null && builtinCode.isNotEmpty) return builtinCode;

      if (effectiveRule != '模板·Q') {
        return BuiltinMetaTemplateRegistry.instance.findPageCode('模板·Q', pagePath) ?? '';
      }
      return '';
    });

    jsRuntime.onMessage('__native_getPageObjectByRuleAndPath', (dynamic args) {
      if (_isDisposed) return '';
      final map = _safeMap(args);
      if (map == null) return '';
      final ruleTitle = map['rule']?.toString().trim() ?? '';
      final pagePath = map['path']?.toString().trim() ?? '';
      if (pagePath.isEmpty) return '';

      final effectiveRule = ruleTitle.isNotEmpty ? ruleTitle : '模板·Q';
      final pageObj = BuiltinMetaTemplateRegistry.instance.findPageObject(effectiveRule, pagePath);
      return pageObj != null ? jsonEncode(pageObj) : '';
    });
  }

  String _findPageCodeFromJson(String? pagesJson, String pagePath) {
    if (pagesJson == null || pagesJson.isEmpty) return '';
    try {
      final list = jsonDecode(pagesJson);
      if (list is List) {
        for (final p in list) {
          if (p is Map && (p['path'] == pagePath || p['name'] == pagePath || p['title'] == pagePath)) {
            return p['rule']?.toString() ?? '';
          }
        }
      }
    } catch (_) {}
    return '';
  }

  void _registerFileSystemChannels() {
    jsRuntime.onMessage('__native_getPath', (dynamic args) {
      if (_isDisposed) return '';
      final target = _resolveHikerFile(args?.toString() ?? '');
      return target != null ? Uri.file(target.path).toString() : '';
    });

    jsRuntime.onMessage('__native_writeFile', (dynamic args) {
      if (_isDisposed) return false;
      try {
        final map = _safeMap(args);
        if (map == null) return false;
        final target = _resolveHikerFile(map['path']?.toString() ?? '');
        if (target == null) return false;
        target.parent.createSync(recursive: true);
        target.writeAsStringSync(map['content']?.toString() ?? '');
        return true;
      } catch (_) {
        return false;
      }
    });

    jsRuntime.onMessage('__native_readFile', (dynamic args) {
      if (_isDisposed) return '';
      final target = _resolveHikerFile(args?.toString() ?? '');
      return (target != null && target.existsSync()) ? target.readAsStringSync() : '';
    });

    jsRuntime.onMessage('__native_fileExist', (dynamic args) {
      if (_isDisposed) return false;
      final target = _resolveHikerFile(args?.toString() ?? '');
      return target != null && target.existsSync();
    });

    jsRuntime.onMessage('__native_deleteFile', (dynamic args) {
      if (_isDisposed) return false;
      final target = _resolveHikerFile(args?.toString() ?? '');
      if (target != null && target.existsSync()) target.deleteSync();
      return true;
    });
  }

  void _registerPostResultChannel() {
    jsRuntime.onMessage('__postResult', (dynamic args) {
      try {
        dynamic data = args;
        if (data is String && data.trim().isNotEmpty) {
          try { data = jsonDecode(data); } catch (_) {}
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
    final hasShieldItem = _resultItems.any((it) =>
        RegExp(r'(?:盾|Cookie失效|安全验证|重新验证|首次使用.*验证|拖动滑块|人机验证)', caseSensitive: false)
            .hasMatch(it.title));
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

  void _registerNetworkChannels() {
    jsRuntime.onMessage('__native_fetch_sync', (dynamic args) {
      if (isCancelled?.call() ?? false) return '';
      try {
        final map = _safeMap(args);
        if (map == null) return '';
        final rawUrl = map['url']?.toString() ?? '';
        if (rawUrl.isEmpty) return '';

        final hikerResolved = _resolveHikerProtocolSync(rawUrl);
        if (hikerResolved != null) return hikerResolved;

        final resp = HikerNetworkBridge.executeFetchSync(
          rawUrl: rawUrl,
          method: map['method']?.toString(),
          headers: map['headers'] is Map ? Map<String, dynamic>.from(map['headers']) : null,
          body: map['body'],
          timeoutMs: (map['timeout'] is num) ? (map['timeout'] as num).toInt() : null,
          withHeaders: map['withHeaders'] == true,
          fallbackUa: rule.ua != null && rule.ua!.isNotEmpty ? rule.ua! : AppHttpClient.defaultUa,
          ruleTitle: rule.title,
          cookieJarDirectory: ruleFilesDirectory,
          preloadedCookie: _preloadedVars['${rule.title}@cookie'] ?? _preloadedVars['cookie'],
        );

        if (_isCaptchaOrWafResponse(resp)) {
          final uri = Uri.tryParse(rawUrl);
          _detectedCaptchaHost = uri?.host.toLowerCase();
          _detectedCaptchaUrl = rawUrl;
        }

        return resp;
      } catch (e) {
        debugPrint('[HikerJsEngine] __native_fetch_sync error: $e');
        return '';
      }
    });

    jsRuntime.onMessage('__native_fetch', (dynamic args) {
      Future(() async {
        try {
          if (_isDisposed) return;
          final map = _safeMap(args);
          if (map == null) return;
          final reqId = map['reqId']?.toString() ?? '';
          final url = map['url']?.toString() ?? '';
          final hikerResolved = _resolveHikerProtocolSync(url);
          if (hikerResolved != null) {
            final safeResponse = _sanitizeJsonForJs(jsonEncode(hikerResolved));
            jsRuntime.evaluate('global.__resolveRequest("$reqId", $safeResponse);');
            return;
          }

          final method = (map['method'] ?? 'GET').toString();
          final headers = map['headers'] is Map ? Map<String, dynamic>.from(map['headers']) : null;
          final body = map['body'];
          final timeout = (map['timeout'] is num) ? (map['timeout'] as num).toInt() : 12000;

          final responseText = await AppHttpClient.instance.fetchText(
            url,
            method: method,
            headers: headers,
            data: body,
            timeoutMs: timeout,
          );

          if (_isCaptchaOrWafResponse(responseText)) {
            final uri = Uri.tryParse(url);
            _detectedCaptchaHost = uri?.host.toLowerCase();
            _detectedCaptchaUrl = url;
          }

          final safeResponse = _sanitizeJsonForJs(jsonEncode(responseText));
          jsRuntime.evaluate('global.__resolveRequest("$reqId", $safeResponse);');
        } catch (e) {
          final map = _safeMap(args);
          final reqId = map?['reqId']?.toString() ?? '';
          final safeErr = _sanitizeJsonForJs(jsonEncode(e.toString()));
          jsRuntime.evaluate('global.__rejectRequest("$reqId", $safeErr);');
        }
      });
      return null;
    });
  }

  void _registerSystemChannels() {
    jsRuntime.onMessage('__native_log', (dynamic args) {
      final msg = args?.toString() ?? '';
      debugPrint('[HikerJsEngine][${rule.title}] LOG: $msg');
      return null;
    });

    jsRuntime.onMessage('__native_toast', (dynamic args) {
      final msg = args?.toString() ?? '';
      debugPrint('[HikerToast][${rule.title}] $msg');
      return null;
    });

    jsRuntime.onMessage('__native_showLoading', (dynamic _) => null);
    jsRuntime.onMessage('__native_hideLoading', (dynamic _) => null);
    jsRuntime.onMessage('__native_alert', (dynamic _) => null);

    jsRuntime.onMessage('__native_getSecret', (dynamic args) {
      try {
        final serviceKey = args?.toString() ?? '';
        final creds = RuleKeyVaultService.instance.getServiceCredentials(serviceKey);
        if (creds != null) return jsonEncode(creds);
        final s = RuleKeyVaultService.instance.getService(serviceKey);
        return s != null ? jsonEncode(s.extra) : '{}';
      } catch (_) {
        return '{}';
      }
    });
  }

  File? _resolveHikerFile(String rawPath) {
    var rel = rawPath.trim();
    if (rel.isEmpty) return null;
    if (rel.startsWith('hiker://files/')) {
      rel = rel.substring('hiker://files/'.length);
    } else if (rel.startsWith('file://')) {
      try {
        final uri = Uri.parse(rel);
        if (uri.scheme == 'file') return File(uri.toFilePath(windows: Platform.isWindows));
      } catch (_) {}
      rel = rel.replaceFirst(RegExp(r'^file://+'), '');
    }
    rel = rel.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
    final segments = rel.split('/').where((s) => s.isNotEmpty && s != '.' && s != '..').toList();
    if (segments.isEmpty) return null;
    final rootDir = Directory(ruleFilesDirectory ?? '${Directory.systemTemp.path}${Platform.pathSeparator}deepcloud_hiker_files');
    return File('${rootDir.path}${Platform.pathSeparator}${segments.join(Platform.pathSeparator)}');
  }

  String? _resolveHikerProtocolSync(String rawUrl) {
    if (!rawUrl.startsWith('hiker://')) return null;
    if (rawUrl == 'hiker://empty') return '';

    if (rawUrl.startsWith('hiker://page/')) {
      final pagePart = rawUrl.substring('hiker://page/'.length);
      final qIdx = pagePart.indexOf('?');
      final cleanPath = (qIdx != -1 ? pagePart.substring(0, qIdx) : pagePart).split('#')[0].trim();
      String? targetRuleTitle;
      if (qIdx != -1) {
        final pairs = pagePart.substring(qIdx + 1).split('&');
        for (final pair in pairs) {
          final kv = pair.split('=');
          if (kv.length >= 2 && kv[0] == 'rule') targetRuleTitle = Uri.decodeComponent(kv.sublist(1).join('='));
        }
      }

      if (targetRuleTitle == null || targetRuleTitle.isEmpty || targetRuleTitle == rule.title) {
        final pageObj = _parsedPageList.firstWhere(
          (p) => p['path'] == cleanPath || p['name'] == cleanPath,
          orElse: () => {},
        );
        if (pageObj.isNotEmpty) return jsonEncode(pageObj);
      }

      final effectiveRule = (targetRuleTitle != null && targetRuleTitle.isNotEmpty)
          ? targetRuleTitle
          : (rule.title.isNotEmpty ? rule.title : '模板·Q');
      final metaObj = BuiltinMetaTemplateRegistry.instance.findPageObject(effectiveRule, cleanPath);
      return metaObj != null ? jsonEncode(metaObj) : '';
    }

    if (rawUrl.startsWith('hiker://files/')) {
      final target = _resolveHikerFile(rawUrl);
      if (target != null && target.existsSync()) {
        try { return target.readAsStringSync(); } catch (_) {}
      }
      return '';
    }

    return null;
  }

  Future<void> executePreRule({bool force = false}) async {
    if (_preRuleExecuted && !force) return;
    if (rule.preRule == null || rule.preRule!.trim().isEmpty) {
      _preRuleExecuted = true;
      return;
    }

    String preCode = rule.preRule!.trim();
    if (preCode.startsWith('js:')) preCode = preCode.substring(3).trim();
    if (preCode.isEmpty) {
      _preRuleExecuted = true;
      return;
    }

    try {
      final sanitized = _sanitizeJsonForJs(jsonEncode(preCode));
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
    String code = rawCode.trim();
    if (code.startsWith('js:')) code = code.substring(3).trim();
    final evalRes = jsRuntime.evaluate(code);
    return evalRes.stringResult;
  }

  Future<List<RuleItem>> executeHome() async => executeCode(rule.findRule ?? '');

  Future<List<RuleItem>> executeCode(String rawCode, {bool fromAction = false}) async {
    if (!_preRuleExecuted) await executePreRule();

    String code = rawCode.trim();
    if (HikerSelectorExecutor.isSelectorRule(code)) {
      return await HikerSelectorExecutor(
        rule: rule,
        preloadedHtml: _preloadedHtml,
        preloadedUrl: _preloadedUrl,
        jsRuntime: jsRuntime,
      ).execute(code);
    }

    code = cleanJsCodePrefix(code);
    if (code.isEmpty) return [];

    _resultItems.clear();
    collectedUiActions.clear();
    if (_resultCompleter.isCompleted) {
      _resultCompleter = Completer<List<RuleItem>>();
    }

    _clearModuleCaches();
    code = _healParameterRedefinitions(code);

    final bool hasTopReturn = _hasTopLevelReturn(code);
    final String evalExpr = hasTopReturn
        ? '(function() {\n$code\n})()'
        : 'eval.call(global, ${_sanitizeJsonForJs(jsonEncode(code))})';

    final fallbackPageListJson = _sanitizeJsonForJs(jsonEncode(jsonEncode(_parsedPageList)));

    try {
      final evalRet = jsRuntime.evaluate('''
        (function() {
          var setResult = global.setResult || function(data) {
            global.d = Array.isArray(data) ? data : [data];
            sendMessage('__postResult', JSON.stringify(global.d));
          };
          var setPreResult = global.setPreResult || function(data) {
            global.d_ = Array.isArray(data) ? data : [data];
            sendMessage('__postResult', JSON.stringify(global.d_));
          };
          var setHomeResult = global.setHomeResult || setResult;
          var setPageParams = global.setPageParams || function() {};
          var getPageParams = global.getPageParams || function(k, d) { return d; };
          var setPageTitle = global.setPageTitle || function() {};
          var setPagePicUrl = global.setPagePicUrl || function() {};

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

            if (global.__hasSetResult) {
              if (global.__uiActions && global.__uiActions.length > 0 && Array.isArray(global.d) && global.d.length > 0) {
                sendMessage('__postResult', JSON.stringify(global.d));
              }
              return;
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
            var errMsg = (e && (e.message || (typeof e === 'string' ? e : ''))) || '脚本执行异常';
            var errStack = (e && e.stack) ? (' ' + e.stack) : '';
            var errDesc = (e && e.lineNumber) ? ('位置: 第 ' + e.lineNumber + ' 行') : '请检查网络连接或规则脚本';
            sendMessage('__native_log', '执行报错: ' + errMsg + errStack);
            setResult([{
              title: '⚠️ 规则执行异常: ' + errMsg,
              col_type: 'long_text',
              desc: errDesc + errStack
            }]);
          }
        })();
      ''');

      if (evalRet.isError) {
        debugPrint('[HikerJsEngine][${rule.title}] EVAL ERROR: ${evalRet.stringResult}');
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

  static bool _hasTopLevelReturn(String code) {
    if (!code.contains('return')) return false;
    final len = code.length;
    int funcDepth = 0;
    bool pendingFnBody = false;
    bool pendingArrowBrace = false;
    final List<bool> braceScopes = [];
    String prevToken = '';
    int i = 0;

    bool isIdentStart(int c) =>
        (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c == 36;
    bool isIdentPart(int c) => isIdentStart(c) || (c >= 48 && c <= 57);

    while (i < len) {
      final ch = code[i];
      if (ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r') {
        i++;
        continue;
      }
      if (ch == '/' && i + 1 < len && code[i + 1] == '/') {
        i += 2;
        while (i < len && code[i] != '\n') { i++; }
        continue;
      }
      if (ch == '/' && i + 1 < len && code[i + 1] == '*') {
        i += 2;
        while (i + 1 < len && !(code[i] == '*' && code[i + 1] == '/')) { i++; }
        i += 2;
        continue;
      }
      if (ch == "'" || ch == '"' || ch == '`') {
        final quote = ch;
        i++;
        while (i < len) {
          if (code[i] == '\\') { i += 2; continue; }
          if (code[i] == quote) { i++; break; }
          i++;
        }
        pendingArrowBrace = false;
        prevToken = 'str';
        continue;
      }
      if (ch == '=') {
        if (i + 1 < len && code[i + 1] == '>') {
          pendingArrowBrace = true;
          i += 2;
          prevToken = '=>';
          continue;
        }
      }
      if (ch == '{') {
        final isFnScope = pendingFnBody || pendingArrowBrace;
        braceScopes.add(isFnScope);
        if (isFnScope) funcDepth++;
        pendingFnBody = false;
        pendingArrowBrace = false;
        i++;
        prevToken = '{';
        continue;
      }
      pendingArrowBrace = false;
      if (ch == '}') {
        if (braceScopes.isNotEmpty && braceScopes.removeLast()) funcDepth--;
        i++;
        prevToken = '}';
        continue;
      }
      final codeUnit = code.codeUnitAt(i);
      if (isIdentStart(codeUnit)) {
        final start = i;
        i++;
        while (i < len && isIdentPart(code.codeUnitAt(i))) { i++; }
        final word = code.substring(start, i);
        if (prevToken != '.') {
          if (word == 'function') {
            pendingFnBody = true;
          } else if (word == 'return' && funcDepth == 0) {
            return true;
          }
        }
        prevToken = word;
        continue;
      }
      prevToken = ch;
      i++;
    }
    return false;
  }

  static String _healParameterRedefinitions(String code) {
    if (!code.contains('function') && !code.contains('=>')) return code;
    final funcHeaderRegex = RegExp(
      r'(?:function(?:\s+[A-Za-z0-9_$]+)?\s*\(([^)]*)\)|(?:\(([^)]*)\)|([A-Za-z0-9_$]+))\s*=>)\s*\{',
    );
    final sb = StringBuffer();
    int lastIndex = 0;

    for (final match in funcHeaderRegex.allMatches(code)) {
      if (match.start < lastIndex) continue;
      sb.write(code.substring(lastIndex, match.end));
      lastIndex = match.end;

      final paramStr = (match.group(1) ?? match.group(2) ?? match.group(3) ?? '').trim();
      final params = paramStr
          .split(',')
          .map((p) => p.trim())
          .where((p) => RegExp(r'^[A-Za-z_$][\w$]*$').hasMatch(p))
          .toSet();

      if (params.isEmpty) continue;

      int depth = 1;
      int bodyEnd = lastIndex;
      bool inSingle = false, inDouble = false, inTick = false;

      while (bodyEnd < code.length && depth > 0) {
        final ch = code[bodyEnd];
        final prev = bodyEnd > 0 ? code[bodyEnd - 1] : '';
        if (ch == "'" && prev != r'\' && !inDouble && !inTick) {
          inSingle = !inSingle;
        } else if (ch == '"' && prev != r'\' && !inSingle && !inTick) {
          inDouble = !inDouble;
        } else if (ch == '`' && prev != r'\' && !inSingle && !inDouble) {
          inTick = !inTick;
        } else if (!inSingle && !inDouble && !inTick) {
          if (ch == '{') {
            depth++;
          } else if (ch == '}') {
            depth--;
            if (depth == 0) break;
          }
        }
        bodyEnd++;
      }

      String funcBody = code.substring(lastIndex, bodyEnd);
      for (final param in params) {
        final declRegex = RegExp('\\b(?:let|const)\\s+$param\\s*=');
        funcBody = funcBody.replaceAllMapped(declRegex, (_) => '$param =');
      }
      sb.write(funcBody);
      lastIndex = bodyEnd;
    }

    if (lastIndex < code.length) {
      sb.write(code.substring(lastIndex));
    }
    return sb.toString();
  }

  static Map<String, dynamic>? _safeMap(dynamic args) {
    if (args == null) return null;
    if (args is Map) return Map<String, dynamic>.from(args);
    if (args is String) {
      final s = args.trim();
      if ((s.startsWith('{') && s.endsWith('}')) || (s.startsWith('[') && s.endsWith(']'))) {
        try {
          final decoded = jsonDecode(s);
          if (decoded is Map) return Map<String, dynamic>.from(decoded);
        } catch (_) {}
      }
    }
    return null;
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
}
