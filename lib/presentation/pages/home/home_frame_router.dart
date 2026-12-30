import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/dsl/dsl_hiker_interop_helper.dart';
import '../../../core/engine/hiker_isolate_runner.dart';
import '../../../core/engine/hiker_ui_actions.dart';
import '../../../core/engine/js_engine.dart';
import '../../../core/navigation/safe_navigator.dart';
import '../../../core/router/hiker_action.dart';
import '../../../domain/models/page_frame.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../search_page.dart';

/// 首页多级视口栈帧路由与就地转发控制器
///
/// 专职负责子页面、二级详情与规则内搜索在主视口 PageStack 内的原地推入与刷新。
class HomeFrameRouter {
  final BuildContext Function() contextProvider;
  final HikerRule? Function() currentRuleProvider;
  final List<PageFrame> pageStack;
  final ScrollController scrollController;
  final void Function(VoidCallback fn) setState;
  final VoidCallback onRefreshCurrentFrame;
  final VoidCallback onPopFrame;
  final void Function(String streamUrl, String title) onPlayMedia;
  final void Function(int navIndex) onNavigateTo;

  HomeFrameRouter({
    required this.contextProvider,
    required this.currentRuleProvider,
    required this.pageStack,
    required this.scrollController,
    required this.setState,
    required this.onRefreshCurrentFrame,
    required this.onPopFrame,
    required this.onPlayMedia,
    required this.onNavigateTo,
  });

  BuildContext get context => contextProvider();
  HikerRule? get currentRule => currentRuleProvider();

  void _recordScrollOffset() {
    if (pageStack.isNotEmpty && scrollController.hasClients) {
      pageStack[pageStack.length - 1] = pageStack.last.copyWith(
        scrollOffset: scrollController.offset,
      );
    }
  }

  /// 转发至子页面 (hiker://page/{path})
  Future<void> forwardToSubpage(RuleItem item, String path, String targetUrl, {String? inlineRule}) async {
    final rule = currentRule;
    if (rule == null) return;
    final (effectiveUrl, effectiveInline) = _extractEffectiveUrlAndRule(targetUrl, inlineRule);
    await SafeNavigator.runWithNavLock<void>('frame_sub:${rule.id}:$path:$effectiveUrl', () async {
      final top = pageStack.isNotEmpty ? pageStack.last : null;
      if (top != null && top.entry == 'subpage' && top.rule.id == rule.id && top.subpagePath == path && top.targetUrl == effectiveUrl) {
        await refreshSubpageFrame(top);
        return;
      }
      _recordScrollOffset();
      final pageParams = HikerActionDispatcher.extractPageParams(item, effectiveUrl, top?.pageParams);
      final pageTitle = HikerActionDispatcher.resolvePageTitle(item, path, targetUrl: effectiveUrl, rule: rule, subpagePath: path, defaultLabel: '子页面');
      final targetRes = await DslHikerInteropHelper.resolveSubpageTarget(context, fallbackRule: rule, subpageUrl: effectiveUrl, cleanPath: path, fallbackTitle: pageTitle);
      if (targetRes.forwardedToDeepApp || !context.mounted) return;
      final subpageFrame = PageFrame(
        sessionId: 'subpage_${DateTime.now().millisecondsSinceEpoch}',
        rule: targetRes.effectiveRule, entry: 'subpage', targetUrl: effectiveUrl, inlineRule: effectiveInline,
        pageTitle: pageTitle, subpagePath: path, parentItem: item, pageParams: pageParams, items: const [], isLoading: true,
      );
      setState(() => pageStack.add(subpageFrame));
      final sandboxUrl = HikerActionDispatcher.resolveSubpageExecutionUrl(effectiveUrl, item);
      await _runFrameEngine(
        targetFrame: subpageFrame, targetUrl: sandboxUrl, pageParams: pageParams,
        codeResolver: (engine) => _resolveSubpageCode(engine, targetRes.effectiveRule, path, effectiveInline),
        onEmptyCodeFallback: () => throw Exception('子页面 [$path] 未配置执行脚本'),
      );
    });
  }

