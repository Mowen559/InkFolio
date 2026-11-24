import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as path;

import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../browser/hiker_browser_service.dart';
import '../database/app_database.dart';
import '../market/rule_key_vault_service.dart';
import '../market/rule_share_service.dart';
import '../network/hybrid_cookie_bridge.dart';
import '../player/hiker_web_proxy_service.dart';
import '../player/local_media_proxy_service.dart';
import '../player/m3u8_cleaner_service.dart';
import 'bridge/engine_filesystem_bridge.dart';
import 'hiker_debug_console.dart';
import 'hiker_http_executor.dart';
import 'hiker_network_bridge.dart';
import 'hiker_ui_actions.dart';
import 'hiker_x5_event_bus.dart';
import 'python/hiker_python_runner.dart';
import 'sandbox/hiker_storage_bridge.dart';
import 'js_engine.dart';

typedef HikerWebViewFetcher = Future<String> Function(
    String url, Map<String, dynamic> options);

/// A page owns its QuickJS runtime in a worker isolate. Widget callbacks and
/// platform WebViews stay on the root isolate.
class HikerIsolateRunner {
  HikerIsolateRunner({
    required this.rule,
    this.timeout = const Duration(seconds: 60),
    this.webViewFetcher,
    this.ruleFilesDirectory,
  });

  final HikerRule rule;
  final Duration timeout;
  final HikerWebViewFetcher? webViewFetcher;
  final String? ruleFilesDirectory;
  final _ready = Completer<SendPort>();
  final _cancelled = Completer<void>();
  ReceivePort? _messages;
  SendPort? _workerCommands;
  Isolate? _workerIsolate;
  final _workerStopped = Completer<void>();
  final _hostRequests = <Future<void>>{};

  Future<void> get closed async {
    await _workerStopped.future;
    await Future.wait(_hostRequests.toList());
  }

  Directory? _replies;
  Completer<Object?>? _pending;
  Future<void>? _starting;
  bool _disposed = false;
  Future<void> _writes = Future.value();
  static Future<void> _storageWrites = Future.value();
  static Future<bool>? _vaultSync;
  static Future<({String crypto, String shims, String template})>? _assets;
  static final Map<String, String> _publicItemMemory = {};

  /// 异步入队变量存储任务，保证线程安全与时钟有序
  static Future<void> enqueueVarWrite(String key, String? value, [String? ruleTitle]) {
    HikerStorageBridge.updateVarMemoryCache(key, value ?? '', ruleTitle ?? '');
    final scopedKey =
        (ruleTitle != null && ruleTitle.isNotEmpty && !key.contains('@'))
            ? '$ruleTitle@$key'
            : (ruleTitle != null && key.startsWith('$ruleTitle@')
                ? key.substring('$ruleTitle@'.length)
                : null);
    _storageWrites = _storageWrites.then((_) async {
      if (value == null) {
        await AppDatabase.instance.clearVar(key);
        if (scopedKey != null) await AppDatabase.instance.clearVar(scopedKey);
      } else {
        await AppDatabase.instance.putVar(key, value);
        if (scopedKey != null) await AppDatabase.instance.putVar(scopedKey, value);
      }
    }).catchError((Object error) {
      debugPrint('[HikerIsolateRunner] enqueueVarWrite 变量保存失败: $error');
    });
    return _storageWrites;
  }

  /// 等待当前所有排队的持久化变量落库完成，确保后续新 Worker 沙箱预读变量时 100% 完整
  static Future<void> drainStorageWrites() async {
    try {
      await _storageWrites;
    } catch (_) {}
  }

  static Future<({String crypto, String shims, String template})>
      _loadAssets() async {
    Future<String> read(String name) async {
      try {
        return await rootBundle.loadString(name);
      } catch (_) {
        try {
          final file = File(name);
          if (file.existsSync()) {
            return await file.readAsString();
          }
        } catch (_) {}
        return '';
      }
    }

    final files = await Future.wait([
      read('assets/shims/crypto-js.js'),
      read('assets/shims/hiker-core-shim.bundle.js'),
      read('assets/rules/moban_q.json'),
    ]);
    return (crypto: files[0], shims: files[1], template: files[2]);
  }

