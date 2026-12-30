import 'dart:convert';
import '../../engine/js_engine.dart';
import 'action_pipeline_splitter.dart';
import 'hiker_action_models.dart';

/// 脚本动作 (@lazyRule, input://, select://, confirm://) 与二级内联规则 (@rule=) 解析器
class ScriptActionParser {
  ScriptActionParser._();

  static final RegExp _leadingTagsRegex = RegExp(
    r'^(?:(?:#[^#]+#)+|(?:x5play|video):\/\/)+',
    caseSensitive: false,
  );
  static final RegExp _payloadSchemePrefix =
      RegExp(r'^[a-zA-Z][a-zA-Z0-9+.\-]*://(?=[\{\[])');
  static final RegExp _trailingTagRegex = RegExp(r'#[^#]+#');
  static final RegExp _headerSuffixRegex = RegExp(
    r'^(?:[;@]\s*(?:\{|%7B)|[;@]\s*(?:Headers|User-Agent|Referer|Origin|Cookie|Authorization|Accept|Host)\s*[@=])',
    caseSensitive: false,
  );

  /// 提取带可选前/后缀海阔修饰符（如 `#isMusic=true#`、`;{Referer@...}`）的顶层 JSON 对象或数组
  static ({dynamic decoded, String jsonSlice, String suffix})?
      extractJsonPayload(String rawText) {
    final clean = rawText
        .trim()
        .replaceFirst(_leadingTagsRegex, '')
        .trim()
        .replaceFirst(_payloadSchemePrefix, '')
        .trim();
    if (!clean.startsWith('{') && !clean.startsWith('[')) return null;

    final openChar = clean[0];
    final closeChar = openChar == '{' ? '}' : ']';
    int depth = 0;
    String? quote;
    bool escaped = false;
    int endIndex = -1;

    for (int i = 0; i < clean.length; i++) {
      final ch = clean[i];
      if (escaped) {
        escaped = false;
        continue;
      }
      if (quote != null) {
        if (ch == r'\') {
          escaped = true;
        } else if (ch == quote) {
          quote = null;
        }
        continue;
      }
      if (ch == '"' || ch == "'") {
        quote = ch;
      } else if (ch == openChar) {
        depth++;
      } else if (ch == closeChar) {
        depth--;
        if (depth == 0) {
          endIndex = i;
          break;
        }
      }
    }
    if (endIndex < 0) return null;

    final jsonSlice = clean.substring(0, endIndex + 1);
    final suffix = clean.substring(endIndex + 1).trim();
    if (suffix.isNotEmpty) {
      final nonTagRemainder = suffix.replaceAll(_trailingTagRegex, '').trim();
      if (nonTagRemainder.isNotEmpty &&
          !_headerSuffixRegex.hasMatch(nonTagRemainder)) {
        return null;
      }
    }

    try {
      final decoded = jsonDecode(jsonSlice);
      if (decoded is Map || decoded is List) {
        return (decoded: decoded, jsonSlice: jsonSlice, suffix: suffix);
      }
    } catch (_) {
      // 兼容海阔 x5Play://{urls:[...],names:[...],headers:[...]} 未加引号键名与单引号字符串的 JS 对象字面量
      final quoted = _quoteUnquotedObjectKeys(jsonSlice);
      if (quoted != null) {
        try {
          final decoded = jsonDecode(quoted);
          if (decoded is Map || decoded is List) {
            return (decoded: decoded, jsonSlice: quoted, suffix: suffix);
          }
        } catch (_) {}
      }
    }
    return null;
  }

