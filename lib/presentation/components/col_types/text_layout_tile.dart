import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import '../../../domain/models/rule_item.dart';
import '../../../domain/models/col_type.dart';
import '../hiker_rich_text.dart';
import '../tv_focusable_card.dart';

/// 文本与代码容器组件构建器 (TextLayoutTile)
///
/// 专职负责：
/// 1. text_1 单列大标题与章节栏 (SectionHeaderCard) 带有主题色 Accent 竖条；
/// 2. text_2..5 多列剧集选集方块按钮 (自适应 14px 饱满字体与选中高亮)；
/// 3. text_center_1 居中文本声明与高亮交互按钮；
/// 4. rich_text, long_text 富文本与代码高亮容器；
/// 5. line, line_blank, blank_block 结构性间距与分割线。
class TextLayoutTile {
  /// 构建页头/页脚卡片 (header / footer)
  static Widget buildHeaderFooter(BuildContext context, RuleItem item, VoidCallback onTap) {
    return buildTextItem(context, item, onTap);
  }

  /// 构建居中提示卡片 (text_center_1)
  static Widget buildTextCenter(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cleanUrl = (item.url ?? '').trim();
    final strippedUrl = cleanUrl.replaceAll(RegExp(r'#[a-zA-Z0-9_-]+#'), '');
    final isActionable = cleanUrl.isNotEmpty && strippedUrl != 'hiker://empty' && strippedUrl != '';
    final isCountdown = item.title.contains('秒后继续');
    final displayTitle = isCountdown ? '我同意以上要求 (点击立即进入)' : item.title;
    final isHighlighted = isCountdown || HikerRichText.isHighlighted(item.title);
    final lineVisible = item.extra['lineVisible'] != false;

    // 1. 无交互行为的居中文本标题（如《云盘君》的使用前须知、免责条款头部）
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
            color: isHighlighted
                ? theme.colorScheme.primary
                : theme.textTheme.titleMedium?.color?.withOpacity(0.92),
          ),
        ),
      );
    }

    // 2. 具备交互动作的操作按钮/胶囊（如“我同意以上要求”、“20秒后继续”）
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
                color: isHighlighted
                    ? theme.colorScheme.primary
                    : theme.colorScheme.primary.withOpacity(0.35),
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
                  color: isHighlighted
                      ? theme.colorScheme.onPrimary
                      : theme.colorScheme.primary,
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
                      color: isHighlighted
                          ? theme.colorScheme.onPrimary
                          : theme.colorScheme.primary,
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

  /// 构建文本条目 (text_1, text_2, text_3, text_4, text_5)
  static Widget buildTextItem(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap, [
    void Function(RuleItem)? onLongPress,
  ]) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isSelected = HikerRichText.isHighlighted(item.title);
    final isMultiCol = item.colType != ArticleColType.text1;

    if (!isMultiCol) {
      final rawText = HikerRichText.getPlainText(item.title).trim();
      final hasSectionSymbol = RegExp(r'^[▐▌▍▎█■◆▲►▶]').hasMatch(rawText);
      final isSectionHeader = hasSectionSymbol || (rawText.length <= 20 && (
        rawText.contains('推荐') ||
        rawText.contains('榜') ||
        rawText.contains('热') ||
        rawText.contains('精选') ||
        rawText.contains('分类') ||
        rawText.contains('更新') ||
        rawText.contains('最新') ||
        rawText.contains('热播') ||
        rawText.contains('上映') ||
        rawText.contains('专题') ||
        rawText.contains('排行')
      ));
      final displayTitle = rawText.replaceAll(RegExp(r'^[▐▌▍▎█■◆▲►▶]\s*'), '').replaceAll(RegExp(r'^[“"”\s]+|[“"”\s]+$'), '');
      final cleanUrl = (item.url ?? '').trim();
      final strippedUrl = cleanUrl.replaceAll(RegExp(r'#[a-zA-Z0-9_-]+#'), '');
      final isActionable = cleanUrl.isNotEmpty && strippedUrl != 'hiker://empty';

      return TvFocusable(
        onTap: onTap,
        onLongPress: onLongPress != null ? () => onLongPress(item) : null,
        borderRadius: BorderRadius.circular(10),
        scaleMultiplier: 1.01,
        child: Container(
          width: double.infinity,
          padding: EdgeInsets.symmetric(
            horizontal: isSectionHeader ? 4 : 10,
            vertical: isSectionHeader ? 8 : 10,
          ),
          decoration: (!isSectionHeader && isActionable)
              ? BoxDecoration(
                  color: theme.cardColor.withOpacity(isDark ? 0.7 : 0.9),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isDark ? Colors.white.withOpacity(0.05) : Colors.black.withOpacity(0.04),
                    width: 0.8,
                  ),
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
                    boxShadow: [
                      BoxShadow(
                        color: theme.colorScheme.primary.withOpacity(0.4),
                        blurRadius: 4,
                        offset: const Offset(0, 1),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: isSectionHeader
                    ? Text(
                        displayTitle.isNotEmpty ? displayTitle : rawText,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.bold,
                          letterSpacing: -0.2,
                          color: theme.textTheme.titleMedium?.color,
                        ),
                      )
                    : HikerRichText(
                        text: item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                          letterSpacing: -0.1,
                          color: theme.textTheme.titleMedium?.color,
                        ),
                      ),
              ),
              if (item.desc != null && item.desc!.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(
                  HikerRichText.getPlainText(item.desc!),
                  style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                ),
              ],
              if (!isSectionHeader && isActionable) ...[
                const SizedBox(width: 4),
                Icon(Icons.chevron_right_rounded, size: 17, color: theme.hintColor.withOpacity(0.7)),
              ],
            ],
          ),
        ),
      );
    }

    final cleanPlain = HikerRichText.getPlainText(item.title).trim();
    final bool isShortEpisode = cleanPlain.length <= 10 &&
        RegExp(r'^\d+$|^第\s*\d+\s*[集话期]$|^EP\s*\d+$|^[A-Za-z]?\d+[\s\-]*$', caseSensitive: false).hasMatch(cleanPlain);

    final customBg = HikerRichText.parseColor(item.extra['backgroundColor']?.toString());
    final int? bgArgb = customBg?.value;
    final bool isItemActive = isSelected || (bgArgb != null && (bgArgb == 0xFF4CAF50 || bgArgb == 0xFF22D59C));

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
              : (isDark
                  ? theme.colorScheme.surfaceVariant.withOpacity(0.28)
                  : theme.colorScheme.surfaceVariant.withOpacity(0.50)),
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
        child: isShortEpisode
            ? Text(
                cleanPlain,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14.0,
                  fontWeight: isItemActive ? FontWeight.bold : FontWeight.w600,
                  color: isItemActive
                      ? theme.colorScheme.primary
                      : theme.textTheme.titleMedium?.color?.withOpacity(0.92),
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
                  color: isItemActive
                      ? theme.colorScheme.primary
                      : theme.textTheme.titleMedium?.color?.withOpacity(0.9),
                ),
              ),
      ),
    );
  }

  /// 构建富文本卡片 (rich_text)
  static Widget buildRichTextItem(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap, [
    void Function(RuleItem item)? onItemTapWithParam,
  ]) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cleanUrl = (item.url ?? '').trim();
    final strippedUrl = cleanUrl.replaceAll(RegExp(r'#[a-zA-Z0-9_-]+#'), '');
    final hasAction = cleanUrl.isNotEmpty && strippedUrl != 'hiker://empty' && strippedUrl != '';

    final contentWidget = Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 18),
      decoration: BoxDecoration(
        color: isDark
            ? theme.colorScheme.surfaceContainerHigh.withOpacity(0.4)
            : theme.colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withOpacity(0.35),
          width: 0.8,
        ),
      ),
      child: HikerRichText(
        text: item.title,
        style: TextStyle(
          fontSize: 14.5,
          height: 1.75,
          letterSpacing: 0.35,
          color: theme.textTheme.bodyMedium?.color?.withOpacity(0.92),
        ),
        onLinkTap: (url) {
          if (onItemTapWithParam != null) {
            onItemTapWithParam(item.copyWith(url: url));
          } else {
            onTap();
          }
        },
      ),
    );

    if (hasAction) {
      return TvFocusable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        scaleMultiplier: 1.01,
        child: contentWidget,
      );
    }
    return contentWidget;
  }

  /// 启发式识别文本是否属于真正的 JS / 脚本源代码
  static bool isSourceCodeContent(String raw) {
    final text = raw.trim();
    if (text.length < 15) return false;

    final naturalPrefix = RegExp(
      r'^(?:主演|简介|剧情|剧情简介|导演|演员|编剧|地区|类型|上映|更新|公告|说明|提示|备注|来源|原著|制片|片长|首播|电视台|豆瓣|IMDb)[\s:：]',
      caseSensitive: false,
    );
    if (naturalPrefix.hasMatch(text)) return false;

    final chineseCharMatches = RegExp(r'[\u4e00-\u9fa5，。！？《》【】、；“”‘’]').allMatches(text);
    final chineseCount = chineseCharMatches.length;
    final totalLen = text.length;

    if (chineseCount > 0 && (chineseCount / totalLen) > 0.12) {
      final startsWithCodeKeyword = RegExp(
        r'^(?:function\b|const\b|let\b|var\b|class\b|import\b|export\b|module\.exports|(?:\(\s*\)\s*=>)|(?:\(\s*function))',
      ).hasMatch(text);
      if (!startsWithCodeKeyword) return false;
    }

    final hasCodeKeywords = RegExp(
      r'^(?:function\b|const\b|let\b|var\b|class\b|import\b|export\b|module\.exports|(?:\(\s*\)\s*=>)|(?:\(\s*function))|^\s*\{[\s\S]*\}\s*$',
    ).hasMatch(text);

    final hasDenseSyntaxSymbols = (text.contains('=>') || text.contains('===') || text.contains('!==')) &&
        text.contains('{') &&
        text.contains('}');

    return hasCodeKeywords || hasDenseSyntaxSymbols;
  }

  /// 源码与长代码专有渲染容器 (long_text)
  static Widget buildLongTextCodeItem(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap,
  ) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final code = item.title;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1E1E) : const Color(0xFFF8F9FA),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.08),
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: isDark ? Colors.white.withOpacity(0.03) : Colors.black.withOpacity(0.02),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(15)),
              border: Border(
                bottom: BorderSide(
                  color: isDark ? Colors.white.withOpacity(0.06) : Colors.black.withOpacity(0.05),
                ),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: const BoxDecoration(
                          color: Color(0xFFFF5F56),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        width: 10,
                        height: 10,
                        decoration: const BoxDecoration(
                          color: Color(0xFFFFBD2E),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        width: 10,
                        height: 10,
                        decoration: const BoxDecoration(
                          color: Color(0xFF27C93F),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(
                          '源码片段 (${code.length} 字符)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            color: theme.hintColor,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                InkWell(
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: code));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('代码已复制到剪贴板'),
                          duration: Duration(seconds: 2),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    }
                  },
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.copy_rounded,
                          size: 13,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '复制代码',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: SelectableText(
              code,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 12.5,
                height: 1.6,
                letterSpacing: 0.1,
                color: isDark ? const Color(0xFFD4D4D4) : const Color(0xFF24292E),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 构建分割线 (line)
  static Widget buildLineItem(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      child: Divider(
        height: 1,
        thickness: 0.8,
        color: theme.colorScheme.outlineVariant.withOpacity(0.35),
      ),
    );
  }

  /// 构建空白占位 (blank_block, line_blank)
  static Widget buildBlankItem() {
    return const SizedBox(height: 12);
  }
}
