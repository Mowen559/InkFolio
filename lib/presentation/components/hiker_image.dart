import 'dart:convert';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../core/engine/bridge/filesystem_path_resolver.dart';
import '../../core/player/image_enhancement_service.dart';
import '../../core/util/app_log_sink.dart';
import '../pages/reader/comic_image_decryptor.dart';
import '../pages/reader/comic_image_view.dart';
import 'image/enhanced_image_wrapper.dart';
import 'image/image_fallback_fetcher.dart';
import 'image/image_url_resolver.dart';
import 'image/hiker_builtin_icons.dart';
export 'image/image_fallback_fetcher.dart';
export 'image/image_url_resolver.dart';

/// 海阔视界通用网络图片组件 (HikerImage)
/// 具备：自动剥离 @Referer / @Headers 防盗链参数、协议补全、Base64 内联图支持、优雅占位与多级防盗链 Fallback
class HikerImage extends StatelessWidget {
  final String? imageUrl;
  final BoxFit fit;
  final double? width;
  final double? height;
  final BorderRadius? borderRadius;
  final Widget? placeholder;
  final Widget? errorWidget;
  final String? fallbackReferer;

  const HikerImage({
    super.key,
    required this.imageUrl,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.borderRadius,
    this.placeholder,
    this.errorWidget,
    this.fallbackReferer,
  });

  @override
  Widget build(BuildContext context) {
    // 列表封面同样可能带 `@image=` / `@js=` 脚本（如黄果短剧 img 字段是 AES 密文封面）：
    // 走与漫画阅读器相同的解密链（下载密文 → 沙箱执行脚本 → 明文字节），否则列表封面永远破图。
    final rawImage = (imageUrl ?? '').trim();
    if (rawImage.isNotEmpty) {
      final jsSpec = ComicImageDecryptor.splitImageAndJs(rawImage);
      if (jsSpec != null) {
        Widget dec = _DecryptedHikerImage(
          rawSpec: rawImage,
          fit: fit,
          width: width,
          height: height,
          fallbackReferer: fallbackReferer,
          placeholder: placeholder ?? _buildSerenePlaceholder(context, width: width, height: height),
          fallback: errorWidget ?? _buildFallback(context),
        );
        if (borderRadius != null) dec = ClipRRect(borderRadius: borderRadius!, child: dec);
        return dec;
      }
    }

    final parsed = HikerImageUrl.parse(imageUrl, fallbackReferer: fallbackReferer);

    if (parsed.url.isEmpty || parsed.url.startsWith('hiker://images/null')) {
      return _buildFallback(context);
    }

    final builtinIcon = HikerBuiltinIcons.tryBuild(parsed.url, width: width, height: height);
    if (builtinIcon != null) {
      return SizedBox(width: width, height: height, child: builtinIcon);
    }

    // 支持 data:image/...;base64,... 内联图片（常用于规则内联验证码或图标）
    if (parsed.url.startsWith('data:image/')) {
      final commaIdx = parsed.url.indexOf(',');
      if (commaIdx != -1) {
        try {
          final cleanedB64 = parsed.url.substring(commaIdx + 1).replaceAll(RegExp(r'\s+'), '');
          final Uint8List bytes = base64Decode(cleanedB64);
          Widget memImg = Image.memory(
            bytes,
            fit: fit,
            width: width,
            height: height,
            errorBuilder: (ctx, err, stack) => errorWidget ?? _buildFallback(context),
          );
          if (borderRadius != null) {
            memImg = ClipRRect(borderRadius: borderRadius!, child: memImg);
          }
          return memImg;
        } catch (_) {
          return errorWidget ?? _buildFallback(context);
        }
      }
    }

    if (parsed.url.startsWith('hiker://files/') || parsed.url.startsWith('file://')) {
      final localFile = FilesystemPathResolver.resolveHikerFile(parsed.url);
      if (localFile != null && localFile.existsSync()) {
        Widget fileImg = Image.file(
          localFile,
          fit: fit,
          width: width,
          height: height,
          errorBuilder: (ctx, err, stack) => errorWidget ?? _buildFallback(context),
        );
        if (borderRadius != null) fileImg = ClipRRect(borderRadius: borderRadius!, child: fileImg);
        return fileImg;
      }
      return _buildFallback(context);
    }

    if (!parsed.url.startsWith('http://') && !parsed.url.startsWith('https://')) {
      return _buildFallback(context);
    }

    final initialHeaders = parsed.headers;
    final cacheKey = buildImageCacheKey(parsed.url, initialHeaders);
    final cachedBytes = HikerImageFallbackFetcher.instance.getCached(parsed.url, initialHeaders);
    final enhanceCfg = ImageEnhancementService.notifier.value;
    final filterQ = (enhanceCfg.enabled && enhanceCfg.highQualityScaling)
        ? FilterQuality.high
        : FilterQuality.low;
    final double scaleMul = enhanceCfg.enabled ? 2.0 : 1.5;
    final int maxW = enhanceCfg.enabled ? 720 : 600;
    final double? finiteW =
        (width != null && width!.isFinite && width! > 0) ? width : null;
    final double? finiteH =
        (height != null && height!.isFinite && height! > 0) ? height : null;
    final int cacheW = finiteW != null
        ? (finiteW * scaleMul).toInt().clamp(120, maxW)
        : (enhanceCfg.enabled ? 720 : 500);
    final int? cacheH =
        finiteH != null ? (finiteH * scaleMul).toInt().clamp(160, 1080) : null;

    if (cachedBytes != null) {
      Widget memImg = Image.memory(
        cachedBytes,
        fit: fit,
        width: width,
        height: height,
        cacheWidth: cacheW,
        cacheHeight: cacheH,
        filterQuality: filterQ,
        errorBuilder: (ctx, err, stack) => errorWidget ?? _buildFallback(context),
      );
      if (borderRadius != null) {
        memImg = ClipRRect(borderRadius: borderRadius!, child: memImg);
      }
      return EnhancedImageWrapper(child: memImg);
    }

    Widget imageWidget = CachedNetworkImage(
      imageUrl: parsed.url,
      cacheKey: cacheKey,
      httpHeaders: initialHeaders,
      cacheManager: HikerImageCacheManager.instance,
      fit: fit,
      width: width,
      height: height,
      memCacheWidth: cacheW,
      memCacheHeight: cacheH,
      filterQuality: filterQ,
      fadeInDuration: const Duration(milliseconds: 260),
      fadeInCurve: Curves.easeOut,
      placeholder: (ctx, url) =>
          placeholder ?? _buildSerenePlaceholder(ctx, width: width, height: height),
      errorWidget: (ctx, url, error) {
        // 静默清理可能被缓存的 HTML 盾页/无效响应，防止后续持续命中坏缓存
        HikerImageCacheManager.instance.removeFile(cacheKey);
        return _FallbackFetchImage(
          url: url,
          headers: initialHeaders,
          explicitReferer: parsed.hasExplicitReferer,
          explicitNoReferer: parsed.explicitNoReferer,
          fallbackReferer: fallbackReferer,
          fit: fit,
          width: width,
          height: height,
          placeholder: placeholder,
          fallback: errorWidget ?? _buildFallback(context),
        );
      },
    );

    if (borderRadius != null) {
      imageWidget = ClipRRect(
        borderRadius: borderRadius!,
        child: imageWidget,
      );
    }

    return EnhancedImageWrapper(child: imageWidget);
  }

