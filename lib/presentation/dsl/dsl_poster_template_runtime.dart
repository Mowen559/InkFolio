import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:skeletonizer/skeletonizer.dart';
import '../../core/dsl/dsl_expression_and_extractors.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/tv_focusable_card.dart';
import '../theme/deep_ui_tokens.dart';
import 'dsl_atomic_and_cards.dart';
import 'dsl_clean_poster_card.dart';
import 'dsl_v3_style_tokens.dart';

/// L2 海报卡片统一可覆写视觉参数（从 `props` 与 `node.style` 安全解析）。
@immutable
class DslPosterStyleConfig {
  final double aspectRatio;
  final double radius;
  final double maskHeight;
  final String badgeAnchor;
  final bool showBorder;
  final String motionPreset;
  final bool isSkeleton;

  const DslPosterStyleConfig({
    required this.aspectRatio,
    required this.radius,
    required this.maskHeight,
    required this.badgeAnchor,
    required this.showBorder,
    required this.motionPreset,
    required this.isSkeleton,
  });

  factory DslPosterStyleConfig.resolve({
    required DeepUiTokens tokens,
    required DeepNodeDefinition node,
    required Map<String, dynamic> props,
    required double defaultRatio,
    double? defaultRadius,
    double defaultMaskHeight = 44.0,
  }) {
    final merged = <String, dynamic>{...node.style, ...props};
    final ratio = _parseRatio(merged['aspectRatio'], defaultRatio);
    final radius = _parseDouble(merged['radius'] ?? merged['radiusCard'])?.clamp(0.0, 28.0) ??
        (defaultRadius ?? tokens.radiusCard);
    final maskHeight =
        _parseDouble(merged['maskHeight'])?.clamp(0.0, 220.0) ?? defaultMaskHeight;
    final badgeAnchor = '${merged['badgeAnchor'] ?? 'bottomLeft'}'.trim();
    final showBorder = merged['showBorder'] != false;
    final motionPreset = '${merged['motionPreset'] ?? 'subtle'}'.trim();
    final isSkeleton = merged['loading'] == true || merged['skeleton'] == true;

    return DslPosterStyleConfig(
      aspectRatio: ratio,
      radius: radius,
      maskHeight: maskHeight,
      badgeAnchor: badgeAnchor,
      showBorder: showBorder,
      motionPreset: motionPreset,
      isSkeleton: isSkeleton,
    );
  }

  static double _parseRatio(dynamic raw, double fallback) {
    if (raw == null) return fallback;
    if (raw is num && raw > 0.2 && raw < 5.0) return raw.toDouble();
    final text = '$raw'.trim();
    if (text.contains(':')) {
      final parts = text.split(':');
      if (parts.length == 2) {
        final w = double.tryParse(parts[0].trim());
        final h = double.tryParse(parts[1].trim());
        if (w != null && h != null && h > 0) {
          return (w / h).clamp(0.2, 5.0);
        }
      }
    }
    final parsed = double.tryParse(text);
    if (parsed != null && parsed > 0.2 && parsed < 5.0) return parsed;
    return fallback;
  }

  static double? _parseDouble(dynamic raw) {
    if (raw == null) return null;
    if (raw is num) return raw.toDouble();
    switch ('$raw'.trim()) {
      case 'none':
        return 0.0;
      case 'sm':
        return 8.0;
      case 'md':
        return 12.0;
      case 'lg':
        return 18.0;
      case 'xl':
        return 24.0;
      default:
        return double.tryParse('$raw');
    }
  }
}

/// L3 自由海报模板预解析缓存与安全白盒渲染引擎。
class DslPosterTemplateRuntime {
  DslPosterTemplateRuntime._();

  static const Set<String> allowedPrimitives = {
    'Box',
    'Container',
    'Stack',
    'Row',
    'Column',
    'Image',
    'Text',
    'Badge',
    'Icon',
    'Spacer',
    'Padding',
  };

