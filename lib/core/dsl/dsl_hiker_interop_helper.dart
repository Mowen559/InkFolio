import 'dart:convert';
import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../presentation/dsl/deep_app_host_page.dart';
import '../../presentation/pages/subpage_page.dart';
import '../database/app_database.dart';
import '../engine/hiker_isolate_runner.dart';
import '../navigation/safe_navigator.dart';
import '../router/subpage_rule_resolver.dart';
import 'dsl_isolate_executor.dart';
import 'dsl_media_catalog_bridge.dart';
import 'dsl_play_payload_helper.dart';

/// 新 DSL 与存量海阔规则/子页面的兼容互操作辅助器（`openHikerPage` 与 `callHikerRule`）
class DslHikerInteropHelper {
  DslHikerInteropHelper._();

  static Future<dynamic> executeCallHikerRule({
    required Map<String, dynamic> step,
    required DslIsolateExecutor executor,
    dynamic inputData,
    DeepAppPackage? hostPkg,
    void Function(dynamic partial)? onPartialData,
  }) async {
    if (step['whenEmpty'] == true) {
      final hasData = (inputData is List && inputData.isNotEmpty) || (inputData is Map && inputData.isNotEmpty);
      if (hasData) return inputData;
    }

    final ruleQuery = '${step['rule'] ?? ''}'.trim();
    final stage = '${step['stage'] ?? 'search'}'.trim();
    final pageName = '${step['page'] ?? ''}'.trim();
    final targetUrl = '${step['url'] ?? ''}'.trim();
    final keyword = '${step['keyword'] ?? ''}'.trim();

    if (executor.legacyHikerBridge != null) {
      return executor.legacyHikerBridge!({
        'rule': ruleQuery,
        'stage': stage,
        'page': pageName,
        'url': targetUrl,
        'keyword': keyword,
        'params': step['params'] is Map ? Map<String, dynamic>.from(step['params'] as Map) : const <String, dynamic>{},
      });
    }

    try {
      HikerRule? found;
      final customScript = '${step['script'] ?? ''}'.trim();
      if ((ruleQuery == 'self' || ruleQuery.isEmpty) && hostPkg != null && (customScript.isNotEmpty || stage == 'lazyRule')) {
        found = HikerRule(
          id: hostPkg.id,
          title: hostPkg.name,
          url: 'hiker://empty',
          type: 'deep_app',
        );
      } else {
        final allRules = await AppDatabase.instance.getAllRules();
        for (final r in allRules) {
          if (r.id == ruleQuery || r.title == ruleQuery) {
            if (!r.isDeepApp || customScript.isNotEmpty || stage == 'lazyRule') {
              found = r;
              break;
            }
          }
        }
      }
      if (found == null) {
        return step.containsKey('fallback') ? step['fallback'] : const <Map<String, dynamic>>[];
      }

      if (stage == 'lazyRule' && targetUrl.contains('@lazyRule=.js:')) {
        final splitIdx = targetUrl.indexOf('@lazyRule=.js:');
        final baseUrl = targetUrl.substring(0, splitIdx);
        final lazyCode = targetUrl.substring(splitIdx + '@lazyRule=.js:'.length);
        final wrapperJs = '''js:
var input = ${jsonEncode(baseUrl)};
var __r;
try {
  __r = eval(${jsonEncode(lazyCode)});
} catch (_) {
  try {
    var __fn = new Function('input', ${jsonEncode(lazyCode)});
    __r = __fn(input);
  } catch (__) {}
}
setResult([{ title: 'resolved', url: String(__r || '') }]);
''';
        final rawItems = await HikerIsolateRunner.execute(
          rule: found,
          currentUrl: baseUrl.isNotEmpty ? baseUrl : 'hiker://empty',
          input: baseUrl,
          codeToExecute: wrapperJs,
          myType: 'lazyRule',
          timeout: const Duration(seconds: 20),
        );
        final resolvedUrl = rawItems.isNotEmpty ? (rawItems.first.url ?? '').trim() : '';
        return {'url': resolvedUrl.isNotEmpty ? resolvedUrl : baseUrl};
      }

      if (customScript.isNotEmpty) {
        final rawItems = await HikerIsolateRunner.execute(
          rule: found,
          currentUrl: targetUrl.isNotEmpty ? targetUrl : 'hiker://empty',
          page: int.tryParse('${step['pageNo'] ?? 1}') ?? 1,
          keyword: keyword,
          input: keyword.isNotEmpty ? keyword : targetUrl,
          codeToExecute: customScript,
          myType: stage,
          onPartialItems: onPartialData == null
              ? null
              : (items) {
                  final norm = _normalizeRuleItems(items, found!);
                  if (norm.isNotEmpty) onPartialData(norm);
                },
          timeout: const Duration(seconds: 35),
        );
        return _normalizeRuleItems(rawItems, found);
      }

      if (pageName.isNotEmpty && found.pages != null && found.pages!.trim().startsWith('[')) {
        final decoded = jsonDecode(found.pages!);
        if (decoded is List && decoded.isNotEmpty) {
          final pagesList = decoded.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
          final sub = pagesList.firstWhere(
            (p) => '${p['path'] ?? ''}' == pageName || '${p['name'] ?? ''}' == pageName,
            orElse: () => pagesList.first,
          );
          final subCode = '${sub['rule'] ?? ''}'.trim();
          if (subCode.isNotEmpty) {
            final rawItems = await HikerIsolateRunner.execute(
              rule: found,
              currentUrl: targetUrl.isNotEmpty ? targetUrl : 'hiker://page/$pageName',
              page: int.tryParse('${step['pageNo'] ?? 1}') ?? 1,
              keyword: keyword,
              input: keyword.isNotEmpty ? keyword : targetUrl,
              codeToExecute: subCode,
              myType: 'page',
              timeout: const Duration(seconds: 15),
            );
            return _normalizeRuleItems(rawItems, found);
          }
        }
      }

      return await DslMediaCatalogBridge.queryCatalog(
        {
          'stage': stage,
          'sourceId': found.id,
          'keyword': keyword,
          'page': int.tryParse('${step['pageNo'] ?? 1}') ?? 1,
          'detailUrl': targetUrl,
        },
        hostAppId: found.id,
        dio: executor.dio,
      );
    } catch (_) {
      if (step.containsKey('fallback')) return step['fallback'];
      return const <Map<String, dynamic>>[];
    }
  }

