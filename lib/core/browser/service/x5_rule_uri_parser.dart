import '../../router/hiker_action_parser.dart';

/// 解析 `x5Rule://` / `x5Lazy://` / `webRule://` 复合 URI：
/// 安全区分 `;{Header@Value}` 请求头块中的 `@` 与末尾 `@innerJs` 脚本分隔符。
class ParsedX5RuleUri {
  final String url;
  final Map<String, String> headers;
  final String innerJs;

  const ParsedX5RuleUri({
    required this.url,
    required this.headers,
    required this.innerJs,
  });
}

class X5RuleUriParser {
  X5RuleUriParser._();

  static final RegExp _prefixReg = RegExp(
    r'^(?:x5Rule|x5Lazy|webRule):\/\/',
    caseSensitive: false,
  );
  static final RegExp _jsPrefixReg = RegExp(r'^\s*\.?js:\s*', caseSensitive: false);

  /// 拆解 `url`、`headers`、`innerJs`；保护 `;{User-Agent@...&&Cookie@...}` 内的 `@` 与 `;`
  static ParsedX5RuleUri parse(
    String raw, {
    Map<String, String>? initialHeaders,
  }) {
    final stripped = raw.trim().replaceFirst(_prefixReg, '');
    final scriptSplit = _findScriptSeparatorIndex(stripped);

    final targetPart =
        scriptSplit >= 0 ? stripped.substring(0, scriptSplit).trim() : stripped;
    final rawJs =
        scriptSplit >= 0 ? stripped.substring(scriptSplit + 1).trim() : '';
    final innerJs = rawJs.replaceFirst(_jsPrefixReg, '').trim();

    final extracted = HikerActionParser.extractUrlAndHeaders(
      targetPart,
      initialHeaders: initialHeaders,
    );
    return ParsedX5RuleUri(
      url: extracted.url,
      headers: extracted.headers,
      innerJs: innerJs,
    );
  }

  /// 在跳过 `;{...}` 请求头块（以及引号内容）后查找脚本 `@` 分隔符位置
  static int _findScriptSeparatorIndex(String input) {
    var i = 0;
    while (i < input.length) {
      final ch = input[i];
      // 跳过 ;{ ... } 请求头块（兼容 %7B / %7D）
      if (ch == ';' && i + 1 < input.length) {
        final rest = input.substring(i + 1);
        final trimmedStart = rest.trimLeft();
        final wsOffset = rest.length - trimmedStart.length;
        if (trimmedStart.startsWith('{')) {
          final closeIdx = _findClosingBrace(input, i + 1 + wsOffset);
          if (closeIdx > 0) {
            i = closeIdx + 1;
            continue;
          }
        }
      }
      if (ch == '@') {
        final after = input.substring(i + 1);
        // 忽略 @Headers= / @Referer= / @User-Agent= / @Cookie= / @Origin= 等头语法
        final isHeaderSyntax = RegExp(
          r'^(?:Headers|User-Agent|Referer|Origin|Cookie|Authorization|Accept|Host)\s*[@=:]',
          caseSensitive: false,
        ).hasMatch(after);
        final isUrlEncodedHeader = after.startsWith('{') || after.startsWith('%7B');
        final looksLikeScript = RegExp(
          r'^\s*(?:\.?js:|function\b|\(|var\b|let\b|const\b|document\.|window\.|location\.|setTimeout|setInterval|fetch\b|fba\.|fy_bridge_app\.|\$|return\b|try\s*\{)',
          caseSensitive: false,
        ).hasMatch(after);
        if (!isHeaderSyntax && !isUrlEncodedHeader && looksLikeScript) {
          return i;
        }
      }
      i++;
    }
    return -1;
  }

  static int _findClosingBrace(String s, int openIdx) {
    var depth = 0;
    String? quote;
    for (var i = openIdx; i < s.length; i++) {
      final c = s[i];
      if (quote != null) {
        if (c == '\\' && i + 1 < s.length) {
          i++;
          continue;
        }
        if (c == quote) quote = null;
        continue;
      }
      if (c == '"' || c == "'") {
        quote = c;
      } else if (c == '{') {
        depth++;
      } else if (c == '}') {
        depth--;
        if (depth == 0) return i;
      }
    }
    return -1;
  }

  /// 构造页面内 `finishParse` 桥接垫片（对齐海阔 `fy_bridge_app.finishParse` / `fba.finishParse`）
  static String buildFinishParseBridgeJs(String innerJs) {
    final trimmed = innerJs.trim();
    if (trimmed.isEmpty) return '';
    return '''
      (() => {
        const recordParsed = (u) => {
          try {
            const s = (u == null ? '' : String(u)).trim();
            if (s && s !== 'hiker://empty' && s !== 'undefined' && s !== 'null') {
              window.__dcParsedMediaUrl = s;
            }
          } catch (_) {}
          return true;
        };
        window.fy_bridge_app = window.fy_bridge_app || {};
        if (typeof window.fy_bridge_app.finishParse !== 'function') {
          window.fy_bridge_app.finishParse = recordParsed;
        }
        window.fba = window.fba || window.fy_bridge_app;
        if (typeof window.fba.finishParse !== 'function') {
          window.fba.finishParse = recordParsed;
        }
        try {
          $trimmed
        } catch (_) {}
      })();
    ''';
  }
}
