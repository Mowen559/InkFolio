import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/history/history_episode_matcher.dart';
import '../../../domain/models/rule_item.dart';
import '../hiker_rich_text.dart';
import '../tv_focusable_card.dart';
import 'scroll_button_bar.dart';

class PillColorSpec {
  final Color bgColor;
  final Color borderColor;
  final Color textColor;
  final List<BoxShadow>? shadows;
  final bool isSelected;
  final bool isEmphasized;

  const PillColorSpec({
    required this.bgColor,
    required this.borderColor,
    required this.textColor,
    required this.shadows,
    required this.isSelected,
    required this.isEmphasized,
  });
}

/// 动作按钮与胶囊流式组件群 (ActionButtonGroup)
///
/// 专职负责：
/// 1. WCAG 2.1 合成底色自适应对比度色彩决策；
/// 2. `scroll_button` 横向平滑滚动胶囊栏（委派给 `ScrollButtonBar`）；
/// 3. `flex_button` 弹性 Wrap 流式按钮组与单按钮降级。
class ActionButtonGroup {
  static final RegExp _inlineColorReg = RegExp(
    r'''<(?:font|span)[^>]*(?:color\s*=\s*["']?([^"'\s>]+)["']?|style\s*=\s*["'][^"']*color\s*:\s*([^;"'\s>]+))''',
    caseSensitive: false,
  );

  /// 将半透明背景色与宿主画布合成后再参与亮度与对比度计算
  static Color effectiveSurfaceColor(Color backgroundColor, bool isDark) {
    if (backgroundColor.alpha >= 255) return backgroundColor;
    final canvas = isDark ? const Color(0xFF0F172A) : Colors.white;
    return Color.alphaBlend(backgroundColor, canvas);
  }

  /// 计算 WCAG 2.1 相对对比度（1.0 ~ 21.0）
  static double contrastRatio(Color a, Color b) {
    final l1 = a.computeLuminance();
    final l2 = b.computeLuminance();
    final hi = l1 > l2 ? l1 : l2;
    final lo = l1 > l2 ? l2 : l1;
    return (hi + 0.05) / (lo + 0.05);
  }

  /// WCAG 2.1 自适应前景文本颜色决策（先合成半透明背景）
  static Color getContrastingTextColor({
    required Color backgroundColor,
    required bool isDark,
    Color? preferredDarkText,
    Color? preferredLightText,
  }) {
    final effectiveBg = effectiveSurfaceColor(backgroundColor, isDark);
    if (effectiveBg.computeLuminance() > 0.42) {
      return preferredDarkText ?? (isDark ? const Color(0xFF0F172A) : const Color(0xFF1E293B));
    }
    return preferredLightText ?? Colors.white;
  }

  /// 保障全不透明前景色与（可能半透明的）胶囊底色满足 >= 4.5:1 可读对比度
  static Color ensureReadableTextColor({
    required Color foreground,
    required Color background,
    required bool isDark,
    double minContrast = 4.5,
  }) {
    final effectiveBg = effectiveSurfaceColor(background, isDark);
    final opaqueFg = foreground.withAlpha(0xFF);
    if (contrastRatio(opaqueFg, effectiveBg) >= minContrast) return opaqueFg;

    final hsl = HSLColor.fromColor(opaqueFg);
    if (hsl.saturation > 0.2) {
      final darken = effectiveBg.computeLuminance() > 0.42;
      var low = darken ? 0.05 : hsl.lightness;
      var high = darken ? hsl.lightness : 0.96;
      var best = hsl.withLightness(darken ? 0.18 : 0.88).toColor();
      for (int i = 0; i < 8; i++) {
        final mid = (low + high) / 2;
        final cand = hsl.withLightness(mid).toColor();
        if (contrastRatio(cand, effectiveBg) >= minContrast) {
          best = cand;
          if (darken) {
            low = mid;
          } else {
            high = mid;
          }
        } else {
          if (darken) {
            high = mid;
          } else {
            low = mid;
          }
        }
      }
      if (contrastRatio(best, effectiveBg) >= minContrast) return best;
    }
    return getContrastingTextColor(backgroundColor: effectiveBg, isDark: isDark);
  }

