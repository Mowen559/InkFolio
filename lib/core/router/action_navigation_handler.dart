import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../domain/models/col_type.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/rule.dart';
import '../browser/hiker_browser_service.dart';
import '../database/app_database.dart';
import '../engine/hiker_ui_actions.dart';
import '../market/import/rule_click_import_handler.dart';
import '../navigation/safe_navigator.dart';
import '../../presentation/pages/comic_reader_page.dart';
import '../../presentation/pages/detail_page.dart';
import '../../presentation/pages/novel_reader_page.dart';
import '../../presentation/pages/search_page.dart';
import '../../presentation/pages/subpage_page.dart';
import '../../presentation/pages/txt_reader_page.dart';
import 'action/comic_context_helper.dart';
import 'action/page_title_resolver.dart';
import 'hiker_action_parser.dart';
import 'hiker_media_router.dart';
import '../util/media_url_kind.dart';
import '../../presentation/pages/image_viewer_page.dart';

/// 动作路由标准导航动作处理器 (ActionNavigationHandler)
/// 负责 Toast、复制、分享、多媒体直开、阅读器、内嵌浏览器、原生子页面与详情页流转
class ActionNavigationHandler {
  /// 处理非脚本的标准导航动作
  static Future<void> handleNavigation({
    required BuildContext context,
    required HikerNavigation nav,
    required RuleItem item,
    required HikerRule rule,
    required Function(String key, String value) onVarChanged,
    required VoidCallback onRefresh,
    required Function(String videoUrl, String title) onPlayVideo,
    required bool Function(String) isNoOpEmptyUrl,
    void Function(bool refresh)? onBack,
    Function(List<RuleItem> items)? onUpdateItems,
    Function(RuleItem oldItem, RuleItem newItem)? onReplaceSingleItem,
    Function(HikerUiAction action)? onUiAction,
    void Function(RuleItem item, String path, String targetUrl,
            {String? inlineRule})?
        onForwardSubpage,
    void Function(RuleItem item, String targetUrl, {String? inlineRule})?
        onForwardDetail,
    void Function(String ruleTitle, String? category)? onSwitchRule,
    String? currentUrl,
    String? currentHtml,
    List<RuleItem>? currentItems,
  }) async {
    switch (nav.kind) {
      case HikerNavKind.toast:
        if (nav.url.trim().isNotEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text(nav.url), duration: const Duration(seconds: 2)),
          );
        }
        break;

