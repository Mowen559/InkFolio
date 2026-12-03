import 'dart:async';
import 'package:flutter/material.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../../presentation/pages/detail_page.dart';
import '../../../presentation/pages/subpage_page.dart';
import '../../browser/hiker_browser_service.dart';
import '../../engine/hiker_ui_actions.dart';
import '../hiker_action_parser.dart';
import 'page_title_resolver.dart';

/// 二级页面内联规则 (@rule=) 转发与嗅探判定辅助器
class ActionRuleNavHelper {
  ActionRuleNavHelper._();

  static bool needsHeadlessSniffing(String url) => HikerBrowserService.needsHeadlessSniffing(url);

  /// 处理二级页面内联规则动作 (@rule=)
  static Future<void> handleRuleNavAction({
    required BuildContext context,
    required HikerRuleNavAction action,
    required RuleItem item,
    required HikerRule rule,
    required Function(String key, String value) onVarChanged,
    required FutureOr<void> Function() onRefresh,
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
    void Function(bool refresh)? onBack,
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

    final hasNoRecordFlag = cleanTargetUrl.contains('#noRecordHistory#') ||
        cleanTargetUrl.contains('#noHistory#') ||
        (item.url ?? '').contains('#noRecordHistory#');
    final hasExplicitDetailPayload = item.extra['isDetail'] == true ||
        item.extra['data'] != null ||
        (item.extra['url'] != null && item.extra['url'].toString().trim().isNotEmpty);
    final looksLikeDetailUrl = cleanTargetUrl.contains('/qkwtv/') ||
        cleanTargetUrl.contains('/vod/') ||
        cleanTargetUrl.contains('/detail') ||
        cleanTargetUrl.contains('hiker://page/detail') ||
        cleanTargetUrl.contains('/show/') ||
        cleanTargetUrl.contains('/bangumi/') ||
        hasExplicitDetailPayload ||
        (inlineRule.trim().isNotEmpty && !hasNoRecordFlag);

    if (isMovieType || looksLikeDetailUrl) {
      if (onForwardDetail != null) {
        await onForwardDetail(item, cleanTargetUrl, inlineRule: inlineRule);
        return;
      }
      if (context.mounted) {
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => DetailPage(
              rule: rule,
              item: item,
              targetUrl: cleanTargetUrl,
              inlineRule: inlineRule,
            ),
          ),
        );
      }
      return;
    }

    final subpagePath = PageTitleResolver.sanitize(item.title) ?? '子页面';
    final resolvedTitle = PageTitleResolver.resolve(
      item: item,
      targetUrl: cleanTargetUrl,
      rule: rule,
      subpagePath: subpagePath,
      fallback: subpagePath,
      defaultLabel: '子页面',
    );
    if (onForwardSubpage != null) {
      await onForwardSubpage(item, subpagePath, cleanTargetUrl,
          inlineRule: inlineRule);
      return;
    }
    if (context.mounted) {
      final navFuture = Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => SubpagePage(
            rule: rule,
            subpagePath: subpagePath,
            initialTitle: resolvedTitle,
            targetUrl: cleanTargetUrl,
            inlineRule: inlineRule,
            parentItem: item,
            parentHtml: currentHtml,
          ),
        ),
      );
      navFuture.then((didRefresh) {
        if (didRefresh == true) onRefresh();
      });
    }
  }
}
