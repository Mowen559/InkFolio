part of 'feature_spotlight_overlay.dart';

extension _SpotlightOverlayPresentation on _SpotlightOverlayBodyState {
  /// 四象限遮罩拦截器：拦截挖孔外的背景点击，孔内留空以透传真实按钮点击
  List<Widget> _buildScrimHitBlockers(Size screen, Rect? openHole) {
    Widget blocker() =>
        GestureDetector(behavior: HitTestBehavior.opaque, onTap: () {});
    if (openHole == null) return [Positioned.fill(child: blocker())];
    return [
      if (openHole.top > 0)
        Positioned(
            left: 0, top: 0, right: 0, height: openHole.top, child: blocker()),
      if (openHole.bottom < screen.height)
        Positioned(
            left: 0,
            top: openHole.bottom,
            right: 0,
            bottom: 0,
            child: blocker()),
      if (openHole.left > 0)
        Positioned(
            left: 0,
            top: openHole.top,
            width: openHole.left,
            height: openHole.height,
            child: blocker()),
      if (openHole.right < screen.width)
        Positioned(
            left: openHole.right,
            top: openHole.top,
            right: 0,
            height: openHole.height,
            child: blocker()),
    ];
  }

  Widget _buildTargetPointerBadge(
    Size screen,
    EdgeInsets safePadding,
    Rect holeRect,
    FeatureGuideStep step,
    ColorScheme colors, {
    required bool badgeBelow,
  }) {
    final hint = step.targetHint ?? (step.allowTargetTap ? '点亮按钮可点击' : '重点区域');
    final rawTop = badgeBelow ? (holeRect.bottom + 4) : (holeRect.top - 26);
    final top = rawTop
        .clamp(
            safePadding.top + 4,
            math.max(
                safePadding.top + 4, screen.height - safePadding.bottom - 30))
        .toDouble();
    final maxW = math.max(120.0, screen.width - safePadding.horizontal - 20);
    final left = holeRect.left
        .clamp(
            safePadding.left + 8,
            math.max(
                safePadding.left + 8, screen.width - safePadding.right - 168))
        .toDouble();

    return Positioned(
      top: top,
      left: left,
      child: IgnorePointer(
        child: Material(
          color: Colors.transparent,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxW),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: colors.primary,
                borderRadius: BorderRadius.circular(12),
                boxShadow: const [
                  BoxShadow(
                      color: Colors.black38,
                      blurRadius: 6,
                      offset: Offset(0, 2))
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                      badgeBelow
                          ? Icons.arrow_upward_rounded
                          : Icons.arrow_downward_rounded,
                      size: 12,
                      color: colors.onPrimary),
                  const SizedBox(width: 3),
                  Flexible(
                    child: Text(
                      hint,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: colors.onPrimary),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _positionBubble({
    required Size screen,
    required EdgeInsets safePadding,
    required Rect? holeRect,
    required bool placeBelow,
    required double gap,
    required FeatureGuideStep step,
  }) {
    const margin = 10.0;
    final leftBound = safePadding.left + margin;
    final rightBound = safePadding.right + margin;
    final topBound = safePadding.top + margin;
    final bottomBound = safePadding.bottom + margin;
    final cardWidth =
        math.min(348.0, math.max(220.0, screen.width - leftBound - rightBound));

    Widget buildCard(double maxH) => FeatureGuideBubbleCard(
          step: step,
          currentIndex: widget.session.index,
          totalCount: widget.steps.length,
          maxCardHeight: maxH,
          onPrevious: widget.session.index > 0 ? _goPrev : null,
          onNext: _goNext,
          onSkip: widget.onSkip,
          onQuickAction:
              step.quickAction != null && widget.onQuickAction != null
                  ? () => widget.onQuickAction!(step)
                  : null,
        );

    final usableH = math.max(160.0, screen.height - topBound - bottomBound);
    if (holeRect == null ||
        holeRect.isEmpty ||
        holeRect.height > usableH * 0.56) {
      return Positioned(
        top: topBound,
        bottom: bottomBound,
        left: leftBound,
        right: rightBound,
        child: Align(
            alignment: Alignment.bottomCenter,
            child: buildCard(usableH * 0.62)),
      );
    }

    final availBelow = (screen.height - bottomBound) - (holeRect.bottom + gap);
    final availAbove = (holeRect.top - gap) - topBound;
    if (availBelow < 165 && availAbove < 165) {
      return Positioned(
        top: topBound,
        bottom: bottomBound,
        left: leftBound,
        right: rightBound,
        child: Align(
            alignment: Alignment.bottomCenter,
            child: buildCard(usableH * 0.58)),
      );
    }

    final double leftAnchor = (holeRect.center.dx - cardWidth / 2)
        .clamp(
          leftBound,
          math.max(leftBound, screen.width - rightBound - cardWidth),
        )
        .toDouble();

    if (placeBelow) {
      final topPos = (holeRect.bottom + gap)
          .clamp(topBound, screen.height - bottomBound - 160)
          .toDouble();
      final maxH = math.max(160.0, (screen.height - bottomBound) - topPos);
      return Positioned(
        top: topPos,
        bottom: bottomBound,
        left: leftAnchor,
        width: cardWidth,
        child: Align(alignment: Alignment.topCenter, child: buildCard(maxH)),
      );
    }

    final bottomPos = (screen.height - holeRect.top + gap)
        .clamp(bottomBound, screen.height - topBound - 160)
        .toDouble();
    final maxH = math.max(160.0, (screen.height - topBound) - bottomPos);
    return Positioned(
      top: topBound,
      bottom: bottomPos,
      left: leftAnchor,
      width: cardWidth,
      child: Align(alignment: Alignment.bottomCenter, child: buildCard(maxH)),
    );
  }
}
