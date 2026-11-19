import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import '../../../domain/models/rule.dart';
import '../../market/rule_key_vault_service.dart';
import '../../player/hiker_web_proxy_service.dart';
import '../hiker_debug_console.dart';
import '../hiker_ui_actions.dart';
import '../rule_execution_diagnostics.dart';
import 'js_code_sanitizer.dart';

/// 沙箱系统能力、UI 派发与环境变量通道桥接器
///
/// 专职负责页面标题/封面联动、微页面参数传递、刷新/回退控制、密钥查询与 Native UI Actions 收集。
class EngineSystemBridge {
  EngineSystemBridge._();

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
  }) {
    jsRuntime.onMessage('__native_log', (dynamic args) {
      final msg = args?.toString() ?? '';
      debugPrint('[EngineSystemBridge][${currentRule.title}] LOG: $msg');
      final isErr = msg.contains('报错') || msg.contains('异常') || msg.toLowerCase().contains('error');
      HikerDebugConsole.instance.record(
        ruleTitle: currentRule.title,
        message: msg,
        level: isErr ? 'error' : 'info',
      );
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
  }
}
