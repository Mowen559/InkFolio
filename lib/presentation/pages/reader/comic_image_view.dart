import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../../../core/network/tls_trust_policy.dart';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../../core/engine/hiker_isolate_runner.dart';
import '../../../core/util/app_log_sink.dart';
import '../../../domain/models/rule.dart';
import '../../components/hiker_image.dart';
import 'comic_network_image_view.dart';
import 'comic_image_decryptor.dart';

/// 漫画页面图片解密与防盗链渲染组件
///
/// 支持 `url@Referer=...`、`url@headers={...}`、`hiker://files/...`、`data:image/...`
/// 以及 `url@js=...`（先下载密文图字节，再在沙箱中执行规则图片解密脚本并渲染明文图片）。
class ComicImageView extends StatelessWidget {
  final String imageUrl;
  final BoxFit fit;
  final HikerRule? rule;
  final String? fallbackReferer;

  const ComicImageView({
    super.key,
    required this.imageUrl,
    this.fit = BoxFit.fitWidth,
    this.rule,
    this.fallbackReferer,
  });

  /// 解密单张带 `@js=` / `@image=` 脚本后缀的图片，供阅读器与离线下载共同复用
  static Future<Uint8List?> fetchAndDecryptBytes({
    required String rawImageUrl,
    HikerRule? rule,
    String? fallbackReferer,
    Map<String, String>? extraHeaders,
  }) async {
    final cacheKey = (extraHeaders == null || extraHeaders.isEmpty)
        ? rawImageUrl.trim()
        : null;
    if (cacheKey != null) {
      final cached = _DecryptedComicImageState.readCache(cacheKey);
      if (cached != null) return cached;
    }
    final jsSpec = ComicImageDecryptor.splitImageAndJs(rawImageUrl.trim());
    final bytes = jsSpec == null
        ? await _DecryptedComicImageState.fetchPlainOrFallbackBytes(
            rawImageUrl.trim(),
            fallbackReferer: fallbackReferer,
            extraHeaders: extraHeaders,
          )
        : await _DecryptedComicImageState.fetchAndDecrypt(
            sourceUrl: jsSpec.sourceUrl,
            jsCode: jsSpec.jsCode,
            rule: rule,
            fallbackReferer: fallbackReferer,
            extraHeaders: extraHeaders,
          );
    if (cacheKey != null && bytes != null && bytes.isNotEmpty) {
      _DecryptedComicImageState.writeCache(cacheKey, bytes);
    }
    return bytes;
  }

  static Widget buildDarkPlaceholder(BoxFit fit) => Container(
        height: fit == BoxFit.contain || fit == BoxFit.fitWidth ? 300 : null,
        color: fit == BoxFit.contain || fit == BoxFit.fitWidth
            ? Colors.grey.shade900
            : null,
        child: const Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
                strokeWidth: 2, color: Colors.white24),
          ),
        ),
      );

  static Widget buildDarkErrorBox(BoxFit fit) => Container(
        height: fit == BoxFit.contain || fit == BoxFit.fitWidth ? 200 : null,
        color: fit == BoxFit.contain || fit == BoxFit.fitWidth
            ? Colors.grey.shade900
            : null,
        alignment: Alignment.center,
        child: const Text('图片加载失败', style: TextStyle(color: Colors.white38)),
      );

  @override
  Widget build(BuildContext context) {
    final trimmed = imageUrl.trim();
    if (trimmed.startsWith('file://') ||
        trimmed.startsWith('/') ||
        RegExp(r'^[a-zA-Z]:[/\\]').hasMatch(trimmed)) {
      var localPath = trimmed;
      if (localPath.startsWith('file://')) {
        try {
          localPath =
              Uri.parse(localPath).toFilePath(windows: Platform.isWindows);
        } catch (_) {
          localPath = localPath.replaceFirst(RegExp(r'^file://+'), '');
        }
      }
      return Image.file(
        File(localPath),
        width: double.infinity,
        fit: fit,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => buildDarkErrorBox(fit),
      );
    }

    final jsSpec = ComicImageDecryptor.splitImageAndJs(trimmed);
    if (jsSpec != null) {
      return _DecryptedComicImage(
        rawSpec: trimmed,
        sourceUrl: jsSpec.sourceUrl,
        jsCode: jsSpec.jsCode,
        fit: fit,
        rule: rule,
        fallbackReferer: fallbackReferer,
      );
    }

    final parsed = HikerImageUrl.parse(
      trimmed,
      fallbackReferer: fallbackReferer,
    );
    if (parsed.url.startsWith('http://') || parsed.url.startsWith('https://')) {
      return ComicNetworkImageView(
        imageUrl: trimmed,
        fit: fit,
        fallbackReferer: fallbackReferer,
      );
    }
    return HikerImage(
      imageUrl: trimmed,
      fit: fit,
      width: double.infinity,
      fallbackReferer: fallbackReferer,
      placeholder: buildDarkPlaceholder(fit),
      errorWidget: buildDarkErrorBox(fit),
    );
  }
}

