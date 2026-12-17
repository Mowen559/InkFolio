import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/guide/feature_guide_anchor_registry.dart';
import '../../../core/guide/feature_guide_models.dart';
import 'feature_guide_bubble_card.dart';
part 'feature_spotlight_overlay_presentation.dart';

class _SpotlightSession {
  int index = 0;
  int preparedIndex = -1;
  bool preparing = true;
  Rect? targetRect;
}

class _FeatureGuideBackEntry extends PopEntry<Object?> {
  final VoidCallback onBack;
  @override
  final ValueNotifier<bool> canPopNotifier = ValueNotifier(false);

  _FeatureGuideBackEntry(this.onBack);

  @override
  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (!didPop) onBack();
  }

  void dispose() => canPopNotifier.dispose();
}

/// 聚光灯交互式引导控制器与遮罩宿主（支持挖孔点击穿透、脉冲指向、跨页置顶与小屏安全边界防溢出）
class FeatureSpotlightOverlay {
  FeatureSpotlightOverlay._();

  static OverlayEntry? _activeEntry;
  static OverlayState? _activeOverlay;
  static bool get isShowing => _activeEntry != null;

  /// 将当前激活的聚光灯遮罩重新置顶至新路由/新弹窗之上（保留当前步进进度）
  static void bringToFront() {
    final entry = _activeEntry;
    final overlay = _activeOverlay;
    if (entry == null || overlay == null || !overlay.mounted) return;
    entry.remove();
    overlay.insert(entry);
  }

  /// 关闭当前正在展示的引导遮罩
  static void dismiss() {
    _activeEntry?.remove();
    _activeEntry = null;
    _activeOverlay = null;
  }

  /// 展示聚光灯交互引导流
  static Future<bool> show(
    BuildContext context, {
    required List<FeatureGuideStep> steps,
    Future<void> Function(FeatureGuideStep step)? onPrepareStep,
    Future<void> Function(FeatureGuideStep step)? onQuickAction,
    Future<void> Function()? onCleanup,
    VoidCallback? onCompleted,
    VoidCallback? onSkipped,
    VoidCallback? onClosed,
  }) async {
    if (steps.isEmpty) return false;
    dismiss();

    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return false;

    final completer = Completer<bool>();
    final session = _SpotlightSession();
    var isFinishing = false;
    late OverlayEntry entry;

    Future<void> finish(bool completed) async {
      if (isFinishing) return;
      isFinishing = true;
      if (_activeEntry == entry) {
        entry.remove();
        _activeEntry = null;
        _activeOverlay = null;
      }
      if (onCleanup != null) {
        try {
          await onCleanup();
        } catch (_) {}
      }
      if (completed) {
        onCompleted?.call();
      } else {
        onSkipped?.call();
      }
      onClosed?.call();
      if (!completer.isCompleted) completer.complete(completed);
    }

    entry = OverlayEntry(
      builder: (_) => _SpotlightOverlayBody(
        session: session,
        steps: steps,
        onPrepareStep: onPrepareStep,
        onQuickAction: (step) async {
          await finish(false);
          await onQuickAction?.call(step);
        },
        onComplete: () => unawaited(finish(true)),
        onSkip: () => unawaited(finish(false)),
      ),
    );

    _activeOverlay = overlay;
    _activeEntry = entry;
    overlay.insert(entry);
    return completer.future;
  }
}

class _SpotlightOverlayBody extends StatefulWidget {
  final _SpotlightSession session;
  final List<FeatureGuideStep> steps;
  final Future<void> Function(FeatureGuideStep step)? onPrepareStep;
  final Future<void> Function(FeatureGuideStep step)? onQuickAction;
  final VoidCallback onComplete;
  final VoidCallback onSkip;

  const _SpotlightOverlayBody({
    required this.session,
    required this.steps,
    this.onPrepareStep,
    this.onQuickAction,
    required this.onComplete,
    required this.onSkip,
  });

