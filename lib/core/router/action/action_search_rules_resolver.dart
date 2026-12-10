import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../database/app_database.dart';
import '../../engine/bridge/js_code_sanitizer.dart';
import '../../engine/js_engine.dart';
import '../hiker_action_parser.dart';

/// 解析 `hiker://search` 目标规则或 `item.extra['rules']` 临时多源规则集
class ActionSearchRulesResolver {
  ActionSearchRulesResolver._();

  static Future<({HikerRule? singleRule, List<HikerRule>? customRules})> resolve({
    required HikerNavigation nav,
    required RuleItem item,
    required HikerRule currentRule,
  }) async {
    final rawRules = item.extra['rules'];
    if (rawRules != null) {
      final parsed = await _resolveExtraRules(
        rawRules: rawRules,
        keyword: nav.keyword ?? '',
        currentRule: currentRule,
      );
      if (parsed.isNotEmpty) {
        return (singleRule: null, customRules: parsed);
      }
    }

    final targetTitle = (nav.ruleTitle ?? '').trim();
    if (targetTitle.isNotEmpty) {
      if (targetTitle == currentRule.title) {
        return (singleRule: currentRule, customRules: null);
      }
      final found = await AppDatabase.instance.getRuleByTitle(targetTitle);
      if (found != null) {
        return (singleRule: found, customRules: null);
      }
    }
    return (singleRule: null, customRules: null);
  }

  static bool _shouldInheritParentToolIdentity(HikerRule parent) {
    final type = (parent.type ?? '').trim().toLowerCase();
    if (type == 'tool' || type == 'tools' || type == 'utility' || type == 'danmaku' || type == 'dm') {
      return true;
    }
    final meta = '${parent.title} ${parent.group ?? ''}'.toLowerCase();
    return meta.contains('dm盒子') || meta.contains('弹幕') || meta.contains('danmaku');
  }

  @visibleForTesting
  static List<HikerRule> parseRulesPayload(
    dynamic payload, {
    HikerRule? inheritFromParent,
  }) {
    dynamic decoded = payload;
    if (payload is String) {
      final trimmed = payload.trim();
      if (trimmed.isEmpty) return const [];
      try {
        decoded = jsonDecode(trimmed);
      } catch (e) {
        debugPrint('[ActionSearchRulesResolver] rules JSON parse error: $e');
        return const [];
      }
    }
    if (decoded is! List) return const [];
    final inheritToolMeta =
        inheritFromParent != null && _shouldInheritParentToolIdentity(inheritFromParent);
    final parentType = (inheritFromParent?.type ?? '').trim();
    final parentGroup = (inheritFromParent?.group ?? '').trim();
    final out = <HikerRule>[];
    for (final entry in decoded) {
      if (entry is! Map) continue;
      try {
        final normalized = Map<String, dynamic>.from(entry);
        var rule = HikerRule.fromJson(normalized);
        if (rule.title.trim().isNotEmpty) {
          if (inheritToolMeta) {
            final rawType = (rule.type ?? '').trim();
            final effectiveType = (rawType.isNotEmpty && rawType != 'all')
                ? rule.type
                : (parentType.isNotEmpty ? parentType : 'tool');
            final rawGroup = (rule.group ?? '').trim();
            final effectiveGroup = (rawGroup.isNotEmpty && rawGroup != '默认')
                ? rule.group
                : (parentGroup.isNotEmpty ? parentGroup : '工具');
            rule = rule.copyWith(type: effectiveType, group: effectiveGroup);
          }
          out.add(rule);
        }
      } catch (e) {
        debugPrint('[ActionSearchRulesResolver] skip malformed rule entry: $e');
      }
    }
    return out;
  }

  static Future<List<HikerRule>> _resolveExtraRules({
    required dynamic rawRules,
    required String keyword,
    required HikerRule currentRule,
  }) async {
    if (rawRules is List) {
      return parseRulesPayload(rawRules, inheritFromParent: currentRule);
    }
    final rawStr = rawRules.toString().trim();
    if (rawStr.isEmpty) return const [];
    if (rawStr.startsWith('[')) {
      return parseRulesPayload(rawStr, inheritFromParent: currentRule);
    }

    final engine = HikerJsEngine(rule: currentRule);
    try {
      await engine.initSandbox(
        currentUrl: currentRule.url,
        page: 1,
        keyword: keyword,
        input: keyword,
        myType: 'search',
      );
      final encodedExpr = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(rawStr));
      final evaluated = await engine.evaluateRaw('''
        (() => {
          var __src = $encodedExpr;
          var __res;
          try {
            var __fn = new Function('input', 'KEY', 'return (' + __src + ');');
            __res = __fn(input, KEY);
          } catch (_) {
            __res = eval(__src);
          }
          if (typeof __res === 'function') __res = __res();
          if (typeof __res === 'object' && __res !== null) return JSON.stringify(__res);
          return __res == null ? '' : String(__res);
        })()
      ''');
      return parseRulesPayload(evaluated ?? '', inheritFromParent: currentRule);
    } catch (e) {
      debugPrint('[ActionSearchRulesResolver] evaluate extra.rules failed: $e');
      return const [];
    } finally {
      await engine.close();
    }
  }
}
