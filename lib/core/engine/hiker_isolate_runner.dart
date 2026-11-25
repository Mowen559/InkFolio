import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'package:flutter/foundation.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../database/app_database.dart';
import '../market/rule_key_vault_service.dart';
import 'bridge/engine_filesystem_bridge.dart';
import 'hiker_debug_console.dart';
import 'hiker_network_bridge.dart';
import 'hiker_ui_actions.dart';
import 'hiker_x5_event_bus.dart';
import 'isolate/isolate_assets_and_storage.dart';
import 'isolate/isolate_host_rpc_handler.dart';
import 'isolate/isolate_worker_session.dart';
import 'sandbox/hiker_storage_bridge.dart';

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

  /// 异步入队变量存储任务，保证线程安全与时钟有序
  static Future<void> enqueueVarWrite(String key, String? value, [String? ruleTitle]) =>
      IsolateAssetsAndStorage.enqueueVarWrite(key, value, ruleTitle);

  /// 等待当前所有排队的持久化变量落库完成，确保后续新 Worker 沙箱预读变量时 100% 完整
  static Future<void> drainStorageWrites() =>
      IsolateAssetsAndStorage.drainStorageWrites();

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
    await IsolateAssetsAndStorage.waitForPendingWrites(
      timeout: const Duration(milliseconds: 600),
    );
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
        IsolateAssetsAndStorage.publicItemMemory[e.key] = e.value;
      }
    }
    Map<String, dynamic> initialRuleConfig = {};
    if (rule.title.isNotEmpty) {
      try {
        initialRuleConfig = await AppDatabase.instance.getRuleConfig(rule.title);
      } catch (_) {}
    }
    (IsolateAssetsAndStorage.vaultSync ??= RuleKeyVaultService.instance
            .syncVault()
            .whenComplete(() => IsolateAssetsAndStorage.vaultSync = null))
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
      await IsolateAssetsAndStorage.waitForPendingWrites();
    } catch (_) {}
  }

  Future<void> _start() async {
    final assets = await (IsolateAssetsAndStorage.assetsFuture ??=
        IsolateAssetsAndStorage.loadAssets());
    final replies = await Directory.systemTemp.createTemp('deepcloud-rule-');
    if (_disposed) {
      await IsolateAssetsAndStorage.removeRepliesDirectory(replies);
      throw StateError('规则执行已取消');
    }
    _replies = replies;
    final messages = ReceivePort()..listen(_onMessage);
    _messages = messages;
    _ready.future.ignore();
    try {
      _workerIsolate = await Isolate.spawn(
        runHikerWorkerSession,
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
      await IsolateAssetsAndStorage.removeRepliesDirectory(replies);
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
        _writes = IsolateAssetsAndStorage.enqueueVarWrite(key, value, rule.title);
        if (value != null) onVarChanged?.call(key, value);
      case 'rule_config':
        _writes = IsolateAssetsAndStorage.persistRuleConfig(
          rule.title,
          payload as Map<String, dynamic>,
        );
      case 'host':
        final request = IsolateHostRpcHandler.handle(
          request: payload as (int, String, Object),
          rule: rule,
          webViewFetcher: webViewFetcher,
          cancelled: _cancelled.future,
          getRepliesDir: () => _replies,
          isDisposed: () => _disposed,
          onWebViewRequest: () => webViewRequests++,
          onWebViewFailure: () => webViewFailures++,
          trackWrite: (write) => _writes = write,
        );
        _hostRequests.add(request);
        request.whenComplete(() => _hostRequests.remove(request)).ignore();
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
      _ready.future.ignore();
      _ready.completeError(StateError('规则执行已取消'));
    }
    _workerCommands?.send(('dispose', const <Object?>[]));
    if (_messages == null) _markWorkerStopped();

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
    if (replies != null) {
      unawaited(IsolateAssetsAndStorage.removeRepliesDirectory(replies));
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
