import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../domain/models/col_type.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../presentation/pages/search/search_engine_controller.dart';
import '../engine/hiker_isolate_runner.dart';
import '../kernel/contribution_registry.dart';
import '../kernel/hiker_adapter.dart';
import '../player/danmaku/hiker_danmaku_plugin_resolver.dart';
import '../player/danmaku/hiker_danmaku_search_helper.dart';
import '../player/danmaku_plugin_provider.dart';

/// 中立海阔规则微内核角色调用器：以临时隔离沙箱执行海阔工具规则并清洗为结构化 DSL 数据
class DslHikerProviderInvoker {
  DslHikerProviderInvoker._();

  @visibleForTesting
  static Future<List<RuleItem>> Function({
    required HikerRule rule,
    required String currentUrl,
    required int page,
    required String keyword,
    required String codeToExecute,
    required String myType,
  })? debugExecuteOverride;

  static const Set<ArticleColType> _uiControlTypes = {
    ArticleColType.input,
    ArticleColType.flexButton,
    ArticleColType.scrollButton,
    ArticleColType.text1,
    ArticleColType.line,
    ArticleColType.blankBlock,
  };

  /// 将存量非 DeepApp 海阔规则增量投影注册至 ContributionRegistry
  static void syncHikerRules(List<HikerRule> rules) {
    final legacy = rules.where((r) => !r.isDeepApp).toList();
    HikerAdapter.syncRules(
      ContributionRegistry.instance,
      legacy,
      providerExecutor: invoke,
      // 关键接线：不传 mcpExecutor 时，hiker_rule_* 工具会落进 DeepApp 分支，
      // 导致 resolveAppById('hiker:<id>') 必然为 null → StateError「未找到贡献工具所属小程序」。
      mcpExecutor: invokeMcpTool,
    );
  }

  /// 执行海阔规则投影暴露的语义角色（`icon-provider` / `danmaku-provider`）
  static Future<dynamic> invoke(
    HikerRule rule,
    String role,
    Map<String, dynamic> params,
  ) async {
    if (role == 'icon-provider') {
      return _invokeIconProvider(rule, params);
    }
    if (role == 'danmaku-provider') {
      return _invokeDanmakuProvider(rule, params);
    }
    return null;
  }

  /// 执行 hiker 规则投影出的 `hiker_rule_*` MCP 工具（一次函数、两套执行器分流）
  static Future<Map<String, dynamic>> invokeMcpTool(
    HikerRule rule,
    Map<String, dynamic> args,
  ) async {
    final evalType = '${args['evalType'] ?? 'find'}'.trim().toLowerCase();
    final keyword = '${args['keyword'] ?? args['kw'] ?? args['query'] ?? ''}'.trim();
    final targetUrl = '${args['targetUrl'] ?? args['url'] ?? ''}'.trim();
    final page = int.tryParse('${args['page'] ?? 1}') ?? 1;
    final hasSearchFind = (rule.searchFind ?? '').trim().isNotEmpty;
    final hasDetailFind = (rule.detailFindRule ?? '').trim().isNotEmpty;

    String currentUrl;
    String rawCode;
    String myType;
    switch (evalType) {
      case 'search':
        currentUrl = SearchEngineController.resolveSearchUrl(
          rawSearchUrl: rule.searchUrl ?? '',
          fallbackUrl: rule.url,
          keyword: keyword,
          hasSearchFind: hasSearchFind,
          page: page,
        );
        rawCode = hasSearchFind ? rule.searchFind!.trim() : (rule.findRule ?? '').trim();
        myType = 'search';
        break;
      case 'detail':
        currentUrl = targetUrl.isNotEmpty ? targetUrl : rule.url;
        rawCode = hasDetailFind ? rule.detailFindRule!.trim() : (rule.findRule ?? '').trim();
        myType = 'detail';
        break;
      case 'sniff':
      case 'page':
        currentUrl = targetUrl.isNotEmpty ? targetUrl : rule.url;
        rawCode = '';
        myType = 'page';
        break;
      case 'find':
      default:
        currentUrl = targetUrl.isNotEmpty ? targetUrl : rule.url;
        rawCode = (rule.findRule ?? '').trim();
        myType = 'home';
        break;
    }

    final items = await _executeIsolated(
      rule: rule,
      currentUrl: currentUrl,
      page: page,
      keyword: keyword,
      codeToExecute: rawCode,
      myType: myType,
    );

    const maxInlineItems = 120;
    final projected = <Map<String, dynamic>>[];
    for (final it in items) {
      if (projected.length >= maxInlineItems) break;
      projected.add({
        'title': it.title,
        'url': it.url ?? '',
        'pic_url': it.picUrl ?? '',
        'desc': it.desc ?? '',
        'col_type': it.colType.name,
      });
    }
    return {
      'ok': true,
      'entry': evalType,
      'ruleId': rule.id,
      'ruleTitle': rule.title,
      'currentUrl': currentUrl,
      'itemCount': items.length,
      'items': projected,
      'itemsTruncated': items.length > projected.length,
    };
  }

