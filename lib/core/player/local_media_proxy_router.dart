import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../toolkits/netdisk_account_store.dart';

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

  String? _capturedProxyDirective;
  bool _capturedFromEnv = false;
  final Map<String, _CachedRoute> _hostRouteCache = {};

  LocalMediaProxyRouter({
    this.directHeadStart = const Duration(milliseconds: 250),
    this.routeCacheTtl = const Duration(minutes: 10),
  });

  /// 在清空进程环境变量（NO_PROXY=*）之前捕获真实系统代理，供本地流媒体代理按需复用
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
      _capturedProxyDirective = parsed;
      _capturedFromEnv = true;
      return;
    }
    if (_capturedFromEnv) return;
    if (!kIsWeb && Platform.isWindows) {
      final regProxy = _readWindowsRegistryProxy();
      if (regProxy != null) _capturedProxyDirective = regProxy;
    }
  }

  /// 供单测注入模拟代理指令（例如 `PROXY 127.0.0.1:7897` 或 `null`）
  @visibleForTesting
  void setCapturedProxyForTesting(String? directive) {
    _capturedProxyDirective = directive;
    _capturedFromEnv = directive != null;
  }

  void clearCache() => _hostRouteCache.clear();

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

  /// 为 `_proxyClient.findProxy` 提供已快照的系统代理指令（绕过 libmpv 的 NO_PROXY=* 清理）
  String resolveProxyDirective(Uri uri) {
    if (isLocalOrPrivateHost(uri.host)) return 'DIRECT';
    if (_capturedProxyDirective != null && _capturedProxyDirective!.isNotEmpty) {
      return _capturedProxyDirective!;
    }
    final live = HttpClient.findProxyFromEnvironment(uri).trim();
    return live.isNotEmpty ? live : 'DIRECT';
  }

  bool hasUsableSystemProxy(Uri uri) {
    if (isLocalOrPrivateHost(uri.host)) return false;
    final directive = resolveProxyDirective(uri).trim().toUpperCase();
    return directive.isNotEmpty && directive != 'DIRECT';
  }

  /// 国内主流网盘媒体 CDN 强制优先直连，避免 Happy Eyeballs 被海外系统代理抢跑导致限速卡顿
  static bool shouldPreferDirectFirst(Uri uri) {
    final host = uri.host.trim().toLowerCase();
    if (host.isEmpty) return false;
    return NetdiskAccountStore.matchProviderByHost(host, includeStreamDomains: true) != null;
  }

  /// 兼容自定义响应类型（便于单测 mock）的自适应直连/代理选路与 Happy Eyeballs 竞速
  Future<({T response, bool usedProxy})> openAdaptive<T>({
    required Uri uri,
    required Future<T> Function({required bool direct}) open,
    required int Function(T response) statusCodeOf,
    required void Function(T response) discardResponse,
    DateTime? now,
  }) async {
    final host = uri.host.toLowerCase();
    if (!hasUsableSystemProxy(uri)) {
      final res = await _openDirectWithRetry(open);
      return (response: res, usedProxy: false);
    }
    if (shouldPreferDirectFirst(uri)) {
      try {
        final directRes = await _openDirectWithRetry(open);
        rememberHostRoute(host, useProxy: false, now: now);
        return (response: directRes, usedProxy: false);
      } catch (_) {
        final proxyRes = await open(direct: false);
        return (response: proxyRes, usedProxy: true);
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
        // 缓存路由返回 403/5xx 时立即尝试另一路，避免节点状态变化导致死锁
        if (code == 403 || code >= 500) {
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

    return _raceDirectAndProxy<T>(
      host: host,
      open: open,
      statusCodeOf: statusCodeOf,
      discardResponse: discardResponse,
      now: now,
    );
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

  static bool isLocalOrPrivateHost(String host) {
    final h = host.trim().toLowerCase();
    if (h.isEmpty || h == 'localhost' || h == '127.0.0.1' || h == '::1') return true;
    if (h.startsWith('10.') || h.startsWith('192.168.')) return true;
    final m = RegExp(r'^172\.(\d+)\.').firstMatch(h);
    if (m != null) {
      final second = int.tryParse(m.group(1)!) ?? 0;
      if (second >= 16 && second <= 31) return true;
    }
    return false;
  }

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

  static String? _readWindowsRegistryProxy() {
    try {
      final enableRes = Process.runSync(
        'reg',
        ['query', r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings', '/v', 'ProxyEnable'],
      );
      if (enableRes.exitCode != 0 || !enableRes.stdout.toString().contains('0x1')) return null;
      final serverRes = Process.runSync(
        'reg',
        ['query', r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings', '/v', 'ProxyServer'],
      );
      if (serverRes.exitCode != 0) return null;
      final m = RegExp(r'ProxyServer\s+REG_SZ\s+([^\r\n]+)', caseSensitive: false).firstMatch(serverRes.stdout.toString());
      return _normalizeProxyDirective(m?.group(1));
    } catch (_) {
      return null;
    }
  }
}
