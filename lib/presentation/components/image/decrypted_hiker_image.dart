import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../../core/util/app_log_sink.dart';
import '../../pages/reader/comic_image_view.dart';

/// 列表/卡片封面 `@image=` / `@js=` 解密组件，复用漫画阅读器的解密通道。
class DecryptedHikerImage extends StatefulWidget {
  final String rawSpec;
  final BoxFit fit;
  final double? width;
  final double? height;
  final String? fallbackReferer;
  final Widget placeholder;
  final Widget fallback;

  const DecryptedHikerImage({
    super.key,
    required this.rawSpec,
    required this.fit,
    this.width,
    this.height,
    this.fallbackReferer,
    required this.placeholder,
    required this.fallback,
  });

  @override
  State<DecryptedHikerImage> createState() => _DecryptedHikerImageState();
}

class _DecryptedHikerImageState extends State<DecryptedHikerImage> {
  static final Map<String, Uint8List> _cache = <String, Uint8List>{};
  static final Map<String, Future<Uint8List?>> _inFlight = <String, Future<Uint8List?>>{};
  static final Set<String> _loggedStart = <String>{};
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
  void didUpdateWidget(covariant DecryptedHikerImage oldWidget) {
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
      ).whenComplete(() {
        _inFlight.remove(widget.rawSpec);
      }),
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
