import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';

class DslV3StyleTokens {
  DslV3StyleTokens._();

  static const double mobileBreakpointDp = 768.0;

  static const Map<String, Color> _brandAccentSeeds = {
    'rose': Color(0xFFE11D48),
    'crimson': Color(0xFFDC2626),
    'indigo': Color(0xFF4F46E5),
    'ocean': Color(0xFF0284C7),
    'emerald': Color(0xFF059669),
    'amber': Color(0xFFD97706),
    'violet': Color(0xFF7C3AED),
  };

  static ThemeData applyBrandAccent(ThemeData base, String? brandAccent) {
    final seed = brandAccent != null ? _brandAccentSeeds[brandAccent] : null;
    if (seed == null) return base;
    final nextScheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: base.brightness,
    );
    return base.copyWith(colorScheme: nextScheme);
  }

  static Map<String, dynamic> resolveEffectiveStyle(BuildContext context, Map<String, dynamic> rawStyle) {
    if (rawStyle.isEmpty) return const {};
    final resp = rawStyle['responsive'];
    if (resp is! Map) return rawStyle;
    final isMobile = MediaQuery.sizeOf(context).width < mobileBreakpointDp;
    final bpKey = isMobile ? 'mobile' : 'desktop';
    final override = resp[bpKey];
    if (override is! Map) return rawStyle;
    return {...rawStyle, ...Map<String, dynamic>.from(override)}..remove('responsive');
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
    final hasFlex = children.any((c) => c.style['flex'] is num && (c.style['flex'] as num) > 0);
    if (!hasFlex) return null;
    final alignStr = '${props['align'] ?? 'center'}';
    final justStr = '${props['justify'] ?? 'start'}';
    return Row(
      crossAxisAlignment: alignStr == 'start'
          ? CrossAxisAlignment.start
          : alignStr == 'end'
              ? CrossAxisAlignment.end
              : alignStr == 'stretch'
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
          if (children[i].style['flex'] is num && (children[i].style['flex'] as num) > 0)
            Expanded(flex: (children[i].style['flex'] as num).toInt(), child: renderChild(children[i]))
          else
            renderChild(children[i]),
        ],
      ],
    );
  }

  static Widget wrapNodeStyle(BuildContext context, Map<String, dynamic> rawStyle, Widget child) {
    final s = resolveEffectiveStyle(context, rawStyle);
    if (s.isEmpty) return child;
    final theme = Theme.of(context);
    final surface = s['surface']?.toString();
    final border = s['border']?.toString();
    final pad = parseSpace(s['padding']);
    final margin = parseSpace(s['margin']);
    final radius = parseRadius(s['radius']);
    final minH = double.tryParse('${s['minHeight'] ?? ''}');
    final maxW = double.tryParse('${s['maxWidth'] ?? ''}');

    Color? bgColor;
    if (surface == 'subtle') {
      bgColor = theme.colorScheme.surfaceContainerHighest.withOpacity(0.45);
    } else if (surface == 'card') {
      bgColor = theme.colorScheme.surfaceContainerLow;
    } else if (surface == 'elevated') {
      bgColor = theme.colorScheme.surfaceContainerHigh;
    } else if (surface == 'glass') {
      bgColor = theme.colorScheme.surface.withOpacity(0.72);
    }

    BoxBorder? boxBorder;
    if (border == 'hairline') {
      boxBorder = Border.all(color: theme.dividerColor.withOpacity(0.6));
    } else if (border == 'accent') {
      boxBorder = Border.all(color: theme.colorScheme.primary.withOpacity(0.6));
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
        constraints: BoxConstraints(minHeight: minH ?? 0, maxWidth: maxW ?? double.infinity),
        child: out,
      );
    }
    if (margin != null && margin > 0) {
      out = Padding(padding: EdgeInsets.all(margin), child: out);
    }
    return out;
  }
}
