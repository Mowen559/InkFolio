import 'package:flutter/material.dart';
import '../../../core/workbench/code_language.dart';

/// JetBrains New UI / Darcula 风格轻量级多语言与 Hiker JS 语法高亮控制器
class CodeSyntaxController extends TextEditingController {
  /// 超过该字符数时自动跳过全量正则语法着色，防止大脚本编辑掉帧
  static const int maxHighlightChars = 80000;

  CodeLanguage language;
  String searchHighlightQuery;
  int activeSearchMatchIndex;

  CodeSyntaxController({
    required this.language,
    super.text,
    this.searchHighlightQuery = '',
    this.activeSearchMatchIndex = -1,
  });

  static final RegExp _tokenRegex = RegExp(
    r'(\/\/[^\n]*|#[^\n]*|\/\*[\s\S]*?\*\/|<!--[\s\S]*?-->|'
    r'"(?:\\.|[^"\\])*"|'
    r"'(?:\\.|[^'\\])*'|"
    r'`(?:\\.|[^`\\])*`|'
    r'\b\d+(?:\.\d+)?\b|'
    r'\b[A-Za-z_][A-Za-z0-9_]*\b)',
  );

  static const Set<String> _keywords = {
    'abstract', 'as', 'async', 'await', 'bool', 'boolean', 'break', 'case', 'catch', 'chan',
    'class', 'const', 'continue', 'def', 'default', 'defer', 'do', 'double', 'elif', 'else',
    'enum', 'export', 'extends', 'false', 'final', 'finally', 'float', 'for', 'from', 'func',
    'function', 'go', 'if', 'implements', 'import', 'in', 'int', 'interface', 'lambda', 'let',
    'long', 'map', 'new', 'null', 'nil', 'None', 'package', 'private', 'protected', 'public',
    'raise', 'return', 'static', 'struct', 'switch', 'this', 'throw', 'true', 'True', 'False',
    'try', 'type', 'typeof', 'var', 'void', 'while', 'with', 'yield',
  };

  static const Set<String> _builtins = {
    'console', 'Math', 'JSON', 'Array', 'Object', 'String', 'Number', 'System', 'print',
    'println', 'fmt', 'len', 'range', 'runtime', 'document', 'window', 'Main',
  };

  static const Set<String> _hikerApis = {
    'setResult', 'addListener', 'fetch', 'request', 'fetchAsync', 'pdfa', 'pdfh', 'pd',
    'parseDomForArray', 'parseDomForHtml', 'parseDom', 'getVar', 'putVar', 'clearVar',
    'getMyVar', 'putMyVar', 'clearMyVar', 'getItem', 'setItem', 'clearItem', 'getPublicItem',
    'setPublicItem', 'clearPublicItem', 'initConfig', 'getRule', 'require', 'exports', 'log',
    'toast', 'confirm', 'refreshPage', 'back', 'setPageTitle', 'setPagePicUrl', 'evalPrivate',
    'md5', 'base64Encode', 'base64Decode',
  };

  static const Set<String> _hikerGlobals = {
    'MY_URL', 'MY_PAGE', 'MY_RULE', 'MY_HOME', 'MY_TYPE', 'MY_PARAMS', 'MY_PRE_HTML',
    'MY_CATE', 'MY_INDEX', 'MY_KEYWORD', 'MOBILE_UA', 'PC_UA', 'input', 'js',
  };