  /// 在字符串字面量之外为未加引号的 JS 对象键名补双引号，并将单引号字符串转为双引号 JSON 字符串
  static String? _quoteUnquotedObjectKeys(String input) {
    final buf = StringBuffer();
    final identRe = RegExp(r'^([a-zA-Z_$][a-zA-Z0-9_$]*)(\s*:)');
    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      if (ch == '"') {
        buf.write(ch);
        var escaped = false;
        i++;
        while (i < input.length) {
          final c = input[i];
          buf.write(c);
          if (escaped) {
            escaped = false;
          } else if (c == r'\') {
            escaped = true;
          } else if (c == '"') {
            break;
          }
          i++;
        }
        continue;
      }
      if (ch == "'") {
        buf.write('"');
        var closed = false;
        i++;
        while (i < input.length) {
          final c = input[i];
          if (c == r'\' && i + 1 < input.length) {
            final n = input[i + 1];
            buf.write(n == "'" ? "'" : (n == '"' ? r'\"' : '$c$n'));
            i += 2;
            continue;
          }
          if (c == '"') {
            buf.write(r'\"');
            i++;
            continue;
          }
          if (c == "'") {
            buf.write('"');
            closed = true;
            break;
          }
          buf.write(c);
          i++;
        }
        if (!closed) return null;
        continue;
      }
      final prev = i > 0 ? input.substring(0, i).trimRight() : '';
      final afterKeyBoundary = prev.isEmpty || prev.endsWith('{') || prev.endsWith(',');
      if (afterKeyBoundary) {
        final m = identRe.firstMatch(input.substring(i));
        if (m != null) {
          buf.write('"${m.group(1)}"${m.group(2)}');
          i += m.group(0)!.length - 1;
          continue;
        }
      }
      buf.write(ch);
    }
    return buf.toString();
  }

  static bool isJsonPayload(String text) => extractJsonPayload(text) != null;

  static bool _isValidRulePrefix(String prefix) {
    final isProtocolUrl = prefix.startsWith('http://') ||
        prefix.startsWith('https://') ||
        prefix.startsWith('hiker://') ||
        prefix.startsWith('file://');
    final hasDisallowedQuotes = !isProtocolUrl &&
        (prefix.contains('"') || prefix.contains("'") || prefix.contains('`'));
    return !prefix.contains('\n') &&
        !prefix.contains('\r') &&
        !prefix.contains('.js:') &&
        !prefix.contains('js:') &&
        !hasDisallowedQuotes;
  }

  static HikerScriptAction? _parseJsonInteraction(String url) {
    final jsonMatch =
        RegExp(r'^(input|select|confirm):\/\/(\{[\s\S]*\})$').firstMatch(url);
    if (jsonMatch == null) return null;

    try {
      final rawJson = jsonMatch.group(2)!;
      dynamic parsed;
      try {
        parsed = jsonDecode(rawJson);
      } catch (_) {
        try {
          final sanitized = rawJson
              .replaceAll(r"\'", "'")
              .replaceAll(r'\x27', "'")
              .replaceAll(r'\x22', '"');
          parsed = jsonDecode(sanitized);
        } catch (_) {
          final jsMatch =
              RegExp(r'"js"\s*:\s*"(.*)"\s*\}?$', dotAll: true).firstMatch(rawJson);
          if (jsMatch != null) {
            final valMatch = RegExp(r'"value"\s*:\s*"([^"]*)"').firstMatch(rawJson);
            final hintMatch = RegExp(r'"hint"\s*:\s*"([^"]*)"').firstMatch(rawJson);
            final titleMatch =
                RegExp(r'"title"\s*:\s*"([^"]*)"').firstMatch(rawJson);
            parsed = {
              if (valMatch != null) 'value': valMatch.group(1),
              if (hintMatch != null) 'hint': hintMatch.group(1),
              if (titleMatch != null) 'title': titleMatch.group(1),
              'js': jsMatch
                  .group(1)!
                  .replaceAll(r'\"', '"')
                  .replaceAll(r'\n', '\n'),
            };
          }
        }
      }
      if (parsed is Map &&
          parsed['js'] != null &&
          parsed['js'].toString().trim().isNotEmpty) {
        final title =
            (parsed['title'] ?? parsed['hint'] ?? parsed['content'] ?? '')
                .toString()
                .trim();
        return HikerScriptAction(
          baseUrl: '${jsonMatch.group(1)}://$title',
          code: parsed['js'].toString().trim(),
          marker: jsonMatch.group(1)!,
          extra: Map<String, dynamic>.from(parsed),
        );
      }
    } catch (_) {}
    return null;
  }

  /// 解析脚本动作 (优先匹配 input/select/confirm 与 @lazyRule)
  static HikerScriptAction? parseScriptAction(String rawUrl) {
    final url = rawUrl.trim();
    if (url.isEmpty) return null;

    final jsonInteraction = _parseJsonInteraction(url);
    if (jsonInteraction != null) return jsonInteraction;

    final interactionMatch = RegExp(
      r'^(input|select|confirm):\/\/([\s\S]*?)(?:@)?(?:lazyRule=|rule=)?(?:\.js:|js:)([\s\S]+)$',
    ).firstMatch(url);
    if (interactionMatch != null) {
      return HikerScriptAction(
        baseUrl: '${interactionMatch.group(1)}://${interactionMatch.group(2)}',
        code: interactionMatch.group(3)!,
        marker: interactionMatch.group(1)!,
      );
    }

    for (final marker in const ['lazyRule', 'lazy', 'webLazyRule']) {
      final token = '@$marker=';
      final index = url.indexOf(token);
      if (index < 0) continue;
      final prefix = url.substring(0, index);
      if (!_isValidRulePrefix(prefix)) continue;

      final script = url.substring(index + token.length).trim();
      final code = HikerJsEngine.cleanJsCodePrefix(script);
      final isSelector = marker == 'lazyRule' &&
          script == code &&
          (RegExp(r'&&[a-zA-Z][\w-]*$').hasMatch(script) ||
              const {'src', 'href', 'Text'}.contains(script)) &&
          !RegExp(r'[;{}]|(?:^|\s)(?:return|function|let|var|const)\s')
              .hasMatch(script);
      return HikerScriptAction(
        baseUrl: prefix,
        code: code,
        marker: marker,
        isSelector: isSelector,
      );
    }

    for (final marker in const ['lazyRule', 'lazy', 'webLazyRule']) {
      if (url.startsWith('$marker=')) {
        final code =
            HikerJsEngine.cleanJsCodePrefix(url.substring(marker.length + 1));
        return HikerScriptAction(
          baseUrl: 'hiker://empty',
          code: code,
          marker: marker,
        );
      }
    }

    final cleanHead = url.replaceFirst(RegExp(r'^(?:#[^#]+#)+'), '').trim();
    if (!cleanHead.startsWith('.js:') &&
        !cleanHead.startsWith('js:') &&
        !cleanHead.startsWith('*js:') &&
        !cleanHead.startsWith('#js:') &&
        isJsonPayload(cleanHead)) {
      return null;
    }
    final isExplicitJs = cleanHead.startsWith('.js:') ||
        cleanHead.startsWith('js:') ||
        cleanHead.startsWith('*js:') ||
        cleanHead.startsWith('#js:');
    final isJsClosure = cleanHead.startsWith('(') || cleanHead.startsWith('{');
    final isJsSyntax = RegExp(
          r'^(?:async\s+function|function|var|let|const|return|if|for|while|try|switch|\$\s*\(|\$\.|putMyVar|clearMyVar|refreshPage|setItem|deleteItem)\b',
        ).hasMatch(cleanHead) ||
        RegExp(r'^(?:async\s+)?(?:\([^)]*\)|[A-Za-z_$][\w$]*)\s*=>')
            .hasMatch(cleanHead);
    final isDirectInput = ActionPipelineSplitter.isDirectInputJsUrl(cleanHead);

    if (isExplicitJs || isJsClosure || isJsSyntax || isDirectInput) {
      return HikerScriptAction(
        baseUrl: 'hiker://empty',
        code: HikerJsEngine.cleanJsCodePrefix(cleanHead),
        marker: 'eval',
      );
    }

    return null;
  }

  /// 解析带有内联规则的二级页面导航 (@rule= 或 rule=)
  static HikerRuleNavAction? parseRuleAction(String rawUrl) {
    final url = rawUrl.trim();
    if (url.isEmpty) return null;

    const token = '@rule=';
    final index = url.indexOf(token);
    if (index >= 0) {
      final prefix = url.substring(0, index);
      if (_isValidRulePrefix(prefix)) {
        return HikerRuleNavAction(
          targetUrl: prefix.trim(),
          inlineRule: url.substring(index + token.length).trim(),
        );
      }
    }

    if (url.startsWith('rule=')) {
      return HikerRuleNavAction(
        targetUrl: 'hiker://empty',
        inlineRule: url.substring(5).trim(),
      );
    }

    return null;
  }
}
