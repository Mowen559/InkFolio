import 'package:flutter/material.dart';
import '../../../domain/models/rule_item.dart';
import '../../../domain/models/col_type.dart';
import '../hiker_rich_text.dart';
import '../tv_focusable_card.dart';
import 'action_button_group.dart';
import 'native_workshop_tile.dart';

/// 文本条目、分栏与分割线布局构建器 (TextLayoutTile)
///
/// 专职负责：`header`/`footer`、`text_center_1`、`text_1` ~ `text_5`、`line` 与 `blank_block`。
class TextLayoutTile {
  static final _utilityCenterRegex = RegExp(
    r'正序|倒序|排序|点击切换|共\s*\d+\s*[集话期章节篇条]|切换线路|换源|刷新|加载更多|上一页|下一页|展开|收起|清空',
  );

  static Widget buildHeaderFooter(BuildContext context, RuleItem item, VoidCallback onTap) =>
      buildTextItem(context, item, onTap);

  /// 原生组件工坊子项（轮播卡片 / 分类胶囊）点击：合成为带真实 url/title 的条目走宿主点击链路
  static void Function(String url, String title) _nativeOpenUrlHandler(
    RuleItem item,
    VoidCallback onTap,
    void Function(RuleItem item)? onItemTapWithParam,
  ) {
    return (String url, String title) {
      final trimmed = title.trim();
      final synthetic = item.copyWith(
        url: url,
        title: trimmed.isEmpty ? item.title : trimmed,
      );
      if (onItemTapWithParam != null) {
        onItemTapWithParam(synthetic);
      } else {
        onTap();
      }
    };
  }

