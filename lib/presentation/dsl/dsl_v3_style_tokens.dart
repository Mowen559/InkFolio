import 'package:flutter/material.dart';
import '../../core/device/deep_breakpoints.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../theme/deep_ui_tokens.dart';
import 'dsl_floating_capsule_shell.dart';

class DslV3StyleTokens {
  DslV3StyleTokens._();

  static ThemeData applyBrandAccent(ThemeData base, String? brandAccent) {
    final seed = brandAccent != null ? DeepUiTokens.brandAccentSeeds[brandAccent] : null;
    if (seed == null) return base;
    final nextScheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: base.brightness,
    );
    final currentTokens = base.extension<DeepUiTokens>() ??
        DeepUiTokens.fromAppearance(brightness: base.brightness, accent: base.colorScheme.primary);
    final updatedTokens = DeepUiTokens.fromAppearance(
      brightness: base.brightness,
      accent: seed,
      liquidGlass: currentTokens.liquidGlass,
      hasWallpaper: currentTokens.hasWallpaper,
    );
    return base.copyWith(colorScheme: nextScheme, extensions: [updatedTokens]);
  }

  static Map<String, dynamic> buildEnvScope(BuildContext context) {
    return DeepBreakpoints.buildEnvScope(MediaQuery.sizeOf(context).width);
  }

  static Map<String, dynamic> resolveEffectiveStyle(
      BuildContext context, Map<String, dynamic> rawStyle, {double? availableWidth}) {
    final width = availableWidth ?? MediaQuery.sizeOf(context).width;
    return DeepBreakpoints.resolveResponsiveStyle(
      availableWidth: width,
      rawStyle: rawStyle,
    );
  }

  static double? parseSpace(dynamic raw) {
    if (raw is num) return raw.toDouble();
    switch (raw?.toString()) {
      case 'none':
        return 0;
      case 'xs':
        return 4;
      case 'sm':
        return 8;
      case 'md':
        return 12;
      case 'lg':
        return 16;
      case 'xl':
        return 24;
      default:
        return double.tryParse('${raw ?? ''}');
    }
  }

  static double parseRadius(dynamic raw) {
    switch (raw?.toString()) {
      case 'none':
        return 0;
      case 'sm':
        return 6;
      case 'md':
        return 10;
      case 'lg':
        return 14;
      case 'pill':
        return 999;
      default:
        return 10;
    }
  }

  static Alignment resolveStackAlignment(String? anchor) {
    switch (anchor) {
      case 'topCenter':
        return Alignment.topCenter;
      case 'topRight':
        return Alignment.topRight;
      case 'centerLeft':
        return Alignment.centerLeft;
      case 'center':
        return Alignment.center;
      case 'centerRight':
        return Alignment.centerRight;
      case 'bottomLeft':
        return Alignment.bottomLeft;
      case 'bottomCenter':
        return Alignment.bottomCenter;
      case 'bottomRight':
        return Alignment.bottomRight;
      case 'bottomOverlay':
        return Alignment.bottomCenter;
      case 'topLeft':
      default:
        return Alignment.topLeft;
    }
  }

  static Widget buildAnchoredStackChild({
    required DeepNodeDefinition child,
    required int index,
    required String defaultAlign,
    required double inset,
    required Widget built,
  }) {
    if (child.type == 'BottomSheet') return Positioned.fill(child: built);
    final anchor = (child.style['anchor'] ?? child.props['anchor'])?.toString();
    if (index == 0 && anchor == null) return built;
    if (anchor == 'bottomOverlay') {
      return Positioned(left: 0, right: 0, bottom: 0, child: built);
    }
    if (anchor != null) {
      return Align(
        alignment: resolveStackAlignment(anchor),
        child: Padding(padding: EdgeInsets.all(inset), child: built),
      );
    }
    return Positioned(
      top: defaultAlign.startsWith('top') ? inset : null,
      bottom: defaultAlign.startsWith('bottom') ? inset : null,
      left: defaultAlign.endsWith('Left') ? inset : null,
      right: defaultAlign.endsWith('Right') ? inset : null,
      child: built,
    );
  }

  static Widget? buildFlexRowIfNeeded({
    required List<DeepNodeDefinition> children,
    required Map<String, dynamic> props,
    required double gap,
    required Widget Function(DeepNodeDefinition c) renderChild,
  }) {
    final hasFlex = children
        .any((c) => c.style['flex'] is num && (c.style['flex'] as num) > 0);
    if (!hasFlex) return null;
    final nonFlexCount = children
        .where((c) => !(c.style['flex'] is num && (c.style['flex'] as num) > 0))
        .length;
    final wrapThreshold =
        (nonFlexCount * 110.0).clamp(DeepBreakpoints.compactMax, 1120.0);
    final alignStr = '${props['align'] ?? 'center'}';
    final justStr = '${props['justify'] ?? 'start'}';
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.hasBoundedWidth &&
            nonFlexCount >= 3 &&
            constraints.maxWidth < wrapThreshold) {
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            alignment: justStr == 'between'
                ? WrapAlignment.spaceBetween
                : justStr == 'center'
                    ? WrapAlignment.center
                    : justStr == 'end'
                        ? WrapAlignment.end
                        : WrapAlignment.start,
            crossAxisAlignment: alignStr == 'start'
                ? WrapCrossAlignment.start
                : alignStr == 'end'
                    ? WrapCrossAlignment.end
                    : WrapCrossAlignment.center,
            children: [
              for (final child in children)
                if (child.style['flex'] is num &&
                    (child.style['flex'] as num) > 0)
                  SizedBox(
                      width: constraints.maxWidth, child: renderChild(child))
                else
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: constraints.maxWidth),
                    child: renderChild(child),
                  ),
            ],
          );
        }
        final boundedMainAxis = constraints.hasBoundedWidth;
        final boundedCrossAxis = constraints.hasBoundedHeight;
        return Row(
          crossAxisAlignment: alignStr == 'start'
              ? CrossAxisAlignment.start
              : alignStr == 'end'
                  ? CrossAxisAlignment.end
                  : alignStr == 'stretch' && boundedCrossAxis
                      ? CrossAxisAlignment.stretch
                      : CrossAxisAlignment.center,
          mainAxisAlignment: justStr == 'between'
              ? MainAxisAlignment.spaceBetween
              : justStr == 'center'
                  ? MainAxisAlignment.center
                  : justStr == 'end'
                      ? MainAxisAlignment.end
                      : MainAxisAlignment.start,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0 && gap > 0) SizedBox(width: gap),
              if (boundedMainAxis &&
                  children[i].style['flex'] is num &&
                  (children[i].style['flex'] as num) > 0)
                Expanded(
                    flex: (children[i].style['flex'] as num).toInt(),
                    child: renderChild(children[i]))
              else
                renderChild(children[i]),
            ],
          ],
        );
      },
    );
  }

  static bool containsViewportWebEmbed(DeepNodeDefinition node) {
    if (node.type == 'WebEmbed') {
      final hasFlex =
          node.style['flex'] is num && (node.style['flex'] as num) > 0;
      if (node.props['fullViewport'] == true || hasFlex) return true;
    }
    if (node.thenChild != null && containsViewportWebEmbed(node.thenChild!)) {
      return true;
    }
    if (node.elseChild != null && containsViewportWebEmbed(node.elseChild!)) {
      return true;
    }
    if (node.defaultCase != null &&
        containsViewportWebEmbed(node.defaultCase!)) {
      return true;
    }
    if (node.cases.values.any(containsViewportWebEmbed)) return true;
    return node.children.any(containsViewportWebEmbed);
  }

  static Widget buildColumn({
    required List<DeepNodeDefinition> children,
    required Map<String, dynamic> props,
    required bool boundedViewport,
    required Widget Function(DeepNodeDefinition c) renderChild,
    bool overlayFloatingTop = false,
  }) {
    final gap = double.tryParse('${props['gap'] ?? 0}') ?? 0;
    final items = <({DeepNodeDefinition node, Widget widget, int flex})>[];
    for (final c in children) {
      final w = renderChild(c);
      if (w is SizedBox &&
          w.child == null &&
          (w.width ?? 0) <= 0 &&
          (w.height ?? 0) <= 0) continue;
      final flexNum =
          c.style['flex'] is num ? (c.style['flex'] as num).toInt() : 0;
      final isFlex =
          boundedViewport && (flexNum > 0 || containsViewportWebEmbed(c));
      items.add(
          (node: c, widget: w, flex: isFlex ? (flexNum > 0 ? flexNum : 1) : 0));
    }
    final hasAnyFlex = items.any((e) => e.flex > 0);
    if (overlayFloatingTop &&
        !hasAnyFlex &&
        items.length >= 2 &&
        items.first.widget is DslFloatingTopTag) {
      final body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 1; i < items.length; i++) ...[
            if (i > 1 && gap > 0) SizedBox(height: gap),
            items[i].widget,
          ],
        ],
      );
      return DslFloatingTopOverlayColumn(
        floatingTop: (items.first.widget as DslFloatingTopTag).child,
        body: body,
      );
    }
    Widget col = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: hasAnyFlex ? MainAxisSize.max : MainAxisSize.min,
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0 && gap > 0) SizedBox(height: gap),
          if (items[i].flex > 0)
            Expanded(flex: items[i].flex, child: items[i].widget)
          else
            items[i].widget,
        ],
      ],
    );
    final maxW = double.tryParse('${props['maxWidth'] ?? ''}');
    if (maxW != null) {
      col = ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxW), child: col);
    }
    if (props['scrollable'] == true && !hasAnyFlex) {
      col = SingleChildScrollView(child: col);
    }
    return props['centered'] == true ? Center(child: col) : col;
  }

  static Widget wrapNodeStyle(
      BuildContext context, Map<String, dynamic> rawStyle, Widget child) {
    final hasResponsive = rawStyle['responsive'] is Map;
    if (!hasResponsive) {
      return _applyResolvedStyle(context, rawStyle, child);
    }
    return LayoutBuilder(
      builder: (ctx, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(ctx).width;
        final s = resolveEffectiveStyle(ctx, rawStyle, availableWidth: width);
        return _applyResolvedStyle(ctx, s, child);
      },
    );
  }

  static Widget _applyResolvedStyle(
      BuildContext context, Map<String, dynamic> s, Widget child) {
    if (s.isEmpty) return child;
    final tokens = DeepUiTokens.of(context);
    final surface = s['surface']?.toString();
    final border = s['border']?.toString();
    final pad = parseSpace(s['padding']);
    final margin = parseSpace(s['margin']);
    final radius = s['radius'] != null ? parseRadius(s['radius']) : tokens.radiusMd;
    final minH = double.tryParse('${s['minHeight'] ?? ''}');
    final maxW = double.tryParse('${s['maxWidth'] ?? ''}');

    Color? bgColor;
    if (surface == 'subtle') {
      bgColor = tokens.surfaceSubtle;
    } else if (surface == 'card') {
      bgColor = tokens.surface;
    } else if (surface == 'elevated') {
      bgColor = tokens.surfaceElevated;
    } else if (surface == 'glass') {
      bgColor = tokens.surface.withOpacity(tokens.glassOpacity);
    }

    BoxBorder? boxBorder;
    if (border == 'hairline') {
      boxBorder = Border.all(color: tokens.borderSubtle, width: 0.8);
    } else if (border == 'accent') {
      boxBorder = Border.all(color: tokens.borderStrong, width: 1.0);
    }

    Widget out = child;
    if (bgColor != null || boxBorder != null || pad != null) {
      out = Container(
        padding: pad != null ? EdgeInsets.all(pad) : null,
        decoration: BoxDecoration(
          color: bgColor,
          border: boxBorder,
          borderRadius: BorderRadius.circular(radius),
        ),
        child: out,
      );
    }
    if (minH != null || maxW != null) {
      out = ConstrainedBox(
        constraints: BoxConstraints(
            minHeight: minH ?? 0, maxWidth: maxW ?? double.infinity),
        child: out,
      );
    }
    if (margin != null && margin > 0) {
      out = Padding(padding: EdgeInsets.all(margin), child: out);
    }
    return out;
  }

  /// 容器优先的分栏布局（基于自身 `LayoutBuilder` 宽度决定横向分栏或纵向堆叠）。
  static Widget buildContainerSplitRow({
    required double gap,
    required List<int> ratios,
    required List<Widget> children,
  }) {
    return LayoutBuilder(
      builder: (ctx, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(ctx).width;
        if (DeepBreakpoints.canSplitColumns(width) && children.length >= 2) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) SizedBox(width: gap),
                Expanded(
                  flex: i < ratios.length && ratios[i] > 0 ? ratios[i] : 50,
                  child: children[i],
                ),
              ],
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) SizedBox(height: gap),
              children[i],
            ],
          ],
        );
      },
    );
  }

  /// 容器优先的 Bento 面板布局（基于自身可用宽度自适应单列/多列）。
  static Widget buildContainerBentoBoard({
    required double gap,
    required int preferredColumns,
    required List<Widget> children,
  }) {
    return LayoutBuilder(
      builder: (ctx, c) {
        final width =
            c.maxWidth.isFinite ? c.maxWidth : MediaQuery.sizeOf(ctx).width;
        final cols = DeepBreakpoints.canSplitColumns(width)
            ? preferredColumns.clamp(1, 4)
            : 1;
        if (cols == 1) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) SizedBox(height: gap),
                children[i],
              ],
            ],
          );
        }
        final cellW =
            ((width - gap * (cols - 1)) / cols).clamp(120.0, double.infinity);
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final child in children) SizedBox(width: cellW, child: child),
          ],
        );
      },
    );
  }
}
