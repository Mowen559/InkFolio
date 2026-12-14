import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../../core/auth/oidc_webview_bridge.dart';
import '../../../core/database/app_database.dart';
import '../../../core/engine/bridge/engine_filesystem_bridge.dart';
import '../../../core/engine/hiker_network_bridge.dart';
import '../../../core/engine/sandbox/hiker_storage_bridge.dart';
import '../../../core/market/import/rule_click_import_handler.dart';
import '../../../core/network/hybrid_cookie_bridge.dart';
import 'embedded_webview_scripts.dart';

/// 内嵌 WebView 原生桥接与 Cookie 双向同步中枢
///
/// 统一封装：
/// 1. `window.fy_bridge_app` / `window.fba` 全量桥接通道注册与沙箱文件/变量 CRUD；
/// 2. 轻量 XHR / Fetch 实时媒体流嗅探 Hook 注入；
/// 3. 带去重守卫的 `HybridCookieBridge` + `HikerNetworkBridge` + SQLite 双向 Cookie 同步。
class EmbeddedWebviewBridge {
  final String? ruleTitle;
  final Map<String, String> _lastSyncedCookies = {};

  EmbeddedWebviewBridge({this.ruleTitle});

  /// 构造页面内注入脚本（`fy_bridge_app` / `fba` 全量桥接 + XHR/Fetch 流嗅探钩子 + TV D-Pad 导航）
  static String buildInjectionScript() =>
      '${EmbeddedWebviewScripts.bridgeAndSniffHook}\n${EmbeddedWebviewScripts.tvDpadNavigationScript}';

  /// 安全包裹外部规则注入脚本（避免异常污染全局上下文）
  static String wrapUserScript(String script) => EmbeddedWebviewScripts.wrapUserScript(script);

