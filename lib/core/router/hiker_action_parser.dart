import 'dart:convert';
import '../engine/js_engine.dart';

/// 剥离海阔自定义 Header 后缀后的纯净 URL 与请求头集合
class HikerUrlWithHeaders {
  final String url;
  final Map<String, String> headers;
  final String? lyric;

  const HikerUrlWithHeaders({
    required this.url,
    required this.headers,
    this.lyric,
  });
}

/// 海阔多线路/多画质播放载荷条目 (支持 {"urls":[...],"names":[...],"headers":[...]} 等格式)
class HikerPlaybackEntry {
  final String url;
  final String label;
  final Map<String, String> headers;
  final String? rawUrl;
  final String? lyric;

  const HikerPlaybackEntry({
    required this.url,
    required this.label,
    this.headers = const {},
    this.rawUrl,
    this.lyric,
  });
}

/// 动作协议解析结果类型
enum HikerActionKind {
  script,
  navigation,
}

/// 脚本动作模型 (@lazyRule, @rule, input://, select://, confirm://)
class HikerScriptAction {
  final String baseUrl;
  final String code;
  final String
      marker; // 'lazyRule' | 'rule' | 'webLazyRule' | 'input' | 'select' | 'confirm'
  final Map<String, dynamic>? extra;
  final bool isSelector;

  String get executionCode => isSelector
      ? 'return pd(request(input), ' + jsonEncode(code) + ', input);'
      : code;

  HikerScriptAction({
    required this.baseUrl,
    required this.code,
    required this.marker,
    this.extra,
    this.isSelector = false,
  });

  @override
  String toString() =>
      'HikerScriptAction(marker: $marker, baseUrl: $baseUrl, code: ${code.length > 40 ? '${code.substring(0, 40)}...' : code})';
}

/// 二级页面内联规则模型 (@rule=)
class HikerRuleNavAction {
  final String targetUrl;
  final String inlineRule;

  const HikerRuleNavAction({
    required this.targetUrl,
    required this.inlineRule,
  });

  @override
  String toString() =>
      'HikerRuleNavAction(targetUrl: $targetUrl, inlineRule: ${inlineRule.length > 30 ? inlineRule.substring(0, 30) : inlineRule})';
}

/// 导航动作种类
enum HikerNavKind {
  search,
  editFile,
  openFile,
  download,
  magnet,
  webview,
  browser,
  captcha,
  page,
  rule,
  rulePayload,
  ruleToken,
  collection,
  filter,
  video,
  audio,
  novel,
  txt,
  comic,
  toast,
  copy,
  share,
  pics,
  back,
  unknown,
}

/// 导航动作模型
class HikerNavigation {
  final HikerNavKind kind;
  final String url;
  final String? keyword;
  final String? ruleTitle;
  final String? postRun;
  final String? filterKind;
  final String? filterValue;
  final String? filePath;
  final Map<String, dynamic>? payload;
  final String? token;
  final String? rawUrl;
  final List<String>? picUrls;

  HikerNavigation({
    required this.kind,
    required this.url,
    this.keyword,
    this.ruleTitle,
    this.postRun,
    this.filterKind,
    this.filterValue,
    this.filePath,
    this.payload,
    this.token,
    this.rawUrl,
    this.picUrls,
  });

  @override
  String toString() => 'HikerNavigation(kind: $kind, url: $url)';
}

