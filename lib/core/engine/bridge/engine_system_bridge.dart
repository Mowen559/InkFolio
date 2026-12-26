import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_js/flutter_js.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/rule.dart';
import '../../market/rule_key_vault_service.dart';
import '../../player/hiker_web_proxy_service.dart';
import '../../player/local_media_proxy_service.dart';
import '../../player/m3u8_cleaner_service.dart';
import '../../player/streaming/rule_dynamic_proxy_registry.dart';
import '../hiker_debug_console.dart';
import '../hiker_ui_actions.dart';
import '../hiker_x5_event_bus.dart';
import '../rule_execution_diagnostics.dart';
import '../../util/app_log_sink.dart';
import 'js_code_sanitizer.dart';

/// 沙箱系统能力、UI 派发与环境变量通道桥接器
///
/// 专职负责页面标题/封面联动、微页面参数传递、刷新/回退控制、密钥查询与 Native UI Actions 收集。
class EngineSystemBridge {
  EngineSystemBridge._();

  static String _clipboardCache = '';

  /// 获取当前剪贴板缓存内容（同步供单测或沙箱查询）
  static String get clipboardCache => _clipboardCache;

  /// 设置当前剪贴板缓存内容
  static void setClipboardCache(String text) {
    _clipboardCache = text;
  }

