import 'package:flutter/material.dart';

/// 海阔视界富文本与高亮标记渲染组件 (HikerRichText)
///
/// 核心职责：
/// 1. 自动剥离海阔专有的三引号/四引号（““””、””、""""、""、'' 等）选中标记；
/// 2. 深度解析内嵌的 HTML 标签（`<b>`、`<strong>`、`<font color=...>`、`<small>`、`<i>`、`<em>` 等）；
/// 3. 提供纯文本提取与高亮判断 API，确保 100% 不向界面泄露任何原始 HTML 源代码或双引号。
class HikerRichText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final TextAlign textAlign;
  final int? maxLines;
  final TextOverflow overflow;

  const HikerRichText({
    super.key,
    required this.text,
    this.style,
    this.textAlign = TextAlign.start,
    this.maxLines,
    this.overflow = TextOverflow.clip,
  });

  /// 前导与尾随古怪引号与空白字符正则表达式
  static final RegExp _leadingQuotesRegex = RegExp(
    r"""^[\s\u201c\u201d\u2018\u2019"'`“”‘’«»„\u3000\uFEFF\u200B\\]+""",
  );
  static final RegExp _trailingQuotesRegex = RegExp(
    r"""[\s\u201c\u201d\u2018\u2019"'`“”‘’«»„\u3000\uFEFF\u200B\\]+$""",
  );

  /// 剥离首尾引号（含海阔多重直引号、弯引号、全角空白与转义斜杠）
  static String stripQuotes(String s) {
    if (s.isEmpty) return s;
    var clean = s.trim();
    bool changed = true;
    while (changed && clean.isNotEmpty) {
      final prev = clean;
      clean = clean.replaceFirst(_leadingQuotesRegex, '').replaceFirst(_trailingQuotesRegex, '').trim();
      changed = prev != clean;
    }
    return clean;
  }

  /// 提取纯净文本 (剥离所有引号与 HTML 标签)
  static String getPlainText(String rawText) {
    var clean = stripQuotes(rawText);
    clean = clean.replaceAll(RegExp(r'<[^>]*>'), '');
    return clean.trim();
  }

  /// 判定是否包含海阔高亮/选中标记
  static bool isHighlighted(String rawText) {
    if (rawText.isEmpty) return false;
    return rawText.contains('\u201c') ||
        rawText.contains('\u201d') ||
        rawText.contains('“”') ||
        rawText.contains('““') ||
        rawText.contains('””') ||
        rawText.contains('""') ||
        rawText.contains('""""') ||
        rawText.contains('<font') ||
        rawText.contains('<b>') ||
        rawText.contains('<strong>');
  }

  /// 将带 HTML 标签的海阔文本解析为 List<InlineSpan>
  static InlineSpan parseSpans(String rawText, TextStyle baseStyle) {
    final clean = stripQuotes(rawText);

    // 如果不含任何 HTML 标签，直接返回纯文本 Span
    if (!clean.contains('<') || !clean.contains('>')) {
      return TextSpan(text: clean, style: baseStyle);
    }

    final List<TextSpan> spans = [];
    final tagRegex = RegExp(
      r'<(/)?([a-zA-Z0-9]+)([^>]*)>',
      caseSensitive: false,
    );
    int lastIndex = 0;

    bool isBold = false;
    bool isItalic = false;
    bool isSmall = false;
    Color? activeColor;

    for (final match in tagRegex.allMatches(clean)) {
      if (match.start > lastIndex) {
        final textSegment = clean.substring(lastIndex, match.start);
        if (textSegment.isNotEmpty) {
          var s = baseStyle;
          if (isBold) s = s.copyWith(fontWeight: FontWeight.bold);
          if (isItalic) s = s.copyWith(fontStyle: FontStyle.italic);
          if (isSmall) s = s.copyWith(fontSize: (s.fontSize ?? 14) * 0.85);
          if (activeColor != null) s = s.copyWith(color: activeColor);

          spans.add(TextSpan(text: textSegment, style: s));
        }
      }

      final isClosing = match.group(1) == '/';
      final tagName = match.group(2)?.toLowerCase() ?? '';
      final rawAttrs = match.group(3) ?? '';

      if (tagName == 'b' || tagName == 'strong') {
        isBold = !isClosing;
      } else if (tagName == 'i' || tagName == 'em') {
        isItalic = !isClosing;
      } else if (tagName == 'small') {
        isSmall = !isClosing;
      } else if (tagName == 'font' || tagName == 'span') {
        if (isClosing) {
          activeColor = null;
        } else {
          // 提取 color 属性：支持 color="#9F5F9F"、color='#9F5F9F'、color=#9F5F9F 或 style="color:..."
          final colorMatch = RegExp(
            r'color\s*=\s*["\x27]?([#a-zA-Z0-9]+)["\x27]?',
            caseSensitive: false,
          ).firstMatch(rawAttrs);

          if (colorMatch != null) {
            activeColor = _parseColor(colorMatch.group(1)!);
          } else {
            final styleMatch = RegExp(
              r'style\s*=\s*["\x27][^"\x27]*color\s*:\s*([#a-zA-Z0-9]+)[^"\x27]*["\x27]',
              caseSensitive: false,
            ).firstMatch(rawAttrs);
            if (styleMatch != null) {
              activeColor = _parseColor(styleMatch.group(1)!);
            }
          }
        }
      }

      lastIndex = match.end;
    }

    if (lastIndex < clean.length) {
      final tail = clean.substring(lastIndex);
      if (tail.isNotEmpty) {
        var s = baseStyle;
        if (isBold) s = s.copyWith(fontWeight: FontWeight.bold);
        if (isItalic) s = s.copyWith(fontStyle: FontStyle.italic);
        if (isSmall) s = s.copyWith(fontSize: (s.fontSize ?? 14) * 0.85);
        if (activeColor != null) s = s.copyWith(color: activeColor);

        spans.add(TextSpan(text: tail, style: s));
      }
    }

    if (spans.isEmpty) {
      return TextSpan(text: clean, style: baseStyle);
    }

    return TextSpan(children: spans);
  }

  /// 解析颜色值 (支持 #RRGGBB, #RGB, 常见英文颜色名)
  static Color? _parseColor(String colorStr) {
    var c = colorStr.trim().replaceAll('"', '').replaceAll("'", '');
    if (c.startsWith('#')) {
      c = c.substring(1);
      if (c.length == 3) {
        c = '${c[0]}${c[0]}${c[1]}${c[1]}${c[2]}${c[2]}';
      }
      if (c.length == 6) {
        c = 'FF$c';
      }
      final val = int.tryParse(c, radix: 16);
      if (val != null) return Color(val);
    }

    switch (c.toLowerCase()) {
      case 'red':
        return Colors.red;
      case 'blue':
        return Colors.blue;
      case 'green':
        return Colors.green;
      case 'yellow':
        return Colors.yellow;
      case 'grey':
      case 'gray':
        return Colors.grey;
      case 'purple':
        return Colors.purple;
      case 'orange':
        return Colors.orange;
      case 'pink':
        return Colors.pink;
      case 'cyan':
        return Colors.cyan;
    }

    return null;
  }

  @override
  Widget build(BuildContext context) {
    final defaultStyle = DefaultTextStyle.of(context).style;
    final effectiveStyle = style != null ? defaultStyle.merge(style) : defaultStyle;

    final clean = stripQuotes(text);
    if (!clean.contains('<') || !clean.contains('>')) {
      return Text(
        clean,
        style: effectiveStyle,
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: overflow,
      );
    }

    return Text.rich(
      parseSpans(clean, effectiveStyle),
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
    );
  }
}
