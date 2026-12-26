import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../components/hiker_image.dart';
import 'deep_ui_tokens.dart';

/// 封面主色提取与氛围光缓存服务（基于 Flutter 官方 ColorScheme.fromImageProvider）。
class CoverAmbientPalette {
  CoverAmbientPalette._();

  static const int _maxCacheEntries = 64;
  static final Map<String, Color> _cache = <String, Color>{};

  static Color? getCached(String cacheKey) => _cache[cacheKey];

  @visibleForTesting
  static void seedForTest(String imageUrl, Brightness brightness, Color color) {
    _cache['${brightness.name}::$imageUrl'] = color;
  }

  @visibleForTesting
  static void clearCache() => _cache.clear();

  /// 从封面网络图片或自定义 ImageProvider 异步提取氛围强调色，失败时返回 null。
  static Future<Color?> resolveAccent({
    required String imageUrl,
    required Brightness brightness,
    String? fallbackReferer,
    ImageProvider? overrideProvider,
  }) async {
    final trimmed = imageUrl.trim();
    if (trimmed.isEmpty && overrideProvider == null) return null;
    final cacheKey = '${brightness.name}::$trimmed';
    final cached = _cache[cacheKey];
    if (cached != null) return cached;

    try {
      final ImageProvider provider;
      if (overrideProvider != null) {
        provider = overrideProvider;
      } else {
        final parsed = HikerImageUrl.parse(trimmed, fallbackReferer: fallbackReferer);
        if (!parsed.url.startsWith('http://') && !parsed.url.startsWith('https://')) {
          return null;
        }
        provider = CachedNetworkImageProvider(parsed.url, headers: parsed.headers);
      }

      final scheme = await ColorScheme.fromImageProvider(
        provider: provider,
        brightness: brightness,
      ).timeout(const Duration(seconds: 3));
      if (_cache.length >= _maxCacheEntries) {
        _cache.remove(_cache.keys.first);
      }
      _cache[cacheKey] = scheme.primary;
      return scheme.primary;
    } catch (_) {
      return null;
    }
  }
}

/// 封面主色自适应氛围光晕背景，支持平滑颜色过渡与无图自动回退。
class CoverAmbientGlow extends StatefulWidget {
  final String imageUrl;
  final String? fallbackReferer;
  final ImageProvider? overrideProvider;
  final bool enabled;

  const CoverAmbientGlow({
    super.key,
    required this.imageUrl,
    this.fallbackReferer,
    this.overrideProvider,
    this.enabled = true,
  });

  @override
  State<CoverAmbientGlow> createState() => _CoverAmbientGlowState();
}

class _CoverAmbientGlowState extends State<CoverAmbientGlow> {
  Color? _extracted;

  Brightness? _lastBrightness;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final b = Theme.of(context).brightness;
    if (_lastBrightness != b) {
      _lastBrightness = b;
      _syncPalette(b);
    }
  }

  @override
  void didUpdateWidget(covariant CoverAmbientGlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl ||
        oldWidget.fallbackReferer != widget.fallbackReferer) {
      _syncPalette(Theme.of(context).brightness);
    }
  }

  Future<void> _syncPalette(Brightness brightness) async {
    if (!widget.enabled) return;
    final cached = CoverAmbientPalette.getCached('${brightness.name}::${widget.imageUrl.trim()}');
    if (cached != null) {
      if (mounted) setState(() => _extracted = cached);
      return;
    }
    final resolved = await CoverAmbientPalette.resolveAccent(
      imageUrl: widget.imageUrl,
      brightness: brightness,
      fallbackReferer: widget.fallbackReferer,
      overrideProvider: widget.overrideProvider,
    );
    if (mounted && resolved != null) {
      setState(() => _extracted = resolved);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    final isDark = tokens.brightness == Brightness.dark;
    final glowColor = _extracted ?? tokens.accent;
    return IgnorePointer(
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(-0.55, -0.75),
            radius: 1.35,
            colors: [
              glowColor.withOpacity(isDark ? 0.24 : 0.14),
              Colors.transparent,
            ],
            stops: const [0.0, 0.78],
          ),
        ),
      ),
    );
  }
}
