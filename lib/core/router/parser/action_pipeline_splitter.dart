/// 海阔多动作管道切分与直接 JS 表达式判定器
class ActionPipelineSplitter {
  ActionPipelineSplitter._();

  static const _scriptMarkers = [
    '@lazyRule=',
    '@lazy=',
    '@rule=',
    '@webLazyRule=',
    '@js=',
    '@image=',
    'lazyRule=',
    'lazy=',
    'rule=',
    'webLazyRule=',
    'js:',
    '.js:',
    'javascript:',
  ];

  /// 智能拆解海阔多动作链 (以分号 ; 连接的多个动作序列)
  static List<String> splitActionPipeline(String rawUrl) {
    final url = rawUrl.trim();
    if (url.isEmpty) return [];
    if (!url.contains(';')) return [url];

    final cleanHead = url.replaceFirst(RegExp(r'^(?:#[^#]+#)+'), '').trim();
    if (cleanHead.startsWith('js:') ||
        cleanHead.startsWith('.js:') ||
        cleanHead.startsWith('javascript:') ||
        cleanHead.startsWith('fileSelect://') ||
        (cleanHead.startsWith('editFile://') && cleanHead.contains('@js='))) {
      return [url];
    }

    if (isDirectInputJsUrl(cleanHead) ||
        cleanHead.contains('putMyVar') ||
        cleanHead.contains('clearMyVar') ||
        cleanHead.contains('refreshPage') ||
        cleanHead.contains('deleteItemByCls') ||
        cleanHead.contains('setItem') ||
        RegExp(
          r'^(?:async\s+function|function|var|let|const|return|if|for|while|try|switch)\b',
        ).hasMatch(cleanHead)) {
      return [url];
    }

    if (RegExp(r'^(?:input|select|confirm):\/\/\{[\s\S]*\}$').hasMatch(url)) {
      return [url];
    }

    final results = _scanPipelineSegments(url);
    if (results.isEmpty) return [url];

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

  static List<String> _scanPipelineSegments(String url) {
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
      if (!inSingleQuote &&
          !inDoubleQuote &&
          !inBacktick &&
          parenDepth == 0 &&
          braceDepth == 0 &&
          bracketDepth == 0) {
        bool matchedMarker = false;
        for (final marker in _scriptMarkers) {
          if (url.startsWith(marker, i)) {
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
          if (part.isNotEmpty) results.add(part);
          buffer.clear();
          i++;
          continue;
        }
      }

      buffer.write(char);
      i++;
    }

    final tail = buffer.toString().trim();
    if (tail.isNotEmpty) results.add(tail);
    return results;
  }

  static final RegExp _uriSchemePrefix = RegExp(
    r'^(?:[a-zA-Z][a-zA-Z0-9+.-]*:\/\/|magnet:\?)',
    caseSensitive: false,
  );
  static final RegExp _inputWordBoundary = RegExp(
    r'(?:^|[^A-Za-z0-9_$])input(?:$|[^A-Za-z0-9_$])',
  );

  /// 判断 URL 是否以标准 URI Scheme 开头（避免将非 JS 协议误判为脚本）
  static bool isUriScheme(String rawUrl) =>
      _uriSchemePrefix.hasMatch(rawUrl.trim());

  /// 判断 URL 是否为含有独立 `input` 变量的直接 JS 拼接表达式
  static bool isDirectInputJsUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty || isUriScheme(trimmed)) return false;
    return _inputWordBoundary.hasMatch(trimmed);
  }
}
