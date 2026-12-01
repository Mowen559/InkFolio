import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// 海阔视界富文本与高亮标记渲染组件 (HikerRichText)
///
/// 核心职责：
/// 1. 自动剥离海阔专有的三引号/四引号（““””、””、""""、""、'' 等）选中标记；
/// 2. 深度解析内嵌的 HTML 标签（`<b>`、`<strong>`、`<font color=...>`、`<small>`、`<big>`、`<a>`、`<br>`、`<u>`、`<strike>`、`<i>` 等）；
/// 3. 支持超链接交互点击回调（`onLinkTap`），自动唤起对应海阔路由动作；
/// 4. 提供纯文本提取与高亮判断 API，确保 100% 不向界面泄露任何原始 HTML 源代码或双引号。
class HikerRichText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final TextAlign textAlign;
  final int? maxLines;
  final TextOverflow overflow;
  final void Function(String url)? onLinkTap;

  const HikerRichText({
    super.key,
    required this.text,
    this.style,
    this.textAlign = TextAlign.start,
    this.maxLines,
    this.overflow = TextOverflow.clip,
    this.onLinkTap,
  });

  static final RegExp _emptyQuotesReg = RegExp(r'''(?:[\u2018\u2019'`][\s\u00A0\u3000]*[\u2018\u2019'`]|[\u201C\u201D"][\s\u00A0\u3000]*[\u201C\u201D"]|[“”‘’"']{2,})''');
  static final RegExp _leadingEdgeQuotesReg = RegExp(r'''^[“”‘’"'\s\u3000\uFEFF\u200B\\]+''');
  static final RegExp _trailingEdgeQuotesReg = RegExp(r'''[“”‘’"'\s\u3000\uFEFF\u200B\\]+$''');
  static final RegExp _hasHtmlTagReg = RegExp(r'<[a-zA-Z0-9]+[^>]*>');
  static final RegExp _tagSplitReg = RegExp(r'''(<(?:[^>"']|"[^"]*"|'[^']*')+>)''');
  static final RegExp _htmlNumericEntityReg = RegExp(r'&#(\d+);');
  static final RegExp _brTagReg = RegExp(r'<br\s*/?>', caseSensitive: false);
  static final RegExp _anyHtmlTagReg = RegExp(r'<[^>]*>');
  static final RegExp _multiSpaceReg = RegExp(r'[ \t]{2,}');
  static final RegExp _smartQuoteHighlightReg = RegExp(r'[“\u201c][^”\u201d]+[”\u201d]');
  static final RegExp _fontColorAttrReg = RegExp(r'<font[^>]*color=[\"\x27]?([^\"\\x27>]+)[\"\x27]?', caseSensitive: false);
  static final RegExp _spanTagRegex = RegExp(r'''<(/)?([a-zA-Z0-9]+)((?:[^>"']|"[^"]*"|'[^']*')*)>''', caseSensitive: false);
  static final RegExp _hrefAttrReg = RegExp(r'''href\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))''', caseSensitive: false);
  static final RegExp _colorAttrReg = RegExp(r'color\s*=\s*["\x27]?([^"\x27\s>]+)["\x27]?', caseSensitive: false);
  static final RegExp _styleColorAttrReg = RegExp(r'color\s*:\s*([^;"\x27\s>]+)', caseSensitive: false);
  static final RegExp _bgAttrReg = RegExp(r'background(?:-color)?\s*=\s*["\x27]?([^"\x27\s>]+)["\x27]?', caseSensitive: false);
  static final RegExp _styleBgAttrReg = RegExp(r'background(?:-color)?\s*:\s*([^;"\x27\s>]+)', caseSensitive: false);

  /// 安全清洗文本片段中残存的无语义空引号对与乱象字符（对齐 PC 端 hiker-media-title.ts）
  static String cleanEmptyQuotesPart(String t) {
    if (t.isEmpty) return t;
    return t.replaceAll(_emptyQuotesReg, '').replaceAll(_leadingEdgeQuotesReg, '').replaceAll(_trailingEdgeQuotesReg, '');
  }

  /// 剥离文本与 HTML 内部文本片段中残存的无语义引号（含““””、””、""""、''），完美保护 HTML 标签结构
  static String stripQuotes(String s) {
    if (s.isEmpty) return s;
    var value = s.trim();

    if (_hasHtmlTagReg.hasMatch(value)) {
      final matches = _tagSplitReg.allMatches(value);
      final List<String> resultTokens = [];
      int cursor = 0;
      for (final m in matches) {
        if (m.start > cursor) {
          resultTokens.add(cleanEmptyQuotesPart(value.substring(cursor, m.start).replaceAll('&nbsp;', ' ')));
        }
        resultTokens.add(m.group(0)!);
        cursor = m.end;
      }
      if (cursor < value.length) {
        resultTokens.add(cleanEmptyQuotesPart(value.substring(cursor).replaceAll('&nbsp;', ' ')));
      }
      return resultTokens.join('').trim();
    }

    return cleanEmptyQuotesPart(value).trim();
  }

  /// 迭代解码 HTML 字符实体（兼容源站双重转义 `&amp;nbsp;` -> `&nbsp;` -> 空格）
  static String decodeHtmlEntities(String rawText) {
    if (rawText.isEmpty || !rawText.contains('&')) return rawText;
    var clean = rawText;
    for (var pass = 0; pass < 2 && clean.contains('&'); pass++) {
      clean = clean
          .replaceAll('&amp;', '&')
          .replaceAll('&nbsp;', ' ')
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>')
          .replaceAll('&quot;', '"')
          .replaceAll('&#39;', "'")
          .replaceAll('&apos;', "'")
          .replaceAll('&ldquo;', '“')
          .replaceAll('&rdquo;', '”')
          .replaceAll('&lsquo;', '‘')
          .replaceAll('&rsquo;', '’')
          .replaceAll('&hellip;', '…')
          .replaceAll('&mdash;', '—')
          .replaceAll('&ndash;', '–');
      clean = clean.replaceAllMapped(_htmlNumericEntityReg, (m) {
        final code = int.tryParse(m.group(1) ?? '');
        if (code == null || code <= 0) return m.group(0)!;
        return code == 160 ? ' ' : String.fromCharCode(code);
      });
    }
    return clean;
  }

  /// 提取纯净文本 (剥离所有引号与 HTML 标签并还原字符实体)
  static String getPlainText(String rawText) {
    var clean = stripQuotes(rawText)
        .replaceAll(_brTagReg, '\n')
        .replaceAll(_anyHtmlTagReg, '');
    clean = decodeHtmlEntities(clean);
    return clean.replaceAll(_multiSpaceReg, ' ').trim();
  }

  /// 判定是否包含海阔高亮/选中标记
  static bool isHighlighted(String rawText) {
    if (rawText.isEmpty) return false;
    final strippedQuotes = rawText
        .replaceAll('““””', '')
        .replaceAll('""""', '')
        .replaceAll('“”', '')
        .replaceAll('""', '')
        .trim();
    if (strippedQuotes.isEmpty) return false;
    if (_smartQuoteHighlightReg.hasMatch(strippedQuotes)) return true;

    final fontMatch = _fontColorAttrReg.firstMatch(strippedQuotes);
    if (fontMatch != null) {
      final colorStr = fontMatch.group(1)?.toLowerCase().trim();
      if (colorStr != null &&
          colorStr != '#ffffff' &&
          colorStr != 'white' &&
          colorStr != '#fff' &&
          colorStr != '#000000' &&
          colorStr != 'black' &&
          colorStr != '#666666' &&
          colorStr != '#999999') {
        return true;
      }
    }

    return strippedQuotes.contains('✓') || strippedQuotes.contains('✔');
  }

  /// 根据当前主题明暗度与透明混合后的真实视觉亮度，自动修正极浅/极深文字颜色，防止白底浅字或黑底深字不可见
  static Color _adaptColorForBrightness(Color color, Brightness? brightness, Color? fallbackColor) {
    if (brightness == null || color.alpha == 0) return color;
    final bg = brightness == Brightness.light ? Colors.white : const Color(0xFF1E1E1E);
    final blended = color.alpha < 255 ? Color.alphaBlend(color, bg) : color;
    final lum = blended.computeLuminance();
    if (brightness == Brightness.light && lum > 0.40) {
      final hsl = HSLColor.fromColor(blended);
      if (hsl.saturation > 0.25) {
        return hsl.withLightness(0.38).toColor();
      }
      return fallbackColor ?? const Color(0xFF4B5563);
    }
    if (brightness == Brightness.dark && lum < 0.12) {
      final hsl = HSLColor.fromColor(blended);
      if (hsl.saturation > 0.25) {
        return hsl.withLightness(0.72).toColor();
      }
      return fallbackColor ?? const Color(0xFFD1D5DB);
    }
    return color;
  }

  /// 将带 HTML 标签的海阔文本解析为 List<InlineSpan>
  static InlineSpan parseSpans(
    String rawText,
    TextStyle baseStyle, {
    void Function(String url)? onLinkTap,
    Color? linkColor,
    Brightness? brightness,
  }) {
    final clean = stripQuotes(rawText);

    // 如果不含任何 HTML 标签，直接返回纯文本 Span
    if (!clean.contains('<') || !clean.contains('>')) {
      return TextSpan(text: clean, style: baseStyle);
    }

    final List<InlineSpan> spans = [];
    final tagRegex = _spanTagRegex;
    int lastIndex = 0;

    bool isBold = false;
    bool isItalic = false;
    bool isSmall = false;
    bool isBig = false;
    bool isUnderline = false;
    bool isStrike = false;
    Color? activeColor;
    Color? activeBackgroundColor;
    String? currentHref;

    InlineSpan buildSpan(String textSeg, TextStyle s) {
      if (activeBackgroundColor != null) {
        Widget badge = Container(
          margin: const EdgeInsets.symmetric(horizontal: 2.5, vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
          decoration: BoxDecoration(
            color: activeBackgroundColor,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            textSeg,
            style: TextStyle(
              color: activeColor ?? Colors.white,
              fontSize: (s.fontSize ?? 14) * 0.82,
              fontWeight: FontWeight.w600,
              height: 1.15,
            ),
          ),
        );

        if (currentHref != null && onLinkTap != null) {
          final href = currentHref;
          badge = GestureDetector(
            onTap: () => onLinkTap(href),
            child: badge,
          );
        }

        return WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: badge,
        );
      }

      if (currentHref != null && onLinkTap != null) {
        final href = currentHref;
        return TextSpan(
          text: textSeg,
          style: s,
          recognizer: TapGestureRecognizer()
            ..onTap = () {
              onLinkTap(href);
            },
        );
      }

      return TextSpan(text: textSeg, style: s);
    }

    for (final match in tagRegex.allMatches(clean)) {
      if (match.start > lastIndex) {
        var textSegment = clean.substring(lastIndex, match.start);
        textSegment = cleanEmptyQuotesPart(textSegment)
            .replaceAll('&nbsp;', ' ')
            .replaceAll('&amp;', '&')
            .replaceAll('&lt;', '<')
            .replaceAll('&gt;', '>');
        if (textSegment.isNotEmpty) {
          var s = baseStyle;
          if (isBold) s = s.copyWith(fontWeight: FontWeight.bold);
          if (isItalic) s = s.copyWith(fontStyle: FontStyle.italic);
          if (isSmall) s = s.copyWith(fontSize: (s.fontSize ?? 14) * 0.85);
          if (isBig) s = s.copyWith(fontSize: (s.fontSize ?? 14) * 1.2, fontWeight: FontWeight.bold);
          if (isUnderline || currentHref != null) {
            s = s.copyWith(
              decoration: TextDecoration.underline,
              decorationColor: currentHref != null ? (linkColor ?? Colors.blue) : null,
            );
          }
          if (isStrike) s = s.copyWith(decoration: TextDecoration.lineThrough);

          if (currentHref != null) {
            s = s.copyWith(
              color: linkColor ?? Colors.blue,
              fontWeight: FontWeight.w600,
            );
          } else if (activeColor != null) {
            final effectiveColor = activeBackgroundColor != null
                ? activeColor
                : _adaptColorForBrightness(activeColor, brightness, baseStyle.color);
            s = s.copyWith(color: effectiveColor);
          }

          spans.add(buildSpan(textSegment, s));
        }
      }

      final isClosing = match.group(1) == '/';
      final tagName = match.group(2)?.toLowerCase() ?? '';
      final rawAttrs = match.group(3) ?? '';

      if (tagName == 'br') {
        spans.add(const TextSpan(text: '\n'));
      } else if (tagName == 'b' || tagName == 'strong') {
        isBold = !isClosing;
      } else if (tagName == 'i' || tagName == 'em') {
        isItalic = !isClosing;
      } else if (tagName == 'small') {
        isSmall = !isClosing;
      } else if (tagName == 'big') {
        isBig = !isClosing;
      } else if (tagName == 'u') {
        isUnderline = !isClosing;
      } else if (tagName == 'strike' || tagName == 's') {
        isStrike = !isClosing;
      } else if (tagName == 'a') {
        if (isClosing) {
          currentHref = null;
        } else {
          final hrefMatch = _hrefAttrReg.firstMatch(rawAttrs);
          if (hrefMatch != null) {
            final rawHref = hrefMatch.group(1) ?? hrefMatch.group(2) ?? hrefMatch.group(3) ?? '';
            currentHref = rawHref
                .replaceAll('&amp;', '&')
                .replaceAll('&quot;', '"')
                .replaceAll('&#39;', "'")
                .replaceAll('&apos;', "'")
                .replaceAll('&lt;', '<')
                .replaceAll('&gt;', '>');
          }
        }
      } else if (tagName == 'font' || tagName == 'span') {
        if (isClosing) {
          activeColor = null;
          activeBackgroundColor = null;
        } else {
          final colorMatch = _colorAttrReg.firstMatch(rawAttrs);
          if (colorMatch != null) {
            activeColor = parseColor(colorMatch.group(1));
          } else {
            final styleColorMatch = _styleColorAttrReg.firstMatch(rawAttrs);
            if (styleColorMatch != null) activeColor = parseColor(styleColorMatch.group(1));
          }

          final bgMatch = _bgAttrReg.firstMatch(rawAttrs);
          if (bgMatch != null) {
            activeBackgroundColor = parseColor(bgMatch.group(1));
          } else {
            final styleBgMatch = _styleBgAttrReg.firstMatch(rawAttrs);
            if (styleBgMatch != null) activeBackgroundColor = parseColor(styleBgMatch.group(1));
          }
        }
      }

      lastIndex = match.end;
    }

    if (lastIndex < clean.length) {
      var tail = clean.substring(lastIndex);
      tail = cleanEmptyQuotesPart(tail)
          .replaceAll('&nbsp;', ' ')
          .replaceAll('&amp;', '&')
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>');
      if (tail.isNotEmpty) {
        var s = baseStyle;
        if (isBold) s = s.copyWith(fontWeight: FontWeight.bold);
        if (isItalic) s = s.copyWith(fontStyle: FontStyle.italic);
        if (isSmall) s = s.copyWith(fontSize: (s.fontSize ?? 14) * 0.85);
        if (isBig) s = s.copyWith(fontSize: (s.fontSize ?? 14) * 1.2, fontWeight: FontWeight.bold);
        if (isUnderline || currentHref != null) {
          s = s.copyWith(
            decoration: TextDecoration.underline,
            decorationColor: currentHref != null ? (linkColor ?? Colors.blue) : null,
          );
        }
        if (isStrike) s = s.copyWith(decoration: TextDecoration.lineThrough);

        if (currentHref != null) {
          s = s.copyWith(
            color: linkColor ?? Colors.blue,
            fontWeight: FontWeight.w600,
          );
        } else if (activeColor != null) {
          final effectiveColor = activeBackgroundColor != null
              ? activeColor
              : _adaptColorForBrightness(activeColor, brightness, baseStyle.color);
          s = s.copyWith(color: effectiveColor);
        }

        spans.add(buildSpan(tail, s));
      }
    }

    if (spans.isEmpty) {
      return TextSpan(text: clean, style: baseStyle);
    }

    return TextSpan(children: spans);
  }

  /// 解析颜色值 (支持 #AARRGGBB, #RRGGBB, #RGB, rgba(...), rgb(...), 常见英文颜色名)
  static Color? parseColor(String? colorStr) {
    if (colorStr == null || colorStr.trim().isEmpty) return null;
    var c = colorStr.trim().replaceAll('"', '').replaceAll("'", '');
    if (c.startsWith('#')) {
      c = c.substring(1);
      if (c.length == 3) {
        c = '${c[0]}${c[0]}${c[1]}${c[1]}${c[2]}${c[2]}';
      }
      if (c.length == 6) {
        c = 'FF$c';
      }
      if (c.length == 8) {
        final val = int.tryParse(c, radix: 16);
        if (val != null) return Color(val);
      }
      final val = int.tryParse(c, radix: 16);
      if (val != null) return Color(val);
    }

    if (c.startsWith('rgba(') && c.endsWith(')')) {
      final parts = c.substring(5, c.length - 1).split(',');
      if (parts.length == 4) {
        final r = int.tryParse(parts[0].trim());
        final g = int.tryParse(parts[1].trim());
        final b = int.tryParse(parts[2].trim());
        final a = double.tryParse(parts[3].trim());
        if (r != null && g != null && b != null && a != null) {
          final alphaInt = (a * 255).round().clamp(0, 255);
          return Color.fromARGB(alphaInt, r, g, b);
        }
      }
    } else if (c.startsWith('rgb(') && c.endsWith(')')) {
      final parts = c.substring(4, c.length - 1).split(',');
      if (parts.length >= 3) {
        final r = int.tryParse(parts[0].trim());
        final g = int.tryParse(parts[1].trim());
        final b = int.tryParse(parts[2].trim());
        if (r != null && g != null && b != null) {
          return Color.fromARGB(255, r, g, b);
        }
      }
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
      case 'white':
        return Colors.white;
      case 'black':
        return Colors.black;
      case 'amber':
        return Colors.amber;
      case 'teal':
        return Colors.teal;
      case 'transparent':
        return Colors.transparent;
    }

    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
      parseSpans(
        clean,
        effectiveStyle,
        onLinkTap: onLinkTap,
        linkColor: theme.colorScheme.primary,
        brightness: theme.brightness,
      ),
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
    );
  }
}
