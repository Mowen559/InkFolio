import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Owns the measured overlay in this scaffold, without global route references.
class TvFocusOverlay extends StatefulWidget {
  final Widget body, overlay;
  const TvFocusOverlay({super.key, required this.body, required this.overlay});
  @override
  State<TvFocusOverlay> createState() => _TvFocusOverlayState();
}

class _TvFocusOverlayState extends State<TvFocusOverlay> {
  final _overlay = GlobalKey();
  @override
  Widget build(BuildContext context) => Stack(children: [
        Positioned.fill(
            child: TvFocusViewport(overlay: _overlay, child: widget.body)),
        Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SizedBox(key: _overlay, child: widget.overlay)),
      ]);
}

/// A visible overlay is measured in the relevant scroll viewport's coordinates.
class TvFocusViewport extends InheritedWidget {
  final GlobalKey overlay;
  const TvFocusViewport(
      {super.key, required this.overlay, required super.child});
  static double obscuredTop(BuildContext context, RenderBox viewport) {
    final scope = context.getInheritedWidgetOfExactType<TvFocusViewport>();
    final object = scope?.overlay.currentContext?.findRenderObject();
    if (object is! RenderBox || !object.attached || !object.hasSize) return 0;
    final a = viewport.globalToLocal(object.localToGlobal(Offset.zero));
    final b = viewport.globalToLocal(
        object.localToGlobal(object.size.bottomRight(Offset.zero)));
    final rect = Rect.fromPoints(a, b);
    final bounds = viewport.paintBounds;
    if (rect.right <= bounds.left ||
        rect.left >= bounds.right ||
        rect.top > bounds.top + 24 ||
        rect.bottom <= bounds.top) return 0;
    return (rect.bottom - bounds.top + 8).clamp(0.0, bounds.height).toDouble();
  }

  @override
  bool updateShouldNotify(TvFocusViewport oldWidget) =>
      overlay != oldWidget.overlay;
}

/// Resolve the viewport owned by this scrollable, including SingleChildScrollView.
({RenderAbstractViewport viewport, RenderBox box})? focusViewport(
    RenderObject object, ScrollableState scroll) {
  final root = scroll.context.findRenderObject();
  ({RenderAbstractViewport viewport, RenderBox box})? result;
  RenderObject? current = object;
  while (current != null) {
    if (current is RenderAbstractViewport && current is RenderBox) {
      result = (viewport: current, box: current as RenderBox);
    }
    if (current == root) break;
    current = current.parent;
  }
  return result;
}