  /// 转发至影视二级详情选集页 (Detail In-Viewport)
  Future<void> forwardToDetail(RuleItem item, String targetUrl, {String? inlineRule}) async {
    final rule = currentRule;
    if (rule == null) return;
    final (effectiveUrl, effectiveInline) = _extractEffectiveUrlAndRule(targetUrl, inlineRule);
    await SafeNavigator.runWithNavLock<void>('frame_detail:${rule.id}:$effectiveUrl', () async {
      final top = pageStack.isNotEmpty ? pageStack.last : null;
      if (top != null && top.entry == 'detail' && top.rule.id == rule.id && top.targetUrl == effectiveUrl) {
        await refreshDetailFrame(top);
        return;
      }
      _recordScrollOffset();
      final pageParams = HikerActionDispatcher.extractPageParams(item, effectiveUrl, top?.pageParams);
      final detailFrame = PageFrame(
        sessionId: 'detail_${DateTime.now().millisecondsSinceEpoch}',
        rule: rule, entry: 'detail', targetUrl: effectiveUrl, inlineRule: effectiveInline,
        pageTitle: HikerActionDispatcher.resolvePageTitle(item, effectiveUrl, targetUrl: effectiveUrl, rule: rule, defaultLabel: '详情页'),
        parentItem: item, pageParams: pageParams, items: const [], isLoading: true,
      );
      setState(() => pageStack.add(detailFrame));
      await _runFrameEngine(
        targetFrame: detailFrame, targetUrl: effectiveUrl, pageParams: pageParams,
        codeResolver: (engine) => _resolveDetailCode(engine, rule, effectiveUrl, effectiveInline),
        onEmptyCodeFallback: () { onPopFrame(); onPlayMedia(effectiveUrl, item.title); },
      );
    });
  }

  /// 原地刷新子页面栈帧
  Future<void> refreshSubpageFrame(PageFrame frame) async {
    final rule = currentRule;
    if (rule == null || frame.subpagePath == null) return;

    final pageParams = frame.pageParams ??
        HikerActionDispatcher.extractPageParams(frame.parentItem, frame.targetUrl);
    final sandboxUrl =
        HikerActionDispatcher.resolveSubpageExecutionUrl(frame.targetUrl, frame.parentItem);

    await _runFrameEngine(
      targetFrame: frame,
      targetUrl: sandboxUrl,
      pageParams: pageParams,
      codeResolver: (engine) => _resolveSubpageCode(engine, frame.rule, frame.subpagePath!, frame.inlineRule),
      onEmptyCodeFallback: () => throw Exception('子页面 [${frame.subpagePath}] 未配置执行脚本'),
    );
  }

  /// 原地刷新影视详情选集栈帧
  Future<void> refreshDetailFrame(PageFrame frame) async {
    final rule = currentRule;
    if (rule == null) return;

    final pageParams = frame.pageParams ??
        HikerActionDispatcher.extractPageParams(frame.parentItem, frame.targetUrl);
    final sandboxUrl =
        HikerActionDispatcher.resolveSubpageExecutionUrl(frame.targetUrl, frame.parentItem);

    await _runFrameEngine(
      targetFrame: frame,
      targetUrl: sandboxUrl,
      pageParams: pageParams,
      codeResolver: (engine) => _resolveDetailCode(engine, rule, frame.targetUrl, frame.inlineRule),
      onEmptyCodeFallback: () {
        onPopFrame();
        onPlayMedia(frame.targetUrl, frame.pageTitle);
      },
    );
  }

  /// 原地刷新规则内搜索结果栈帧
  Future<void> refreshSearchFrame(PageFrame frame) async {
    final rule = currentRule;
    if (rule == null) return;
    final kw = frame.searchKeyword ?? '';
    if (kw.isEmpty) return;

    await _runFrameEngine(
      targetFrame: frame,
      targetUrl: frame.targetUrl,
      pageParams: frame.pageParams,
      codeResolver: (engine) => _resolveSearchCode(engine, rule, frame.targetUrl),
      onEmptyCodeFallback: () => throw Exception('搜索未配置执行脚本'),
    );
  }