  /// 向指定控制器注册全量桥接处理器
  void registerHandlers(
    InAppWebViewController controller, {
    required BuildContext Function() contextProvider,
    required bool Function() isMounted,
    required void Function(String url) onSniffedMedia,
    required void Function(String url) onOpenMedia,
    void Function(bool refresh)? onBackRequested,
    Future<void> Function(String targetUrl)? onRefreshWebView,
    Future<String> Function(String code)? onEvalPrivateJs,
  }) {
    unawaited(OidcWebviewBridge.instance.syncSessionCookie(hasActiveWebView: true));
    _registerFileHandlers(controller);
    _registerVarHandlers(controller);

    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgeToast',
      callback: (args) {
        final msg = args.isNotEmpty ? args[0].toString() : '';
        if (msg.isNotEmpty && isMounted()) {
          ScaffoldMessenger.of(contextProvider()).showSnackBar(
            SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
          );
        }
      },
    );

    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgeCopy',
      callback: (args) async {
        final text = args.isNotEmpty ? args[0].toString() : '';
        if (text.isEmpty) return false;
        await Clipboard.setData(ClipboardData(text: text));
        if (isMounted()) {
          ScaffoldMessenger.of(contextProvider()).showSnackBar(
            const SnackBar(content: Text('已复制到剪贴板'), duration: Duration(seconds: 2)),
          );
        }
        return true;
      },
    );

    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgeBack',
      callback: (args) {
        final refresh = args.isEmpty ? true : args[0] != false;
        if (onBackRequested != null) {
          onBackRequested(refresh);
        } else if (isMounted()) {
          Navigator.of(contextProvider()).maybePop(refresh);
        }
      },
    );

    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgeRefreshWebView',
      callback: (args) async {
        final nextUrl = args.isNotEmpty ? args[0].toString().trim() : '';
        if (onRefreshWebView != null) {
          await onRefreshWebView(nextUrl);
        } else if (nextUrl.startsWith('http')) {
          await controller.loadUrl(urlRequest: URLRequest(url: WebUri(nextUrl)));
        } else {
          await controller.reload();
        }
      },
    );

    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgeSniffMedia',
      callback: (args) {
        final url = args.isNotEmpty ? args[0].toString().trim() : '';
        if (url.isNotEmpty) onSniffedMedia(url);
      },
    );

    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgeOpenMedia',
      callback: (args) {
        final url = args.isNotEmpty ? args[0].toString().trim() : '';
        if (url.isNotEmpty) onOpenMedia(url);
      },
    );

    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgeOpen',
      callback: (args) {
        final url = args.isNotEmpty ? args[0].toString().trim() : '';
        if (url.isEmpty) return;
        if (RuleClickImportHandler.isImportUrl(url)) {
          if (isMounted()) {
            RuleClickImportHandler.promptAndImport(contextProvider(), rawCommand: url);
          }
          return;
        }
        if (url.startsWith('toast://')) {
          final msg = Uri.decodeComponent(url.substring(8));
          if (isMounted()) {
            ScaffoldMessenger.of(contextProvider()).showSnackBar(
              SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
            );
          }
        } else if (url.startsWith('copy://')) {
          final text = Uri.decodeComponent(url.substring(7));
          Clipboard.setData(ClipboardData(text: text));
        } else if (url.startsWith('http://') || url.startsWith('https://')) {
          controller.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
        }
      },
    );

    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgeImportRule',
      callback: (args) {
        final raw = args.isNotEmpty ? args[0].toString().trim() : '';
        if (raw.isNotEmpty && isMounted()) {
          RuleClickImportHandler.promptAndImport(contextProvider(), rawCommand: raw);
        }
      },
    );

    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgeEvalPrivateJs',
      callback: (args) async {
        final code = args.isNotEmpty ? args[0].toString() : '';
        if (code.trim().isEmpty) return '';
        if (onEvalPrivateJs != null) {
          return await onEvalPrivateJs(code);
        }
        return '';
      },
    );
  }

  void _registerFileHandlers(InAppWebViewController controller) {
    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgeWriteFile',
      callback: (args) async {
        final path = args.isNotEmpty ? args[0].toString() : '';
        final content = args.length > 1 ? args[1].toString() : '';
        return {'success': await writeSandboxedFile(path, content)};
      },
    );

    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgeReadFile',
      callback: (args) async {
        final path = args.isNotEmpty ? args[0].toString() : '';
        return await readSandboxedFile(path);
      },
    );

    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgeFileExist',
      callback: (args) async {
        final path = args.isNotEmpty ? args[0].toString() : '';
        return await sandboxedFileExists(path);
      },
    );

    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgeDeleteFile',
      callback: (args) async {
        final path = args.isNotEmpty ? args[0].toString() : '';
        return await deleteSandboxedFile(path);
      },
    );
  }

  void _registerVarHandlers(InAppWebViewController controller) {
    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgePutVar',
      callback: (args) async {
        final k = args.isNotEmpty ? args[0].toString().trim() : '';
        final v = args.length > 1 ? args[1].toString() : '';
        await putScopedVar(k, v);
      },
    );

    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgeGetVar',
      callback: (args) async {
        final k = args.isNotEmpty ? args[0].toString().trim() : '';
        final def = args.length > 1 ? args[1].toString() : '';
        return await getScopedVar(k, def);
      },
    );

    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgeClearVar',
      callback: (args) async {
        final k = args.isNotEmpty ? args[0].toString().trim() : '';
        await clearScopedVar(k);
      },
    );
  }

  /// 沙箱安全写文件（仅写入受控磁盘路径，不再向 hk_storage 冗余双写大内容镜像）
  Future<bool> writeSandboxedFile(
    String path,
    String content, {
    String? ruleFilesDirectory,
  }) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return false;
    final file = EngineFileSystemBridge.resolveHikerFile(
      trimmed,
      ruleFilesDirectory: ruleFilesDirectory,
    );
    if (file == null) return false;
    try {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(content);
      return true;
    } catch (e) {
      debugPrint('[EmbeddedWebviewBridge] 磁盘写入异常: $e');
      return false;
    }
  }

  /// 沙箱安全读文件（磁盘优先，缺失时回退 DB 变量镜像）
  Future<String> readSandboxedFile(
    String path, {
    String? ruleFilesDirectory,
  }) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return '';
    final file = EngineFileSystemBridge.resolveHikerFile(
      trimmed,
      ruleFilesDirectory: ruleFilesDirectory,
    );
    if (file != null && file.existsSync()) {
      try {
        return file.readAsStringSync();
      } catch (_) {}
    }
    final title = ruleTitle?.trim();
    if (title != null && title.isNotEmpty) {
      final scoped = await AppDatabase.instance.getVar('$title@$trimmed');
      if (scoped != null && scoped.isNotEmpty) return scoped;
    }
    return (await AppDatabase.instance.getVar(trimmed)) ?? '';
  }

  /// 检查沙箱文件是否存在
  Future<bool> sandboxedFileExists(
    String path, {
    String? ruleFilesDirectory,
  }) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return false;
    final file = EngineFileSystemBridge.resolveHikerFile(
      trimmed,
      ruleFilesDirectory: ruleFilesDirectory,
    );
    if (file != null && file.existsSync()) return true;
    final content = await readSandboxedFile(trimmed, ruleFilesDirectory: ruleFilesDirectory);
    return content.isNotEmpty;
  }

  /// 删除沙箱文件及变量镜像
  Future<bool> deleteSandboxedFile(
    String path, {
    String? ruleFilesDirectory,
  }) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return false;
    final file = EngineFileSystemBridge.resolveHikerFile(
      trimmed,
      ruleFilesDirectory: ruleFilesDirectory,
    );
    if (file != null && file.existsSync()) {
      try {
        file.deleteSync();
      } catch (_) {}
    }
    final title = ruleTitle?.trim();
    if (title != null && title.isNotEmpty) {
      await AppDatabase.instance.clearVar('$title@$trimmed');
    }
    await AppDatabase.instance.clearVar(trimmed);
    return true;
  }

  /// 规则作用域变量写入（同步刷新内存缓存 + SQLite，消除读取竞态）
  Future<void> putScopedVar(String key, String value) async {
    final k = key.trim();
    if (k.isEmpty) return;
    final pureKey = k.contains('@') ? k.split('@').last.trim() : k;
    final title = ruleTitle?.trim();

    HikerStorageBridge.updateVarMemoryCache(k, value, title);
    await AppDatabase.instance.putVar(k, value);
    if (title != null && title.isNotEmpty) {
      await AppDatabase.instance.putVar('$title@$pureKey', value);
    }
    if (pureKey.isNotEmpty && pureKey != k) {
      await AppDatabase.instance.putVar(pureKey, value);
    }
  }

  /// 规则作用域变量读取（内存优先，缺失回退 SQLite 规则键/精确键/纯键）
  Future<String> getScopedVar(String key, [String defaultVal = '']) async {
    final k = key.trim();
    if (k.isEmpty) return defaultVal;
    final pureKey = k.contains('@') ? k.split('@').last.trim() : k;
    final title = ruleTitle?.trim();

    final cached = HikerStorageBridge.getMyVar(k, '', title);
    if (cached.isNotEmpty) return cached;

    if (title != null && title.isNotEmpty) {
      final res = await AppDatabase.instance.getVar('$title@$pureKey');
      if (res != null && res.isNotEmpty) {
        HikerStorageBridge.updateVarMemoryCache('$title@$pureKey', res, title);
        return res;
      }
    }
    final resExact = await AppDatabase.instance.getVar(k);
    if (resExact != null && resExact.isNotEmpty) return resExact;
    final resPure = await AppDatabase.instance.getVar(pureKey);
    if (resPure != null && resPure.isNotEmpty) return resPure;
    return defaultVal;
  }

  /// 规则作用域变量清理
  Future<void> clearScopedVar(String key) async {
    final k = key.trim();
    if (k.isEmpty) return;
    final pureKey = k.contains('@') ? k.split('@').last.trim() : k;
    final title = ruleTitle?.trim();

    HikerStorageBridge.clearMyVar(key: k, ruleTitle: title);
    await AppDatabase.instance.clearVar(k);
    if (title != null && title.isNotEmpty) {
      await AppDatabase.instance.clearVar('$title@$pureKey');
    }
  }

  /// 带变更去重守卫的双向 Cookie 同步（返回是否有更新或同步成功）
  Future<bool> syncNativeCookies(
    InAppWebViewController controller, {
    WebUri? uri,
    bool force = false,
  }) async {
    try {
      final targetUri = uri ?? await controller.getUrl();
      if (targetUri == null || targetUri.host.isEmpty) return false;

      String domCookie = '';
      try {
        domCookie = (await controller.evaluateJavascript(source: 'document.cookie || ""'))?.toString() ?? '';
      } catch (_) {}

      final parsed = Uri.tryParse(targetUri.toString());
      if (parsed == null || parsed.host.isEmpty) return false;
      final cookieStr = await HybridCookieBridge.instance.syncFromWebview(
        parsed,
        ruleTitle: ruleTitle,
        hasActiveWebView: true,
        domCookieFallback: domCookie,
      );
      if (cookieStr.isEmpty) return false;

      return await persistCookieSnapshot(
        host: targetUri.host,
        cookieStr: cookieStr,
        force: force,
      );
    } catch (_) {
      return false;
    }
  }

  /// 持久化并向全局网络/内存同步 Cookie 快照（纯逻辑，支持直接单测）
  Future<bool> persistCookieSnapshot({
    required String host,
    required String cookieStr,
    bool force = false,
  }) async {
    final cleanHost = host.trim().toLowerCase();
    final cleanCookie = cookieStr.trim();
    if (cleanHost.isEmpty || cleanCookie.isEmpty) return false;
    if (!force && _lastSyncedCookies[cleanHost] == cleanCookie) return false;

    _lastSyncedCookies[cleanHost] = cleanCookie;
    final title = ruleTitle?.trim();

    HybridCookieBridge.instance.saveCookie(cleanHost, cleanCookie, ruleTitle: title);
    HikerNetworkBridge.setCookieForDomain(cleanHost, cleanCookie);
    HikerStorageBridge.updateVarMemoryCache('cookie', cleanCookie, title);

    await AppDatabase.instance.putVar('cookie', cleanCookie);
    await AppDatabase.instance.putVar('$cleanHost@cookie', cleanCookie);
    if (title != null && title.isNotEmpty) {
      await AppDatabase.instance.putVar('$title@cookie', cleanCookie);
    }
    return true;
  }

  /// 安全执行页面桥接脚本注入
  static Future<void> injectInto(InAppWebViewController controller) async {
    try {
      await controller.evaluateJavascript(source: buildInjectionScript());
    } catch (_) {}
  }

  /// 安全执行规则自定义脚本
  static Future<void> runUserScript(
    InAppWebViewController controller,
    String? script,
  ) async {
    if (script == null || script.trim().isEmpty) return;
    try {
      await controller.evaluateJavascript(source: wrapUserScript(script));
    } catch (e) {
      debugPrint('[EmbeddedWebviewBridge] extra.js 注入执行异常: $e');
    }
  }
}
