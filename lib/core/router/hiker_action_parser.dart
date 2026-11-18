import 'dart:convert';
import '../engine/js_engine.dart';
import 'action_media_parser.dart';
import 'action_models.dart';
import 'action_navigation_parser.dart';

export 'action_models.dart';
export 'action_media_parser.dart';
export 'action_navigation_parser.dart';

/// 海阔视界自定义协议与通用语义解析器 (100% 同构对齐 PC 端 hiker-action-router)
class HikerActionParser {
  static String decoded(dynamic value) => ActionNavigationParser.decoded(value);

  /// 智能拆解海阔多动作链 (以分号 ; 连接的多个动作序列，如 toast://xxx;copy://yyy 或 toast://xxx;@lazyRule=.js:...)
  /// 严格保护脚本内部（引号、闭包自执行函数、对象字面量、括号平衡）的分号不被误切
  static List<String> splitActionPipeline(String rawUrl) {
    final url = rawUrl.trim();
    if (url.isEmpty) return [];

    // 不包含分号直接作为单动作返回
    if (!url.contains(';')) {
      return [url];
    }

    final cleanHead = url.replaceFirst(RegExp(r'^(?:#[^#]+#)+'), '').trim();
    if (cleanHead.startsWith('js:') ||
        cleanHead.startsWith('.js:') ||
        cleanHead.startsWith('javascript:') ||
        cleanHead.startsWith("'") ||
        cleanHead.startsWith('"') ||
        cleanHead.startsWith('`') ||
        cleanHead.startsWith('(') ||
        cleanHead.startsWith('{') ||
        RegExp(
          r'^(?:async\s+function|function|var|let|const|return|if|for|while|try|switch|\$\s*\(|\$\.|storage0\.|storage\.|putMyVar|clearMyVar|refreshPage|setItem|deleteItem)\b',
        ).hasMatch(cleanHead)) {
      return [url];
    }

    // JSON 交互协议结构直接保护
    if (RegExp(r'^(?:input|select|confirm):\/\/\{[\s\S]*\}$').hasMatch(url)) {
      return [url];
    }

    final results = <String>[];
    final buffer = StringBuffer();
    bool inSingleQuote = false;
    bool inDoubleQuote = false;
    bool inBacktick = false;
    bool isEscaped = false;
    int parenDepth = 0;
    int braceDepth = 0;
    int bracketDepth = 0;

    int i = 0;
    while (i < url.length) {
      // 检查当前位置是否遇到了脚本标记 @lazyRule= / @rule= / @webLazyRule=
      if (!inSingleQuote &&
          !inDoubleQuote &&
          !inBacktick &&
          parenDepth == 0 &&
          braceDepth == 0 &&
          bracketDepth == 0) {
        bool matchedMarker = false;
        for (final marker in const [
          '@lazyRule=',
          '@lazy=',
          '@rule=',
          '@webLazyRule=',
          'lazyRule=',
          'lazy=',
          'rule=',
          'webLazyRule=',
          'js:',
          '.js:',
          'javascript:',
        ]) {
          if (url.startsWith(marker, i)) {
            // 将后续所有内容（包括全部分号与闭包）一并写入当前 buffer 并结束
            buffer.write(url.substring(i));
            matchedMarker = true;
            i = url.length;
            break;
          }
        }
        if (matchedMarker) break;
      }

      final char = url[i];

      if (isEscaped) {
        buffer.write(char);
        isEscaped = false;
        i++;
        continue;
      }

      if (char == '\\') {
        buffer.write(char);
        isEscaped = true;
        i++;
        continue;
      }

      if (char == "'" && !inDoubleQuote && !inBacktick) {
        inSingleQuote = !inSingleQuote;
        buffer.write(char);
        i++;
        continue;
      }

      if (char == '"' && !inSingleQuote && !inBacktick) {
        inDoubleQuote = !inDoubleQuote;
        buffer.write(char);
        i++;
        continue;
      }

      if (char == '`' && !inSingleQuote && !inDoubleQuote) {
        inBacktick = !inBacktick;
        buffer.write(char);
        i++;
        continue;
      }

      if (!inSingleQuote && !inDoubleQuote && !inBacktick) {
        if (char == '(') {
          parenDepth++;
        } else if (char == ')' && parenDepth > 0) {
          parenDepth--;
        } else if (char == '{') {
          braceDepth++;
        } else if (char == '}' && braceDepth > 0) {
          braceDepth--;
        } else if (char == '[') {
          bracketDepth++;
        } else if (char == ']' && bracketDepth > 0) {
          bracketDepth--;
        } else if (char == ';' &&
            parenDepth == 0 &&
            braceDepth == 0 &&
            bracketDepth == 0) {
          // 保护海阔自定义请求头后缀 (;{Referer@...&&Origin@...} / ;%7B...) 不被当成动作分割
          final rest = url.substring(i + 1).trimLeft();
          if (rest.startsWith('{') || rest.toLowerCase().startsWith('%7b')) {
            buffer.write(char);
            i++;
            continue;
          }
          final part = buffer.toString().trim();
          if (RegExp(r'@Cookie\s*=', caseSensitive: false).hasMatch(part) &&
              RegExp(r'^[\w.-]+\s*=').hasMatch(rest)) {
            buffer.write(char);
            i++;
            continue;
          }
          if (part.isNotEmpty) {
            results.add(part);
          }
          buffer.clear();
          i++;
          continue;
        }
      }

      buffer.write(char);
      i++;
    }

    final tail = buffer.toString().trim();
    if (tail.isNotEmpty) {
      results.add(tail);
    }

    if (results.isEmpty) return [url];

    // 后处理：如果前面的段是非协议 URL 且下一段以 @ 开头，自动拼接
    final processed = <String>[];
    for (int k = 0; k < results.length; k++) {
      final cur = results[k];
      if (cur.startsWith('@') &&
          processed.isNotEmpty &&
          !processed.last.contains('://')) {
        processed[processed.length - 1] = '${processed.last}$cur';
      } else {
        processed.add(cur);
      }
    }
    return processed;
  }