  /// 转发至规则内搜索
  Future<void> forwardToSearch(String keyword) async {
    final kw = keyword.trim();
    final rule = currentRule;
    if (rule == null) return;
    if (kw.isEmpty) {
      onNavigateTo(1);
      return;
    }

    final hasRuleSearch = (rule.searchFind ?? '').trim().isNotEmpty ||
        (rule.searchUrl ?? '').trim().isNotEmpty;
    if (!hasRuleSearch) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => SearchPage(rule: rule, initialKeyword: kw),
        ),
      );
      return;
    }

    _recordScrollOffset();
    final searchFrame = PageFrame(
      sessionId: 'search_${DateTime.now().millisecondsSinceEpoch}',
      rule: rule,
      entry: 'search',
      targetUrl: rule.searchUrl ?? '',
      pageTitle: '搜索: $kw',
      searchKeyword: kw,
      items: const [],
      isLoading: true,
    );

    setState(() {
      pageStack.add(searchFrame);
    });

    final engine = HikerIsolateRunner(rule: rule);
    try {
      String searchUrl = (rule.searchUrl ?? '').trim();
      if (searchUrl.contains('**')) {
        searchUrl = searchUrl.replaceAll('**', Uri.encodeComponent(kw));
      }
      if (searchUrl.contains('fypage')) {
        searchUrl = searchUrl.replaceAll('fypage', '1');
      }
      if (searchUrl.isEmpty) {
        searchUrl = rule.url;
      }
      await engine.initSandbox(
        currentUrl: searchUrl,
        page: 1,
        input: kw,
        keyword: kw,
        myType: 'search',
      );

      final searchFind = await _resolveSearchCode(engine, rule, searchUrl);
      final resultItems = searchFind.isNotEmpty ? await engine.executeCode(searchFind) : <RuleItem>[];
      _updateFrameSuccess(searchFrame.sessionId, resultItems, engine.pageParams);
    } catch (e) {
      _updateFrameError(searchFrame.sessionId, e.toString());
    } finally {
      engine.dispose();
    }
  }

  // --- 辅助执行与代码解析方法 ---

  Future<void> _runFrameEngine({
    required PageFrame targetFrame,
    required String targetUrl,
    required Map<String, dynamic>? pageParams,
    required Future<String> Function(HikerIsolateRunner engine) codeResolver,
    required VoidCallback onEmptyCodeFallback,
  }) async {
    if (pageStack.isNotEmpty && pageStack.last.sessionId == targetFrame.sessionId) {
      setState(() {
        pageStack[pageStack.length - 1] = pageStack.last.copyWith(
          isLoading: true,
          clearError: true,
        );
      });
    }

    final engine = HikerIsolateRunner(rule: targetFrame.rule);
    _wireEngineCallbacks(engine, targetFrame.sessionId);

    try {
      await engine.initSandbox(
        currentUrl: targetUrl,
        page: 1,
        input: targetUrl,
        initialPageParams: pageParams,
      );

      final code = await codeResolver(engine);
      if (code.isEmpty) {
        onEmptyCodeFallback();
        return;
      }

      final resultItems = await engine.executeCode(code);
      _updateFrameSuccess(targetFrame.sessionId, resultItems, engine.pageParams);
    } catch (e) {
      _updateFrameError(targetFrame.sessionId, e.toString());
    } finally {
      engine.dispose();
    }
  }

  void _wireEngineCallbacks(HikerIsolateRunner engine, String sessionId) {
    engine.onInitialResult = (initialItems) {
      if (initialItems.isNotEmpty &&
          pageStack.isNotEmpty &&
          pageStack.last.sessionId == sessionId) {
        setState(() {
          pageStack[pageStack.length - 1] = pageStack.last.copyWith(
            items: initialItems,
            isLoading: false,
            clearError: true,
          );
        });
      }
    };
    engine.onPageTitleChanged = (newTitle) {
      if (pageStack.isNotEmpty && pageStack.last.sessionId == sessionId) {
        setState(() {
          pageStack[pageStack.length - 1] = pageStack.last.copyWith(pageTitle: newTitle);
        });
      }
    };
    engine.onRefresh = () {
      if (pageStack.isNotEmpty && pageStack.last.sessionId == sessionId) {
        final top = pageStack.last;
        if (top.entry == 'subpage') {
          refreshSubpageFrame(top);
        } else if (top.entry == 'detail') {
          refreshDetailFrame(top);
        } else if (top.entry == 'search') {
          refreshSearchFrame(top);
        }
      }
    };
    engine.onUiAction = (action) {
      if (pageStack.isNotEmpty && pageStack.last.sessionId == sessionId) {
        final updated = HikerUiActions.applyActions(pageStack.last.items, [action]);
        setState(() {
          pageStack[pageStack.length - 1] = pageStack.last.copyWith(
            items: updated,
            isLoading: false,
            clearError: true,
          );
        });
      }
    };
    engine.onBack = (refresh) {
      if (pageStack.length > 1) {
        onPopFrame();
        if (refresh) onRefreshCurrentFrame();
      } else if (refresh) {
        onRefreshCurrentFrame();
      }
    };
  }

  void _updateFrameSuccess(String sessionId, List<RuleItem> items, Map<String, dynamic>? params) {
    if (pageStack.isNotEmpty && pageStack.last.sessionId == sessionId) {
      setState(() {
        pageStack[pageStack.length - 1] = pageStack.last.copyWith(
          items: items,
          pageParams: params,
          isLoading: false,
          clearError: true,
        );
      });
    }
  }

  void _updateFrameError(String sessionId, String error) {
    if (pageStack.isNotEmpty && pageStack.last.sessionId == sessionId) {
      setState(() {
        pageStack[pageStack.length - 1] = pageStack.last.copyWith(
          isLoading: false,
          errorMessage: error,
        );
      });
    }
  }

  (String, String?) _extractEffectiveUrlAndRule(String url, String? inline) {
    if (!url.contains('@rule=')) return (url, inline);
    final parts = url.split('@rule=');
    final effUrl = parts[0].trim();
    final effRule = (inline == null || inline.isEmpty) && parts.length > 1
        ? parts.sublist(1).join('@rule=').trim()
        : inline;
    return (effUrl, effRule);
  }

  Future<String> _resolveSubpageCode(
    HikerIsolateRunner engine,
    HikerRule rule,
    String path,
    String? inlineRule,
  ) async {
    if (inlineRule != null && inlineRule.trim().isNotEmpty) {
      return HikerJsEngine.cleanJsCodePrefix(inlineRule);
    }
    final subInfo = await engine.getSubPage(path);
    final code = subInfo?['rule']?.toString() ?? (await engine.getSubPageRule(path));
    if (code != null && code.isNotEmpty) return code;

    if (rule.pages != null) {
      try {
        final pagesList = jsonDecode(rule.pages!);
        if (pagesList is List) {
          for (final p in pagesList) {
            if (p is Map && (p['path'] == path || p['name'] == path)) {
              return p['rule']?.toString() ?? '';
            }
          }
        }
      } catch (_) {}
    }
    return '';
  }

  Future<String> _resolveDetailCode(
    HikerIsolateRunner engine,
    HikerRule rule,
    String targetUrl,
    String? inlineRule,
  ) async {
    if (inlineRule != null && inlineRule.trim().isNotEmpty) {
      return HikerJsEngine.cleanJsCodePrefix(inlineRule);
    }
    if (targetUrl.startsWith('hiker://page/')) {
      final path = targetUrl.replaceFirst(RegExp(r'^hiker:\/\/page\/'), '').split('?')[0].split('#')[0].trim();
      final code = await engine.getSubPageRule(path);
      if (code != null && code.isNotEmpty) return code;
    }
    if (rule.detailFindRule != null && rule.detailFindRule!.isNotEmpty) {
      return rule.detailFindRule!;
    }
    final fallbackCode = (await engine.getSubPageRule('erji')) ??
        (await engine.getSubPageRule('二级')) ??
        (await engine.getSubPageRule('detail'));
    if (fallbackCode != null && fallbackCode.isNotEmpty) return fallbackCode;

    if (rule.pages != null) {
      try {
        final pagesList = jsonDecode(rule.pages!);
        if (pagesList is List) {
          for (final p in pagesList) {
            if (p is Map) {
              final pName = p['name']?.toString() ?? '';
              final pPath = p['path']?.toString() ?? '';
              if (pName.contains('二级') || pName.contains('详情') || pPath == 'erji' || pPath == 'detail') {
                final r = p['rule']?.toString() ?? '';
                if (r.isNotEmpty) return r;
              }
            }
          }
        }
      } catch (_) {}
    }
    return '';
  }

  Future<String> _resolveSearchCode(HikerIsolateRunner engine, HikerRule rule, String searchUrl) async {
    String searchFind = (rule.searchFind ?? '').trim();
    if (searchFind.isNotEmpty) return searchFind;

    if (searchUrl.startsWith('hiker://page/')) {
      final subPath = searchUrl.replaceFirst(RegExp(r'^hiker:\/\/page\/'), '').split('?')[0].split('#')[0].trim();
      searchFind = (await engine.getSubPageRule(subPath)) ?? '';
    }
    if (searchFind.isEmpty && (rule.findRule ?? '').trim().isNotEmpty) {
      searchFind = rule.findRule!.trim();
    }
    return searchFind;
  }
}
