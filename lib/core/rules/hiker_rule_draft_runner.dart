import 'dart:async';
import 'dart:io';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../engine/hiker_debug_console.dart';
import '../engine/hiker_isolate_runner.dart';
import '../engine/js_engine.dart';
import 'hiker_rule_normalizer.dart';

/// 规则草稿沙箱试跑入口类型
enum HikerDraftEntry {
  home,
  search,
  detail,
  page,
  action,
}

/// 规则草稿无状态沙箱试跑结果
class HikerRuleDraftRunResult {
  final bool success;
  final HikerDraftEntry entry;
  final String resolvedUrl;
  final String? resolvedCodePreview;
  final int durationMs;
  final List<RuleItem> items;
  final List<String> logs;
  final Map<String, String> capturedVars;
  final String? errorMessage;

  const HikerRuleDraftRunResult({
    required this.success,
    required this.entry,
    required this.resolvedUrl,
    required this.durationMs,
    this.resolvedCodePreview,
    this.items = const [],
    this.logs = const [],
    this.capturedVars = const {},
    this.errorMessage,
  });

  Map<String, dynamic> toJson({int maxItems = 40}) => {
        'success': success,
        'entry': entry.name,
        'resolvedUrl': resolvedUrl,
        if (resolvedCodePreview != null) 'resolvedCodePreview': resolvedCodePreview,
        'durationMs': durationMs,
        'itemCount': items.length,
        'items': items.take(maxItems).map((it) => it.toJson()).toList(),
        'logs': logs,
        if (errorMessage != null) 'error': errorMessage,
      };
}

/// 可注入的无头草稿沙箱执行函数签名（方便单元测试隔离）
typedef HikerRuleSandboxExecutor = Future<List<RuleItem>> Function({
  required HikerRule rule,
  required HikerDraftEntry entry,
  required String currentUrl,
  required String codeToExecute,
  required int page,
  required String keyword,
  required Map<String, dynamic>? initialPageParams,
  required Duration timeout,
});

/// 无状态规则草稿沙箱试跑器
///
/// 使用内存草稿规则直接实例化独立非池化 [HikerIsolateRunner] 执行试跑，
/// 切片收集本轮 [HikerDebugConsole] 日志，绝不覆写 `hk_rules` 持久化数据库。
class HikerRuleDraftRunner {
  HikerRuleDraftRunner._();

  static HikerDraftEntry parseEntry(String? raw) {
    switch ((raw ?? 'home').trim().toLowerCase()) {
      case 'search':
        return HikerDraftEntry.search;
      case 'detail':
      case 'erji':
        return HikerDraftEntry.detail;
      case 'page':
      case 'subpage':
        return HikerDraftEntry.page;
      case 'action':
      case 'lazy':
        return HikerDraftEntry.action;
      default:
        return HikerDraftEntry.home;
    }
  }

  /// 解析并生成符合海阔规范的搜索 URL
  static String resolveSearchUrl({
    required String rawSearchUrl,
    required String fallbackUrl,
    required String keyword,
    bool hasSearchFind = false,
    int page = 1,
  }) {
    var searchUrl = rawSearchUrl.trim();
    if (searchUrl.isEmpty) searchUrl = fallbackUrl.trim();
    if (searchUrl.isEmpty) return '';

    final preserveRawKeyword = searchUrl.startsWith('hiker://') || hasSearchFind;
    final effectiveKeyword = preserveRawKeyword ? keyword : Uri.encodeComponent(keyword);
    if (searchUrl.contains('**')) {
      searchUrl = searchUrl.replaceAll('**', effectiveKeyword);
    } else if (searchUrl.contains('%%')) {
      searchUrl = searchUrl.replaceAll('%%', effectiveKeyword);
    }
    if (searchUrl.contains('fypage')) {
      searchUrl = searchUrl.replaceAll('fypage', page.toString());
    }
    return searchUrl;
  }