  @override
  State<_SpotlightOverlayBody> createState() => _SpotlightOverlayBodyState();
}

class _SpotlightOverlayBodyState extends State<_SpotlightOverlayBody>
    with SingleTickerProviderStateMixin {
  final FocusScopeNode _focusScope =
      FocusScopeNode(debugLabel: 'feature-guide-scope');
  ModalRoute<dynamic>? _backGuardRoute;
  late final _FeatureGuideBackEntry _backEntry =
      _FeatureGuideBackEntry(widget.onSkip);
  late final AnimationController _pulseCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 950),
  )..repeat(reverse: true);
  int _resolveToken = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusScope.requestFocus();
      if (widget.session.preparedIndex == widget.session.index) {
        unawaited(_resolveRectOnly());
      } else {
        unawaited(_loadCurrentStep());
      }
    });
  }

  @override
  void dispose() {
    _backGuardRoute?.unregisterPopEntry(_backEntry);
    _backEntry.dispose();
    _pulseCtrl.dispose();
    _focusScope.dispose();
    super.dispose();
  }

  Future<Rect?> _resolveStepRect(FeatureGuideStep step) async {
    Rect? rect;
    if (step.anchorId != null) {
      rect = await FeatureGuideAnchorRegistry.instance
          .ensureVisibleAndResolveRect(step.anchorId!);
    }
    if ((rect == null || rect.isEmpty) && step.fallbackAnchorId != null) {
      rect = await FeatureGuideAnchorRegistry.instance
          .ensureVisibleAndResolveRect(step.fallbackAnchorId!);
    }
    return rect;
  }

  void _guardCurrentRoute() {
    final registry = FeatureGuideAnchorRegistry.instance;
    final route = registry.activeModalRoute ?? ModalRoute.of(context);
    if (identical(route, _backGuardRoute)) return;
    _backGuardRoute?.unregisterPopEntry(_backEntry);
    _backGuardRoute = route;
    _backGuardRoute?.registerPopEntry(_backEntry);
  }

  Future<void> _resolveRectOnly() async {
    final token = ++_resolveToken;
    final rect = await _resolveStepRect(widget.steps[widget.session.index]);
    if (!mounted || token != _resolveToken) return;
    setState(() {
      widget.session.targetRect = rect;
      widget.session.preparing = false;
    });
    _guardCurrentRoute();
  }

  Future<void> _loadCurrentStep() async {
    final token = ++_resolveToken;
    final idx = widget.session.index;
    widget.session.preparedIndex = idx;
    if (mounted) setState(() => widget.session.preparing = true);

    final step = widget.steps[idx];
    try {
      await widget.onPrepareStep?.call(step);
    } catch (_) {}
    if (!mounted || token != _resolveToken) return;

    final rect = await _resolveStepRect(step);
    if (!mounted || token != _resolveToken) return;
    setState(() {
      widget.session.targetRect = rect;
      widget.session.preparing = false;
    });
    _guardCurrentRoute();
  }

  void _goPrev() {
    if (widget.session.index <= 0) return;
    setState(() {
      widget.session.index--;
      widget.session.preparedIndex = -1;
    });
    unawaited(_loadCurrentStep());
  }

  void _goNext() {
    if (widget.session.index >= widget.steps.length - 1) {
      widget.onComplete();
      return;
    }
    setState(() {
      widget.session.index++;
      widget.session.preparedIndex = -1;
    });
    unawaited(_loadCurrentStep());
  }

  ({bool placeBelow, bool badgeBelow, double bubbleGap}) _computeLayout(
    Size screen,
    EdgeInsets safePadding,
    Rect? holeRect,
  ) {
    if (holeRect == null || holeRect.isEmpty) {
      return (placeBelow: true, badgeBelow: false, bubbleGap: 10.0);
    }
    const margin = 12.0;
    final availTop = holeRect.top - safePadding.top - margin;
    final availBottom =
        screen.height - safePadding.bottom - holeRect.bottom - margin;
    final placeBelow = availBottom >= 220 || availBottom >= availTop;
    final badgeBelow = placeBelow ? (availTop < 32) : (availBottom >= 32);
    final bubbleGap = (placeBelow && badgeBelow) || (!placeBelow && !badgeBelow)
        ? 34.0
        : 12.0;
    return (
      placeBelow: placeBelow,
      badgeBelow: badgeBelow,
      bubbleGap: bubbleGap
    );
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _guardCurrentRoute();
    });
    final step = widget.steps[widget.session.index];
    final mq = MediaQuery.of(context);
    final screen = mq.size;
    final safePadding = mq.padding + mq.viewInsets;
    final colors = Theme.of(context).colorScheme;
    final holeRect =
        widget.session.targetRect?.inflate(6).intersect(Offset.zero & screen);
    final allowHoleTap =
        holeRect != null && !holeRect.isEmpty && step.allowTargetTap;
    final layout = _computeLayout(screen, safePadding, holeRect);

    return FocusScope(
      node: _focusScope,
      autofocus: true,
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          widget.onSkip();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            child: AnimatedBuilder(
              animation: _pulseCtrl,
              builder: (_, __) => CustomPaint(
                size: screen,
                painter: _SpotlightHolePainter(
                  holeRect: holeRect,
                  scrimColor: Colors.black.withOpacity(0.66),
                  borderColor: colors.primary,
                  pulse: _pulseCtrl.value,
                ),
              ),
            ),
          ),
          ..._buildScrimHitBlockers(screen, allowHoleTap ? holeRect : null),
          if (allowHoleTap && step.advanceOnTargetTap)
            Positioned.fromRect(
              rect: holeRect,
              child: Listener(
                behavior: HitTestBehavior.translucent,
                onPointerUp: (_) {
                  Future<void>.delayed(const Duration(milliseconds: 180), () {
                    if (mounted && !widget.session.preparing) _goNext();
                  });
                },
              ),
            ),
          if (!widget.session.preparing &&
              holeRect != null &&
              !holeRect.isEmpty)
            _buildTargetPointerBadge(
                screen, safePadding, holeRect, step, colors,
                badgeBelow: layout.badgeBelow),
          if (!widget.session.preparing)
            _positionBubble(
              screen: screen,
              safePadding: safePadding,
              holeRect: holeRect,
              placeBelow: layout.placeBelow,
              gap: layout.bubbleGap,
              step: step,
            ),
        ],
      ),
    );
  }
}

