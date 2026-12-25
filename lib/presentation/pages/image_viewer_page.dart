import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/util/app_log_sink.dart';
import '../../core/util/image_gallery_saver.dart';
import '../components/hiker_image.dart';
import 'reader/comic_image_view.dart';

/// 内置图片查看页：用于图片帖/图集/轮播/详情页图片条目的点击预览。
///
/// - 多图可左右滑动连续观看，左下角显示「序号/总数」；
/// - 右下角「原图」加载原图，加载完成后变为「保存」，点「保存」写入系统相册；
/// - 支持 url@image=.js:... 解密后缀（复用 HikerImage / ComicImageView 解密通道）与捏合缩放；
/// - 预览按原始比例 BoxFit.contain 展示（不传固定宽高，避免缓存缩放把画面压扁/拉长）。
class ImageViewerPage extends StatefulWidget {
  final List<String> images;
  final int initialIndex;
  final String title;

  const ImageViewerPage({
    super.key,
    required this.images,
    this.initialIndex = 0,
    this.title = '',
  });

  /// 仅供单测注入：原图字节加载器（默认走 ComicImageView.fetchAndDecryptBytes）
  @visibleForTesting
  static Future<Uint8List?> Function(String url)? debugOriginalLoaderOverride;

  /// 仅供单测注入：保存实现（默认走 ImageGallerySaver.saveImageBytes）
  @visibleForTesting
  static Future<ImageSaveResult> Function(Uint8List bytes, String baseName)?
      debugSaverOverride;

  /// 打开图片查看页。[gallery] 为当前页面所有图片地址（按页面顺序），
  /// 为空时只显示 [url] 单张；[url] 必在组内。
  static Future<void> open(
    BuildContext context, {
    required String url,
    List<String>? gallery,
    String title = '',
  }) {
    final clicked = url.trim();
    final urls = <String>[];
    final seen = <String>{};
    for (final raw in (gallery ?? const <String>[])) {
      final u = raw.trim();
      if (u.isNotEmpty && seen.add(u)) urls.add(u);
    }
    if (clicked.isNotEmpty && seen.add(clicked)) {
      urls.add(clicked);
    }
    if (urls.isEmpty) return Future<void>.value();
    final index = clicked.isEmpty ? 0 : urls.indexOf(clicked);
    AppLogSink.fire('[ImageViewer]',
        'open total=${urls.length} index=$index url=${_shortUrl(clicked)}');
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ImageViewerPage(
          images: urls,
          initialIndex: index < 0 ? 0 : index,
          title: title,
        ),
      ),
    );
  }

  static String _shortUrl(String u) {
    final base = u.split('@').first;
    return base.length > 110 ? base.substring(0, 110) : base;
  }

  @override
  State<ImageViewerPage> createState() => _ImageViewerPageState();
}

class _ImageViewerPageState extends State<ImageViewerPage> {
  late final PageController _pageController;
  late int _index;
  final Map<int, Uint8List> _originalBytes = <int, Uint8List>{};
  final Set<int> _saved = <int>{};
  int? _loadingOriginal;
  bool _zoomed = false;

  List<String> get _images => widget.images;

