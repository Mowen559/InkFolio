import 'dsl_capability_policy.dart';
import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'dsl_expression_and_extractors.dart';

class DslDetailedHttpResult {
  final int status;
  final String body;
  final String finalUrl;
  final Map<String, dynamic> headers;
  final Map<String, String> cookies;
  final String cookie;

  const DslDetailedHttpResult({
    required this.status,
    required this.body,
    required this.finalUrl,
    this.headers = const {},
    this.cookies = const {},
    this.cookie = '',
  });
}

/// 原生多域名并发对冲（Hedged Race）+ 5 分钟死源熔断记忆执行器
class DslHttpFailover {
  static int resolveTimeoutMs(Map<String, dynamic> step, int candidateCount) {
    final parsed = int.tryParse('${step['timeoutMs'] ?? ''}');
    if (parsed != null && parsed > 0) return parsed;
    return candidateCount > 1 ? 2800 : 8000;
  }

  static String describeFailure({
    int? status,
    Object? error,
    bool invalidJson = false,
  }) {
    if (error != null) {
      final msg = '$error'.toLowerCase();
      if (error is TimeoutException || msg.contains('timeout') || msg.contains('timed out')) {
        return '网络请求超时';
      }
      if (msg.contains('socketexception') || msg.contains('failed host lookup') || msg.contains('connection')) {
        return '网络连接异常或域名不可达';
      }
      return '$error'.replaceFirst(RegExp(r'^Exception:\s*'), '').trim();
    }
    if (status == 401 || status == 403) return 'HTTP $status 拒绝访问或触发风控';
    if (status != null && status >= 400) return 'HTTP $status 源站返回异常';
    if (invalidJson) return '响应非合法 JSON，可能被反爬页拦截';
    return '上游数据源请求失败';
  }
  static final Map<String, String> _healthyOriginMemory = {};
  static final Map<String, int> _deadOriginUntilMs = {};
  static const int _deadCooldownMs = 5 * 60 * 1000;

  static void resetMemoryForTest() {
    _healthyOriginMemory.clear();
    _deadOriginUntilMs.clear();
  }

