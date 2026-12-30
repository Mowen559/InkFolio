import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../hiker_image.dart';
import 'cover_group_aspect_coordinator.dart';

/// 自适应封面宽高比容器 (AdaptiveHikerCover)
///
/// 解决海阔规则 `movie_1_left_pic` / `movie_3` / `pic_2` 等组件固定按竖海报 (0.72)
/// 渲染 16:9 横向封面（如 B 站、短视频、横版剧照）时左右被严重挤压裁剪的问题。
/// 按 URL 记忆真实像素比例（带 LRU 上限），竖图保持海报比例、横图平滑切换为横向比例。
class AdaptiveHikerCover extends StatefulWidget {
  final String? imageUrl;
  final String? fallbackReferer;
  final bool isListLeftMode;
  final double defaultAspectRatio;
  final String? groupKey;
  final BorderRadius borderRadius;
  final Widget? overlay;

  const AdaptiveHikerCover({
    super.key,
    required this.imageUrl,
    this.fallbackReferer,
    this.isListLeftMode = false,
    this.defaultAspectRatio = 0.72,
    this.groupKey,
    this.borderRadius = const BorderRadius.all(Radius.circular(8)),
    this.overlay,
  });

  static final Map<String, double> _ratioCache = {};
  static const int _maxCacheEntries = 400;

  @visibleForTesting
  static double resolveListWidth(double? ratio, {bool preferPortrait = false}) {
    if (ratio == null) return preferPortrait ? 95 : 128;
    if (ratio >= 1.15) return 148;
    if (ratio <= 0.85) return 95;
    return 104;
  }

  @visibleForTesting
  static double resolveListHeight(double? ratio, {bool preferPortrait = false}) {
    if (ratio == null) return preferPortrait ? 130 : 88;
    if (ratio >= 1.15) return 92;
    if (ratio <= 0.85) return 130;
    return 104;
  }

  @visibleForTesting
  static double resolveGridAspectRatio(double? ratio, double defaultRatio) {
    if (ratio == null) return defaultRatio;
    if (ratio >= 1.25) return ratio.clamp(1.25, 1.78);
    if (ratio <= 0.88) return defaultRatio;
    return ratio.clamp(0.88, 1.15);
  }

  @override
  State<AdaptiveHikerCover> createState() => _AdaptiveHikerCoverState();
}

class _AdaptiveHikerCoverState extends State<AdaptiveHikerCover> {
  double? _resolvedRatio;
  ImageStream? _stream;
  ImageStreamListener? _listener;
  CoverGroupAspectController? _ownedProbeController;
  bool _probeDone = false;

  @override
  void initState() {
    super.initState();
    _probeImageDimensions();
  }

