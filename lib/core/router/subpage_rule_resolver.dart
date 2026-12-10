import 'dart:convert';
import '../../domain/models/rule.dart';
import '../database/app_database.dart';

/// 跨规则子页面 (`hiker://page/{path}`) 四级规则解析器（对齐 Electron `system-action-handler.ts`）
///
/// 解析优先级：
/// 1. URL 显式 `?rule=目标规则` 参数；
/// 2. 当前激活规则（`_effectiveRule ?? widget.rule`）自身是否包含该子页面；
/// 3. 全局已安装规则库反查包含该 `cleanPath` 的提供方规则（解决未带 `?rule=` 的跨小程序调用）；
/// 4. 兜底返回 `fallbackRule`。
class SubpageRuleResolver {
  SubpageRuleResolver._();

  /// 判断 [rule] 的 `pages` 列表中是否定义了非空的 [cleanPath] 子页面
  static bool hasPage(HikerRule rule, String cleanPath) {
    final rawPages = rule.pages;
    if (rawPages == null || rawPages.trim().isEmpty || cleanPath.isEmpty) {
      return false;
    }
    try {
      final decoded = jsonDecode(rawPages);
      if (decoded is! List) return false;
      final normTarget = cleanPath.replaceFirst(RegExp(r'\.js$', caseSensitive: false), '').toLowerCase();
      for (final item in decoded) {
        if (item is! Map) continue;
        final code = item['rule']?.toString().trim() ?? '';
        if (code.isEmpty) continue;
        final path = item['path']?.toString().trim() ?? '';
        final name = item['name']?.toString().trim() ?? '';
        if (path == cleanPath || name == cleanPath) return true;
        final pLow = path.replaceFirst(RegExp(r'\.js$', caseSensitive: false), '').toLowerCase();
        final nLow = name.replaceFirst(RegExp(r'\.js$', caseSensitive: false), '').toLowerCase();
        if ((pLow.isNotEmpty && pLow == normTarget) || (nLow.isNotEmpty && nLow == normTarget)) {
          return true;
        }
      }
    } catch (_) {}
    return false;
  }

  /// 解析当前 `hiker://page/` 请求应当由哪个 [HikerRule] 承载执行
  static Future<(HikerRule, String?)> resolve({
    required String activeUrl,
    required String cleanPath,
    required HikerRule fallbackRule,
    Future<HikerRule?> Function(String title)? findByTitle,
    Future<List<HikerRule>> Function()? loadAllRules,
  }) async {
    final norm = activeUrl.replaceAll('？？', '?').replaceAll('＆＆', '&');
    final m = RegExp(r'[?&]rule=([^&#]+)').firstMatch(norm);
    if (m != null) {
      final rawTitle = m.group(1) ?? '';
      final targetTitle = (() {
        try {
          return Uri.decodeComponent(rawTitle).trim();
        } catch (_) {
          return rawTitle.trim();
        }
      })();
      if (targetTitle.isNotEmpty && targetTitle != fallbackRule.title) {
        final finder = findByTitle ?? AppDatabase.instance.getRuleByTitle;
        var found = await finder(targetTitle);
        if (found == null && targetTitle == 'Quark.简') {
          found = await finder('QuarkPRO');
        }
        if (found != null) return (found, null);
        return (fallbackRule, targetTitle);
      }
    }

    if (hasPage(fallbackRule, cleanPath)) {
      return (fallbackRule, null);
    }

    final allRules = await (loadAllRules ?? AppDatabase.instance.getAllRules)();
    for (final candidate in allRules) {
      if (candidate.title == fallbackRule.title) continue;
      if (hasPage(candidate, cleanPath)) {
        return (candidate, null);
      }
    }
    return (fallbackRule, null);
  }
}
