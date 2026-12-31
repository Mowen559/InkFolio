import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../network/smart_proxy_policy.dart';

class _CachedRoute {
  final bool useProxy;
  final DateTime expiresAt;
  const _CachedRoute(this.useProxy, this.expiresAt);
}

/// 本地流媒体代理自适应双路路由器（Happy Eyeballs）
///
/// 解决桌面端播放器两类对立场景并存时的起播超时与地区 403 矛盾：
/// 1. `applyNativeDirectConnectionEnvironment()` 清空进程代理环境变量前，快照保存真实系统代理；
/// 2. 对未知主机在系统代理存在时采用「直连领先 250ms + 代理竞速」：
///    - 国内/限区 CDN（如代理返回 403）由直连胜出并缓存；
///    - 海外慢直连 CDN（如直连 137KB/s、代理 1MB/s）由代理率先 200 胜出并缓存至原始与 302 边缘主机。
class LocalMediaProxyRouter {
  static final LocalMediaProxyRouter instance = LocalMediaProxyRouter();

  final Duration directHeadStart;
  final Duration routeCacheTtl;
  final Duration proxyRefreshTtl;

  static const MethodChannel _windowChannel = MethodChannel('deepcloud/window');

  String? _capturedProxyDirective;
  String? _managedProxyDirective;
  String _managedRoutingMode = 'smart'; // 'smart' | 'force_proxy' | 'direct'
  String? _lastProxyFingerprint;
  bool _capturedFromEnv = false;
  DateTime? _lastProxyRefreshAt;
  Future<void>? _inFlightProxyRefresh;
  final Map<String, _CachedRoute> _hostRouteCache = {};
  final Map<String, Future<bool>> _inFlightProbes = {};

  LocalMediaProxyRouter({
    this.directHeadStart = const Duration(milliseconds: 250),
    this.routeCacheTtl = const Duration(minutes: 10),
    this.proxyRefreshTtl = const Duration(seconds: 5),
  });

  void _applyCapturedDirective(String? directive, {required bool fromEnv}) {
    final normalized = directive?.trim();
    final effective = (normalized != null && normalized.isNotEmpty) ? normalized : null;
    // 防自指污染：当受管代理内核把自身端口写入系统代理时，绝不覆盖启动前快照的原始系统代理
    if (!fromEnv && _managedProxyDirective != null && effective != null && effective.toUpperCase() == _managedProxyDirective!.toUpperCase()) {
      return;
    }
    _capturedFromEnv = fromEnv;
    if (effective != _lastProxyFingerprint) { _lastProxyFingerprint = effective; clearCache(); }
    _capturedProxyDirective = effective;
  }

  /// 在清空进程环境变量（NO_PROXY=*）之前捕获真实系统代理，供本地流媒体与全端网络按需复用
  void captureOriginalSystemProxy([Map<String, String>? env]) {
    final source = env ?? Platform.environment;
    final raw = _firstNonEmpty([
      source['HTTPS_PROXY'],
      source['https_proxy'],
      source['HTTP_PROXY'],
      source['http_proxy'],
    ]);
    final parsed = _normalizeProxyDirective(raw);
    if (parsed != null) {
      _applyCapturedDirective(parsed, fromEnv: true);
      return;
    }
    if (_capturedFromEnv) return;
    if (!kIsWeb && Platform.isWindows) {
      _applyCapturedDirective(_readWindowsRegistryProxy(), fromEnv: false);
    }
  }

