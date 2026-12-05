import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../../presentation/components/hiker_rich_text.dart';
import '../../../presentation/pages/comic_reader_page.dart';
import '../../../presentation/pages/novel_reader_page.dart';
import '../../../presentation/pages/txt_reader_page.dart';
import '../../browser/hiker_browser_service.dart';
import '../hiker_action_parser.dart';
import '../hiker_media_router.dart';
import 'action_rule_nav_helper.dart';

/// 轻量交互、媒体播放与阅读器导航执行器 (toast/copy/share/pics/video/audio/novel/txt/comic/magnet)
class ActionMediaNavExecutor {
  ActionMediaNavExecutor._();

  static Future<bool> tryExecute({
    required BuildContext context,
    required HikerNavigation nav,
    required RuleItem item,
    required HikerRule rule,
    required Function(String videoUrl, String title) onPlayVideo,
    String? currentUrl,
    List<RuleItem>? currentItems,
  }) async {
    switch (nav.kind) {
      case HikerNavKind.toast:
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(nav.url), duration: const Duration(seconds: 2)),
        );
        return true;

      case HikerNavKind.copy:
        final textToCopy = nav.url.replaceFirst(RegExp(r'^copy:\/\/'), '');
        await Clipboard.setData(ClipboardData(text: textToCopy));
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('已复制到剪贴板'), duration: Duration(seconds: 2)),
          );
        }
        return true;

      case HikerNavKind.share:
        final textToShare = nav.url.replaceFirst(RegExp(r'^share:\/\/'), '');
        await Clipboard.setData(ClipboardData(text: textToShare));
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text('已复制分享内容: $textToShare'),
                duration: const Duration(seconds: 2)),
          );
        }
        return true;

      case HikerNavKind.pics:
        final picList = nav.picUrls ??
            nav.url
                .replaceFirst(RegExp(r'^pics:\/\/'), '')
                .split('&&')
                .where((s) => s.trim().isNotEmpty)
                .toList();
        final rawChapters = item.extra['__comicChapters'];
        final comicChapters = rawChapters is List
            ? rawChapters
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : const <Map<String, dynamic>>[];
        final comicSeriesTitle = item.extra['__comicSeriesTitle']?.toString();
        final comicEpisodeTitle = item.extra['__comicEpisodeTitle']?.toString();
        final comicEpisodeIdx = item.extra['__comicEpisodeIndex'] is num
            ? (item.extra['__comicEpisodeIndex'] as num).toInt()
            : 0;
        final comicDetailUrl = item.extra['__comicDetailUrl']?.toString();
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ComicReaderPage(
              comicTitle: (comicSeriesTitle != null && comicSeriesTitle.isNotEmpty)
                  ? comicSeriesTitle
                  : (item.title.isNotEmpty ? item.title : '图集阅览'),
              episodeTitle: (comicEpisodeTitle != null && comicEpisodeTitle.isNotEmpty)
                  ? comicEpisodeTitle
                  : '多图浏览',
              images: picList,
              episodes: comicChapters,
              initialEpisodeIndex: comicEpisodeIdx,
              rule: rule,
              detailUrl: comicDetailUrl ?? currentUrl ?? nav.url,
            ),
          ),
        );
        return true;

      case HikerNavKind.video:
      case HikerNavKind.audio:
        var finalNav = nav;
        final rawItemUrl = (item.url ?? '').toLowerCase();
        if (nav.kind == HikerNavKind.video &&
            rawItemUrl.contains('#isvideo=true#') &&
            ActionRuleNavHelper.needsHeadlessSniffing(nav.url)) {
          final parsed = HikerActionParser.extractUrlAndHeaders(nav.url);
          final sniffed = await HikerBrowserService.instance.sniffMediaUrl(
            targetUrl: parsed.url,
            headers: parsed.headers,
            cancelled: Completer<void>().future,
          );
          if (sniffed != null && sniffed.url.trim().isNotEmpty) {
            final headerSuffix = sniffed.headers.isEmpty
                ? ''
                : ';{${sniffed.headers.entries.map((e) => '${e.key}@${e.value}').join('&&')}}';
            finalNav = HikerNavigation(
              kind: HikerNavKind.video,
              url: '${sniffed.url.trim()}$headerSuffix',
            );
          }
        }
        if (!context.mounted) return true;
        HikerMediaRouter.open(
          context,
          finalNav,
          title: item.title,
          coverUrl: item.img,
          ruleTitle: rule.title,
          rule: rule,
          detailUrl: currentUrl,
          sourceUrl: item.extra['__sourceActionUrl']?.toString() ?? item.url,
          items: currentItems,
          anchorItem: item,
          onVideo: (url, title) => onPlayVideo(url, title),
        );
        return true;

      case HikerNavKind.novel:
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => NovelReaderPage(
              bookTitle: item.title,
              chapterTitle: '正文阅读',
              initialContent: item.desc ?? '正在载入内容...',
              chapters: [
                {
                  'title': item.title,
                  'url': nav.rawUrl ?? nav.url,
                  'extra': item.extra
                },
              ],
              rule: rule,
              detailUrl: currentUrl ?? nav.url,
            ),
          ),
        );
        return true;

      case HikerNavKind.txt:
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => TxtReaderPage(
              title: item.title,
              url: nav.url.startsWith('http') ? nav.url : null,
              filePath: !nav.url.startsWith('http') ? nav.url : null,
              initialText: item.desc,
            ),
          ),
        );
        return true;

      case HikerNavKind.comic:
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ComicReaderPage(
              comicTitle: item.title,
              episodeTitle: '图集阅览',
              images: item.img != null ? [item.img!] : [],
              episodes: [
                {
                  'title': item.title,
                  'url': nav.rawUrl ?? nav.url,
                  'extra': item.extra
                },
              ],
              rule: rule,
              detailUrl: currentUrl ?? nav.url,
            ),
          ),
        );
        return true;

      case HikerNavKind.magnet:
        final magnetUrl = nav.url.trim();
        if (magnetUrl.isNotEmpty) {
          final title = HikerRichText.getPlainText(item.title).trim();
          onPlayVideo(magnetUrl, title.isNotEmpty ? title : '磁力云播');
        }
        return true;

      default:
        return false;
    }
  }
}