class _DecryptedComicImage extends StatefulWidget {
  final String rawSpec;
  final String sourceUrl;
  final String jsCode;
  final BoxFit fit;
  final HikerRule? rule;
  final String? fallbackReferer;

  const _DecryptedComicImage({
    required this.rawSpec,
    required this.sourceUrl,
    required this.jsCode,
    required this.fit,
    this.rule,
    this.fallbackReferer,
  });

  @override
  State<_DecryptedComicImage> createState() => _DecryptedComicImageState();
}

class _DecryptedComicImageState extends State<_DecryptedComicImage> {
  static final Map<String, Uint8List> _decryptedCache = {};
  static final _inFlight = <String, Future<Uint8List?>>{};
  static const int _maxCacheEntries = 120;
  static const int _maxConcurrentDecrypts = 4;
  static const int _maxHeaderAttempts = 5;
  static const Duration _loadTimeout = Duration(seconds: 45);
  static int _activeDecrypts = 0;
  static final List<Completer<void>> _decryptWaiters = [];

  static Uint8List? readCache(String key) {
    final hit = _decryptedCache.remove(key);
    if (hit != null) _decryptedCache[key] = hit;
    return hit;
  }

  static void writeCache(String key, Uint8List bytes) {
    _decryptedCache[key] = bytes;
    while (_decryptedCache.length > _maxCacheEntries) {
      _decryptedCache.remove(_decryptedCache.keys.first);
    }
  }