  /// 动态刷新系统代理（Android 读取原生 ProxyInfo / 属性，Windows 异步读取注册表并带 5s TTL + 单飞合并），若代理指纹变化则自动清空旧缓存
  Future<void> refreshSystemProxy({
    bool force = false,
    @visibleForTesting Future<String?> Function()? androidProbeOverride,
  }) async {
    if (androidProbeOverride != null) {
      try {
        final raw = await androidProbeOverride().timeout(const Duration(milliseconds: 300));
        _applyCapturedDirective(_normalizeProxyDirective(raw), fromEnv: false);
        _lastProxyRefreshAt = DateTime.now();
      } catch (e) {
        debugPrint('[LocalMediaProxyRouter] androidProbeOverride failed: $e');
      }
      return;
    }
    if (_capturedFromEnv) return;
    final lastAt = _lastProxyRefreshAt;
    if (!force && lastAt != null && DateTime.now().difference(lastAt) < proxyRefreshTtl) {
      return;
    }
    final inFlight = _inFlightProxyRefresh;
    if (inFlight != null) {
      await inFlight;
      return;
    }
    final refreshFuture = () async {
      if (!kIsWeb && Platform.isWindows) {
        final directive = await _readWindowsRegistryProxyAsync();
        _applyCapturedDirective(directive, fromEnv: false);
        _lastProxyRefreshAt = DateTime.now();
        return;
      }
      if (!kIsWeb && Platform.isAndroid) {
        try {
          final raw = await _windowChannel
              .invokeMethod<String>('getSystemProxy')
              .timeout(const Duration(milliseconds: 300));
          _applyCapturedDirective(_normalizeProxyDirective(raw), fromEnv: false);
          _lastProxyRefreshAt = DateTime.now();
        } catch (_) {}
      }
    }();
    _inFlightProxyRefresh = refreshFuture;
    try {
      await refreshFuture;
    } finally {
      if (identical(_inFlightProxyRefresh, refreshFuture)) {
        _inFlightProxyRefresh = null;
      }
    }
  }

  /// 供单测注入模拟代理指令（例如 `PROXY 127.0.0.1:7897` 或 `null`）
  @visibleForTesting
  void setCapturedProxyForTesting(String? directive) {
    _applyCapturedDirective(directive, fromEnv: directive != null);
  }

  void clearCache() {
    _hostRouteCache.clear();
    _inFlightProbes.clear();
  }

  void invalidateHost(String host) {
    final key = host.trim().toLowerCase();
    if (key.isNotEmpty) {
      _hostRouteCache.remove(key);
    }
  }

  bool? getCachedUseProxy(String host, {DateTime? now}) {
    final key = host.trim().toLowerCase();
    final entry = _hostRouteCache[key];
    if (entry == null) return null;
    if ((now ?? DateTime.now()).isAfter(entry.expiresAt)) {
      _hostRouteCache.remove(key);
      return null;
    }
    return entry.useProxy;
  }

  void rememberHostRoute(String host, {required bool useProxy, DateTime? now}) {
    final key = host.trim().toLowerCase();
    if (key.isEmpty || isLocalOrPrivateHost(key)) return;
    _hostRouteCache[key] = _CachedRoute(useProxy, (now ?? DateTime.now()).add(routeCacheTtl));
  }

  /// 注入受管代理内核覆盖（优先级高于系统代理，清空时自动回退系统代理/直连）
  void setManagedProxyOverride(String? directive, {String routingMode = 'smart'}) {
    final norm = _normalizeProxyDirective(directive);
    final mode = (routingMode == 'force_proxy' || routingMode == 'direct') ? routingMode : 'smart';
    if (_managedProxyDirective != norm || _managedRoutingMode != mode) {
      _managedProxyDirective = norm;
      _managedRoutingMode = mode;
      clearCache();
    }
  }

  String? get managedProxyDirective => _managedProxyDirective;
  String get managedRoutingMode => _managedRoutingMode;

  /// 为 `_proxyClient.findProxy` 提供代理指令（受管内核覆盖 > 已快照系统代理 > 环境变量）
  String resolveProxyDirective(Uri uri) {
    if (isLocalOrPrivateHost(uri.host)) return 'DIRECT';
    if (_managedProxyDirective != null && _managedProxyDirective!.isNotEmpty) {
      return _managedRoutingMode == 'direct' ? 'DIRECT' : _managedProxyDirective!;
    }
    if (_capturedProxyDirective != null && _capturedProxyDirective!.isNotEmpty) return _capturedProxyDirective!;
    final live = HttpClient.findProxyFromEnvironment(uri).trim();
    return live.isNotEmpty ? live : 'DIRECT';
  }

