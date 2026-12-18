import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

/// 规则镜像多路对冲竞速抓取器（首路短延迟后并发探测备用 CDN，先命中合法 JSON 即胜出并取消慢请求）
class MarketMirrorFetcher {
  MarketMirrorFetcher._();

  static const Duration defaultHedgeDelay = Duration(milliseconds: 350);
  static const int maxConcurrentMirrors = 3;

  static Future<dynamic> fetchJsonWithHedge(
    Dio dio,
    List<String> urls, {
    Duration hedgeDelay = defaultHedgeDelay,
    void Function(int statusCode)? onStatus,
  }) async {
    if (urls.isEmpty) return null;
    final ts = DateTime.now().millisecondsSinceEpoch;
    if (urls.length == 1) {
      return _trySingle(dio, _withCacheBust(urls.first, ts), null,
          onStatus: onStatus);
    }

    final completer = Completer<dynamic>();
    final tokens = <CancelToken>[];
    var nextIdx = 0;
    var active = 0;
    var done = false;
    Timer? hedgeTimer;

    void finish(dynamic result) {
      if (done) return;
      done = true;
      hedgeTimer?.cancel();
      for (final t in tokens) {
        if (!t.isCancelled) t.cancel('hedged_winner_selected');
      }
      if (!completer.isCompleted) completer.complete(result);
    }

    void launchNext() {
      if (done || nextIdx >= urls.length) return;
      final base = urls[nextIdx++];
      final token = CancelToken();
      tokens.add(token);
      active++;
      _trySingle(dio, _withCacheBust(base, ts), token, onStatus: onStatus)
          .then((parsed) {
        active--;
        if (done) return;
        if (parsed != null) {
          finish(parsed);
        } else if (nextIdx < urls.length) {
          launchNext();
        } else if (active == 0) {
          finish(null);
        }
      });
    }

    launchNext();
    hedgeTimer = Timer(hedgeDelay, () {
      while (!done && nextIdx < urls.length && active < maxConcurrentMirrors) {
        launchNext();
      }
    });

    return completer.future;
  }

  /// Prefer the repository origin while preparing mirror fallbacks concurrently.
  static Future<dynamic> fetchJsonWithPreferredSource(
    Dio dio,
    List<String> urls, {
    Duration hedgeDelay = defaultHedgeDelay,
    Duration preferredTimeout = const Duration(seconds: 3),
    void Function(int statusCode)? onStatus,
  }) =>
      _PreferredSourceFetchPlan(
        dio: dio,
        urls: urls,
        hedgeDelay: hedgeDelay,
        preferredTimeout: preferredTimeout,
        onStatus: onStatus,
      ).run();

  static String _withCacheBust(String base, int ts) {
    final sep = base.contains('?') ? '&' : '?';
    return '$base${sep}_t=$ts';
  }

  static Future<dynamic> _trySingle(
    Dio dio,
    String url,
    CancelToken? token, {
    void Function(int statusCode)? onStatus,
  }) async {
    try {
      final resp = await dio.get<dynamic>(
        url,
        options: Options(responseType: ResponseType.plain),
        cancelToken: token,
      );
      if (resp.statusCode != null &&
          resp.statusCode! >= 200 &&
          resp.statusCode! < 300 &&
          resp.data != null) {
        if (resp.data is Map || resp.data is List) return resp.data;
        return jsonDecode('${resp.data}');
      }
    } catch (e) {
      if (e is DioException) {
        if (e.type == DioExceptionType.cancel) return null;
        final code = e.response?.statusCode;
        if (code != null) onStatus?.call(code);
      }
      debugPrint('[MarketMirrorFetcher] 镜像节点请求失败 ($url): $e');
    }
    return null;
  }
}

class _PreferredSourceFetchPlan {
  _PreferredSourceFetchPlan({
    required this.dio,
    required this.urls,
    required this.hedgeDelay,
    required this.preferredTimeout,
    required this.onStatus,
  });

  final Dio dio;
  final List<String> urls;
  final Duration hedgeDelay;
  final Duration preferredTimeout;
  final void Function(int statusCode)? onStatus;
  final _completer = Completer<dynamic>();
  final _tokens = <CancelToken>[];
  final _timestamp = DateTime.now().millisecondsSinceEpoch;
  int _nextIndex = 1;
  int _active = 0;
  bool _preferredDone = false;
  bool _finished = false;
  dynamic _fallbackResult;
  Timer? _hedgeTimer;
  Timer? _preferredTimer;

  Future<dynamic> run() {
    if (urls.isEmpty) return Future<dynamic>.value(null);
    final preferredToken = CancelToken();
    _tokens.add(preferredToken);
    _launch(urls.first, preferredToken, isPreferred: true);
    _preferredTimer =
        Timer(preferredTimeout, () => _expirePreferred(preferredToken));
    _hedgeTimer = Timer(hedgeDelay, _launchFallbacks);
    return _completer.future;
  }

  void _launch(String url, CancelToken token, {bool isPreferred = false}) {
    _active++;
    MarketMirrorFetcher._trySingle(
      dio,
      MarketMirrorFetcher._withCacheBust(url, _timestamp),
      token,
      onStatus: onStatus,
    ).then((parsed) => _handleResponse(parsed, isPreferred));
  }

  void _handleResponse(dynamic parsed, bool isPreferred) {
    if (_finished) return;
    _active--;
    if (isPreferred) {
      _preferredDone = true;
      _preferredTimer?.cancel();
      if (parsed != null) return _finish(parsed);
      if (_fallbackResult != null) return _finish(_fallbackResult);
    } else if (parsed != null) {
      if (_preferredDone) return _finish(parsed);
      _fallbackResult ??= parsed;
      return;
    }
    _launchFallbacks();
    _finishWhenExhausted();
  }

  void _launchFallbacks() {
    while (!_finished &&
        _active < MarketMirrorFetcher.maxConcurrentMirrors &&
        _nextIndex < urls.length) {
      final token = CancelToken();
      _tokens.add(token);
      _launch(urls[_nextIndex++], token);
    }
  }

  void _expirePreferred(CancelToken token) {
    if (_finished || _preferredDone) return;
    _preferredDone = true;
    if (!token.isCancelled) token.cancel('preferred_source_timeout');
    if (_fallbackResult != null) {
      _finish(_fallbackResult);
    } else {
      _launchFallbacks();
    }
  }

  void _finishWhenExhausted() {
    if (_preferredDone && _active == 0 && _nextIndex >= urls.length) {
      _finish(_fallbackResult);
    }
  }

  void _finish(dynamic result) {
    if (_finished) return;
    _finished = true;
    _hedgeTimer?.cancel();
    _preferredTimer?.cancel();
    for (final token in _tokens) {
      if (!token.isCancelled) token.cancel('preferred_source_selected');
    }
    if (!_completer.isCompleted) _completer.complete(result);
  }
}