  /// 注册系统与 UI 交互 Native 通道
  static void registerChannels(
    JavascriptRuntime jsRuntime, {
    required HikerRule currentRule,
    required bool Function() isDisposed,
    required List<HikerUiAction> collectedUiActions,
    required void Function(HikerUiAction act)? onUiAction,
    required VoidCallback? onRefresh,
    required void Function(bool refresh)? onBack,
    required void Function(Map<String, dynamic> params)? onPageParamsChanged,
    required void Function(String title)? onPageTitleChanged,
    required void Function(String picUrl)? onPagePicUrlChanged,
    void Function(String msg, bool isError)? onDiagnosticLog,
    void Function(String action, String payload)? onX5Action,
    String Function(String url, String content)? cacheM3u8Handler,
    String Function(String proxyJs)? startProxyServerHandler,
    String Function(String content, String? preferred)? sharePasteHandler,
    Object? Function(String op, int count)? rulesMetaHandler,
    Future<void> Function(String key, String value)? persistVariable,
    Map<String, String>? preloadedVars,
    String Function()? clipboardGetHandler,
    void Function(String text)? clipboardSetHandler,
  }) {
    jsRuntime.onMessage('__native_startProxyServer', (dynamic args) {
      final proxyJs = args?.toString() ?? '';
      if (startProxyServerHandler != null) {
        final resolved = startProxyServerHandler(proxyJs);
        if (resolved.startsWith('http')) return resolved;
      }
      final p = LocalMediaProxyService.instance.port;
      if (p <= 0) LocalMediaProxyService.instance.start();
      if (proxyJs.trim().isEmpty) return RuleDynamicProxyRegistry.buildUrl(port: p, token: '');
      final token = RuleDynamicProxyRegistry.instance.register(proxyJs, ruleTitle: currentRule.title, rule: currentRule);
      return RuleDynamicProxyRegistry.buildUrl(port: p, token: token);
    });

    jsRuntime.onMessage('__native_log', (dynamic args) {
      final msg = args?.toString() ?? '';
      debugPrint('[EngineSystemBridge][${currentRule.title}] LOG: $msg');
      final isErr = msg.contains('报错') || msg.contains('异常') || msg.toLowerCase().contains('error');
      HikerDebugConsole.instance.record(
        ruleTitle: currentRule.title,
        message: msg,
        level: isErr ? 'error' : 'info',
      );
      if (msg.contains('[Crypto]') || msg.contains('[PngHls]') || msg.contains('hiker://assets/')) {
        AppLogSink.fire('__native_log', msg);
      }
      if (onDiagnosticLog != null) {
        onDiagnosticLog(msg, isErr);
      } else {
        RuleExecutionDiagnostics.record(
          category: 'JS',
          ruleTitle: currentRule.title,
          message: msg,
          isError: isErr,
        );
      }
      return null;
    });

    jsRuntime.onMessage('__native_toast', (dynamic args) {
      final msg = args?.toString() ?? '';
      debugPrint('[EngineToast][${currentRule.title}] $msg');
      return null;
    });

    jsRuntime.onMessage('__native_showLoading', (dynamic _) => null);
    jsRuntime.onMessage('__native_hideLoading', (dynamic _) => null);
    jsRuntime.onMessage('__native_alert', (dynamic _) => null);

    jsRuntime.onMessage('__native_setClipboard', (dynamic args) {
      final text = args?.toString() ?? '';
      _clipboardCache = text;
      if (clipboardSetHandler != null) {
        try {
          clipboardSetHandler(text);
        } catch (_) {}
      } else {
        try {
          Clipboard.setData(ClipboardData(text: text)).catchError((_) {});
        } catch (_) {}
      }
      return true;
    });

    jsRuntime.onMessage('__native_getClipboard', (dynamic _) {
      if (clipboardGetHandler != null) {
        try {
          final latest = clipboardGetHandler();
          _clipboardCache = latest;
          return latest;
        } catch (_) {}
      }
      try {
        Clipboard.getData(Clipboard.kTextPlain).then((data) {
          if (data?.text != null) _clipboardCache = data!.text!;
        }).catchError((_) {});
      } catch (_) {}
      return _clipboardCache;
    });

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

    jsRuntime.onMessage('__native_uiAction', (dynamic args) {
      try {
        final map = JsCodeSanitizer.safeMap(args);
        if (map == null) return null;
        final act = HikerUiAction.fromJson(map);
        collectedUiActions.add(act);
        onUiAction?.call(act);
      } catch (e) {
        debugPrint('[EngineSystemBridge] parse uiAction error: $e');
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
        if (args is bool) {
          refresh = args;
        } else if (args is num) {
          refresh = args != 0;
        } else if (args is String) {
          final s = args.trim().toLowerCase();
          if (s == 'true' || s == '1') {
            refresh = true;
          } else {
            final m = JsCodeSanitizer.safeMap(args);
            if (m != null) {
              refresh = m['refresh'] == true ||
                  m['refresh'] == 1 ||
                  m['refresh'] == 'true';
            }
          }
        } else {
          final m = JsCodeSanitizer.safeMap(args);
          if (m != null) {
            refresh = m['refresh'] == true ||
                m['refresh'] == 1 ||
                m['refresh'] == 'true';
          }
        }
      } catch (_) {}
      onBack?.call(refresh);
      return null;
    });

    jsRuntime.onMessage('__native_setPageParams', (dynamic args) {
      if (isDisposed()) return null;
      final m = JsCodeSanitizer.safeMap(args);
      if (m != null) onPageParamsChanged?.call(m);
      return null;
    });

    jsRuntime.onMessage('__native_setPageTitle', (dynamic args) {
      if (isDisposed()) return null;
      final title = args?.toString() ?? '';
      if (title.isNotEmpty) onPageTitleChanged?.call(title);
      return null;
    });

    jsRuntime.onMessage('__native_setPagePicUrl', (dynamic args) {
      if (isDisposed()) return null;
      final pic = args?.toString() ?? '';
      if (pic.isNotEmpty) onPagePicUrlChanged?.call(pic);
      return null;
    });

    jsRuntime.onMessage('__native_addBookCase', (dynamic args) {
      if (isDisposed()) return null;
      return null;
    });

    jsRuntime.onMessage('__native_setMark', (dynamic args) {
      if (isDisposed()) return null;
      return null;
    });

    jsRuntime.onMessage('__native_codec', (dynamic args) {
      final map = JsCodeSanitizer.safeMap(args);
      if (isDisposed() || map == null) return '';
      final op = map['op']?.toString() ?? '';
      final val = map['value']?.toString() ?? '';
      if (op == 'hexToBase64') return HikerWebProxyService.hexToBase64(val);
      if (op == 'toCorrectJson') return HikerWebProxyService.toCorrectJsonString(val);
      if (op == 'decodeStr') {
        try { return Uri.decodeComponent(val); } catch (_) { return val; }
      }
      if (op == 'encodeStr') {
        try { return Uri.encodeComponent(val); } catch (_) { return val; }
      }
      return '';
    });

    jsRuntime.onMessage('__native_png2Ts', (dynamic args) {
      final map = JsCodeSanitizer.safeMap(args);
      if (isDisposed() || map == null) return '';
      return HikerWebProxyService.png2TsEncoded(map['value']?.toString() ?? '');
    });

    jsRuntime.onMessage('__native_getPageTitle', (dynamic _) {
      return currentRule.title;
    });

    jsRuntime.onMessage('__native_fixM3u8', (dynamic args) {
      if (isDisposed()) return '';
      final map = JsCodeSanitizer.safeMap(args);
      if (map == null) return '';
      final url = map['url']?.toString() ?? '';
      final content = map['content']?.toString() ?? '';
      final opts = map['options'] is Map ? Map<String, dynamic>.from(map['options'] as Map) : const <String, dynamic>{};
      final adList = opts['adRegexes'] is List
          ? (opts['adRegexes'] as List).map((e) => e.toString()).toList()
          : const <String>[];
      final stripAds = opts['stripDiscontinuityAds'] != false;
      return M3u8CleanerService.instance.fixM3u8(
        url,
        content,
        adRegexes: adList,
        stripDiscontinuityAds: stripAds,
      );
    });

    jsRuntime.onMessage('__native_cacheM3u8', (dynamic args) {
      if (isDisposed()) return '';
      final map = JsCodeSanitizer.safeMap(args);
      if (map == null) return '';
      final url = map['url']?.toString() ?? '';
      final content = map['content']?.toString() ?? '';
      if (cacheM3u8Handler != null) {
        return cacheM3u8Handler(url, content);
      }
      return M3u8CleanerService.instance.registerPlaylist(url, content);
    });

    jsRuntime.onMessage('__native_x5Action', (dynamic args) {
      if (isDisposed()) return null;
      final map = JsCodeSanitizer.safeMap(args);
      if (map == null) return null;
      final action = map['action']?.toString() ?? '';
      final payload = map['payload']?.toString() ?? '';
      onX5Action?.call(action, payload);
      if (action == 'refreshUrl') {
        HikerX5EventBus.instance.emitRefreshUrl(payload, ruleTitle: currentRule.title);
      } else if (action == 'refreshDesc') {
        HikerX5EventBus.instance.emitRefreshDesc(payload, ruleTitle: currentRule.title);
      }
      return null;
    });

    jsRuntime.onMessage('__native_rulesMeta', (dynamic args) {
      if (isDisposed()) return '[]';
      final map = JsCodeSanitizer.safeMap(args);
      final op = map?['op']?.toString() ?? '';
      if (op == 'colTypes') {
        return jsonEncode(ArticleColType.values.map((e) => e.code).toList());
      }
      final count = int.tryParse(map?['count']?.toString() ?? '') ?? 10;
      if (rulesMetaHandler != null) {
        final res = rulesMetaHandler(op, count);
        return res is String ? res : jsonEncode(res ?? (op == 'count' ? 0 : []));
      }
      return op == 'count' ? '0' : '[]';
    });

    jsRuntime.onMessage('__native_setLastChapterRule', (dynamic args) {
      if (isDisposed()) return null;
      final val = args?.toString() ?? '';
      final key = '${currentRule.title}@__last_chapter_rule__';
      preloadedVars?[key] = val;
      persistVariable?.call(key, val);
      return null;
    });

    jsRuntime.onMessage('__native_sharePaste', (dynamic args) {
      if (isDisposed()) return '';
      final map = JsCodeSanitizer.safeMap(args);
      if (map == null || sharePasteHandler == null) return '';
      return sharePasteHandler(
        map['content']?.toString() ?? '',
        map['paste']?.toString(),
      );
    });
  }
}
