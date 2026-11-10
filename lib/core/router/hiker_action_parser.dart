import 'dart:convert';

/// 动作协议解析结果类型
enum HikerActionKind {
  script,
  navigation,
}

/// 脚本动作模型 (@lazyRule, @rule, input://, select://, confirm://)
class HikerScriptAction {
  final String baseUrl;
  final String code;
  final String marker; // 'lazyRule' | 'rule' | 'webLazyRule' | 'input' | 'select' | 'confirm'
  final Map<String, dynamic>? extra;

  HikerScriptAction({
    required this.baseUrl,
    required this.code,
    required this.marker,
    this.extra,
  });

  @override
  String toString() => 'HikerScriptAction(marker: $marker, baseUrl: $baseUrl, code: ${code.length > 40 ? code.substring(0, 40) + "..." : code})';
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

  /// 解析脚本动作 (优先匹配 input/select/confirm 与 @lazyRule=@rule)
  static HikerScriptAction? parseScriptAction(String rawUrl) {
    final url = rawUrl.trim();
    if (url.isEmpty) return null;

    // 1. JSON 结构化交互协议: input://{...}, select://{...}, confirm://{...}
    final jsonMatch = RegExp(r'^(input|select|confirm):\/\/(\{[\s\S]*\})$').firstMatch(url);
    if (jsonMatch != null) {
      try {
        final parsed = jsonDecode(jsonMatch.group(2)!);
        if (parsed is Map && parsed['js'] != null && parsed['js'].toString().trim().isNotEmpty) {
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

    // 3. 规避纯 JS 代码段
    final cleanHead = url.replaceFirst(RegExp(r'^(?:#[^#]+#)+'), '').trim();
    final startsAsJsCode = cleanHead.startsWith('.js:') ||
        cleanHead.startsWith('js:') ||
        cleanHead.startsWith('(') ||
        cleanHead.startsWith('{') ||
        cleanHead.startsWith('[') ||
        cleanHead.startsWith('"') ||
        cleanHead.startsWith("'") ||
        cleanHead.startsWith('`') ||
        RegExp(r'^(?:async\s+function|function|var|let|const|return|if|for|while|try|switch|\$\s*\(|\$\.)\b')
            .hasMatch(cleanHead) ||
        RegExp(r'^(?:async\s+)?(?:\([^)]*\)|[A-Za-z_$][\w$]*)\s*=>').hasMatch(cleanHead);
    if (startsAsJsCode) return null;

    // 4. 标准 @lazyRule=, @rule=, @webLazyRule=
    for (final marker in ['lazyRule', 'rule', 'webLazyRule']) {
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

      String code = url.substring(index + token.length);
      if (code.startsWith('.js:')) {
        code = code.substring(4);
      } else if (code.startsWith('js:')) {
        code = code.substring(3);
      }
      return HikerScriptAction(
        baseUrl: prefix,
        code: code,
        marker: marker,
      );
    }

    // 5. 无包装开头的 lazyRule=.js:...
    for (final marker in ['lazyRule', 'rule', 'webLazyRule']) {
      if (url.startsWith('$marker=')) {
        String code = url.substring(marker.length + 1);
        if (code.startsWith('.js:')) {
          code = code.substring(4);
        } else if (code.startsWith('js:')) {
          code = code.substring(3);
        }
        return HikerScriptAction(
          baseUrl: 'hiker://empty',
          code: code,
          marker: marker,
        );
      }
    }

    return null;
  }

  /// 解析导航动作
  static HikerNavigation parseNavigation(String rawUrl) {
    final url = rawUrl.trim();

    // 1. Toast 协议
    if (url.startsWith('toast://')) {
      return HikerNavigation(
        kind: HikerNavKind.toast,
        url: decoded(url.substring('toast://'.length)),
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
    if (RegExp(r'^(?:magnet:\?xt=|ed2k:\/\/|thunder:\/\/)', caseSensitive: false).hasMatch(url) ||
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
      return HikerNavigation(
        kind: HikerNavKind.rule,
        url: url,
        ruleTitle: rawText,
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
      final uri = Uri.tryParse('http://dummy${url.substring("hiker://filter".length)}');
      return HikerNavigation(
        kind: HikerNavKind.filter,
        url: url,
        filterKind: uri?.queryParameters['kind'] ?? '',
        filterValue: uri?.queryParameters['value'] ?? '',
      );
    }

    // 11. 视频直链协议
    if (url.startsWith('video://')) {
      return HikerNavigation(
        kind: HikerNavKind.video,
        url: url.substring('video://'.length).trim(),
      );
    }
    if (url.startsWith('hiker://video')) {
      String target = url.substring('hiker://video'.length).trim();
      if (target.startsWith('?url=')) {
        try {
          final u = Uri.tryParse(url.startsWith('http') ? url : 'http://mock$url');
          target = u?.queryParameters['url'] ?? target;
        } catch (_) {}
      }
      return HikerNavigation(
        kind: HikerNavKind.video,
        url: target,
      );
    }

    // 12. 小说阅读器协议 read://, hiker://read
    if (url.startsWith('read://') || url.startsWith('hiker://read')) {
      final clean = url
          .replaceFirst('read://', '')
          .replaceFirst('hiker://read?', '')
          .replaceFirst('hiker://read', '');
      return HikerNavigation(
        kind: HikerNavKind.novel,
        url: clean,
      );
    }

    // 13. Txt 阅读器协议 txt:// 或 .txt 文件后缀
    if (url.startsWith('txt://') ||
        url.toLowerCase().split('?')[0].endsWith('.txt')) {
      final clean = url.startsWith('txt://') ? url.substring('txt://'.length) : url;
      return HikerNavigation(
        kind: HikerNavKind.txt,
        url: clean,
      );
    }

    // 14. 漫画协议 comic://, hiker://comic
    if (url.startsWith('comic://') || url.startsWith('hiker://comic')) {
      final clean = url
          .replaceFirst('comic://', '')
          .replaceFirst('hiker://comic?', '')
          .replaceFirst('hiker://comic', '');
      return HikerNavigation(
        kind: HikerNavKind.comic,
        url: clean,
      );
    }

    // 15. 音频协议与音频直链扩展名
    final lower = url.toLowerCase().split('?')[0];
    if (url.startsWith('hiker://audio') ||
        lower.endsWith('.mp3') ||
        lower.endsWith('.m4a') ||
        lower.endsWith('.flac') ||
        lower.endsWith('.aac') ||
        lower.endsWith('.wav') ||
        lower.endsWith('.ogg')) {
      return HikerNavigation(
        kind: HikerNavKind.audio,
        url: url.replaceFirst('hiker://audio?', '').replaceFirst('hiker://audio', ''),
      );
    }

    // 16. 视频流媒体直接扩展名
    if (lower.endsWith('.m3u8') ||
        lower.endsWith('.mp4') ||
        lower.endsWith('.flv') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.webm') ||
        url.contains('#isVideo=true#')) {
      return HikerNavigation(
        kind: HikerNavKind.video,
        url: url.replaceAll('#isVideo=true#', ''),
      );
    }

    return HikerNavigation(
      kind: HikerNavKind.unknown,
      url: url,
    );
  }
}
