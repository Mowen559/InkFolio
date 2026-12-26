import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'action_file_select_helper.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../../presentation/components/hiker_file_editor_dialog.dart';
import '../../../presentation/components/hiker_rich_text.dart';
import '../../../presentation/pages/detail_page.dart';
import '../../../presentation/pages/downloads_page.dart';
import '../../../presentation/pages/favorites_history_page.dart';
import '../../../presentation/pages/image_viewer_page.dart';
import '../../../presentation/pages/search_page.dart';
import '../../../presentation/pages/subpage_page.dart';
import '../../browser/hiker_browser_service.dart';
import '../../database/app_database.dart';
import '../../download/download_service.dart';
import '../../engine/bridge/js_code_sanitizer.dart';
import '../../engine/hiker_ui_actions.dart';
import '../../market/import/rule_click_import_handler.dart';
import '../../util/media_url_kind.dart';
import '../action_script_handler.dart';
import '../hiker_action.dart';
import '../hiker_action_parser.dart';
import '../hiker_media_router.dart';
import 'action_media_nav_executor.dart';
import 'action_params_and_prompt.dart';
import 'action_search_rules_resolver.dart';

/// 页面路由、系统功能与未知详情兜底分发执行器
class ActionPageNavExecutor {
  ActionPageNavExecutor._();

  static Future<void> execute({
    required BuildContext context,
    required HikerNavigation nav,
    required RuleItem item,
    required HikerRule rule,
    required Function(String key, String value) onVarChanged,
    required FutureOr<void> Function() onRefresh,
    void Function(bool refresh)? onBack,
    required Function(String videoUrl, String title) onPlayVideo,
    Function(List<RuleItem> items)? onUpdateItems,
    Function(RuleItem oldItem, RuleItem newItem)? onReplaceSingleItem,
    Function(HikerUiAction action)? onUiAction,
    Future<void> Function(RuleItem item, String path, String targetUrl,
            {String? inlineRule})?
        onForwardSubpage,
    Future<void> Function(RuleItem item, String targetUrl,
            {String? inlineRule})?
        onForwardDetail,
    void Function(String ruleTitle, String? category)? onSwitchRule,
    String? currentUrl,
    String? currentHtml,
    List<RuleItem>? currentItems,
  }) async {
    final handled = await ActionMediaNavExecutor.tryExecute(
      context: context,
      nav: nav,
      item: item,
      rule: rule,
      onPlayVideo: onPlayVideo,
      currentUrl: currentUrl,
      currentItems: currentItems,
    );
    if (handled || !context.mounted) return;

    switch (nav.kind) {
      case HikerNavKind.webview:
      case HikerNavKind.browser:
        HikerBrowserService.instance.openInAppBrowser(
          context,
          url: nav.url,
          title: item.title.isNotEmpty ? item.title : '网页浏览',
          onMediaDetected: (stream) => HikerMediaRouter.openDetected(
            context, stream, title: item.title, rule: rule, detailUrl: nav.url,
            items: currentItems, anchorItem: item, onVideo: (url, title) => onPlayVideo(url, title),
          ),
        );
        break;

      case HikerNavKind.captcha:
        await HikerBrowserService.instance.openCaptchaModal(
          context,
          url: nav.url,
          ruleTitle: rule.title,
          ua: rule.ua,
          onVerified: () => onRefresh(),
        );
        break;

      case HikerNavKind.page:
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
        final path = nav.url
            .replaceFirst(RegExp(r'^hiker:\/\/page\/'), '')
            .split('?')[0]
            .split('#')[0]
            .trim();
        if (onForwardSubpage != null) {
          onForwardSubpage(item, path, nav.url);
          return;
        }
        final popped = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => SubpagePage(
              rule: rule,
              subpagePath: path,
              initialTitle: HikerActionDispatcher.resolvePageTitle(
                item,
                path,
                targetUrl: nav.url,
                rule: rule,
                subpagePath: path,
                defaultLabel: '子页面',
              ),
              targetUrl: nav.url,
              parentItem: item,
              parentHtml: currentHtml,
            ),
          ),
        );
        if (popped == true && context.mounted) {
          onRefresh();
        }
        break;