  bool hasUsableSystemProxy(Uri uri) {
    if (isLocalOrPrivateHost(uri.host)) return false;
    final directive = resolveProxyDirective(uri).trim().toUpperCase();
    return directive.isNotEmpty && directive != 'DIRECT';
  }

  /// 国内主流网盘与已知国内 CDN 域名强制优先直连，避免 Happy Eyeballs 被海外系统代理抢跑导致限速卡顿
  static bool shouldPreferDirectFirst(Uri uri) =>
      SmartProxyPolicy.classifyUri(uri) == SmartProxyTier.directOnly;

  /// 兼容自定义响应类型（便于单测 mock）的自适应直连/代理选路、分级策略与 Happy Eyeballs 竞速
  Future<({T response, bool usedProxy})> openAdaptive<T>({
    required Uri uri,
    required Future<T> Function({required bool direct}) open,
    required int Function(T response) statusCodeOf,
    required void Function(T response) discardResponse,
    DateTime? now,
  }) async {
    final host = uri.host.toLowerCase();
    if (!hasUsableSystemProxy(uri)) { final res = await _openDirectWithRetry(open); return (response: res, usedProxy: false); }
    if (_managedProxyDirective != null && _managedRoutingMode == 'force_proxy' && !isLocalOrPrivateHost(host)) {
      try { return (response: await open(direct: false), usedProxy: true); } catch (_) { return (response: await _openDirectWithRetry(open), usedProxy: false); }
    }
    final tier = SmartProxyPolicy.classifyUri(uri);
    if (tier == SmartProxyTier.directOnly) {
      try { final directRes = await _openDirectWithRetry(open); rememberHostRoute(host, useProxy: false, now: now); return (response: directRes, usedProxy: false); }
      catch (_) { return (response: await open(direct: false), usedProxy: true); }
    }
    if (tier == SmartProxyTier.proxyPrefer) {
      try {
        final proxyRes = await open(direct: false);
        final code = statusCodeOf(proxyRes);
        if (code >= 200 && code < 400) {
          rememberHostRoute(host, useProxy: true, now: now);
          return (response: proxyRes, usedProxy: true);
        }
        if (SmartProxyPolicy.isBlockedStatusOrHtml(code)) {
          try {
            final directRes = await _openDirectWithRetry(open);
            final directCode = statusCodeOf(directRes);
            if (directCode >= 200 && directCode < 400) {
              discardResponse(proxyRes);
              return (response: directRes, usedProxy: false);
            }
            discardResponse(directRes);
          } catch (_) {}
        }
        return (response: proxyRes, usedProxy: true);
      } catch (_) {
        final directRes = await _openDirectWithRetry(open);
        return (response: directRes, usedProxy: false);
      }
    }

    final cachedUseProxy = getCachedUseProxy(host, now: now);
    if (cachedUseProxy != null) {
      try {
        final primary = cachedUseProxy ? await open(direct: false) : await _openDirectWithRetry(open);
        final code = statusCodeOf(primary);
        if (code >= 200 && code < 400) {
          return (response: primary, usedProxy: cachedUseProxy);
        }
        // 缓存路由返回 403/429/451/5xx 等拦截时立即尝试另一路，避免节点状态变化导致死锁
        if (SmartProxyPolicy.isBlockedStatusOrHtml(code)) {
          try {
            final alt = await open(direct: cachedUseProxy);
            final altCode = statusCodeOf(alt);
            if (altCode >= 200 && altCode < 400) {
              discardResponse(primary);
              rememberHostRoute(host, useProxy: !cachedUseProxy, now: now);
              return (response: alt, usedProxy: !cachedUseProxy);
            }
            discardResponse(alt);
          } catch (_) {}
        }
        return (response: primary, usedProxy: cachedUseProxy);
      } catch (_) {
        _hostRouteCache.remove(host);
        final fallback = await open(direct: cachedUseProxy);
        final fbCode = statusCodeOf(fallback);
        if (fbCode >= 200 && fbCode < 400) {
          rememberHostRoute(host, useProxy: !cachedUseProxy, now: now);
        }
        return (response: fallback, usedProxy: !cachedUseProxy);
      }
    }

    // 仅局域网/私有 IP 字面量强制直连；公网 IP 字面量仍参与双路竞速以兼顾海外慢节点加速
    if (SmartProxyPolicy.isIpLiteralHost(host) && SmartProxyPolicy.isLocalOrPrivateHost(host)) {
      return _openIpLiteralDirectFirst(host: host, open: open, statusCodeOf: statusCodeOf, discardResponse: discardResponse, now: now);
    }

    // 同域并发探测合并（Single-flight）：避免多个并发请求重复触发双路竞速
    final inFlight = _inFlightProbes[host];
    if (inFlight != null) {
      final wonWithProxy = await inFlight.catchError((_) => false);
      final res = wonWithProxy ? await open(direct: false) : await _openDirectWithRetry(open);
      return (response: res, usedProxy: wonWithProxy);
    }

    final probeCompleter = Completer<bool>();
    _inFlightProbes[host] = probeCompleter.future;
    try {
      final result = await _raceDirectAndProxy<T>(
        host: host,
        open: open,
        statusCodeOf: statusCodeOf,
        discardResponse: discardResponse,
        now: now,
      );
      if (!probeCompleter.isCompleted) {
        probeCompleter.complete(result.usedProxy);
      }
      return result;
    } catch (e) {
      if (!probeCompleter.isCompleted) {
        probeCompleter.complete(false);
      }
      rethrow;
    } finally {
      if (identical(_inFlightProbes[host], probeCompleter.future)) {
        _inFlightProbes.remove(host);
      }
    }
  }

