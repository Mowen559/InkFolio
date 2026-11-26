import 'package:flutter/material.dart';
import '../../../domain/models/rule_item.dart';
import '../../../domain/models/col_type.dart';
import '../hiker_rich_text.dart';
import '../tv_focusable_card.dart';

/// 文本条目、分栏与分割线布局构建器 (TextLayoutTile)
///
/// 专职负责：`header`/`footer`、`text_center_1`、`text_1` ~ `text_5`、`line` 与 `blank_block`。
class TextLayoutTile {
  static Widget buildHeaderFooter(BuildContext context, RuleItem item, VoidCallback onTap) =>
      buildTextItem(context, item, onTap);

  /// 构建居中文本 / 操作按钮 (text_center_1)
  static Widget buildTextCenter(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cleanUrl = (item.url ?? '').trim();
    final isActionable = cleanUrl.isNotEmpty && cleanUrl.replaceAll(RegExp(r'#[a-zA-Z0-9_-]+#'), '') != 'hiker://empty';
    final isCountdown = item.title.contains('秒后继续');
    final displayTitle = isCountdown ? '我同意以上要求 (点击立即进入)' : item.title;
    final isHighlighted = isCountdown || HikerRichText.isHighlighted(item.title);
    final lineVisible = item.extra['lineVisible'] != false;

    if (!isActionable) {
      return Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(vertical: lineVisible ? 12 : 8, horizontal: 16),
        alignment: Alignment.center,
        child: HikerRichText(
          text: item.title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 17.5,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.4,
            color: isHighlighted ? theme.colorScheme.primary : theme.textTheme.titleMedium?.color?.withOpacity(0.92),
          ),
        ),
      );
    }

    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
        child: TvFocusable(
          onTap: onTap,
          borderRadius: BorderRadius.circular(24),
          scaleMultiplier: 1.03,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 26),
            decoration: BoxDecoration(
              gradient: isHighlighted
                  ? LinearGradient(
                      colors: [
                        theme.colorScheme.primary,
                        theme.colorScheme.primary.withBlue((theme.colorScheme.primary.blue + 30).clamp(0, 255)),
                      ],
                    )
                  : null,
              color: isHighlighted
                  ? null
                  : (isDark
                      ? theme.colorScheme.surfaceContainerHigh.withOpacity(0.6)
                      : theme.colorScheme.primary.withOpacity(0.1)),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: isHighlighted ? theme.colorScheme.primary : theme.colorScheme.primary.withOpacity(0.35),
                width: isHighlighted ? 1.2 : 0.9,
              ),
              boxShadow: [
                BoxShadow(
                  color: isHighlighted
                      ? theme.colorScheme.primary.withOpacity(0.28)
                      : Colors.black.withOpacity(isDark ? 0.2 : 0.04),
                  blurRadius: isHighlighted ? 10 : 4,
                  offset: const Offset(0, 2.5),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  isHighlighted ? Icons.check_circle_rounded : Icons.touch_app_rounded,
                  size: 17,
                  color: isHighlighted ? theme.colorScheme.onPrimary : theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: HikerRichText(
                    text: displayTitle,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.3,
                      color: isHighlighted ? theme.colorScheme.onPrimary : theme.colorScheme.primary,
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
    final cleanItemUrl = (item.url ?? '').trim();
    final isPlayingMatch = activePlaybackUrl != null &&
        activePlaybackUrl.isNotEmpty &&
        cleanItemUrl.isNotEmpty &&
        cleanItemUrl == activePlaybackUrl.trim();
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
                  style: TextStyle(fontSize: hasTitle ? 12.0 : 13.0, color: hasTitle ? theme.hintColor : theme.textTheme.bodyMedium?.color?.withOpacity(0.85), height: 1.35),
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
        padding: EdgeInsets.symmetric(horizontal: isSectionHeader ? 4 : 10, vertical: isSectionHeader ? 8 : 10),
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

  /// 空白块占位
  static Widget buildBlankItem() => const SizedBox.shrink();
}