  /// 解析脚本动作 (优先匹配 input/select/confirm 与 @lazyRule=@rule)
  static HikerScriptAction? parseScriptAction(String rawUrl) {
    final url = rawUrl.trim();
    if (url.isEmpty) return null;

    // 1. JSON 结构化交互协议: input://{...}, select://{...}, confirm://{...}
    final jsonMatch =
        RegExp(r'^(input|select|confirm):\/\/(\{[\s\S]*\})$').firstMatch(url);
    if (jsonMatch != null) {
      try {
        final parsed = jsonDecode(jsonMatch.group(2)!);
        if (parsed is Map &&
            parsed['js'] != null &&
            parsed['js'].toString().trim().isNotEmpty) {
          return HikerScriptAction(
            baseUrl: url,
            code: parsed['js'].toString().trim(),
            marker: jsonMatch.group(1)!,
            extra: Map<String, dynamic>.from(parsed),
          );
        }
      } catch (_) {}
    }

    // 2. 传统交互协议: (input|select|confirm)://...(@)?(lazyRule=|rule=)?(.js:|js:)...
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

    // 3. 标准 @lazyRule=, @lazy=, @webLazyRule=, @rule=
    for (final marker in ['lazyRule', 'lazy', 'webLazyRule', 'rule']) {
      final token = '@$marker=';
      final index = url.indexOf(token);
      if (index < 0) continue;

      final prefix = url.substring(0, index);
      if (prefix.contains('\n') ||
          prefix.contains('\r') ||
          prefix.contains('"') ||
          prefix.contains("'") ||
          prefix.contains('`') ||
          prefix.contains('.js:') ||
          prefix.contains('js:')) {
        continue;
      }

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

    // 4. 无包装开头的 lazyRule=.js:... / lazy=.js:... / rule=.js:...
    for (final marker in ['lazyRule', 'lazy', 'webLazyRule', 'rule']) {
      if (url.startsWith('$marker=')) {
        String code = url.substring(marker.length + 1);
        code = HikerJsEngine.cleanJsCodePrefix(code);
        return HikerScriptAction(
          baseUrl: 'hiker://empty',
          code: code,
          marker: marker,
        );
      }
    }

    // 5. 纯 JS 代码段识别 (支持 .js:、js:、*js:、#js:、闭包自执行 (() => {})()、function 以及纯 JS 语句)
    final cleanHead = url.replaceFirst(RegExp(r'^(?:#[^#]+#)+'), '').trim();
    // 若本身已是合法 JSON 对象/数组（如 {"urls":[...],"names":[...]} 播放载荷），绝不可误判为 JS 代码块送入 eval
    if (!cleanHead.startsWith('.js:') &&
        !cleanHead.startsWith('js:') &&
        !cleanHead.startsWith('*js:') &&
        !cleanHead.startsWith('#js:') &&
        ActionMediaParser.isJsonPayload(cleanHead)) {
      return null;
    }
    final isExplicitJs = cleanHead.startsWith('.js:') ||
        cleanHead.startsWith('js:') ||
        cleanHead.startsWith('*js:') ||
        cleanHead.startsWith('#js:');
    final isJsClosure = cleanHead.startsWith('(') || cleanHead.startsWith('{');
    final isJsSyntax = RegExp(
          r'^(?:async\s+function|function|var|let|const|return|if|for|while|try|switch|\$\s*\(|\$\.|storage0\.|storage\.|putMyVar|clearMyVar|refreshPage|setItem|deleteItem)\b',
        ).hasMatch(cleanHead) ||
        RegExp(r'^(?:async\s+)?(?:\([^)]*\)|[A-Za-z_$][\w$]*)\s*=>')
            .hasMatch(cleanHead);

    if (isExplicitJs || isJsClosure || isJsSyntax) {
      final code = HikerJsEngine.cleanJsCodePrefix(cleanHead);
      return HikerScriptAction(
        baseUrl: 'hiker://empty',
        code: code,
        marker: 'eval',
      );
    }

    return null;
  }

  /// 判断 col_type == input 条目的 url 是否属于海阔原生「无 js: 前缀的裸 JS 表达式/脚本」
  /// 例如：`'toast://你输入的是' + input`、`input ? 'hiker://page/s?k=' + input : ''`
  static bool isDirectInputJsUrl(String rawUrl) {
    final url = rawUrl.trim();
    if (url.isEmpty || url == 'hiker://empty') return false;
    if (parseRuleAction(url) != null || parseScriptAction(url) != null) {
      return false;
    }
    final lower = url.toLowerCase();
    const directSchemes = [
      'http://',
      'https://',
      'hiker://',
      'toast://',
      'copy://',
      'share://',
      'pics://',
      'video://',
      'audio://',
      'search://',
      'rule://',
      'captcha://',
      'challenge://',
      'back://',
      'x5://',
      'webview://',
      'web://',
      'novel://',
      'comic://',
      'txt://',
      'file://',
      'input://',
      'select://',
      'confirm://',
    ];
    for (final scheme in directSchemes) {
      if (lower.startsWith(scheme)) return false;
    }
    return true;
  }

  /// 解析带有内联规则的二级页面导航 (@rule= 或 rule=)
  /// 严格对齐 Android 原生海阔视界规范：@rule= 为二级详情/子页面规则注入，绝非就地执行脚本
  static HikerRuleNavAction? parseRuleAction(String rawUrl) {
    final url = rawUrl.trim();
    if (url.isEmpty) return null;

    const token = '@rule=';
    final index = url.indexOf(token);
    if (index >= 0) {
      final prefix = url.substring(0, index);
      if (!prefix.contains('\n') &&
          !prefix.contains('\r') &&
          !prefix.contains('"') &&
          !prefix.contains("'")) {
        String code = url.substring(index + token.length).trim();
        return HikerRuleNavAction(
          targetUrl: prefix.trim(),
          inlineRule: code,
        );
      }
    }

    if (url.startsWith('rule=')) {
      String code = url.substring(5).trim();
      return HikerRuleNavAction(
        targetUrl: 'hiker://empty',
        inlineRule: code,
      );
    }

    return null;
  }

  /// 解析导航动作
  static HikerNavigation parseNavigation(
    String rawUrl, {
    bool preferAudio = false,
  }) =>
      ActionNavigationParser.parseNavigation(
        rawUrl,
        preferAudio: preferAudio,
        scriptActionParser: parseScriptAction,
      );

  /// 解析图集与小说阅读器导航
  static HikerNavigation? parseReaderNavigation(String rawUrl) =>
      ActionNavigationParser.parseReaderNavigation(rawUrl);

  /// 解析多媒体导航动作
  static HikerNavigation? parseMediaNavigation(String rawUrl, {bool preferAudio = false}) =>
      ActionMediaParser.parseMediaNavigation(rawUrl, preferAudio: preferAudio, scriptActionParser: parseScriptAction);

  /// 解析海阔多线路 / 多清晰度播放载荷
  static List<HikerPlaybackEntry> parsePlaybackPayload(
    String rawPayload, {
    String fallbackTitle = '默认线路',
  }) =>
      ActionMediaParser.parsePlaybackPayload(rawPayload, fallbackTitle: fallbackTitle, scriptActionParser: parseScriptAction);

  /// 剥离海阔修饰符及请求头后缀，返回纯净播放地址与 HTTP Header 映射
  static HikerUrlWithHeaders extractUrlAndHeaders(
    String rawUrl, {
    Map<String, String>? initialHeaders,
  }) =>
      ActionMediaParser.extractUrlAndHeaders(rawUrl, initialHeaders: initialHeaders, scriptActionParser: parseScriptAction);
}