      case HikerNavKind.back:
        final shouldRefresh = nav.url.contains('refresh=1') || nav.url.contains('true');
        if (onBack != null) {
          onBack(shouldRefresh);
        } else {
          Navigator.maybePop(context, shouldRefresh);
        }
        break;

      case HikerNavKind.search:
        final resolvedSearch = await ActionSearchRulesResolver.resolve(
          nav: nav,
          item: item,
          currentRule: rule,
        );
        if (!context.mounted) break;
        final customRules = resolvedSearch.customRules;
        final labelBase = rule.title.trim();
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => SearchPage(
              rule: resolvedSearch.singleRule ??
                  (customRules != null && customRules.isNotEmpty ? rule : null),
              initialKeyword: nav.keyword,
              customRules: customRules,
              customScopeLabel: customRules != null && customRules.isNotEmpty
                  ? '${labelBase.isNotEmpty ? '$labelBase·' : ''}聚合搜索'
                  : null,
            ),
          ),
        );
        break;

      case HikerNavKind.download:
        await _handleDownload(context, nav, item, rule);
        break;

      case HikerNavKind.fileSelect:
        await _handleFileSelect(
          context: context,
          nav: nav,
          item: item,
          rule: rule,
          onVarChanged: onVarChanged,
          onRefresh: onRefresh,
          onBack: onBack,
          onPlayVideo: onPlayVideo,
          onUpdateItems: onUpdateItems,
          onReplaceSingleItem: onReplaceSingleItem,
          onUiAction: onUiAction,
          onForwardSubpage: onForwardSubpage,
          onForwardDetail: onForwardDetail,
          currentUrl: currentUrl,
          currentHtml: currentHtml,
        );
        break;

      case HikerNavKind.editFile:
      case HikerNavKind.openFile:
        final targetPath = (nav.filePath ?? nav.url).trim();
        if (targetPath.isNotEmpty && context.mounted) {
          final saved = await HikerFileEditorDialog.show(
            context,
            filePath: targetPath,
            ruleTitle: rule.title,
            readOnly: nav.kind == HikerNavKind.openFile,
          );
          if (saved && context.mounted) {
            final cb = nav.callbackJs?.trim() ?? '';
            if (nav.kind == HikerNavKind.editFile && cb.isNotEmpty) {
              await ActionScriptHandler.executeScriptAndDispatch(
                context: context,
                code: JsCodeSanitizer.cleanJsCodePrefix(cb),
                inputVal: targetPath,
                rule: rule,
                item: item,
                currentUrl: currentUrl ?? rule.url,
                currentHtml: currentHtml,
                dispatchClick: HikerActionDispatcher.dispatchClick,
                extractPageParams: HikerActionDispatcher.extractPageParams,
                onVarChanged: onVarChanged,
                onRefresh: onRefresh,
                onBack: onBack,
                onPlayVideo: onPlayVideo,
                onUpdateItems: onUpdateItems,
                onReplaceSingleItem: onReplaceSingleItem,
                onUiAction: onUiAction,
                onForwardSubpage: onForwardSubpage,
                onForwardDetail: onForwardDetail,
              );
            } else {
              onRefresh();
            }
          }
        }
        break;

      case HikerNavKind.collection:
        if (context.mounted) {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const FavoritesHistoryPage()),
          );
        }
        break;

      case HikerNavKind.explore:
        _showHint(context, '请通过首页频道分类或「规则仓库」浏览发现内容');
        break;

      case HikerNavKind.localMedia:
        _showHint(context, '本地媒体与离线缓存请前往「我的 -> 离线缓存/下载管理」查看');
        break;

      case HikerNavKind.jsPlugin:
        _showHint(context, '移动端暂不支持原生 JS 插件管理页，请在规则编辑器中管理脚本');
        break;

      case HikerNavKind.filter:
        final filterVal = (nav.filterValue ?? '').trim();
        final filterKind = (nav.filterKind ?? 'fyclass').trim();
        if (filterKind.isNotEmpty) {
          onVarChanged('${rule.title}@$filterKind', filterVal);
        }
        if (onSwitchRule != null && filterVal.isNotEmpty) {
          onSwitchRule(rule.title, filterVal);
        } else {
          onRefresh();
        }
        break;

      case HikerNavKind.rulePayload:
      case HikerNavKind.ruleToken:
        final rawCmd = nav.token ?? nav.url;
        if (rawCmd.isNotEmpty) {
          await RuleClickImportHandler.promptAndImport(
            context,
            rawCommand: rawCmd,
            onImported: () => onRefresh(),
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
        await _handleUnknownNav(
          context: context,
          nav: nav,
          item: item,
          rule: rule,
          onPlayVideo: onPlayVideo,
          onForwardDetail: onForwardDetail,
          currentItems: currentItems,
        );
        break;
    }
  }

  static Future<void> _handleFileSelect({
    required BuildContext context,
    required HikerNavigation nav,
    required RuleItem item,
    required HikerRule rule,
    required Function(String key, String value) onVarChanged,
    required FutureOr<void> Function() onRefresh,
    void Function(bool refresh)? onBack,
    required Function(String videoUrl, String title) onPlayVideo,
    Function(List<RuleItem> items)? onUpdateItems,
    Function(RuleItem oldItem, RuleItem newItem)? onReplaceSingleItem,
    Function(HikerUiAction action)? onUiAction,
    Future<void> Function(RuleItem item, String path, String targetUrl,
            {String? inlineRule})?
        onForwardSubpage,
    Future<void> Function(RuleItem item, String targetUrl,
            {String? inlineRule})?
        onForwardDetail,
    String? currentUrl,
    String? currentHtml,
  }) async {
    final spec = ActionFileSelectHelper.parseUrl(nav.url.isNotEmpty ? nav.url : (nav.callbackJs ?? ''));
    final normalizedPath = await ActionFileSelectHelper.pickPath(context, spec);
    if (normalizedPath.isEmpty || !context.mounted) return;
    final cleanCode = JsCodeSanitizer.cleanJsCodePrefix(
      spec.callbackJs.isNotEmpty ? spec.callbackJs : (nav.callbackJs ?? ''),
    );
    if (cleanCode.isEmpty) return;
    final wrappedCode = 'var MY_PATH = ${jsonEncode(normalizedPath)};\n$cleanCode';
    await ActionScriptHandler.executeScriptAndDispatch(
      context: context,
      code: wrappedCode,
      inputVal: normalizedPath,
      rule: rule,
      item: item,
      currentUrl: currentUrl ?? rule.url,
      currentHtml: currentHtml,
      dispatchClick: HikerActionDispatcher.dispatchClick,
      extractPageParams: HikerActionDispatcher.extractPageParams,
      onVarChanged: onVarChanged,
      onRefresh: onRefresh,
      onBack: onBack,
      onPlayVideo: onPlayVideo,
      onUpdateItems: onUpdateItems,
      onReplaceSingleItem: onReplaceSingleItem,
      onUiAction: onUiAction,
      onForwardSubpage: onForwardSubpage,
      onForwardDetail: onForwardDetail,
    );
  }

  static Future<void> _handleDownload(
    BuildContext context,
    HikerNavigation nav,
    RuleItem item,
    HikerRule rule,
  ) async {
    final downloadUrl = nav.url.trim();
    if (downloadUrl.isEmpty) return;
    final taskId = '${rule.id}_${downloadUrl.hashCode}';
    final title = HikerRichText.getPlainText(item.title).trim();
    await DownloadService.instance.enqueueTask(
      id: taskId,
      ruleTitle: rule.title,
      seriesTitle: rule.title,
      episodeTitle: title.isNotEmpty ? title : '离线任务',
      videoUrl: downloadUrl,
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已加入下载队列: ${title.isNotEmpty ? title : downloadUrl}'),
          action: SnackBarAction(
            label: '查看',
            onPressed: () {
              if (context.mounted) {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const DownloadsPage()),
                );
              }
            },
          ),
        ),
      );
    }
  }

  /// 收集当前页面里所有图片条目（按页面顺序、按 url 去重），供图片查看器左右滑动连续观看。
  static List<String> collectImageGalleryUrls(
      List<RuleItem>? items, String clickedUrl) {
    final out = <String>[];
    final seen = <String>{};
    bool add(String? raw) {
      final u = (raw ?? '').trim();
      if (u.isEmpty || !isImageUrl(u) || !seen.add(u)) return false;
      out.add(u);
      return true;
    }

    if (items != null) {
      for (final it in items) {
        if (it.colType == ArticleColType.x5WebviewSingle) continue;
        add(it.url);
      }
    }
    add(clickedUrl);
    return out;
  }

  static Future<void> _handleUnknownNav({
    required BuildContext context,
    required HikerNavigation nav,
    required RuleItem item,
    required HikerRule rule,
    required Function(String videoUrl, String title) onPlayVideo,
    Future<void> Function(RuleItem item, String targetUrl,
            {String? inlineRule})?
        onForwardDetail,
    List<RuleItem>? currentItems,
  }) async {
    if (item.colType == ArticleColType.input ||
        item.colType == ArticleColType.blankBlock ||
        item.colType == ArticleColType.line ||
        item.colType == ArticleColType.lineBlank) {
      debugPrint(
          '[HikerAction] 忽略组件型条目的未知导航跳转: ${item.colType} -> ${nav.url}');
      return;
    }

    final cleanNavUrl = nav.url.trim();
    // 图片条目（含 @image=.js: 解密后缀）：直接进内置图片查看器，不要当成 JS/网页/播放源；
    // 同页其它图片一并带入，可左右滑动连续观看（左下角序号/总数，右下角原图→保存）
    if (item.colType != ArticleColType.x5WebviewSingle &&
        isImageUrl(cleanNavUrl)) {
      await ImageViewerPage.open(
        context,
        url: cleanNavUrl,
        gallery: collectImageGalleryUrls(currentItems, cleanNavUrl),
        title: item.title,
      );
      return;
    }
    final looksLikeJs = cleanNavUrl.startsWith('(') ||
        cleanNavUrl.startsWith('js:') ||
        cleanNavUrl.startsWith('.js:') ||
        cleanNavUrl.contains('\n') ||
        RegExp(
          r'^(?:function|async\s+function|var|let|const|return|putMyVar|clearMyVar|refreshPage)\b',
        ).hasMatch(cleanNavUrl);
    final hasDetailRule =
        rule.hasDetailRule || (item.url?.contains('##') ?? false);
    if (ActionParamsAndPrompt.isNoOpEmptyUrl(cleanNavUrl) ||
        (cleanNavUrl.startsWith('hiker://') && !hasDetailRule) ||
        looksLikeJs) {
      debugPrint('[HikerAction] 拦截纯 JS 或非详情页 URL 进入详情页: $cleanNavUrl');
      return;
    }

    final isWebpageCol = item.colType == ArticleColType.x5WebviewSingle;
    final isHttpUrl =
        nav.url.startsWith('http://') || nav.url.startsWith('https://');

    if (isWebpageCol || (isHttpUrl && !hasDetailRule)) {
      HikerBrowserService.instance.openInAppBrowser(
        context,
        url: nav.url,
        title: item.title.isNotEmpty ? item.title : '网页应用',
        onMediaDetected: (stream) => HikerMediaRouter.openDetected(
          context, stream, title: item.title, rule: rule, detailUrl: nav.url,
          items: currentItems, anchorItem: item, onVideo: (url, title) => onPlayVideo(url, title),
        ),
      );
      return;
    }

    String detailTargetUrl = nav.url;
    String? detailInlineRule;
    if (detailTargetUrl.contains('@rule=')) {
      final parts = detailTargetUrl.split('@rule=');
      detailTargetUrl = parts[0].trim();
      detailInlineRule = parts.sublist(1).join('@rule=').trim();
    }

    if (onForwardDetail != null) {
      await onForwardDetail(item, detailTargetUrl, inlineRule: detailInlineRule);
      return;
    }

    if (context.mounted) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => DetailPage(
            rule: rule,
            item: item,
            targetUrl: detailTargetUrl,
            inlineRule: detailInlineRule,
          ),
        ),
      );
    }
  }

  static void _showHint(BuildContext context, String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }
}
