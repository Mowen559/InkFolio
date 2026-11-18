import 'dart:convert';
import 'dart:typed_data';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'image/image_fallback_fetcher.dart';
import 'image/image_url_resolver.dart';

export 'image/image_fallback_fetcher.dart';
export 'image/image_url_resolver.dart';

/// 防盗链网络图片组件中立别名
typedef SecureNetworkImage = HikerImage;

/// 通用防盗链网络图片组件 (HikerImage / SecureNetworkImage)
///
/// 具备：自动剥离 @Referer / @Headers 防盗链参数、协议补全、Base64 内联图支持、
/// 真实 LRU + 失败冷却熔断兜底拉取、优雅占位与错误日志 Fallback。
class HikerImage extends StatelessWidget {
  final String? imageUrl;
  final BoxFit fit;
  final double? width;
  final double? height;
  final BorderRadius? borderRadius;
  final Widget? placeholder;
  final Widget? errorWidget;
  final int? memCacheWidth;
  final int? memCacheHeight;

  const HikerImage({
    super.key,
    required this.imageUrl,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.borderRadius,
    this.placeholder,
    this.errorWidget,
    this.memCacheWidth,
    this.memCacheHeight,
  });

  @override
  Widget build(BuildContext context) {
    final parsed = HikerImageUrl.parse(imageUrl);

    if (parsed.url.isEmpty || parsed.url.startsWith('hiker://images/null')) {
      return _buildFallback(context);
    }

    // 支持 data:image/...;base64,... 内联图片（常用于规则内联验证码或图标）
    if (parsed.url.startsWith('data:image/')) {
      return _buildBase64Image(context, parsed.url);
    }

    if (!parsed.url.startsWith('http://') && !parsed.url.startsWith('https://')) {
      return _buildFallback(context);
    }

    final cacheKey = buildImageCacheKey(parsed.url, parsed.headers);
    final cachedBytes = HikerImageFallbackFetcher.instance.getCached(parsed.url, parsed.headers);
    if (cachedBytes != null) {
      return _wrapBorderRadius(
        Image.memory(
          cachedBytes,
          fit: fit,
          width: width,
          height: height,
          cacheWidth: memCacheWidth,
          cacheHeight: memCacheHeight,
          errorBuilder: (ctx, err, stack) => errorWidget ?? _buildFallback(context),
        ),
      );
    }

    final imageWidget = CachedNetworkImage(
      imageUrl: parsed.url,
      cacheKey: cacheKey,
      httpHeaders: parsed.headers,
      cacheManager: HikerImageCacheManager.instance,
      fit: fit,
      width: width,
      height: height,
      memCacheWidth: memCacheWidth,
      memCacheHeight: memCacheHeight,
      placeholder: (ctx, url) =>
          placeholder ??
          Container(
            color: Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.3),
            child: const Center(
              child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            ),
          ),
      errorWidget: (ctx, url, error) {
        HikerImageCacheManager.instance.removeFile(cacheKey);
        return _FallbackFetchImage(
          url: url,
          headers: parsed.headers,
          fit: fit,
          width: width,
          height: height,
          memCacheWidth: memCacheWidth,
          memCacheHeight: memCacheHeight,
          fallback: errorWidget ?? _buildFallback(context),
        );
      },
    );

    return _wrapBorderRadius(imageWidget);
  }

  Widget _buildBase64Image(BuildContext context, String dataUri) {
    final commaIdx = dataUri.indexOf(',');
    if (commaIdx == -1) return errorWidget ?? _buildFallback(context);
    try {
      final Uint8List bytes = base64Decode(dataUri.substring(commaIdx + 1).trim());
      return _wrapBorderRadius(
        Image.memory(
          bytes,
          fit: fit,
          width: width,
          height: height,
          errorBuilder: (ctx, err, stack) => errorWidget ?? _buildFallback(context),
        ),
      );
    } catch (_) {
      return errorWidget ?? _buildFallback(context);
    }
  }

  Widget _wrapBorderRadius(Widget child) =>
      borderRadius != null ? ClipRRect(borderRadius: borderRadius!, child: child) : child;

  Widget _buildFallback(BuildContext context) {
    return Container(
      width: width,
      height: height,
      color: Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.3),
      child: Icon(
        Icons.movie_outlined,
        color: Theme.of(context).hintColor.withOpacity(0.4),
        size: 28,
      ),
    );
  }
}

/// 兜底图片拉取组件：主通道返回非图片数据（如 Cloudflare 盾页）时，通过直连/系统代理双通道异步拉取真实图片字节
class _FallbackFetchImage extends StatefulWidget {
  final String url;
  final Map<String, String>? headers;
  final BoxFit fit;
  final double? width;
  final double? height;
  final int? memCacheWidth;
  final int? memCacheHeight;
  final Widget fallback;

  const _FallbackFetchImage({
    required this.url,
    required this.headers,
    required this.fit,
    required this.width,
    required this.height,
    required this.memCacheWidth,
    required this.memCacheHeight,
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
    final oldKey = buildImageCacheKey(oldWidget.url, oldWidget.headers);
    final newKey = buildImageCacheKey(widget.url, widget.headers);
    if (oldKey != newKey) {
      _bytes = null;
      _loading = true;
      _load();
    }
  }

  Future<void> _load() async {
    final bytes = await HikerImageFallbackFetcher.instance.fetchBytes(widget.url, widget.headers);
    if (!mounted) return;
    setState(() {
      _bytes = bytes;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_bytes != null) {
      return Image.memory(
        _bytes!,
        fit: widget.fit,
        width: widget.width,
        height: widget.height,
        cacheWidth: widget.memCacheWidth,
        cacheHeight: widget.memCacheHeight,
        errorBuilder: (_, __, ___) => widget.fallback,
      );
    }
    if (_loading) {
      return Container(
        width: widget.width,
        height: widget.height,
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.3),
        child: const Center(
          child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
        ),
      );
    }
    return widget.fallback;
  }
}