  static Future<HikerRuleDraftRunResult> runDraft({
    required HikerRule rule,
    HikerDraftEntry entry = HikerDraftEntry.home,
    String? targetUrl,
    String keyword = '',
    String? pagePath,
    String? actionCode,
    int page = 1,
    Map<String, dynamic>? extraParams,
    Map<String, String>? sandboxVariables,
    Duration timeout = const Duration(seconds: 25),
    HikerRuleSandboxExecutor? sandboxExecutor,
  }) async {
    final watch = Stopwatch()..start();
    final beforeEntries = List<HikerDebugLogEntry>.from(HikerDebugConsole.instance.entries);
    final resolved = resolveDraftInvocation(
      rule: rule,
      entry: entry,
      targetUrl: targetUrl,
      keyword: keyword,
      pagePath: pagePath,
      actionCode: actionCode,
      page: page,
    );

    if (resolved.error != null) {
      watch.stop();
      return HikerRuleDraftRunResult(
        success: false,
        entry: entry,
        resolvedUrl: resolved.currentUrl,
        durationMs: watch.elapsedMilliseconds,
        errorMessage: resolved.error,
      );
    }

    final liveVars = sandboxVariables != null
        ? Map<String, String>.from(sandboxVariables)
        : <String, String>{};
    try {
      final items = sandboxExecutor != null
          ? await sandboxExecutor(
              rule: rule,
              entry: entry,
              currentUrl: resolved.currentUrl,
              codeToExecute: resolved.codeToExecute,
              page: page,
              keyword: keyword,
              initialPageParams: extraParams,
              timeout: timeout,
            )
          : await _executeInIsolate(
              rule: rule,
              entry: entry,
              currentUrl: resolved.currentUrl,
              codeToExecute: resolved.codeToExecute,
              page: page,
              keyword: keyword,
              initialPageParams: extraParams,
              sandboxVariables: liveVars,
              timeout: timeout,
            );
      watch.stop();
      return HikerRuleDraftRunResult(
        success: true,
        entry: entry,
        resolvedUrl: resolved.currentUrl,
        resolvedCodePreview: _summarizeCode(resolved.codeToExecute),
        durationMs: watch.elapsedMilliseconds,
        items: items,
        logs: _collectNewLogs(beforeEntries, rule.title),
        capturedVars: Map<String, String>.unmodifiable(liveVars),
      );
    } catch (e) {
      watch.stop();
      HikerDebugConsole.instance.record(
        ruleTitle: rule.title.isEmpty ? '草稿试跑' : rule.title,
        level: 'error',
        message: '草稿试跑 (${entry.name}) 异常: $e',
      );
      return HikerRuleDraftRunResult(
        success: false,
        entry: entry,
        resolvedUrl: resolved.currentUrl,
        resolvedCodePreview: _summarizeCode(resolved.codeToExecute),
        durationMs: watch.elapsedMilliseconds,
        logs: _collectNewLogs(beforeEntries, rule.title),
        capturedVars: Map<String, String>.unmodifiable(liveVars),
        errorMessage: e.toString(),
      );
    }
  }

  static ({String currentUrl, String codeToExecute, String? error}) resolveDraftInvocation({
    required HikerRule rule,
    required HikerDraftEntry entry,
    String? targetUrl,
    String keyword = '',
    String? pagePath,
    String? actionCode,
    int page = 1,
  }) {
    final cleanTarget = targetUrl?.trim() ?? '';
    switch (entry) {
      case HikerDraftEntry.home:
        final currentUrl = _applyPagePlaceholder(
          cleanTarget.isNotEmpty ? cleanTarget : rule.url,
          page,
        );
        final code = rule.findRule?.trim() ?? '';
        if (code.isEmpty) {
          return (currentUrl: currentUrl, codeToExecute: '', error: '首页解析规则 find_rule 为空');
        }
        return (currentUrl: currentUrl, codeToExecute: code, error: null);

      case HikerDraftEntry.search:
        final cleanKw = keyword.trim();
        final hasSearchFind = (rule.searchFind?.trim().isNotEmpty ?? false);
        final currentUrl = resolveSearchUrl(
          rawSearchUrl: cleanTarget.isNotEmpty ? cleanTarget : (rule.searchUrl ?? ''),
          fallbackUrl: rule.url,
          keyword: cleanKw.isEmpty ? '测试' : cleanKw,
          hasSearchFind: hasSearchFind,
          page: page,
        );
        final code = hasSearchFind
            ? rule.searchFind!
            : r"$.require('search').searchOne(MY_RULE, MY_KEYWORD, 1)";
        return (currentUrl: currentUrl, codeToExecute: code, error: null);

      case HikerDraftEntry.detail:
        final currentUrl = cleanTarget.isNotEmpty ? cleanTarget : rule.url;
        final code = _resolveDetailCode(rule, currentUrl);
        if (code.isEmpty) {
          return (
            currentUrl: currentUrl,
            codeToExecute: '',
            error: '未找到可用的二级详情解析脚本（detail_find_rule / erji 子页面均为空）',
          );
        }
        return (currentUrl: currentUrl, codeToExecute: code, error: null);

      case HikerDraftEntry.page:
        final rawPath = (pagePath?.trim().isNotEmpty ?? false)
            ? pagePath!.trim()
            : cleanTarget;
        final cleanPath = _extractPagePath(rawPath);
        if (cleanPath.isEmpty) {
          return (
            currentUrl: cleanTarget,
            codeToExecute: '',
            error: '执行 subpage 试跑请提供 pagePath（或 hiker://page/... 格式地址）',
          );
        }
        final currentUrl = cleanTarget.isNotEmpty ? cleanTarget : 'hiker://page/$cleanPath';
        final pages = HikerRuleNormalizer.parsePages(rule.pages);
        final matched = pages.cast<HikerSubPageDraft?>().firstWhere(
              (p) => p != null && (p.path.trim() == cleanPath || p.path.trim() == rawPath),
              orElse: () => null,
            );
        if (matched == null || matched.rule.trim().isEmpty) {
          return (
            currentUrl: currentUrl,
            codeToExecute: '',
            error: 'pages 中未找到 path 为 "$cleanPath" 的有效子页面脚本',
          );
        }
        return (currentUrl: currentUrl, codeToExecute: matched.rule, error: null);

      case HikerDraftEntry.action:
        var code = (actionCode ?? '').trim();
        if (code.startsWith('@lazyRule=')) {
          code = code.substring('@lazyRule='.length).trim();
        }
        if (code.startsWith('.js:')) {
          code = 'js:\n${code.substring(4)}';
        }
        if (code.isEmpty) {
          return (
            currentUrl: cleanTarget,
            codeToExecute: '',
            error: '执行 action 懒解析试跑请提供脚本代码（支持 @lazyRule=.js: 或 js: 前缀）',
          );
        }
        return (
          currentUrl: cleanTarget.isNotEmpty ? cleanTarget : rule.url,
          codeToExecute: code,
          error: null,
        );
    }
  }