  static const int maxTemplateDepth = 6;
  static const int maxTemplateNodes = 48;
  static final Map<int, bool> _validationCache = <int, bool>{};

  /// 一次性校验并缓存自定义海报模板结构，防止列表滚动重复校验与深度越界。
  static bool isValidTemplate(DeepNodeDefinition template) {
    final key = identityHashCode(template);
    final cached = _validationCache[key];
    if (cached != null) return cached;

    var count = 0;
    bool walk(DeepNodeDefinition n, int depth) {
      count++;
      if (depth > maxTemplateDepth || count > maxTemplateNodes) return false;
      if (!allowedPrimitives.contains(n.type)) return false;
      for (final child in n.children) {
        if (!walk(child, depth + 1)) return false;
      }
      return true;
    }

    final ok = walk(template, 1);
    if (_validationCache.length > 256) _validationCache.clear();
    _validationCache[key] = ok;
    return ok;
  }

  /// 包装统一入场微交互与骨架占位态。
  static Widget wrapCardEffects({
    required Widget child,
    required DslPosterStyleConfig style,
    required int index,
  }) {
    Widget out = child;
    if (style.isSkeleton) {
      out = Skeletonizer(enabled: true, child: out);
    }
    if (style.motionPreset == 'lift') {
      return out
          .animate()
          .fadeIn(duration: 240.ms, curve: Curves.easeOutCubic)
          .moveY(begin: 8, end: 0, duration: 240.ms, curve: Curves.easeOutCubic);
    }
    if (style.motionPreset == 'subtle') {
      return out.animate().fadeIn(duration: 200.ms, curve: Curves.easeOutCubic);
    }
    return out;
  }