  Future<({T response, bool usedProxy})> _openIpLiteralDirectFirst<T>({
    required String host,
    required Future<T> Function({required bool direct}) open,
    required int Function(T response) statusCodeOf,
    required void Function(T response) discardResponse,
    DateTime? now,
  }) async {
    try {
      final directRes = await _openDirectWithRetry(open);
      final code = statusCodeOf(directRes);
      if (!SmartProxyPolicy.isBlockedStatusOrHtml(code)) {
        rememberHostRoute(host, useProxy: false, now: now);
        return (response: directRes, usedProxy: false);
      }
      final proxyRes = await open(direct: false);
      if (statusCodeOf(proxyRes) >= 200 && statusCodeOf(proxyRes) < 400) {
        discardResponse(directRes);
        rememberHostRoute(host, useProxy: true, now: now);
        return (response: proxyRes, usedProxy: true);
      }
      discardResponse(proxyRes);
      return (response: directRes, usedProxy: false);
    } catch (_) {
      final proxyRes = await open(direct: false);
      if (statusCodeOf(proxyRes) >= 200 && statusCodeOf(proxyRes) < 400) {
        rememberHostRoute(host, useProxy: true, now: now);
      }
      return (response: proxyRes, usedProxy: true);
    }
  }

  Future<T> _openDirectWithRetry<T>(Future<T> Function({required bool direct}) open) async {
    try {
      return await open(direct: true);
    } on HttpException {
      return await open(direct: true);
    }
  }