class _SpotlightHolePainter extends CustomPainter {
  final Rect? holeRect;
  final Color scrimColor;
  final Color borderColor;
  final double pulse;

  _SpotlightHolePainter({
    required this.holeRect,
    required this.scrimColor,
    required this.borderColor,
    required this.pulse,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final full = Path()..addRect(Offset.zero & size);
    if (holeRect == null || holeRect!.isEmpty) {
      canvas.drawPath(full, Paint()..color = scrimColor);
      return;
    }
    final rrect = RRect.fromRectAndRadius(holeRect!, const Radius.circular(12));
    final overlayPath =
        Path.combine(PathOperation.difference, full, Path()..addRRect(rrect));
    canvas.drawPath(overlayPath, Paint()..color = scrimColor);

    canvas.drawRRect(
      rrect,
      Paint()
        ..color = borderColor.withOpacity(0.92)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2,
    );
    canvas.drawRRect(
      rrect.inflate(2.0 + pulse * 4.0),
      Paint()
        ..color = borderColor.withOpacity(0.45 * (1.0 - pulse * 0.65))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
  }

  @override
  bool shouldRepaint(covariant _SpotlightHolePainter old) =>
      old.holeRect != holeRect ||
      old.scrimColor != scrimColor ||
      old.borderColor != borderColor ||
      old.pulse != pulse;
}
