import 'dart:convert';
import 'package:flutter_js/flutter_js.dart';
import '../../../domain/models/rule.dart';
import '../../database/app_database.dart';
import '../builtin_meta_templates.dart';
import 'engine_filesystem_bridge.dart';
import 'js_code_sanitizer.dart';

/// 跨规则与元模板查找桥接器
///
/// 专职负责小程序之间的 `$.require` 跨模块引用、模板继承与 `hiker://` 自定义协议解析。
class EngineRuleLookupBridge {
  EngineRuleLookupBridge._();

  /// 从规则的 pages JSON 中查找指定 path 的代码
  static String findPageCodeFromJson(String? pagesJson, String pagePath) {
    if (pagesJson == null || pagesJson.isEmpty) return '';
    try {
      final list = jsonDecode(pagesJson);
      if (list is List) {
        for (final p in list) {
          if (p is Map &&
              (p['path'] == pagePath || p['name'] == pagePath || p['title'] == pagePath)) {
            return p['rule']?.toString() ?? '';
          }
        }
      }
    } catch (_) {}
    return '';
  }

  /// 同步解析 `hiker://` 协议资源（如微页面对象、本地文件内容等）
  static String? resolveHikerProtocolSync(
    String rawUrl, {
    required HikerRule currentRule,
    required List<Map<String, String>> parsedPageList,
    required String? ruleFilesDirectory,
  }) {
    if (!rawUrl.startsWith('hiker://')) return null;
    if (rawUrl == 'hiker://empty') return '';

    if (rawUrl.startsWith('hiker://page/')) {
      final pagePart = rawUrl.substring('hiker://page/'.length);
      final qIdx = pagePart.indexOf('?');
      final cleanPath = (qIdx != -1 ? pagePart.substring(0, qIdx) : pagePart).split('#')[0].trim();
      String? targetRuleTitle;
      if (qIdx != -1) {
        final pairs = pagePart.substring(qIdx + 1).split('&');
        for (final pair in pairs) {
          final kv = pair.split('=');
          if (kv.length >= 2 && kv[0] == 'rule') {
            targetRuleTitle = Uri.decodeComponent(kv.sublist(1).join('='));
          }
        }
      }

      if (targetRuleTitle == null || targetRuleTitle.isEmpty || targetRuleTitle == currentRule.title) {
        final pageObj = parsedPageList.firstWhere(
          (p) => p['path'] == cleanPath || p['name'] == cleanPath,
          orElse: () => {},
        );
        if (pageObj.isNotEmpty) return jsonEncode(pageObj);
      }

      final effectiveRule = (targetRuleTitle != null && targetRuleTitle.isNotEmpty)
          ? targetRuleTitle
          : (currentRule.title.isNotEmpty ? currentRule.title : '模板·Q');
      final metaObj = BuiltinMetaTemplateRegistry.instance.findPageObject(effectiveRule, cleanPath);
      return metaObj != null ? jsonEncode(metaObj) : '';
    }

    if (rawUrl.startsWith('hiker://files/')) {
      final target = EngineFileSystemBridge.resolveHikerFile(
        rawUrl,
        ruleFilesDirectory: ruleFilesDirectory,
      );
      if (target != null && target.existsSync()) {
        try {
          return target.readAsStringSync();
        } catch (_) {}
      }
      return '';
    }

    return null;
  }

  /// 注册跨规则/模板 Native 查找通道
  static void registerChannels(
    JavascriptRuntime jsRuntime, {
    required HikerRule currentRule,
    required HikerRule? Function(String title)? findInstalledRule,
    required bool Function() isDisposed,
  }) {
    jsRuntime.onMessage('__native_getRuleByTitle', (dynamic args) {
      if (isDisposed()) return '';
      final queryTitle = args?.toString().trim() ?? '';
      if (queryTitle.isEmpty) return '';
      if (queryTitle == currentRule.title) {
        return jsonEncode({
          'title': currentRule.title,
          'url': currentRule.url,
          'find_rule': currentRule.findRule ?? '',
        });
      }
      final cached = findInstalledRule?.call(queryTitle) ?? AppDatabase.getCachedRuleByTitle(queryTitle);
      if (cached != null) {
        return jsonEncode({
          'title': cached.title,
          'url': cached.url,
          'find_rule': cached.findRule ?? '',
        });
      }
      final builtin = BuiltinMetaTemplateRegistry.instance.findTemplate(queryTitle);
      if (builtin != null) {
        return jsonEncode({
          'title': builtin.title,
          'url': builtin.url,
          'find_rule': builtin.findRule ?? '',
        });
      }
      return '';
    });

    jsRuntime.onMessage('__native_getPageByRuleAndPath', (dynamic args) {
      if (isDisposed()) return '';
      final map = JsCodeSanitizer.safeMap(args);
      if (map == null) return '';
      final ruleTitle = map['rule']?.toString().trim() ?? '';
      final pagePath = map['path']?.toString().trim() ?? '';
      if (pagePath.isEmpty) return '';

      if (ruleTitle.isEmpty || ruleTitle == currentRule.title) {
        final localCode = findPageCodeFromJson(currentRule.pages, pagePath);
        if (localCode.isNotEmpty) return localCode;
      }

      if (ruleTitle.isNotEmpty && ruleTitle != currentRule.title) {
        final cached = findInstalledRule?.call(ruleTitle) ?? AppDatabase.getCachedRuleByTitle(ruleTitle);
        if (cached != null) {
          final cachedCode = findPageCodeFromJson(cached.pages, pagePath);
          if (cachedCode.isNotEmpty) return cachedCode;
        }
      }

      final effectiveRule = ruleTitle.isNotEmpty ? ruleTitle : '模板·Q';
      final builtinCode = BuiltinMetaTemplateRegistry.instance.findPageCode(effectiveRule, pagePath);
      if (builtinCode != null && builtinCode.isNotEmpty) return builtinCode;

      if (effectiveRule != '模板·Q') {
        return BuiltinMetaTemplateRegistry.instance.findPageCode('模板·Q', pagePath) ?? '';
      }
      return '';
    });

    jsRuntime.onMessage('__native_getPageObjectByRuleAndPath', (dynamic args) {
      if (isDisposed()) return '';
      final map = JsCodeSanitizer.safeMap(args);
      if (map == null) return '';
      final ruleTitle = map['rule']?.toString().trim() ?? '';
      final pagePath = map['path']?.toString().trim() ?? '';
      if (pagePath.isEmpty) return '';

      final effectiveRule = ruleTitle.isNotEmpty ? ruleTitle : '模板·Q';
      final pageObj = BuiltinMetaTemplateRegistry.instance.findPageObject(effectiveRule, pagePath);
      return pageObj != null ? jsonEncode(pageObj) : '';
    });
  }
}
