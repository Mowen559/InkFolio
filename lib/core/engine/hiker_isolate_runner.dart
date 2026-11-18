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
import '../network/hybrid_cookie_bridge.dart';
import 'bridge/engine_filesystem_bridge.dart';
import 'hiker_network_bridge.dart';
import 'hiker_ui_actions.dart';
import 'js_engine.dart';
import 'mobile_sync_http_transport.dart';
import 'rule_execution_diagnostics.dart';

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
  static Future<void>? _pendingStorageWrite;
  static Future<void> get _storageWrites =>
      _pendingStorageWrite ?? Future<void>.value();
  static Future<bool>? _vaultSync;
  static Future<({String crypto, String shims, String template})>? _assets;

  static Future<void> _enqueueStorageTask(Future<void> Function() task) {
    final previous = _pendingStorageWrite;
    late final Future<void> current;
    current = () async {
      if (previous != null) {
        try {
          await previous;
        } catch (_) {}
      }
      try {
        await task();
      } catch (error) {
        debugPrint('[HikerIsolateRunner] 变量保存失败：$error');
      } finally {
        if (identical(_pendingStorageWrite, current)) {
          _pendingStorageWrite = null;
        }
      }
    }();
    _pendingStorageWrite = current;
    return current;
  }

  /// 将 UI 层（如 input 组件 onChange）写入的变量串行排入共享持久化队列，
  /// 同步双写裸键与规则命名空间键 `${ruleTitle}@${key}`，确保后续 Worker 沙箱 0ms 读到最新值。
  static Future<void> enqueueVarWrite(
    String key,
    String value, [
    String? ruleTitle,
  ]) {
    HikerJsEngine.updateVarMemoryCache(key, value, ruleTitle);
    final scopedKey =
        (ruleTitle != null && ruleTitle.isNotEmpty && !key.contains('@'))
            ? '$ruleTitle@$key'
            : (ruleTitle != null && key.startsWith('$ruleTitle@')
                ? key.substring('$ruleTitle@'.length)
                : null);
    return _enqueueStorageTask(() async {
      await AppDatabase.instance.putVar(key, value);
      if (scopedKey != null) {
        await AppDatabase.instance.putVar(scopedKey, value);
      }
    });
  }

  /// 等待当前所有排队的持久化变量落库完成，确保后续新 Worker 沙箱预读变量时 100% 完整
  static Future<void> drainStorageWrites() async {
    final pending = _pendingStorageWrite;
    if (pending != null) {
      try {
        await pending;
      } catch (_) {}
    }
  }

  static Future<({String crypto, String shims, String template})>
      _loadAssets() async {
    Future<String> read(String name) async {
      try {
        return await rootBundle.loadString(name);
      } catch (_) {
        try {
          return await File(name).readAsString();
        } catch (_) {
          return '';
        }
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
  }) async {
    await drainStorageWrites();
    await _storageWrites;
    Map<String, String> variables = {};
    try {
      variables = await AppDatabase.instance.getAllVars();
    } catch (error) {
      debugPrint('[HikerIsolateRunner] 变量预读失败：$error');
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
      variables,
      ruleFilesDirectory == null
          ? HikerNetworkBridge.cookieSnapshot
          : <String, String>{},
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

  Future<void> _start() async {
    final assets = await (_assets ??= _loadAssets());
    final replies = await _createReplyDirectory();
    if (_disposed) {
      await _removeReplies(replies);
      throw StateError('规则执行已取消');
    }
    _replies = replies;
    final messages = ReceivePort()..listen(_onMessage);
    _messages = messages;
    _ready.future.ignore();
    final effectiveFilesDir = ruleFilesDirectory ?? EngineFileSystemBridge.persistentRootDirectory;
    final effectiveCookieDir = HybridCookieBridge.persistentCookieDirectory;
    try {
      await Isolate.spawn(
        _runHikerSession,
        (
          messages.sendPort,
          rule,
          assets,
          replies.path,
          RuleKeyVaultService.instance.snapshot,
          effectiveFilesDir,
          effectiveCookieDir,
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
        onPageTitleChanged?.call(payload as String);
      case 'picture':
        onPagePicUrlChanged?.call(payload as String);
      case 'diag':
        final (msg, isErr) = payload as (String, bool);
        RuleExecutionDiagnostics.record(
          category: 'JS',
          ruleTitle: rule.title,
          message: msg,
          isError: isErr,
        );
      case 'cookies':
        if (ruleFilesDirectory == null) {
          HikerNetworkBridge.restoreCookies(payload as Map<String, String>);
        }
      case 'variable':
        final (key, value) = payload as (String, String?);
        if (value != null) {
          HikerJsEngine.updateVarMemoryCache(key, value, rule.title);
        }
        final scopedKey = (rule.title.isNotEmpty && !key.contains('@'))
            ? '${rule.title}@$key'
            : (key.startsWith('${rule.title}@')
                ? key.substring('${rule.title}@'.length)
                : null);
        _writes = _enqueueStorageTask(() async {
          if (value == null) {
            await AppDatabase.instance.clearVar(key);
            if (scopedKey != null) await AppDatabase.instance.clearVar(scopedKey);
          } else {
            await AppDatabase.instance.putVar(key, value);
            if (scopedKey != null) await AppDatabase.instance.putVar(scopedKey, value);
          }
        });
        if (value != null) onVarChanged?.call(key, value);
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
      } else if (kind == 'http') {
        final req = payload as Map<String, dynamic>;
        final rawUrl = req['rawUrl']?.toString() ?? '';
        final respText = await MobileSyncHttpTransport.execute(
          rawUrl: rawUrl,
          method: req['method']?.toString(),
          headers: req['headers'] is Map ? Map<String, dynamic>.from(req['headers'] as Map) : null,
          body: req['body'],
          timeoutMs: req['timeoutMs'] is num ? (req['timeoutMs'] as num).toInt() : null,
          withHeaders: req['withHeaders'] == true,
          followRedirects: req['followRedirects'] != false,
          toHex: req['toHex'] == true,
          fallbackUa: req['fallbackUa']?.toString(),
          ruleTitle: req['ruleTitle']?.toString(),
          preloadedCookie: req['preloadedCookie']?.toString(),
        );
        final host = Uri.tryParse(rawUrl)?.host.toLowerCase() ?? '';
        final updatedCookie =
            host.isNotEmpty ? HikerNetworkBridge.getCookieForDomain(host) : '';
        response = {
          'body': respText,
          'host': host,
          'cookie': updatedCookie,
        };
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
    try {
      await staging.writeAsString(jsonEncode(response));
      await staging.rename(path.join(directory.path, '$id.json'));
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
    final replies = _replies;
    if (replies != null) unawaited(_removeReplies(replies));
  }

  static Future<Directory> _createReplyDirectory() async {
    final persistentRoot = EngineFileSystemBridge.persistentRootDirectory;
    if (persistentRoot != null && persistentRoot.isNotEmpty) {
      try {
        final ipcParent = Directory(path.join(persistentRoot, '.ipc_replies'));
        if (!ipcParent.existsSync()) {
          await ipcParent.create(recursive: true);
        }
        return await ipcParent.createTemp('rule-');
      } catch (_) {}
    }
    return Directory.systemTemp.createTemp('deepcloud-rule-');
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

Future<void> _runHikerSession(
  (
    SendPort,
    HikerRule,
    ({String crypto, String shims, String template}),
    String,
    RuleVaultSnapshot,
    String?,
    String?,
  ) context,
) async {
  final (output, rule, assets, replyPath, vault, filesDirectory, cookieDirectory) = context;
  HybridCookieBridge.isWorkerIsolate = true;
  if (cookieDirectory != null && cookieDirectory.isNotEmpty) {
    HybridCookieBridge.persistentCookieDirectory = cookieDirectory;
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
    httpFetchSync: (request) {
      final timeoutMs = (request['timeoutMs'] is num)
          ? (request['timeoutMs'] as num).toInt().clamp(3000, 30000)
          : 15000;
      final response = askHost(
        'http',
        request,
        Duration(milliseconds: timeoutMs + 5000),
      );
      if (response is! Map) return '';
      final host = response['host']?.toString() ?? '';
      final cookie = response['cookie']?.toString() ?? '';
      if (host.isNotEmpty && cookie.isNotEmpty) {
        HikerNetworkBridge.setCookieForDomain(host, cookie);
      }
      return response['body']?.toString() ?? '';
    },
  )
    ..onInitialResult = ((items) => output.send(('items', items)))
    ..onUiAction = ((action) => output.send(('action', action)))
    ..onRefresh = (() => output.send(('refresh', null)))
    ..onBack = ((value) => output.send(('back', value)))
    ..onPageTitleChanged = ((value) => output.send(('title', value)))
    ..onPagePicUrlChanged = ((value) => output.send(('picture', value)))
    ..onDiagnosticLog = ((msg, isErr) => output.send(('diag', (msg, isErr))));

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
            publishedCookies = args[10] as Map<String, String>;
            HikerNetworkBridge.restoreCookies(publishedCookies);
            await engine.initSandbox(
              currentUrl: args[0] as String,
              page: args[1] as int,
              keyword: args[2] as String,
              input: args[3] as String,
              myCate: args[4] as String,
              myIndex: args[5] as int?,
              initialHtml: args[6] as String?,
              initialPageParams: args[7] as Map<String, dynamic>?,
              myType: args[8] as String,
              initialVariables: args[9] as Map<String, String>,
            );
          case 'home':
            result = await engine.executeHome();
          case 'code':
            result = await engine.executeCode(args[0] as String, fromAction: args[1] as bool);
          case 'page':
            result = engine.getSubPage(args.first as String);
          case 'pageCode':
            result = engine.getSubPageRule(args.first as String);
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