  @override
  void didUpdateWidget(covariant AdaptiveHikerCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl ||
        oldWidget.groupKey != widget.groupKey) {
      _detachListener();
      _probeImageDimensions();
    }
  }

  @override
  void dispose() {
    _detachListener();
    super.dispose();
  }

  void _detachListener() {
    if (_stream != null && _listener != null) {
      _stream!.removeListener(_listener!);
    }
    _stream = null;
    _listener = null;
    if (!_probeDone && _ownedProbeController != null) {
      _ownedProbeController!.releaseProbe();
      _ownedProbeController = null;
    }
  }

  void _reportGroupRatio(String url, double ratio) {
    final gKey = widget.groupKey;
    if (gKey == null || widget.isListLeftMode) return;
    CoverGroupAspectRegistry.obtain(
      gKey,
      defaultAspectRatio: widget.defaultAspectRatio,
    ).reportRatio(url, ratio);
  }

  void _probeImageDimensions() {
    final parsed = HikerImageUrl.parse(widget.imageUrl);
    final url = parsed.url;
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      _resolvedRatio = null;
      return;
    }

    final cached = AdaptiveHikerCover._ratioCache[url];
    if (cached != null) {
      _resolvedRatio = cached;
      _reportGroupRatio(url, cached);
      return;
    }

    _resolvedRatio = null;

    // 同 groupKey 只探首张封面，其余卡片直接读组级当前比例（build 里由 ValueListenableBuilder 驱动）
    CoverGroupAspectController? groupController;
    final gKey = widget.groupKey;
    if (gKey != null && !widget.isListLeftMode) {
      groupController = CoverGroupAspectRegistry.obtain(
        gKey,
        defaultAspectRatio: widget.defaultAspectRatio,
      );
      if (!groupController.claimProbe()) {
        _resolvedRatio = groupController.value;
        return;
      }
      _ownedProbeController = groupController;
      _probeDone = false;
    }

    void probeViaProvider() {
      if (!mounted) return;
      final provider = CachedNetworkImageProvider(
        url,
        headers: (parsed.headers?.isNotEmpty ?? false) ? parsed.headers : null,
        cacheKey: buildImageCacheKey(url, parsed.headers),
      );
      final stream = provider.resolve(ImageConfiguration.empty);
      final listener = ImageStreamListener(
        (ImageInfo info, bool _) {
          final w = info.image.width.toDouble();
          final h = info.image.height.toDouble();
          if (w > 0 && h > 0) {
            _probeDone = true;
            _ownedProbeController = null;
            _applyResolvedRatio(url, w / h);
          }
          _detachListener();
        },
        onError: (_, __) {
          _ownedProbeController?.releaseProbe();
          _ownedProbeController = null;
          _detachListener();
        },
      );
      _stream = stream;
      _listener = listener;
      stream.addListener(listener);
    }

    // 优先复用兜底拉取器已下载的字节，避免同一张封面「探宽高 + 渲染」各发一次请求
    final cachedBytes =
        HikerImageFallbackFetcher.instance.getCached(url, parsed.headers);
    if (cachedBytes != null && cachedBytes.isNotEmpty) {
      _probeRatioFromBytes(url, cachedBytes, groupController, probeViaProvider);
      return;
    }

    probeViaProvider();
  }

  void _probeRatioFromBytes(
    String url,
    Uint8List bytes,
    CoverGroupAspectController? groupController,
    VoidCallback fallback,
  ) {
    unawaited(() async {
      try {
        final codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        final w = frame.image.width.toDouble();
        final h = frame.image.height.toDouble();
        frame.image.dispose();
        codec.dispose();
        if (w > 0 && h > 0) {
          _probeDone = true;
          _ownedProbeController = null;
          if (mounted) _applyResolvedRatio(url, w / h);
          return;
        }
      } catch (_) {}
      _ownedProbeController?.releaseProbe();
      _ownedProbeController = null;
      fallback();
    }());
  }

  void _applyResolvedRatio(String url, double ratio) {
    if (AdaptiveHikerCover._ratioCache.length >=
            AdaptiveHikerCover._maxCacheEntries &&
        !AdaptiveHikerCover._ratioCache.containsKey(url)) {
      AdaptiveHikerCover._ratioCache
          .remove(AdaptiveHikerCover._ratioCache.keys.first);
    }
    AdaptiveHikerCover._ratioCache[url] = ratio;
    _reportGroupRatio(url, ratio);
    if (mounted && _resolvedRatio != ratio) {
      scheduleMicrotask(() {
        if (mounted) setState(() => _resolvedRatio = ratio);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final img = HikerImage(
      imageUrl: widget.imageUrl,
      fit: BoxFit.cover,
      fallbackReferer: widget.fallbackReferer,
    );

    if (widget.isListLeftMode) {
      final preferPortrait = widget.defaultAspectRatio < 0.85;
      final w = AdaptiveHikerCover.resolveListWidth(
        _resolvedRatio,
        preferPortrait: preferPortrait,
      );
      final h = AdaptiveHikerCover.resolveListHeight(
        _resolvedRatio,
        preferPortrait: preferPortrait,
      );
      return ClipRRect(
        borderRadius: widget.borderRadius,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          width: w,
          height: h,
          child: img,
        ),
      );
    }

    final gKey = widget.groupKey;
    if (gKey != null) {
      final controller = CoverGroupAspectRegistry.obtain(
        gKey,
        defaultAspectRatio: widget.defaultAspectRatio,
      );
      return ValueListenableBuilder<double>(
        valueListenable: controller,
        builder: (_, groupAspect, __) => AspectRatio(
          aspectRatio: groupAspect,
          child: Stack(
            fit: StackFit.expand,
            children: [
              img,
              if (widget.overlay != null) widget.overlay!,
            ],
          ),
        ),
      );
    }

    final aspect = AdaptiveHikerCover.resolveGridAspectRatio(
      _resolvedRatio,
      widget.defaultAspectRatio,
    );
    return AspectRatio(
      aspectRatio: aspect,
      child: Stack(
        fit: StackFit.expand,
        children: [
          img,
          if (widget.overlay != null) widget.overlay!,
        ],
      ),
    );
  }
}