  Widget _buildFallback(BuildContext context) {
    return Container(
      width: width,
      height: height,
      color: Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.3),
      child: Icon(
        Icons.movie_outlined,
        color: Theme.of(context).hintColor.withOpacity(0.35),
        size: 26,
      ),
    );
  }
}

/// 静谧柔和的图片加载占位容器（避免瀑布流多图并发加载时密集转圈闪烁）
Widget _buildSerenePlaceholder(BuildContext context, {double? width, double? height}) {
  final cs = Theme.of(context).colorScheme;
  return Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          cs.surfaceContainerHighest.withOpacity(0.42),
          cs.surfaceContainerHighest.withOpacity(0.22),
        ],
      ),
    ),
    child: Center(
      child: Icon(
        Icons.image_outlined,
        size: 22,
        color: cs.onSurfaceVariant.withOpacity(0.18),
      ),
    ),
  );
}


/// 列表/卡片封面 `@image=` / `@js=` 解密组件：复用漫画阅读器的解密通道
class _DecryptedHikerImage extends StatefulWidget {
  final String rawSpec;
  final BoxFit fit;
  final double? width;
  final double? height;
  final String? fallbackReferer;
  final Widget placeholder;
  final Widget fallback;

  const _DecryptedHikerImage({
    required this.rawSpec,
    required this.fit,
    this.width,
    this.height,
    this.fallbackReferer,
    required this.placeholder,
    required this.fallback,
  });

  @override
  State<_DecryptedHikerImage> createState() => _DecryptedHikerImageState();
}

class _DecryptedHikerImageState extends State<_DecryptedHikerImage> {
  static final Map<String, Uint8List> _cache = <String, Uint8List>{};
  static final Map<String, Future<Uint8List?>> _inFlight = <String, Future<Uint8List?>>{};
  static const int _maxCacheEntries = 120;
  static const Duration _loadTimeout = Duration(seconds: 45);