  void Function(List<RuleItem>)? onInitialResult;
  void Function(HikerUiAction)? onUiAction;
  void Function()? onRefresh;
  void Function(bool)? onBack;
  void Function(String, String)? onVarChanged;
  void Function(String)? onPageTitleChanged;
  void Function(String)? onPagePicUrlChanged;

  final collectedUiActions = <HikerUiAction>[];
  String preloadedHtml = '';
  String? detectedCaptchaUrl;
  Map<String, dynamic> pageParams = {};
  int webViewRequests = 0;
  int webViewFailures = 0;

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
    List<RuleItem>? initialItems,
  }) async {
    await _storageWrites.timeout(const Duration(milliseconds: 600), onTimeout: () {});
    Map<String, String> variables = {};
    try {
      variables = await AppDatabase.instance.getAllVars();
    } catch (error) {
      debugPrint('[HikerIsolateRunner] 变量预读失败：$error');
    }
    final mergedVariables = <String, String>{
      ...variables,
      ...HikerStorageBridge.snapshot,
    };
    for (final e in mergedVariables.entries) {
      if (e.key.startsWith('__public__@') || e.key.startsWith('__public__:')) {
        _publicItemMemory[e.key] = e.value;
      }
    }
    Map<String, dynamic> initialRuleConfig = {};
    if (rule.title.isNotEmpty) {
      try {
        initialRuleConfig = await AppDatabase.instance.getRuleConfig(rule.title);
      } catch (_) {}
    }
    (_vaultSync ??= RuleKeyVaultService.instance
            .syncVault()
            .whenComplete(() => _vaultSync = null))
        .ignore();
    await _call('init', [
      currentUrl,
      page,
      keyword,
      input,
      myCate,
      myIndex,
      initialHtml,
      initialPageParams,
      myType,
      mergedVariables,
      ruleFilesDirectory == null
          ? HikerNetworkBridge.cookieSnapshot
          : <String, String>{},
      initialItems?.map((e) => e.toJson()).toList(),
      initialRuleConfig,
    ]);
  }

  Future<List<RuleItem>> executeHome() async =>
      (await _call('home')) as List<RuleItem>;

  Future<List<RuleItem>> executeCode(String code, {bool fromAction = false}) async =>
      (await _call('code', [code, fromAction])) as List<RuleItem>;

  Future<String?> getSubPageRule(String path) async =>
      await _call('pageCode', [path]) as String?;

  Future<Map<String, dynamic>?> getSubPage(String path) async =>
      await _call('page', [path]) as Map<String, dynamic>?;

  /// 触发页面生命周期事件 (onClose / onRefresh)，非阻塞安全投递
  Future<void> dispatchLifecycleEvent(String event) async {
    if (_disposed || _workerCommands == null) return;
    try {
      _workerCommands?.send(('lifecycle', [event]));
      await _storageWrites;
    } catch (_) {}
  }

  Future<void> _start() async {
    final assets = await (_assets ??= _loadAssets());
    final replies = await Directory.systemTemp.createTemp('deepcloud-rule-');
    if (_disposed) {
      await _removeReplies(replies);
      throw StateError('规则执行已取消');
    }
    _replies = replies;
    final messages = ReceivePort()..listen(_onMessage);
    _messages = messages;
    _ready.future.ignore();
    try {
      _workerIsolate = await Isolate.spawn(
        _runHikerSession,
        (
          messages.sendPort,
          rule,
          assets,
          replies.path,
          RuleKeyVaultService.instance.snapshot,
          ruleFilesDirectory ?? EngineFileSystemBridge.persistentRootDirectory,
        ),
        debugName: 'hiker:${rule.title}',
        onError: messages.sendPort,
        onExit: messages.sendPort,
      );
    } catch (_) {
      _markWorkerStopped();
      await _removeReplies(replies);
      rethrow;
    }
  }

  Future<Object?> _call(String command, [List<Object?> args = const []]) async {
    if (_disposed) throw StateError('规则执行已取消');
    await (_starting ??= _start());
    if (_disposed) throw StateError('规则执行已取消');

    try {
      final channel = await _ready.future.timeout(timeout);
      if (_disposed) throw StateError('规则执行已取消');
      if (_pending != null) throw StateError('规则正在执行');
      final pending = Completer<Object?>();
      _pending = pending;
      if (command == 'code' || command == 'home') collectedUiActions.clear();
      channel.send((command, args));
      try {
        final result = await pending.future.timeout(timeout, onTimeout: () {
          // The running command cannot dispatch a graceful shutdown.
          dispose();
          throw TimeoutException('规则执行超时');
        });
        await _writes;
        return result;
      } finally {
        _pending = null;
      }
    } on TimeoutException {
      dispose();
      throw TimeoutException('后台规则执行超时（${timeout.inSeconds} 秒）');
    }
  }

  void _markWorkerStopped() {
    _workerIsolate = null;
    _messages?.close();
    if (!_workerStopped.isCompleted) _workerStopped.complete();
  }

  void _onMessage(dynamic message) {
    if (message == null) _markWorkerStopped();
    if (message case ('ready', final SendPort channel)) {
      _workerCommands = channel;
      if (_disposed) {
        channel.send(('dispose', const <Object?>[]));
      } else {
        _ready.complete(channel);
      }
      return;
    }
    if (_disposed) return;
    if (message == null || message is List) {
      final error = StateError(
          message is List ? '规则 worker 异常：${message.first}' : '规则 worker 已退出');
      if (!_ready.isCompleted) _ready.completeError(error);
      final pending = _pending;
      if (pending != null && !pending.isCompleted) pending.completeError(error);
      dispose();
      return;
    }
    final (kind, payload) = message as (String, Object?);
    switch (kind) {
      case 'done':
        if (_pending?.isCompleted == false) _pending!.complete(payload);
      case 'error':
        if (_pending?.isCompleted == false) {
          _pending!.completeError(StateError(payload as String));
        }
      case 'state':
        final (html, captchaUrl, params) =
            payload as (String?, String?, Map<String, dynamic>);
        if (html != null) preloadedHtml = html;
        detectedCaptchaUrl = captchaUrl;
        pageParams = params;
      case 'items':
        onInitialResult?.call(payload as List<RuleItem>);
      case 'action':
        final action = payload as HikerUiAction;
        collectedUiActions.add(action);
        onUiAction?.call(action);
      case 'refresh':
        onRefresh?.call();
      case 'back':
        onBack?.call(payload as bool);
      case 'title':
        final t = payload == null ? '' : payload.toString().trim();
        if (t.isNotEmpty) onPageTitleChanged?.call(t);
      case 'picture':
        final p = payload == null ? '' : payload.toString().trim();
        if (p.isNotEmpty) onPagePicUrlChanged?.call(p);
      case 'x5':
        if (payload is (String, String)) {
          final (action, data) = payload;
          if (action == 'refreshUrl') {
            HikerX5EventBus.instance.emitRefreshUrl(data, ruleTitle: rule.title);
          } else if (action == 'refreshDesc') {
            HikerX5EventBus.instance.emitRefreshDesc(data, ruleTitle: rule.title);
          }
        }
      case 'log':
        HikerDebugConsole.instance.record(
          ruleTitle: rule.title,
          message: payload == null ? '' : payload.toString(),
        );
      case 'cookies':
        if (ruleFilesDirectory == null) {
          HikerNetworkBridge.restoreCookies(payload as Map<String, String>);
        }
      case 'variable':
        final (key, value) = payload as (String, String?);
        if (value != null) {
          HikerStorageBridge.updateVarMemoryCache(key, value, rule.title);
        }
        final scopedKey = (rule.title.isNotEmpty && !key.contains('@'))
            ? '${rule.title}@$key'
            : (key.startsWith('${rule.title}@')
                ? key.substring('${rule.title}@'.length)
                : null);
        _writes = _storageWrites = _storageWrites.then((_) async {
          if (value == null) {
            await AppDatabase.instance.clearVar(key);
            if (scopedKey != null) await AppDatabase.instance.clearVar(scopedKey);
          } else {
            await AppDatabase.instance.putVar(key, value);
            if (scopedKey != null) await AppDatabase.instance.putVar(scopedKey, value);
          }
        }).catchError((Object error) {
          debugPrint('[HikerIsolateRunner] 变量保存失败：$error');
        });
        if (value != null) onVarChanged?.call(key, value);
      case 'rule_config':
        final configMap = payload as Map<String, dynamic>;
        _writes = _storageWrites = _storageWrites.then((_) async {
          if (rule.title.isNotEmpty) {
            await AppDatabase.instance.saveRuleConfig(rule.title, configMap);
          }
        }).catchError((Object error) {
          debugPrint('[HikerIsolateRunner] 配置落库失败：$error');
        });
      case 'host':
        final request = _handleHost(payload as (int, String, Object));
        _hostRequests.add(request);
        request.whenComplete(() => _hostRequests.remove(request)).ignore();
    }
  }

  Future<void> _handleHost((int, String, Object) request) async {
    final (id, kind, payload) = request;
    Object? response;
    try {
      if (kind == 'rule') {
        final title = payload as String;
        final cached = AppDatabase.getCachedRuleByTitle(title) ??
            await AppDatabase.instance.getRuleByTitle(title);
        response = cached?.toMap();
      } else if (kind == 'webview') {
        webViewRequests++;
        final (url, options) = payload as (String, Map<String, dynamic>);
        final fetcher = webViewFetcher;
        final content = fetcher != null
            ? (html: await fetcher(url, options), url: '', cookie: '')
            : await HikerBrowserService.instance.fetchCodeByWebView(
                url,
                options,
                cancelled: _cancelled.future,
                fallbackUa: rule.ua,
              );
        if (content.html.isEmpty) webViewFailures++;
        response = {
          'html': content.html,
          'url': content.url,
          'cookie': content.cookie
        };
      } else if (kind == 'm3u8_cache') {
        final (url, cleaned) = payload as (String, String);
        if (!LocalMediaProxyService.instance.isRunning) {
          try {
            await LocalMediaProxyService.instance.start();
          } catch (_) {}
        }
        response = M3u8CleanerService.instance.registerPlaylist(url, cleaned);
      } else if (kind == 'share_paste') {
        final (content, preferred) = payload as (String, String?);
        response = await RuleShareService.instance
            .uploadTextPaste(content, preferred: preferred);
      } else if (kind == 'http_fetch') {
        final spec = Map<String, dynamic>.from(payload as Map);
        response = await HikerHttpExecutor.instance.executeFetch(
          rawUrl: spec['url']?.toString() ?? spec['rawUrl']?.toString() ?? '',
          method: spec['method']?.toString(),
          headers: spec['headers'] is Map
              ? Map<String, dynamic>.from(spec['headers'] as Map)
              : null,
          body: spec['body'],
          timeoutMs: spec['timeout'] is num
              ? (spec['timeout'] as num).toInt()
              : (spec['timeoutMs'] is num ? (spec['timeoutMs'] as num).toInt() : null),
          withHeaders: spec['withHeaders'] == true,
          withStatusCode: spec['withStatusCode'] == true,
          onlyHeaders: spec['onlyHeaders'] == true,
          redirect: spec['redirect'] != false && spec['followRedirects'] != false,
          toHex: spec['toHex'] == true,
          fallbackUa: spec['fallbackUa']?.toString(),
          ruleTitle: spec['ruleTitle']?.toString(),
          preloadedCookie: spec['preloadedCookie']?.toString(),
        );
      } else if (kind == 'batch_fetch') {
        final (tasks, ua, title, cookie) =
            payload as (List<Map<String, dynamic>>, String?, String?, String?);
        response = await HikerHttpExecutor.instance.executeBatch(
          tasks,
          fallbackUa: ua,
          ruleTitle: title,
          preloadedCookie: cookie,
        );
      } else if (kind == 'get_cookie') {
        final targetUrl = payload.toString();
        final uri = Uri.tryParse(targetUrl);
        final host = uri != null ? uri.host.toLowerCase() : '';
        response = host.isNotEmpty
            ? HybridCookieBridge.instance
                .getMergedCookieForHost(host, ruleTitle: rule.title)
            : '';
      } else if (kind == 'set_cookie') {
        String targetUrl = '';
        String cookie = '';
        if (payload is (String, String)) {
          targetUrl = payload.$1;
          cookie = payload.$2;
        } else if (payload is List && payload.length >= 2) {
          targetUrl = payload[0]?.toString() ?? '';
          cookie = payload[1]?.toString() ?? '';
        }
        final uri = Uri.tryParse(targetUrl);
        final host = uri != null ? uri.host.toLowerCase() : '';
        if (host.isNotEmpty && cookie.isNotEmpty) {
          HybridCookieBridge.instance
              .saveCookie(host, cookie, ruleTitle: rule.title);
        }
        response = true;
      } else if (kind == 'public_item') {
        final (op, key, value) = payload as (String, String, String?);
        final storageKey = '__public__@$key';
        if (op == 'set') {
          final val = value ?? '';
          _publicItemMemory[storageKey] = val;
          _writes = _storageWrites = _storageWrites.then((_) async {
            await AppDatabase.instance.putVar(storageKey, val);
          }).catchError((_) {});
          response = 'ok';
        } else if (op == 'clear') {
          _publicItemMemory.remove(storageKey);
          _writes = _storageWrites = _storageWrites.then((_) async {
            await AppDatabase.instance.clearVar(storageKey);
          }).catchError((_) {});
          response = 'ok';
        } else {
          String? found = _publicItemMemory[storageKey];
          if (found == null) {
            try {
              found = await AppDatabase.instance.getVar(storageKey);
              if (found != null) _publicItemMemory[storageKey] = found;
            } catch (_) {}
          }
          response = found ?? '';
        }
      } else if (kind == 'web_proxy') {
        final (op, id, config) = payload as (String, String, Object?);
        if (op == 'add') {
          response = HikerWebProxyService.instance.addRule(id, config);
        } else if (op == 'refresh') {
          response = HikerWebProxyService.instance.refreshRule(id, config);
        } else if (op == 'remove') {
          response = HikerWebProxyService.instance.removeRule(id).toString();
        } else if (op == 'clearM3u8') {
          HikerWebProxyService.instance.clearM3u8Cache();
          response = 'true';
        } else {
          response = '';
        }
      } else if (kind == 'rules_meta') {
        final (op, count) = payload as (String, int);
        final all = await AppDatabase.instance.getAllRules();
        if (op == 'count') {
          response = all.length.toString();
        } else {
          final slice = all.take(count > 0 ? count : 10);
          response = jsonEncode(slice.map((r) => {'title': r.title, 'author': r.author, 'url': r.url}).toList());
        }
      } else if (kind == 'python_rpc') {
        final payloadMap = Map<String, dynamic>.from(payload as Map);
        response = await HikerPythonRunner.dispatch(payloadMap);
      }
    } catch (error) {
      if (kind == 'webview') webViewFailures++;
      debugPrint('[HikerIsolateRunner] $kind: $error');
    }
    final directory = _replies;
    if (_disposed || directory == null) return;
    // A worker in a synchronous QuickJS callback cannot dispatch a ReceivePort
    // event. Publish the response atomically while the root isolate stays async.
    final staging = File(path.join(directory.path, '$id.tmp'));
    final target = File(path.join(directory.path, '$id.json'));
    try {
      try {
        await staging.writeAsString(jsonEncode(response), flush: true);
        if (target.existsSync()) {
          try { target.deleteSync(); } catch (_) {}
        }
        await staging.rename(target.path);
      } catch (_) {
        // Windows 上跨进程锁或重命名竞争时回退：直接原子覆盖写入目标文件
        await target.writeAsString(jsonEncode(response), flush: true);
        try { if (staging.existsSync()) staging.deleteSync(); } catch (_) {}
      }
    } on FileSystemException {
      // Cancellation may remove the reply directory while a reply is written.
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cancelled.complete();
    final pending = _pending;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(StateError('规则执行已取消'));
    }
    if (!_ready.isCompleted) {
      // A call waiting on the worker handshake must also finish on cancellation.
      _ready.future.ignore();
      _ready.completeError(StateError('规则执行已取消'));
    }
    _workerCommands?.send(('dispose', const <Object?>[]));
    if (_messages == null) _markWorkerStopped();

    // 核心安全熔断：若 Worker 在 500ms 内未正常退出，安全终止 Isolate (避免 immediate 强杀导致 QuickJS C 堆损坏与闪退)
    final isolateToKill = _workerIsolate;
    if (isolateToKill != null && !_workerStopped.isCompleted) {
      Timer(const Duration(milliseconds: 500), () {
        if (!_workerStopped.isCompleted) {
          try {
            isolateToKill.kill(priority: Isolate.beforeNextEvent);
          } catch (_) {}
          _markWorkerStopped();
        }
      });
    }

    final replies = _replies;
    if (replies != null) unawaited(_removeReplies(replies));
  }

  static Future<void> _removeReplies(Directory directory) async {
    try {
      // The directory is owned by this session and consists only of reply files.
      await for (final file in directory.list(followLinks: false)) {
        if (file is File) {
          try {
            await file.delete();
          } on FileSystemException {
            // The worker may have already consumed this reply.
          }
        }
      }
      await directory.delete();
    } on FileSystemException {
      // A worker may have consumed the same file.
    }
  }

  static Future<List<RuleItem>> execute({
    required HikerRule rule,
    required String currentUrl,
    int page = 1,
    String keyword = '',
    String input = '',
    String myCate = '',
    int? myIndex,
    String? initialHtml,
    Map<String, dynamic>? initialPageParams,
    String codeToExecute = '',
    String myType = 'home',
    void Function(HikerUiAction)? onUiAction,
    void Function(Map<String, dynamic>)? onPageParamsUpdated,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final engine = HikerIsolateRunner(rule: rule, timeout: timeout)
      ..onUiAction = onUiAction;
    try {
      await engine.initSandbox(
        currentUrl: currentUrl,
        page: page,
        keyword: keyword,
        input: input,
        myCate: myCate,
        myIndex: myIndex,
        initialHtml: initialHtml,
        initialPageParams: initialPageParams,
        myType: myType,
      );
      final items = codeToExecute.isEmpty
          ? await engine.executeHome()
          : await engine.executeCode(codeToExecute);
      onPageParamsUpdated?.call(engine.pageParams);
      return items;
    } finally {
      engine.dispose();
    }
  }
}

