import 'package:flutter/material.dart';
import '../hiker_rich_text.dart';

/// 单行跑马灯标题：文字超出可用宽度时循环横向滚动，短标题保持静态省略显示。
/// 仅在文本/样式/宽度或 TickerMode 变化时同步动画，避免 build 期重复排回调与后台空转。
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
  String? _lastKey;
  double _lastTextWidth = 0;
  double _lastTextHeight = 0;
  bool _syncScheduled = false;

  String get _plainText => HikerRichText.getPlainText(widget.text).trim();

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

  void _scheduleSync(bool needs, double distance, bool tickerEnabled) {
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (!mounted) return;
      if (!needs) {
        if (_controller != null) setState(_disposeController);
        return;
      }
      if (_controller != null && (_distance - distance).abs() < 0.5) {
        if (tickerEnabled && !_controller!.isAnimating) _controller!.repeat();
        if (!tickerEnabled && _controller!.isAnimating) _controller!.stop();
        return;
      }
      final durationMs = (distance / widget.velocity * 1000).round().clamp(1200, 60000);
      _disposeController();
      _distance = distance;
      final ctrl = AnimationController(vsync: this, duration: Duration(milliseconds: durationMs));
      _controller = ctrl;
      if (tickerEnabled) ctrl.repeat();
      setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = _plainText;
    if (text.isEmpty) return const SizedBox.shrink();
    final style = widget.style;
    final tickerEnabled = TickerMode.of(context);
    final direction = Directionality.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth;
        final measureKey = '$text|${style.hashCode}|${direction.index}';
        if (_lastKey != measureKey) {
          final painter = TextPainter(
            text: TextSpan(text: text, style: style),
            maxLines: 1,
            textDirection: direction,
          )..layout();
          _lastTextWidth = painter.width;
          _lastTextHeight = painter.height;
          _lastKey = measureKey;
        }
        final needsMarquee = available.isFinite && available > 0 && _lastTextWidth > available + 0.5;
        final distance = _lastTextWidth + widget.gap;
        if (!needsMarquee) {
          if (_controller != null) _scheduleSync(false, 0, tickerEnabled);
          return Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: style);
        }
        final controller = _controller;
        if (controller == null || (_distance - distance).abs() >= 0.5 || controller.isAnimating != tickerEnabled) {
          _scheduleSync(true, distance, tickerEnabled);
        }
        if (controller == null) {
          return Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: style);
        }
        return ClipRect(
          child: SizedBox(
            height: _lastTextHeight,
            child: AnimatedBuilder(
              animation: controller,
              builder: (context, _) => Transform.translate(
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
              ),
            ),
          ),
        );
      },
    );
  }
}
