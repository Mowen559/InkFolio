import 'package:flutter/material.dart';
import '../../../core/workbench/code_language.dart';

/// JetBrains New UI / Darcula 风格轻量级多语言语法高亮编辑器控制器
class CodeSyntaxController extends TextEditingController {
  CodeLanguage language;

  CodeSyntaxController({
    required this.language,
    super.text,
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

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final base = style ?? const TextStyle(color: Color(0xFFBCBEC4), fontSize: 13.5, height: 1.55);
    final src = text;
    if (src.isEmpty) return TextSpan(style: base, text: src);

    final spans = <InlineSpan>[];
    var cursor = 0;

    for (final m in _tokenRegex.allMatches(src)) {
      if (m.start > cursor) {
        spans.add(TextSpan(text: src.substring(cursor, m.start), style: base));
      }
      final tok = m.group(0)!;
      spans.add(TextSpan(text: tok, style: _styleForToken(tok, base)));
      cursor = m.end;
    }

    if (cursor < src.length) {
      spans.add(TextSpan(text: src.substring(cursor), style: base));
    }
    return TextSpan(style: base, children: spans);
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
    if (_builtins.contains(tok)) {
      return base.copyWith(color: const Color(0xFF56A8F5));
    }
    if (tok.isNotEmpty && tok[0].toUpperCase() == tok[0] && RegExp(r'^[A-Z][A-Za-z0-9_]+$').hasMatch(tok)) {
      return base.copyWith(color: const Color(0xFFBCBEC4));
    }
    return base;
  }
}