void _runHikerSession(
  (
    SendPort,
    HikerRule,
    ({String crypto, String shims, String template}),
    String,
    RuleVaultSnapshot,
    String?,
  ) context,
) async {
  final (output, rule, assets, replyPath, vault, filesDirectory) = context;
  if (filesDirectory != null && filesDirectory.isNotEmpty) {
    EngineFileSystemBridge.setPersistentRootDirectory(filesDirectory);
  }
  RuleKeyVaultService.instance.loadSnapshot(vault);
  final commands = ReceivePort();
  var hostId = 0;

  Object? askHost(String operation, Object payload, Duration timeout) {
    final id = ++hostId;
    final file = File(path.join(replyPath, '$id.json'));
    output.send(('host', (id, operation, payload)));
    final watch = Stopwatch()..start();
    while (watch.elapsed < timeout && Directory(replyPath).existsSync()) {
      if (file.existsSync()) {
        try {
          final content = file.readAsStringSync().trim();
          if (content.isNotEmpty) {
            try {
              file.deleteSync();
            } on FileSystemException {/* cancelled */}
            return jsonDecode(content);
          }
        } on FileSystemException {
          // 正在写入或被系统锁占用，稍后重试
        } on FormatException {
          // 尚未完全写入完成，稍后重试
        }
      }
      sleep(const Duration(milliseconds: 15));
    }
    if (!Directory(replyPath).existsSync()) {
      // 宿主会话已被取消/销毁，立即静默中断执行，杜绝僵尸重试与误报超时
      throw StateError('HikerIsolateRunner session cancelled');
    }
    debugPrint('[HikerIsolateRunner] askHost 等待宿主响应超时: op=$operation, id=$id, 耗时: ${watch.elapsedMilliseconds}ms');
    return null;
  }

  final lookedUpRules = <String, HikerRule?>{};
  final engine = HikerJsEngine(
    rule: rule,
    assets: assets,
    isCancelled: () => !Directory(replyPath).existsSync(),
    ruleFilesDirectory: filesDirectory,
    findInstalledRule: (title) => lookedUpRules.putIfAbsent(title, () {
      final response = askHost('rule', title, const Duration(seconds: 5));
      return response is Map<String, dynamic>
          ? HikerRule.fromMap(response)
          : null;
    }),
    persistVariable: (key, value) async =>
        output.send(('variable', (key, value))),
    cacheM3u8Handler: (url, cleaned) {
      final res = askHost('m3u8_cache', (url, cleaned), const Duration(seconds: 5));
      return res?.toString() ?? M3u8CleanerService.instance.registerPlaylist(url, cleaned);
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
    batchFetchHandler: (tasks) {
      final res = askHost(
        'batch_fetch',
        (tasks, rule.ua, rule.title, null),
        const Duration(seconds: 35),
      );
      if (res is List) {
        return res.map((e) => e?.toString() ?? '').toList();
      }
      return List<String>.filled(tasks.length, '');
    },
    cookieLookupHandler: (url) {
      final res = askHost('get_cookie', url, const Duration(seconds: 3));
      return res?.toString() ?? '';
    },
    cookieSaveHandler: (url, cookie) {
      askHost('set_cookie', (url, cookie), const Duration(seconds: 3));
    },
    publicItemHandler: (op, key, value) {
      final res = askHost('public_item', (op, key, value), const Duration(seconds: 10));
      return res?.toString() ?? '';
    },
    onRuleConfigUpdated: (config) {
      output.send(('rule_config', config));
    },
    webProxyHandler: (op, id, config) {
      final res = askHost('web_proxy', (op, id, config), const Duration(seconds: 3));
      return res?.toString() ?? '';
    },
    pythonRpcHandler: (payload) =>
        askHost('python_rpc', payload, const Duration(seconds: 12)),
    webViewFetch: (url, options) {
      final response = askHost(
          'webview',
          (url, options),
          HikerBrowserService.ruleWebViewTimeout(options) +
              const Duration(seconds: 3));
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
            publishedCookies = (args.length > 10 && args[10] is Map)
                ? (args[10] as Map).map((k, v) => MapEntry(k?.toString() ?? '', v?.toString() ?? ''))
                : <String, String>{};
            HikerNetworkBridge.restoreCookies(publishedCookies);
            final rawItems = (args.length > 11 && args[11] != null) ? args[11] as List : null;
            final parsedItems = rawItems
                ?.map((m) => RuleItem.fromJson(Map<String, dynamic>.from(m as Map)))
                .toList();
            final initialConfig = (args.length > 12 && args[12] is Map)
                ? Map<String, dynamic>.from(args[12] as Map)
                : null;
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
            );
            if (initialConfig != null && initialConfig.isNotEmpty) {
              engine.jsRuntime.evaluate('''
                global.config = Object.assign({}, ${jsonEncode(initialConfig)}, global.config || {});
                window.config = global.config;
              ''');
            }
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
          final currentCookies = HikerNetworkBridge.cookieSnapshot;
          final updatedCookies = {
            for (final cookie in currentCookies.entries)
              if (publishedCookies[cookie.key] != cookie.value)
                cookie.key: cookie.value,
          };
          if (updatedCookies.isNotEmpty) {
            output.send(('cookies', updatedCookies));
          }
          publishedCookies = currentCookies;
          final html = engine.preloadedHtml;
          output.send((
            'state',
            (
              html == publishedHtml ? null : html,
              engine.detectedCaptchaUrl,
              engine.pageParams
            )
          ));
          publishedHtml = html;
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