  Uint8List? _bytes;
  bool _failed = false;
  int _loadGen = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _DecryptedHikerImage oldWidget) {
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

  static final Set<String> _loggedStart = <String>{};

  Future<void> _load() async {
    final gen = ++_loadGen;
    if (_loggedStart.add(widget.rawSpec)) {
      final short = widget.rawSpec.split('@').first;
      AppLogSink.fire('[HikerImage]', '@image= start url=${short.length > 90 ? short.substring(0, 90) : short}');
    }
    final cached = _cache[widget.rawSpec];
    if (cached != null) {
      if (mounted && gen == _loadGen) setState(() => _bytes = cached);
      return;
    }
    final future = _inFlight.putIfAbsent(
      widget.rawSpec,
      () => ComicImageView.fetchAndDecryptBytes(
        rawImageUrl: widget.rawSpec,
        fallbackReferer: widget.fallbackReferer,
      // 注意：箭头函数会把 remove 返回的 Future 本身交回 whenComplete → 自己等自己、永不完成。
      ).whenComplete(() { _inFlight.remove(widget.rawSpec); }),
    );
    Uint8List? bytes;
    try {
      bytes = await future.timeout(_loadTimeout);
    } catch (e) {
      debugPrint('[HikerImage] @image= 解密失败或超时: $e');
      AppLogSink.fire('[HikerImage]', '@image= decrypt err: ${e.toString().split('\n').first}');
      if (mounted && gen == _loadGen) setState(() => _failed = true);
      return;
    }
    if (!mounted || gen != _loadGen) return;
    if (bytes == null || bytes.isEmpty) {
      AppLogSink.fire('[HikerImage]', '@image= decrypt failed: null bytes');
      setState(() => _failed = true);
      return;
    }
    _cache[widget.rawSpec] = bytes;
    while (_cache.length > _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    final head = bytes.length >= 4
        ? bytes.sublist(0, 4).map((b) => b.toRadixString(16).padLeft(2, '0')).join()
        : '';
    AppLogSink.fire('[HikerImage]', '@image= decrypt ok bytes=${bytes.length} head=$head');
    setState(() {
      _bytes = bytes;
      _failed = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_bytes != null) {
      final double? fw = (widget.width != null && widget.width!.isFinite) ? widget.width : null;
      final double? fh = (widget.height != null && widget.height!.isFinite) ? widget.height : null;
      final int? cacheW = fw != null ? (fw * 1.5).toInt().clamp(120, 600) : null;
      final int? cacheH = fh != null ? (fh * 1.5).toInt().clamp(160, 900) : null;
      return Image.memory(
        _bytes!,
        fit: widget.fit,
        width: widget.width,
        height: widget.height,
        cacheWidth: cacheW,
        cacheHeight: cacheH,
        errorBuilder: (_, __, ___) => widget.fallback,
      );
    }
    if (_failed) return widget.fallback;
    return widget.placeholder;
  }
}

/// 兜底图片拉取组件：主通道遇 403/盾页或解码失败时，依次尝试智能 Referer、同源 Referer 与裸连策略
class _FallbackFetchImage extends StatefulWidget {
  final String url;
  final Map<String, String>? headers;
  final bool explicitReferer;
  final bool explicitNoReferer;
  final String? fallbackReferer;
  final BoxFit fit;
  final double? width;
  final double? height;
  final Widget? placeholder;
  final Widget fallback;

  const _FallbackFetchImage({
    required this.url,
    required this.headers,
    required this.explicitReferer,
    required this.explicitNoReferer,
    required this.fallbackReferer,
    required this.fit,
    required this.width,
    required this.height,
    this.placeholder,
    required this.fallback,
  });

  @override
  State<_FallbackFetchImage> createState() => _FallbackFetchImageState();
}

class _FallbackFetchImageState extends State<_FallbackFetchImage> {
  Uint8List? _bytes;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _FallbackFetchImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        !mapEquals(oldWidget.headers, widget.headers) ||
        oldWidget.fallbackReferer != widget.fallbackReferer) {
      _bytes = null;
      _loading = true;
      _load();
    }
  }

  Future<void> _load() async {
    final bytes = await HikerImageFallbackFetcher.instance.fetchBytes(
      widget.url,
      widget.headers,
      explicitReferer: widget.explicitReferer,
      explicitNoReferer: widget.explicitNoReferer,
      fallbackReferer: widget.fallbackReferer,
    );
    if (!mounted) return;
    setState(() {
      _bytes = bytes;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_bytes != null) {
      final double? fw = (widget.width != null && widget.width!.isFinite) ? widget.width : null;
      final double? fh = (widget.height != null && widget.height!.isFinite) ? widget.height : null;
      final int cacheW = fw != null ? (fw * 1.5).toInt().clamp(120, 600) : 500;
      final int? cacheH = fh != null ? (fh * 1.5).toInt().clamp(160, 900) : null;
      return Image.memory(
        _bytes!,
        fit: widget.fit,
        width: widget.width,
        height: widget.height,
        cacheWidth: cacheW,
        cacheHeight: cacheH,
        errorBuilder: (_, __, ___) => widget.fallback,
      );
    }
    if (_loading) {
      return widget.placeholder ??
          _buildSerenePlaceholder(context, width: widget.width, height: widget.height);
    }
    return widget.fallback;
  }
}
