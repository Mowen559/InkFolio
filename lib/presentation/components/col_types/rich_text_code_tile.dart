import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../domain/models/rule_item.dart';
import '../hiker_rich_text.dart';
import '../tv_focusable_card.dart';

/// 富文本与源代码长文本排版构建器 (RichTextCodeTile)
///
/// 专职负责：
/// 1. `rich_text` 正文富文本容器及内嵌链接跳转；
/// 2. `long_text` 启发式源代码识别与高亮复制终端视图。
class RichTextCodeTile {
  /// 正文富文本排版 (rich_text / 非源码 long_text)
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
    final hasAction = cleanUrl.isNotEmpty && strippedUrl != 'hiker://empty';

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

    final chineseCount = RegExp(r'[\u4e00-\u9fa5，。！？《》【】、；“”‘’]').allMatches(text).length;
    if (chineseCount > 0 && (chineseCount / text.length) > 0.12) {
      final startsWithCodeKeyword = RegExp(
        r'^(?:function\b|const\b|let\b|var\b|class\b|import\b|export\b|module\.exports|(?:\(\s*\)\s*=>)|(?:\(\s*function))',
      ).hasMatch(text);
      if (!startsWithCodeKeyword) return false;
    }

    final hasCodeKeywords = RegExp(
      r'^(?:function\b|const\b|let\b|var\b|class\b|import\b|export\b|module\.exports|(?:\(\s*\)\s*=>)|(?:\(\s*function))|^\s*\{[\s\S]*\}\s*$',
    ).hasMatch(text);

    final hasDenseSyntaxSymbols =
        (text.contains('=>') || text.contains('===') || text.contains('!==')) &&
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
                      _buildWindowDot(const Color(0xFFFF5F56)),
                      const SizedBox(width: 6),
                      _buildWindowDot(const Color(0xFFFFBD2E)),
                      const SizedBox(width: 6),
                      _buildWindowDot(const Color(0xFF27C93F)),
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
                        Icon(Icons.copy_rounded, size: 13, color: theme.colorScheme.primary),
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

  static Widget _buildWindowDot(Color color) {
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}
