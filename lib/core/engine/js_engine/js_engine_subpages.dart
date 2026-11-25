import 'dart:convert';
import '../bridge/js_code_sanitizer.dart';

/// 子页面（pages）解析与注册表
class JsEngineSubpageRegistry {
  final Map<String, dynamic> rawPages = {};
  final Map<String, String> subPages = {};
  final List<Map<String, String>> parsedPageList = [];

  void loadFromJson(String? pagesJson) {
    parsedPageList.clear();
    rawPages.clear();
    subPages.clear();
    if (pagesJson == null || pagesJson.isEmpty) return;

    try {
      final dynamic parsed = jsonDecode(pagesJson);
      if (parsed is List) {
        for (final item in parsed) {
          if (item is Map) _registerSingleSubPage(item);
        }
      } else if (parsed is Map) {
        parsed.forEach((k, v) {
          if (v is Map) _registerSingleSubPage(v, fallbackKey: k.toString());
        });
      }
    } catch (_) {}
  }

  void _registerSingleSubPage(Map item, {String? fallbackKey}) {
    final name = item['name']?.toString() ?? fallbackKey ?? '';
    final path = item['path']?.toString() ?? fallbackKey ?? '';
    final ruleCode = item['rule']?.toString();

    parsedPageList.add({
      'name': name,
      'path': path,
      'url': item['url']?.toString() ?? '',
      'col_type': item['col_type']?.toString() ?? '',
      'rule': ruleCode ?? '',
    });

    String? safeCode = ruleCode != null
        ? JsCodeSanitizer.transformSubPageRule(path, name, ruleCode)
        : null;
    if (safeCode != null) {
      safeCode = JsCodeSanitizer.healDestructuringArrowFunctions(
        JsCodeSanitizer.safeNormalizeDeclarations(safeCode),
      );
    }
    final safeItem = Map<String, dynamic>.from(item);
    if (safeCode != null) safeItem['rule'] = safeCode;

    if (path.isNotEmpty) {
      rawPages[path] = safeItem;
      if (safeCode != null) subPages[path] = safeCode;
    }
    if (name.isNotEmpty) {
      rawPages[name] = safeItem;
      if (safeCode != null) subPages[name] = safeCode;
    }
  }

  String? getSubPageRule(String path) => subPages[path];

  Map<String, dynamic>? getSubPage(String path) {
    final raw = rawPages[path];
    return raw is Map ? Map<String, dynamic>.from(raw) : null;
  }
}