  @override
  void initState() {
    super.initState();
    _index = _images.isEmpty ? 0 : widget.initialIndex.clamp(0, _images.length - 1);
    _pageController = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _loadOriginal() async {
    final i = _index;
    if (_loadingOriginal != null || _originalBytes.containsKey(i)) return;
    setState(() => _loadingOriginal = i);
    Uint8List? bytes;
    try {
      final loader = ImageViewerPage.debugOriginalLoaderOverride;
      bytes = loader != null
          ? await loader(_images[i])
          : await ComicImageView.fetchAndDecryptBytes(rawImageUrl: _images[i]);
    } catch (e) {
      bytes = null;
      AppLogSink.fire('[ImageViewer]', 'original err index=$i $e');
    }
    if (!mounted) return;
    setState(() {
      _loadingOriginal = null;
      if (bytes != null && bytes.isNotEmpty) {
        _originalBytes[i] = bytes;
        AppLogSink.fire(
            '[ImageViewer]', 'original ok index=$i bytes=${bytes.length}');
      }
    });
    if (bytes == null || bytes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('原图加载失败，请稍后重试')),
      );
    }
  }

  Future<void> _saveCurrent() async {
    final i = _index;
    final bytes = _originalBytes[i];
    if (bytes == null || bytes.isEmpty || _saved.contains(i)) return;
    final saver = ImageViewerPage.debugSaverOverride;
    ImageSaveResult result;
    try {
      result = saver != null
          ? await saver(bytes, 'inkfolio')
          : await ImageGallerySaver.saveImageBytes(bytes, baseName: 'inkfolio');
    } catch (e) {
      result = ImageSaveResult(ok: false, error: '$e');
    }
    if (!mounted) return;
    if (result.ok) {
      setState(() => _saved.add(i));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已保存到相册')),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('保存失败：${result.error ?? '未知错误'}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = _images.length;
    final hasOriginal = _originalBytes.containsKey(_index);
    final loading = _loadingOriginal == _index;
    final saved = _saved.contains(_index);

    String actionLabel;
    IconData actionIcon = Icons.download_rounded;
    VoidCallback? action;
    if (!hasOriginal) {
      actionLabel = loading ? '加载中' : '原图';
      action = loading ? null : _loadOriginal;
    } else if (saved) {
      actionLabel = '已保存';
      actionIcon = Icons.check_rounded;
      action = null;
    } else {
      actionLabel = '保存';
      action = _saveCurrent;
    }

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(
          widget.title.isNotEmpty ? widget.title : '查看图片',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 16),
        ),
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: PageView.builder(
              controller: _pageController,
              physics: _zoomed
                  ? const NeverScrollableScrollPhysics()
                  : const PageScrollPhysics(),
              itemCount: total,
              onPageChanged: (i) => setState(() {
                _index = i;
                _zoomed = false;
              }),
              itemBuilder: (context, i) {
                final bytes = _originalBytes[i];
                return _ZoomableImage(
                  key: ValueKey<String>('image_page_$i'),
                  onZoomChanged: (zoomed) {
                    if (mounted && _index == i && _zoomed != zoomed) {
                      setState(() => _zoomed = zoomed);
                    }
                  },
                  child: bytes != null
                      ? _OriginalImageView(bytes: bytes)
                      : HikerImage(
                          imageUrl: _images[i],
                          fit: BoxFit.contain,
                          placeholder: const SizedBox(
                            width: 44,
                            height: 44,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white54,
                            ),
                          ),
                          errorWidget: const _LoadFailedView(),
                        ),
                );
              },
            ),
          ),
          Positioned(
            left: 16,
            bottom: 12,
            child: SafeArea(
              top: false,
              child: Text(
                '${_index + 1}/$total',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  shadows: [Shadow(color: Colors.black54, blurRadius: 6)],
                ),
              ),
            ),
          ),
          Positioned(
            right: 12,
            bottom: 4,
            child: SafeArea(
              top: false,
              child: _ViewerActionButton(
                label: actionLabel,
                icon: actionIcon,
                busy: loading,
                onPressed: action,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ZoomableImage extends StatefulWidget {
  final Widget child;
  final ValueChanged<bool> onZoomChanged;

  const _ZoomableImage({
    super.key,
    required this.child,
    required this.onZoomChanged,
  });

  @override
  State<_ZoomableImage> createState() => _ZoomableImageState();
}

class _ZoomableImageState extends State<_ZoomableImage> {
  final TransformationController _controller = TransformationController();
  bool _zoomed = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _reportZoom() {
    final scale = _controller.value.getMaxScaleOnAxis();
    final zoomed = scale > 1.02;
    if (zoomed != _zoomed) {
      if (mounted) setState(() => _zoomed = zoomed);
      widget.onZoomChanged(zoomed);
    }
  }

  @override
  Widget build(BuildContext context) {
    return InteractiveViewer(
      transformationController: _controller,
      minScale: 1,
      maxScale: 5,
      // 未放大时不抢横向手势，保证 PageView 左右滑动切图；放大后才允许拖动查看局部
      panEnabled: _zoomed,
      onInteractionUpdate: (_) => _reportZoom(),
      onInteractionEnd: (_) => _reportZoom(),
      child: SizedBox.expand(
        child: Center(child: widget.child),
      ),
    );
  }
}

class _OriginalImageView extends StatelessWidget {
  final Uint8List bytes;

  const _OriginalImageView({required this.bytes});

  @override
  Widget build(BuildContext context) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final screenW = MediaQuery.sizeOf(context).width;
    // 只限制解码宽度（保持长宽比），原图字节另存，不因显示缩放而损失清晰度
    final cacheW = (screenW * ratio).round().clamp(720, 4096);
    return Image.memory(
      bytes,
      fit: BoxFit.contain,
      cacheWidth: cacheW,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => const _LoadFailedView(),
    );
  }
}

class _LoadFailedView extends StatelessWidget {
  const _LoadFailedView();

  @override
  Widget build(BuildContext context) {
    return const Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.broken_image_outlined, color: Colors.white38, size: 46),
        SizedBox(height: 8),
        Text('图片加载失败', style: TextStyle(color: Colors.white54, fontSize: 13)),
      ],
    );
  }
}

class _ViewerActionButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool busy;
  final VoidCallback? onPressed;

  const _ViewerActionButton({
    required this.label,
    required this.icon,
    required this.busy,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: Colors.white,
        backgroundColor: Colors.white.withOpacity(enabled ? 0.18 : 0.08),
        disabledForegroundColor: Colors.white60,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        minimumSize: const Size(0, 36),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (busy)
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70),
            )
          else
            Icon(icon, size: 16),
          const SizedBox(width: 5),
          Text(label, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}