  static List<Map<String, dynamic>> normalizeRuleItems(List<RuleItem> items, HikerRule rule) =>
      _normalizeRuleItems(items, rule);

  static List<Map<String, dynamic>> _normalizeRuleItems(List<RuleItem> items, HikerRule rule) {
    return items
        .where((it) => it.title.trim().isNotEmpty)
        .map((it) {
          final u = (it.url ?? '').trim();
          final extraBadge = '${it.extra['badge'] ?? it.extra['source'] ?? ''}'.trim();
          final extraName = '${it.extra['name'] ?? ''}'.trim();
          return {
            'id': u.isNotEmpty ? u : it.title.trim(),
            if (extraName.isNotEmpty) 'name': extraName,
            'title': it.title.trim(),
            'subtitle': (it.desc ?? '').trim(),
            'badge': extraBadge.isNotEmpty ? extraBadge : rule.title,
            'cover': (it.picUrl ?? '').trim(),
            'url': u,
            'colType': it.colType.name,
            '_hikerRule': rule.title,
            '_hikerRuleId': rule.id,
            'extra': it.extra,
          };
        })
        .toList();
  }

  static Future<void> handleOpenHikerPage({
    required BuildContext? uiContext,
    required Map<String, dynamic> rawAct,
    required Map<String, dynamic> evaluatedAct,
    required Future<void> Function(List<Map<String, dynamic>> acts) runFallback,
    Future<HikerRule?> Function(String query)? customRuleFinder,
  }) async {
    final ruleQuery = '${evaluatedAct['rule'] ?? ''}'.trim();
    final subpagePath = '${evaluatedAct['page'] ?? ''}'.trim();
    final targetUrl = '${evaluatedAct['url'] ?? ''}'.trim();
    final title = '${evaluatedAct['title'] ?? (subpagePath.isNotEmpty ? subpagePath : ruleQuery)}'.trim();

    HikerRule? found;
    if (ruleQuery.isNotEmpty) {
      if (customRuleFinder != null) {
        found = await customRuleFinder(ruleQuery);
      } else {
        final all = await AppDatabase.instance.getAllRules();
        for (final r in all) {
          if (r.id == ruleQuery || r.title == ruleQuery) {
            found = r;
            break;
          }
        }
      }
    }

    if (found == null) {
      if (rawAct['fallback'] is List) {
        final fb = (rawAct['fallback'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        await runFallback(fb);
        return;
      }
      if (uiContext != null && uiContext.mounted) {
        ScaffoldMessenger.maybeOf(uiContext)?.showSnackBar(
          SnackBar(content: Text('未找到存量扩展规则「$ruleQuery」，请先导入该规则')),
        );
      }
      return;
    }

    final targetRule = found;
    if (uiContext == null || !uiContext.mounted) return;
    await Navigator.of(uiContext).push(
      MaterialPageRoute(
        builder: (_) => SubpagePage(
          rule: targetRule,
          subpagePath: subpagePath,
          initialTitle: title,
          targetUrl: targetUrl.isNotEmpty
              ? targetUrl
              : (subpagePath.isNotEmpty ? 'hiker://page/$subpagePath' : targetRule.url),
        ),
      ),
    );
  }

  static String encodeMultiSourcePayload(
    dynamic rawUrls,
    String fallbackUrl, {
    Map<String, String> fallbackHeaders = const {},
    bool prependFallback = false,
    String removeRawUrl = '',
  }) =>
      DslPlayPayloadHelper.encodeMultiSourcePayload(
        rawUrls,
        fallbackUrl,
        fallbackHeaders: fallbackHeaders,
        prependFallback: prependFallback,
        removeRawUrl: removeRawUrl,
      );

  static Map<String, String> coerceHeaderMap(dynamic raw) {
    if (raw is! Map) return const {};
    return {
      for (final e in raw.entries)
        if ('${e.key}'.trim().isNotEmpty && '${e.value}'.trim().isNotEmpty)
          '${e.key}'.trim(): '${e.value}'.trim(),
    };
  }

  static String packHeadersIntoUrl(String rawUrl, Map<String, String> headers) {
    final clean = rawUrl.trim();
    if (clean.isEmpty || headers.isEmpty || clean.contains('@Referer=') || clean.contains('@Cookie=')) {
      return clean;
    }
    final parts = <String>[clean];
    headers.forEach((k, v) {
      if (k.trim().isNotEmpty && v.trim().isNotEmpty) parts.add('${k.trim()}=${v.trim()}');
    });
    return parts.join('@');
  }

  static String extractStatePlayError(Map<String, dynamic> scope) {
    final state = scope['state'];
    if (state is! Map) return '';
    final pr = state['playResult'];
    return pr is Map ? '${pr['error'] ?? ''}'.trim() : '';
  }

  static ({
    String streamUrl,
    dynamic candidateUrls,
    Map<String, String> headers,
    String error,
  }) applyResolvedPlayOutcome({
    required dynamic resolvedData,
    required String initialUrl,
    required dynamic candidateUrls,
    required Map<String, String> headers,
  }) =>
      DslPlayPayloadHelper.applyResolvedPlayOutcome(
        resolvedData: resolvedData,
        initialUrl: initialUrl,
        candidateUrls: candidateUrls,
        headers: headers,
      );

  static void showPlayErrorSnackBar(BuildContext context, String message) =>
      DslPlayPayloadHelper.showPlayErrorSnackBar(context, message);

  /// 将海阔 `hiker://page/{path}?rule=...&realurl=...&sharePwd=...` 查询参数映射为 DeepPage DSL `routeParams`
  static Map<String, dynamic> buildDeepAppRouteParamsFromHikerUrl(
    String subpageUrl, {
    String? fallbackTitle,
  }) {
    final normalized = subpageUrl
        .replaceAll('？？', '?')
        .replaceAll('＆＆', '&')
        .replaceAll(RegExp(r'#(?:noHistory|noRecordHistory|noLoading|autoCache|fullTheme)#'), '');
    final qIdx = normalized.indexOf('?');
    final out = <String, dynamic>{};
    if (qIdx != -1) {
      var queryPart = normalized.substring(qIdx + 1);
      final fragIdx = queryPart.indexOf('#');
      if (fragIdx != -1) queryPart = queryPart.substring(0, fragIdx);
      for (final rawPair in queryPart.split('&')) {
        if (rawPair.isEmpty) continue;
        final eqIdx = rawPair.indexOf('=');
        final rawKey = eqIdx == -1 ? rawPair : rawPair.substring(0, eqIdx);
        final rawVal = eqIdx == -1 ? '' : rawPair.substring(eqIdx + 1);
        final key = _safeDecodeQueryComponent(rawKey).trim();
        if (key.isEmpty) continue;
        out[key] = _safeDecodeQueryComponent(rawVal);
      }
    }
    final realUrl = '${out['url'] ?? out['realurl'] ?? out['link'] ?? ''}'.trim();
    if (realUrl.isNotEmpty) out['url'] = realUrl;
    final pwd = '${out['pwd'] ?? out['sharePwd'] ?? out['passcode'] ?? ''}'.trim();
    if (pwd.isNotEmpty) out['pwd'] = pwd;
    final title = '${out['title'] ?? fallbackTitle ?? ''}'.trim();
    if (title.isNotEmpty) out['title'] = title;
    return out;
  }

  /// 若跨规则目标本身是 DeepApp（如 `Quark.简` -> `quark-admin`），直接映射参数并用 `DeepAppHostPage` 接管打开
  static Future<bool> tryForwardHikerPageToDeepApp(
    BuildContext context, {
    required HikerRule targetRule,
    required String subpageUrl,
    required String cleanPath,
    String? fallbackTitle,
    bool replaceCurrent = false,
  }) async {
    final rawJson = (targetRule.sourceJson ?? '').trim();
    if (!targetRule.isDeepApp || rawJson.isEmpty) return false;
    DeepAppPackage? pkg;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is Map && DeepAppPackage.isValidJson(Map<String, dynamic>.from(decoded))) {
        pkg = DeepAppPackage.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    if (pkg == null) return false;
    final resolvedPkg = (await DslAppRepository.resolveAppById(pkg.id)) ?? pkg;
    final targetPage = resolvedPkg.mobilePages.containsKey(cleanPath) ? cleanPath : resolvedPkg.entryPage;
    final cleanFallbackTitle = (fallbackTitle ?? '').trim();
    final safeFallback = (cleanFallbackTitle.isNotEmpty && cleanFallbackTitle != cleanPath)
        ? cleanFallbackTitle
        : (targetRule.title.trim().isNotEmpty ? targetRule.title.trim() : '夸克网盘');
    final routeParams = buildDeepAppRouteParamsFromHikerUrl(
      subpageUrl,
      fallbackTitle: safeFallback,
    );
    if (!context.mounted) return false;
    final routeKey = SafeNavigator.deepAppRouteKey(resolvedPkg.id, targetPage, routeParams);
    final route = MaterialPageRoute<void>(
      settings: const RouteSettings(name: '/deep_app'),
      builder: (_) => DeepAppHostPage(pkg: resolvedPkg, initialPage: targetPage, routeParams: routeParams),
    );
    if (replaceCurrent) {
      SafeNavigator.pushReplacementUnique(context, route, dedupeKey: routeKey);
    } else {
      SafeNavigator.pushUnique(context, route, dedupeKey: routeKey);
    }
    return true;
  }

  /// 统一解析 `hiker://page/{path}?rule=...` 跨规则目标；若命中 DeepApp 则直接接管打开
  static Future<({HikerRule effectiveRule, bool forwardedToDeepApp})> resolveSubpageTarget(
    BuildContext context, {
    required HikerRule fallbackRule,
    required String subpageUrl,
    required String cleanPath,
    String? fallbackTitle,
    bool replaceCurrent = false,
  }) async {
    final (resolvedRule, _) = await SubpageRuleResolver.resolve(
      activeUrl: subpageUrl,
      cleanPath: cleanPath,
      fallbackRule: fallbackRule,
    );
    if (!resolvedRule.isDeepApp || !context.mounted) {
      return (effectiveRule: resolvedRule, forwardedToDeepApp: false);
    }
    final forwarded = await tryForwardHikerPageToDeepApp(
      context,
      targetRule: resolvedRule,
      subpageUrl: subpageUrl,
      cleanPath: cleanPath,
      fallbackTitle: fallbackTitle,
      replaceCurrent: replaceCurrent,
    );
    return (effectiveRule: resolvedRule, forwardedToDeepApp: forwarded);
  }

  static String _safeDecodeQueryComponent(String value) {
    try {
      return Uri.decodeQueryComponent(value);
    } catch (_) {
      try {
        return Uri.decodeComponent(value);
      } catch (_) {
        return value;
      }
    }
  }
}
