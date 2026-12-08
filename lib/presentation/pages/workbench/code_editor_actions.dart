import 'package:flutter/material.dart';
import '../../../core/rules/hiker_js_formatter.dart';
import '../../../core/workbench/code_language.dart';
import 'code_syntax_controller.dart';

/// 跨编辑器复用的文本编辑、查找替换与轻量格式化辅助工具
class CodeEditorActions {
  CodeEditorActions._();

  static (int line, int col, int total) calcCursorStats(TextEditingController ctrl) {
    final text = ctrl.text;
    final total = text.isEmpty ? 1 : '\n'.allMatches(text).length + 1;
    final rawOffset = ctrl.selection.baseOffset;
    if (rawOffset < 0 || rawOffset > text.length) {
      return (1, 1, total);
    }
    final prefix = text.substring(0, rawOffset);
    final lineBreaks = '\n'.allMatches(prefix).length;
    final lastBreak = prefix.lastIndexOf('\n');
    final col = lastBreak < 0 ? rawOffset + 1 : rawOffset - lastBreak;
    return (lineBreaks + 1, col, total);
  }

  static void insertSnippet(
    TextEditingController ctrl,
    String snippet, {
    int? cursorBackOffset,
  }) {
    final text = ctrl.text;
    final sel = ctrl.selection;
    final start = sel.isValid && sel.start >= 0 ? sel.start : text.length;
    final end = sel.isValid && sel.end >= 0 ? sel.end : text.length;
    final nextText = text.replaceRange(start, end, snippet);
    var nextOffset = start + snippet.length;
    if (cursorBackOffset != null && cursorBackOffset > 0 && nextOffset >= cursorBackOffset) {
      nextOffset -= cursorBackOffset;
    }
    ctrl.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextOffset),
    );
  }

  static void indentAtCursor(TextEditingController ctrl) {
    insertSnippet(ctrl, '  ');
  }

  /// 替换当前高亮匹配项并返回更新后的总匹配数
  static int replaceCurrent(
    CodeSyntaxController ctrl,
    String query,
    String replacement,
    int activeIndex,
  ) {
    final matches = ctrl.findMatches(query);
    if (matches.isEmpty) return 0;
    final safeIdx = (activeIndex >= 0 && activeIndex < matches.length) ? activeIndex : 0;
    final hit = matches[safeIdx];
    final nextText = ctrl.text.replaceRange(hit.start, hit.end, replacement);
    final nextCursor = hit.start + replacement.length;
    ctrl.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextCursor),
    );
    return ctrl.findMatches(query).length;
  }

  /// 全部替换并返回替换次数
  static int replaceAll(
    CodeSyntaxController ctrl,
    String query,
    String replacement,
  ) {
    final matches = ctrl.findMatches(query);
    if (matches.isEmpty) return 0;
    final buf = StringBuffer();
    var cursor = 0;
    for (final m in matches) {
      buf.write(ctrl.text.substring(cursor, m.start));
      buf.write(replacement);
      cursor = m.end;
    }
    buf.write(ctrl.text.substring(cursor));
    ctrl.value = TextEditingValue(
      text: buf.toString(),
      selection: const TextSelection.collapsed(offset: 0),
    );
    return matches.length;
  }

  /// 轻量安全的代码行级缩进格式化
  static String formatCode(String source, CodeLanguage language) {
    final normalized = source.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = normalized.split('\n');
    if (language == CodeLanguage.python) {
      return lines.map((l) => l.replaceFirst(RegExp(r'\s+$'), '')).join('\n');
    }
    if (language == CodeLanguage.html) {
      return _formatHtml(lines);
    }
    if (language == CodeLanguage.javascript) {
      return HikerJsFormatter.formatJs(source);
    }
    return _formatBraceLines(lines);
  }

  static String _formatBraceLines(List<String> lines) {
    var indent = 0;
    final out = <String>[];
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) {
        out.add('');
        continue;
      }
      final leadingClose = line.startsWith('}') || line.startsWith(']') || line.startsWith(')');
      if (leadingClose && indent > 0) indent -= 1;
      out.add('${'  ' * indent}$line');
      final delta = _countNetBraces(line);
      indent = (indent + delta + (leadingClose ? 1 : 0)).clamp(0, 32);
    }
    return out.join('\n');
  }

  static int _countNetBraces(String line) {
    var delta = 0;
    String? quote;
    var escaped = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (escaped) {
        escaped = false;
        continue;
      }
      if (ch == r'\') {
        escaped = true;
        continue;
      }
      if (quote != null) {
        if (ch == quote) quote = null;
        continue;
      }
      if (ch == '"' || ch == "'" || ch == '`') {
        quote = ch;
        continue;
      }
      if (ch == '/' && i + 1 < line.length && line[i + 1] == '/') break;
      if (ch == '{' || ch == '[') delta += 1;
      if (ch == '}' || ch == ']') delta -= 1;
    }
    return delta;
  }

  static String _formatHtml(List<String> lines) {
    var indent = 0;
    final out = <String>[];
    final openTag = RegExp(r'^<([a-zA-Z0-9-]+)(?:\s[^>]*)?>$');
    final closeTag = RegExp(r'^</([a-zA-Z0-9-]+)>$');
    const voidTags = {'meta', 'link', 'img', 'br', 'hr', 'input', '!doctype'};

    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) {
        out.add('');
        continue;
      }
      if (closeTag.hasMatch(line) && indent > 0) indent -= 1;
      out.add('${'  ' * indent}$line');
      final openMatch = openTag.firstMatch(line);
      if (openMatch != null) {
        final tag = openMatch.group(1)!.toLowerCase();
        if (!voidTags.contains(tag) && !line.endsWith('/>')) {
          indent = (indent + 1).clamp(0, 32);
        }
      }
    }
    return out.join('\n');
  }
}
