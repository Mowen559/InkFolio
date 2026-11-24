import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../../../core/engine/hiker_isolate_runner.dart';
import '../../../core/engine/hiker_ui_actions.dart';
import '../../../core/router/hiker_action.dart';
import '../../../core/util/hiker_url_resolver.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/page_frame.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../components/filter_bar.dart';

/// 首页规则执行状态、多维分类与流式分页管理器
///
/// 专职负责规则首页执行 (SWR 缓存、沙箱调度)、触底自动分页与自建分页按钮追加。
class HomeRuleStateManager {
  final BuildContext Function() contextProvider;
  final HikerRule? Function() currentRuleProvider;
  final List<PageFrame> pageStack;
  final void Function(VoidCallback fn) setState;
  final void Function(HikerRule rule, List<RuleItem> items, String? captchaUrl) onCaptchaDetected;
  final void Function(String streamUrl, String title) onPlayMedia;

  int currentPage = 1;
  bool hasMore = true;
  bool isLoading = true;
  bool isRefreshing = false;
  bool isLoadingMore = false;
  String? errorMessage;
  String selectedFilterValue = '';
  Map<String, String> selectedFilterMap = {};

  bool isExecutingRule = false;
  int executionEpoch = 0;
  bool isAutoPaging = false;
  String? activeExecutingRuleId;
  String? activeExecutingCate;
  DateTime? lastExecutionTime;

  HikerIsolateRunner? jsEngine;

  HomeRuleStateManager({
    required this.contextProvider,
    required this.currentRuleProvider,
    required this.pageStack,
    required this.setState,
    required this.onCaptchaDetected,
    required this.onPlayMedia,
  });

  BuildContext get context => contextProvider();
  HikerRule? get currentRule => currentRuleProvider();

  void dispose() {
    final rule = currentRule;
    if (rule != null) {
      _purgeTransientSearchState(rule.title);
    }
    jsEngine?.dispose();
  }

  /// 消除瞬态搜索关键词残留，确保进入首页或切换规则时不自动触发旧搜索
  Future<void> _purgeTransientSearchState(String ruleTitle) async {
    const transientKeys = ['s', 'refs', 'sou', 'searchTerms', 'keyword', 'word'];
    for (final k in transientKeys) {
      await AppDatabase.instance.clearVar('$ruleTitle@$k');
      await AppDatabase.instance.clearVar(k);
    }
  }

  /// 判断当前规则是否具备外壳自动分页能力
  bool get currentRuleSupportsPaging {
    final rule = currentRule;
    if (rule == null) return false;
    return rule.url.contains('fypage') || (rule.classUrl ?? '').contains('fypage');
  }

  /// 动态提取多维度分类
  List<FilterDimension> get currentRuleFilterDimensions {
    final rule = currentRule;
    if (rule == null) return [];
    final rawNames = rule.className?.trim() ?? '';
    final rawUrls = rule.classUrl?.trim() ?? '';
    if (rawNames.isEmpty || rawUrls.isEmpty) return [];
    if (rawNames.contains('@@') || rawUrls.contains('@@')) {
      return FilterDimension.parseHikerDimensions(rawNames, rawUrls);
    }
    return _parseLegacyFilterDimensions(rule, rawNames, rawUrls);
  }

  List<FilterDimension> _parseLegacyFilterDimensions(HikerRule rule, String rawNames, String rawUrls) {
    if (rule.sourceJson != null && rule.sourceJson!.isNotEmpty) {
      try {
        final rawMap = jsonDecode(rule.sourceJson!) as Map<String, dynamic>;
        final areaName = rawMap['area_name']?.toString().trim();
        final areaUrl = rawMap['area_url']?.toString().trim();
        final yearName = rawMap['year_name']?.toString().trim();
        final yearUrl = rawMap['year_url']?.toString().trim();
        final sortName = rawMap['sort_name']?.toString().trim();
        final sortUrl = rawMap['sort_url']?.toString().trim();

        final hasArea = areaName != null && areaName.isNotEmpty && areaUrl != null && areaUrl.isNotEmpty;
        final hasYear = yearName != null && yearName.isNotEmpty && yearUrl != null && yearUrl.isNotEmpty;
        final hasSort = sortName != null && sortName.isNotEmpty && sortUrl != null && sortUrl.isNotEmpty;

        if (hasArea || hasYear || hasSort) {
          final nParts = [rawNames];
          final uParts = [rawUrls];
          if (hasArea) {
            nParts.add(areaName);
            uParts.add(areaUrl);
          }
          if (hasYear) {
            nParts.add(yearName);
            uParts.add(yearUrl);
          }
          if (hasSort) {
            nParts.add(sortName);
            uParts.add(sortUrl);
          }
          return FilterDimension.parseHikerDimensions(nParts.join('@@'), uParts.join('@@'));
        }
      } catch (_) {}
    }
    return [];
  }