  /// 渲染 L3 自定义海报模板；模板非法、缺关键配置或异常时自动安全回退到 `DslCleanPosterCard`。
  static Widget buildCustomPoster({
    required BuildContext context,
    required DeepNodeDefinition node,
    required Map<String, dynamic> props,
    required Map<String, dynamic> record,
    required int index,
    required DslActionCallback onTrigger,
    DeepNodeDefinition? explicitTemplate,
  }) {
    final template = explicitTemplate ?? _tryParseTemplateProp(props['template']);
    if (template == null || !isValidTemplate(template)) {
      if (kDebugMode && template != null) {
        debugPrint('[DslPosterTemplateRuntime] 模板校验未通过，已回退默认海报卡');
      }
      return DslCleanPosterCard(
        node: node,
        props: props,
        record: record,
        index: index,
        onTrigger: onTrigger,
      );
    }

    try {
      final tokens = DeepUiTokens.of(context);
      final cfg = DslPosterStyleConfig.resolve(
        tokens: tokens,
        node: node,
        props: props,
        defaultRatio: 2 / 3,
      );
      final rendered = _renderNode(context, template, record, tokens);
      final card = TvFocusable(
        scaleMultiplier: 1.035,
        borderRadius: BorderRadius.circular(cfg.radius),
        onTap: () => onTrigger(node.onClick, item: record, index: index),
        child: Container(
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: BorderRadius.circular(cfg.radius),
            border: cfg.showBorder
                ? Border.all(color: tokens.borderSubtle, width: 0.8)
                : null,
            boxShadow: [
              BoxShadow(
                color: tokens.shadowColor,
                blurRadius: tokens.shadowCardBlur,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: rendered,
        ),
      );
      return wrapCardEffects(child: card, style: cfg, index: index);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[DslPosterTemplateRuntime] 模板渲染异常($e)，回退默认海报卡');
      }
      return DslCleanPosterCard(
        node: node,
        props: props,
        record: record,
        index: index,
        onTrigger: onTrigger,
      );
    }
  }

  static DeepNodeDefinition? _tryParseTemplateProp(dynamic raw) {
    if (raw is DeepNodeDefinition) return raw;
    if (raw is Map) {
      try {
        return DeepNodeDefinition.fromJson(Map<String, dynamic>.from(raw));
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  static Map<String, dynamic> _bindProps(
    Map<String, dynamic> raw,
    Map<String, dynamic> record,
  ) {
    final evaluated = DslExpressionAndExtractors.evaluate(raw, {'item': record});
    return evaluated is Map ? Map<String, dynamic>.from(evaluated) : raw;
  }

  static Widget _renderNode(
    BuildContext context,
    DeepNodeDefinition n,
    Map<String, dynamic> record,
    DeepUiTokens tokens,
  ) {
    final p = _bindProps(n.props, record);
    switch (n.type) {
      case 'Image':
        final src = '${p['src'] ?? p['cover'] ?? record['cover'] ?? record['pic'] ?? ''}'.trim();
        final referer = '${p['referer'] ?? record['referer'] ?? ''}'.trim();
        final ratio = DslPosterStyleConfig._parseRatio(p['ratio'] ?? p['aspectRatio'], 2 / 3);
        return AspectRatio(
          aspectRatio: ratio,
          child: DslAtomicAndCards.buildNetworkOrPlaceholderImage(
            src,
            ratio: ratio,
            fallbackReferer: referer.isNotEmpty ? referer : null,
          ),
        );
      case 'Text':
        final isMuted = p['tone'] == 'muted';
        final onDark = p['tone'] == 'light';
        return Text(
          '${p['text'] ?? ''}',
          maxLines: int.tryParse('${p['maxLines'] ?? 2}') ?? 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: double.tryParse('${p['fontSize'] ?? 13}') ?? 13,
            fontWeight: p['weight'] == 'bold' ? FontWeight.w700 : FontWeight.w500,
            color: onDark
                ? Colors.white
                : (isMuted ? tokens.textMuted : tokens.textPrimary),
          ),
        );
      case 'Badge':
        final txt = '${p['text'] ?? ''}'.trim();
        if (txt.isEmpty) return const SizedBox.shrink();
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: tokens.accentSoft,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: tokens.borderStrong, width: 0.6),
          ),
          child: Text(
            txt,
            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: tokens.accent),
          ),
        );
      case 'Icon':
        final iconName = '${p['name'] ?? 'star'}';
        final iconData = switch (iconName) {
          'play' => Icons.play_arrow_rounded,
          'bookmark' => Icons.bookmark_rounded,
          'verified' => Icons.verified_rounded,
          'flame' => Icons.local_fire_department_rounded,
          _ => Icons.star_rounded,
        };
        return Icon(
          iconData,
          size: double.tryParse('${p['size'] ?? 16}') ?? 16,
          color: p['tone'] == 'light' ? Colors.white : tokens.accent,
        );
      case 'Spacer':
        return SizedBox(
          width: double.tryParse('${p['size'] ?? 6}') ?? 6,
          height: double.tryParse('${p['size'] ?? 6}') ?? 6,
        );
      case 'Row':
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [for (final c in n.children) _renderNode(context, c, record, tokens)],
        );
      case 'Column':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [for (final c in n.children) _renderNode(context, c, record, tokens)],
        );
      case 'Stack':
        final ratio = DslPosterStyleConfig._parseRatio(p['ratio'] ?? p['aspectRatio'], 2 / 3);
        final inset = double.tryParse('${p['inset'] ?? 8}') ?? 8;
        final align = '${p['align'] ?? 'topLeft'}';
        return AspectRatio(
          aspectRatio: ratio,
          child: Stack(
            fit: StackFit.expand,
            children: [
              for (var i = 0; i < n.children.length; i++)
                DslV3StyleTokens.buildAnchoredStackChild(
                  child: n.children[i],
                  index: i,
                  defaultAlign: align,
                  inset: inset,
                  built: _renderNode(context, n.children[i], record, tokens),
                ),
            ],
          ),
        );
      case 'Padding':
      case 'Box':
      case 'Container':
      default:
        final pad = double.tryParse('${p['padding'] ?? 8}') ?? 8;
        return Padding(
          padding: EdgeInsets.all(pad),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [for (final c in n.children) _renderNode(context, c, record, tokens)],
          ),
        );
    }
  }
}