  static Future<dynamic> _invokeDanmakuProvider(
    HikerRule rule,
    Map<String, dynamic> params,
  ) {
    final action = '${params['action'] ?? 'fetch'}'.trim().toLowerCase();
    Future<DanmakuMatchResult?> loadTarget(String target, String label) =>
        DanmakuPluginProvider.instance.loadDanmakuFromTarget(target, label: label);
    if (action == 'search') {
      return HikerDanmakuSearchHelper.searchShows(
        dmRule: rule,
        keyword: '${params['keyword'] ?? params['query'] ?? params['seriesTitle'] ?? ''}',
      );
    }
    if (action == 'expand') {
      return HikerDanmakuSearchHelper.expandEpisodes(
        dmRule: rule,
        actionUrl: '${params['actionUrl'] ?? params['url'] ?? ''}',
        channelName: '${params['channel'] ?? ''}',
        showTitle: '${params['title'] ?? params['showTitle'] ?? ''}',
      );
    }
    if (action == 'load') {
      return HikerDanmakuSearchHelper.loadEpisode(
        dmRule: rule,
        actionUrl: '${params['actionUrl'] ?? params['url'] ?? ''}',
        channelName: '${params['channel'] ?? ''}',
        matchedTitle: '${params['matchedTitle'] ?? params['title'] ?? ''}',
        loadDanmaku: loadTarget,
      );
    }
    return HikerDanmakuPluginResolver.resolve(
      dmRule: rule,
      videoUrl: '${params['videoUrl'] ?? ''}',
      seriesTitle: '${params['seriesTitle'] ?? params['keyword'] ?? ''}',
      episodeTitle: '${params['episodeTitle'] ?? ''}',
      loadDanmaku: loadTarget,
    );
  }

  static Future<List<Map<String, dynamic>>> _invokeIconProvider(
    HikerRule rule,
    Map<String, dynamic> params,
  ) async {
    final keyword = '${params['keyword'] ?? params['query'] ?? params['kw'] ?? ''}'.trim();
    final page = int.tryParse('${params['page'] ?? 1}') ?? 1;
    final limit = int.tryParse('${params['maxItems'] ?? params['limit'] ?? 60}') ?? 60;
    final src = '${params['source'] ?? params['src'] ?? ''}'.trim();
    final tab = '${params['tab'] ?? ''}'.trim();
    final category = '${params['category'] ?? ''}'.trim();

    final varOverrides = <String, String>{};
    if (src.isNotEmpty) {
      varOverrides['src'] = src;
      varOverrides['tsrc'] = src;
      varOverrides['gsrc'] = src;
    }
    if (tab.isNotEmpty) varOverrides['tab'] = tab;
    if (category.isNotEmpty) {
      varOverrides['gcat'] = category;
      varOverrides['acat'] = category;
    }

    final isSearch = keyword.isNotEmpty;
    final hasSearchFind = (rule.searchFind ?? '').trim().isNotEmpty;
    final currentUrl = isSearch
        ? SearchEngineController.resolveSearchUrl(
            rawSearchUrl: rule.searchUrl ?? '',
            fallbackUrl: rule.url,
            keyword: keyword,
            hasSearchFind: hasSearchFind,
            page: page,
          )
        : rule.url;
    final rawCode = isSearch
        ? (hasSearchFind ? rule.searchFind!.trim() : (rule.findRule ?? '').trim())
        : (rule.findRule ?? '').trim();
    final codeToExecute = _wrapEphemeralVars(rawCode, varOverrides);
    final myType = isSearch ? 'search' : 'home';

    final items = debugExecuteOverride != null
        ? await debugExecuteOverride!(
            rule: rule,
            currentUrl: currentUrl,
            page: page,
            keyword: keyword,
            codeToExecute: codeToExecute,
            myType: myType,
          )
        : await _executeIsolated(
            rule: rule,
            currentUrl: currentUrl,
            page: page,
            keyword: keyword,
            codeToExecute: codeToExecute,
            myType: myType,
          );

    return normalizeIconItems(items, ruleTitle: rule.title, limit: limit);
  }