  /// 构建居中文本 / 操作按钮 (text_center_1)
  static Widget buildTextCenter(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap, {
    void Function(RuleItem item)? onItemTapWithParam,
  }) {
    final nativeWidget = NativeWorkshopTile.buildIfSupported(
      context,
      item.extra,
      onOpenUrl: _nativeOpenUrlHandler(item, onTap, onItemTapWithParam),
    );
    if (nativeWidget != null) return nativeWidget;

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cleanUrl = (item.url ?? '').trim();
    final isActionable = cleanUrl.isNotEmpty && cleanUrl.replaceAll(RegExp(r'#[a-zA-Z0-9_-]+#'), '') != 'hiker://empty';
    final isCountdown = item.title.contains('秒后继续');
    final displayTitle = isCountdown ? '我同意以上要求 (点击立即进入)' : item.title;
    final isHighlighted = isCountdown || HikerRichText.isHighlighted(item.title);
    final lineVisible = item.extra['lineVisible'] != false;

    if (!isActionable) {
      final desc = (item.desc ?? '').trim();
      return Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(vertical: lineVisible ? 12 : 8, horizontal: 16),
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            HikerRichText(
              text: item.title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 17.5,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.4,
                color: isHighlighted ? theme.colorScheme.primary : theme.textTheme.titleMedium?.color?.withAlpha(235),
              ),
            ),
            if (desc.isNotEmpty) ...[
              const SizedBox(height: 6),
              HikerRichText(
                text: desc,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  color: theme.textTheme.bodySmall?.color?.withAlpha(180),
                ),
              ),
            ],
          ],
        ),
      );
    }

    final plainTitle = HikerRichText.getPlainText(displayTitle).trim();
    final isUtility = !isHighlighted && _utilityCenterRegex.hasMatch(plainTitle);
    return _buildCenterActionPill(theme, isDark, displayTitle, plainTitle, isHighlighted, isUtility, onTap);
  }

  static IconData? _resolveCenterIcon(bool isHighlighted, bool isUtility, String plainTitle) {
    if (isHighlighted) return Icons.check_circle_rounded;
    if (!isUtility || plainTitle.contains(RegExp(r'[⇅↑↓▸]'))) return null;
    if (plainTitle.contains(RegExp(r'正序|倒序|排序'))) return Icons.swap_vert_rounded;
    if (plainTitle.contains('刷新')) return Icons.refresh_rounded;
    if (plainTitle.contains(RegExp(r'换源|切换'))) return Icons.sync_alt_rounded;
    return null;
  }

  static Widget _buildCenterActionPill(
    ThemeData theme,
    bool isDark,
    String displayTitle,
    String plainTitle,
    bool isHighlighted,
    bool isUtility,
    VoidCallback onTap,
  ) {
    final radius = isHighlighted ? 18.0 : (isUtility ? 14.0 : 16.0);
    final bgColor = isHighlighted
        ? theme.colorScheme.primary
        : (isUtility
            ? (isDark ? theme.colorScheme.surfaceContainerHigh.withAlpha(115) : theme.colorScheme.surfaceContainerHighest.withAlpha(140))
            : theme.colorScheme.primary.withAlpha(isDark ? 30 : 14));
    final borderColor = isHighlighted
        ? theme.colorScheme.primary
        : (isUtility
            ? theme.colorScheme.outlineVariant.withAlpha(isDark ? 90 : 120)
            : theme.colorScheme.primary.withAlpha(isDark ? 80 : 56));
    final textColor = isHighlighted
        ? theme.colorScheme.onPrimary
        : (isUtility ? theme.colorScheme.onSurfaceVariant : theme.colorScheme.primary);
    final icon = _resolveCenterIcon(isHighlighted, isUtility, plainTitle);

    return Center(
      child: Container(
        margin: EdgeInsets.symmetric(vertical: isUtility ? 3 : 5, horizontal: 16),
        child: TvFocusable(
          onTap: onTap,
          borderRadius: BorderRadius.circular(radius),
          scaleMultiplier: isUtility ? 1.02 : 1.03,
          child: Container(
            padding: isHighlighted
                ? const EdgeInsets.symmetric(vertical: 7, horizontal: 16)
                : (isUtility
                    ? const EdgeInsets.symmetric(vertical: 4, horizontal: 11)
                    : const EdgeInsets.symmetric(vertical: 6, horizontal: 14)),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: borderColor, width: isHighlighted ? 1.0 : (isUtility ? 0.75 : 0.8)),
              boxShadow: isHighlighted
                  ? [BoxShadow(color: theme.colorScheme.primary.withAlpha(46), blurRadius: 6, offset: const Offset(0, 2))]
                  : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: isHighlighted ? 14.5 : 13.5, color: textColor),
                  const SizedBox(width: 5),
                ],
                Flexible(
                  child: HikerRichText(
                    text: displayTitle,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: isHighlighted ? 13.0 : (isUtility ? 11.5 : 12.5),
                      fontWeight: isUtility ? FontWeight.w500 : FontWeight.w600,
                      letterSpacing: isUtility ? 0.1 : 0.2,
                      color: textColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 构建文本条目 (text_1 ~ text_5)
  static Widget buildTextItem(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap, [
    void Function(RuleItem)? onLongPress,
    String? activePlaybackUrl,
  ]) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isPlayingMatch = ActionButtonGroup.isPlaybackMatch(item, activePlaybackUrl);
    final isSelected = isPlayingMatch || HikerRichText.isHighlighted(item.title);
    if (item.colType == ArticleColType.text1) {
      return _buildSingleColText(theme, isDark, isSelected, item, onTap, onLongPress);
    }

    final cleanPlain = HikerRichText.getPlainText(item.title).trim();
    final isShortEpisode = cleanPlain.length <= 10 &&
        RegExp(r'^\d+$|^第\s*\d+\s*[集话期]$|^EP\s*\d+$|^[A-Za-z]?\d+[\s\-]*$', caseSensitive: false)
            .hasMatch(cleanPlain);
    final bgArgb = HikerRichText.parseColor(item.extra['backgroundColor']?.toString())?.value;
    final isItemActive = isSelected || (bgArgb != null && (bgArgb == 0xFF4CAF50 || bgArgb == 0xFF22D59C));

    return TvFocusable(
      onTap: onTap,
      onLongPress: onLongPress != null ? () => onLongPress(item) : null,
      borderRadius: BorderRadius.circular(10),
      scaleMultiplier: 1.05,
      child: Container(
        height: 44,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          color: isItemActive
              ? theme.colorScheme.primary.withOpacity(0.14)
              : theme.colorScheme.surfaceContainerHighest.withOpacity(isDark ? 0.28 : 0.50),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isItemActive
                ? theme.colorScheme.primary
                : (isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06)),
            width: isItemActive ? 1.5 : 0.8,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(isItemActive ? 0.08 : (isDark ? 0.12 : 0.03)),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (isPlayingMatch) ...[
              Icon(Icons.equalizer_rounded, size: 14, color: theme.colorScheme.primary),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: isShortEpisode
                  ? Text(
                      cleanPlain,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.0,
                        fontWeight: isItemActive ? FontWeight.bold : FontWeight.w600,
                        color: isItemActive ? theme.colorScheme.primary : theme.textTheme.titleMedium?.color?.withOpacity(0.92),
                      ),
                    )
                  : HikerRichText(
                      text: item.title,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: isItemActive ? FontWeight.bold : FontWeight.w600,
                        color: isItemActive ? theme.colorScheme.primary : theme.textTheme.titleMedium?.color?.withOpacity(0.9),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  static final _sectionKeywords = RegExp(r'推荐|榜|热|精选|分类|更新|最新|热播|上映|专题|排行');

  static Widget _buildSingleColText(
    ThemeData theme,
    bool isDark,
    bool isSelected,
    RuleItem item,
    VoidCallback onTap,
    void Function(RuleItem)? onLongPress,
  ) {
    final rawText = HikerRichText.getPlainText(item.title).trim();
    final isSectionHeader =
        RegExp(r'^[▐▌▍▎█■◆▲►▶]').hasMatch(rawText) || (rawText.length <= 20 && _sectionKeywords.hasMatch(rawText));
    final displayTitle =
        rawText.replaceAll(RegExp(r'^[▐▌▍▎█■◆▲►▶]\s*'), '').replaceAll(RegExp(r'^[“"”\s]+|[“"”\s]+$'), '');
    final cleanUrl = (item.url ?? '').trim();
    final isActionable = cleanUrl.isNotEmpty && cleanUrl.replaceAll(RegExp(r'#[a-zA-Z0-9_-]+#'), '') != 'hiker://empty';
    final cleanTitle = rawText
        .replaceAll(RegExp(r'^[\u2018\u2019\u201c\u201d\x22\x27\s]+|[\u2018\u2019\u201c\u201d\x22\x27\s]+$'), '')
        .trim();
    final hasTitle = cleanTitle.isNotEmpty;
    final hasDesc = item.desc != null && item.desc!.trim().isNotEmpty;
    final descText = hasDesc ? HikerRichText.getPlainText(item.desc!).trim() : '';

    final contentWidget = isSectionHeader
        ? Text(
            displayTitle.isNotEmpty ? displayTitle : rawText,
            style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold, letterSpacing: -0.2, color: theme.textTheme.titleMedium?.color),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (hasTitle)
                HikerRichText(
                  text: item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, fontWeight: isSelected ? FontWeight.bold : FontWeight.w600, letterSpacing: -0.1, color: theme.textTheme.titleMedium?.color),
                ),
              if (hasTitle && hasDesc) const SizedBox(height: 3),
              if (hasDesc)
                Text(
                  descText,
                  softWrap: true,
                  style: HikerRichText.withSymbolFallback(
                    TextStyle(fontSize: hasTitle ? 12.0 : 13.0, color: hasTitle ? theme.hintColor : theme.textTheme.bodyMedium?.color?.withOpacity(0.85), height: 1.35),
                  ),
                ),
            ],
          );

    return TvFocusable(
      onTap: onTap,
      onLongPress: onLongPress != null ? () => onLongPress(item) : null,
      borderRadius: BorderRadius.circular(10),
      scaleMultiplier: 1.01,
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(horizontal: isSectionHeader ? 4 : 10, vertical: isSectionHeader ? 6 : 8),
        decoration: (!isSectionHeader && (isActionable || hasDesc))
            ? BoxDecoration(
                color: theme.cardColor.withOpacity(isDark ? 0.7 : 0.9),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: isDark ? Colors.white.withOpacity(0.05) : Colors.black.withOpacity(0.04), width: 0.8),
              )
            : null,
        alignment: Alignment.centerLeft,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (isSectionHeader || isSelected)
              Container(
                width: 3.5,
                height: 16,
                margin: const EdgeInsets.only(right: 8),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary,
                  borderRadius: BorderRadius.circular(2),
                  boxShadow: [BoxShadow(color: theme.colorScheme.primary.withOpacity(0.4), blurRadius: 4, offset: const Offset(0, 1))],
                ),
              ),
            Expanded(child: contentWidget),
            if (!isSectionHeader && isActionable) ...[
              const SizedBox(width: 6),
              Icon(Icons.chevron_right_rounded, size: 17, color: theme.hintColor.withOpacity(0.7)),
            ],
          ],
        ),
      ),
    );
  }

  /// 分割线
  static Widget buildLineItem(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 8),
      child: Divider(height: 1, thickness: 0.8, color: Theme.of(context).colorScheme.outlineVariant.withOpacity(0.35)),
    );
  }

  /// 空白块占位（原生组件工坊的 floatingCategories 等也挂在 blank_block 上）
  static Widget buildBlankBlock(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap, {
    void Function(RuleItem item)? onItemTapWithParam,
  }) {
    final nativeWidget = NativeWorkshopTile.buildIfSupported(
      context,
      item.extra,
      onOpenUrl: _nativeOpenUrlHandler(item, onTap, onItemTapWithParam),
    );
    return nativeWidget ?? buildBlankItem();
  }

  /// 空白块占位
  static Widget buildBlankItem() => const SizedBox.shrink();
}
