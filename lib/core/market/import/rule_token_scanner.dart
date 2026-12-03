/// 规则口令零回溯线性扫描工具
///
/// 避免在 500KB+ 超大规则载荷上运行无界/贪婪 `RegExp`，
/// 防止 Dart AOT (Android ARM64) 正则引擎触发 `Stack Overflow`。
class RuleTokenScanner {
  RuleTokenScanner._();

  static final RegExp _anchoredTagReg =
      RegExp(r'^[￥¥][ \t]*([a-zA-Z0-9_+/=]{1,64})[ \t]*[￥¥]');

  static bool isBase64CodeUnit(int c) =>
      (c >= 0x41 && c <= 0x5A) || // A-Z
      (c >= 0x61 && c <= 0x7A) || // a-z
      (c >= 0x30 && c <= 0x39) || // 0-9
      c == 0x2B || // +
      c == 0x2F || // /
      c == 0x3D || // =
      c == 0x5F || // _
      c == 0x2D; // -

  static bool isWhitespaceCodeUnit(int c) =>
      c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D;

  /// 扫描文本中所有非纯数字的 `￥tag￥` 标记（锚定 80 字符切片，零全文正则开销）
  static List<({int start, int end, String tag})> findTagMatches(String text) {
    final matches = <({int start, int end, String tag})>[];
    final digitOnly = RegExp(r'^\d+$');
    for (int i = 0; i < text.length; i++) {
      final c = text.codeUnitAt(i);
      if (c != 0xFFE5 && c != 0x00A5) continue; // '￥' / '¥'
      final sliceEnd = (i + 80 < text.length) ? i + 80 : text.length;
      final m = _anchoredTagReg.firstMatch(text.substring(i, sliceEnd));
      if (m == null) continue;
      final tag = m.group(1)!.trim();
      if (tag.isEmpty || digitOnly.hasMatch(tag)) continue;
      matches.add((start: i, end: i + m.end, tag: tag));
      i += m.end - 1;
    }
    return matches;
  }

  /// 大小写不敏感匹配 ASCII 子串
  static bool _matchesAsciiLowerAt(String text, int start, String lowerTarget) {
    if (start < 0 || start + lowerTarget.length > text.length) return false;
    for (int i = 0; i < lowerTarget.length; i++) {
      var c = text.codeUnitAt(start + i);
      if (c >= 0x41 && c <= 0x5A) c |= 0x20;
      if (c != lowerTarget.codeUnitAt(i)) return false;
    }
    return true;
  }

  /// 线性提取所有 `base64://` / `rule://` 独立口令（大小写不敏感，零 RegExp 栈开销）
  static List<String> extractAllBase64Tokens(String text) {
    final tokens = <String>[];
    int idx = 0;
    while (idx < text.length) {
      final sep = text.indexOf('://', idx);
      if (sep == -1) break;

      int pos = -1;
      if (_matchesAsciiLowerAt(text, sep - 6, 'base64')) {
        pos = sep - 6;
      } else if (_matchesAsciiLowerAt(text, sep - 4, 'rule')) {
        pos = sep - 4;
      }
      if (pos == -1) {
        idx = sep + 3;
        continue;
      }

      int scan = sep + 3;
      if (scan < text.length && text.codeUnitAt(scan) == 0x40) {
        final closeLimit = (scan + 130 < text.length) ? scan + 130 : text.length;
        int closeAt = -1;
        for (int k = scan + 1; k < closeLimit; k++) {
          final ch = text.codeUnitAt(k);
          if (ch == 0x0A || ch == 0x0D) break;
          if (ch == 0x40) {
            closeAt = k;
            break;
          }
        }
        if (closeAt > scan + 1) {
          scan = closeAt + 1;
        }
      }
      final bodyStart = scan;
      while (scan < text.length && isBase64CodeUnit(text.codeUnitAt(scan))) {
        scan++;
      }
      if (scan - bodyStart >= 6) {
        tokens.add(text.substring(pos, scan).trim());
        idx = scan;
      } else {
        idx = sep + 3;
      }
    }
    return tokens;
  }

  /// 从指定偏移扫描连续 Base64 载荷（跳过空白字符）
  static String extractBase64Body(String text, int start) {
    final buf = StringBuffer();
    for (int i = start; i < text.length; i++) {
      final c = text.codeUnitAt(i);
      if (isBase64CodeUnit(c)) {
        buf.writeCharCode(c);
      } else if (isWhitespaceCodeUnit(c)) {
        continue;
      } else {
        break;
      }
    }
    return buf.toString();
  }

  /// 校验整段文本是否为纯 Base64 载荷并去除空白
  static String? extractBase64IfWhole(String text) {
    final buf = StringBuffer();
    for (int i = 0; i < text.length; i++) {
      final c = text.codeUnitAt(i);
      if (isBase64CodeUnit(c)) {
        buf.writeCharCode(c);
      } else if (isWhitespaceCodeUnit(c)) {
        continue;
      } else {
        return null;
      }
    }
    final res = buf.toString();
    return res.isEmpty ? null : res;
  }

  /// 提取最外层 JSON 对象/数组切片（替代贪婪 `[\s\S]*` 正则）
  static String? extractOuterJsonSlice(String text) {
    final objStart = text.indexOf('{');
    final arrStart = text.indexOf('[');
    if (objStart == -1 && arrStart == -1) return null;
    final useObj = objStart != -1 && (arrStart == -1 || objStart <= arrStart);
    final start = useObj ? objStart : arrStart;
    final end = text.lastIndexOf(useObj ? '}' : ']');
    if (end <= start) return null;
    return text.substring(start, end + 1);
  }
}
