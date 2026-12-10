import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';

/// 桌面端离线下载 HTTP 403 / TLS 指纹拦截时的系统 `curl` 回退助手
class DownloadCurlFallback {
  DownloadCurlFallback._();

  static bool get _isDesktop =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  static bool shouldFallback(DioException e) {
    final code = e.response?.statusCode;
    return code == 403 ||
        code == 406 ||
        code == 418 ||
        code == 503 ||
        e.type == DioExceptionType.connectionError ||
        e.error is HandshakeException ||
        '${e.error}'.contains('HandshakeException');
  }

  static String get _executable => Platform.isWindows ? 'curl.exe' : 'curl';

  static List<String> _buildArgs(
    String url,
    Map<String, String> headers, {
    int maxTimeSec = 25,
    bool noProxy = false,
    String? proxyUrl,
  }) {
    final args = <String>[
      '-sS',
      '-L',
      '-k',
      '--http1.1',
      if (noProxy) ...['--noproxy', '*'] else if (proxyUrl != null && proxyUrl.isNotEmpty) ...['--noproxy', '', '-x', proxyUrl],
      if (Platform.isWindows) '--ssl-no-revoke',
      '--fail',
      '--max-time',
      '$maxTimeSec',
    ];
    headers.forEach((k, v) {
      if (k.trim().isNotEmpty && v.trim().isNotEmpty) {
        args.addAll(['-H', '$k: $v']);
      }
    });
    args.add(url);
    return args;
  }

  /// 桌面端直连 `curl` 文本抓取（用于绕过 BoringSSL TLS 握手/IP-SNI 拦截或继承已快照系统代理）
  static Future<String?> runCurlText(
    String url, {
    Map<String, String> headers = const {},
    int maxTimeSec = 10,
    bool noProxy = false,
    String? proxyUrl,
  }) async {
    if (!_isDesktop) return null;
    try {
      final proc = await Process.run(
        _executable,
        _buildArgs(url, headers, maxTimeSec: maxTimeSec, noProxy: noProxy, proxyUrl: proxyUrl),
        stdoutEncoding: utf8,
      );
      if (proc.exitCode == 0 && proc.stdout is String && (proc.stdout as String).isNotEmpty) {
        return proc.stdout as String;
      }
    } catch (_) {}
    return null;
  }

  /// 拉取文本资源（如 `.m3u8` 索引），在 `Dio` 遭遇 403 时自动回退 `curl`
  static Future<String> fetchText(
    Dio dio,
    String url, {
    required Map<String, String> headers,
    required CancelToken cancelToken,
  }) async {
    try {
      final res = await dio.get<String>(
        url,
        cancelToken: cancelToken,
        options: Options(headers: headers, responseType: ResponseType.plain),
      );
      return res.data ?? '';
    } on DioException catch (e) {
      if (cancelToken.isCancelled || !_isDesktop || !shouldFallback(e)) rethrow;
      try {
        final proc = await Process.run(
          _executable,
          _buildArgs(url, headers),
          stdoutEncoding: utf8,
        );
        if (proc.exitCode == 0 && proc.stdout is String) {
          return proc.stdout as String;
        }
      } catch (_) {}
      rethrow;
    }
  }

  /// 拉取二进制资源（如 `.ts` 分片 / `enc.key` / `init.mp4`），在 `Dio` 遭遇 403 时自动回退 `curl`
  static Future<List<int>?> fetchBytes(
    Dio dio,
    String url, {
    required Map<String, String> headers,
    required CancelToken cancelToken,
    Duration sendTimeout = const Duration(seconds: 15),
    Duration receiveTimeout = const Duration(seconds: 30),
  }) async {
    try {
      final resp = await dio.get<List<int>>(
        url,
        cancelToken: cancelToken,
        options: Options(
          headers: headers,
          responseType: ResponseType.bytes,
          sendTimeout: sendTimeout,
          receiveTimeout: receiveTimeout,
        ),
      );
      return resp.data;
    } on DioException catch (e) {
      if (cancelToken.isCancelled || !_isDesktop || !shouldFallback(e)) rethrow;
      try {
        final proc = await Process.run(
          _executable,
          _buildArgs(url, headers),
          stdoutEncoding: null,
        );
        if (proc.exitCode == 0 && proc.stdout is List<int>) {
          return proc.stdout as List<int>;
        }
      } catch (_) {}
      rethrow;
    }
  }

  /// 通过系统 `curl` 流式下载二进制体（供 `DownloadContentExecutor` 403 时边下边播复用）
  static Future<Stream<List<int>>> openCurlStream(
    String url, {
    required Map<String, String> headers,
    required CancelToken cancelToken,
  }) async {
    if (!_isDesktop) {
      throw const HttpException('curl fallback is only available on desktop');
    }
    final proc = await Process.start(_executable, _buildArgs(url, headers, maxTimeSec: 120));
    cancelToken.whenCancel.then((_) {
      try { proc.kill(); } catch (_) {}
    });
    return proc.stdout;
  }
}
