import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../components/image/image_fallback_fetcher.dart';
import '../../components/image/image_url_resolver.dart';

/// 普通漫画网络图统一走有界图片回退请求器，避免缓存文件服务挂起时永久显示转圈。
class ComicNetworkImageView extends StatefulWidget {
  const ComicNetworkImageView({
    super.key,
    required this.imageUrl,
    required this.fit,
    this.fallbackReferer,
  });

  final String imageUrl;
  final BoxFit fit;
  final String? fallbackReferer;

  @override
  State<ComicNetworkImageView> createState() => _ComicNetworkImageViewState();
}

class _ComicNetworkImageViewState extends State<ComicNetworkImageView> {
  static const _loadTimeout = Duration(seconds: 32);
  Uint8List? _bytes;
  var _failed = false;
  var _generation = 0;
  Timer? _timeoutTimer;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant ComicNetworkImageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl ||
        oldWidget.fallbackReferer != widget.fallbackReferer) {
      _bytes = null;
      _failed = false;
      _load();
    }
  }

  @override
  void dispose() {
    _timeoutTimer?.cancel();
    _generation++;
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final parsed = HikerImageUrl.parse(
      widget.imageUrl,
      fallbackReferer: widget.fallbackReferer,
    );
    if (!parsed.url.startsWith('http://') &&
        !parsed.url.startsWith('https://')) {
      _finish(generation, null);
      return;
    }

    final fetcher = HikerImageFallbackFetcher.instance;
    final cached = fetcher.getCached(parsed.url, parsed.headers);
    if (cached != null) {
      _finish(generation, cached);
      return;
    }

    _timeoutTimer?.cancel();
    _timeoutTimer = Timer(
      _loadTimeout,
      () => _finish(generation, null, timedOut: true),
    );
    try {
      final bytes = await fetcher.fetchBytes(
        parsed.url,
        parsed.headers,
        explicitReferer: parsed.hasExplicitReferer,
        explicitNoReferer: parsed.explicitNoReferer,
        fallbackReferer: widget.fallbackReferer,
        bypassFailureCooldown: true,
      );
      _finish(generation, bytes);
    } catch (_) {
      _finish(generation, null);
    }
  }

  void _finish(int generation, Uint8List? bytes, {bool timedOut = false}) {
    if (!mounted || generation != _generation) return;
    _timeoutTimer?.cancel();
    if (timedOut) _generation++;
    setState(() {
      _bytes = bytes;
      _failed = bytes == null || bytes.isEmpty;
    });
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes == null) {
      return _failed ? _error() : _placeholder();
    }
    return Image.memory(
      bytes,
      width: double.infinity,
      fit: widget.fit,
      gaplessPlayback: true,
      frameBuilder: (_, child, frame, wasSync) =>
          wasSync || frame != null ? child : _placeholder(),
      errorBuilder: (_, __, ___) => _error(),
    );
  }

  Widget _placeholder() => Container(
        width: double.infinity,
        height: 300,
        color: Colors.grey.shade900,
        alignment: Alignment.center,
        child: const SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: Colors.white24,
          ),
        ),
      );

  Widget _error() => Container(
        width: double.infinity,
        height: 200,
        color: Colors.grey.shade900,
        alignment: Alignment.center,
        child: const Text('图片加载失败', style: TextStyle(color: Colors.white38)),
      );
}
