import 'dart:convert';
import '../../domain/models/page_frame.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../config/app_settings.dart';

/// 通用漫画/图集详情页识别器 (支持单源规则、frameLoad 聚合子源与 pics:// 章节特征识别)
class ComicMediaDetector {
  ComicMediaDetector._();

  static bool isComicDetail({
    required HikerRule rule,
    required RuleItem rootItem,
    required String cleanTargetUrl,
    List<RuleItem> detailItems = const [],
    List<Map<String, String>> episodes = const [],
    Map<String, dynamic> pageParams = const {},
  }) {
    final col = rule.colType.toLowerCase();
    final ruleType = (rule.type ?? '').toLowerCase();
    final title = (rule.title + rootItem.title).toLowerCase();
    if (ruleType == 'cartoon' ||
        ruleType == 'comic' ||
        col.contains('comic') ||
        title.contains('漫画') ||
        title.contains('comic')) {
      return true;
    }

    if (cleanTargetUrl.toLowerCase().contains('#comic#')) return true;
    if (_hasComicProtocol(rootItem.url)) return true;

    final envelopeRule = _decodeRuleEnvelope(
      pageParams['RULE'] ?? rootItem.extra['RULE'],
    );
    if (envelopeRule != null) {
      final subType = (envelopeRule['type'] ?? '').toString().toLowerCase();
      final subCol =
          '${envelopeRule['col_type'] ?? ''} ${envelopeRule['detail_col_type'] ?? ''}'
              .toLowerCase();
      final subDetailFind = (envelopeRule['detail_find_rule'] ?? '').toString();
      if (subType == 'cartoon' ||
          subType == 'comic' ||
          subCol.contains('comic') ||
          subDetailFind.contains('pics://') ||
          subDetailFind.contains('comic://')) {
        return true;
      }
    }

    for (final ep in episodes.take(12)) {
      if (_hasComicProtocol(ep['url']) || _hasComicProtocol(ep['primaryUrl'])) {
        return true;
      }
    }
    for (final it in detailItems.take(16)) {
      if (_hasComicProtocol(it.url)) return true;
    }
    return false;
  }

  static final RegExp _nonVideoProtocolRe = RegExp(
    r'pics://|comic://|hiker://comic|read://|hiker://read|#readtheme#|#gametheme#|#comic#',
    caseSensitive: false,
  );
  static final RegExp _strongVideoSignalRe = RegExp(
    r'\.(?:m3u8|mp4|mkv|flv|ts)(?:[?#"\x27&]|$)|#isvideo=true#|video://|x5rule://|/play/|/vodplay/|/vod-play/',
    caseSensitive: false,
  );
  static final RegExp _videoCrewMetaRe = RegExp(r'(?:导演|主演|演员)\s*[:：]');
  static final RegExp _authorMetaRe = RegExp(r'作者\s*[:：]');
  static final RegExp _comicTitleHintRe = RegExp(r'(?:漫画|韩漫|日漫|国漫|comic|manga|manhua)', caseSensitive: false);
  static final RegExp _comicChapterRe = RegExp(r'(?:第\s*\d+\s*话|\b\d+\s*话\b|序章|番外)');

  /// 判断单条选集 URL 是否属于漫画/图集/阅读等非视频协议（兼容 `@lazyRule=` 内嵌协议）
  static bool isNonVideoEpisodeUrl(String? rawUrl) {
    final url = (rawUrl ?? '').trim();
    return url.isNotEmpty && _nonVideoProtocolRe.hasMatch(url);
  }

  /// 综合规则元数据、栈帧上下文与详情条目结构判定当前是否为漫画/阅读等非视频详情页
  static bool isNonVideoDetailFrame({
    required HikerRule rule,
    PageFrame? frame,
    List<RuleItem> items = const [],
  }) {
    if (AppSettings.isExplicitNonVideoRule(rule)) return true;
    final targetUrl = (frame?.targetUrl ?? '').trim();
    if (_nonVideoProtocolRe.hasMatch(targetUrl)) return true;

    final rootItem = frame?.parentItem ?? RuleItem(title: frame?.pageTitle ?? '', url: targetUrl);
    if (isComicDetail(
      rule: rule,
      rootItem: rootItem,
      cleanTargetUrl: targetUrl,
      detailItems: items,
      pageParams: frame?.pageParams ?? const {},
    )) {
      return true;
    }

    final frameScript = '${frame?.resolvedCode ?? ''}\n${frame?.inlineRule ?? ''}'.toLowerCase();
    if (frameScript.contains('pics://') || frameScript.contains('comic://') || frameScript.contains('read://')) {
      return true;
    }

    if (items.isEmpty) return false;
    return _hasStructuredNonVideoHints(
      items: items,
      contextText: '${frame?.pageTitle ?? ''} ${rootItem.title} ${rootItem.desc ?? ''}',
    );
  }

  static bool _hasStructuredNonVideoHints({
    required List<RuleItem> items,
    required String contextText,
  }) {
    var hasStrongVideo = false;
    var chapterCount = 0;
    final metaBuf = StringBuffer(contextText);

    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      final url = (it.url ?? '').trim();
      if (_nonVideoProtocolRe.hasMatch(url)) return true;
      if (_strongVideoSignalRe.hasMatch(url)) hasStrongVideo = true;
      if (i < 6) {
        metaBuf
          ..write('\n')
          ..write(it.title)
          ..write('\n')
          ..write(it.desc ?? '');
      }
      if (url.isNotEmpty && url != 'hiker://empty' && _comicChapterRe.hasMatch(it.title)) {
        chapterCount++;
      }
    }

    if (hasStrongVideo) return false;
    final meta = metaBuf.toString().replaceAll(RegExp(r'<[^>]+>'), ' ');
    if (_videoCrewMetaRe.hasMatch(meta)) return false;
    if (_authorMetaRe.hasMatch(meta)) return true;
    return chapterCount >= 2 && _comicTitleHintRe.hasMatch(meta);
  }

  static bool _hasComicProtocol(String? url) {
    if (url == null || url.isEmpty) return false;
    final lower = url.toLowerCase();
    return lower.contains('pics://') ||
        lower.contains('comic://') ||
        lower.contains('hiker://comic');
  }

  static Map<String, dynamic>? _decodeRuleEnvelope(dynamic raw) {
    if (raw is Map) {
      return raw.map((k, v) => MapEntry(k.toString(), v));
    }
    if (raw is! String) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    try {
      if (trimmed.startsWith('{')) {
        final parsed = jsonDecode(trimmed);
        return parsed is Map ? Map<String, dynamic>.from(parsed) : null;
      }
      final normalized = base64.normalize(trimmed);
      final jsonStr = utf8.decode(base64Decode(normalized));
      final parsed = jsonDecode(jsonStr);
      return parsed is Map ? Map<String, dynamic>.from(parsed) : null;
    } catch (_) {
      return null;
    }
  }
}
