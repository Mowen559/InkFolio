import 'dart:convert';
import '../market/import/rule_click_import_handler.dart';
import 'action/action_params_and_prompt.dart';
import 'action_media_parser.dart';
import 'action_models.dart';

/// 动作路由非脚本导航协议解析器 (ActionNavigationParser)
/// 负责 toast://, copy://, share://, pics://, back://, hiker://search,
/// editFile://, openFile://, download://, magnet:, hiker://rule, hiker://page 等原生协议解析
class ActionNavigationParser {
  static String decoded(dynamic value) =>
      value == null ? '' : ActionParamsAndPrompt.safeDecodeUriComponent(value.toString());

  /// 解析图集与小说阅读器导航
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

  /// 解析导航动作
  static HikerNavigation parseNavigation(
    String rawUrl, {
    bool preferAudio = false,
    HikerScriptAction? Function(String)? scriptActionParser,
  }) {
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
    if (url.startsWith('rule://') || url.startsWith('hiker://import')) {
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
      final ruleName = parts[0].trim();
      final category = parts.length > 1 ? parts[1].trim() : null;
      return HikerNavigation(
        kind: HikerNavKind.rule,
        url: url,
        ruleTitle: ruleName,
        filterValue: category,
      );
    }
    if (url.startsWith('海阔视界') || url.startsWith('dcapp1:') || url.startsWith('dccloud://')) {
      return HikerNavigation(
        kind: HikerNavKind.ruleToken,
        url: url,
        token: url,
      );
    }
    if (url.startsWith('hiker://home@')) {
      return HikerNavigation(
        kind: HikerNavKind.rule,
        url: url,
        ruleTitle: decoded(url.substring('hiker://home@'.length)),
      );
    }

    // 9. 收藏夹 / 书签 / 历史 / 内置生态页回退
    if (url.startsWith('hiker://collection') ||
        url.startsWith('hiker://bookmark') ||
        url.startsWith('hiker://history')) {
      return HikerNavigation(
        kind: HikerNavKind.collection,
        url: url,
      );
    }
    if (url.startsWith('hiker://explore')) {
      return HikerNavigation(kind: HikerNavKind.explore, url: url);
    }
    if (url.startsWith('hiker://localMedia')) {
      return HikerNavigation(kind: HikerNavKind.localMedia, url: url);
    }
    if (url.startsWith('hiker://js')) {
      return HikerNavigation(kind: HikerNavKind.jsPlugin, url: url);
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

    return ActionMediaParser.parseMediaNavigation(
          url,
          preferAudio: preferAudio,
          scriptActionParser: scriptActionParser,
        ) ??
        HikerNavigation(
          kind: HikerNavKind.unknown,
          url: url,
        );
  }
}