  static String extractOrigin(String rawUrl) {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || uri.scheme.isEmpty || uri.host.isEmpty) return '';
    return '${uri.scheme}://${uri.authority}';
  }

  static bool looksLikeValidJsonBody(String body) {
    final text = body.trim();
    if (text.isEmpty || text.startsWith('<') || text.contains('暂不支持')) return false;
    try {
      jsonDecode(text);
      return true;
    } catch (_) {
      return false;
    }
  }

  static List<String> collectCandidateUrls(Map<String, dynamic> step) {
    final seen = <String>{};
    final out = <String>[];
    void addUrl(dynamic raw) {
      final encoded = DslExpressionAndExtractors.encodeSafeHttpUrl(raw?.toString() ?? '');
      if (encoded.isNotEmpty && seen.add(encoded)) out.add(encoded);
    }

    if (step['urls'] is List) {
      for (final u in step['urls'] as List) {
        addUrl(u);
      }
    }
    addUrl(step['url']);
    if (step['mirrors'] is List) {
      for (final m in step['mirrors'] as List) {
        addUrl(m);
      }
    }
    return out;
  }

  static List<String> _prioritizeHealthyOrigin(String poolKey, List<String> urls) {
    if (urls.length <= 1) return urls;
    final now = DateTime.now().millisecondsSinceEpoch;
    final preferred = _healthyOriginMemory[poolKey];
    final healthyHit = <String>[];
    final fresh = <String>[];
    final cooledDown = <String>[];
    for (final u in urls) {
      final origin = extractOrigin(u);
      final deadUntil = _deadOriginUntilMs[origin] ?? 0;
      if (preferred != null && preferred.isNotEmpty && origin == preferred && deadUntil <= now) {
        healthyHit.add(u);
      } else if (deadUntil > now) {
        cooledDown.add(u);
      } else {
        fresh.add(u);
      }
    }
    return [...healthyHit, ...fresh, ...cooledDown];
  }

  static Map<String, String> parseResponseCookies(Headers headers) {
    final jar = <String, String>{};
    for (final line in (headers['set-cookie'] ?? const <String>[])) {
      final first = line.split(';').first.trim();
      final eq = first.indexOf('=');
      if (eq <= 0) continue;
      final k = first.substring(0, eq).trim();
      final v = first.substring(eq + 1).trim();
      if (k.isNotEmpty) jar[k] = v;
    }
    return jar;
  }

  static Future<DslDetailedHttpResult> _requestSingleDetailed({
    required Dio dio,
    required Map<String, dynamic> step,
    required String targetUrl,
    required int timeoutMs,
    CancelToken? cancelToken,
    Future<({int status, String body, String finalUrl})> Function(Map<String, dynamic> req)? customHttpAdapter,
  }) async {
    await DslCapabilityPolicy.require('network', targetUrl);
    if (customHttpAdapter != null) {
      final simple = await customHttpAdapter({...step, 'url': targetUrl});
      return DslDetailedHttpResult(status: simple.status, body: simple.body, finalUrl: simple.finalUrl);
    }
    final resp = await dio
        .request<String>(
          targetUrl,
          data: step['body'],
          cancelToken: cancelToken,
          options: Options(
            followRedirects: false,
            method: step['method']?.toString() ?? 'GET',
            headers: step['headers'] is Map ? Map<String, dynamic>.from(step['headers']) : null,
            responseType: ResponseType.plain,
            sendTimeout: Duration(milliseconds: timeoutMs),
            receiveTimeout: Duration(milliseconds: timeoutMs),
            validateStatus: (_) => true,
          ),
        )
        .timeout(Duration(milliseconds: timeoutMs + 450));
    final jar = parseResponseCookies(resp.headers);
    final headerMap = <String, dynamic>{
      for (final entry in resp.headers.map.entries)
        entry.key.toLowerCase(): entry.value.length == 1 ? entry.value.first : entry.value,
    };
    return DslDetailedHttpResult(
      status: resp.statusCode ?? 200,
      body: resp.data ?? '',
      finalUrl: resp.realUri.toString(),
      headers: headerMap,
      cookies: jar,
      cookie: jar.entries.map((e) => '${e.key}=${e.value}').join('; '),
    );
  }

  static Future<DslDetailedHttpResult> executeDetailed({
    required Dio dio,
    required Map<String, dynamic> step,
    required String appId,
    CancelToken? cancelToken,
    Future<({int status, String body, String finalUrl})> Function(Map<String, dynamic> req)? customHttpAdapter,
  }) async {
    final rawCandidates = collectCandidateUrls(step);
    if (rawCandidates.isEmpty) return const DslDetailedHttpResult(status: 400, body: '', finalUrl: '');
    final poolKey = '$appId::${step['poolKey'] ?? rawCandidates.map(extractOrigin).join('|')}';
    final candidates = _prioritizeHealthyOrigin(poolKey, rawCandidates);
    final expectJson = step['expectJson'] == true;
    final timeoutMs = resolveTimeoutMs(step, candidates.length);
    DslDetailedHttpResult? lastRes;
    Object? lastErr;
    for (final targetUrl in candidates) {
      if (cancelToken?.isCancelled == true) {
        throw DioException.requestCancelled(requestOptions: RequestOptions(), reason: 'cancelled');
      }
      try {
        final res = await _requestSingleDetailed(
          dio: dio,
          step: step,
          targetUrl: targetUrl,
          timeoutMs: timeoutMs,
          cancelToken: cancelToken,
          customHttpAdapter: customHttpAdapter,
        );
        lastRes = res;
        if (res.status >= 200 && res.status < 400 && (!expectJson || looksLikeValidJsonBody(res.body))) {
          return res;
        }
      } catch (e) {
        if (cancelToken?.isCancelled == true) rethrow;
        lastErr = e;
      }
    }
    if (lastRes != null) return lastRes;
    if (lastErr != null) throw lastErr;
    return DslDetailedHttpResult(status: 502, body: '', finalUrl: candidates.first);
  }

  static Future<({int status, String body, String finalUrl})> _requestSingleUrl({
    required Dio dio,
    required Map<String, dynamic> step,
    required String targetUrl,
    required int timeoutMs,
    CancelToken? cancelToken,
    Future<({int status, String body, String finalUrl})> Function(Map<String, dynamic> req)? customHttpAdapter,
  }) async {
    if (customHttpAdapter != null) {
      return customHttpAdapter({...step, 'url': targetUrl});
    }
    final resp = await dio
        .request<String>(
          targetUrl,
          data: step['body'],
          cancelToken: cancelToken,
          options: Options(
            method: step['method']?.toString() ?? 'GET',
            headers: step['headers'] is Map ? Map<String, dynamic>.from(step['headers']) : null,
            responseType: ResponseType.plain,
            sendTimeout: Duration(milliseconds: timeoutMs),
            receiveTimeout: Duration(milliseconds: timeoutMs),
            validateStatus: (_) => true,
          ),
        )
        .timeout(Duration(milliseconds: timeoutMs + 450));
    return (
      status: resp.statusCode ?? 200,
      body: resp.data ?? '',
      finalUrl: resp.realUri.toString(),
    );
  }

  static Future<({int status, String body, String finalUrl})> execute({
    required Dio dio,
    required Map<String, dynamic> step,
    required String appId,
    CancelToken? cancelToken,
    Future<({int status, String body, String finalUrl})> Function(Map<String, dynamic> req)? customHttpAdapter,
    void Function(String diagnostic)? onDiagnostic,
  }) async {
    final rawCandidates = collectCandidateUrls(step);
    if (rawCandidates.isEmpty) return (status: 400, body: '', finalUrl: '');

    final poolKey = '$appId::${step['poolKey'] ?? rawCandidates.map(extractOrigin).join('|')}';
    final candidates = _prioritizeHealthyOrigin(poolKey, rawCandidates);
    final expectJson = step['expectJson'] == true;
    final timeoutMs = resolveTimeoutMs(step, candidates.length);
    final now = DateTime.now().millisecondsSinceEpoch;
    int? diagStatus;
    Object? diagError;
    var diagInvalidJson = false;

    bool isValidResponse(({int status, String body, String finalUrl}) r) =>
        r.status >= 200 && r.status < 400 && (!expectJson || looksLikeValidJsonBody(r.body));

    // 双镜像并发对冲（Hedged Request）：主镜像 650ms 未响应时立即并发唤醒备镜像，先胜者立即返回并取消慢者
    if (candidates.length >= 2 && customHttpAdapter == null) {
      final t0 = CancelToken();
      final t1 = CancelToken();
      cancelToken?.whenCancel.then((_) {
        if (!t0.isCancelled) t0.cancel();
        if (!t1.isCancelled) t1.cancel();
      });

      final completer = Completer<({int status, String body, String finalUrl})?>();
      var finished = 0;

      void launchIdx(int i) async {
        final url = candidates[i];
        final origin = extractOrigin(url);
        final isDeadCooled = (_deadOriginUntilMs[origin] ?? 0) > now;
        final effTimeout = isDeadCooled ? 1300 : timeoutMs;
        try {
          final res = await _requestSingleUrl(
            dio: dio,
            step: step,
            targetUrl: url,
            timeoutMs: effTimeout,
            cancelToken: i == 0 ? t0 : t1,
          );
          if (isValidResponse(res)) {
            if (origin.isNotEmpty) {
              _deadOriginUntilMs.remove(origin);
              _healthyOriginMemory[poolKey] = origin;
            }
            if (!completer.isCompleted) {
              completer.complete(res);
              if (i == 0 && !t1.isCancelled) t1.cancel();
              if (i == 1 && !t0.isCancelled) t0.cancel();
            }
            return;
          }
          diagStatus = res.status;
          diagInvalidJson = expectJson && res.status >= 200 && res.status < 400 && !looksLikeValidJsonBody(res.body);
          if (origin.isNotEmpty) _deadOriginUntilMs[origin] = DateTime.now().millisecondsSinceEpoch + _deadCooldownMs;
        } catch (e) {
          diagError ??= e;
          if (cancelToken?.isCancelled != true && origin.isNotEmpty) {
            _deadOriginUntilMs[origin] = DateTime.now().millisecondsSinceEpoch + _deadCooldownMs;
          }
        } finally {
          finished++;
          if (finished >= 2 && !completer.isCompleted) completer.complete(null);
        }
      }

      launchIdx(0);
      final hedgeTimer = Timer(const Duration(milliseconds: 650), () {
        if (!completer.isCompleted && cancelToken?.isCancelled != true) launchIdx(1);
      });
      final hedgedWinner = await completer.future;
      hedgeTimer.cancel();
      if (hedgedWinner != null) return hedgedWinner;
      if (candidates.length == 2) {
        if (cancelToken?.isCancelled == true) {
          throw DioException.requestCancelled(requestOptions: RequestOptions(), reason: 'cancelled');
        }
        onDiagnostic?.call(describeFailure(status: diagStatus ?? (diagError == null ? 502 : null), error: diagError, invalidJson: diagInvalidJson));
        return (status: 502, body: '', finalUrl: candidates.first);
      }
    }

    ({int status, String body, String finalUrl})? lastRes;
    Object? lastErr;
    final startIdx = (candidates.length >= 2 && customHttpAdapter == null) ? 2 : 0;

    for (var i = startIdx; i < candidates.length; i++) {
      final targetUrl = candidates[i];
      if (cancelToken?.isCancelled == true) {
        throw DioException.requestCancelled(requestOptions: RequestOptions(), reason: 'cancelled');
      }
      final origin = extractOrigin(targetUrl);
      final isDeadCooled = (_deadOriginUntilMs[origin] ?? 0) > now && candidates.length > 1;
      try {
        final res = await _requestSingleUrl(
          dio: dio,
          step: step,
          targetUrl: targetUrl,
          timeoutMs: isDeadCooled ? 1300 : timeoutMs,
          cancelToken: cancelToken,
          customHttpAdapter: customHttpAdapter,
        );
        lastRes = res;
        if (isValidResponse(res)) {
          if (origin.isNotEmpty) {
            _deadOriginUntilMs.remove(origin);
            _healthyOriginMemory[poolKey] = origin;
          }
          return res;
        }
        diagStatus = res.status;
        diagInvalidJson = expectJson && res.status >= 200 && res.status < 400 && !looksLikeValidJsonBody(res.body);
        if (origin.isNotEmpty) _deadOriginUntilMs[origin] = DateTime.now().millisecondsSinceEpoch + _deadCooldownMs;
      } catch (e) {
        if (cancelToken?.isCancelled == true) rethrow;
        if (origin.isNotEmpty) _deadOriginUntilMs[origin] = DateTime.now().millisecondsSinceEpoch + _deadCooldownMs;
        lastErr = e;
        diagError ??= e;
      }
    }

    if (lastRes != null) {
      if (!isValidResponse(lastRes)) {
        onDiagnostic?.call(describeFailure(status: lastRes.status, error: diagError, invalidJson: diagInvalidJson));
      }
      return lastRes;
    }
    if (lastErr != null) {
      onDiagnostic?.call(describeFailure(error: lastErr));
      throw lastErr;
    }
    onDiagnostic?.call(describeFailure(status: diagStatus ?? 502, error: diagError, invalidJson: diagInvalidJson));
    return (status: 502, body: '', finalUrl: candidates.first);
  }
}