  /// 动态提取单维度分类
  List<FilterOption> get currentRuleFilterOptions {
    final rule = currentRule;
    if (rule == null) return [];
    final rawNames = rule.className?.trim() ?? '';
    final rawUrls = rule.classUrl?.trim() ?? '';
    if (rawNames.isEmpty || rawUrls.isEmpty) return [];

    final names = rawNames.split('&');
    final urls = rawUrls.split('&');
    final count = names.length < urls.length ? names.length : urls.length;
    if (count == 0) return [];

    return List.generate(count, (i) => FilterOption(label: names[i].trim(), value: urls[i].trim()));
  }

  /// 初始化分类选择状态
  void initCategorySelection() {
    final dims = currentRuleFilterDimensions;
    if (dims.isNotEmpty) {
      selectedFilterMap = {};
      for (final dim in dims) {
        if (dim.options.isNotEmpty) {
          selectedFilterMap[dim.key] = dim.options.first.value;
        }
      }
      selectedFilterValue = dims.map((d) => selectedFilterMap[d.key] ?? '').join('*');
    } else {
      final opts = currentRuleFilterOptions;
      selectedFilterValue = opts.isNotEmpty ? opts.first.value : '';
      selectedFilterMap.clear();
    }
  }

  /// 规则首页执行与加载 (构建或重置栈底首页栈帧)
  Future<void> executeCurrentRule({
    String? filter,
    bool forceRefresh = false,
  }) async {
    final targetRule = currentRule;
    if (targetRule == null) return;

    final activeCate = filter ?? selectedFilterValue;
    final now = DateTime.now();

    // 1. 防抖节流保护 (<300ms)
    if (lastExecutionTime != null && now.difference(lastExecutionTime!).inMilliseconds < 300) {
      if (activeExecutingRuleId == targetRule.id && activeExecutingCate == activeCate) {
        return;
      }
    }

    // 2. 在途请求保护
    if (isExecutingRule && !forceRefresh && activeExecutingRuleId == targetRule.id && activeExecutingCate == activeCate) {
      return;
    }

    lastExecutionTime = now;
    activeExecutingRuleId = targetRule.id;
    activeExecutingCate = activeCate;
    final int myEpoch = ++executionEpoch;
    isExecutingRule = true;

    // 前置清除瞬态搜索状态，确保重进首页或刷新时绝不残留旧搜索关键词
    await _purgeTransientSearchState(targetRule.title);

    final cacheKey = '${targetRule.id}_$activeCate';
    final ruleFingerprint = targetRule.computeFingerprint();

    // 3. SWR 零秒首帧直出 (附带指纹比对)
    bool hasRenderedFromCache = false;
    if (!forceRefresh) {
      hasRenderedFromCache = await _tryRenderFromCache(
        cacheKey,
        myEpoch,
        activeCate,
        expectedFingerprint: ruleFingerprint,
      );
    }
    if (myEpoch != executionEpoch) return;

    final hasExistingContent = pageStack.isNotEmpty && pageStack.first.items.isNotEmpty;
    if (!hasRenderedFromCache) {
      setState(() {
        if (hasExistingContent) {
          isRefreshing = true;
        } else {
          isLoading = true;
        }
        errorMessage = null;
      });
    }

    jsEngine?.dispose();
    final engine = HikerIsolateRunner(rule: targetRule);
    jsEngine = engine;

    _wireEngineLifecycle(engine, targetRule, activeCate, myEpoch);

    try {
      final effectiveCate = _computeEffectiveCategory(targetRule, activeCate);
      final targetUrl = HikerUrlResolver.resolveHikerUrl(
        targetRule.url,
        page: 1,
        category: effectiveCate,
      );

      await engine.initSandbox(
        currentUrl: targetUrl,
        page: 1,
        input: targetUrl,
        myCate: effectiveCate,
      );

      if (myEpoch != executionEpoch) return;

      final items = await engine.executeHome();
      if (myEpoch != executionEpoch) return;

      if (items.isEmpty) {
        await _handleEmptyItemsFallback(targetRule, cacheKey, engine.detectedCaptchaUrl, hasExistingContent);
        return;
      }

      setState(() {
        currentPage = 1;
        hasMore = true;
        setOrUpdateHomeFrame(items, activeCate);
        isLoading = false;
        isRefreshing = false;
      });

      _saveValidCache(targetRule, cacheKey, items);
      onCaptchaDetected(targetRule, items, engine.detectedCaptchaUrl);
    } catch (e) {
      onCaptchaDetected(targetRule, const [], engine.detectedCaptchaUrl);
      if (!hasRenderedFromCache && myEpoch == executionEpoch) {
        setState(() {
          errorMessage = e.toString();
          isLoading = false;
          isRefreshing = false;
        });
      }
    } finally {
      isExecutingRule = false;
      activeExecutingRuleId = null;
      activeExecutingCate = null;
      if (myEpoch != executionEpoch) {
        engine.dispose();
      }
    }
  }

