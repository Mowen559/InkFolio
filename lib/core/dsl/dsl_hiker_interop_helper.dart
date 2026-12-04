import 'dart:convert';
import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../presentation/pages/subpage_page.dart';
import '../database/app_database.dart';
import '../engine/hiker_isolate_runner.dart';
import 'dsl_isolate_executor.dart';
import 'dsl_media_catalog_bridge.dart';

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

  static List<Map<String, dynamic>> _normalizeRuleItems(List<RuleItem> items, HikerRule rule) {
    return items
        .where((it) => it.title.trim().isNotEmpty)
        .map((it) {
          final u = (it.url ?? '').trim();
          final extraBadge = it.extra is Map ? '${it.extra!['badge'] ?? it.extra!['source'] ?? ''}'.trim() : '';
          return {
            'id': u.isNotEmpty ? u : it.title.trim(),
            'title': it.title.trim(),
            'subtitle': (it.desc ?? '').trim(),
            'badge': extraBadge.isNotEmpty ? extraBadge : rule.title,
            'cover': (it.picUrl ?? '').trim(),
            'url': u,
            'colType': it.colType.name,
            '_hikerRule': rule.title,
            '_hikerRuleId': rule.id,
            if (it.extra != null) 'extra': it.extra,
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
          SnackBar(content: Text('未找到存量海阔规则「$ruleQuery」，请先导入该规则')),
        );
      }
      return;
    }

    if (uiContext == null || !uiContext.mounted) return;
    await Navigator.of(uiContext).push(
      MaterialPageRoute(
        builder: (_) => SubpagePage(
          rule: found!,
          subpagePath: subpagePath,
          initialTitle: title,
          targetUrl: targetUrl.isNotEmpty
              ? targetUrl
              : (subpagePath.isNotEmpty ? 'hiker://page/$subpagePath' : found!.url),
        ),
      ),
    );
  }

  static String encodeMultiSourcePayload(dynamic rawUrls, String fallbackUrl) {
    final urls = <String>[];
    if (rawUrls is List) {
      for (final entry in rawUrls) {
        final u = entry is Map ? '${entry['url'] ?? ''}'.trim() : '$entry'.trim();
        if (u.isNotEmpty && !urls.contains(u)) urls.add(u);
      }
    }
    if (urls.isEmpty && fallbackUrl.trim().isNotEmpty) {
      urls.add(fallbackUrl.trim());
    }
    if (urls.isEmpty) return '';
    if (urls.length == 1) return urls.first;
    return jsonEncode({
      'names': List<String>.generate(urls.length, (i) => '优选源 ${i + 1}'),
      'urls': urls,
    });
  }
}
