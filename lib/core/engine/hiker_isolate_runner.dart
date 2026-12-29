import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../database/app_database.dart';
import '../market/rule_key_vault_service.dart';
import 'bridge/engine_filesystem_bridge.dart';
import 'hiker_debug_console.dart';
import 'hiker_network_bridge.dart';
import 'hiker_runner_engine_probe.dart';
import 'sandbox/hiker_storage_bridge.dart';
import 'hiker_ui_actions.dart';
import 'hiker_x5_event_bus.dart';
import 'isolate/isolate_assets_and_storage.dart';
import 'isolate/isolate_host_rpc_handler.dart';
import 'isolate/isolate_warm_pool.dart';
import 'isolate/isolate_worker_session.dart';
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
    this.poolable = false,
    this.poolScope = 'default',
    this.ephemeralStorage = false,
  });
  factory HikerIsolateRunner.acquire({
    required HikerRule rule,
    Duration timeout = const Duration(seconds: 60),
    HikerWebViewFetcher? webViewFetcher,
    String? ruleFilesDirectory,
    String poolScope = 'default',
  }) =>
      HikerIsolateRunner(
        rule: rule,
        timeout: timeout,
        webViewFetcher: webViewFetcher,
        ruleFilesDirectory: ruleFilesDirectory,
        poolable: true,
        poolScope: poolScope,
      );
  static bool _purgedLegacyMirrors = false;
  final HikerRule rule;
  final Duration timeout;
  final HikerWebViewFetcher? webViewFetcher;
  final String? ruleFilesDirectory;
  final bool poolable;
  final String poolScope;
  final bool ephemeralStorage;
  bool _javaEnhanced = false;
  final _ready = Completer<SendPort>();
  final _cancelled = Completer<void>();
  WarmWorkerSlot? _slot;
  bool _isWarmAcquired = false;
  bool _hasWorkerError = false;
  bool _timedOut = false;
  bool _recycled = false;
  final _workerStopped = Completer<void>();
  final _hostRequests = <Future<void>>{};
  Future<void> get closed async {
    await _workerStopped.future;
    await Future.wait(_hostRequests.toList());
  }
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
  /// 使指定规则的温热 Worker 池失效并递增代际，防止切源后在途旧 Worker 被复用
  static void invalidateRulePool(String ruleTitle) =>
      HikerIsolateWarmPool.instance.invalidateRule(ruleTitle);
  void Function(List<RuleItem>)? onInitialResult;
  void Function(HikerUiAction)? onUiAction;
  void Function()? onRefresh;
  void Function(bool)? onBack;
  /// 持久化变量变更（setItem / clearItem）
  void Function(String, String)? onVarChanged;
  void Function(String)? onVarRemoved;
  /// 内存变量变更（putMyVar / clearMyVar），不落 SQLite；仅供草稿/多线路探测等监听内存变化
  void Function(String, String)? onMemoryVarChanged;
  void Function(String)? onMemoryVarRemoved;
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
    bool prefetchUrl = true,
    Map<String, String>? initialVariablesOverride,
  }) async {
    final startFuture = (_starting ??= _start());
    if (!_purgedLegacyMirrors && !ephemeralStorage) {
      _purgedLegacyMirrors = true;
      AppDatabase.instance.purgeLegacyFileMirrorVars().then((_) {}, onError: (_) {});
    }
    if (!ephemeralStorage && IsolateAssetsAndStorage.hasPendingWrites) {
      await IsolateAssetsAndStorage.waitForPendingWrites(
        timeout: const Duration(milliseconds: 600),
      );
    }
    final mergedVariables = ephemeralStorage
        ? Map<String, String>.from(initialVariablesOverride ?? const {})
        : await IsolateAssetsAndStorage.loadAndPurgeScopedVariables(rule.title);
    final initialRuleConfig = _decodeRuleConfigSnapshot(rule.title, mergedVariables);
    (IsolateAssetsAndStorage.vaultSync ??= RuleKeyVaultService.instance
            .syncVault()
            .whenComplete(() => IsolateAssetsAndStorage.vaultSync = null))
        .ignore();
    await startFuture;

    final bool warmReuse = _isWarmAcquired && _slot != null;
    final Map<String, String> payloadVars;
    final List<String> removedKeys;
    if (warmReuse) {
      final prevVars = _slot!.lastPushedVars;
      final delta = <String, String>{};
      for (final e in mergedVariables.entries) {
        if (prevVars[e.key] != e.value) delta[e.key] = e.value;
      }
      removedKeys = prevVars.keys.where((k) => !mergedVariables.containsKey(k)).toList();
      payloadVars = delta;
    } else {
      payloadVars = mergedVariables;
      removedKeys = const <String>[];
    }
    _slot?.lastPushedVars = Map<String, String>.from(mergedVariables);
    _slot?.lastWriteRevision = IsolateAssetsAndStorage.variableWriteRevision;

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
      payloadVars,
      ruleFilesDirectory == null && !ephemeralStorage
          ? HikerNetworkBridge.cookieSnapshot
          : <String, String>{},
      initialItems?.map((e) => e.toJson()).toList(),
      initialRuleConfig,
      warmReuse,
      removedKeys,
      prefetchUrl,
      AppDatabase.loadedRuleTitlesSnapshot?.toList(),
      AppDatabase.ruleCacheEpoch,
      RuleKeyVaultService.instance.evalPrivateKeys,
    ]);
  }

  static Map<String, dynamic> _decodeRuleConfigSnapshot(String ruleTitle, Map<String, String> mergedVars) {
    final cleanTitle = ruleTitle.trim();
    if (cleanTitle.isEmpty) return const {};
    final raw = mergedVars['__rule_config__:$cleanTitle'];
    if (raw == null || raw.trim().isEmpty) return const {};
    try { final decoded = jsonDecode(raw); if (decoded is Map) return Map<String, dynamic>.from(decoded); } catch (_) {}
    return const {};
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
    if (_disposed || _slot?.commands == null) return;
    try {
      _slot!.commands?.send(('lifecycle', [event]));
      await IsolateAssetsAndStorage.waitForPendingWrites();
    } catch (_) {}
  }

  Future<int> _registerHost(String token, String? effectiveFilesDir) async {
    return IsolateHostRpcHandler.registerSyncSession(
      token: token, rule: rule, webViewFetcher: webViewFetcher,
      cancelled: _cancelled.future, isDisposed: () => _disposed,
      onWebViewRequest: () => webViewRequests++, onWebViewFailure: () => webViewFailures++,
      trackWrite: (write) => _writes = write, filesDirectory: effectiveFilesDir,
      ephemeralStorage: ephemeralStorage, javaEnhanced: _javaEnhanced,
    );
  }
  Future<void> _start() async {
    final effectiveFilesDir = ruleFilesDirectory ?? EngineFileSystemBridge.persistentRootDirectory;
    _javaEnhanced = await HikerRunnerEngineProbe.resolveJavaEnhanced(
      rule,
      filesDirectory: effectiveFilesDir,
    );
    final signature = HikerIsolateWarmPool.computeSignature(rule, ruleFilesDirectory, poolScope: '$poolScope:java=$_javaEnhanced');
    if (poolable) {
      final pooled = HikerIsolateWarmPool.instance.acquire(signature);
      if (pooled != null) {
        await _registerHost(pooled.replies.path, effectiveFilesDir);
        _slot = pooled;
        _isWarmAcquired = true;
        pooled.onMessage = _onMessage;
        if (!_ready.isCompleted) _ready.complete(pooled.commands!);
        return;
      }
    }

    final (globalGen, ruleGen) =
        HikerIsolateWarmPool.instance.currentGeneration(rule.title);
    final assets = await (IsolateAssetsAndStorage.assetsFuture ??=
        IsolateAssetsAndStorage.loadAssets());
    final replies = await Directory.systemTemp.createTemp('deepcloud-rule-');
    if (_disposed) {
      await IsolateAssetsAndStorage.removeRepliesDirectory(replies);
      throw StateError('规则执行已取消');
    }
    final messages = ReceivePort();
    _ready.future.ignore();
    final syncPort = await _registerHost(replies.path, effectiveFilesDir);
    try {
      final isolate = await Isolate.spawn(
        runHikerWorkerSession,
        (messages.sendPort, rule, assets, replies.path, RuleKeyVaultService.instance.snapshot, effectiveFilesDir, syncPort, _javaEnhanced),
        debugName: 'hiker:${rule.title}', onError: messages.sendPort, onExit: messages.sendPort,
      );
      final slot = WarmWorkerSlot(
        signature: signature,
        ruleTitle: rule.title,
        isolate: isolate,
        messages: messages,
        replies: replies,
        generation: ruleGen,
        globalGeneration: globalGen,
      )
        ..onMessage = _onMessage
        ..attachMessageLoop();
      _slot = slot;
    } catch (_) {
      messages.close();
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
          _timedOut = true;
          dispose();
          throw TimeoutException('规则执行超时');
        });
        await _writes;
        return result;
      } finally {
        _pending = null;
      }
    } on TimeoutException {
      _timedOut = true;
      dispose();
      throw TimeoutException('后台规则执行超时（${timeout.inSeconds} 秒）');
    }
  }

  void _markWorkerStopped() {
    if (!_workerStopped.isCompleted) _workerStopped.complete();
  }

  void _onMessage(dynamic message) {
    if (message == null) _markWorkerStopped();
    if (message case ('ready', final SendPort channel)) {
      _slot?.commands = channel;
      if (_disposed) {
        if (!_recycled) channel.send(('dispose', const <Object?>[]));
      } else {
        if (!_ready.isCompleted) _ready.complete(channel);
      }
      return;
    }
    if (_disposed) return;
    if (message == null || message is List) {
      _hasWorkerError = true;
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
        _hasWorkerError = true;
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
        if (ruleFilesDirectory == null && !ephemeralStorage) {
          HikerNetworkBridge.restoreCookies(
            payload as Map<String, String>,
            ruleTitle: rule.title,
          );
        }
      case 'variable':
        final (key, value) = payload as (String, String?);
        if (!ephemeralStorage) {
          _slot?.recordWorkerVariableMutation(key, value);
          _writes = IsolateAssetsAndStorage.enqueueVarWrite(key, value, rule.title);
        }
        if (value != null) { onVarChanged?.call(key, value); } else { onVarRemoved?.call(key); }
      case 'variable_mem':
        final (key, value) = payload as (String, String?);
        if (!ephemeralStorage) {
          _slot?.recordWorkerVariableMutation(key, value);
          if (value == null) {
            HikerStorageBridge.clearVarMemoryCache(key, rule.title);
            // 清理历史版本误持久化的同名变量，避免 clearMyVar 后刷新又从 SQLite 读回旧值
            _writes = IsolateAssetsAndStorage.clearVariableMemoryAndPersistent(key, rule.title);
          } else {
            HikerStorageBridge.updateVarMemoryCache(key, value, rule.title);
          }
          IsolateAssetsAndStorage.variableWriteRevision++;
        }
        if (value != null) {
          onMemoryVarChanged?.call(key, value);
        } else {
          onMemoryVarRemoved?.call(key);
        }
      case 'rule_config':
        final cfgMap = payload as Map<String, dynamic>;
        if (!ephemeralStorage) {
          if (rule.title.trim().isNotEmpty) {
            _slot?.recordWorkerVariableMutation('__rule_config__:${rule.title.trim()}', jsonEncode(cfgMap));
          }
          _writes = IsolateAssetsAndStorage.persistRuleConfig(rule.title, cfgMap);
        }
      case 'host':
        final request = IsolateHostRpcHandler.handle(
          request: payload as (int, String, Object),
          rule: rule,
          webViewFetcher: webViewFetcher,
          cancelled: _cancelled.future,
          getRepliesDir: () => _slot?.replies,
          isDisposed: () => _disposed,
          onWebViewRequest: () => webViewRequests++,
          onWebViewFailure: () => webViewFailures++,
          trackWrite: (write) => _writes = write,
          filesDirectory: ruleFilesDirectory ?? EngineFileSystemBridge.persistentRootDirectory,
          ephemeralStorage: ephemeralStorage, javaEnhanced: _javaEnhanced,
        );
        _hostRequests.add(request);
        request.whenComplete(() => _hostRequests.remove(request)).ignore();
    }
  }

  /// 健康空载时将温热 Worker 归还复用池，否则立即销毁
  void recycleOrDispose() {
    if (_disposed) return;
    final slot = _slot;
    final canRecycle = poolable &&
        slot != null &&
        !slot.disposed &&
        slot.commands != null &&
        !_hasWorkerError &&
        !_timedOut &&
        _pending == null &&
        _hostRequests.isEmpty &&
        !_cancelled.isCompleted;
    if (!canRecycle) {
      dispose();
      return;
    }
    _recycled = true;
    IsolateHostRpcHandler.unregisterSyncSession(slot.replies.path);
    _disposed = true;
    onInitialResult = null; onUiAction = null; onRefresh = null; onBack = null;
    onVarChanged = null; onVarRemoved = null;
    onMemoryVarChanged = null; onMemoryVarRemoved = null;
    onPageTitleChanged = null; onPagePicUrlChanged = null;
    _markWorkerStopped();
    HikerIsolateWarmPool.instance.release(slot);
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (!_cancelled.isCompleted) _cancelled.complete();
    final pending = _pending;
    if (pending != null && !pending.isCompleted) pending.completeError(StateError('规则执行已取消'));
    if (!_ready.isCompleted) {
      _ready.future.ignore();
      _ready.completeError(StateError('规则执行已取消'));
    }
    IsolateHostRpcHandler.unregisterSyncSession(_slot?.replies.path);
    _slot?.terminate();
    _markWorkerStopped();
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
    void Function(List<RuleItem>)? onPartialItems,
    void Function(Map<String, dynamic>)? onPageParamsUpdated,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final engine = HikerIsolateRunner.acquire(rule: rule, timeout: timeout)
      ..onUiAction = onUiAction
      ..onInitialResult = onPartialItems;
    try {
      await engine.initSandbox(
        currentUrl: currentUrl, page: page, keyword: keyword, input: input,
        myCate: myCate, myIndex: myIndex, initialHtml: initialHtml,
        initialPageParams: initialPageParams, myType: myType,
      );
      final items = codeToExecute.isEmpty ? await engine.executeHome() : await engine.executeCode(codeToExecute);
      onPageParamsUpdated?.call(engine.pageParams);
      return items;
    } finally {
      engine.recycleOrDispose();
    }
  }
}
