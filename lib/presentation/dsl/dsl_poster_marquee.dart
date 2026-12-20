import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../components/hiker_image.dart';
import 'dsl_media_experience_helpers.dart';

class DslPosterMarquee extends StatefulWidget {
  final List<Map<String, dynamic>> items;
  final Map<String, dynamic> props;

  const DslPosterMarquee({super.key, required this.items, required this.props});

  @override
  State<DslPosterMarquee> createState() => _DslPosterMarqueeState();
}

class _DslPosterMarqueeState extends State<DslPosterMarquee>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  ScrollPosition? _scrollPosition;
  bool _visible = true;
  bool _reduceMotion = false;
  bool _tickerEnabled = true;

  @override
  void initState() {
    super.initState();
    final seconds =
        _number(widget.props['cycleSeconds'], 52).clamp(16, 180).toInt();
    _controller =
        AnimationController(vsync: this, duration: Duration(seconds: seconds));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextPosition = Scrollable.maybeOf(context)?.position;
    if (nextPosition != _scrollPosition) {
      _scrollPosition?.removeListener(_updateVisibility);
      _scrollPosition = nextPosition;
      _scrollPosition?.addListener(_updateVisibility);
    }
    _reduceMotion = MediaQuery.of(context).disableAnimations ||
        widget.props['reduceMotion'] == true;
    _tickerEnabled = TickerMode.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateVisibility());
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant DslPosterMarquee oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.props['cycleSeconds'] != widget.props['cycleSeconds']) {
      _controller.duration = Duration(
          seconds:
              _number(widget.props['cycleSeconds'], 52).clamp(16, 180).toInt());
    }
    _reduceMotion = MediaQuery.of(context).disableAnimations ||
        widget.props['reduceMotion'] == true;
    _syncAnimation();
  }

  @override
  void dispose() {
    _scrollPosition?.removeListener(_updateVisibility);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _number(widget.props['rows'], 3).clamp(1, 4).toInt();
    final maxItems = _number(widget.props['maxItems'], 18).clamp(1, 18).toInt();
    final items =
        uniqueMediaRecordsByStableId(widget.items).take(maxItems).toList();
    final reduceMotion = MediaQuery.of(context).disableAnimations ||
        widget.props['reduceMotion'] == true;
    if (items.isEmpty) return _emptyRows(rows);
    return IgnorePointer(
      child: Opacity(
        opacity: .42,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var row = 0; row < rows; row++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: _buildRow(items, row.isOdd, reduceMotion),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildRow(
          List<Map<String, dynamic>> items, bool reverse, bool reduceMotion) =>
      LayoutBuilder(
        builder: (context, constraints) {
          const posterWidth = 66.0;
          final gap = 9.0;
          final trackWidth = (posterWidth + gap) * items.length;
          final copies = constraints.maxWidth.isFinite
              ? math
                  .max(2, (constraints.maxWidth / trackWidth).ceil() + 1)
                  .toInt()
              : 2;
          final track = Row(
            children: [
              for (var copy = 0; copy < copies; copy++)
                for (final item in items) ...[
                  _poster(item, posterWidth),
                  const SizedBox(width: 9),
                ],
            ],
          );
          return SizedBox(
            height: 94,
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.centerLeft,
                minWidth: 0,
                maxWidth: double.infinity,
                child: reduceMotion
                    ? SizedBox(width: trackWidth * copies, child: track)
                    : AnimatedBuilder(
                        animation: _controller,
                        builder: (_, child) {
                          final progress = reverse
                              ? 1 - _controller.value
                              : _controller.value;
                          return Transform.translate(
                              offset: Offset(-trackWidth * progress, 0),
                              child: child);
                        },
                        child:
                            SizedBox(width: trackWidth * copies, child: track),
                      ),
              ),
            ),
          );
        },
      );

  Widget _poster(Map<String, dynamic> item, double width) {
    final cover = '${item['cover'] ?? item['pic'] ?? item['img'] ?? ''}'.trim();
    return ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: SizedBox(
        width: width,
        height: 94,
        child: cover.isEmpty
            ? _posterFallback()
            : HikerImage(
                imageUrl: HikerImageUrl.promoteToUltraHd(cover),
                fit: BoxFit.cover),
      ),
    );
  }

  Widget _emptyRows(int rows) => Column(
        children: List.generate(
          rows,
          (index) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Container(
                height: 94,
                width: double.infinity,
                decoration: _posterDecoration()),
          ),
        ),
      );

  Widget _posterFallback() => DecoratedBox(
      decoration: _posterDecoration(), child: const SizedBox.expand());

  BoxDecoration _posterDecoration() => BoxDecoration(
        borderRadius: BorderRadius.circular(9),
        gradient: LinearGradient(
            colors: [Color(0xFF26314A), Color(0xFF141927).withOpacity(.75)]),
      );

  void _updateVisibility() {
    if (!mounted || widget.props['pauseWhenOffscreen'] != true) return;
    final render = context.findRenderObject();
    if (render is! RenderBox || !render.hasSize) {
      _visible = true;
    } else {
      final itemRect = render.localToGlobal(Offset.zero) & render.size;
      final screenSize = MediaQuery.sizeOf(context);
      final viewportRect = Offset.zero & screenSize;
      _visible = itemRect.overlaps(viewportRect);
    }
    _syncAnimation();
  }

  void _syncAnimation() {
    final canAnimate = !_reduceMotion &&
        _tickerEnabled &&
        (widget.props['pauseWhenOffscreen'] != true || _visible);
    if (canAnimate && !_controller.isAnimating) _controller.repeat();
    if (!canAnimate && _controller.isAnimating) _controller.stop();
  }

  int _number(dynamic value, int fallback) =>
      int.tryParse('$value') ?? fallback;
}