  Future<({T response, bool usedProxy})> _raceDirectAndProxy<T>({
    required String host,
    required Future<T> Function({required bool direct}) open,
    required int Function(T response) statusCodeOf,
    required void Function(T response) discardResponse,
    DateTime? now,
  }) async {
    final completer = Completer<({T response, bool usedProxy})>();
    var finishedCount = 0;
    var proxyLaunched = false;
    ({T response, bool usedProxy})? fallbackNonOk;
    Object? lastError;
    StackTrace? lastStack;
    Timer? headStartTimer;

    void completeWinner(T res, bool usedProxy) {
      headStartTimer?.cancel();
      if (completer.isCompleted) {
        discardResponse(res);
        return;
      }
      if (fallbackNonOk != null) {
        discardResponse(fallbackNonOk!.response);
        fallbackNonOk = null;
      }
      rememberHostRoute(host, useProxy: usedProxy, now: now);
      completer.complete((response: res, usedProxy: usedProxy));
    }

    void onAttemptDone() {
      finishedCount++;
      final totalExpected = proxyLaunched ? 2 : 1;
      if (finishedCount < totalExpected || completer.isCompleted) return;
      if (fallbackNonOk != null) {
        completer.complete(fallbackNonOk!);
      } else if (lastError != null) {
        completer.completeError(lastError!, lastStack);
      }
    }

    void launch({required bool direct}) {
      unawaited(() async {
        try {
          final res = await open(direct: direct);
          final code = statusCodeOf(res);
          if (code >= 200 && code < 400) {
            completeWinner(res, !direct);
            return;
          }
          if (completer.isCompleted) {
            discardResponse(res);
            return;
          }
          // 403/5xx 不作为胜出者，留给另一路机会；直连非 2xx 优先于代理 403 兜底
          if (fallbackNonOk == null || direct) {
            if (fallbackNonOk != null) discardResponse(fallbackNonOk!.response);
            fallbackNonOk = (response: res, usedProxy: !direct);
          } else {
            discardResponse(res);
          }
          if (direct && !proxyLaunched) {
            headStartTimer?.cancel();
            proxyLaunched = true;
            launch(direct: false);
          }
        } catch (e, st) {
          lastError = e;
          lastStack = st;
          if (direct && !proxyLaunched && !completer.isCompleted) {
            headStartTimer?.cancel();
            proxyLaunched = true;
            launch(direct: false);
          }
        } finally {
          onAttemptDone();
        }
      }());
    }

    launch(direct: true);
    headStartTimer = Timer(directHeadStart, () {
      if (!completer.isCompleted && !proxyLaunched) {
        proxyLaunched = true;
        launch(direct: false);
      }
    });

    return completer.future;
  }

  static bool isLocalOrPrivateHost(String host) => SmartProxyPolicy.isLocalOrPrivateHost(host);

  static String? _firstNonEmpty(List<String?> values) {
    for (final v in values) {
      if (v != null && v.trim().isNotEmpty) return v.trim();
    }
    return null;
  }

  static String? _normalizeProxyDirective(String? raw) {
    if (raw == null) return null;
    var s = raw.trim();
    if (s.isEmpty) return null;
    if (s.toUpperCase().startsWith('PROXY ')) return s;
    if (s.contains('=')) {
      for (final part in s.split(';')) {
        final kv = part.split('=');
        if (kv.length == 2 && (kv[0].trim().toLowerCase() == 'https' || kv[0].trim().toLowerCase() == 'http')) {
          s = kv[1].trim();
          break;
        }
      }
    }
    final uri = Uri.tryParse(s.contains('://') ? s : 'http://$s');
    if (uri == null || uri.host.isEmpty || uri.port <= 0) return null;
    return 'PROXY ${uri.host}:${uri.port}';
  }

  static String? _parseWindowsRegistryOutput(String stdout) {
    final enableMatch = RegExp(r'ProxyEnable\s+REG_DWORD\s+0x([0-9a-fA-F]+)', caseSensitive: false).firstMatch(stdout);
    if (enableMatch == null || int.tryParse(enableMatch.group(1)!, radix: 16) != 1) {
      return null;
    }
    final m = RegExp(r'ProxyServer\s+REG_SZ\s+([^\r\n]+)', caseSensitive: false).firstMatch(stdout);
    return _normalizeProxyDirective(m?.group(1));
  }

  static Future<String?> _readWindowsRegistryProxyAsync() async {
    try {
      final res = await Process.run('reg', ['query', r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings']).timeout(const Duration(milliseconds: 500));
      return res.exitCode == 0 ? _parseWindowsRegistryOutput(res.stdout.toString()) : null;
    } catch (_) { return null; }
  }

  static String? _readWindowsRegistryProxy() {
    try {
      final res = Process.runSync('reg', ['query', r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings']);
      return res.exitCode == 0 ? _parseWindowsRegistryOutput(res.stdout.toString()) : null;
    } catch (_) { return null; }
  }
}