      case HikerNavKind.copy:
        final textToCopy = nav.url.replaceFirst(RegExp(r'^copy:\/\/'), '');
        await Clipboard.setData(ClipboardData(text: textToCopy));
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('已复制到剪贴板'), duration: Duration(seconds: 2)),
          );
        }
        break;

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
        break;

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
        final comicEpisodeIdx = item.extra['__comicEpisodeIndex'] is num
            ? (item.extra['__comicEpisodeIndex'] as num).toInt()
            : 0;
        final comicDetailUrl = item.extra['__comicDetailUrl']?.toString();
        final resolvedTitles = ComicContextHelper.resolveReaderTitles(item, rule);
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ComicReaderPage(
              comicTitle: resolvedTitles.comicTitle,
              episodeTitle: resolvedTitles.episodeTitle,
              images: picList,
              episodes: comicChapters,
              initialEpisodeIndex: comicEpisodeIdx,
              rule: rule,
              detailUrl: comicDetailUrl ?? currentUrl ?? nav.url,
            ),
          ),
        );
        break;

      case HikerNavKind.video:
      case HikerNavKind.audio:
        HikerMediaRouter.open(
          context,
          nav,
          title: item.title,
          coverUrl: item.img,
          ruleTitle: rule.title,
          rule: rule,
          detailUrl: currentUrl,
          sourceUrl: item.url,
          items: currentItems,
          anchorItem: item,
          onVideo: (url, title) => onPlayVideo(url, title),
        );
        break;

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
        break;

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
        break;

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
        break;

      case HikerNavKind.webview:
      case HikerNavKind.browser:
        HikerBrowserService.instance.openInAppBrowser(
          context,
          url: nav.url,
          title: item.title.isNotEmpty ? item.title : '网页浏览',
          onMediaDetected: (stream) => HikerMediaRouter.openDetected(
            context,
            stream,
            title: item.title,
            rule: rule,
            detailUrl: nav.url,
            items: currentItems,
            anchorItem: item,
            onVideo: (url, title) => onPlayVideo(url, title),
          ),
        );
        break;

      case HikerNavKind.captcha:
        await HikerBrowserService.instance.openCaptchaModal(
          context,
          url: nav.url,
          ruleTitle: rule.title,
          onVerified: onRefresh,
        );
        break;

      case HikerNavKind.page:
        // 1. 核心支持：hiker://page/fypage 当前主页就地状态更新与分类切换
        if (nav.url.startsWith('hiker://page/fypage')) {
          try {
            final uri = Uri.parse(
                nav.url.replaceFirst('hiker://page/fypage', 'http://dummy'));
            if (uri.queryParameters.containsKey('tab')) {
              onVarChanged('navtitle', uri.queryParameters['tab']!);
            }
            if (uri.queryParameters.containsKey('c')) {
              onVarChanged('homeCat', uri.queryParameters['c']!);
            }
          } catch (_) {}
          onRefresh();
          return;
        }

        // 2. 原生子页面体系：hiker://page/{path} 提取对应子页面
        final path = nav.url
            .replaceFirst(RegExp(r'^hiker:\/\/page\/'), '')
            .split('?')[0]
            .split('#')[0]
            .trim();

        // 优先在当前主视口转发 (In-Viewport Forwarding)
        if (onForwardSubpage != null) {
          onForwardSubpage(item, path, nav.url);
          return;
        }

        final navFuture = SafeNavigator.pushUnique<bool>(
          context,
          MaterialPageRoute<bool>(
            settings: const RouteSettings(name: '/subpage'),
            builder: (_) => SubpagePage(
              rule: rule, subpagePath: path,
              initialTitle: PageTitleResolver.resolve(item: item, targetUrl: nav.url, rule: rule, subpagePath: path, fallback: path, defaultLabel: '子页面'),
              targetUrl: nav.url, parentItem: item, parentHtml: currentHtml,
            ),
          ),
          dedupeKey: 'subpage:${rule.id}:$path:${nav.url}',
        );
        navFuture.then((didRefresh) {
          if (didRefresh == true) onRefresh();
        });
        break;

      case HikerNavKind.back:
        if (onBack != null) {
          onBack(false);
        } else {
          Navigator.maybePop(context);
        }
        break;

      case HikerNavKind.search:
        SafeNavigator.pushUnique(
          context,
          MaterialPageRoute(settings: const RouteSettings(name: '/search'), builder: (_) => SearchPage(initialKeyword: nav.keyword)),
          dedupeKey: 'search:global:${nav.keyword ?? ''}',
        );
        break;

      case HikerNavKind.rulePayload:
      case HikerNavKind.ruleToken:
        final rawCmd = nav.token ?? nav.url;
        if (rawCmd.isNotEmpty) {
          await RuleClickImportHandler.promptAndImport(
            context,
            rawCommand: rawCmd,
            onImported: onRefresh,
          );
        }
        break;

      case HikerNavKind.rule:
        final targetRuleTitle = nav.ruleTitle ?? '';
        if (targetRuleTitle.isNotEmpty) {
          if (onSwitchRule != null) {
            onSwitchRule(targetRuleTitle, nav.filterValue);
          } else {
            AppDatabase.instance.getRuleByTitle(targetRuleTitle).then((target) {
              if (target != null && context.mounted) {
                AppDatabase.instance.setActiveRuleId(target.id);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('已切换至规则: ${target.title}')),
                );
                onRefresh();
              }
            });
          }
        }
        break;

      case HikerNavKind.unknown:
      default:
        // 核心防御 1：输入框组件与纯非影视占位条目决不可进入详情页
        if (item.colType == ArticleColType.input ||
            item.colType == ArticleColType.blankBlock ||
            item.colType == ArticleColType.line ||
            item.colType == ArticleColType.lineBlank) {
          debugPrint(
              '[HikerAction] 忽略组件型条目的未知导航跳转: ${item.colType} -> ${nav.url}');
          return;
        }

        final cleanNavUrl = nav.url.trim();
        if (item.colType != ArticleColType.x5WebviewSingle && isImageUrl(cleanNavUrl)) {
          await ImageViewerPage.open(context, url: cleanNavUrl, title: item.title);
          return;
        }
        final looksLikeJs = cleanNavUrl.startsWith('(') ||
            cleanNavUrl.startsWith('js:') ||
            cleanNavUrl.startsWith('.js:') ||
            cleanNavUrl.contains('\n') ||
            RegExp(r'^(?:function|async\s+function|var|let|const|return|putMyVar|clearMyVar|refreshPage)\b')
                .hasMatch(cleanNavUrl);
        final isHikerDetailParamUrl =
            cleanNavUrl.startsWith('hiker://') &&
                cleanNavUrl.contains('##') &&
                rule.hasDetailRule;
        if (isNoOpEmptyUrl(cleanNavUrl) ||
            (cleanNavUrl.startsWith('hiker://') && !isHikerDetailParamUrl) ||
            looksLikeJs) {
          debugPrint('[HikerAction] 拦截纯 JS 或非详情页 URL 进入详情页: $cleanNavUrl');
          return;
        }

        final isWebpageCol = item.colType == ArticleColType.x5WebviewSingle;
        final isHttpUrl =
            nav.url.startsWith('http://') || nav.url.startsWith('https://');
        final hasDetailRule =
            rule.hasDetailRule || (item.url?.contains('##') ?? false);

        // A. 明确属于网页型小程序或非影视纯网页：启动内置多功能浏览器容器
        if (isWebpageCol || (isHttpUrl && !hasDetailRule)) {
          HikerBrowserService.instance.openInAppBrowser(
            context,
            url: nav.url,
            title: item.title.isNotEmpty ? item.title : '网页应用',
            onMediaDetected: (stream) => HikerMediaRouter.openDetected(
              context,
              stream,
              title: item.title,
              rule: rule,
              detailUrl: nav.url,
              items: currentItems,
              anchorItem: item,
              onVideo: (url, title) => onPlayVideo(url, title),
            ),
          );
          return;
        }

        // B. 真正的影视二级详情页：优先主视口转发 (In-Viewport Forwarding)
        String detailTargetUrl = nav.url;
        String? detailInlineRule;
        if (detailTargetUrl.contains('@rule=')) {
          final parts = detailTargetUrl.split('@rule=');
          detailTargetUrl = parts[0].trim();
          detailInlineRule = parts.sublist(1).join('@rule=').trim();
        }

        if (onForwardDetail != null) {
          onForwardDetail(item, detailTargetUrl, inlineRule: detailInlineRule);
          return;
        }

        if (context.mounted) {
          SafeNavigator.pushUnique(
            context,
            MaterialPageRoute(
              settings: const RouteSettings(name: '/detail'),
              builder: (_) => DetailPage(rule: rule, item: item, targetUrl: detailTargetUrl, inlineRule: detailInlineRule),
            ),
            dedupeKey: 'detail:${rule.id}:$detailTargetUrl',
          );
        }
        break;
    }
  }

  /// 处理二级页面内联规则动作 (@rule=)
  /// 优先识别影视卡片流转至影视二级详情，并完整透传 inlineRule
  static Future<void> handleRuleNavAction({
    required BuildContext context,
    required HikerRuleNavAction action,
    required RuleItem item,
    required HikerRule rule,
    required VoidCallback onRefresh,
    void Function(RuleItem item, String path, String targetUrl,
            {String? inlineRule})?
        onForwardSubpage,
    void Function(RuleItem item, String targetUrl, {String? inlineRule})?
        onForwardDetail,
    String? currentUrl,
    String? currentHtml,
    List<RuleItem>? currentItems,
  }) async {
    final cleanTargetUrl = action.targetUrl;
    final inlineRule = action.inlineRule;

    final isMovieType = item.colType == ArticleColType.movie1 ||
        item.colType == ArticleColType.movie2 ||
        item.colType == ArticleColType.movie3 ||
        item.colType == ArticleColType.movie1VerticalPic ||
        item.colType == ArticleColType.movie1VerticalPicBlur;

    final looksLikeDetailUrl = cleanTargetUrl.contains('/qkwtv/') ||
        cleanTargetUrl.contains('/vod/') ||
        cleanTargetUrl.contains('/detail/') ||
        cleanTargetUrl.contains('/show/') ||
        cleanTargetUrl.contains('/bangumi/');

    if (isMovieType || looksLikeDetailUrl) {
      if (onForwardDetail != null) {
        onForwardDetail(item, cleanTargetUrl, inlineRule: inlineRule);
        return;
      }
      if (context.mounted) {
        SafeNavigator.pushUnique(
          context,
          MaterialPageRoute(
            settings: const RouteSettings(name: '/detail'),
            builder: (_) => DetailPage(rule: rule, item: item, targetUrl: cleanTargetUrl, inlineRule: inlineRule),
          ),
          dedupeKey: 'detail:${rule.id}:$cleanTargetUrl',
        );
      }
      return;
    }

    final subpagePath = item.title.isNotEmpty ? item.title : cleanTargetUrl;
    if (onForwardSubpage != null) {
      onForwardSubpage(item, subpagePath, cleanTargetUrl,
          inlineRule: inlineRule);
      return;
    }
    if (context.mounted) {
      final navFuture = SafeNavigator.pushUnique<bool>(
        context,
        MaterialPageRoute<bool>(
          settings: const RouteSettings(name: '/subpage'),
          builder: (_) => SubpagePage(
            rule: rule, subpagePath: subpagePath,
            initialTitle: item.title.isNotEmpty ? item.title : null,
            targetUrl: cleanTargetUrl, inlineRule: inlineRule, parentItem: item, parentHtml: currentHtml,
          ),
        ),
        dedupeKey: 'subpage:${rule.id}:$subpagePath:$cleanTargetUrl',
      );
      navFuture.then((didRefresh) {
        if (didRefresh == true) onRefresh();
      });
    }
  }
}