/// 海阔视界自定义协议与通用语义解析器 (100% 同构对齐 PC 端 hiker-action-router)
class HikerActionParser {
  static String decoded(dynamic value) {
    if (value == null) return '';
    final str = value.toString();
    try {
      return Uri.decodeComponent(str);
    } catch (_) {
      return str;
    }
  }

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
        cleanHead.startsWith('javascript:')) {
      return [url];
    }

    if (isDirectInputJsUrl(cleanHead) ||
        cleanHead.contains('putMyVar') ||
        cleanHead.contains('clearMyVar') ||
        cleanHead.contains('refreshPage') ||
        cleanHead.contains('deleteItemByCls') ||
        cleanHead.contains('setItem') ||
        RegExp(r'^(?:async\s+function|function|var|let|const|return|if|for|while|try|switch)\b')
            .hasMatch(cleanHead)) {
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
        final rawJson = jsonMatch.group(2)!;
        dynamic parsed;
        try {
          parsed = jsonDecode(rawJson);
        } catch (_) {
          // 容错自愈：处理海阔规则中常见的非标转义 (如 \' 或 \x27)
          try {
            final sanitized = rawJson
                .replaceAll(r"\'", "'")
                .replaceAll(r'\x27', "'")
                .replaceAll(r'\x22', '"');
            parsed = jsonDecode(sanitized);
          } catch (_) {
            // 正则兜底提取关键字段
            final jsMatch = RegExp(r'"js"\s*:\s*"(.*)"\s*\}?$', dotAll: true).firstMatch(rawJson);
            if (jsMatch != null) {
              final valMatch = RegExp(r'"value"\s*:\s*"([^"]*)"').firstMatch(rawJson);
              final hintMatch = RegExp(r'"hint"\s*:\s*"([^"]*)"').firstMatch(rawJson);
              final titleMatch = RegExp(r'"title"\s*:\s*"([^"]*)"').firstMatch(rawJson);
              parsed = {
                if (valMatch != null) 'value': valMatch.group(1),
                if (hintMatch != null) 'hint': hintMatch.group(1),
                if (titleMatch != null) 'title': titleMatch.group(1),
                'js': jsMatch.group(1)!.replaceAll(r'\"', '"').replaceAll(r'\n', '\n'),
              };
            }
          }
        }
        if (parsed is Map &&
            parsed['js'] != null &&
            parsed['js'].toString().trim().isNotEmpty) {
          final title = (parsed['title'] ?? parsed['hint'] ?? parsed['content'] ?? '')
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

    // 3. 标准 @lazyRule=, @lazy=, @webLazyRule=
    for (final marker in ['lazyRule', 'lazy', 'webLazyRule']) {
      final token = '@$marker=';
      final index = url.indexOf(token);
      if (index < 0) continue;

      final prefix = url.substring(0, index);
      final isProtocolUrl = prefix.startsWith('http://') ||
          prefix.startsWith('https://') ||
          prefix.startsWith('hiker://') ||
          prefix.startsWith('file://');
      final hasDisallowedQuotes = !isProtocolUrl &&
          (prefix.contains('"') ||
              prefix.contains("'") ||
              prefix.contains('`'));
      if (prefix.contains('\n') ||
          prefix.contains('\r') ||
          prefix.contains('.js:') ||
          prefix.contains('js:') ||
          hasDisallowedQuotes) {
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

    // 4. 无包装开头的 lazyRule=.js:... / lazy=.js:... / webLazyRule=.js:...
    for (final marker in ['lazyRule', 'lazy', 'webLazyRule']) {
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
        _isJsonPayload(cleanHead)) {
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

    final isDirectInput = isDirectInputJsUrl(cleanHead);

    if (isExplicitJs || isJsClosure || isJsSyntax || isDirectInput) {
      final code = HikerJsEngine.cleanJsCodePrefix(cleanHead);
      return HikerScriptAction(
        baseUrl: 'hiker://empty',
        code: code,
        marker: 'eval',
      );
    }

    return null;
  }

  /// 解析带有内联规则的二级页面导航 (@rule= 或 rule=)
  /// 严格对齐 Android 原生海阔视界规范：@rule= 为二级详情/子页面规则注入，绝非就地执行脚本
  static HikerRuleNavAction? parseRuleAction(String rawUrl) {
    final url = rawUrl.trim();
    if (url.isEmpty) return null;

    final token = '@rule=';
    final index = url.indexOf(token);
    if (index >= 0) {
      final prefix = url.substring(0, index);
      final isProtocolUrl = prefix.startsWith('http://') ||
          prefix.startsWith('https://') ||
          prefix.startsWith('hiker://') ||
          prefix.startsWith('file://');
      final hasDisallowedQuotes = !isProtocolUrl &&
          (prefix.contains('"') ||
              prefix.contains("'") ||
              prefix.contains('`'));
      if (!prefix.contains('\n') &&
          !prefix.contains('\r') &&
          !prefix.contains('.js:') &&
          !prefix.contains('js:') &&
          !hasDisallowedQuotes) {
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
  static HikerNavigation parseNavigation(String rawUrl,
      {bool preferAudio = false}) {
    final url = rawUrl.trim();

    // 1. Toast 协议
    if (url.startsWith('toast://')) {
      return HikerNavigation(
        kind: HikerNavKind.toast,
        url: decoded(url.substring('toast://'.length)),
      );
    }

    // 1.1 复制到剪贴板协议 copy://
    if (url.startsWith('copy://')) {
      return HikerNavigation(
        kind: HikerNavKind.copy,
        url: decoded(url.substring('copy://'.length)),
      );
    }

    // 1.2 分享协议 share://
    if (url.startsWith('share://')) {
      return HikerNavigation(
        kind: HikerNavKind.share,
        url: decoded(url.substring('share://'.length)),
      );
    }

    // 1.3 漫画/图集直开协议 pics:// (支持 && 切割多图)
    if (url.startsWith('pics://')) {
      final raw = url.substring('pics://'.length).trim();
      final list = raw
          .split(RegExp(r'&&(?=[^{}]*(?:\{|$))'))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      return HikerNavigation(
        kind: HikerNavKind.pics,
        url: url,
        picUrls: list,
      );
    }

    // 1.4 回退上一级协议 back:// 或 back://true
    if (url.startsWith('back://') || url == 'back') {
      return HikerNavigation(
        kind: HikerNavKind.back,
        url: url,
      );
    }

    // 2. 搜索协议
    if (url.startsWith('hiker://search')) {
      final suffix = url.substring('hiker://search'.length);
      if (suffix.startsWith('?')) {
        final uri = Uri.tryParse('http://dummy$suffix');
        final kw = uri?.queryParameters['s'] ??
            uri?.queryParameters['wd'] ??
            uri?.queryParameters['keyword'] ??
            uri?.queryParameters['searchTerms'] ??
            '';
        final rule = uri?.queryParameters['rule'] ?? '';
        return HikerNavigation(
          kind: HikerNavKind.search,
          url: url,
          keyword: kw,
          ruleTitle: rule,
        );
      }
      final parts = suffix.replaceFirst(RegExp(r'^[@/]+'), '').split('@');
      final kw = parts.isNotEmpty ? decoded(parts[0]) : '';
      final rule = parts.length > 1 ? decoded(parts[1]) : '';
      return HikerNavigation(
        kind: HikerNavKind.search,
        url: url,
        keyword: kw,
        ruleTitle: rule,
      );
    }

    // 3. 文件协议
    if (url.startsWith('editFile://')) {
      return HikerNavigation(
        kind: HikerNavKind.editFile,
        url: url,
        filePath: decoded(url.substring('editFile://'.length)),
      );
    }
    if (url.startsWith('openFile://')) {
      return HikerNavigation(
        kind: HikerNavKind.openFile,
        url: url,
        filePath: decoded(url.substring('openFile://'.length)),
      );
    }

    // 4. 下载与磁力/电驴
    if (url.startsWith('download://')) {
      return HikerNavigation(
        kind: HikerNavKind.download,
        url: decoded(url.substring('download://'.length)),
      );
    }
    if (RegExp(r'^(?:magnet:\?xt=|ed2k:\/\/|thunder:\/\/)',
                caseSensitive: false)
            .hasMatch(url) ||
        url.contains('.torrent')) {
      return HikerNavigation(
        kind: HikerNavKind.magnet,
        url: url,
      );
    }

    // 5. 网页浏览模式 (web:// 或 hiker://webview)
    if (url.startsWith('web://')) {
      return HikerNavigation(
        kind: HikerNavKind.webview,
        url: url.substring('web://'.length),
        rawUrl: url,
      );
    }
    if (url.startsWith('hiker://webview')) {
      final suffix = url.substring('hiker://webview'.length);
      String target = '';
      String? postRun;
      if (suffix.startsWith('?')) {
        final uri = Uri.tryParse('http://dummy$suffix');
        target = uri?.queryParameters['url'] ?? '';
        postRun = uri?.queryParameters['postRun'];
      } else if (suffix.startsWith('://')) {
        target = suffix.substring(3);
      } else {
        target = suffix;
      }
      return HikerNavigation(
        kind: HikerNavKind.webview,
        url: decoded(target),
        postRun: postRun != null ? decoded(postRun) : null,
        rawUrl: url,
      );
    }

    // 6. 浏览器无头过盾/嗅探: x5Rule://, x5Lazy://, webRule://
    if (RegExp(r'^(?:x5Rule|x5Lazy|webRule):\/\/').hasMatch(url)) {
      return HikerNavigation(
        kind: HikerNavKind.browser,
        url: url.replaceFirst(RegExp(r'^(?:x5Rule|x5Lazy|webRule):\/\/'), ''),
      );
    }

    // 6.1 验证码与人机过盾质询协议: captcha://, challenge://
    if (url.startsWith('captcha://') || url.startsWith('challenge://')) {
      final target = url.startsWith('captcha://')
          ? url.substring('captcha://'.length)
          : url.substring('challenge://'.length);
      return HikerNavigation(
        kind: HikerNavKind.captcha,
        url: decoded(target.trim()),
        rawUrl: url,
      );
    }

    final reader = parseReaderNavigation(url);
    if (reader != null) return reader;

    // 7. 子页面协议 hiker://page/{path}
    if (url.startsWith('hiker://page/')) {
      return HikerNavigation(
        kind: HikerNavKind.page,
        url: url,
      );
    }

    // 8. 规则口令/载荷/标题切换
    if (url.startsWith('rule://')) {
      final encoded = url.substring('rule://'.length);
      final rawText = decoded(encoded);
      if (rawText.startsWith('{') && rawText.endsWith('}')) {
        try {
          final payload = jsonDecode(rawText);
          if (payload is Map<String, dynamic>) {
            return HikerNavigation(
              kind: HikerNavKind.rulePayload,
              url: url,
              payload: payload,
            );
          }
        } catch (_) {}
      }
      if (RegExp(r'^(?:海阔视界|云盘君|规则|插件|海阔)').hasMatch(rawText) ||
          rawText.contains('￥') ||
          rawText.length > 50) {
        return HikerNavigation(
          kind: HikerNavKind.ruleToken,
          url: url,
          token: rawText,
        );
      }
      final parts = rawText.split('@');
      final ruleName = parts[0].trim();
      final category = parts.length > 1 ? parts[1].trim() : null;
      return HikerNavigation(
        kind: HikerNavKind.rule,
        url: url,
        ruleTitle: ruleName,
        filterValue: category,
      );
    }
    if (url.startsWith('hiker://home@')) {
      return HikerNavigation(
        kind: HikerNavKind.rule,
        url: url,
        ruleTitle: decoded(url.substring('hiker://home@'.length)),
      );
    }

    // 9. 收藏夹
    if (url.startsWith('hiker://collection')) {
      return HikerNavigation(
        kind: HikerNavKind.collection,
        url: url,
      );
    }

    // 10. 分类过滤
    if (url.startsWith('hiker://filter?')) {
      final uri =
          Uri.tryParse('http://dummy${url.substring("hiker://filter".length)}');
      return HikerNavigation(
        kind: HikerNavKind.filter,
        url: url,
        filterKind: uri?.queryParameters['kind'] ?? '',
        filterValue: uri?.queryParameters['value'] ?? '',
      );
    }

    // 13. Txt 阅读器协议 txt:// 或 .txt 文件后缀
    if (url.startsWith('txt://') ||
        url.toLowerCase().split('?')[0].endsWith('.txt')) {
      final clean =
          url.startsWith('txt://') ? url.substring('txt://'.length) : url;
      return HikerNavigation(
        kind: HikerNavKind.txt,
        url: clean,
      );
    }

    return parseMediaNavigation(url, preferAudio: preferAudio) ??
        HikerNavigation(
          kind: HikerNavKind.unknown,
          url: url,
        );
  }

  static HikerNavigation? parseReaderNavigation(String rawUrl) {
    final url = rawUrl.trim();
    final target =
        url.split(RegExp(r'@(?:rule|lazyRule|lazy|webLazyRule)=')).first;
    final novel =
        RegExp(r'^(?:read://|hiker://read(?:\?|$))', caseSensitive: false);
    final comic =
        RegExp(r'^(?:comic://|hiker://comic(?:\?|$))', caseSensitive: false);
    final tags = RegExp(r'#(?:readTheme|autoReader)#', caseSensitive: false);
    if (comic.hasMatch(target)) {
      return HikerNavigation(
          kind: HikerNavKind.comic,
          url: target.replaceFirst(comic, ''),
          rawUrl: url);
    }
    if (novel.hasMatch(target) ||
        (RegExp(r'^(?:https?|hiker)://', caseSensitive: false)
                .hasMatch(target) &&
            tags.hasMatch(target))) {
      return HikerNavigation(
          kind: HikerNavKind.novel,
          url: target.replaceFirst(novel, '').replaceAll(tags, ''),
          rawUrl: url);
    }
    return null;
  }

  static final _audioMarker = RegExp(
    r'#(?:is(?:Audio|Music)(?:=true)?|isVideo=false)#',
    caseSensitive: false,
  );
  static final _videoMarker =
      RegExp(r'#isVideo(?:=true)?#', caseSensitive: false);
  static final _audioProtocol = RegExp(
    r'^(?:(?:music|audio|sound|radio)://|hiker://audio(?:\?|$))',
    caseSensitive: false,
  );
  static final _videoProtocol =
      RegExp(r'^(?:video://|hiker://video\??)', caseSensitive: false);

  /// The same classification is used by rule results and WebView resources.
  static HikerNavigation? parseMediaNavigation(String rawUrl,
      {bool preferAudio = false}) {
    final url = rawUrl.trim();
    final entries = parsePlaybackPayload(url);
    if (entries.isNotEmpty) {
      final first = entries.first;
      final kind =
          _parseSingleMedia(first.rawUrl ?? first.url, preferAudio)?.kind;
      return HikerNavigation(
        kind: kind ?? (preferAudio ? HikerNavKind.audio : HikerNavKind.video),
        url: url,
      );
    }
    return _parseSingleMedia(url, preferAudio);
  }

  static HikerNavigation? _parseSingleMedia(String url, bool preferAudio) {
    if (url.isEmpty ||
        url.startsWith('{') ||
        url.startsWith('[') ||
        url.contains('@rule=') ||
        url.contains('@lazyRule=')) return null;

    if (_videoProtocol.hasMatch(url) || _videoMarker.hasMatch(url)) {
      final target = url.startsWith('hiker://video?url=')
          ? (Uri.tryParse(url)?.queryParameters['url'] ?? url)
          : url.replaceFirst(_videoProtocol, '');
      return HikerNavigation(
          kind: HikerNavKind.video,
          url: target.replaceAll(_videoMarker, '').trim());
    }
    if (_audioProtocol.hasMatch(url) || _audioMarker.hasMatch(url)) {
      return HikerNavigation(kind: HikerNavKind.audio, url: url);
    }

    final path = extractUrlAndHeaders(url)
        .url
        .split(RegExp(r'[?#]'))
        .first
        .toLowerCase();
    if (RegExp(r'\.(?:mp3|m4a|m4b|flac|aac|wav|ogg|oga|opus|wma|ape|amr)$')
        .hasMatch(path)) {
      return HikerNavigation(kind: HikerNavKind.audio, url: url);
    }
    if (path.endsWith('.m3u8') || path.contains('/hls/')) {
      return HikerNavigation(
          kind: preferAudio ? HikerNavKind.audio : HikerNavKind.video,
          url: url);
    }
    if (RegExp(r'\.(?:mp4|flv|mkv|webm|ts|mov|avi|wmv|rmvb|mpd)$')
            .hasMatch(path) ||
        RegExp(r'^(?:rtmp|rtsp|edl)://', caseSensitive: false).hasMatch(url)) {
      return HikerNavigation(kind: HikerNavKind.video, url: url);
    }
    return null;
  }

  static bool _isJsonPayload(String text) {
    if (!text.startsWith('{') && !text.startsWith('[')) return false;
    try {
      final decoded = jsonDecode(text);
      return decoded is Map || decoded is List;
    } catch (_) {
      return false;
    }
  }

  static Map<String, String> _asHeadersMap(dynamic value) {
    if (value == null) return {};
    if (value is String) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) return {};
      try {
        return _asHeadersMap(jsonDecode(trimmed));
      } catch (_) {
        return {};
      }
    }
    if (value is Map) {
      final out = <String, String>{};
      value.forEach((k, v) {
        final key = k?.toString().trim() ?? '';
        final val = v?.toString().trim() ?? '';
        if (key.isNotEmpty && val.isNotEmpty) {
          out[key] = val;
        }
      });
      return out;
    }
    return {};
  }

  /// 解析海阔多线路 / 多清晰度播放载荷 (兼容 {"urls":[...],"names":[...],"headers":[...]}、{"url":...} 及嵌套 data/result)
  static List<HikerPlaybackEntry> parsePlaybackPayload(
    String rawPayload, {
    String fallbackTitle = '默认线路',
  }) {
    final trimmed = rawPayload.trim();
    if (!trimmed.startsWith('{') && !trimmed.startsWith('[')) {
      return const [];
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      return const [];
    }
    return _extractPlaybackEntries(decoded, fallbackTitle: fallbackTitle);
  }

  static List<HikerPlaybackEntry> _extractPlaybackEntries(
    dynamic value, {
    required String fallbackTitle,
  }) {
    if (value is List) {
      final out = <HikerPlaybackEntry>[];
      for (final item in value) {
        out.addAll(_extractPlaybackEntries(item, fallbackTitle: fallbackTitle));
      }
      return out;
    }
    if (value is! Map) return const [];

    final record = Map<String, dynamic>.from(value);
    final String? rootLyric = (record['lyric'] ?? record['lrc'])?.toString().trim();
    for (final nestedKey in const ['data', 'result', 'play_info', 'playInfo']) {
      final nestedVal = record[nestedKey];
      if (nestedVal is Map || nestedVal is List) {
        final nested =
            _extractPlaybackEntries(nestedVal, fallbackTitle: fallbackTitle);
        if (nested.isNotEmpty) return nested;
      }
    }

    final rawUrlValue = record['urls'] ??
        record['url'] ??
        record['play_url'] ??
        record['playUrl'];
    if (rawUrlValue == null) return const [];

    final names =
        record['names'] is List ? (record['names'] as List) : const [];
    dynamic rawHeaders = record['headers'];
    if (rawHeaders is String) {
      try {
        rawHeaders = jsonDecode(rawHeaders);
      } catch (_) {}
    }
    final headerList = rawHeaders is List ? rawHeaders : null;
    dynamic headerAt(int index) => headerList == null
        ? rawHeaders
        : (index < headerList.length ? headerList[index] : null);

    final urls = <String>[];
    final labels = <String>[];
    final entryHeaders = <Map<String, String>>[];

    final urlPrefix = RegExp(
        r'^(?:[a-zA-Z][a-zA-Z0-9+.-]*:|//|[\[{]|@?lazyRule=|@?lazy=|\()');
    final isPairedArray = rawUrlValue is List &&
        names.isEmpty &&
        rawUrlValue.length >= 2 &&
        rawUrlValue.length % 2 == 0 &&
        rawUrlValue[1] is String &&
        RegExp(r'^https?://', caseSensitive: false)
            .hasMatch(rawUrlValue[1].toString().trim()) &&
        rawUrlValue[0] is String &&
        !urlPrefix.hasMatch(rawUrlValue[0].toString().trim());

    if (isPairedArray) {
      for (int i = 0; i < rawUrlValue.length; i += 2) {
        final qTitle = rawUrlValue[i]?.toString().trim() ?? '';
        final qUrl = rawUrlValue[i + 1]?.toString().trim() ?? '';
        if (qUrl.isEmpty) continue;
        final hRaw =
            headerAt(headerList?.length == rawUrlValue.length ? i + 1 : i ~/ 2);
        urls.add(qUrl);
        labels.add(qTitle.isNotEmpty ? qTitle : fallbackTitle);
        entryHeaders.add(_asHeadersMap(hRaw));
      }
    } else if (rawUrlValue is List) {
      for (int i = 0; i < rawUrlValue.length; i++) {
        final elem = rawUrlValue[i];
        if (elem is Map) {
          final obj = Map<String, dynamic>.from(elem);
          final itemUrl = (obj['url'] ??
                  obj['play_url'] ??
                  obj['playUrl'] ??
                  obj['src'] ??
                  '')
              .toString()
              .trim();
          final itemTitle = (obj['title'] ??
                  obj['name'] ??
                  obj['quality'] ??
                  obj['label'] ??
                  '')
              .toString()
              .trim();
          final hMap = _asHeadersMap(obj['headers'] ?? headerAt(i));
          if (itemUrl.isNotEmpty) {
            urls.add(itemUrl);
            labels.add(itemTitle.isNotEmpty
                ? itemTitle
                : (i < names.length
                    ? names[i].toString().trim()
                    : '线路${i + 1}'));
            entryHeaders.add(hMap);
          }
        } else {
          final itemUrl = elem?.toString().trim() ?? '';
          if (itemUrl.isEmpty) continue;
          final rawName =
              i < names.length ? names[i]?.toString().trim() ?? '' : '';
          final hRaw = headerAt(i);
          urls.add(itemUrl);
          labels.add(rawName.isNotEmpty
              ? rawName
              : (rawUrlValue.length > 1 ? '线路${i + 1}' : fallbackTitle));
          entryHeaders.add(_asHeadersMap(hRaw));
        }
      }
    } else {
      final singleUrl = rawUrlValue.toString().trim();
      if (singleUrl.isNotEmpty) {
        final rawName =
            names.isNotEmpty ? names.first?.toString().trim() ?? '' : '';
        final hRaw = headerAt(0);
        urls.add(singleUrl);
        labels.add(rawName.isNotEmpty ? rawName : fallbackTitle);
        entryHeaders.add(_asHeadersMap(hRaw));
      }
    }

    final seen = <String>{};
    final result = <HikerPlaybackEntry>[];
    for (int i = 0; i < urls.length; i++) {
      final raw = urls[i].trim();
      if (raw.startsWith('{') || raw.startsWith('[')) {
        for (final child
            in parsePlaybackPayload(raw, fallbackTitle: labels[i])) {
          if (seen.add(child.url)) {
            result.add(HikerPlaybackEntry(
              label: child.label,
              url: child.url,
              headers: {...entryHeaders[i], ...child.headers},
              rawUrl: child.rawUrl,
              lyric: child.lyric ?? rootLyric,
            ));
          }
        }
        continue;
      }
      // A script owns the full action string, including any embedded header syntax.
      final source = parseScriptAction(raw) != null
          ? HikerUrlWithHeaders(url: raw, headers: entryHeaders[i], lyric: rootLyric)
          : extractUrlAndHeaders(raw, initialHeaders: entryHeaders[i]);
      if (source.url.isEmpty || !seen.add(source.url)) continue;
      result.add(HikerPlaybackEntry(
        url: source.url,
        label: labels[i],
        headers: source.headers,
        rawUrl: raw,
        lyric: source.lyric ?? rootLyric,
      ));
    }
    return result;
  }

  /// 剥离海阔修饰符及请求头后缀 (;{Referer@...&&Origin@...} / ;{"User-Agent":...})，返回纯净播放地址与 HTTP Header 映射
  static HikerUrlWithHeaders extractUrlAndHeaders(
    String rawUrl, {
    Map<String, String>? initialHeaders,
  }) {
    final headers = <String, String>{...?initialHeaders};
    void putHeader(String key, String value) {
      headers.removeWhere((name, _) => name.toLowerCase() == key.toLowerCase());
      headers[key] = value;
    }

    var cleanUrl = rawUrl
        .trim()
        .replaceAll(
          RegExp(
              r'#(?:noLoading|noHistory|noRecordHistory|isVideo=true|isVideo|immersiveTheme)#',
              caseSensitive: false),
          '',
        )
        .trim();

    cleanUrl = cleanUrl.replaceAll(_audioMarker, '');
    if (_audioProtocol.hasMatch(cleanUrl)) {
      final wrapped = cleanUrl.startsWith('hiker://audio?url=')
          ? Uri.tryParse(cleanUrl)?.queryParameters['url']
          : null;
      cleanUrl = wrapped ?? cleanUrl.replaceFirst(_audioProtocol, '');
    }

    if (cleanUrl.isEmpty) {
      return HikerUrlWithHeaders(url: '', headers: headers);
    }

    final headerMatch = RegExp(
      r'''(?:[;@]\s*(?:%7B|\{)\s*["']?([a-zA-Z0-9_-]+)["']?\s*[@=:]|[;@]\s*(Headers|User-Agent|Referer|Origin|Cookie|Authorization|Accept|Host)\s*[@=])''',
      caseSensitive: false,
    ).firstMatch(cleanUrl);

    if (headerMatch != null) {
      final rawHeaderPart = cleanUrl.substring(headerMatch.start);
      cleanUrl = cleanUrl.substring(0, headerMatch.start).trim();

      final atJson = RegExp(r'^@Headers\s*=\s*', caseSensitive: false)
          .firstMatch(rawHeaderPart);
      if (atJson != null) {
        _asHeadersMap(rawHeaderPart.substring(atJson.end)).forEach(putHeader);
        return HikerUrlWithHeaders(url: cleanUrl, headers: headers);
      }

      final innerContent = rawHeaderPart
          .replaceFirst(
              RegExp(r'^[;@]\s*(?:%7B|\{)?', caseSensitive: false), '')
          .replaceFirst(RegExp(r'(?:%7D|\})+\s*$', caseSensitive: false), '')
          .trim();

      Map<String, dynamic>? parsedJson;
      try {
        final jsonCandidate =
            innerContent.startsWith('{') ? innerContent : '{$innerContent}';
        final decoded = jsonDecode(jsonCandidate);
        if (decoded is Map<String, dynamic>) {
          parsedJson = decoded;
        }
      } catch (_) {}

      if (parsedJson != null) {
        parsedJson.forEach((k, v) {
          if (v != null && k.trim().isNotEmpty) {
            putHeader(k.trim(), v.toString().trim());
          }
        });
      } else {
        final delimiter = rawHeaderPart.startsWith('@') &&
                !rawHeaderPart.startsWith('@{')
            ? RegExp(
                r'(?:@|&&?)(?=(?:User-Agent|Referer|Origin|Cookie|Authorization|Accept|Host)\s*[@=])|\r?\n',
                caseSensitive: false)
            : RegExp(
                r'&&(?=[a-zA-Z0-9_-]+\s*[@=:])|&(?=[a-zA-Z0-9_-]+\s*@)|\r?\n');
        for (final pair in innerContent.split(delimiter)) {
          final trimmedPair = pair.trim();
          if (trimmedPair.isEmpty) continue;
          final pMatch = RegExp(
            r'''^["']?([a-zA-Z0-9_-]+)["']?\s*[@=:]\s*["']?([\s\S]*?)["']?$''',
          ).firstMatch(trimmedPair);
          if (pMatch != null) {
            final key = pMatch.group(1)!.trim();
            final val = pMatch.group(2)!.trim();
            if (key.isNotEmpty && val.isNotEmpty) {
              putHeader(key, val);
            }
          }
        }
      }
    } else {
      final fallbackMatch =
          RegExp(r'[;@]\s*(?:%7B|\{)[\s\S]*$', caseSensitive: false)
              .firstMatch(cleanUrl);
      if (fallbackMatch != null) {
        cleanUrl = cleanUrl.substring(0, fallbackMatch.start).trim();
      }
    }

    return HikerUrlWithHeaders(url: cleanUrl, headers: headers);
  }

  /// 判断 URL 是否为含有 input 变量的直接 JS 拼接表达式
  static bool isDirectInputJsUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.startsWith('hiker://') ||
        trimmed.startsWith('http://') ||
        trimmed.startsWith('https://') ||
        trimmed.startsWith('file://') ||
        trimmed.startsWith('toast://') ||
        trimmed.startsWith('copy://') ||
        trimmed.startsWith('input://') ||
        trimmed.startsWith('select://') ||
        trimmed.startsWith('confirm://')) {
      return false;
    }
    return trimmed.contains('input');
  }
}