  /// 从标题 HTML (`<span style="color:...">` / `<font color=...>`) 提取显式前景色
  static Color? extractInlineTitleColor(String rawTitle) {
    final match = _inlineColorReg.firstMatch(rawTitle);
    if (match == null) return null;
    final token = (match.group(1) ?? match.group(2) ?? '').trim();
    return token.isEmpty ? null : HikerRichText.parseColor(token);
  }

  /// 统一解析胶囊/线路按钮色彩（修复 #20RRGGBB 半透明色直接作前景色导致的浅底淡字）
  static PillColorSpec resolvePillColors({
    required ThemeData theme,
    required RuleItem item,
    bool isPlayingMatch = false,
    bool isTagOnly = false,
  }) {
    final isDark = theme.brightness == Brightness.dark;
    final hasOriginalCheck = item.title.contains('✓') || item.title.contains('✔');
    final customBg = HikerRichText.parseColor((item.extra['backgroundColor'] ?? item.extra['bgColor'])?.toString());
    final customText = HikerRichText.parseColor((item.extra['textColor'] ?? item.extra['color'])?.toString()) ??
        extractInlineTitleColor(item.title);
    final opaqueBg = customBg?.withAlpha(0xFF);
    final bgArgb = customBg?.value;
    final isGreenActive = bgArgb != null &&
        (bgArgb == 0xFF4CAF50 ||
            bgArgb == 0xFF22D59C ||
            bgArgb == 0xFF00C853 ||
            bgArgb == 0xFF43A047 ||
            (customBg!.green > 140 && customBg.red < 110 && customBg.blue < 130));
    final isTranslucentCustomBg = customBg != null && customBg.alpha < 200;
    final isSelected = !isTagOnly &&
        (isPlayingMatch ||
            item.extra['isSelected'] == true ||
            hasOriginalCheck ||
            isGreenActive ||
            (customBg == null && HikerRichText.isHighlighted(item.title)));

    if (isTagOnly) {
      final bg = theme.colorScheme.primary.withOpacity(isDark ? 0.20 : 0.10);
      return PillColorSpec(
        bgColor: bg,
        borderColor: theme.colorScheme.primary.withOpacity(isDark ? 0.40 : 0.25),
        textColor: ensureReadableTextColor(foreground: theme.colorScheme.primary, background: bg, isDark: isDark),
        shadows: null,
        isSelected: false,
        isEmphasized: true,
      );
    }

    if (customBg != null && (isTranslucentCustomBg || (!isSelected && opaqueBg!.computeLuminance() <= 0.85))) {
      final tint = opaqueBg!;
      final bg = tint.withOpacity(isDark ? 0.24 : 0.14);
      final text = ensureReadableTextColor(foreground: customText ?? tint, background: bg, isDark: isDark);
      return PillColorSpec(
        bgColor: bg,
        borderColor: tint.withOpacity(isDark ? 0.55 : 0.45),
        textColor: text,
        shadows: null,
        isSelected: isSelected || isTranslucentCustomBg || item.title.contains('“'),
        isEmphasized: true,
      );
    }

    if (isSelected) {
      final bg = (customBg != null && bgArgb != 0xFFE91E63) ? customBg : theme.colorScheme.primary;
      final text = customText != null
          ? ensureReadableTextColor(foreground: customText, background: bg, isDark: isDark)
          : getContrastingTextColor(backgroundColor: bg, isDark: isDark);
      return PillColorSpec(
        bgColor: bg,
        borderColor: bg,
        textColor: text,
        shadows: [BoxShadow(color: bg.withOpacity(isDark ? 0.40 : 0.28), blurRadius: 8, offset: const Offset(0, 2))],
        isSelected: true,
        isEmphasized: true,
      );
    }

    final neutralBg = isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9);
    final neutralFg = isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155);
    return PillColorSpec(
      bgColor: neutralBg,
      borderColor: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
      textColor: customText != null
          ? ensureReadableTextColor(foreground: customText, background: neutralBg, isDark: isDark)
          : neutralFg,
      shadows: null,
      isSelected: false,
      isEmphasized: false,
    );
  }

  /// 构建横向平滑滚动胶囊栏 (scroll_button 聚合)
  static Widget buildScrollButtonGroup(
    BuildContext context,
    List<RuleItem> group,
    void Function(RuleItem item) onItemTap,
  ) {
    return ScrollButtonBar(group: group, onItemTap: onItemTap);
  }

  static bool isPlaybackMatch(RuleItem item, String? activePlaybackUrl) {
    final active = activePlaybackUrl?.trim() ?? '';
    if (active.isEmpty) return false;
    if (active.startsWith('episode_title:')) {
      final targetTitle = active.substring(14).trim();
      final itemTitle = HikerRichText.getPlainText(item.title).trim();
      return targetTitle.isNotEmpty &&
          itemTitle.isNotEmpty &&
          (itemTitle == targetTitle || HistoryEpisodeMatcher.isSameEpisode(itemTitle, targetTitle));
    }
    final cleanItUrl = (item.url ?? '').trim();
    if (cleanItUrl.isEmpty) return false;
    if (cleanItUrl == active) return true;
    if (active.startsWith('{') && active.contains('"urls"')) {
      try {
        final decoded = jsonDecode(active);
        if (decoded is Map && decoded['urls'] is List) {
          return (decoded['urls'] as List).any((u) => '$u'.trim() == cleanItUrl);
        }
      } catch (_) {}
    }
    return false;
  }

  /// 构建自适应弹性流式按钮组 (flex_button 聚合，移动端保障最小触控高度与宽度上限，防堆积挤压)
  static Widget buildFlexButtonGroup(
    BuildContext context,
    List<RuleItem> group,
    void Function(RuleItem item) onItemTap, {
    String? activePlaybackUrl,
  }) {
    final theme = Theme.of(context);

    return LayoutBuilder(
      builder: (ctx, constraints) {
        final availW = constraints.maxWidth.isFinite ? constraints.maxWidth : MediaQuery.sizeOf(ctx).width;
        final maxPillWidth = (availW - 4).clamp(112.0, 320.0);
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 4),
          alignment: Alignment.centerLeft,
          child: Wrap(
            spacing: 8,
            runSpacing: 10,
            children: group.map((it) {
              final isPlayingMatch = isPlaybackMatch(it, activePlaybackUrl);
              final spec = resolvePillColors(theme: theme, item: it, isPlayingMatch: isPlayingMatch);

              return TvFocusable(
                onTap: () => onItemTap(it),
                borderRadius: BorderRadius.circular(12),
                scaleMultiplier: 1.04,
                child: Container(
                  constraints: BoxConstraints(minHeight: 38, maxWidth: maxPillWidth),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  decoration: BoxDecoration(
                    color: spec.bgColor,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: spec.borderColor, width: spec.isEmphasized ? 1.3 : 0.8),
                  ),
                  child: Text(
                    HikerRichText.getPlainText(it.title),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: spec.isEmphasized ? FontWeight.bold : FontWeight.w500,
                      color: spec.textColor,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        );
      },
    );
  }

  /// 单个按钮独立渲染降级
  static Widget buildSingleActionButton(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    final isSelected = HikerRichText.isHighlighted(item.title);

    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      scaleMultiplier: 1.05,
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? theme.colorScheme.primary.withOpacity(0.15)
              : theme.colorScheme.primaryContainer.withOpacity(0.3),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? theme.colorScheme.primary : theme.colorScheme.primary.withOpacity(0.2),
            width: isSelected ? 1.4 : 0.8,
          ),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.center,
          child: HikerRichText(
            text: item.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
              color: theme.colorScheme.primary,
            ),
          ),
        ),
      ),
    );
  }
}