  Uint8List? _bytes;
  bool _failed = false;
  int _loadGen = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _DecryptedComicImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rawSpec != widget.rawSpec) {
      _bytes = null;
      _failed = false;
      _load();
    }
  }

  @override
  void dispose() {
    _loadGen++;
    super.dispose();
  }

  Future<void> _load() async {
    final gen = ++_loadGen;
    final cached = _decryptedCache.remove(widget.rawSpec);
    if (cached != null) {
      _decryptedCache[widget.rawSpec] = cached;
      if (mounted && gen == _loadGen) setState(() => _bytes = cached);
      return;
    }

    final future = _inFlight.putIfAbsent(
      widget.rawSpec,
      () => fetchAndDecrypt(
        sourceUrl: widget.sourceUrl,
        jsCode: widget.jsCode,
        rule: widget.rule,
        fallbackReferer: widget.fallbackReferer,
      ).whenComplete(() { _inFlight.remove(widget.rawSpec); }),
    );

    Uint8List? bytes;
    try {
      bytes = await future.timeout(_loadTimeout);
    } catch (error) {
      debugPrint('[ComicImageView] 解密图片加载失败或超时: $error');
      if (mounted && gen == _loadGen) setState(() => _failed = true);
      return;
    }
    if (!mounted || gen != _loadGen) return;
    if (bytes != null && bytes.isNotEmpty) {
      _decryptedCache[widget.rawSpec] = bytes;
      while (_decryptedCache.length > _maxCacheEntries) {
        _decryptedCache.remove(_decryptedCache.keys.first);
      }
      setState(() => _bytes = bytes);
    } else {
      setState(() => _failed = true);
    }
  }

  static Future<T> _runDecryptWithLimit<T>(Future<T> Function() fn) async {
    if (_activeDecrypts >= _maxConcurrentDecrypts) {
      final waiter = Completer<void>();
      _decryptWaiters.add(waiter);
      await waiter.future;
    }
    _activeDecrypts++;
    try {
      return await fn();
    } finally {
      _activeDecrypts--;
      if (_decryptWaiters.isNotEmpty) {
        _decryptWaiters.removeAt(0).complete();
      }
    }
  }

  static HttpClient? _sharedClient;
  static HttpOverrides? _sharedClientOverrides;

  static HttpClient _getClient() {
    final current = HttpOverrides.current;
    if (_sharedClient == null || !identical(_sharedClientOverrides, current)) {
      _sharedClient?.close(force: true);
      final client = HttpClient();
      client.badCertificateCallback = (_, String host, __) =>
          TlsTrustPolicy.shouldAllowInsecureHost(host, allowThirdPartyRuleHost: true);
      client.connectionTimeout = const Duration(seconds: 12);
      client.maxConnectionsPerHost = 6;
      _sharedClient = client;
      _sharedClientOverrides = current;
    }
    return _sharedClient!;
  }

  static Future<Uint8List?> fetchPlainOrFallbackBytes(
    String sourceUrl, {
    String? fallbackReferer,
    Map<String, String>? extraHeaders,
  }) async {
    final parsed =
        HikerImageUrl.parse(sourceUrl, fallbackReferer: fallbackReferer);
    if (parsed.url.isEmpty) return null;
    final merged = <String, String>{...?extraHeaders, ...?parsed.headers};
    final downloaded = await _downloadRawBytes(
      parsed.url,
      merged,
      explicitReferer: parsed.hasExplicitReferer,
      explicitNoReferer: parsed.explicitNoReferer,
      fallbackReferer: fallbackReferer,
    );
    return downloaded?.bytes;
  }

  static Future<Uint8List?> fetchAndDecrypt({
    required String sourceUrl,
    required String jsCode,
    required HikerRule? rule,
    String? fallbackReferer,
    Map<String, String>? extraHeaders,
  }) async {
    final parsed =
        HikerImageUrl.parse(sourceUrl, fallbackReferer: fallbackReferer);
    if (parsed.url.isEmpty) return null;

    final mergedHeaders = <String, String>{
      ...?extraHeaders,
      ...?parsed.headers
    };
    final script = jsCode.trim();
    final effectiveRule = rule ??
        HikerRule(
          id: 'comic_img_temp',
          title: '漫画图片',
          url: parsed.url,
          findRule: '',
        );

    return _runDecryptWithLimit(() async {
      final downloaded = await _downloadRawBytes(
        parsed.url,
        mergedHeaders,
        explicitReferer: parsed.hasExplicitReferer,
        explicitNoReferer: parsed.explicitNoReferer,
        fallbackReferer: fallbackReferer,
      );
      final rawBytes = downloaded?.bytes;
      final respHeaders = downloaded?.headers ?? const <String, List<String>>{};
      AppLogSink.fire('[CoverDecrypt]', 'download bytes=${rawBytes?.length ?? -1}');
      if (script.isEmpty) return rawBytes;

      final runner = HikerIsolateRunner.acquire(
        rule: effectiveRule,
        poolScope: 'comic_img',
      );
      try {
        await runner.initSandbox(
          currentUrl: parsed.url,
          page: 1,
          input: (rawBytes != null && rawBytes.isNotEmpty)
              ? '__b64__:${base64Encode(rawBytes)}'
              : '',
          prefetchUrl: false,
        );
        AppLogSink.fire('[CoverDecrypt]', 'sandbox init done');
        final wrapper = ComicImageDecryptor.buildImageJsWrapper(
          script,
          responseHeaders: respHeaders,
        );
        final items = await runner
            .executeCode('js:$wrapper', fromAction: true)
            .timeout(const Duration(seconds: 20));
        AppLogSink.fire('[CoverDecrypt]', 'exec done items=${items.length} firstLen=${(items.isEmpty ? '' : (items.first.url ?? items.first.title)).length}');
        if (items.isEmpty) return null;
        final out = (items.first.url ?? items.first.title).trim();
        final decoded = ComicImageDecryptor.parseDecryptedOutput(out);
        AppLogSink.fire('[CoverDecrypt]', 'parsed bytes=${decoded.bytes?.length ?? -1} remote=${decoded.remoteUrl != null}');
        if (decoded.bytes != null) return decoded.bytes;
        if (decoded.remoteUrl != null) {
          return await HikerImageFallbackFetcher.instance
              .fetchBytes(decoded.remoteUrl!, mergedHeaders);
        }
        return null;
      } catch (e) {
        debugPrint('[ComicImageView] @js 解密图片失败: $e');
        AppLogSink.fire('[CoverDecrypt]', 'err: ${e.toString().split('\n').first}');
        return null;
      } finally {
        runner.recycleOrDispose();
      }
    });
  }

  static Future<({Uint8List bytes, Map<String, List<String>> headers})?>
      _downloadRawBytes(
    String url,
    Map<String, String>? headers, {
    required bool explicitReferer,
    required bool explicitNoReferer,
    String? fallbackReferer,
  }) async {
    final candidates = HikerImageUrl.buildAntiHotlinkHeaderCandidates(
      url,
      headers,
      explicitReferer: explicitReferer,
      explicitNoReferer: explicitNoReferer,
      fallbackReferer: fallbackReferer,
    );
    final uri = Uri.tryParse(url);
    if (uri == null) return null;

    for (final h in candidates.take(_maxHeaderAttempts)) {
      try {
        final req =
            await _getClient().getUrl(uri).timeout(const Duration(seconds: 12));
        h.forEach((k, v) => req.headers.set(k, v));
        final resp = await req.close().timeout(const Duration(seconds: 10));
        if (resp.statusCode == 200) {
          final respHeaders = <String, List<String>>{};
          resp.headers.forEach((name, values) {
            respHeaders[name] = List<String>.from(values);
          });
          final bytes = await _readResponseBytes(resp)
              .timeout(const Duration(seconds: 15));
          if (bytes.isNotEmpty) {
            return (bytes: bytes, headers: respHeaders);
          }
        } else {
          await resp.drain<void>().catchError((_) {});
        }
      } on TimeoutException catch (e) {
        debugPrint('[ComicImageView] 下载超时 ($url): $e');
        break;
      } on SocketException catch (e) {
        debugPrint('[ComicImageView] 下载连接异常 ($url): $e');
        break;
      } catch (e) {
        debugPrint('[ComicImageView] 下载异常 ($url): $e');
      }
    }
    return null;
  }

  static Future<Uint8List> _readResponseBytes(HttpClientResponse resp) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in resp) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  @override
  Widget build(BuildContext context) {
    if (_bytes != null) {
      return Image.memory(
        _bytes!,
        width: double.infinity,
        fit: widget.fit,
        gaplessPlayback: true,
        frameBuilder: (_, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded || frame != null) return child;
          return ComicImageView.buildDarkPlaceholder(widget.fit);
        },
        errorBuilder: (_, __, ___) =>
            ComicImageView.buildDarkErrorBox(widget.fit),
      );
    }
    if (_failed) {
      return ComicImageView.buildDarkErrorBox(widget.fit);
    }
    return ComicImageView.buildDarkPlaceholder(widget.fit);
  }
}