  static Future<List<RuleItem>> _executeIsolated({
    required HikerRule rule,
    required String currentUrl,
    required int page,
    required String keyword,
    required String codeToExecute,
    required String myType,
  }) async {
    final engine = HikerIsolateRunner(
      rule: rule,
      timeout: const Duration(seconds: 25),
      ephemeralStorage: true,
    );
    try {
      await engine.initSandbox(
        currentUrl: currentUrl,
        page: page,
        keyword: keyword,
        input: keyword,
        myType: myType,
      );
      return codeToExecute.isEmpty ? await engine.executeHome() : await engine.executeCode(codeToExecute);
    } finally {
      engine.dispose();
    }
  }

  static String _wrapEphemeralVars(String rawCode, Map<String, String> vars) {
    if (vars.isEmpty || rawCode.isEmpty) return rawCode;
    final body = rawCode.startsWith('js:') ? rawCode.substring(3) : rawCode;
    final assigns = vars.entries
        .map((e) => 'try{if(typeof putMyVar==="function")putMyVar(${jsonEncode(e.key)},${jsonEncode(e.value)});}catch(_){}')
        .join('\n');
    return 'js:\n$assigns\n$body';
  }

  /// 判断是否为真实图片资源地址
  static bool isImageUrl(String? raw) {
    final s = (raw ?? '').trim().toLowerCase();
    if (s.isEmpty) return false;
    return s.startsWith('http://') ||
        s.startsWith('https://') ||
        s.startsWith('hiker://images/') ||
        s.startsWith('data:image/');
  }

  /// 过滤海阔 UI 按钮/输入框等控件项，清洗并归一化为 DSL 消费方标准图标结构
  static List<Map<String, dynamic>> normalizeIconItems(
    List<RuleItem> items, {
    required String ruleTitle,
    int? limit,
  }) {
    final maxCount = (limit != null && limit > 0) ? limit : 60;
    final out = <Map<String, dynamic>>[];
    final seen = <String>{};
    for (final it in items) {
      if (_uiControlTypes.contains(it.colType)) continue;
      final pic = (it.picUrl ?? '').trim();
      if (!isImageUrl(pic)) continue;
      final title = it.title.trim();
      if (title.isEmpty) continue;
      final desc = (it.desc ?? '').trim();
      final parts = desc.split('·').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
      final sourceName = parts.isNotEmpty ? parts.first : '';
      final pkg = parts.length >= 2 ? parts.sublist(1).join(' · ') : '';
      final id = pkg.isNotEmpty ? '$sourceName:$pkg' : pic;
      if (!seen.add(id)) continue;

      out.add({
        'id': pkg.isNotEmpty ? pkg : pic,
        'title': title,
        'subtitle': desc,
        'desc': desc,
        'pkg': pkg,
        'packageName': pkg,
        'source': sourceName,
        'cover': pic,
        'img': pic,
        'icon': pic,
        'iconUrl': pic,
        'url': pic,
        'rawActionUrl': (it.url ?? '').trim(),
        'badge': sourceName.isNotEmpty ? sourceName : ruleTitle,
      });
      if (out.length >= maxCount) break;
    }
    return out;
  }
}
