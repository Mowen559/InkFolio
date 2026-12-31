import 'dart:async';
import 'dart:io';
import 'tls_trust_policy.dart';

/// 沙箱同步文件下载器（Isolate 主线程流式写盘 + 桌面端 curl 同步兜底）
class HttpFileDownloader {
  HttpFileDownloader._();

  static const String defaultUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

  /// 异步流式下载至临时 `.part` 文件并在成功后原子重命名到 [targetPath]
  static Future<bool> downloadToFile({
    required String url,
    required String targetPath,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final target = File(targetPath);
    final partFile = File('$targetPath.part.${DateTime.now().microsecondsSinceEpoch}');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..badCertificateCallback = (_, String host, __) =>
          TlsTrustPolicy.shouldAllowInsecureHost(host, allowThirdPartyRuleHost: true);
    try {
      final uri = Uri.tryParse(url);
      if (uri == null || !['http', 'https'].contains(uri.scheme.toLowerCase())) {
        return false;
      }
      await target.parent.create(recursive: true);
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 12));
      req.followRedirects = true;
      req.maxRedirects = 8;
      var hasUa = false;
      headers?.forEach((k, v) {
        if (k.toLowerCase() == 'user-agent') hasUa = true;
        req.headers.set(k, v);
      });
      if (!hasUa) req.headers.set(HttpHeaders.userAgentHeader, defaultUa);

      final res = await req.close().timeout(timeout);
      if (res.statusCode < 200 || res.statusCode >= 400) {
        await res.drain<void>().catchError((_) {});
        return false;
      }

      final sink = partFile.openWrite();
      try {
        await res.pipe(sink).timeout(timeout);
      } catch (_) {
        try { await sink.close(); } catch (_) {}
        rethrow;
      }
      if (!partFile.existsSync() || partFile.lengthSync() == 0) {
        _safeDelete(partFile);
        return false;
      }
      _atomicReplace(partFile, target);
      return true;
    } catch (_) {
      _safeDelete(partFile);
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// 非移动端无 RPC 通道时的同步 curl 下载回退（阻塞直到落盘完成）
  static bool downloadSyncViaCurl({
    required String url,
    required File target,
    Map<String, String>? headers,
    int maxSeconds = 25,
  }) {
    if (Platform.isAndroid || Platform.isIOS) return false;
    final partFile = File('${target.path}.part.${DateTime.now().microsecondsSinceEpoch}');
    try {
      target.parent.createSync(recursive: true);
      final args = <String>[
        '--noproxy', '*', '-sSLf', '--max-time', '$maxSeconds', '--connect-timeout', '10',
      ];
      if (Platform.isWindows) args.add('--ssl-no-revoke');
      var hasUa = false;
      headers?.forEach((k, v) {
        if (k.toLowerCase() == 'user-agent') hasUa = true;
        args.addAll(['-H', '$k: $v']);
      });
      if (!hasUa) args.addAll(['-H', 'User-Agent: $defaultUa']);
      args.addAll(['-o', partFile.path, url]);
      final exe = Platform.isWindows ? 'curl.exe' : 'curl';
      final res = Process.runSync(exe, args, runInShell: false);
      if (res.exitCode == 0 && partFile.existsSync() && partFile.lengthSync() > 0) {
        _atomicReplace(partFile, target);
        return true;
      }
    } catch (_) {}
    _safeDelete(partFile);
    return false;
  }

  static void _atomicReplace(File partFile, File target) {
    if (target.existsSync()) {
      try { target.deleteSync(); } catch (_) {}
    }
    partFile.renameSync(target.path);
  }

  static void _safeDelete(File file) {
    try {
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
  }
}
