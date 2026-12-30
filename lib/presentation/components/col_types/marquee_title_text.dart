import 'package:flutter/material.dart';
import '../hiker_rich_text.dart';

/// 单行跑马灯标题：文字超出可用宽度时循环横向滚动，短标题保持静态省略显示。
class MarqueeTitleText extends StatefulWidget {
  final String text;
  final TextStyle style;
  final double velocity;
  final double gap;

  const MarqueeTitleText({
    super.key,
    required this.text,
    required this.style,
    this.velocity = 36,
    this.gap = 32,
  });

  @override
  State<MarqueeTitleText> createState() => _MarqueeTitleTextState();
}

class _MarqueeTitleTextState extends State<MarqueeTitleText>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  double _distance = 0;
  double _textWidth = 0;
  double _availableWidth = 0;

  String get _plainText => HikerRichText.getPlainText(widget.text).trim();

  @override
  void didUpdateWidget(covariant MarqueeTitleText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text || oldWidget.style != widget.style) {
      _disposeController();
    }
  }

  @override
  void dispose() {
    _disposeController();
    super.dispose();
  }

  void _disposeController() {
    _controller?.stop();
    _controller?.dispose();
    _controller = null;
    _distance = 0;
  }

  void _syncAnimation() {
    if (!mounted) return;
    final needs = _plainText.isNotEmpty &&
        _availableWidth.isFinite &&
        _availableWidth > 0 &&
        _textWidth > _availableWidth + 0.5;
    if (!needs) {
      if (_controller != null) {
        setState(_disposeController);
      }
      return;
    }
    final distance = _textWidth + widget.gap;
    if (_controller != null && (_distance - distance).abs() < 0.5) return;
    final durationMs =
        (distance / widget.velocity * 1000).round().clamp(1200, 60000);
    _disposeController();
    _distance = distance;
    _controller = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: durationMs),
    )..repeat();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final text = _plainText;
    if (text.isEmpty) return const SizedBox.shrink();
    final style = widget.style;
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth;
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          maxLines: 1,
          textDirection: Directionality.of(context),
        )..layout();
        _textWidth = painter.width;
        _availableWidth = available;
        final needsMarquee =
            available.isFinite && available > 0 && _textWidth > available + 0.5;
        if (!needsMarquee) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _controller != null) _syncAnimation();
          });
          return Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            softWrap: false,
            style: style,
          );
        }
        WidgetsBinding.instance.addPostFrameCallback((_) => _syncAnimation());
        final controller = _controller;
        if (controller == null) {
          return Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            softWrap: false,
            style: style,
          );
        }
        return ClipRect(
          child: SizedBox(
            height: painter.height,
            child: AnimatedBuilder(
              animation: controller,
              builder: (context, _) {
                return Transform.translate(
                  offset: Offset(-controller.value * _distance, 0),
                  child: OverflowBox(
                    alignment: Alignment.centerLeft,
                    maxWidth: double.infinity,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(text, maxLines: 1, softWrap: false, style: style),
                        SizedBox(width: widget.gap),
                        Text(text, maxLines: 1, softWrap: false, style: style),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }
}
