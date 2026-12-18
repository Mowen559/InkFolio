import 'dart:convert';
import '../../market/import/rule_click_import_handler.dart';
import '../action/action_params_and_prompt.dart';
import 'hiker_action_models.dart';
import 'playback_payload_parser.dart';

/// 非脚本导航协议（Toast/复制/搜索/文件/浏览器/阅读器/规则切换）解析器
class NavigationActionParser {
  NavigationActionParser._();

  static String decoded(dynamic value) =>
      value == null ? '' : ActionParamsAndPrompt.safeDecodeUriComponent(value.toString());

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
        rawUrl: url,
      );
    }
    if (novel.hasMatch(target) ||
        (RegExp(r'^(?:https?|hiker)://', caseSensitive: false)
                .hasMatch(target) &&
            tags.hasMatch(target))) {
      return HikerNavigation(
        kind: HikerNavKind.novel,
        url: target.replaceFirst(novel, '').replaceAll(tags, ''),
        rawUrl: url,
      );
    }
    return null;
  }

  static HikerNavigation parseNavigation(
    String rawUrl, {
    bool preferAudio = false,
  }) {
    final url = rawUrl.trim();

    if (url.startsWith('toast://')) {
      return HikerNavigation(
        kind: HikerNavKind.toast,
        url: decoded(url.substring('toast://'.length)),
      );
    }
    if (url.startsWith('copy://')) {
      return HikerNavigation(
        kind: HikerNavKind.copy,
        url: decoded(url.substring('copy://'.length)),
      );
    }
    if (url.startsWith('share://')) {
      return HikerNavigation(
        kind: HikerNavKind.share,
        url: decoded(url.substring('share://'.length)),
      );
    }
    if (url.startsWith('pics://')) {
      final raw = url.substring('pics://'.length).trim();
      return HikerNavigation(
        kind: HikerNavKind.pics,
        url: url,
        picUrls: splitPicsUrls(raw),
      );
    }
    if (url.startsWith('back://') || url == 'back') {
      return HikerNavigation(kind: HikerNavKind.back, url: url);
    }

    if (url.startsWith('hiker://search')) {
      return _parseSearch(url);
    }
    if (url.startsWith('fileSelect://')) {
      return HikerNavigation(
        kind: HikerNavKind.fileSelect,
        url: url,
        callbackJs: url.substring('fileSelect://'.length).trim(),
      );
    }
    if (url.startsWith('editFile://')) {
      final body = url.substring('editFile://'.length);
      final jsIdx = body.indexOf('@js=');
      final rawPath = jsIdx >= 0 ? body.substring(0, jsIdx) : body;
      final cbJs = jsIdx >= 0 ? body.substring(jsIdx + 4).trim() : null;
      return HikerNavigation(
        kind: HikerNavKind.editFile,
        url: url,
        filePath: decoded(rawPath.trim()),
        callbackJs: (cbJs != null && cbJs.isNotEmpty) ? cbJs : null,
      );
    }
    if (url.startsWith('openFile://')) {
      return HikerNavigation(
        kind: HikerNavKind.openFile,
        url: url,
        filePath: decoded(url.substring('openFile://'.length)),
      );
    }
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
      return HikerNavigation(kind: HikerNavKind.magnet, url: url);
    }

    if (url.startsWith('web://')) {
      return HikerNavigation(
        kind: HikerNavKind.webview,
        url: url.substring('web://'.length),
        rawUrl: url,
      );
    }
    if (url.startsWith('hiker://webview')) {
      return _parseWebview(url);
    }
    if (RegExp(r'^(?:x5Rule|x5Lazy|webRule):\/\/').hasMatch(url)) {
      return HikerNavigation(
        kind: HikerNavKind.browser,
        url: url.replaceFirst(RegExp(r'^(?:x5Rule|x5Lazy|webRule):\/\/'), ''),
      );
    }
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

    if (url.startsWith('hiker://page/')) {
      return HikerNavigation(kind: HikerNavKind.page, url: url);
    }
    if (url.startsWith('rule://') || url.startsWith('hiker://import')) {
      return _parseRuleUri(url);
    }
    if (url.startsWith('海阔视界') || url.startsWith('dcapp1:') || url.startsWith('dccloud://')) {
      return HikerNavigation(kind: HikerNavKind.ruleToken, url: url, token: url);
    }
    if (url.startsWith('hiker://home@')) {
      return HikerNavigation(
        kind: HikerNavKind.rule,
        url: url,
        ruleTitle: decoded(url.substring('hiker://home@'.length)),
      );
    }
    if (url.startsWith('hiker://collection') ||
        url.startsWith('hiker://bookmark') ||
        url.startsWith('hiker://history')) {
      return HikerNavigation(kind: HikerNavKind.collection, url: url);
    }
    if (url.startsWith('hiker://explore') || url.startsWith('hiker://homeSettings')) {
      return HikerNavigation(kind: HikerNavKind.explore, url: url);
    }
    if (url.startsWith('hiker://localMedia')) {
      return HikerNavigation(kind: HikerNavKind.localMedia, url: url);
    }
    if (url.startsWith('hiker://js') || url.startsWith('hiker://tools')) {
      return HikerNavigation(kind: HikerNavKind.jsPlugin, url: url);
    }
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
    if (url.startsWith('txt://') ||
        url.toLowerCase().split('?')[0].endsWith('.txt')) {
      final clean =
          url.startsWith('txt://') ? url.substring('txt://'.length) : url;
      return HikerNavigation(kind: HikerNavKind.txt, url: clean);
    }

    return PlaybackPayloadParser.parseMediaNavigation(
          url,
          preferAudio: preferAudio,
        ) ??
        HikerNavigation(kind: HikerNavKind.unknown, url: url);
  }

  static HikerNavigation _parseSearch(String url) {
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
    return HikerNavigation(
      kind: HikerNavKind.search,
      url: url,
      keyword: parts.isNotEmpty ? decoded(parts[0]) : '',
      ruleTitle: parts.length > 1 ? decoded(parts[1]) : '',
    );
  }

  static HikerNavigation _parseWebview(String url) {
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

  static HikerNavigation _parseRuleUri(String url) {
    final importPayload = RuleClickImportHandler.extractImportPayload(url);
    if (importPayload != null) {
      if (importPayload.startsWith('{') && importPayload.endsWith('}')) {
        try {
          final payload = jsonDecode(importPayload);
          if (payload is Map<String, dynamic>) {
            return HikerNavigation(
              kind: HikerNavKind.rulePayload,
              url: url,
              payload: payload,
              token: importPayload,
            );
          }
        } catch (_) {}
      }
      return HikerNavigation(
        kind: HikerNavKind.ruleToken,
        url: url,
        token: importPayload,
      );
    }
    final rawText = decoded(url.substring('rule://'.length));
    final parts = rawText.split('@');
    return HikerNavigation(
      kind: HikerNavKind.rule,
      url: url,
      ruleTitle: parts[0].trim(),
      filterValue: parts.length > 1 ? parts[1].trim() : null,
    );
  }

  static final RegExp _picsNextEntryStartRe = RegExp(
    r'^(?:https?:\/\/|\/\/|hiker:\/\/|file:\/\/|data:image\/|[a-zA-Z]:[\/\\]|\/)',
    caseSensitive: false,
  );

  /// 拆分 `pics://` 多图列表，避免误切 `@js=() => { ... }` 或 `{Referer@...&&...}` 内的 `&&`
  static List<String> splitPicsUrls(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const [];
    if (!trimmed.contains('&&')) return [trimmed];

    final out = <String>[];
    final buf = StringBuffer();
    bool inSingle = false, inDouble = false, inBacktick = false;
    bool inLineComment = false, inBlockComment = false, escaped = false;
    bool inJsSuffix = false;
    int paren = 0, brace = 0, bracket = 0;

    for (var i = 0; i < trimmed.length; i++) {
      final ch = trimmed[i];
      if (inLineComment) {
        buf.write(ch);
        if (ch == '\n' || ch == '\r') inLineComment = false;
        continue;
      }
      if (inBlockComment) {
        buf.write(ch);
        if (ch == '*' && i + 1 < trimmed.length && trimmed[i + 1] == '/') {
          buf.write('/');
          i++;
          inBlockComment = false;
        }
        continue;
      }
      if (escaped) {
        buf.write(ch);
        escaped = false;
        continue;
      }
      if ((inSingle || inDouble || inBacktick) && ch == r'\') {
        buf.write(ch);
        escaped = true;
        continue;
      }
      if (ch == "'" && !inDouble && !inBacktick) {
        inSingle = !inSingle;
        buf.write(ch);
        continue;
      }
      if (ch == '"' && !inSingle && !inBacktick) {
        inDouble = !inDouble;
        buf.write(ch);
        continue;
      }
      if (ch == '`' && !inSingle && !inDouble) {
        inBacktick = !inBacktick;
        buf.write(ch);
        continue;
      }
      if (!inSingle && !inDouble && !inBacktick) {
        if (inJsSuffix && ch == '/' && i + 1 < trimmed.length) {
          final next = trimmed[i + 1];
          if (next == '/') {
            buf.write('//');
            i++;
            inLineComment = true;
            continue;
          }
          if (next == '*') {
            buf.write('/*');
            i++;
            inBlockComment = true;
            continue;
          }
        }
        if (ch == '(') {
          paren++;
        } else if (ch == ')' && paren > 0) {
          paren--;
        } else if (ch == '{') {
          brace++;
        } else if (ch == '}' && brace > 0) {
          brace--;
        } else if (ch == '[') {
          bracket++;
        } else if (ch == ']' && bracket > 0) {
          bracket--;
        } else if (paren == 0 && brace == 0 && bracket == 0) {
          if (trimmed.startsWith('@js=', i) || trimmed.startsWith('@image=', i)) {
            inJsSuffix = true;
          } else if (ch == '&' && i + 1 < trimmed.length && trimmed[i + 1] == '&') {
            final rest = trimmed.substring(i + 2).trimLeft();
            if (!inJsSuffix || _picsNextEntryStartRe.hasMatch(rest)) {
              final part = buf.toString().trim();
              if (part.isNotEmpty) out.add(part);
              buf.clear();
              inJsSuffix = false;
              i++;
              continue;
            }
          }
        }
      }
      buf.write(ch);
    }
    final tail = buf.toString().trim();
    if (tail.isNotEmpty) out.add(tail);
    return out;
  }
}