  void _wireEngineLifecycle(HikerIsolateRunner engine, HikerRule targetRule, String activeCate, int myEpoch) {
    engine.onInitialResult = (initialItems) {
      if (myEpoch == executionEpoch) {
        setState(() {
          currentPage = 1;
          hasMore = true;
          setOrUpdateHomeFrame(initialItems, activeCate);
          isLoading = false;
          isRefreshing = false;
        });
      }
    };
    engine.onUiAction = (action) {
      if (myEpoch == executionEpoch && pageStack.isNotEmpty) {
        final currentItems = pageStack.last.items;
        final updatedItems = HikerUiActions.applyActions(currentItems, [action]);
        setState(() {
          pageStack[pageStack.length - 1] = pageStack.last.copyWith(items: updatedItems);
          isLoading = false;
          isRefreshing = false;
        });
      }
    };
    engine.onRefresh = () {
      if (myEpoch != executionEpoch) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!isExecutingRule && myEpoch == executionEpoch) {
          executeCurrentRule(filter: selectedFilterValue, forceRefresh: true);
        }
      });
    };
  }

  Future<bool> _tryRenderFromCache(
    String cacheKey,
    int myEpoch,
    String activeCate, {
    String? expectedFingerprint,
  }) async {
    final cachedRecord = await AppDatabase.instance.getRuleCache(
      cacheKey,
      expectedFingerprint: expectedFingerprint,
    );
    if (myEpoch != executionEpoch) return false;
    if (cachedRecord != null && cachedRecord['items_json'] != null) {
      try {
        final rawList = jsonDecode(cachedRecord['items_json'] as String) as List;
        final cachedItems = rawList.map((e) => RuleItem.fromJson(Map<String, dynamic>.from(e))).toList();
        final hasTransient = cachedItems.any((it) =>
            it.title.contains('秒后继续') ||
            it.url == 'toast://请认真阅读以上内容' ||
            it.title.contains('规则执行异常') ||
            it.title == '暂无内容' ||
            it.title.contains('Python 爬虫执行失败') ||
            it.title.contains('运行异常'));
        final duplicateInputs = cachedItems.where((it) => it.colType == ArticleColType.input).length > 1;
        // 隔离搜索态缓存：若快照包含动态搜索中状态、搜索分页或搜索结果特征，禁止直出为首页
        final isSearchSnapshot = cachedItems.any((it) =>
            (it.title.contains('加载第') && it.title.contains('页中，进度：')) ||
            (it.url ?? '').contains('ypj-page') ||
            it.title.contains('搜索历史') ||
            it.title.contains('条相关影片') ||
            it.title.contains('相关结果'));
        if (hasTransient || duplicateInputs || isSearchSnapshot) {
          await AppDatabase.instance.clearRuleCache(cacheKey);
        } else if (cachedItems.isNotEmpty) {
          setState(() {
            currentPage = 1;
            hasMore = true;
            setOrUpdateHomeFrame(cachedItems, activeCate);
            isLoading = false;
            errorMessage = null;
          });
          return true;
        }
      } catch (_) {}
    }
    return false;
  }

  String _computeEffectiveCategory(HikerRule targetRule, String activeCate) {
    String defaultCate = '';
    if (targetRule.classUrl != null && targetRule.classUrl!.isNotEmpty) {
      final parts = targetRule.classUrl!.split('@@')[0].split('&');
      if (parts.isNotEmpty) {
        defaultCate = parts[0].trim();
      }
    }
    return activeCate.isNotEmpty ? activeCate : defaultCate;
  }

  Future<void> _handleEmptyItemsFallback(
    HikerRule targetRule,
    String cacheKey,
    String? captchaUrl,
    bool hasExistingContent,
  ) async {
    onCaptchaDetected(targetRule, const [], captchaUrl);
    final cachedRecord = await AppDatabase.instance.getRuleCache(cacheKey);
    if (cachedRecord != null && cachedRecord['items_json'] != null) {
      try {
        final rawList = jsonDecode(cachedRecord['items_json'] as String) as List;
        final cachedItems = rawList.map((e) => RuleItem.fromJson(Map<String, dynamic>.from(e))).toList();
        if (cachedItems.isNotEmpty) {
          setState(() {
            currentPage = 1;
            hasMore = true;
            setOrUpdateHomeFrame(cachedItems, selectedFilterValue);
            isLoading = false;
            isRefreshing = false;
          });
          return;
        }
      } catch (_) {}
    }
    setState(() {
      if (!hasExistingContent ||
          (pageStack.isNotEmpty && pageStack.first.rule.id != targetRule.id)) {
        setOrUpdateHomeFrame(const [], selectedFilterValue);
      }
      isLoading = false;
      isRefreshing = false;
    });
  }

  void _saveValidCache(HikerRule targetRule, String cacheKey, List<RuleItem> items) async {
    final currentSnapshot = pageStack.isNotEmpty ? pageStack.first.items : items;
    final isTransient = currentSnapshot.any((it) =>
        it.title.contains('秒后继续') ||
        it.url == 'toast://请认真阅读以上内容' ||
        it.title == '暂无内容' ||
        it.title.contains('规则执行异常') ||
        it.title.contains('Python 爬虫执行失败') ||
        it.title.contains('运行异常'));
    if (currentSnapshot.isNotEmpty && !isTransient) {
      final itemsJson = jsonEncode(currentSnapshot.map((e) => e.toJson()).toList());
      try {
        await AppDatabase.instance.saveRuleCache(
          cacheKey,
          targetRule.title,
          itemsJson,
          fingerprint: targetRule.computeFingerprint(),
        );
      } catch (e) {
        debugPrint('[HomeRuleStateManager] 写入 L1 缓存降级: $e');
      }
    }
  }

  /// 设置或就地刷新栈底首页栈帧
  void setOrUpdateHomeFrame(List<RuleItem> items, String activeCate) {
    final rule = currentRule;
    if (rule == null) return;
    final homeFrame = PageFrame(
      sessionId: 'home_${rule.id}',
      rule: rule,
      entry: 'home',
      targetUrl: rule.url,
      pageTitle: rule.title,
      items: items,
      selectedCategory: activeCate,
      pageParams: jsEngine?.rule.id == rule.id ? jsEngine?.pageParams : null,
    );

    if (pageStack.isEmpty) {
      pageStack.add(homeFrame);
    } else {
      pageStack[0] = homeFrame;
    }
  }

  /// 海阔规范分页加载更多 (滚动触底触发)
  Future<void> loadMore() async {
    if (isLoadingMore || !hasMore || !currentRuleSupportsPaging || currentRule == null || pageStack.isEmpty) return;

    final targetFrame = pageStack.first;
    final nextPage = currentPage + 1;
    setState(() => isLoadingMore = true);

    try {
      final activeCate = selectedFilterValue;
      final targetUrl = HikerUrlResolver.resolveHikerUrl(
        currentRule!.url,
        page: nextPage,
        category: activeCate,
      );

      final nextItems = await HikerIsolateRunner.execute(
        rule: currentRule!,
        currentUrl: targetUrl,
        page: nextPage,
        input: targetUrl,
        myCate: activeCate,
        initialPageParams: targetFrame.pageParams,
      );

      if (nextItems.isEmpty) {
        setState(() => hasMore = false);
        return;
      }

      final filteredNextItems = nextItems.where((it) {
        return it.colType != ArticleColType.scrollButton &&
            it.colType != ArticleColType.flexButton &&
            it.colType != ArticleColType.input &&
            it.colType != ArticleColType.x5WebviewSingle;
      }).toList();

      final existingKeys = targetFrame.items.map((e) => '${e.title}_${e.url ?? ""}').toSet();
      final deduplicated = filteredNextItems.where((it) => !existingKeys.contains('${it.title}_${it.url ?? ""}')).toList();

      final hasSubstantive = deduplicated.any((it) =>
          it.colType != ArticleColType.line &&
          it.colType != ArticleColType.lineBlank &&
          it.colType != ArticleColType.blankBlock &&
          it.colType != ArticleColType.bigBlankBlock);

      if (deduplicated.isEmpty || !hasSubstantive) {
        setState(() => hasMore = false);
        return;
      }

      setState(() {
        currentPage = nextPage;
        final combined = List<RuleItem>.from(targetFrame.items)..addAll(deduplicated);
        pageStack[0] = targetFrame.copyWith(items: combined);
      });
    } catch (e) {
      debugPrint('[HomeRuleStateManager] loadMore error: $e');
    } finally {
      setState(() => isLoadingMore = false);
    }
  }

  /// 从展示条目末尾智能识别分页按钮
  RuleItem? findNextPageItem(List<RuleItem> items) {
    if (items.isEmpty) return null;
    final searchWindow = items.length > 8 ? items.sublist(items.length - 8) : items;
    for (final it in searchWindow.reversed) {
      final title = it.title.trim();
      final isPageButton = it.colType == ArticleColType.scrollButton ||
          it.colType == ArticleColType.flexButton ||
          it.colType == ArticleColType.text1 ||
          it.colType == ArticleColType.text2;
      if (isPageButton && (title.contains('下一页') || title.toLowerCase().contains('next page'))) {
        final url = (it.url ?? '').trim();
        if (url.isNotEmpty && url != 'hiker://empty') {
          return it;
        }
      }
    }
    return null;
  }

  /// 触底自动触发规则自建的“下一页”分页按钮
  Future<void> triggerAutoNextPage(RuleItem nextPageItem) async {
    if (isAutoPaging || isLoadingMore || isExecutingRule || pageStack.isEmpty) return;
    isAutoPaging = true;
    setState(() => isLoadingMore = true);

    try {
      final targetFrame = pageStack.last;
      final currentTargetUrl = targetFrame.targetUrl;

      await HikerActionDispatcher.dispatchClick(
        context: context,
        item: nextPageItem,
        rule: currentRule!,
        onVarChanged: (k, v) => AppDatabase.instance.putVar(k, v),
        onRefresh: () {},
        onPlayVideo: onPlayMedia,
        currentUrl: currentTargetUrl,
      );

      final nextEngine = HikerIsolateRunner(rule: currentRule!);
      List<RuleItem> nextItems = [];
      try {
        await nextEngine.initSandbox(
          currentUrl: currentTargetUrl,
          page: 1,
          input: currentTargetUrl,
          myCate: targetFrame.selectedCategory ?? selectedFilterValue,
          initialPageParams: targetFrame.pageParams,
        );
        if (targetFrame.entry == 'home') {
          nextItems = await nextEngine.executeHome();
        } else if (targetFrame.entry == 'subpage' && targetFrame.subpagePath != null) {
          final code = await nextEngine.getSubPageRule(targetFrame.subpagePath!);
          if (code != null && code.isNotEmpty) {
            nextItems = await nextEngine.executeCode(code);
          }
        }
      } finally {
        nextEngine.dispose();
      }

      if (nextItems.isNotEmpty && pageStack.isNotEmpty && pageStack.last.sessionId == targetFrame.sessionId) {
        final newBodyItems = nextItems.where((it) {
          return !(it.colType == ArticleColType.scrollButton && !it.title.contains('页')) &&
              it.colType != ArticleColType.input;
        }).toList();

        final existingList = List<RuleItem>.from(targetFrame.items);
        existingList.removeWhere((it) {
          return (it.colType == ArticleColType.scrollButton ||
                  it.colType == ArticleColType.flexButton ||
                  it.colType == ArticleColType.text1 ||
                  it.colType == ArticleColType.text2) &&
              (it.title.contains('下一页') || it.title.contains('上一页'));
        });

        final existingKeys = existingList
            .where((e) => e.colType.name.startsWith('movie') || e.colType.name.startsWith('card') || e.colType.name.startsWith('pic'))
            .map((e) => '${e.title}_${e.url ?? ""}')
            .toSet();

        final deduplicatedNew = newBodyItems.where((it) {
          if (it.colType.name.startsWith('movie') || it.colType.name.startsWith('card') || it.colType.name.startsWith('pic')) {
            return !existingKeys.contains('${it.title}_${it.url ?? ""}');
          }
          return true;
        }).toList();

        final itemsToAdd = deduplicatedNew.isNotEmpty ? deduplicatedNew : newBodyItems;
        final combined = existingList..addAll(itemsToAdd);

        setState(() {
          final lastIdx = pageStack.length - 1;
          pageStack[lastIdx] = targetFrame.copyWith(items: combined);
        });
      }
    } catch (e) {
      debugPrint('[HomeRuleStateManager] triggerAutoNextPage error: $e');
    } finally {
      setState(() => isLoadingMore = false);
      Future.delayed(const Duration(milliseconds: 1000), () {
        isAutoPaging = false;
      });
    }
  }
}