  /// 计算查找词在文本中的所有匹配区间
  List<({int start, int end})> findMatches(String query) {
    final q = query.trim();
    if (q.isEmpty || text.isEmpty) return const [];
    final lowerText = text.toLowerCase();
    final lowerQ = q.toLowerCase();
    final matches = <({int start, int end})>[];
    var offset = 0;
    while (true) {
      final idx = lowerText.indexOf(lowerQ, offset);
      if (idx < 0) break;
      matches.add((start: idx, end: idx + q.length));
      offset = idx + q.length;
    }
    return matches;
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final base = style ?? const TextStyle(color: Color(0xFFBCBEC4), fontSize: 13.5, height: 1.55);
    final src = text;
    if (src.isEmpty) return TextSpan(style: base, text: src);

    final matches = findMatches(searchHighlightQuery);
    if (src.length > maxHighlightChars) {
      if (matches.isEmpty) return TextSpan(style: base, text: src);
      final plainSpans = <InlineSpan>[];
      _appendSegmentWithSearch(plainSpans, src, 0, src.length, base, matches);
      return TextSpan(style: base, children: plainSpans);
    }
    final spans = <InlineSpan>[];
    var cursor = 0;

    for (final m in _tokenRegex.allMatches(src)) {
      if (m.start > cursor) {
        _appendSegmentWithSearch(spans, src, cursor, m.start, base, matches);
      }
      final tok = m.group(0)!;
      _appendSegmentWithSearch(spans, src, m.start, m.end, _styleForToken(tok, base), matches);
      cursor = m.end;
    }

    if (cursor < src.length) {
      _appendSegmentWithSearch(spans, src, cursor, src.length, base, matches);
    }
    return TextSpan(style: base, children: spans);
  }

  void _appendSegmentWithSearch(
    List<InlineSpan> spans,
    String src,
    int segStart,
    int segEnd,
    TextStyle tokenStyle,
    List<({int start, int end})> matches,
  ) {
    if (matches.isEmpty) {
      spans.add(TextSpan(text: src.substring(segStart, segEnd), style: tokenStyle));
      return;
    }
    var pos = segStart;
    for (var i = 0; i < matches.length; i++) {
      final match = matches[i];
      if (match.end <= pos) continue;
      if (match.start >= segEnd) break;
      final hitStart = match.start > pos ? match.start : pos;
      final hitEnd = match.end < segEnd ? match.end : segEnd;
      if (hitStart > pos) {
        spans.add(TextSpan(text: src.substring(pos, hitStart), style: tokenStyle));
      }
      final isCurrent = i == activeSearchMatchIndex;
      spans.add(TextSpan(
        text: src.substring(hitStart, hitEnd),
        style: tokenStyle.copyWith(
          backgroundColor: isCurrent ? const Color(0xFFE5A00D) : const Color(0x66E5A00D),
          color: isCurrent ? const Color(0xFF1A1A1A) : tokenStyle.color,
        ),
      ));
      pos = hitEnd;
    }
    if (pos < segEnd) {
      spans.add(TextSpan(text: src.substring(pos, segEnd), style: tokenStyle));
    }
  }

  TextStyle _styleForToken(String tok, TextStyle base) {
    final isHtml = language == CodeLanguage.html;
    if (tok.startsWith('//') ||
        tok.startsWith('/*') ||
        tok.startsWith('<!--') ||
        (!isHtml && tok.startsWith('#'))) {
      return base.copyWith(color: const Color(0xFF7A7E85), fontStyle: FontStyle.italic);
    }
    if (tok.startsWith('"') || tok.startsWith("'") || tok.startsWith('`')) {
      return base.copyWith(color: const Color(0xFF6AAB73));
    }
    if (RegExp(r'^\d').hasMatch(tok)) {
      return base.copyWith(color: const Color(0xFF2AACB8));
    }
    if (_keywords.contains(tok)) {
      return base.copyWith(color: const Color(0xFFCF8E6D), fontWeight: FontWeight.w600);
    }
    if (_hikerGlobals.contains(tok)) {
      return base.copyWith(color: const Color(0xFFC77DBB), fontWeight: FontWeight.w600);
    }
    if (_hikerApis.contains(tok)) {
      return base.copyWith(color: const Color(0xFF4EC9B0), fontWeight: FontWeight.w500);
    }
    if (_builtins.contains(tok)) {
      return base.copyWith(color: const Color(0xFF56A8F5));
    }
    if (tok.isNotEmpty && tok[0].toUpperCase() == tok[0] && RegExp(r'^[A-Z][A-Za-z0-9_]+$').hasMatch(tok)) {
      return base.copyWith(color: const Color(0xFFBCBEC4));
    }
    return base;
  }
}
