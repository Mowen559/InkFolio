import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/player/player_interaction_math.dart';
import '../../../core/player/video_thumbnail_catalog.dart';
import '../../../core/player/video_thumbnail_cue.dart';

class PlayerSeekThumbnailPreview extends StatelessWidget {
  final VideoThumbnailCatalog catalog;
  final Duration position;
  final String timeLabel;
  final bool smallScreen;
  final double? aspectRatio;

  const PlayerSeekThumbnailPreview({
    super.key,
    required this.catalog,
    required this.position,
    required this.timeLabel,
    this.smallScreen = false,
    this.aspectRatio,
  });

  static double boxWidthFor({
    required bool smallScreen,
    required bool hasImage,
    VideoThumbnailRegion? region,
    double? aspectRatio,
  }) {
    if (!hasImage) return smallScreen ? 68.0 : 76.0;
    final maxWidth = smallScreen ? 124.0 : 160.0;
    final maxHeight = smallScreen ? 96.0 : 124.0;
    final effectiveRatio = (region != null && region.height > 0)
        ? region.width / region.height
        : aspectRatio;
    return PlayerInteractionMath.computePreviewBoxSize(
      maxWidth: maxWidth,
      maxHeight: maxHeight,
      aspectRatio: effectiveRatio,
    ).width;
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: catalog,
        builder: (context, _) {
          final cue = catalog.cueAt(position);
          final localPath = cue?.localPath;
          final hasImage = localPath != null && localPath.isNotEmpty;
          final maxWidth = smallScreen ? 124.0 : 160.0;
          final maxHeight = smallScreen ? 96.0 : 124.0;
          final region = cue?.region;
          final regionRatio = (region != null && region.height > 0)
              ? region.width / region.height
              : null;
          final boxSize = PlayerInteractionMath.computePreviewBoxSize(
            maxWidth: maxWidth,
            maxHeight: maxHeight,
            aspectRatio: regionRatio ?? aspectRatio,
          );
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (hasImage)
                ClipRRect(
                  borderRadius: BorderRadius.circular(5),
                  child: PlayerSeekThumbnailFrame(
                    key: const ValueKey('player-seek-thumbnail-image'),
                    path: localPath,
                    region: region,
                    maxWidth: maxWidth,
                    maxHeight: maxHeight,
                    fallbackSize: boxSize,
                  ),
                ),
              Container(
                margin: EdgeInsets.only(top: hasImage ? 3 : 0),
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black87,
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: Colors.white24),
                ),
                child: Text(
                  timeLabel,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          );
        },
      );
}

class PlayerSeekThumbnailFrame extends StatefulWidget {
  final String path;
  final VideoThumbnailRegion? region;
  final double maxWidth;
  final double maxHeight;
  final Size fallbackSize;

  const PlayerSeekThumbnailFrame({
    super.key,
    required this.path,
    required this.region,
    required this.maxWidth,
    required this.maxHeight,
    required this.fallbackSize,
  });

  @override
  State<PlayerSeekThumbnailFrame> createState() =>
      _PlayerSeekThumbnailFrameState();
}

class _PlayerSeekThumbnailFrameState extends State<PlayerSeekThumbnailFrame> {
  ui.Image? _image;
  ImageStream? _stream;
  late final ImageStreamListener _listener = ImageStreamListener((info, _) {
    if (mounted) setState(() => _image = info.image);
  }, onError: (error, _) {
    if (kDebugMode) {
      debugPrint(
        '[SeekThumbnail] preview image load failed (${error.runtimeType})',
      );
    }
  });

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolveImage();
  }

  @override
  void didUpdateWidget(covariant PlayerSeekThumbnailFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) _resolveImage();
  }

  void _resolveImage() {
    _stream?.removeListener(_listener);
    if (widget.path.isEmpty) {
      _image = null;
      _stream = null;
      return;
    }
    _stream = FileImage(File(widget.path))
        .resolve(createLocalImageConfiguration(context))
      ..addListener(_listener);
  }

  Size _effectiveSize() {
    final region = widget.region;
    if (region != null && region.width > 0 && region.height > 0) {
      return PlayerInteractionMath.computePreviewBoxSize(
        maxWidth: widget.maxWidth,
        maxHeight: widget.maxHeight,
        aspectRatio: region.width / region.height,
      );
    }
    final frame = _image;
    if (frame != null && frame.width > 0 && frame.height > 0) {
      return PlayerInteractionMath.computePreviewBoxSize(
        maxWidth: widget.maxWidth,
        maxHeight: widget.maxHeight,
        aspectRatio: frame.width / frame.height,
      );
    }
    return widget.fallbackSize;
  }

  @override
  Widget build(BuildContext context) {
    final size = _effectiveSize();
    return CustomPaint(
      key: const ValueKey('player-seek-thumbnail-frame'),
      size: size,
      painter: _ThumbnailCropPainter(_image, widget.region),
    );
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    super.dispose();
  }
}

class _ThumbnailCropPainter extends CustomPainter {
  final ui.Image? image;
  final VideoThumbnailRegion? region;

  const _ThumbnailCropPainter(this.image, this.region);

  @override
  void paint(Canvas canvas, Size size) {
    final frame = image;
    if (frame == null) return;
    final bounds = Rect.fromLTWH(
      0,
      0,
      frame.width.toDouble(),
      frame.height.toDouble(),
    );
    final requested = region?.rect ?? bounds;
    if (requested.left < 0 ||
        requested.top < 0 ||
        requested.right > bounds.right ||
        requested.bottom > bounds.bottom) return;
    final fitted = applyBoxFit(BoxFit.contain, requested.size, size);
    final dest = Alignment.center.inscribe(fitted.destination, Offset.zero & size);
    canvas.drawImageRect(
      frame,
      requested,
      dest,
      Paint()..filterQuality = FilterQuality.low,
    );
  }

  @override
  bool shouldRepaint(covariant _ThumbnailCropPainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.region != region;
}
