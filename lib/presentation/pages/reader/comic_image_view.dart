import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../../core/engine/hiker_isolate_runner.dart';
import '../../../domain/models/rule.dart';
import '../../components/hiker_image.dart';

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

  static Widget buildDarkPlaceholder(BoxFit fit) => Container(
        height: fit == BoxFit.fitWidth ? 300 : null,
        color: fit == BoxFit.fitWidth ? Colors.grey.shade900 : null,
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
        height: fit == BoxFit.fitWidth ? 200 : null,
        color: fit == BoxFit.fitWidth ? Colors.grey.shade900 : null,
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
          localPath = Uri.parse(localPath).toFilePath(windows: Platform.isWindows);
        } catch (_) {
          localPath = localPath.replaceFirst(RegExp(r'^file://+'), '');
        }
      }
      return Image.file(
        File(localPath),
        fit: fit,
        errorBuilder: (_, __, ___) => buildDarkErrorBox(fit),
      );
    }

    final jsIdx = trimmed.indexOf('@js=');
    if (jsIdx > 0) {
      return _DecryptedComicImage(
        rawSpec: trimmed,
        sourceUrl: trimmed.substring(0, jsIdx).trim(),
        jsCode: trimmed.substring(jsIdx + 4).trim(),
        fit: fit,
        rule: rule,
        fallbackReferer: fallbackReferer,
      );
    }

    return HikerImage(
      imageUrl: trimmed,
      fit: fit,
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

  Uint8List? _bytes;
  bool _failed = false;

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

  Future<void> _load() async {
    final cached = _decryptedCache.remove(widget.rawSpec);
    if (cached != null) {
      _decryptedCache[widget.rawSpec] = cached;
      if (mounted) setState(() => _bytes = cached);
      return;
    }

    final future = _inFlight.putIfAbsent(
      widget.rawSpec,
      () => _fetchAndDecrypt(
        sourceUrl: widget.sourceUrl,
        jsCode: widget.jsCode,
        rule: widget.rule,
        fallbackReferer: widget.fallbackReferer,
      ).whenComplete(() => _inFlight.remove(widget.rawSpec)),
    );

    final bytes = await future;
    if (!mounted) return;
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

  static Future<Uint8List?> _fetchAndDecrypt({
    required String sourceUrl,
    required String jsCode,
    required HikerRule? rule,
    String? fallbackReferer,
  }) async {
    final parsed =
        HikerImageUrl.parse(sourceUrl, fallbackReferer: fallbackReferer);
    if (parsed.url.isEmpty) return null;

    final rawBytes = await _downloadRawBytes(
      parsed.url,
      parsed.headers,
      explicitReferer: parsed.hasExplicitReferer,
      explicitNoReferer: parsed.explicitNoReferer,
      fallbackReferer: fallbackReferer,
    );
    if (rawBytes == null || rawBytes.isEmpty) return null;

    var script = jsCode.trim();
    if (script.startsWith('.js:')) script = script.substring(4).trim();
    if (script.startsWith('js:')) script = script.substring(3).trim();
    if (script.isEmpty) return rawBytes;

    final effectiveRule = rule ??
        HikerRule(
          id: 'comic_img_temp',
          title: '漫画图片',
          url: parsed.url,
          findRule: '',
        );

    final runner = HikerIsolateRunner.acquire(
      rule: effectiveRule,
      poolScope: 'comic_img',
    );
    try {
      await runner.initSandbox(
        currentUrl: parsed.url,
        page: 1,
        input: '__b64__:${base64Encode(rawBytes)}',
        prefetchUrl: false,
      );
      final wrapper = _buildImageJsWrapper(script);
      final items = await runner.executeCode('js:$wrapper', fromAction: true);
      if (items.isEmpty) return null;
      final out = (items.first.url ?? items.first.title).trim();
      if (out.startsWith('__b64__:')) {
        return base64Decode(out.substring(8));
      }
      if (out.startsWith('data:') && out.contains(';base64,')) {
        final idx = out.indexOf(';base64,');
        return base64Decode(out.substring(idx + 8));
      }
      if (out.startsWith('http://') || out.startsWith('https://')) {
        return await HikerImageFallbackFetcher.instance
            .fetchBytes(out, parsed.headers);
      }
      return null;
    } catch (e) {
      debugPrint('[ComicImageView] @js 解密图片失败: $e');
      return null;
    } finally {
      runner.recycleOrDispose();
    }
  }

  static String _buildImageJsWrapper(String script) {
    final encoded = jsonEncode(script);
    return '''
(() => {
  var __src = $encoded;
  var __r;
  try {
    __r = (0, eval)(__src);
  } catch (_) {
    __r = (new Function(__src))();
  }
  if (__r && __r._buf) {
    return '__b64__:' + Buffer.from(__r._buf).toString('base64');
  }
  if (typeof Buffer !== 'undefined' && (Buffer.isBuffer(__r) || __r instanceof Uint8Array || Array.isArray(__r))) {
    return '__b64__:' + Buffer.from(__r).toString('base64');
  }
  return __r == null ? '' : String(__r);
})()
''';
  }

  static Future<Uint8List?> _downloadRawBytes(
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
    final client = HttpClient();
    client.badCertificateCallback = (_, __, ___) => true;
    client.connectionTimeout = const Duration(seconds: 10);
    try {
      for (final h in candidates) {
        try {
          final req = await client.getUrl(Uri.parse(url));
          h.forEach((k, v) => req.headers.set(k, v));
          final resp = await req.close().timeout(const Duration(seconds: 15));
          if (resp.statusCode == 200) {
            final builder = BytesBuilder(copy: false);
            await for (final chunk in resp) {
              builder.add(chunk);
            }
            final bytes = builder.takeBytes();
            if (bytes.isNotEmpty) return bytes;
          } else {
            await resp.drain<void>().catchError((_) {});
          }
        } catch (_) {}
      }
    } finally {
      client.close(force: true);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    if (_bytes != null) {
      return Image.memory(
        _bytes!,
        fit: widget.fit,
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