  static Future<List<RuleItem>> _executeInIsolate({
    required HikerRule rule,
    required HikerDraftEntry entry,
    required String currentUrl,
    required String codeToExecute,
    required int page,
    required String keyword,
    required Map<String, dynamic>? initialPageParams,
    required Map<String, String> sandboxVariables,
    required Duration timeout,
  }) async {
    final tempDir = await Directory.systemTemp.createTemp('deepcloud-draft-fs-');
    final engine = HikerIsolateRunner(
      rule: rule,
      timeout: timeout,
      poolable: false,
      ruleFilesDirectory: tempDir.path,
      ephemeralStorage: true,
    );
    engine.onVarChanged = (k, v) => sandboxVariables[k] = v;
    engine.onVarRemoved = (k) => sandboxVariables.remove(k);
    engine.onMemoryVarChanged = (k, v) => sandboxVariables[k] = v;
    engine.onMemoryVarRemoved = (k) => sandboxVariables.remove(k);
    try {
      await engine.initSandbox(
        currentUrl: currentUrl,
        page: page,
        keyword: keyword,
        input: entry == HikerDraftEntry.search ? keyword : currentUrl,
        myType: entry.name,
        initialPageParams: initialPageParams,
        initialVariablesOverride: sandboxVariables,
      );
      if (entry == HikerDraftEntry.home) {
        return await engine.executeHome();
      }
      return await engine.executeCode(
        codeToExecute,
        fromAction: entry == HikerDraftEntry.action,
      );
    } finally {
      engine.dispose();
      unawaited(engine.closed.catchError((_) {}).whenComplete(() {
        try {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        } catch (_) {}
      }));
    }
  }

  static String _resolveDetailCode(HikerRule rule, String targetUrl) {
    if (targetUrl.startsWith('hiker://page/')) {
      final cleanPath = _extractPagePath(targetUrl);
      final pages = HikerRuleNormalizer.parsePages(rule.pages);
      for (final p in pages) {
        if (p.path.trim() == cleanPath && p.rule.trim().isNotEmpty) {
          return p.rule;
        }
      }
    }
    if ((rule.detailFindRule ?? '').trim().isNotEmpty) {
      return rule.detailFindRule!;
    }
    final pages = HikerRuleNormalizer.parsePages(rule.pages);
    const candidates = {'erji', '二级', 'detail', 'ej', 'vod'};
    for (final p in pages) {
      if (candidates.contains(p.path.trim().toLowerCase()) && p.rule.trim().isNotEmpty) {
        return p.rule;
      }
    }
    if ((rule.sdetailFindRule ?? '').trim().isNotEmpty) {
      return rule.sdetailFindRule!;
    }
    return '';
  }

  static String _extractPagePath(String raw) {
    return raw
        .replaceFirst(RegExp(r'^hiker:\/\/page\/'), '')
        .split('?')
        .first
        .split('#')
        .first
        .trim();
  }

  static String _applyPagePlaceholder(String url, int page) {
    if (url.contains('fypage')) {
      return url.replaceAll('fypage', page.toString());
    }
    return url;
  }

  static String _summarizeCode(String code) {
    final cleaned = HikerJsEngine.cleanJsCodePrefix(code);
    if (cleaned.length <= 160) return cleaned;
    return '${cleaned.substring(0, 160)}...';
  }

  static List<String> _collectNewLogs(
    List<HikerDebugLogEntry> before,
    String ruleTitle,
  ) {
    final current = HikerDebugConsole.instance.entries;
    int startIdx = 0;
    if (before.isNotEmpty) {
      final lastBefore = before.last;
      final idx = current.lastIndexWhere((e) => identical(e, lastBefore));
      if (idx >= 0) startIdx = idx + 1;
    }
    return current
        .sublist(startIdx)
        .where((e) =>
            ruleTitle.isEmpty ||
            e.ruleTitle == ruleTitle ||
            e.ruleTitle == '草稿试跑' ||
            e.ruleTitle.isEmpty)
        .map((e) => e.formatLine())
        .toList();
  }
}
